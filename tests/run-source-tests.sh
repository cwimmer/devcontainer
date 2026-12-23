#!/usr/bin/env bash
# Offline source checks. Container startup provisions dependencies separately.
set -euo pipefail
# Keep outer Make options and command-line overrides out of disposable fixtures.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GNUMAKEFLAGS MAKEFILES
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
files=(
    "$repo/tests/test-bats-support.bats"
    "$repo/tests/test-gh-support.bats"
    "$repo/tests/test-opencode-support.bats"
    "$repo/tests/test-file-support.bats"
    "$repo/tests/test-devcontainer-support.bats"
    "$repo/tests/test-validation-hooks-support.bats"
    "$repo/tests/test-container-startup-support.bats"
    "$repo/tests/test-remote-update-support.bats"
    "$repo/tests/test-full-validation-support.bats"
    "$repo/tests/test-runner-server-support.bats"
    "$repo/tests/test-native-ci-support.bats"
    "$repo/tests/test-source-runner-support.bats"
)
focused=false
if (( $# )); then
    if [[ "$1" != --bats || $# -lt 2 ]]; then
        echo "usage: run-source-tests.sh [--bats SOURCE_FILE ...]" >&2
        exit 2
    fi
    focused=true
    shift
    selected=()
    for argument in "$@"; do
        match=
        for file in "${files[@]}"; do
            if [[ "$argument" == "$file" || "$argument" == "tests/${file##*/}" || "$argument" == "${file##*/}" ]]; then
                match="$file"
            fi
        done
        if [[ -z "$match" ]]; then
            echo "unknown source suite: $argument" >&2
            exit 2
        fi
        selected+=("$match")
    done
    files=("${selected[@]}")
fi
environment="$(python3 "$repo/tests/test_helper/test_environment.py" check)"
export PATH="$environment/venv/bin:$environment/bats/bin:$PATH"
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
python="$environment/venv/bin/python"
"$python" -m ruff check "$repo/tests/test_helper" "$repo"/tests/test_*.py
"$python" -m ruff format --check "$repo/tests/test_helper" "$repo"/tests/test_*.py
if [[ "$focused" == false ]]; then
    "$python" -m unittest discover -s "$repo/tests" -p 'test_*.py' -v
fi
"$environment/bats/bin/bats" "${files[@]}"
