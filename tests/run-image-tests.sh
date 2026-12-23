#!/usr/bin/env bash
# Execute only inside the freshly built base image.
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
unset DEVCONTAINER_BATS_INSTALL_SHARE
export DEVCONTAINER_BATS_LIB_PATH=/usr/local/share
bats "$repo/tests/runtime/test-base-runtime.bats"
