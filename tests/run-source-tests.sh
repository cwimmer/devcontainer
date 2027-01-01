#!/usr/bin/env bash
# Offline source or integration checks. Startup provisions dependencies separately.
set -euo pipefail
# Keep outer Make options and command-line overrides out of disposable fixtures.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ ${1-} == --integration ]]; then
    shift
    kind=integration
    files=(
        "$repo/tests/integration/test-bats.bats"
        "$repo/tests/integration/test-opencode.bats"
        "$repo/tests/integration/test-updatecli.bats"
        "$repo/tests/integration/test-version-preview.bats"
        "$repo/tests/integration/test-container-startup.bats"
        "$repo/tests/integration/test-remote-update.bats"
        "$repo/tests/integration/test-full-validation.bats"
        "$repo/tests/integration/test-runner-server.bats"
        "$repo/tests/integration/test-native-ci.bats"
        "$repo/tests/integration/test-validation-hooks.bats"
        "$repo/tests/integration/test-release.bats"
    )
else
    kind=source
    files=(
        "$repo/tests/test-bats-support.bats"
        "$repo/tests/test-opencode-support.bats"
        "$repo/tests/test-devcontainer-support.bats"
        "$repo/tests/test-validation-hooks-support.bats"
        "$repo/tests/test-runner-server-support.bats"
        "$repo/tests/test-native-ci-support.bats"
        "$repo/tests/test-source-runner-support.bats"
    )
    if [[ ${1-} == --bats && $# -ge 2 ]]; then
        shift
    elif (( $# )); then
        echo "usage: run-source-tests.sh [--integration [FILE ...] | --bats SOURCE_FILE ...]" >&2
        exit 2
    fi
fi
if (( $# )); then
    selected=()
    for argument in "$@"; do
        match=
        for file in "${files[@]}"; do
            if [[ "$argument" == "$file" || "$argument" == "${file#"$repo"/}" || "$argument" == "${file##*/}" ]]; then
                match="$file"
            fi
        done
        if [[ -z "$match" ]]; then
            echo "unknown $kind suite: $argument" >&2
            exit 2
        fi
        selected+=("$match")
    done
    files=("${selected[@]}")
fi
environment="$(bash "$repo/scripts/bats-tools.sh" check)"
export PATH="$environment/bats/bin:$PATH"
export BATS_LIB_PATH="$environment"
export DEVCONTAINER_BATS_LIB_PATH="$environment"
guard="$(mktemp -d)"
export DEVCONTAINER_TEST_DENY_LOG="$guard/denied"
cleanup() {
    local status=$?
    if [[ -s "$DEVCONTAINER_TEST_DENY_LOG" ]]; then
        cat "$DEVCONTAINER_TEST_DENY_LOG" >&2
        status=97
    fi
    rm -rf -- "$guard"
    exit "$status"
}
trap cleanup EXIT
for command in docker curl wget; do
    ln -s "$repo/tests/test_helper/deny-external.sh" "$guard/$command"
done
export PATH="$guard:$PATH"
"$environment/bats/bin/bats" "${files[@]}"
