#!/usr/bin/env bats
load ../test_helper/common
load ../test_helper/native-ci
load_bats_helpers

setup() {
    bats_require_minimum_version 1.5.0
    export CI_SCRIPTS="$REPO_ROOT/scripts/ci"
    export GITHUB_RUN_ID=100 GITHUB_RUN_NUMBER=10 GITHUB_SHA=0123456789012345678901234567890123456789
}

@test "record selects runnable descriptor not first entry" {
    for arch in amd64 arm64; do
        oci_fixture "$arch"
        run record "$arch"
        assert_success
        jq -e --arg a "$arch" '.image=="base" and .manifest.platform.architecture==$a and
          (.attestations|length)==1 and .config.digest != .manifest.digest' <<< "$output"
    done
}

@test "the attested config binds the edition independently of the record" {
    for arch in amd64 arm64; do
        oci_fixture "$arch" ok opencode1
        run record "$arch" opencode1
        assert_success
        jq -e '.image=="opencode1"' <<< "$output"
        run record "$arch" opencode2
        assert_failure
        assert_output --partial 'edition mismatch'
        for fault in missing-edition inherited-base; do
            oci_fixture "$arch" "$fault" opencode2
            run record "$arch" opencode2
            assert_failure
            assert_output --partial 'edition mismatch'
        done
    done
}

@test "record accepts BuildKit OCI artifact provenance only for the selected image and empty config" {
    oci_fixture arm64 artifact
    run record arm64
    assert_success
    jq -e '.attestations[0].annotations["vnd.docker.reference.digest"] == .manifest.digest' <<< "$output"
    for fault in artifact-foreign artifact-nonempty; do
        oci_fixture arm64 "$fault"
        run record arm64
        assert_failure
    done
}

@test "reject untrusted graph" {
    for fault in size digest wrong-os wrong-arch extra-runnable wrong-config layer-order missing-provenance foreign-subject fake-unknown; do
        oci_fixture amd64 "$fault"
        run record
        assert_failure
    done
}

@test "load binds config manifest and index IDs and rejects uncertain selections" {
    identity_fixture
    for kind in config manifest store-index; do
        run load_id "$kind"
        assert_success
        assert_output "$(jq -r '.[0].Id' "$STORE/inspect")"
    done
    for kind in unknown-id duplicate-native platformless nested-index wrong-platform wrong-diff-ids missing-index-bytes; do
        run load_id "$kind"
        assert_failure
    done
}

@test "children require both the verified base context and its ordered layers" {
    identity_fixture
    parent=$(jq -r .manifest.digest "$BASE_RECORD")
    oci_fixture amd64 ok opencode1 "$parent"
    record amd64 opencode1 > "$STORE/child"
    local -a check=(bash "$CI_SCRIPTS/identity.sh" ancestry "$BASE_RECORD" "$STORE/child")
    run "${check[@]}" "$parent"
    assert_success
    run "${check[@]}" sha256:other
    assert_failure
    for edit in '.layers |= reverse' '.materials=[]' '.diff_ids[0]="wrong"' \
        '.image="latest"' '.arch="arm64"' '.run_id="other"' '.run_number="other"' '.sha="other"'; do
        jq "$edit" "$STORE/child" > "$STORE/wrong"
        run bash "$CI_SCRIPTS/identity.sh" ancestry "$BASE_RECORD" "$STORE/wrong" "$parent"
        assert_failure
    done
}

@test "native children overlap only after base success; cache hits never skip v1" {
    for arch in amd64 arm64; do
        native_fixture "$arch" cache-hit
        run native read
        assert_success
        jq -es --arg id "$V1" --arg arch "$arch" '
          [.[] | select(.argv[:2]==["buildx","build"]) | .argv[] |
            select(startswith("type=gha,version=2,scope="))] | sort ==
            (["base","opencode1","opencode2"] | map("type=gha,version=2,scope=native-\($arch)-"+.))' "$EVENTS"
        jq -es --arg id "$V1" 'any(.[]; .argv==["run","--rm","--pull=never",$id,"opencode","--version"])
          and all(.[]; .argv|all(.[]; startswith("--cache-to")|not))' "$EVENTS"
        for edition in base opencode1 opencode2; do
            [[ -s $OUT/$edition/record.json ]]
            assert_output --regexp "$edition seconds=[0-9]+ cache_hits=1"
        done
    done
}

