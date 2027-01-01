#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
# shellcheck source=scripts/ci/registry.sh
source "$(dirname "$0")/registry.sh"
# shellcheck source=scripts/ci/push-range.sh
source "$here/push-range.sh"

trusted_run
[[ $(git rev-parse HEAD) == "$GITHUB_SHA" ]]
records=${1:?expected directory containing both native records}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# A completed push or an older rerun must never move the aliases backwards.
exact='^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
git tag --list 'v*' --sort=-version:refname > "$tmp/tags"
prior=$(grep -E "$exact" "$tmp/tags" | sed -n '1p') || {
    echo 'No release tag in checkout; refusing to restart numbering' >&2
    exit 1
}
base=$(git rev-parse "$prior^{commit}")
if git merge-base --is-ancestor HEAD "$base"; then
    echo "Already covered by $prior"
    exit 0
fi
git merge-base --is-ancestor "$base" HEAD

# Source validated this push. A rejected earlier push can contribute valid
# declarations, but its invalid messages must not block a compliant follow-up.
validate_range "$base" "$GITHUB_SHA" false "$tmp" || [[ $? == 1 ]]
sort -k2,2 -k1,1 "$tmp/valid" > "$tmp/ranked"
read -r _ bump < "$tmp/ranked"
version=$(svu "$bump" --tag.pattern "$prior")
[[ $version =~ $exact && $version != "$prior" ]]
printf '%s\n' "$prior" "$version" | sort -V -C
echo "Publishing $version ($bump since $prior)"

# Assemble and check both platforms before changing any consumer tag.
jq -ne --slurpfile amd64 "$records/records-amd64.json" \
    --slurpfile arm64 "$records/records-arm64.json" -f "$here/release.jq" > "$tmp/indexes"
for edition in "${editions[@]}"; do
    jq -ceS --arg key "$edition" '.[$key]' "$tmp/indexes" > "$tmp/$edition"
    for arch in amd64 arm64; do
        jq -ce --arg key "$edition" '.[] | select(.image==$key)' \
            "$records/records-$arch.json" > "$tmp/$edition-$arch"
    done
done
platform=multi
begin_phase release_preflight
verify_family "$tmp" "$tmp/ledger"
end_phase 0

# A partial release may already own exact tags. Never replace different bytes.
for edition in "${editions[@]}"; do
    repo=${primary_repo[$edition]}
    oras repo tags "$repo" > "$tmp/tags"
    while read -r tag; do
        [[ $tag =~ $exact ]] || continue
        if [[ $tag == "$version" ]]; then
            oras manifest fetch "$repo:$tag" > "$tmp/existing"
            cmp "$tmp/$edition" "$tmp/existing" || {
                echo "Conflicting exact tag: $repo:$tag" >&2
                exit 1
            }
            touch "$tmp/$edition.published"
        elif ! git show-ref --verify --quiet "refs/tags/$tag"; then
            echo "Inspect incomplete release $repo:$tag before publishing" >&2
            exit 1
        fi
    done < "$tmp/tags"
done

# release_refs orders all three exact tags before series, latest and legacy.
release_refs "$version" > "$tmp/refs"
while IFS=$'\t' read -r edition ref; do
    echo "Publishing $ref"
    if [[ ${ref##*:} != "$version" || ! -f $tmp/$edition.published ]]; then
        oras manifest push "$ref" "$tmp/$edition"
    fi
    oras manifest fetch "$ref" > "$tmp/actual"
    cmp "$tmp/$edition" "$tmp/actual"
done < "$tmp/refs"

# Git is the completion marker. Never force an existing tag.
{
    printf '%s\n\n' "$version"
    git log --format='- %s' "$base..HEAD"
    printf '\nActions run: %s\n' "$GITHUB_RUN_ID"
    for edition in "${editions[@]}"; do
        hash=$(sha256sum < "$tmp/$edition")
        printf '%s@sha256:%s\n' "${primary_repo[$edition]}" "${hash%% *}"
    done
} > "$tmp/summary"
cat "$tmp/summary" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
git -c user.name='github-actions[bot]' \
    -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    tag -a "$version" "$GITHUB_SHA" -F "$tmp/summary"
git push origin "refs/tags/$version"
remote=$(git ls-remote --refs origin "refs/tags/$version")
oid=$(git rev-parse "refs/tags/$version")
[[ $remote == "$oid"$'\t'"refs/tags/$version" ]]
