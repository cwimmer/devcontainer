#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=scripts/ci/registry.sh
source "$(dirname "$0")/registry.sh"
trusted_run
: "${GH_TOKEN:?missing GH_TOKEN}"
records=$1
platform=multi
tmp=$(mktemp -d)
active_ref=
changed=()
pending=()
declare -A expected_digest=() edition_for=()

finish() {
    local status=$?
    if ((status)); then
        echo "Release failed in $phase${active_ref:+ for $active_ref}${failed_digest:+ at $failed_digest}. Changed: ${changed[*]:-none}. Pending or uncertain: ${pending[*]:-none}." \
            >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    fi
    cleanup_registry "$status"
}
trap finish EXIT

check_head() {
    local current
    current=$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)
    [[ $current =~ ^[0-9a-f]{40}$ ]]
    if [[ $current != "$GITHUB_SHA" ]]; then
        echo "Skipping superseded commit $GITHUB_SHA"
        exit 0
    fi
}

set_active_ref() {
    active_ref=$1
    active_repository=${active_ref%:*}
    failed_digest=
}

verify_family() {
    local arch edition base_record base_digest ref
    for arch in amd64 arm64; do
        while IFS=$'\t' read -r edition ref; do
            set_active_ref "$ref"
            # verify_record and the OCI walker rely on errexit.
            verify_record "${ref%:*}" "$edition" "$tmp/$edition-$arch" "$tmp/ledger"
        done <<< "$refs"
        base_record="$tmp/base-$arch"
        base_digest=$(jq -er .manifest.digest "$base_record")
        for edition in opencode1 opencode2; do
            set_active_ref "${primary_repo[$edition]}:${primary_tag[$edition]}"
            bash "$here/identity.sh" ancestry "$base_record" "$tmp/$edition-$arch" "$base_digest"
        done
    done
}

current_run_number() {
    jq -ers '
      def descriptor:
        .mediaType=="application/vnd.oci.image.manifest.v1+json" and
        (.digest | test("\\Asha256:[0-9a-f]{64}\\z")) and
        (.size | type=="number" and .>0 and floor==.) and
        (.platform | (.os | type=="string" and length>0) and
          (.architecture | type=="string" and length>0));
      def runnable($arch):
        [.manifests[] | select(.platform.os=="linux" and .platform.architecture==$arch)] |
        length==1 and .[0].annotations["vnd.docker.reference.type"]==null;
      if length!=1 then error("expected one OCI index") else .[0] end |
      if .schemaVersion!=2 or .mediaType!="application/vnd.oci.image.index.v1+json" or
         (.manifests | type!="array" or (all(.[]; descriptor)|not)) or
         (runnable("amd64") and runnable("arm64") | not)
      then error("expected an OCI index with one Linux manifest per platform")
      elif .annotations["org.opencontainers.image.revision"]==$ENV.GITHUB_SHA then
        .annotations["io.cwimmer.run-number"] |
        if type=="string" and test("\\A(0|[1-9][0-9]*)\\z") then .
        else error("invalid run number on existing index") end
      else "0" end' "$1"
}

readback_tag() {
    local ref=$1 edition=$2
    oras manifest fetch "$ref" > "$tmp/actual"
    downloaded=$((downloaded+$(stat -c%s "$tmp/actual")))
    if ! cmp -s "$tmp/$edition" "$tmp/actual"; then
        echo "Unexpected index bytes for $ref; expected ${expected_digest[$edition]}" >&2
        return 1
    fi
}

# All five tags are protected by the same Actions concurrency group.
check_head
begin_phase release_preflight
refs=$(promotion_refs)
# Verify the same record snapshot used to prepare the indexes.
cp -- "$records"/records-{amd64,arm64}.json "$tmp/"
jq -ne --slurpfile amd64 "$tmp/records-amd64.json" --slurpfile arm64 "$tmp/records-arm64.json" \
    -f "$here/release.jq" > "$tmp/indexes"
for edition in "${editions[@]}"; do
    jq -ceS --arg edition "$edition" '.[$edition]' "$tmp/indexes" > "$tmp/$edition"
    hash=$(sha256sum < "$tmp/$edition")
    expected_digest[$edition]="sha256:${hash%% *}"
    for arch in amd64 arm64; do
        jq -ec --arg edition "$edition" '.[]|select(.image==$edition)' \
            "$tmp/records-$arch.json" > "$tmp/$edition-$arch"
    done
done
verify_family

superseded=false
while IFS=$'\t' read -r edition ref; do
    set_active_ref "$ref"
    edition_for[$ref]=$edition
    if oras manifest fetch "$ref" > "$tmp/old" 2>"$tmp/error"; then
        downloaded=$((downloaded+$(stat -c%s "$tmp/old")))
        previous=$(current_run_number "$tmp/old")
        # Compare canonical decimal strings without integer overflow.
        if [[ ${#previous} -gt ${#GITHUB_RUN_NUMBER} ||
            (${#previous} -eq ${#GITHUB_RUN_NUMBER} && $previous > $GITHUB_RUN_NUMBER) ]]; then
            superseded=true
        fi
        if cmp -s "$tmp/$edition" "$tmp/old"; then continue; fi
    else
        status=$?
        error=$(<"$tmp/error")
        # ORAS 1.3.0 wraps a manifest GET 404 with the original reference.
        missing="Error response from registry: failed to fetch the content of \"$ref\": $ref: not found"
        if [[ $edition == base || $ref != "${primary_repo[$edition]}:${primary_tag[$edition]}" ||
            $status != 1 || -s $tmp/old ||
            ($error != "$missing" && $error != "Error response from registry: $ref: not found") ]]; then
            printf '%s\n' "$error" >&2
            exit 1
        fi
    fi
    pending+=("$ref")
done <<< "$refs"
if [[ $superseded == true ]]; then
    echo "Skipping superseded run $GITHUB_RUN_NUMBER"
    exit 0
fi
check_head
end_phase 0

begin_phase tag_promotion
while ((${#pending[@]})); do
    ref=${pending[0]}
    edition=${edition_for[$ref]}
    set_active_ref "$ref"
    oras manifest push "$ref" "$tmp/$edition"
    uploaded=$((uploaded+$(stat -c%s "$tmp/$edition")))
    readback_tag "$ref" "$edition"
    changed+=("$ref")
    pending=("${pending[@]:1}")
done
end_phase 0

begin_phase release_verification
while IFS=$'\t' read -r edition ref; do
    set_active_ref "$ref"
    readback_tag "$ref" "$edition"
done <<< "$refs"
verify_family
end_phase 0
