#!/usr/bin/env bash
set -eu
export LC_ALL=C
readonly boundary=8decb626a8cf06bd7b9b1b84159ac0bc262ae687
readonly zero=0000000000000000000000000000000000000000

error() {
    printf 'Push validation: %s\n' "$1" >&2
    exit 2
}

require_commit() {
    local type
    type=$(git cat-file -t "$1") || error "cannot read $2 object $1; check full history"
    [[ $type == commit ]] || error "$2 must identify a commit"
}

(( $# == 2 || $# == 3 )) || error 'usage: validate-push.sh BEFORE AFTER [CREATED]'
before=${1,,}
after=${2,,}
created=${3-false}
[[ $before =~ ^[0-9a-f]{40}$ && $after =~ ^[0-9a-f]{40}$ ]] || error 'expected two full commit IDs'
[[ $after != "$zero" ]] || error 'after cannot be zero'

range=("$after")
case $created in
    true) [[ $before == "$zero" ]] || error 'creation requires a zero before ID' ;;
    false)
        [[ $before != "$zero" ]] || error 'zero before ID requires created=true'
        require_commit "$before" before
        range+=("^$before")
        ;;
    *) error 'created must be true or false' ;;
esac
require_commit "$after" after
require_commit "$boundary" boundary
shallow=$(git rev-parse --is-shallow-repository) || error 'cannot check history depth'
[[ $shallow == false ]] || error 'shallow checkout; fetch full history'
head=$(git rev-parse --verify HEAD) || error 'cannot resolve HEAD'
[[ $head == "$after" ]] || error 'checkout HEAD must match after'
git merge-base --is-ancestor "$boundary" "$after" || error "cannot verify boundary $boundary is an ancestor of after"

tmp=$(mktemp -d) || error 'cannot create temporary directory'
trap 'rm -rf -- "$tmp"' EXIT
# A failed walk may already have emitted valid commits. Check its status first.
git rev-list "${range[@]}" "^$boundary" > "$tmp/commits" || error 'cannot walk push history; check full history'
result=0
while IFS= read -r sha; do
    git cat-file commit "$sha" > "$tmp/object" || error "cannot read commit $sha"
    sed '1,/^$/d' "$tmp/object" > "$tmp/message" || error "cannot extract message for $sha"
    if bash scripts/validate-commit-message.sh "$tmp/message" "$sha"; then
        continue
    else
        case $? in
            1) result=1 ;;
            *) error "validator failed for $sha" ;;
        esac
    fi
done < "$tmp/commits"
exit "$result"
