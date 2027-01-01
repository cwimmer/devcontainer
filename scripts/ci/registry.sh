#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=scripts/ci/oci.sh
source "$(dirname "${BASH_SOURCE[0]}")/oci.sh"
# shellcheck source=scripts/ci/editions.sh
source "$here/editions.sh"
validate_editions
# shellcheck source=scripts/ci/push-range.sh
source "$here/push-range.sh"
exact='^v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
phase=
records_tmp=

trusted_run() {
    [[ $GITHUB_EVENT_NAME == push &&
        ($GITHUB_REF == refs/heads/main || $GITHUB_REF == refs/heads/v1) &&
        $GITHUB_REPOSITORY == cwimmer/devcontainer &&
        $GITHUB_WORKFLOW_REF == "$GITHUB_REPOSITORY/.github/workflows/image-build.yaml@$GITHUB_REF" ]] || return 1
    jq -e '.repository.full_name==$ENV.GITHUB_REPOSITORY and .ref==$ENV.GITHUB_REF and
        .after==$ENV.GITHUB_SHA and .before!=.after and
        (.before|test("^[0-9a-f]{40}$")) and
        .forced==false and .deleted==false and
        ((.created==false and .before!="0"*40) or
         (.created==true and .before=="0"*40 and .ref=="refs/heads/v1"))' "$GITHUB_EVENT_PATH" >/dev/null
    if [[ $GITHUB_REF == refs/heads/v1 ]]; then
        check_v1
    fi
}

# All v1 callers have full history. A first push can already contain the fix.
check_v1() {
    local tags current before fork
    [[ $(git rev-parse HEAD) == "$GITHUB_SHA" ]]
    tags=$(git tag --list 'v*' --sort=-version:refname | grep -E "$exact")
    current=${tags%%$'\n'*}
    prior=$(sed -n '/^v1\./{p;q;}' <<< "$tags")
    [[ -n $prior && $current != v1.* ]]
    git rev-parse --verify "$prior^{tag}" >/dev/null
    git rev-parse --verify "$current^{tag}" >/dev/null
    git merge-base --is-ancestor "$current" refs/remotes/origin/main
    base=$(git rev-parse "$prior^{commit}")
    if git merge-base --is-ancestor HEAD "$base"; then
        echo "Already covered by $prior"
        echo "covered=true" >> "${GITHUB_OUTPUT:-/dev/null}"
        exit 0
    fi
    git merge-base --is-ancestor "$base" HEAD
    before=$(jq -r .before "$GITHUB_EVENT_PATH")
    if [[ $before != "$zero" ]]; then git merge-base --is-ancestor "$before" HEAD; fi
    # Reject main history even if all new messages claim patch impact.
    fork=$(git merge-base HEAD refs/remotes/origin/main)
    git merge-base --is-ancestor "$fork" "$base"
    (
        tmp=$(mktemp -d)
        trap 'rm -rf -- "$tmp"' EXIT
        validate_range "$base" "$GITHUB_SHA" false "$tmp"
        awk '$2 != "patch" {print "Expected Release-Bump: patch on " $1; exit 1}' "$tmp/valid"
    )
}

milliseconds() { awk '{printf "%.0f\n", $1*1000}' /proc/uptime; }
begin_phase() {
    phase=$1
    active_repository=
    failed_digest=
    started=$(milliseconds)
    uploaded=0 downloaded=0 unique=0 reused=0
}
end_phase() {
    local line
    line=$(jq -cn --arg phase "$phase" --arg arch "$platform" --argjson status "$1" \
        --argjson elapsed "$(($(milliseconds)-started))" --argjson up "$uploaded" \
        --argjson down "$downloaded" --argjson unique "$unique" --argjson reused "$reused" \
        --arg repository "$active_repository" \
        '{phase:$phase,arch:$arch,elapsed_ms:$elapsed,uploaded_bytes:$up,downloaded_bytes:$down,
          unique_blobs:$unique,reused_blobs:$reused,status:$status} +
          if $status!=0 and $repository!="" then {repository:$repository} else {} end')
    echo "$line" >&2
    echo "\`$line\`" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    phase=
}
cleanup_registry() {
    local code=${1:-$?}
    if [[ -n ${phase:-} ]]; then end_phase "$code"; fi
    if [[ -n $records_tmp ]]; then rm -f -- "$records_tmp"; fi
    rm -rf -- "$tmp"
}

