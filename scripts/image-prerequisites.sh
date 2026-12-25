#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

require_gnu() {
    local banner
    banner=$("$1" --version) && [[ $banner == *"$2"* ]] || fail "$2 required"
}

(( $# == 0 )) || fail 'usage: bash scripts/image-prerequisites.sh'
(( BASH_VERSINFO[0] >= 4 )) || fail 'Bash 4+ required'
for tool in bash git make jq sed cp python3 pre-commit; do
    type -P "$tool" >/dev/null || fail "$tool required in the development container"
done

require_gnu make 'GNU Make'
require_gnu sed 'GNU sed'
require_gnu cp 'GNU coreutils'

if ! version=$(python3 --version) ||
    [[ ! $version =~ ^Python\ ([0-9]+)\.([0-9]+)(\.[0-9]+)?$ ]] ||
    (( 10#${BASH_REMATCH[1]} < 3 || (10#${BASH_REMATCH[1]} == 3 && 10#${BASH_REMATCH[2]} < 10) )); then
    fail 'Python 3.10+ required; upgrade Python or rebuild with the updated published base'
fi
if ! python3 -m venv --help >/dev/null || ! python3 -m ensurepip --version >/dev/null; then
    fail 'Python venv and ensurepip are required'
fi

pin=$(bash "$(dirname -- "${BASH_SOURCE[0]}")/pre-commit-version.sh")
if ! version=$(pre-commit --version) || [[ $version != "pre-commit $pin" ]]; then
    fail "pre-commit $pin required"
fi
