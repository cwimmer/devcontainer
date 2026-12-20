#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=scripts/ci/registry.sh
source "$(dirname "$0")/registry.sh"
trusted_run
: "${GH_TOKEN:?missing GH_TOKEN}"
records=$1
platform=multi
tmp=$(mktemp -d)
changed=()
pending=()

finish() {
    local status=$?
    if ((status)); then
        echo "Release failed. Changed: ${changed[*]:-none}. Pending or uncertain: ${pending[*]:-none}." \
            >> "$GITHUB_STEP_SUMMARY"
    fi
    cleanup_registry "$status"
}
trap finish EXIT

check_head() {
    local current
    current=$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)
    [[ $current =~ ^[0-9a-f]{40}$ ]]
    if [[ $current != "$GITHUB_SHA" ]]; then
        echo "Skipping superseded commit $GITHUB_SHA"
        exit 0
    fi
}

verify_family() {
    local arch tag
    for arch in amd64 arm64; do
        for tag in "${tags[@]}"; do
            jq -ec --arg tag "$tag" '.[]|select(.image==$tag)' "$records/records-$arch.json" > "$tmp/$tag-$arch"
            verify_record "$tmp/$tag-$arch" "$tmp/ledger"
        done
        for tag in opencode opencode2; do
            bash "$here/identity.sh" ancestry "$tmp/latest-$arch" "$tmp/$tag-$arch" \
                "$(jq -er .manifest.digest "$tmp/latest-$arch")"
        done
    done
}

# All three tags are protected by the same Actions concurrency group.
check_head
begin_phase release_preflight
jq -es -f "$here/release.jq" "$records"/records-{amd64,arm64}.json > "$tmp/indexes"
verify_family
for tag in "${tags[@]}"; do
    jq -ceS --arg tag "$tag" '.[$tag]' "$tmp/indexes" > "$tmp/$tag"
    if oras manifest fetch "$repo:$tag" > "$tmp/old" 2>"$tmp/error"; then
        downloaded=$((downloaded+$(stat -c%s "$tmp/old")))
        previous=$(jq -er 'if .annotations["org.opencontainers.image.revision"]==$ENV.GITHUB_SHA
            then (.annotations["io.cwimmer.run-number"] // "0") else "0" end' "$tmp/old")
        [[ $previous =~ ^[0-9]+$ ]]
        if ((previous > GITHUB_RUN_NUMBER)); then
            echo "Skipping superseded run $GITHUB_RUN_NUMBER"
            exit 0
        fi
        if cmp -s "$tmp/$tag" "$tmp/old"; then continue; fi
    else
        grep -Eqi '(: not found$|MANIFEST_UNKNOWN)' "$tmp/error" || { cat "$tmp/error" >&2; exit 1; }
    fi
    pending+=("$tag")
done
check_head
end_phase 0

begin_phase tag_promotion
while ((${#pending[@]})); do
    tag=${pending[0]}
    oras manifest push "$repo:$tag" "$tmp/$tag"
    uploaded=$((uploaded+$(stat -c%s "$tmp/$tag")))
    changed+=("$tag")
    pending=("${pending[@]:1}")
done
end_phase 0

begin_phase release_verification
for tag in "${tags[@]}"; do
    oras manifest fetch "$repo:$tag" > "$tmp/actual"
    downloaded=$((downloaded+$(stat -c%s "$tmp/actual")))
    cmp "$tmp/$tag" "$tmp/actual"
done
verify_family
end_phase 0
