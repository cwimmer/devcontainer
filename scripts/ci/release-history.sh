#!/usr/bin/env bash

# Compare direct IDs before peeling: two annotations of the same commit
# need not describe the same release. Broken refs can warn and exit zero.
verify_inventory() {
    local request=$1 dir=$2 ref oid sha
    git for-each-ref --format='%(refname)%09%(objectname)' refs/tags/ \
        > "$dir/local" 2> "$dir/tag-errors" || return 2
    if [[ -s $dir/tag-errors ]]; then
        cat "$dir/tag-errors" >&2
        return 2
    fi
    jq -r --rawfile refs "$dir/local" '
        def canonical: test("^refs/tags/v(0|[1-9][0-9]*)(\\.(0|[1-9][0-9]*)){2}\\z");
        ($refs | split("\n") | map(select(length>0) | split("\t") |
            select(.[0] | canonical)) | sort) as $local |
        if (.tags | type=="array" and all(.[];
            (.ref | test("^refs/tags/[^[:space:][:cntrl:]]+\\z")) and
            (.oid | test("^[0-9a-f]{40}\\z")))) and
            ([.tags[] | select(.ref | canonical) | [.ref,.oid]] | sort) == $local
        then $local[] | @tsv else error("inconsistent release inventory") end
    ' "$request" > "$dir/direct" || return 2

    : > "$dir/releases" || return 2
    while IFS=$'\t' read -r ref oid; do
        sha=$(git rev-parse --verify "$oid^{commit}") || return 2
        printf '%s\t%s\n' "${ref#refs/tags/}" "$sha" >> "$dir/releases" || return 2
    done < "$dir/direct" || return 2
}
