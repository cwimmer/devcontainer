pin_fixture() { printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/Dockerfile"; }
pin() { (cd "$BATS_TEST_TMPDIR" && bash "$CI_SCRIPTS/updatecli-version.sh" Dockerfile); }

native_fixture() {
    local edition id
    export F ARCH=$1 FAULT=$2 EVENTS OUT PARENT='' V1 V2 V1_PIN V2_PIN
    F=$(mktemp -d "$BATS_TEST_TMPDIR/native.XXXX")
    OUT="$F/out"
    EVENTS="$F/events"
    mkdir "$F/bin"
    cp "$REPO_ROOT/tests/test_helper/native-docker.bash" "$F/bin/docker"
    chmod +x "$F/bin/docker"
    export PATH="$F/bin:$PATH" GITHUB_WORKSPACE="$REPO_ROOT"
    V1_PIN=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$REPO_ROOT/Dockerfile.OpenCode")
    V2_PIN=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$REPO_ROOT/Dockerfile.OpenCode2")
    for edition in base opencode1 opencode2; do
        oci_fixture "$ARCH" ok "$edition" "$PARENT"
        id=$(jq -r '.manifests[1].digest' "$layout/index.json")
        record "$ARCH" "$edition" | jq '[{Id:.manifest.digest,Os:"linux",Architecture:.arch,
            RootFS:{Layers:.diff_ids}}]' > "$F/$id.json"
        mv "$layout" "$F/$edition"
        case $edition in
            base) PARENT=$id ;;
            opencode1) V1=$id ;;
            opencode2) V2=$id ;;
        esac
    done
}

native() { bash "$CI_SCRIPTS/native.sh" "$ARCH" "$OUT" "$1"; }

registry_fixture() {
    local log
    unset CORRUPT FAIL_TAG DENY LOSE_REPLY FAIL_READ_AFTER_WRITE MISSING_LIVE
    export REG GITHUB_REF=refs/heads/main GITHUB_EVENT_NAME=push GITHUB_REPOSITORY=cwimmer/devcontainer
    REG=$(mktemp -d "$BATS_TEST_TMPDIR/registry.XXXX") || return
    mkdir "$REG/bin" "$REG/repos" || return
    for log in tags manifest.reads blob.reads manifest.writes blob.writes descriptor.lookups live.misses summary; do
        : > "$REG/$log" || return
    done
    cp "$REPO_ROOT/tests/test_helper/native-oras.bash" "$REG/bin/oras" || return
    chmod +x "$REG/bin/oras" || return
    export PATH="$REG/bin:$PATH" GITHUB_STEP_SUMMARY="$REG/summary"
}

family_fixture() {
    local edition parent='' input_parent
    export OUT="$REG/$1" ARCH=$1
    for edition in base opencode1 opencode2; do
        mkdir -p "$OUT/$edition"
        input_parent=$parent
        if [[ $edition == opencode1 && -n ${2-} ]]; then input_parent=$2; fi
        oci_fixture "$ARCH" ok "$edition" "$input_parent"
        record "$ARCH" "$edition" > "$OUT/$edition/record.json"
        mv "$layout" "$OUT/$edition/oci"
        parent=$(jq -r .manifest.digest "$OUT/base/record.json")
    done
}

stage() { bash "$CI_SCRIPTS/registry.sh" stage "$ARCH" "$OUT"; }

graph_object() {
    local dir=$1 attestation
    case $2 in
        manifest) jq -er '.manifest.digest' "$dir/record.json" ;;
        config) jq -er '.config.digest' "$dir/record.json" ;;
        layer) jq -er '.layers[0].digest' "$dir/record.json" ;;
        attestation) jq -er '.attestations[0].digest' "$dir/record.json" ;;
        statement)
            attestation=$(graph_object "$dir" attestation) || return
            jq -er '.layers[0].digest' "$dir/oci/blobs/sha256/${attestation#*:}"
            ;;
    esac
}

edit_stage_record() {
    local file="$OUT/$1/record.json"
    jq "$2" "$file" > "$file.new" && mv "$file.new" "$file"
}

override_oras_reply() {
    export OVERRIDE_COMMAND=$*
    mv "$REG/bin/oras" "$REG/bin/oras-double"
    cat > "$REG/bin/oras" <<'SH'
#!/usr/bin/env bash
if [[ $* == "$OVERRIDE_COMMAND" ]] &&
    { [[ -z ${OVERRIDE_UNTIL_WRITE:-} ]] || ! grep -Fxq "$OVERRIDE_UNTIL_WRITE" "$REG/tags"; }; then
    printf '%s' "${LOOKUP_STDOUT:-}"
    if (( LOOKUP_STATUS )); then
        printf '%s\n' "$LOOKUP_REPLY" >&2
    else
        printf '%s\n' "$LOOKUP_REPLY"
    fi
    exit "$LOOKUP_STATUS"
fi
exec "$0-double" "$@"
SH
    chmod +x "$REG/bin/oras"
}

