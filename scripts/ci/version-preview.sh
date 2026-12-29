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

emit() {
    jq -cn --argjson identity "$identity" --arg status "$1" --arg reason "${2-}" \
        --arg version "${3-}" --arg sha "$winner_sha" --arg bump "$winner_bump" \
        --argjson prior_release "$prior_release" --slurpfile invalid "$invalid" '
        def optional: if .=="" then null else . end;
        $identity | {mode, repository, ref, before, after, $status, $prior_release,
            winning_sha:($sha|optional), winning_declaration:($bump|optional),
            proposed_version:($version|optional), unresolved_predecessor:null,
            refusal_reason:($reason|optional), invalid_ancestor_shas:$invalid}'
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
    version=$("${clean[@]}" "$svu_bin" --version) || return 2
    [[ $(awk '$1=="GitVersion:" {print $2}' <<<"$version") == 3.4.4 ]] || return 2
    "${clean[@]}" "$svu_bin" "$bump" --tag.pattern "$prior" --config "$dir/empty.yml" \
        > "$dir/result" || return 2
    mapfile -t result < "$dir/result" || return 2
    [[ ${#result[@]} == 1 && ${result[0]} =~ $tag && ${result[0]} != "$prior" ]] || return 2
    printf '%s\n' "$prior" "${result[0]}" | sort -V -C || return 2
    printf '%s\n' "${result[0]}"
}

refuse() {
    printf 'Version preview: %s\n' "$1" >&2
    emit refused "$1"
    exit "${2:-2}"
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
    (.predecessors|type=="array") and (.mode|IN("preview","activate","active"))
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
    refuse invalid_messages 1
}

verify_inventory "$request" "$dir" || refuse invalid_inventory
jq -e '.predecessors==[] and .disposition==null' "$request" >/dev/null || refuse invalid_context
if jq -e '.mode=="active"' "$request" >/dev/null; then
    selected=$(select_prior "$request" "$dir") || refuse invalid_release_history
    prior_release=$selected
else
    [[ ! -s $dir/releases ]] || refuse unexpected_releases
    jq -e '
        .prior_release==null and ((has("main_releases")|not) or .main_releases==[]) and
        ((.mode=="preview" and .activation==null) or
         (.mode=="activate" and .activation=={before,after}))
    ' "$request" >/dev/null || refuse invalid_activation
fi

# Impact names sort in descending impact order, then bytewise by full SHA.
sort -k2,2 -k1,1 "$dir/valid" > "$dir/ranked" || refuse ranking_error
read -r winner_sha winner_bump < "$dir/ranked" || refuse missing_declaration
proposal=v1.0.0
if [[ $prior_release != null ]]; then
    proposal=$(increment "$winner_bump" "$(jq -r .tag <<<"$prior_release")") || refuse svu_error
    awk -v tag="$proposal" '$1==tag {exit 1}' "$dir/releases" || refuse version_collision
fi
emit preview '' "$proposal"
