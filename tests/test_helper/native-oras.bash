#!/usr/bin/env bash
set -euo pipefail

registry_http() {
    if [[ $# == 18 && ${14} == --request && ${15} == PUT ]]; then
        registry_put "$@"
        return
    fi
    [[ $# == 16 && $1 == -q && $2 == --config && $3 == - && $4 == --proto &&
        $5 == =https && $6 == --silent && $7 == --show-error && $8 == --max-time &&
        $9 == 60 && ${10} == --dump-header && ${12} == --output &&
        ${14} == --write-out && ${15} == '%{http_code}' ]] || exit 98
    local headers=${11} body=${13} target=${16} auth accept package tag cursor=''
    read -r auth
    read -r accept
    [[ $accept == 'header = "Accept: application/vnd.oci.image.index.v1+json, application/json"' ]] || exit 98
    if [[ $target =~ ^https://ghcr\.io/token\?service=ghcr\.io\&scope=repository:cwimmer/(devcontainer|devcontainer-opencode1|devcontainer-opencode2):pull(,push)?$ ]]; then
        [[ $auth == 'header = "Authorization: Basic Zml4dHVyZTpmaXh0dXJlLXRva2Vu"' && $body == - ]] || exit 98
        printf 'HTTP/2 200\r\n\r\n' > "$headers"
        printf '{"token":"fixture-%s"}\n' "${BASH_REMATCH[1]}"
        printf 200
        return
    fi
    [[ $target =~ ^https://ghcr\.io/v2/cwimmer/(devcontainer|devcontainer-opencode1|devcontainer-opencode2)/(.*)$ ]] || exit 98
    package=${BASH_REMATCH[1]} target=${BASH_REMATCH[2]}
    [[ $auth == "header = \"Authorization: Bearer fixture-$package\"" ]] || exit 98
    case $target in
        "tags/list?n=100"|"tags/list?n=100&last="*)
            cursor=${target#*"&last="}
            [[ $cursor != "$target" ]] || cursor=
            if [[ $CASE_NAME == inventory_truncated && -n $cursor ]]; then
                printf 'HTTP/2 200\r\n\r\n' > "$headers"
                printf '{"name":' > "$body"
                printf 200
                return
            fi
            if [[ $CASE_NAME == inventory_empty_page && -n $cursor ]]; then
                printf 'HTTP/2 200\r\n\r\n' > "$headers"
                jq -n --arg name "cwimmer/$package" '{name:$name,tags:[]}' > "$body"
                printf 200
                return
            fi
            local -a tags=()
            local link_host=''
            if [[ $CASE_NAME == inventory_absolute_link ]]; then link_host=https://ghcr.io; fi
            for tag in "$REG/repos/$package/"*; do
                [[ -f $tag ]] || continue
                tag=${tag##*/}
                [[ $tag != sha256:* && $tag != "${TAG_LIST_OMIT-}" ]] || continue
                if [[ -z $cursor || $tag > $cursor ]]; then tags+=("$tag"); fi
            done
            printf 'HTTP/2 200\r\n' > "$headers"
            if [[ $CASE_NAME == inventory_full_page && $package == devcontainer-opencode2 && -z $cursor ]]; then
                tags=("${tags[@]:0:100}")
            elif ((${#tags[@]} > 2)); then
                tags=("${tags[@]:0:2}")
                printf 'Link: <%s/v2/cwimmer/%s/tags/list?last=%s&n=100>; rel="next"\r\n' \
                    "$link_host" "$package" "${tags[-1]}" >> "$headers"
            elif [[ $CASE_NAME == inventory_repeated_cursor && -n $cursor ]]; then
                printf 'Link: </v2/cwimmer/%s/tags/list?last=%s&n=100>; rel="next"\r\n' "$package" "$cursor" >> "$headers"
            fi
            printf '\r\n' >> "$headers"
            printf '%s\n' "${tags[@]}" | jq -Rn --arg name "cwimmer/$package" \
                '{name:$name,tags:[inputs | select(length>0)]}' > "$body"
            printf 200 ;;
        manifests/*)
            tag=${target#manifests/}
            [[ $tag =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]] || exit 98
            if [[ ghcr.io/cwimmer/$package:$tag == "${DENY-}" ]]; then
                printf 'HTTP/2 403\r\n\r\n' > "$headers"
                printf '{"errors":[{"code":"DENIED","message":"not found"}]}\n' > "$body"
                printf 403
            elif [[ -f $REG/repos/$package/$tag ]]; then
                local hash
                hash=$(sha256sum < "$REG/repos/$package/$tag")
                printf 'HTTP/2 200\r\nDocker-Content-Digest: sha256:%s\r\n\r\n' "${hash%% *}" > "$headers"
                cat "$REG/repos/$package/$tag" > "$body"
                printf 200
            else
                printf 'HTTP/2 404\r\n\r\n' > "$headers"
                printf '{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown"}]}\n' > "$body"
                printf 404
            fi ;;
        *) exit 98 ;;
    esac
}

registry_put() {
    [[ $1 == -q && $2 == --config && $3 == - && $4 == --proto && $5 == =https &&
        $6 == --silent && $7 == --show-error && $8 == --max-time && $9 == 60 &&
        ${10} == --output && ${12} == --write-out && ${13} == '%{http_code}' &&
        ${16} == --data-binary && ${17} == @/* &&
        ${18} =~ ^https://ghcr\.io/v2/cwimmer/(devcontainer|devcontainer-opencode1|devcontainer-opencode2)/manifests/([a-zA-Z0-9_][a-zA-Z0-9_.-]*)$ ]] || exit 98
    local package=${BASH_REMATCH[1]} tag=${BASH_REMATCH[2]} body=${11} file=${17#@}
    local auth content_type ref="ghcr.io/cwimmer/${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
    read -r auth
    read -r content_type
    [[ $auth == "header = \"Authorization: Bearer fixture-$package\"" &&
        $content_type == 'header = "Content-Type: application/vnd.oci.image.index.v1+json"' ]] || exit 98
    printf '%s\n' "$ref" >> "$REG/manifest.writes"
    case $ref in
        "${REJECT_PUT-}")
            printf '{"errors":[{"code":"MANIFEST_INVALID","message":"manifest invalid"}]}\n' > "$body"
            printf 400
            return ;;
        "${DELAY_PUT-}")
            cp -- "$file" "$REG/delayed-index"
            printf '%s\n' "$ref" > "$REG/delayed-ref"
            return 28 ;;
    esac
    cp -- "$file" "$REG/repos/$package/$tag"
    printf '%s\n' "$ref" >> "$REG/tags"
    if [[ $ref == "${LOSE_REPLY-}" ]]; then return 28; fi
    : > "$body"
    printf 201
}

if [[ ${0##*/} == curl ]]; then
    registry_http "$@"
    exit
fi

kind=$1 op=$2
shift 2
case $kind/$op in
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
