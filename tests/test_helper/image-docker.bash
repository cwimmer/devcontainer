#!/usr/bin/env bash
# Offline Docker recorder for the OpenCode Make and verifier fixtures.
set -euo pipefail

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

record=$(jq -cn --args '$ARGS.positional' -- "$@")
# jq replaces invalid UTF-8 bytes. Compare NUL-delimited arguments before logging.
if (( $# )) && ! cmp -s \
    <(printf '%s\0' "$@") <(jq -j '.[] | ., "\u0000"' <<< "$record"); then
    fail 'cannot record Docker arguments losslessly as UTF-8 JSONL'
fi
printf '%s\n' "$record" >> "$IMAGE_LOG"

arguments=("$@")
failure=${IMAGE_FAIL-}
base_ref=ghcr.io/cwimmer/devcontainer:latest
opencode1_ref=ghcr.io/cwimmer/devcontainer-opencode1:latest
opencode2_ref=ghcr.io/cwimmer/devcontainer-opencode2:latest
image_id=${IMAGE_ID-sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}
metadata=/usr/local/share/asdf-tool-versions

matches() {
    [[ $# -eq ${#arguments[@]} ]] || return 1
    local argument index=0
    for argument in "$@"; do
        [[ "$argument" == "${arguments[index]}" ]] || return 1
        index=$((index + 1))
    done
}

finish_operation() {
    [[ "$failure" != "$1" ]] || fail "stubbed $1 failure"
    exit 0
}

matches_platform_load() {
    local platform=${arguments[4]-}
    [[ "$platform" == linux/amd64 || "$platform" == linux/arm64 ]] &&
        matches buildx build --load --platform "$platform" "$@"
}

if matches buildx inspect builder; then
    case "$failure" in
        builder-inspect|builder-create) fail 'stubbed builder inspection failure' ;;
    esac
    exit 0
fi
if matches buildx create --name builder; then
    [[ "$failure" != builder-create ]] || fail 'stubbed builder creation failure'
    exit 0
fi
if matches buildx use builder || matches buildx inspect --bootstrap; then
    exit 0
fi
if matches buildx rm builder; then
    [[ "$failure" != remove-builder ]] || fail 'stubbed builder removal failure'
    exit 0
fi
if matches rmi "$base_ref"; then
    [[ "$failure" != remove ]] || fail 'stubbed image removal failure'
    exit 0
fi
if matches rmi "$opencode1_ref" || matches rmi "$opencode2_ref"; then
    exit 0
fi

multi=linux/amd64,linux/arm64
if matches buildx build --platform "$multi" --tag "$base_ref" . ||
    matches buildx build --load --tag "$base_ref" . ||
    matches_platform_load --tag "$base_ref" .; then
    finish_operation base-build
fi
if matches buildx build --platform "$multi" --tag "$opencode1_ref" -f Dockerfile.OpenCode . ||
    matches buildx build --load --tag "$opencode1_ref" -f Dockerfile.OpenCode . ||
    matches_platform_load --tag "$opencode1_ref" -f Dockerfile.OpenCode .; then
    finish_operation v1-build
fi
if matches buildx build --platform "$multi" --pull --tag "$opencode2_ref" -f Dockerfile.OpenCode2 .; then
    finish_operation v2-multi-build
fi
if matches_platform_load --pull --tag "$opencode2_ref" -f Dockerfile.OpenCode2 .; then
    finish_operation v2-native-build
fi

if matches run --rm "$base_ref" cat "$metadata" ||
    matches run --rm "$base_ref" sh -lc \
        'ln -sf /usr/local/share/asdf-tool-versions ~/.tool-versions && bats --version' ||
    matches run --rm "$base_ref" gh --version ||
    matches run --rm "$opencode1_ref" cat "$metadata" ||
    matches run --rm "$opencode1_ref" opencode --version; then
    exit 0
fi
if [[ ${1-} == run && ${3-} == -e ]]; then
    bats_pin=$(sed -n 's/^ARG BATS_VERSION=//p' "$IMAGE_REPO/Dockerfile")
    if matches run --rm -e "ASDF_BATS_VERSION=$bats_pin" -v "$IMAGE_REPO:/repo" -w /repo/tests \
        "$base_ref" bash /repo/tests/run-image-tests.sh; then
        exit "${IMAGE_BATS_STATUS-0}"
    fi
fi

if matches image inspect --format '{{.Id}}' "${5-}"; then
    # The standalone verifier and recorder tests use their own fixture references.
    case "$5" in
        "$opencode2_ref"|example/opencode-v2:failure|example/opencode-v2:logging|example/opencode-v2:spaced) ;;
        *) fail 'unrecognized Docker argument vector' ;;
    esac
    case "$failure" in
        missing-image) fail 'stubbed missing local image' ;;
        inspect) fail 'stubbed image inspect failure' ;;
    esac
    printf '%s\n' "$image_id"
    exit 0
fi
if [[ -n "$image_id" ]] && matches run --rm --pull=never "$image_id" cat "$metadata"; then
    finish_operation metadata
fi
if [[ -n "$image_id" ]] && matches run --rm --pull=never "$image_id" opencode --version; then
    if [[ "$failure" == version ]]; then
        if [[ -v IMAGE_VERSION_OUTPUT ]]; then
            printf '%s\n' "$IMAGE_VERSION_OUTPUT"
        fi
        fail 'stubbed version failure'
    fi
    version_output=${IMAGE_VERSION_OUTPUT-}
    if [[ ! -v IMAGE_VERSION_OUTPUT ]]; then
        pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")
        if [[ -n "$pin" && "$pin" != *$'\n'* ]]; then
            version_output="OpenCode v$pin"
        fi
    fi
    if [[ -n "$version_output" ]]; then
        printf '%s\n' "$version_output"
    fi
    exit "${IMAGE_VERSION_STATUS-0}"
fi

fail 'unrecognized Docker argument vector'
