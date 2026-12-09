#!/usr/bin/env bash
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

run_stage() {
    local stage="$1"
    shift
    local status
    if "$@"; then
        return 0
    else
        status=$?
        printf 'Development container setup failed: %s (exit %s)\n' "$stage" "$status" >&2
        return "$status"
    fi
}

run_stage "image prerequisites; rebuild with the updated published base" \
    python3 tests/test_helper/test_environment.py prerequisites
run_stage "test dependencies" make setup_tests
run_stage "Git hooks" pre-commit install --install-hooks
printf 'Development container setup complete.\n'
