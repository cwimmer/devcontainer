#!/usr/bin/env bash

# Only this exact annotation is a Git milestone without image counterparts.
milestone_oid=f12b459514c8fb2cfd7832a652f749465effff8b
milestone_commit=a2f6f9892d18af8447c94c0803226c21dfde823a

first_release() {
    jq -er --arg oid "$milestone_oid" '
        if any((.tags // .git.tags)[]; .ref=="refs/tags/v1.0.0" and .oid==$oid)
        then "v1.0.1" else "v1.0.0" end
    ' "$1"
}

# Only the original activation push can bootstrap without a completion.
release_activation() {
    local inventory=$1 pair before prior initial
    initial=$(first_release "$inventory") || return 1
    if [[ ${GITHUB_ACTIONS-} != true && -n ${RELEASE_ACTIVATION-} ]]; then
        # Exclusive local recovery retains its independently approved pair.
        pair=$RELEASE_ACTIVATION
    else
        pair=$(jq -ce --arg initial "$initial" '
            [.completed[][] | select(.tag==$initial) | {before,after:.sha}] |
            if length==1 then .[0] elif length==0 then {} else error("ambiguous activation") end
        ' "$inventory") || return 1
        if [[ $pair == '{}' ]]; then
            pair=$(jq -ce '{before,after}' "${GITHUB_EVENT_PATH:?}") || return 1
            before=$(jq -er '.before | strings | select(test("^[a-f0-9]{40}\\z"))' <<< "$pair") || return 1
            prior=$(git log -1 --full-history --format=%H "$before" -- scripts/ci/release-publish.sh) || return 1
            if [[ -n $prior && $initial == v1.0.0 ]]; then
                echo "Missing verified $initial; resolve the original release push first" >&2
                return 1
            fi
        fi
    fi
    jq -ces --arg initial "$initial" --arg milestone "$milestone_commit" '
        def endpoint: type=="string" and test("^[a-f0-9]{40}\\z") and .!="0"*40;
        select(length==1) | .[0] |
        select($initial!="v1.0.1" or .before==$milestone) |
        select(.=={before,after} and (.before|endpoint) and (.after|endpoint) and .before!=.after)
    ' <<< "$pair"
}

# Compare direct IDs before peeling: two annotations of the same commit
# need not describe the same release. Broken refs can warn and exit zero.
verify_inventory() {
    local request=$1 dir=$2 ref oid sha
    git for-each-ref --sort=version:refname --format='%(refname)%09%(objectname)' refs/tags/ \
        > "$dir/local" 2> "$dir/tag-errors" || return 2
    if [[ -s $dir/tag-errors ]]; then
        cat "$dir/tag-errors" >&2
        return 2
    fi
    jq -r --rawfile refs "$dir/local" '
        def canonical: test("^refs/tags/v(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*)){2}\\z");
        ($refs | split("\n") | map(select(length>0) | split("\t") |
            select(.[0] | canonical))) as $local |
        if (.tags | type=="array" and all(.[];
            (.ref | test("^refs/tags/[^\u0000-\u0020\u007f]+\\z")) and
            (.oid | test("^[0-9a-f]{40}\\z")))) and
            ([.tags[] | select(.ref | canonical) | [.ref,.oid]] | sort) == ($local|sort)
        then $local[] | @tsv else error("inconsistent release inventory") end
    ' "$request" > "$dir/direct" || return 2

    : > "$dir/releases" || return 2
    while IFS=$'\t' read -r ref oid; do
        sha=$(git rev-parse --verify "$oid^{commit}") || return 2
        # Keep the direct ref for remote comparisons, outside image history.
        if [[ $ref == refs/tags/v1.0.0 && $oid == "$milestone_oid" ]]; then
            [[ $sha == "$milestone_commit" ]] || return 2
            continue
        fi
        printf '%s\t%s\n' "${ref#refs/tags/}" "$sha" >> "$dir/releases" || return 2
    done < "$dir/direct" || return 2
}

# Releases arrive in numeric order. The selected endpoints must also form
# a strict ancestry chain, starting at the approved activation push.
select_prior() {
    local request=$1 dir=$2 start tip before previous sha initial
    initial=$(first_release "$request") || return 2
    jq -e '
        def id: type=="string" and test("^[0-9a-f]{40}\\z");
        (.activation.before|id) and (.activation.after|id) and
        .activation=={before:.activation.before,after:.activation.after} and
        .activation.before!=.activation.after
    ' "$request" >/dev/null || return 2
    start=$(jq -r .activation.before "$request") || return 2
    tip=$(jq -r .activation.after "$request") || return 2
    before=$(jq -r .before "$request") || return 2
    [[ $(git cat-file -t "$start") == commit ]] || return 2
    git merge-base --is-ancestor "${boundary:?}" "$start" || return 2
    git merge-base --is-ancestor "$start" "$tip" || return 2
    git rev-list "$before" > "$dir/reachable" || return 2
    git rev-list --first-parent "$before" > "$dir/first" || return 2

    # A merged side tag needs explicit main history. Both ends of a known
    # main push belong to that history regardless of merge parent order.
    jq -er --arg initial "$initial" --rawfile tags "$dir/releases" --rawfile reachable "$dir/reachable" \
        --rawfile first "$dir/first" '
        ($reachable | split("\n") | INDEX(.)) as $all |
        ($first | split("\n") | INDEX(.)) as $line |
        [$tags | split("\n")[] | select(length>0) | split("\t") | select($all[.[1]])
            | {tag:.[0],sha:.[1]}] as $known |
        (if has("main_releases") then .main_releases else
            if all($known[]; $line[.sha]) then $known else error("ambiguous releases") end
        end) as $main |
        INDEX(($main[].sha), (.predecessors[] | .before,.after); .) as $recorded |
        if ($main|type=="array") and
           $main[0]=={tag:$initial,sha:.activation.after} and $main[-1]==.prior_release and
           ([$known[] | select($line[.sha] or $recorded[.sha])]==$main)
        then $main[].sha else error("inconsistent main releases") end
    ' "$request" > "$dir/endpoints" || return 2
    previous=$start
    while read -r sha; do
        [[ $previous != "$sha" ]] || return 2
        git merge-base --is-ancestor "$previous" "$sha" || return 2
        previous=$sha
    done < "$dir/endpoints" || return 2
    jq -ce .prior_release "$request"
}

# Check the claimed completion against the same main history as the
# original baseline. A covering release must be the next endpoint.
check_completion() {
    local request=$1 dir=$2 target
    target=$(jq -r .disposition.sha "$request") || return 2
    git merge-base --is-ancestor "${after:?}" "$target" || return 2
    mkdir "$dir/completion" || return 2
    cp "$dir/releases" "$dir/completion/releases" || return 2
    jq '.before=.disposition.sha | .prior_release=(.disposition|{tag,sha}) |
        if has("main_releases") then .main_releases += [.prior_release] else . end' \
        "$request" > "$dir/completion/request" || return 2
    select_prior "$dir/completion/request" "$dir/completion" >/dev/null || return 2
    cat "$dir/endpoints" > "$dir/expected" || return 2
    printf '%s\n' "$target" >> "$dir/expected" || return 2
    cmp -s "$dir/expected" "$dir/completion/endpoints"
}

# A tag inside the push conflicts with the event boundaries, except for
# merged maintenance explicitly excluded by the recorded main endpoints.
check_new_identity() {
    local request=$1 dir=$2 tag sha
    git rev-list --first-parent "$before..$after" > "$dir/current-line" || return 2
    jq -e --rawfile commits "$dir/commits" --rawfile line "$dir/current-line" \
        --rawfile tags "$dir/releases" '
        ($commits|split("\n")|INDEX(.)) as $all |
        ($line|split("\n")|INDEX(.)) as $main |
        has("main_releases") as $confirmed |
        all($tags|split("\n")[]|select(length>0)|split("\t")|.[1];
            ($all[.] == null or ($confirmed and $main[.] == null)))
    ' "$request" >/dev/null || return 2
    while read -r tag sha; do
        if git merge-base --is-ancestor "$after" "$sha"; then
            printf 'Missing retry evidence for %s before %s\n' "$after" "$tag" >&2
            return 2
        else
            [[ $? == 1 ]] || return 2
        fi
    done < "$dir/releases"
}
