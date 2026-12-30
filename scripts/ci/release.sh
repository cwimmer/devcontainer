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
    local status=$? edition
    local -a pending_refs=()
    if ((status)); then
        for edition in "${pending[@]}"; do pending_refs+=("$(published_ref "$edition")"); done
        echo "Release failed. Changed: ${changed[*]:-none}. Pending or uncertain: ${pending_refs[*]:-none}." \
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
    local arch edition base_record ref
    for arch in amd64 arm64; do
        for edition in "${editions[@]}"; do
            jq -ec --arg edition "$edition" '.[]|select(.image==$edition)' \
                "$records/records-$arch.json" > "$tmp/$edition-$arch"
            ref=$(published_ref "$edition")
            verify_record "${ref%:*}" "$edition" "$tmp/$edition-$arch" "$tmp/ledger"
        done
        base_record="$tmp/base-$arch"
        for edition in opencode1 opencode2; do
            bash "$here/identity.sh" ancestry "$base_record" "$tmp/$edition-$arch" \
                "$(jq -er .manifest.digest "$base_record")"
        done
    done
}

published_ref() {
    local edition=$1
    if [[ $edition == base ]]; then
        echo "${primary_repo[base]}:${primary_tag[base]}"
    else
        echo "${legacy_repo[$edition]}:${legacy_tag[$edition]}"
    fi
}

# All three tags are protected by the same Actions concurrency group.
check_head
begin_phase release_preflight
jq -es -f "$here/release.jq" "$records"/records-{amd64,arm64}.json > "$tmp/indexes"
verify_family
for edition in "${editions[@]}"; do
    ref=$(published_ref "$edition")
    jq -ceS --arg edition "$edition" '.[$edition]' "$tmp/indexes" > "$tmp/$edition"
    if oras manifest fetch "$ref" > "$tmp/old" 2>"$tmp/error"; then
        downloaded=$((downloaded+$(stat -c%s "$tmp/old")))
        previous=$(jq -er 'if .annotations["org.opencontainers.image.revision"]==$ENV.GITHUB_SHA
            then (.annotations["io.cwimmer.run-number"] // "0") else "0" end' "$tmp/old")
        [[ $previous =~ ^[0-9]+$ ]]
        if ((previous > GITHUB_RUN_NUMBER)); then
            echo "Skipping superseded run $GITHUB_RUN_NUMBER"
            exit 0
        fi
        if cmp -s "$tmp/$edition" "$tmp/old"; then continue; fi
    else
        grep -Eqi '(: not found$|MANIFEST_UNKNOWN)' "$tmp/error" || { cat "$tmp/error" >&2; exit 1; }
    fi
    pending+=("$edition")
done
check_head
end_phase 0

begin_phase tag_promotion
while ((${#pending[@]})); do
    edition=${pending[0]}
    ref=$(published_ref "$edition")
    oras manifest push "$ref" "$tmp/$edition"
    uploaded=$((uploaded+$(stat -c%s "$tmp/$edition")))
    changed+=("$ref")
    pending=("${pending[@]:1}")
done
end_phase 0

begin_phase release_verification
for edition in "${editions[@]}"; do
    oras manifest fetch "$(published_ref "$edition")" > "$tmp/actual"
    downloaded=$((downloaded+$(stat -c%s "$tmp/actual")))
    cmp "$tmp/$edition" "$tmp/actual"
done
verify_family
end_phase 0
