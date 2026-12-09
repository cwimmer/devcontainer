#!/usr/bin/env bash
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

# Git hooks must be installed in this checkout, even if the launcher was
# invoked with another repository or index selected in its environment.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
    GIT_IMPLICIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
    GIT_GRAFT_FILE GIT_SHALLOW_FILE GIT_NAMESPACE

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