matches_descriptor() {
    jq -es --arg digest "$1" --argjson size "$2" \
        'length==1 and .[0].digest==$digest and .[0].size==$size' >/dev/null
}

# Called by the same descriptor walker used on the initial OCI export.
# Retain small metadata, but only the checked diff ID for large layers.
fetch_content() {
    local digest=$1 size=$2 type=$3 path=$4 kind=blob
    if [[ $type == application/vnd.oci.image.manifest.v1+json ]]; then kind=manifest; fi
    if [[ -e $path.meta ]]; then
        [[ $(<"$path.meta") == "$size $type" ]] || return 1
        if [[ $phase == release_verification && ! -e $path.live ]]; then
            if ! oras "$kind" fetch --descriptor "$repo@$digest" | matches_descriptor "$digest" "$size"; then
                failed_digest=$digest
                echo "Live descriptor check failed for $repo@$failed_digest" >&2
                return 1
            fi
            touch "$path.live" || return
        fi
        reused=$((reused+1))
        return
    fi
    local -a args=(fetch)
    if [[ $kind == blob ]]; then args+=(--output -); fi
    if ! oras "$kind" "${args[@]}" "$repo@$digest" > "$path"; then
        failed_digest=$digest
        echo "Content fetch failed for $repo@$failed_digest" >&2
        return 1
    fi
    downloaded=$((downloaded+$(stat -c%s "$path")))
    unique=$((unique+1))
    # Publish ledger entries only once the walker has checked the bytes.
}

verify_record() {
    local repo=$1 edition=$2 file=$3 dir="$4/$1" arch remote=true
    active_repository=$repo
    mkdir -p "$dir/blobs/sha256"
    arch=$(jq -er '.arch' "$file")
    [[ $arch == amd64 || $arch == arm64 ]]
    jq '{schemaVersion:2,manifests:([.manifest]+.attestations)}' "$file" > "$dir/index.json"
    record_layout "$dir" "$edition" "$arch" > "$dir/readback"
    jq -es 'map(del(.root)) | length==2 and .[0]==.[1]' "$file" "$dir/readback" >/dev/null
}

set_active_ref() {
    active_ref=$1
    active_repository=${active_ref%:*}
    failed_digest=
}

# Call directly with errexit enabled, never as an if/|| condition. The
# OCI walker relies on it, and the caller uses active_ref on failure.
verify_family() {
    local records_dir=$1 ledger_dir=$2 arch edition base_record base_digest ref refs
    refs=$(promotion_refs)
    for arch in amd64 arm64; do
        while IFS=$'\t' read -r edition ref; do
            set_active_ref "$ref"
            verify_record "${ref%:*}" "$edition" "$records_dir/$edition-$arch" "$ledger_dir"
        done <<< "$refs"
        base_record="$records_dir/base-$arch"
        set_active_ref "${primary_repo[base]}:${primary_tag[base]}"
        base_digest=$(jq -er .manifest.digest "$base_record")
        for edition in opencode1 opencode2; do
            set_active_ref "${primary_repo[$edition]}:${primary_tag[$edition]}"
            bash "$here/identity.sh" ancestry "$base_record" "$records_dir/$edition-$arch" "$base_digest"
        done
    done
}

