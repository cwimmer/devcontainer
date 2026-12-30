#!/usr/bin/env bash
# Verify the original bytes before interpreting any descriptor as a path.
set -euo pipefail
here=$(dirname "${BASH_SOURCE[0]}")

walk() {
    local desc=$1 digest size type path children child diff
    read -r digest size type < <(jq -er '[.digest,.size,.mediaType]|@tsv' <<< "$desc")
    [[ $digest =~ ^sha256:[a-f0-9]{64}$ && $size =~ ^[0-9]+$ ]]
    path="$dir/blobs/sha256/${digest#*:}"
    if [[ ${remote:-false} == true ]]; then
        fetch_content "$digest" "$size" "$type" "$path"
        if [[ -f $path.diff ]]; then
            cat "$path.diff"
            return
        fi
    fi
    [[ $(stat -c%s "$path") == "$size" && $(sha256sum < "$path") == "${digest#*:}  -" ]]
    case "$type" in
        application/vnd.oci.image.layer.v1.tar*)
            case "$type" in
                *.tar+gzip) diff=$(gzip -dc "$path" | sha256sum) ;;
                *.tar) diff=${digest#*:} ;;
                *) echo "Unsupported layer: $type" >&2; exit 1 ;;
            esac
            jq -cn --arg d "$digest" --arg id "sha256:${diff%% *}" '{($d):$id}'
            if [[ ${remote:-false} == true ]]; then
                jq -cn --arg d "$digest" --arg id "sha256:${diff%% *}" '{($d):$id}' > "$path.diff"
                rm "$path"
            fi
            ;;
        application/vnd.oci.image.index.v1+json|application/vnd.oci.image.manifest.v1+json)
            children=$(jq -ec --arg t "$type" '
              select(.schemaVersion==2 and .mediaType==$t) |
              if $t == "application/vnd.oci.image.index.v1+json" then
                .manifests[] | select(.mediaType=="application/vnd.oci.image.index.v1+json" or
                  .mediaType=="application/vnd.oci.image.manifest.v1+json" or error("unexpected index child"))
              else .config, .layers[] end' "$path")
            while IFS= read -r child; do walk "$child"; done <<< "$children"
            jq -c --arg d "$digest" '{($d):.}' "$path"
            ;;
        application/vnd.oci.image.config.v1+json|application/vnd.oci.empty.v1+json|application/vnd.in-toto+json)
            jq -ec --arg d "$digest" '{($d):.}' "$path"
            ;;
        *) echo "Unsupported OCI descriptor: $type" >&2; exit 1 ;;
    esac
    if [[ ${remote:-false} == true ]]; then echo "$size $type" > "$path.meta"; fi
}

record_layout() {
    local dir=$1 expected_edition=$2 arch=$3 root children child
    root=$(sha256sum < "$dir/index.json")
    children=$(jq -ec 'select(.schemaVersion==2) | .manifests[]' "$dir/index.json")
    while IFS= read -r child; do walk "$child"; done <<< "$children" > "$tmp/objects"
    jq -esc --slurpfile index "$dir/index.json" --arg hash "sha256:${root%% *}" \
        --argjson size "$(stat -c%s "$dir/index.json")" --arg expected_edition "$expected_edition" --arg arch "$arch" \
        --arg run "$GITHUB_RUN_ID" --arg number "$GITHUB_RUN_NUMBER" --arg sha "$GITHUB_SHA" \
        -f "$here/oci.jq" "$tmp/objects"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    [[ $1 == record ]]
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    remote=false
    record_layout "$2" "$3" "$4"
fi
