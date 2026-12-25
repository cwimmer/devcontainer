#!/usr/bin/env bash
set -euo pipefail
here=$(realpath "$(dirname "$0")")
arch=$1 out=$2 mode=$3
[[ $arch == amd64 || $arch == arm64 ]]
cd "$GITHUB_WORKSPACE"
repo=ghcr.io/cwimmer/devcontainer

build_and_test() {
    local tag=$1 file=$2 dir=$out/$1 scope=native-$arch-$1
    local id start=$SECONDS digest bats_version
    local -a flags=()
    mkdir -p "$dir"
    case $mode in
        read|write) flags+=(--cache-from "type=gha,version=2,scope=$scope") ;;
        fresh|fresh-local) flags+=(--no-cache) ;;
        *) return 1 ;;
    esac
    if [[ $mode == write || $mode == fresh ]]; then
        flags+=(--cache-to "type=gha,version=2,scope=$scope,mode=max")
    fi
    if [[ $tag == latest ]]; then
        flags+=(--pull)
    else
        digest=$(jq -er '.manifest.digest' "$out/latest/record.json")
        flags+=(--build-context "$repo:latest=oci-layout://$out/latest/oci@$digest")
    fi
    # An explicit export name gives BuildKit an in-toto subject even without push.
    timeout 30m docker buildx build --file "$file" --platform "linux/$arch" \
        --tag "$repo:local-$tag" --progress plain --provenance=mode=max \
        --output "type=oci,tar=false,compression=gzip,dest=$dir/oci" "${flags[@]}" . \
        2>&1 | tee "$dir/build.log"
    bash "$here/oci.sh" record "$dir/oci" "$tag" "$arch" > "$dir/candidate.json"
    if [[ $tag != latest ]]; then
        bash "$here/identity.sh" ancestry "$out/latest/record.json" "$dir/candidate.json" "$digest"
    fi
    id=$(bash "$here/identity.sh" load "$dir/oci" "$dir/candidate.json")
    echo "Verifying $tag ($arch) $id"
    case $tag in
        latest)
            bats_version=$(sed -n 's/^ARG BATS_VERSION=//p' "$file")
            [[ $bats_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
                echo "Expected one numeric BATS_VERSION pin in $file" >&2
                return 1
            }
            timeout 20m docker run --rm --pull=never -e "ASDF_BATS_VERSION=$bats_version" \
                -v "$GITHUB_WORKSPACE:/repo" -w /repo/tests "$id" bash /repo/tests/run-image-tests.sh ;;
        opencode) timeout 20m bash "$here/verify-v1.sh" "$id" "$file" ;;
        opencode2) timeout 20m sh scripts/verify-opencode2.sh "$id" ;;
    esac
    mv "$dir/candidate.json" "$dir/record.json"
    echo "$tag seconds=$((SECONDS-start)) cache_hits=$(grep -c ' CACHED$' "$dir/build.log")"
    df -B1 "$dir"
}

build_and_test latest Dockerfile
build_and_test opencode Dockerfile.OpenCode &
v1=$!
build_and_test opencode2 Dockerfile.OpenCode2 &
v2=$!
status=0
wait "$v1" || status=$?
wait "$v2" || status=$?
exit "$status"
