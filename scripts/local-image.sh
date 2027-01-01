#!/usr/bin/env bash
set -euo pipefail
source scripts/ci/editions.sh

edition=$1 native=${2#linux/} scope=$3
[[ $edition == base || $edition == opencode1 || $edition == opencode2 ]]
[[ $native == amd64 || $native == arm64 ]]
platforms=("$native")
if [[ $scope == all ]]; then
    other=amd64
    if [[ $native == amd64 ]]; then other=arm64; fi
    platforms=("$other" "$native")
fi

# Keep the two builds separate: each FROM override names a platform manifest.
for arch in "${platforms[@]}"; do
    dir="$PWD/.local-images/$arch"
    mkdir -p "$dir"
    # Buildx appends to existing layouts. Verify only this build's graph.
    rm -rf -- "${dir:?}/${edition:?}"
    flags=()
    if [[ $edition != base ]]; then
        digest=$(jq -er .manifest.digest "$dir/base.json")
        flags+=(--build-context "${primary_repo[base]}:latest=oci-layout://$dir/base@$digest")
    fi
    docker buildx build --platform "linux/$arch" --file "${recipe[$edition]}" \
        --tag "${primary_repo[$edition]}:latest" --provenance=mode=max \
        --output "type=oci,tar=false,compression=gzip,dest=$dir/$edition" "${flags[@]}" .
    GITHUB_RUN_ID=local GITHUB_RUN_NUMBER=local GITHUB_SHA=local \
        bash scripts/ci/oci.sh record "$dir/$edition" "$edition" "$arch" > "$dir/$edition.json"
    if [[ $edition != base ]]; then
        bash scripts/ci/identity.sh ancestry "$dir/base.json" "$dir/$edition.json" "$digest"
    fi
    if [[ $arch == "$native" ]]; then
        id=$(bash scripts/ci/identity.sh load "$dir/$edition" "$dir/$edition.json")
        docker tag "$id" "${primary_repo[$edition]}:latest"
    fi
done
