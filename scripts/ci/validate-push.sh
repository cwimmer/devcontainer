#!/usr/bin/env bash
set -eu
export LC_ALL=C
source scripts/ci/push-range.sh

check_checkout() {
    local head
    head=$(git rev-parse --verify HEAD) || push_error 'cannot resolve HEAD'
    [[ $head == "$1" ]] || push_error 'checkout HEAD must match after'
}

(( $# == 2 || $# == 3 )) || push_error 'usage: validate-push.sh BEFORE AFTER [CREATED]'
tmp=$(mktemp -d) || push_error 'cannot create temporary directory'
trap 'rm -rf -- "$tmp"' EXIT
validate_range "$1" "$2" "${3-false}" "$tmp" check_checkout