@test "native base verification selects the checkout BATS pin" {
    native_fixture amd64 base-failed
    export GITHUB_WORKSPACE="$F/checkout"
    mkdir "$GITHUB_WORKSPACE"
    echo 'ARG BATS_VERSION=9.8.7' > "$GITHUB_WORKSPACE/Dockerfile"
    # Stop after recording the base invocation; no variant recipes are needed.
    run native read
    assert_failure
    jq -es 'any(.[]; .argv[0]=="run" and
        (.argv | index(["-e","ASDF_BATS_VERSION=9.8.7"]) != null))' "$EVENTS"
}

@test "a failed base blocks variants and either failed worker fails the job" {
    native_fixture arm64 base-failed
    run native fresh
    assert_failure
    [[ ! -e $F/opencode1.started && ! -e $F/opencode2.started ]]
    for FAULT in child-build-failed v1-wrong-version v2-failed; do
        OUT="$F/out-$FAULT" run native write
        assert_failure
        [[ -f $F/base-pass ]]
    done
    for FAULT in v1-missing v1-nonzero v1-empty; do
        run bash "$CI_SCRIPTS/verify-v1.sh" "$V1" "$REPO_ROOT/Dockerfile.OpenCode"
        assert_failure
    done
}

@test "equal tags and shared digests have independent package namespaces" {
    registry_fixture
    a=ghcr.io/cwimmer/devcontainer
    b=$a-opencode1
    echo one > "$REG/one"
    echo two > "$REG/two"
    oras manifest push "$a:latest" "$REG/one"
    oras manifest push "$b:latest" "$REG/two"
    run oras manifest fetch "$a:latest"
    assert_success
    assert_output one
    run oras manifest fetch "$b:latest"
    assert_success
    assert_output two
    d=sha256:$(sha256sum < "$REG/one" | cut -d' ' -f1)
    oras blob push "$a@$d" "$REG/one"
    run oras blob fetch --descriptor "$b@$d"
    assert_failure
    assert_output --partial 'not found'
}

@test "a live blob miss requires all five distinct tag writes and only affects the selected descriptor" {
    registry_fixture
    local a=ghcr.io/cwimmer/devcontainer b=ghcr.io/cwimmer/devcontainer-opencode1 digest
    echo one > "$REG/body"
    digest=sha256:$(sha256sum < "$REG/body" | cut -d' ' -f1)
    oras blob push "$a@$digest" "$REG/body"
    oras blob push "$b@$digest" "$REG/body"
    MISSING_LIVE="$a@$digest" run oras blob fetch --descriptor "$a@$digest"
    assert_success
    printf '%s\n' "$a:latest" "$a:opencode" "$a:opencode2" "$b:latest" "$b:latest" > "$REG/tags"
    MISSING_LIVE="$a@$digest" run oras blob fetch --descriptor "$a@$digest"
    assert_success
    echo ghcr.io/cwimmer/devcontainer-opencode2:latest >> "$REG/tags"
    MISSING_LIVE="$a@$digest" run oras blob fetch --descriptor "$a@$digest"
    assert_failure
    assert_output --partial 'not found'
    MISSING_LIVE="$a@$digest" run oras blob fetch --descriptor "$b@$digest"
    assert_success
    MISSING_LIVE="$a@$digest" run oras blob fetch --output - "$a@$digest"
    assert_success
    assert_output one
    assert_equal "$(cat "$REG/live.misses")" "$a@$digest"
    run oras blob fetch --descriptor "$a@$digest"
    assert_success
}

