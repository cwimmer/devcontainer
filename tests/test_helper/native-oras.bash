#!/usr/bin/env bash
set -euo pipefail
kind=$1 op=$2
shift 2
ref=${1##*@}
if [[ $op == push ]]; then
    echo "$1" >> "$REG/$kind.writes"
    if [[ $1 != *@* ]]; then
        ref=${1##*:}
        [[ $ref != "${FAIL_TAG:-}" ]] || exit 2
        echo "$ref" >> "$REG/tags"
    fi
    cp "$2" "$REG/$ref"
    exit
fi
ref=${!#}
ref=${ref##*/}
ref=${ref#*@}
ref=${ref#devcontainer:}
if [[ ! -f $REG/$ref ]]; then echo 'Error: not found' >&2; exit 1; fi
if [[ $1 == --descriptor ]]; then
    jq -cn --arg d "$ref" --argjson s "$(stat -c%s "$REG/$ref")" '{digest:$d,size:$s}'
    exit
fi
echo "$ref" >> "$REG/$kind.reads"
if [[ $ref == "${CORRUPT:-}" ]]; then printf ' '; fi
cat "$REG/$ref"
