#!/usr/bin/env bash
readonly boundary=8decb626a8cf06bd7b9b1b84159ac0bc262ae687
readonly zero=0000000000000000000000000000000000000000

push_error() {
    printf 'Push validation: %s\n' "$1" >&2
    exit 2
}

require_commit() {
    local type
    type=$(git cat-file -t "$1") || push_error "cannot read $2 object $1; check full history"
    [[ $type == commit ]] || push_error "$2 must identify a commit"
}

# BEFORE AFTER CREATED DIR: caller owns a fresh directory. Historical tips
# need no checkout. Only the push driver supplies a checkout check.
validate_range() (
    export LC_ALL=C
    local before=${1,,} after=${2,,} created=$3 tmp=$4 check_tip=${5-}
    local shallow sha bump result=0
    [[ $before =~ ^[0-9a-f]{40}$ && $after =~ ^[0-9a-f]{40}$ ]] || push_error 'expected two full commit IDs'
    [[ $after != "$zero" ]] || push_error 'after cannot be zero'

    local range=("$after")
    case $created in
        true) [[ $before == "$zero" ]] || push_error 'creation requires a zero before ID' ;;
        false)
            [[ $before != "$zero" ]] || push_error 'zero before ID requires created=true'
            require_commit "$before" before
            range+=("^$before")
            ;;
        *) push_error 'created must be true or false' ;;
    esac
    require_commit "$after" after
    require_commit "$boundary" boundary
    shallow=$(git rev-parse --is-shallow-repository) || push_error 'cannot check history depth'
    [[ $shallow == false ]] || push_error 'shallow checkout; fetch full history'
    if [[ -n $check_tip ]]; then
        "$check_tip" "$after" || exit 2
    fi
    git merge-base --is-ancestor "$boundary" "$after" || push_error "cannot verify boundary $boundary is an ancestor of after"

    # A failed walk may already have emitted valid commits. Check its status first.
    git rev-list "${range[@]}" "^$boundary" > "$tmp/commits" || push_error 'cannot walk push history; check full history'
    trap 'rm -f -- "$tmp/valid" "$tmp/invalid"' EXIT
    : > "$tmp/valid" || push_error 'cannot initialize declarations'
    : > "$tmp/invalid" || push_error 'cannot initialize rejections'
    while IFS= read -r sha; do
        git cat-file commit "$sha" > "$tmp/object" || push_error "cannot read commit $sha"
        sed '1,/^$/d' "$tmp/object" > "$tmp/message" || push_error "cannot extract message for $sha"
        if bump=$(bash scripts/validate-commit-message.sh --print-bump "$tmp/message" "$sha"); then
            printf '%s\t%s\n' "$sha" "$bump" >> "$tmp/valid" || push_error 'cannot record declaration'
        else
            [[ $? == 1 ]] || push_error "validator failed for $sha"
            printf '%s\n' "$sha" >> "$tmp/invalid" || push_error 'cannot record rejection'
            result=1
        fi
    done < "$tmp/commits" || push_error 'cannot read push history'
    trap - EXIT
    exit "$result"
)
