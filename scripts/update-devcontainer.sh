#!/usr/bin/env bash
# Remote-only update workflow: success requires complete image validation.
set -euo pipefail
if (( $# )); then
    echo "usage: bash scripts/update-devcontainer.sh" >&2
    exit 2
fi
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"
make pre-commit
make upgrade
git add -- Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 .pre-commit-config.yaml
git status --short
git diff HEAD
make setup_tests
make test_all
