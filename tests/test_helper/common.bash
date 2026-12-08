# Anchor to this helper, including when a suite lives under tests/runtime/.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export REPO_ROOT

load_bats_helpers() {
    local library="${DEVCONTAINER_BATS_LIB_PATH:-/usr/local/share}"
    load "$library/bats-support/load"
    load "$library/bats-assert/load"
}