@test "stage writes exactly digest destinations, verifies and reuses shared blobs" {
    registry_fixture
    family_fixture amd64
    run stage
    assert_success
    jq -e 'map(.image)|sort==["base","opencode1","opencode2"]' "$OUT/records-amd64.json"
    local edition package oci digest
    while read -r edition package; do
        oci="$OUT/$edition/oci"
        jq -r --arg repo "ghcr.io/cwimmer/$package" \
            '.manifests[].digest|$repo+"@"+.' "$oci/index.json" >> "$REG/expected.manifests"
        while read -r digest; do
            jq -r --arg repo "ghcr.io/cwimmer/$package" \
                '(.config,.layers[]).digest|$repo+"@"+.' "$oci/blobs/sha256/${digest#*:}" \
                >> "$REG/expected.blobs"
        done < <(jq -r '.manifests[].digest' "$oci/index.json")
    done <<'DESTINATIONS'
base devcontainer
opencode1 devcontainer-opencode1
opencode1 devcontainer
opencode2 devcontainer-opencode2
opencode2 devcontainer
DESTINATIONS
    diff -u <(sort "$REG/expected.manifests") <(sort "$REG/manifest.writes")
    diff -u <(sort "$REG/expected.manifests") <(sort "$REG/manifest.reads")
    diff -u <(sort -u "$REG/expected.blobs") <(sort "$REG/blob.writes")
    diff -u <(sort -u "$REG/expected.blobs") <(sort "$REG/blob.reads")
    grep -q registry_stage "$GITHUB_STEP_SUMMARY"
    grep -q registry_readback "$GITHUB_STEP_SUMMARY"
}

@test "staging repairs a shared layer missing in only one child package" {
    registry_fixture
    family_fixture amd64
    stage
    d=$(jq -r '.layers[0].digest' "$OUT/base/record.json")
    rm "$REG/repos/devcontainer-opencode1/$d"
    : > "$REG/blob.writes"
    : > "$REG/blob.reads"
    stage
    assert_equal "$(cat "$REG/blob.writes")" "ghcr.io/cwimmer/devcontainer-opencode1@$d"
    for p in devcontainer devcontainer-opencode1 devcontainer-opencode2; do
        assert_equal "$(grep -Fxc "ghcr.io/cwimmer/$p@$d" "$REG/blob.reads")" 1
    done
    jq -e 'map(.image)|sort==["base","opencode1","opencode2"]' "$OUT/records-amd64.json"
}

@test "untrusted events never write" {
    registry_fixture
    family_fixture amd64
    for GITHUB_EVENT_NAME in pull_request pull_request_target workflow_dispatch; do
        run stage
        assert_failure
    done
    export GITHUB_EVENT_NAME=push
    local payload="$REG/payload" edit
    cp "$GITHUB_EVENT_PATH" "$payload"
    for edit in '.forced=true' '.deleted=true' '.created=true' 'del(.deleted)' \
        '.created="false"' '.repository.full_name="someone/devcontainer"' '.ref="refs/tags/v1.0.0"' \
        '.after=.before'; do
        jq "$edit" "$payload" > "$GITHUB_EVENT_PATH"
        run stage
        assert_failure
    done
    [[ ! -s $REG/manifest.writes && ! -s $REG/blob.writes ]]
}

@test "corrupted objects in a primary child graph prevent staging records" {
    local object digest ref
    for object in manifest config layer attestation statement; do
        registry_fixture
        family_fixture amd64
        digest=$(graph_object "$OUT/opencode2" "$object")
        ref="ghcr.io/cwimmer/devcontainer-opencode2@$digest"
        CORRUPT="$ref" run stage
        assert_failure
        assert_output --partial '"phase":"registry_readback"'
        assert_output --partial '"repository":"ghcr.io/cwimmer/devcontainer-opencode2"'
        [[ ! -e $OUT/records-amd64.json ]]
    done
}

