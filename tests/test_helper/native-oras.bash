#!/usr/bin/env bash
set -euo pipefail
kind=$1 op=$2
shift 2
case $kind/$op in
    repo/tags)
        find "$REG/repos/${1##*/}" -type f ! -name 'sha256:*' -printf '%f\n'
        exit ;;
    blob/push|manifest/push) target=$1 ;;
    blob/fetch|manifest/fetch) target=${!#} ;;
    *) echo "Unsupported registry operation: $kind $op" >&2; exit 2 ;;
esac

pattern='^ghcr\.io/cwimmer/(devcontainer|devcontainer-opencode1|devcontainer-opencode2)(@sha256:[0-9a-f]{64}|:[a-zA-Z0-9_][a-zA-Z0-9_.-]*)$'
if [[ ! $target =~ $pattern ]]; then
    echo "Unexpected registry reference: $target" >&2
    exit 2
fi
package=${BASH_REMATCH[1]}
ref=${BASH_REMATCH[2]:1}
path=$REG/repos/$package/$ref

denied() { echo '403 denied: not found' >&2; exit 1; }
missing() { echo "Error response from registry: $target: not found" >&2; exit 1; }

all_tags_written() {
    local root=ghcr.io/cwimmer/devcontainer tag
    for tag in "$root-opencode1:latest" "$root-opencode2:latest" \
        "$root:latest" "$root:opencode" "$root:opencode2"; do
        grep -Fxq -- "$tag" "$REG/tags" || return 1
    done
}

if [[ $op == push ]]; then
    echo "$target" >> "$REG/$kind.writes"
    [[ $target != "${DENY:-}" ]] || denied
    if [[ $target != *@* && $target == "${FAIL_TAG:-}" ]]; then
        echo 'Error: tag write failed' >&2
        exit 2
    fi
    mkdir -p -- "${path%/*}"
    cp -- "$2" "$path"
    if [[ $target != *@* ]]; then echo "$target" >> "$REG/tags"; fi
    if [[ $target == "${LOSE_REPLY:-}" ]]; then
        echo 'Error: lost push response' >&2
        exit 1
    fi
    exit
fi

if [[ $1 == --descriptor ]]; then
    echo "$target" >> "$REG/descriptor.lookups"
    [[ $target != "${DENY:-}" ]] || denied
    if [[ $kind == blob && $target == *@* && $target == "${MISSING_LIVE:-}" ]] && all_tags_written; then
        echo "$target" >> "$REG/live.misses"
        missing
    fi
    [[ -f $path ]] || missing
    jq -cn --arg d "$ref" --argjson s "$(stat -c%s "$path")" '{digest:$d,size:$s}'
    exit
fi

[[ $target != "${DENY:-}" ]] || denied
if [[ $kind == manifest && $target != *@* && $target == "${FAIL_READ_AFTER_WRITE:-}" ]] &&
    grep -Fxq -- "$target" "$REG/tags"; then
    echo 'Error: read after tag write failed' >&2
    exit 1
fi
[[ -f $path ]] || missing
echo "$target" >> "$REG/$kind.reads"
if [[ $target == "${CORRUPT:-}" ]]; then printf ' '; fi
cat "$path"
