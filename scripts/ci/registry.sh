#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=scripts/ci/oci.sh
source "$(dirname "${BASH_SOURCE[0]}")/oci.sh"
# shellcheck source=scripts/ci/editions.sh
source "$here/editions.sh"
validate_editions
# All currently published references share the Base repository.
repo=${primary_repo[base]}

trusted_run() {
    [[ $GITHUB_REPOSITORY == cwimmer/devcontainer && $GITHUB_REF == refs/heads/main &&
        ($GITHUB_EVENT_NAME == push || $GITHUB_EVENT_NAME == workflow_dispatch) ]]
}

milliseconds() { awk '{printf "%.0f\n", $1*1000}' /proc/uptime; }
begin_phase() {
    phase=$1
    started=$(milliseconds)
    uploaded=0 downloaded=0 unique=0 reused=0
}
end_phase() {
    local line
    line=$(jq -cn --arg phase "$phase" --arg arch "$platform" --argjson status "$1" \
        --argjson elapsed "$(($(milliseconds)-started))" --argjson up "$uploaded" \
        --argjson down "$downloaded" --argjson unique "$unique" --argjson reused "$reused" \
        '{phase:$phase,arch:$arch,elapsed_ms:$elapsed,uploaded_bytes:$up,downloaded_bytes:$down,
          unique_blobs:$unique,reused_blobs:$reused,status:$status}')
    echo "$line" >&2
    echo "\`$line\`" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    phase=
}
cleanup_registry() {
    local code=${1:-$?}
    if [[ -n ${phase:-} ]]; then end_phase "$code"; fi
    rm -rf -- "$tmp"
}

# Called by the same descriptor walker used on the initial OCI export.
# Retain small metadata, but only the checked diff ID for large layers.
fetch_content() {
    local digest=$1 size=$2 type=$3 path=$4 kind=blob
    if [[ $type == application/vnd.oci.image.manifest.v1+json ]]; then kind=manifest; fi
    if [[ -e $path.meta ]]; then
        [[ $(<"$path.meta") == "$size $type" ]]
        reused=$((reused+1))
        if [[ $phase == release_verification && ! -e $path.live ]]; then
            oras "$kind" fetch --descriptor "$repo@$digest" |
                jq -e --arg d "$digest" --argjson n "$size" '.digest==$d and .size==$n' >/dev/null
            touch "$path.live"
        fi
        return
    fi
    if [[ $kind == manifest ]]; then
        oras manifest fetch "$repo@$digest" > "$path"
    else
        oras blob fetch --output - "$repo@$digest" > "$path"
    fi
    downloaded=$((downloaded+$(stat -c%s "$path")))
    unique=$((unique+1))
    # Publish ledger entries only once the walker has checked the bytes.
}

verify_record() {
    local file=$1 dir=$2 edition=$3 arch remote=true
    mkdir -p "$dir/blobs/sha256"
    arch=$(jq -er '.arch' "$file")
    jq '{schemaVersion:2,manifests:([.manifest]+.attestations)}' "$file" > "$dir/index.json"
    record_layout "$dir" "$edition" "$arch" > "$tmp/readback"
    jq -es 'map(del(.root)) | length==2 and .[0]==.[1]' "$file" "$tmp/readback" >/dev/null
}

upload_graph() {
    local dir=$1 manifest blob list children file
    list=$(jq -er '.manifest.digest,.attestations[].digest' "$dir/record.json")
    while read -r manifest; do
        [[ $manifest =~ ^sha256:[a-f0-9]{64}$ ]]
        file="$dir/oci/blobs/sha256/${manifest#*:}"
        children=$(jq -er '.config.digest,.layers[].digest' "$file")
        while read -r blob; do
            [[ $blob =~ ^sha256:[a-f0-9]{64}$ ]]
            if [[ -e $tmp/$blob ]] || oras blob fetch --descriptor "$repo@$blob" >/dev/null 2>"$tmp/head"; then
                reused=$((reused+1))
            else
                grep -qi 'not found\|404' "$tmp/head" || { cat "$tmp/head" >&2; exit 1; }
                oras blob push "$repo@$blob" "$dir/oci/blobs/sha256/${blob#*:}"
                uploaded=$((uploaded+$(stat -c%s "$dir/oci/blobs/sha256/${blob#*:}")))
                unique=$((unique+1))
            fi
            touch "$tmp/$blob"
        done <<< "$children"
        oras manifest push "$repo@$manifest" "$file"
        uploaded=$((uploaded+$(stat -c%s "$file")))
    done <<< "$list"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    trusted_run
    tmp=$(mktemp -d)
    trap 'cleanup_registry "$?"' EXIT
    if [[ $1 == verify ]]; then
        platform=$(jq -er .arch "$2")
        begin_phase registry_readback
        verify_record "$2" "$3" "$(jq -er .image "$2")"
        exit
    fi
    [[ $1 == stage && ($2 == amd64 || $2 == arm64) ]]
    platform=$2 out=$3
    records="$out/records-$platform.json"
    rm -f "$records"
    begin_phase registry_stage
    for edition in "${editions[@]}"; do upload_graph "$out/$edition"; done
    end_phase 0
    begin_phase registry_readback
    files=()
    for edition in "${editions[@]}"; do
        file="$out/$edition/record.json"
        verify_record "$file" "$tmp/ledger" "$edition"
        files+=("$file")
    done
    end_phase 0
    jq -s '.' "${files[@]}" > "$records.tmp"
    mv "$records.tmp" "$records"
fi
