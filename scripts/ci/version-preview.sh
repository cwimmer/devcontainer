#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 GIT_ALLOW_PROTOCOL=
source scripts/ci/push-range.sh
source scripts/ci/release-history.sh

identity='{}'
invalid=/dev/null
winner_sha=
winner_bump=
prior_release=null
unresolved=null
covering=null
replay=

emit() {
    jq -cn --argjson identity "$identity" --arg status "$1" --arg reason "${2-}" \
        --arg version "${3-}" --arg sha "$winner_sha" --arg bump "$winner_bump" \
        --argjson unresolved "$unresolved" --argjson covering "$covering" \
        --argjson prior_release "$prior_release" --slurpfile invalid "$invalid" '
        def optional: if .=="" then null else . end;
        $identity | {mode, repository, ref, before, after, $status, $prior_release,
            winning_sha:($sha|optional), winning_declaration:($bump|optional),
            proposed_version:($version|optional), unresolved_predecessor:$unresolved,
            refusal_reason:($reason|optional), invalid_ancestor_shas:$invalid} +
            (if $covering then {covering_release:$covering} else {} end)'
}

# Read through EOF, rejecting any NUL before Bash can discard it.
read_svu_output() {
    if IFS= read -r -d '' "$1"; then return 2; fi
}

increment() {
    local bump=$1 prior=$2 svu_bin version result
    local tag='^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
    [[ $bump =~ ^(major|minor|patch)$ && $prior =~ $tag ]] || return 2
    svu_bin=$(command -v svu) || return 2
    if [[ $svu_bin == */shims/svu ]]; then
        svu_bin=$(asdf which svu) || return 2
    fi
    [[ $svu_bin == /* && -x $svu_bin ]] || return 2
    local clean=(env -i PATH="$PATH" HOME="$dir" XDG_CONFIG_HOME="$dir" LC_ALL=C
        GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=
        GIT_NO_LAZY_FETCH=1 GIT_NO_REPLACE_OBJECTS=1 GIT_OPTIONAL_LOCKS=0)
    : > "$dir/empty.yml" || return 2
    "${clean[@]}" "$svu_bin" --version > "$dir/version" || return 2
    read_svu_output version < "$dir/version" || return 2
    [[ $(awk '$1=="GitVersion:" {print $2}' <<<"$version") == 3.4.4 ]] || return 2
    "${clean[@]}" "$svu_bin" "$bump" --tag.pattern "$prior" --config "$dir/empty.yml" \
        > "$dir/result" || return 2
    read_svu_output result < "$dir/result" || return 2
    result=${result%$'\n'}
    [[ $result =~ $tag && $result != "$prior" ]] || return 2
    printf '%s\n' "$prior" "$result" | sort -V -C || return 2
    printf '%s\n' "$result"
}

refuse() {
    printf 'Version preview: %s\n' "$1" >&2
    emit refused "$1"
    exit "${2:-2}"
}

resolve_chain() {
    local request=$1 dir=$2 disposition=$3 cursor start tip outcome result gap=null types
    cursor=$(jq -r .sha <<<"$prior_release") || refuse invalid_release_history
    jq -r '.predecessors[] | [.before,.after,.outcome] | @tsv' "$request" \
        > "$dir/chain" || refuse invalid_context
    # Include the final adjacency check even when the list is empty.
    printf '%s\t%s\tcurrent\n' "$before" "$after" >> "$dir/chain" || refuse invalid_history
    while read -r start tip outcome; do
        if [[ $cursor != "$start" ]]; then
            git merge-base --is-ancestor "$cursor" "$start" || refuse invalid_chain
            if [[ $gap == null ]]; then
                gap=$(jq -cn --arg after "$start" '{$after}')
            fi
        fi
        [[ $outcome != current ]] || break
        types=$(printf '%s\n' "$start" "$tip" | git cat-file --batch-check='%(objecttype)') ||
            refuse invalid_chain
        [[ $types == $'commit\ncommit' ]] || refuse invalid_chain
        git merge-base --is-ancestor "$start" "$tip" || refuse invalid_chain
        cursor=$tip
        case $outcome in
            pending|awaiting_publication)
                [[ $disposition == new ]] || refuse inconsistent_outcome
                if [[ $gap == null ]]; then
                    gap=$(jq -cn --arg before "$start" --arg after "$tip" '{$before,$after}')
                fi
                ;;
            failed_checks|invalid_messages)
                mkdir "$dir/$tip" || refuse invalid_history
                result=0
                validate_range "$start" "$tip" false "$dir/$tip" || result=$?
                [[ $result != 2 ]] || refuse invalid_history
                [[ $outcome:$result == failed_checks:0 || $outcome:$result == invalid_messages:1 ]] ||
                    refuse inconsistent_outcome
                cat "$dir/$tip/valid" >> "$dir/valid" || refuse invalid_history
                jq -R . "$dir/$tip/invalid" >> "$dir/invalid.jsonl" || refuse invalid_history
                invalid="$dir/invalid.jsonl"
                ;;
            *) refuse invalid_context ;;
        esac
    done < "$dir/chain"
    # A verified covering identity needs no winner reconstruction.
    if [[ $gap != null && $disposition != included ]]; then
        [[ $disposition == new ]] || refuse incomplete_replay
        unresolved=$gap
        emit pending
        exit 0
    fi
}

resolve_push() {
    local request=$1 dir=$2 selected kind
    if jq -e '.activation=={before,after}' "$request" >/dev/null; then
        jq -e --arg initial "$initial" '.prior_release==null and .predecessors==[] and
            ((has("main_releases")|not) or .main_releases==[]) and
            .disposition=={kind:"completed",tag:$initial,sha:.after,before,after}' \
            "$request" >/dev/null || refuse invalid_activation
        : > "$dir/endpoints"
        check_completion "$request" "$dir" || refuse invalid_completion
        replay=$initial
        return
    fi
    selected=$(select_prior "$request" "$dir") || refuse invalid_release_history
    prior_release=$selected
    kind=$(jq -r 'if .disposition==null then "new" else .disposition.kind end' "$request")
    case $kind in
        new) check_new_identity "$request" "$dir" || refuse conflicting_history ;;
        completed|included)
            check_completion "$request" "$dir" || refuse invalid_completion
            ;;
        *) refuse invalid_context ;;
    esac
    resolve_chain "$request" "$dir" "$kind"
    if [[ $kind == included ]]; then
        awk -v sha="$after" '$2==sha {exit 1}' "$dir/releases" || refuse invalid_completion
        covering=$(jq -c '.disposition|{tag,sha}' "$request")
        refuse already_included 1
    elif [[ $kind == completed ]]; then
        replay=$(jq -r .disposition.tag "$request")
    fi
}

dir=$(mktemp -d) || refuse scratch_error
trap 'rm -rf -- "$dir"' EXIT
request="$dir/request"
jq -ces 'if length==1 and (.[0]|type=="object") then .[0] else error("expected one push") end' \
    > "$request" || refuse invalid_request
identity=$(jq -c '{mode,repository,ref,before,after} | map_values(if type=="string" then . else null end)' "$request")
jq -e '
    def id: type=="string" and test("^[0-9a-f]{40}\\z") and .!="0"*40;
    .event=="push" and .ref=="refs/heads/main" and
    (.repository | test("^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+\\z")) and
    .created==false and .deleted==false and .forced==false and
    (.before|id) and (.after|id) and .before!=.after and
    has("prior_release") and has("activation") and has("disposition") and
    (.predecessors|type=="array" and all(.[];
        .=={before,after,outcome} and (.before|id) and (.after|id) and .before!=.after and
        (.outcome|IN("pending","awaiting_publication","failed_checks","invalid_messages")))) and
    (.disposition==null or
        (.disposition=={before,after,kind:.disposition.kind,tag:.disposition.tag,sha:.disposition.sha}
        and (.disposition.sha|id) and
        ((.disposition.kind=="completed" and .disposition.sha==.after) or
         (.disposition.kind=="included" and .disposition.sha!=.after)))) and
    (.mode|IN("preview","activate","active"))
' "$request" >/dev/null || refuse invalid_request

before=$(jq -r .before "$request")
after=$(jq -r .after "$request")
head=$(git rev-parse --verify HEAD) || refuse unreadable_head
[[ $head == "$after" ]] || refuse wrong_head
grafts=$(git rev-parse --git-path info/grafts) || refuse unreadable_history
[[ ! -s $grafts && ! -s ${GIT_GRAFT_FILE:-$grafts} ]] || refuse grafted_history
git merge-base --is-ancestor "$boundary" "$before" || refuse unreachable_boundary
git merge-base --is-ancestor "$before" "$after" || refuse non_forward_history
validate_range "$before" "$after" false "$dir" || {
    [[ $? == 1 ]] || refuse invalid_history
    jq -R . "$dir/invalid" > "$dir/invalid.jsonl" || refuse invalid_history
    invalid="$dir/invalid.jsonl"
    # A folded retry still fails, but its refusal needs a verified covering release.
    jq -e '.mode=="active" and .disposition.kind=="included"' "$request" >/dev/null ||
        refuse invalid_messages 1
}

verify_inventory "$request" "$dir" || refuse invalid_inventory
initial=$(first_release "$request") || refuse invalid_inventory
if [[ $initial == v1.0.1 ]]; then
    jq -e --arg milestone "$milestone_commit" '.activation.before==$milestone' "$request" \
        >/dev/null || refuse invalid_activation
fi
if jq -e '.mode=="active" or
    (.mode=="activate" and .activation=={before,after} and .disposition!=null)' "$request" >/dev/null; then
    resolve_push "$request" "$dir"
else
    jq -e '.predecessors==[] and .disposition==null' "$request" >/dev/null || refuse invalid_context
    [[ ! -s $dir/releases ]] || refuse unexpected_releases
    jq -e '
        .prior_release==null and ((has("main_releases")|not) or .main_releases==[]) and
        ((.mode=="preview" and .activation==null) or
         (.mode=="activate" and .activation=={before,after}))
    ' "$request" >/dev/null || refuse invalid_activation
fi

[[ ! -s $dir/invalid ]] || refuse invalid_messages 1
# Impact names sort in descending impact order, then bytewise by full SHA.
sort -k2,2 -k1,1 "$dir/valid" > "$dir/ranked" || refuse ranking_error
read -r winner_sha winner_bump < "$dir/ranked" || refuse missing_declaration
if [[ -n $replay ]]; then
    emit replay '' "$replay"
    exit 0
fi
proposal=$initial
if [[ $prior_release != null ]]; then
    proposal=$(increment "$winner_bump" "$(jq -r .tag <<<"$prior_release")") || refuse svu_error
    awk -v tag="$proposal" '$1==tag {exit 1}' "$dir/releases" || refuse version_collision
fi
emit preview '' "$proposal"
