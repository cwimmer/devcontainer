#!/usr/bin/env bash

set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
exec bash "$repo/tests/run-source-tests.sh" --bats "$@"