upload_graph() {
    local repo=$1 dir=$2 marks="$tmp/upload/$1" manifest blob size list children file path response status error
    active_repository=$repo
    mkdir -p "$marks" || return
    list=$(jq -er '.manifest.digest,.attestations[].digest' "$dir/record.json") || return
    while IFS= read -r manifest; do
        [[ $manifest =~ ^sha256:[a-f0-9]{64}$ ]] || return 1
        file="$dir/oci/blobs/sha256/${manifest#*:}"
        children=$(jq -er '(.config,.layers[]) | [.digest,.size] | @tsv' "$file") || return
        while IFS=$'\t' read -r blob size; do
            [[ $blob =~ ^sha256:[a-f0-9]{64}$ && $size =~ ^[0-9]+$ ]] || return 1
            path="$dir/oci/blobs/sha256/${blob#*:}"
            if [[ -e $marks/$blob ]]; then
                [[ $(<"$marks/$blob") == "$size" ]] || return 1
                reused=$((reused+1))
            elif response=$(oras blob fetch --descriptor "$repo@$blob" 2>"$tmp/head"); then
                matches_descriptor "$blob" "$size" <<< "$response" || {
                    echo "Unexpected blob descriptor for $repo@$blob" >&2
                    return 1
                }
                reused=$((reused+1))
            else
                status=$?
                error=$(<"$tmp/head")
                # ORAS 1.3.0 wraps a blob HEAD 404 with the exact reference.
                if [[ $status != 1 || -n $response ||
                    $error != "Error response from registry: $repo@$blob: not found" ]]; then
                    printf '%s\n' "$error" >&2
                    return 1
                fi
                oras blob push "$repo@$blob" "$path" || return
                uploaded=$((uploaded+size))
                unique=$((unique+1))
            fi
            printf '%s\n' "$size" > "$marks/$blob" || return
        done <<< "$children"
        size=$(stat -c%s "$file") || return
        oras manifest push "$repo@$manifest" "$file" || return
        uploaded=$((uploaded+size))
    done <<< "$list"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    trusted_run
    if [[ $# == 1 && $1 == check ]]; then exit; fi
    if [[ $1 == verify ]]; then
        platform=$(jq -er .arch "$2")
        edition=$(jq -er .image "$2")
        repos=$(repositories_for "$edition")
        mkdir -p "$3"
        tmp=$(mktemp -d -- "$3/verify.XXXXXX")
        trap 'cleanup_registry "$?"' EXIT
        begin_phase registry_readback
        while IFS= read -r destination; do
            verify_record "$destination" "$edition" "$2" "$tmp/ledger"
        done <<< "$repos"
        exit
    fi
    [[ $1 == stage && ($2 == amd64 || $2 == arm64) ]]
    tmp=$(mktemp -d)
    trap 'cleanup_registry "$?"' EXIT
    platform=$2 out=$3
    records="$out/records-$platform.json"
    rm -f "$records"
    begin_phase registry_stage
    files=()
    for edition in "${editions[@]}"; do
        file="$out/$edition/record.json"
        jq -es --arg edition "$edition" --arg arch "$platform" \
            'length==1 and .[0].image==$edition and .[0].arch==$arch' "$file" >/dev/null || {
            echo "Invalid staging record for $edition/$platform: $file" >&2
            exit 1
        }
        files+=("$file")
    done
    for edition in "${editions[@]}"; do
        repos=$(repositories_for "$edition")
        while IFS= read -r destination; do
            upload_graph "$destination" "$out/$edition"
        done <<< "$repos"
    done
    end_phase 0
    begin_phase registry_readback
    for edition in "${editions[@]}"; do
        repos=$(repositories_for "$edition")
        while IFS= read -r destination; do
            verify_record "$destination" "$edition" "$out/$edition/record.json" "$tmp/ledger"
        done <<< "$repos"
    done
    end_phase 0
    records_tmp=$(mktemp "$records.XXXXXX")
    jq -s '.' "${files[@]}" > "$records_tmp"
    mv "$records_tmp" "$records"
fi
