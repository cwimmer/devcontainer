#!/usr/bin/env bash
set -eu
message="unmocked external command: ${0##*/}"
printf '%s\n' "$message" >> "${DEVCONTAINER_TEST_DENY_LOG:?}"
printf '%s\n' "$message" >&2
exit 97