copy_release_inputs() {
    local from=$1 to=$2 arch
    cp -R "$from/repos" "$to/" || return
    for arch in amd64 arm64; do
        cp "$from/records-$arch.json" "$to/" || return
        mkdir "$to/$arch" || return
        cp "$from/$arch/records-$arch.json" "$to/$arch/" || return
    done
}

seed_release_inputs() (
    local seed=$1 arch edition tag candidate
    registry_fixture || return
    for arch in amd64 arm64; do
        family_fixture "$arch" || return
        stage || return
        cp "$OUT/records-$arch.json" "$REG/" || return
    done
    while read -r edition tag; do
        jq -s --arg edition "$edition" '
            (add | map(select(.image==$edition))) as $records |
            {schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
             manifests:(($records | map(.manifest)) + [$records[].attestations[]]),
             annotations:{"org.opencontainers.image.revision":"2222222222222222222222222222222222222222",
                          "io.cwimmer.run-id":"80","io.cwimmer.run-number":"8"}}
        ' "$REG"/records-{amd64,arm64}.json > "$REG/repos/devcontainer/$tag" || return
    done <<'TAGS'
base latest
opencode1 opencode
opencode2 opencode2
TAGS
    candidate=$(mktemp -d "$BATS_TEST_TMPDIR/release-seed.XXXXXX") || return
    copy_release_inputs "$REG" "$candidate" || return
    mv -T "$candidate" "$seed" || [[ -d $seed ]]
)

release_fixture() {
    local seed="$BATS_FILE_TMPDIR/release-inputs"
    registry_fixture || return
    export GH_TOKEN=test HEAD_SHA=$GITHUB_SHA
    cat > "$REG/bin/gh" <<'SH'
#!/usr/bin/env bash
[[ $* == "api repos/cwimmer/devcontainer/commits/main --jq .sha" ]] || exit 2
if [[ -e $REG/first-head ]]; then
    echo "${NEXT_SHA:-$HEAD_SHA}"
else
    touch "$REG/first-head"
    echo "$HEAD_SHA"
fi
SH
    chmod +x "$REG/bin/gh"
    # The cached seed and every release case own independent copies.
    [[ -d $seed ]] || seed_release_inputs "$seed" || return
    copy_release_inputs "$seed" "$REG"
}

promote() { bash "$CI_SCRIPTS/release.sh" "$REG"; }

edit_registry_index() {
    local file="$REG/repos/$1"
    jq "$2" "$file" > "$file.new" && mv "$file.new" "$file"
}

older_same_sha() {
    local arch
    mkdir "$REG/old"
    for arch in amd64 arm64; do
        jq 'map(.run_id="90"|.run_number="9")' "$REG/records-$arch.json" > "$REG/old/records-$arch.json"
    done
    GITHUB_RUN_ID=90 GITHUB_RUN_NUMBER=9 bash "$CI_SCRIPTS/release.sh" "$REG/old"
}

workflow_check() {
    jq -e -L "$REPO_ROOT/tests/test_helper" -f "$REPO_ROOT/tests/test_helper/native-workflow.jq" "$1"
}

composite_check() (
    set -o pipefail
    local contract
    contract=$(cat <<'JQ'
      include "action-refs";
      "native-image" as $where |
      .runs.steps as $s |
      if ($s[4]|require_action("docker/login-action"; $where)) and
      ($s[6]|require_action("actions/upload-artifact"; $where)) and
      ($s|consistent_refs($where)) and
      $s[2].id=="build_native" and $s[2].env=={
        TRUSTED:"${{ inputs.trusted }}", FRESH:"${{ inputs.fresh }}",
        ARCH:"${{ inputs.arch }}", OUT:"${{ runner.temp }}/native"} and
      ($s[2].run|contains("select-cache.sh \"$TRUSTED\" \"$FRESH\"")) and
      ($s|length)==7 and all($s[]; (has("continue-on-error")|not)) and
      all($s[:3][]; has("if")|not) and
      all($s[3:][]; .if=="inputs.trusted == 'true'") and
      $s[5].run=="bash scripts/ci/registry.sh stage \"$ARCH\" \"$RUNNER_TEMP/native\"" and
      $s[6].with.name=="native-${{ github.run_id }}-${{ inputs.arch }}" and
      $s[6].with["if-no-files-found"]=="error"
      then true else error("\($where): build, trusted staging or upload contract") end
JQ
    )
    jq -e -L "$REPO_ROOT/tests/test_helper" "$contract" "$1"
)