@test "mismatched staging record IDs or architecture stop all uploads" {
    local fault
    for fault in swapped wrong-arch; do
        registry_fixture
        family_fixture amd64
        if [[ $fault == swapped ]]; then
            edit_stage_record opencode1 '.image="opencode2"'
            edit_stage_record opencode2 '.image="opencode1"'
        else
            edit_stage_record opencode2 '.arch="arm64"'
        fi
        run stage
        assert_failure
        [[ ! -s $REG/manifest.writes && ! -s $REG/blob.writes && ! -e $OUT/records-amd64.json ]]
    done
}

@test "a denied child lookup is never an upload opportunity" {
    registry_fixture
    family_fixture amd64
    d=$(jq -r '.layers[0].digest' "$OUT/base/record.json")
    target=ghcr.io/cwimmer/devcontainer-opencode2@$d
    DENY="$target" run stage
    assert_failure
    assert_output --partial '403 denied: not found'
    grep -Fx "$target" "$REG/descriptor.lookups"
    run grep -Fx "$target" "$REG/blob.writes"
    assert_failure 1
    [[ ! -e $OUT/records-amd64.json && ! -e $REG/repos/devcontainer-opencode2/$d ]]
}

@test "a blob lookup accepts the ORAS 1.3.0 absence response or a matching descriptor" {
    registry_fixture
    family_fixture amd64
    local digest target reply status
    digest=$(graph_object "$OUT/opencode2" layer)
    target="ghcr.io/cwimmer/devcontainer-opencode2@$digest"
    override_oras_reply blob fetch --descriptor "$target"
    LOOKUP_STATUS=1 LOOKUP_REPLY="Error response from registry: $target: not found" run stage
    assert_success
    [[ -f $REG/repos/devcontainer-opencode2/$digest ]]
    : > "$REG/blob.writes"

    while IFS='|' read -r status reply; do
        LOOKUP_STATUS="$status" LOOKUP_REPLY="$reply" run stage
        assert_failure
        [[ ! -s $REG/blob.writes && ! -e $OUT/records-amd64.json ]]
    done <<CASES
1|Error: not found
1|Error response from registry: $target: denied: not found
1|Error response from registry: HEAD "https://ghcr.io/v2/cwimmer/devcontainer-opencode2/blobs/$digest": response status code 403: Forbidden
1|Error: dial tcp 192.0.2.1:404: connect: network is unreachable
1|Error response from registry: ghcr.io/cwimmer/devcontainer@$digest: not found
0|{"digest":"$digest","size":0}
0|{"digest":"sha256:0000000000000000000000000000000000000000000000000000000000000000","size":11}
0|not a descriptor
CASES
}

@test "standalone verification checks both child packages and the attested edition" {
    registry_fixture
    family_fixture amd64
    stage
    local file="$OUT/opencode2/record.json" ledger="$REG/ledger"
    local legacy=ghcr.io/cwimmer/devcontainer primary=ghcr.io/cwimmer/devcontainer-opencode2
    local manifest
    manifest=$(graph_object "$OUT/opencode2" manifest)
    run bash "$CI_SCRIPTS/registry.sh" verify "$file" "$ledger"
    assert_success
    CORRUPT="$legacy@$manifest" run bash "$CI_SCRIPTS/registry.sh" verify "$file" "$ledger"
    assert_failure
    CORRUPT="$primary@$manifest" run bash "$CI_SCRIPTS/registry.sh" verify "$file" "$ledger"
    assert_failure
    cp "$REG/repos/devcontainer-opencode1"/sha256:* "$REG/repos/devcontainer-opencode2/"
    jq '.image="opencode2"' "$OUT/opencode1/record.json" > "$file"
    run bash "$CI_SCRIPTS/registry.sh" verify "$file" "$ledger"
    assert_failure
    assert_output --partial 'edition mismatch'
    edit_stage_record opencode2 '.image="latest"'
    run bash "$CI_SCRIPTS/registry.sh" verify "$file" "$ledger"
    assert_failure
}
