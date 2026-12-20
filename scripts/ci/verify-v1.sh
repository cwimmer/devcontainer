#!/usr/bin/env bash
set -euo pipefail
expected=$(awk '$1=="ARG" && $2 ~ /^OPENCODE_VERSION(=|$)/ {
    n++; pin=substr($2,index($2,"=")+1)
} END {if (n!=1 || pin !~ /^1\.[0-9]+\.[0-9]+$/) exit 1; print pin}' "$2")
actual=$(docker run --rm --pull=never "$1" opencode --version)
if [[ ${actual#v} != "$expected" ]]; then
    echo "OpenCode v1 mismatch: expected $expected, got $actual" >&2
    exit 1
fi
echo "OpenCode v1 image verified: $expected"