action_fixture() {
    local check=$1 filter=$2 source fixture
    case $check in
        workflow_check) source=$WORKFLOW_JSON ;;
        composite_check) source=$COMPOSITE_JSON ;;
        *) echo "unknown action fixture check: $check" >&2; return 2 ;;
    esac
    fixture=$(mktemp "$BATS_TEST_TMPDIR/action.XXXXXX.json") || return 2
    if ! jq -e ". as \$original | [($filter)] |
        if length == 1 and (.[0]|type == \"object\") and .[0] != \$original
        then .[0] else error(\"expected one changed object\") end" "$source" > "$fixture"; then
        echo "could not prepare action fixture from $source" >&2
        return 2
    fi
    "$check" "$fixture"
}

composite_run() {
    jq -er '[.runs.steps[]|select(.id=="build_native")] |
      if length==1 then .[0].run else error("expected one build_native step") end' \
      "$COMPOSITE_JSON"
}

# Interpret only the previously allowlisted expressions, without shell eval.
gate() {
    local job=$1 event=$2 ref=$3 source=$4 trusted=$5 build=$6 cancelled=$7 condition
    condition=$(jq -er --arg key "$job" '.jobs[$key].if' "$GATES") || return 1
    condition=${condition:4:${#condition}-7}
    condition=${condition//'!cancelled()'/'(.cancelled|not)'}
    condition=${condition//'always()'/true}
    if [[ $condition == '!('* ]]; then condition="(${condition:1}|not)"; fi
    condition=${condition//github./.github.}
    condition=${condition//needs./.needs.}
    condition=${condition//\'/\"}
    condition=${condition//'&&'/and}
    condition=${condition//"||"/or}
    jq -nr --arg ev "$event" --arg ref "$ref" --arg src "$source" --arg tr "$trusted" \
        --arg b "$build" --argjson c "$cancelled" \
        '{github:{event_name:$ev,ref:$ref},needs:{source:{result:$src},trusted:{result:$tr},
          build:{result:$b}},cancelled:$c} | '"$condition"
}

# Write actual bytes, then construct their descriptor. Mutations below therefore
# exercise the graph checks, not just the outermost checksum.
fixture_blob() {
    local tmp hash
    tmp=$(mktemp "$BATS_TEST_TMPDIR/blob.XXXXXX")
    cat > "$tmp"
    hash=$(sha256sum < "$tmp" | cut -c1-64)
    jq -cn --arg t "$1" --arg h "sha256:$hash" --argjson n "$(stat -c%s "$tmp")" \
        '{mediaType:$t,digest:$h,size:$n}'
    mv "$tmp" "$layout/blobs/sha256/$hash"
}

oci_fixture() {
    local arch=$1 fault=${2:-ok} edition=${3:-base} parent=${4:-}
    local layer diff config manifest subject statement attestation ac platform layers
    local mt=application/vnd.oci.image.manifest.v1+json
    export layout
    layout=$(mktemp -d "$BATS_TEST_TMPDIR/layout.XXXXXX")
    mkdir -p "$layout/blobs/sha256"
    echo '{"imageLayoutVersion":"1.0.0"}' > "$layout/oci-layout"
    layer=$(echo "base $arch" | fixture_blob application/vnd.oci.image.layer.v1.tar)
    layers="[$layer]"
    if [[ $edition != base ]]; then
        layers="[$layer,$(echo "$edition" | fixture_blob application/vnd.oci.image.layer.v1.tar)]"
    fi
    diff=$(jq -c 'map(.digest)' <<< "$layers")
    [[ $fault != layer-order ]] || diff='["sha256:bad"]'
    [[ $fault != wrong-arch ]] || arch=mips
    platform=$(jq -cn --arg a "$arch" '{os:"linux",architecture:$a}')
    [[ $fault != wrong-config ]] || arch=s390x
    config=$(jq -cn --arg a "$arch" --argjson d "$diff" --arg fault "$fault" --arg edition "$edition" \
        '{architecture:$a,os:(if $fault=="wrong-os" then "windows" else "linux" end),
          rootfs:{type:"layers",diff_ids:$d}} |
          if $fault=="missing-edition" then .
          else .config.Labels["io.cwimmer.edition"]=(if $fault=="inherited-base" then "base" else $edition end)
          end' | fixture_blob application/vnd.oci.image.config.v1+json)
    manifest=$(jq -cn --arg t "$mt" --argjson c "$config" --argjson l "$layers" \
        '{schemaVersion:2,mediaType:$t,config:$c,layers:$l}' | fixture_blob "$mt" |
        jq -c --argjson p "$platform" '.platform=$p')
    subject=$(jq -r '.digest[7:]' <<< "$manifest")
    [[ $fault != foreign-subject ]] || subject=another
    statement=$(jq -cn --arg s "$subject" --arg p "${parent#sha256:}" \
        '{_type:"https://in-toto.io/Statement/v0.1",subject:[{digest:{sha256:$s}}],
          predicateType:"https://slsa.dev/provenance/v1",
          predicate:{buildDefinition:{resolvedDependencies:[{uri:"pkg:oci/base",digest:{sha256:$p}}]}}}' |
        fixture_blob application/vnd.in-toto+json)
    local artifact='{}' payload='{}'
    if [[ $fault == artifact* ]]; then
        [[ $fault != artifact-nonempty ]] || payload='[]'
        ac=$(printf %s "$payload" | fixture_blob application/vnd.oci.empty.v1+json)
        artifact=$(jq -cn --argjson m "$manifest" --arg f "$fault" \
            '{artifactType:"application/vnd.docker.attestation.manifest.v1+json",
              subject:($m | del(.platform))} |
             if $f=="artifact-foreign" then .subject.size+=1 else . end')
    else
        ac=$(jq -cn --argjson s "$statement" '{os:"unknown",architecture:"unknown",
            rootfs:{type:"layers",diff_ids:[$s.digest]}}' | fixture_blob application/vnd.oci.image.config.v1+json)
    fi
    attestation=$(jq -cn --arg t "$mt" --argjson c "$ac" --argjson s "$statement" --argjson a "$artifact" \
        '{schemaVersion:2,mediaType:$t,config:$c,layers:[$s]} + $a' | fixture_blob "$mt" |
        jq -c --argjson m "$manifest" '.platform={os:"unknown",architecture:"unknown"} |
        .annotations={"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":$m.digest}')
    jq -n --argjson a "$attestation" --argjson m "$manifest" --arg f "$fault" \
        '{schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",manifests:[$a,$m]} |
        if $f=="size" then .manifests[1].size+=1
        elif $f=="digest" then .manifests[1].digest="sha256:../bad"
        elif $f=="missing-provenance" then .manifests=[$m]
        elif $f=="fake-unknown" then del(.manifests[0].annotations)
        elif $f=="extra-runnable" then .manifests+=[$m] else . end' > "$layout/index.json"
}

record() { bash "$CI_SCRIPTS/oci.sh" record "$layout" "${2:-base}" "${1:-amd64}"; }

identity_fixture() {
    export STORE="$BATS_TEST_TMPDIR/store" BASE_RECORD="$BATS_TEST_TMPDIR/base.json"
    mkdir -p "$STORE/bin"
    oci_fixture amd64
    record > "$BASE_RECORD"
    cat > "$STORE/bin/docker" <<'SH'
#!/usr/bin/env bash
set -eu
case $1 in
    load) tar -xf - -C "$STORE" index.json ;;
    image) cat "$STORE/inspect" ;;
    *) exit 42 ;;
esac
SH
    cat > "$STORE/bin/sudo" <<'SH'
#!/usr/bin/env bash
cat "$STORE/index"
SH
    chmod +x "$STORE/bin/"*
    export PATH="$STORE/bin:$PATH"
}

load_id() {
    local id
    jq --arg k "$1" '{schemaVersion:2,mediaType:"application/vnd.oci.image.index.v1+json",
        manifests:(if $k=="duplicate-native" then [.manifest,.manifest]
          elif $k=="platformless" then [.manifest,(.manifest|del(.platform))]
          elif $k=="nested-index" then [.manifest,.root] else [.manifest] end)}' \
        "$BASE_RECORD" > "$STORE/index"
    case $1 in
        config|manifest) id=$(jq -r ".$1.digest" "$BASE_RECORD") ;;
        *) id=sha256:$(sha256sum < "$STORE/index" | cut -c1-64) ;;
    esac
    [[ $1 != unknown-id ]] || id=sha256:bad
    [[ $1 != missing-index-bytes ]] || rm "$STORE/index"
    jq --arg id "$id" --arg k "$1" '[{Id:$id,Os:"linux",
        Architecture:(if $k=="wrong-platform" then "arm64" else .arch end),
        RootFS:{Layers:(if $k=="wrong-diff-ids" then [] else .diff_ids end)}}]' \
        "$BASE_RECORD" > "$STORE/inspect"
    bash "$CI_SCRIPTS/identity.sh" load "$layout" "$BASE_RECORD"
}
