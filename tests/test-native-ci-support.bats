#!/usr/bin/env bats
load test_helper/common
load test_helper/native-ci
load_bats_helpers

setup_file() {
    workflow_yq=$(bash "$REPO_ROOT/scripts/ci/workflow-parser.sh" check) || return 1
    export workflow_yq
    export WORKFLOW_JSON="$BATS_FILE_TMPDIR/workflow.json" COMPOSITE_JSON="$BATS_FILE_TMPDIR/composite.json"
    "$workflow_yq" . "$REPO_ROOT/.github/workflows/image-build.yaml" > "$WORKFLOW_JSON" || return
    "$workflow_yq" . "$REPO_ROOT/.github/actions/native-image/action.yml" > "$COMPOSITE_JSON" || return
    local document
    for document in "$WORKFLOW_JSON" "$COMPOSITE_JSON"; do
        jq -se 'length == 1 and (.[0] | type == "object")' "$document" >/dev/null || return
    done
}

@test "workflow parser ignores PATH and reads YAML 1.2" {
    printf '#!/bin/bash\nexit 99\n' > "$BATS_TEST_TMPDIR/yq"
    chmod +x "$BATS_TEST_TMPDIR/yq"
    printf 'on: push\nenabled: false\n' > "$BATS_TEST_TMPDIR/spaced file.yml"
    env PATH="$BATS_TEST_TMPDIR:$PATH" "$workflow_yq" '.' "$BATS_TEST_TMPDIR/spaced file.yml" |
        jq -e '.on=="push" and .enabled==false'
}

setup() {
    bats_require_minimum_version 1.5.0
    export CI_SCRIPTS="$REPO_ROOT/scripts/ci"
    export GITHUB_RUN_ID=100 GITHUB_RUN_NUMBER=10 GITHUB_SHA=0123456789012345678901234567890123456789
}

@test "source exports only the verified svu archive with exact GitVersion" {
    cd "$BATS_TEST_TMPDIR" || return
    mkdir -p scripts/ci bin
    jq -er '.jobs.source.steps[4].run' "$WORKFLOW_JSON" > provision
    echo "[[ \$1 == setup ]]" > scripts/ci/workflow-parser.sh
    cat > svu <<'BASH'
#!/bin/bash
touch "$RUNNER_TEMP/invoked"
[[ $1 == --version ]] || exit 1
printf 'Other: 3.4.4\nGitVersion:    %s\nGitCommit: abc\n' "$VERSION"
BASH
    cat > bin/curl <<'BASH'
#!/bin/bash
[[ $1 == -fsSL && $2 == -o && $3 == "$RUNNER_TEMP/"* ]] || exit 1
cp fixture.tar.gz "$3"
BASH
    cat > bin/sha256sum <<'BASH'
#!/bin/bash
read -r digest archive
[[ $* == '-c -' && $digest == f113776c1c4c2a2a3c6e27991efaa8071aafc1ec5644fa77ff809ec69aacd5da &&
    $archive == "$RUNNER_TEMP/"* ]] && cmp fixture.tar.gz "$archive" && [[ $DIGEST == valid ]]
BASH
    chmod +x bin/* svu
    tar czf fixture.tar.gz svu
    rm svu
    export VERSION DIGEST RUNNER_TEMP GITHUB_PATH
    while read -r DIGEST VERSION; do
        RUNNER_TEMP=$(mktemp -d "$PWD/runner.XXXXXX")
        GITHUB_PATH=$RUNNER_TEMP/path
        : > "$GITHUB_PATH"
        run env PATH="$PWD/bin:$PATH" bash -e provision
        if [[ $DIGEST == valid && $VERSION == 3.4.4 ]]; then
            assert_success
            [[ $(wc -l < "$GITHUB_PATH") == 1 && -x "$(cat "$GITHUB_PATH")/svu" ]]
        else
            assert_failure
            [[ ! -s $GITHUB_PATH ]]
            if [[ $DIGEST == invalid ]]; then
                [[ ! -e $RUNNER_TEMP/invoked ]]
            fi
        fi
    done <<'CASES'
valid 3.4.4
invalid 3.4.4
valid 3.4.40
CASES
}

@test "swapping only file checks and push validation is rejected" {
    workflow_check "$WORKFLOW_JSON"
    local swapped="$BATS_TEST_TMPDIR/swapped"
    jq '.jobs.source.steps |= (.[0:5]+[.[6],.[5]]+.[7:])' "$WORKFLOW_JSON" > "$swapped"
    jq -e --slurpfile original "$WORKFLOW_JSON" '
        $original[0].jobs.source.steps as $old | .jobs.source.steps |
        length==($old|length) and .[0:5]==$old[0:5] and .[7:]==$old[7:] and
        .[5]==$old[6] and .[6]==$old[5]' "$swapped"
    run workflow_check "$swapped"
    assert_failure 5
}

@test "only the conditional main push preview may fail without blocking release" {
    workflow_check "$WORKFLOW_JSON"
    jq -e '.jobs.source.steps[7].run=="bash scripts/ci/preview-push.sh"' "$WORKFLOW_JSON"
    local edit
    for edit in \
        'del(.jobs.source.steps[7])' 'del(.jobs.source.steps[7].if)' \
        '.jobs.source.steps[7].if="always()"' \
        '.jobs.source.steps[7].if |= sub("push";"pull_request")' \
        '.jobs.source.steps[7].if |= sub("push";"workflow_dispatch")' \
        '.jobs.source.steps[7].if |= sub("main";"other")' \
        '.jobs.source.steps[7].if |= sub("checkout";"host_prerequisites")' \
        '.jobs.source.steps[7].if |= sub("failure";"skipped")' \
        '.jobs.source.steps[7].if |= sub("!cancelled";"always")' \
        '.jobs.source.steps[7].run="true"' \
        '.jobs.source.steps[7].env.VALIDATION_OUTCOME="success"' \
        'del(.jobs.source.steps[7]["continue-on-error"])' \
        'del(.jobs.source.steps[6].id)' '.jobs.source.permissions.contents="write"' \
        '.jobs.source.steps[0].with.ref="main"' '.jobs.source.steps[0].with["persist-credentials"]=true' \
        'del(.jobs.release.needs[0])'; do
        run action_fixture workflow_check "$edit"
        assert_failure 5
    done
}

@test "source and both native lanes start independently; publication requires every validation" {
    run workflow_check "$WORKFLOW_JSON"
    assert_success
    local edit
    local guard_edits=(
        # After checkout, earlier success or failure must both allow validation.
        ".jobs.source.steps[6].if=\"\${{ github.event_name == 'push' }}\""
        '.jobs.source.steps[6].if|=sub("!cancelled";"success() && !cancelled")'
        # Cancellation must stop validation, even with a successful checkout.
        '.jobs.source.steps[6].if|=sub("!cancelled\\(\\) && ";"")'
        '.jobs.source.steps[6].if|=sub("!cancelled";"always")'
        # Failed checkout must skip the driver.
        '.jobs.source.steps[6].if|=sub(" && steps.checkout.outcome == .success.";"")'
        # PRs and both trusted and read-only dispatches have no push range.
        '.jobs.source.steps[6].if|=sub("github.event_name == .push. && ";"")'
    )
    for edit in '.jobs.source.needs="native"' '.jobs.release.needs=["source"]' \
        '.jobs.source.needs="trusted"' '.jobs.native.needs="source"' '.jobs.trusted.needs="source"' \
        '.jobs.source.steps[5].run="make test_source"' \
        '.jobs.source.steps[5].run="env -u SKIP pre-commit run source-tests --all-files"' \
        '.jobs.source.steps[5].run="env -u SKIP pre-commit run"' \
        '.jobs.source.steps[5].run="pre-commit run --all-files"' \
        '.jobs.source.steps += [{run:"make test_source"}]' \
        '.jobs.source.steps[5].if="false"' '.jobs.source.steps[5]["continue-on-error"]=true' \
        'del(.jobs.source.steps[6])' 'del(.jobs.source.steps[0].id)' \
        '.jobs.source.steps[0].with["fetch-depth"]=1' 'del(.jobs.source.steps[0].with["fetch-depth"])' \
        '.jobs.source.steps[0].if="false"' '.jobs.source["continue-on-error"]=true' \
        '.jobs.source.steps += [.jobs.source.steps[6]]' \
        'del(.jobs.source.steps[6].env.CREATED)' \
        '.jobs.source.steps[6].env |= (.BEFORE=.AFTER)' \
        '.jobs.source.steps[6].env |= (.AFTER=.BEFORE)' \
        '.jobs.source.steps[6].env.CREATED |= sub("created";"deleted")' \
        'del(.jobs.source.steps[6].if)' '.jobs.source.steps[6].if="success()"' \
        '.jobs.source.steps[6].if="always()"' "${guard_edits[@]}" \
        '.jobs.source.steps[6]["continue-on-error"]=true' '.jobs.source.steps[6].run="true"' \
        '.jobs.build.needs=["native","trusted"]' '.jobs.build.steps[1].env.SOURCE="success"' \
        '.jobs.native.permissions.packages="write"' \
        '.jobs.trusted.strategy.matrix.include[1].runner="ubuntu-24.04"' \
        '.jobs.release.if="always()"' 'del(.jobs.trusted.permissions.contents)' \
        'del(.jobs.release.permissions.packages)' 'del(.jobs.release.steps[-1].env.GH_TOKEN)' \
        '.jobs.release.steps[0].with.ref="main"' 'del(.jobs.release.steps[0])' \
        'del(.jobs.release.concurrency.queue)' \
        '.jobs.release.concurrency.queue="single"' '.jobs.release.concurrency.group="other"' \
        '.jobs.release.concurrency["cancel-in-progress"]=true' '.jobs.source.steps[4].if="false"' \
        'del(.jobs.source.steps[4])' '.jobs.source.steps[4]["continue-on-error"]=true' \
        '.jobs.source.steps[4].run |= gsub("3.4.4";"")' \
        '.jobs.source.steps[4].run |= sub("[a-f0-9]{64}";"")' \
        '.jobs.source.steps[1].id=[]' '.jobs.source.steps[5].run=[]' \
        '.jobs.release.if|=sub("!cancelled\\(\\) && ";"")' \
        '.jobs.release.if|=sub("needs.source.result == .success. && ";"")' \
        '.jobs.release.if|=sub(" && needs.build.result == .success.";"")' \
        '.jobs.release.if|=sub("&&";"||")'; do
        echo "# rejected workflow edit: $edit" >&3
        run action_fixture workflow_check "$edit"
        assert_failure 5
        assert_output --partial 'jq: error'
    done
    [[ -n $edit ]]
}

@test "both downloads can change version together" {
    for tag in v99 v99.2.1; do
        run action_fixture workflow_check "(.jobs.release.steps[1,2].uses)=\"actions/download-artifact@$tag\""
        assert_success
    done
}

@test "download validation includes malformed extras and mixed tags" {
    run action_fixture workflow_check '.jobs.release.steps |= (.[0:3]+[{uses:"actions/download-artifact@main"}]+.[3:])'
    assert_failure
    assert_output --partial 'download-artifact'
    run action_fixture workflow_check '.jobs.release.steps[1].uses="actions/download-artifact@v98" | .jobs.release.steps[2].uses="actions/download-artifact@v99"'
    assert_failure
    assert_output --partial 'release: actions/download-artifact has inconsistent tags'
}

@test "workflow checkout and Updatecli setup accept stable future tags" {
    local tag
    for tag in v99 v99.2.1; do
        run action_fixture workflow_check "(.jobs[].steps[0].uses)=\"actions/checkout@$tag\""
        assert_success
        run action_fixture workflow_check ".jobs.source.steps[2].uses=\"updatecli/updatecli-action@$tag\""
        assert_success
    done
}

@test "composite login and upload accept stable future tags" {
    local tag
    for tag in v99 v99.2.1; do
        run action_fixture composite_check ".runs.steps[4].uses=\"docker/login-action@$tag\""
        assert_success
        run action_fixture composite_check ".runs.steps[6].uses=\"actions/upload-artifact@$tag\""
        assert_success
    done
}

@test "workflow rejects inconsistent checkout tags across jobs" {
    run action_fixture workflow_check '
        (.jobs[].steps[0].uses)="actions/checkout@v4" |
        .jobs.source.steps[0].uses="actions/checkout@v6"'
    assert_failure
    assert_output --partial 'actions/checkout has inconsistent tags'
}

@test "invalid action references report the action and failure class" {
    local check edit reason
    while IFS='|' read -r check edit reason; do
        run action_fixture "$check" "$edit"
        assert_failure
        assert_output --partial "$reason"
    done <<'CASES'
workflow_check|.jobs.build.steps[0].uses="fork/checkout@v6"|build: expected actions/checkout
workflow_check|.jobs.source.steps[2].uses="updatecli/updatecli-action@main"|source: updatecli/updatecli-action has invalid tag
workflow_check|.jobs.release.steps[1].uses="actions/download-artifact@v8@v9"|release: actions/download-artifact has invalid tag
workflow_check|.jobs.release.steps[2].uses="actions/download-artifact@v8\n"|release: actions/download-artifact has invalid tag
composite_check|.runs.steps[4].uses="docker/login-action@v8-rc.1"|native-image: docker/login-action has invalid tag
composite_check|.runs.steps[6].uses="actions/upload-artifact"|native-image: actions/upload-artifact has invalid tag
workflow_check|.jobs.source.steps[2].with.version="v99"|source: updatecli/updatecli-action has incorrect with.version
CASES
}

@test "download validation distinguishes count and artifact input failures" {
    local edit reason
    while IFS='|' read -r edit reason; do
        run action_fixture workflow_check "$edit"
        assert_failure
        assert_output --partial "release: actions/download-artifact $reason"
    done <<'CASES'
del(.jobs.release.steps[2])|expected 2 steps, found 1
.jobs.release.steps += [.jobs.release.steps[1]]|expected 2 steps, found 3
.jobs.release.steps[2].with=[]|requires an object for with inputs
.jobs.release.steps[2].with.name=.jobs.release.steps[1].with.name|has incorrect with.name
.jobs.release.steps[2].with.path="other"|has incorrect with.path
.jobs.release.steps[2].with.pattern="other"|has unexpected with inputs
CASES
}

@test "only selected matrix may satisfy build; actual cancellation-aware release guard" {
    workflow_check "$WORKFLOW_JSON"
    export GATES="$WORKFLOW_JSON"
    local ref=refs/heads/main event result native trusted expected
    for event in push workflow_dispatch pull_request workflow_dispatch; do
        if [[ $event == pull_request ]]; then ref=refs/heads/feature; fi
        expected=false native=success trusted=skipped
        if [[ $ref == refs/heads/main ]]; then expected=true native=skipped trusted=success; fi
        assert_equal "$(gate trusted "$event" "$ref" success success success false)" "$expected"
        assert_equal "$(gate native "$event" "$ref" success success success false)" "$([[ $expected == true ]] && echo false || echo true)"
        bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success "$native" "$trusted"
        assert_equal "$(gate release "$event" "$ref" success success success false)" "$expected"
        assert_equal "$(gate release "$event" "$ref" success success success true)" false
        for result in failure skipped cancelled; do
            assert_equal "$(gate build "$event" "$ref" "$result" "$trusted" failure false)" true
            assert_equal "$(gate release "$event" "$ref" "$result" success success false)" false
            assert_equal "$(gate release "$event" "$ref" success "$result" success false)" false
            assert_equal "$(gate release "$event" "$ref" success success "$result" false)" false
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" "$result" "$native" "$trusted"
            assert_failure
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success skipped "$result"
            assert_failure
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success "$result" skipped
            assert_failure
        done
        run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success success success
        assert_failure
    done
    assert_equal "$(gate release schedule refs/heads/main success success success false)" false
}

@test "composite selects production Buildx flags from trust and fresh inputs" {
    local step trusted fresh build original_path=$PATH
    step=$(composite_run)
    native_fixture arm64 cache-miss
    for trusted in false true; do
        for fresh in true false; do
            # Keep build outputs and worker synchronization private to each run.
            build="$BATS_TEST_TMPDIR/build-$trusted-$fresh"
            cp -a "$F" "$build"
            run env TRUSTED="$trusted" FRESH="$fresh" ARCH=arm64 F="$build" OUT="$build/out" \
                EVENTS="$build/events" PATH="$build/bin:$original_path" bash -eo pipefail -c "$step"
            assert_success
            jq -es --argjson trusted "$trusted" --argjson fresh "$fresh" '
              map(select(.argv[:2]==["buildx","build"])) | length==3 and all(.[];
                (.argv|index("--no-cache")!=null)==$fresh and
                (.argv|index("--cache-from")!=null)==($fresh|not) and
                (.argv|index("--cache-to")!=null)==$trusted)' "$build/events"
        done
    done
    run bash "$CI_SCRIPTS/select-cache.sh" other true
    assert_failure
}

@test "only trusted composite runs can stage and upload records after verification" {
    local edit
    run composite_check "$COMPOSITE_JSON"
    assert_success
    for edit in 'del(.runs.steps[4].if)' '.runs.steps[2].env.TRUSTED="true"' \
        '.runs.steps[2].run|=sub("TRUSTED";"FRESH")' 'del(.runs.steps[2])'; do
        run action_fixture composite_check "$edit"
        assert_failure
        assert_output --partial 'native-image:'
    done
    "$workflow_yq" . "$REPO_ROOT/.github/actionlint.yaml" |
        jq -e --arg pattern '^unexpected key "queue" for "concurrency" section\. expected one of "cancel-in-progress", "group"$' \
            '.=={paths:{".github/workflows/image-build.yaml":{ignore:[$pattern]}}}'
}

@test "pre-commit pin follows the script checkout and rejects ambiguous declarations" {
    cd "$BATS_TEST_TMPDIR"
    mkdir -p checkout/scripts
    cp "$REPO_ROOT/scripts/pre-commit-version.sh" checkout/scripts/
    echo 'ARG PRE_COMMIT_VERSION=2.0.0' > Dockerfile
    local valid='ARG PRE_COMMIT_VERSION=91.2.3' declaration
    printf '%s\n' "# $valid" 'ARG PRE_COMMIT_VERSION_EXTRA=bad' "$valid" > checkout/Dockerfile
    run bash checkout/scripts/pre-commit-version.sh
    assert_success
    assert_output '91.2.3'
    for declaration in '' 'ARG PRE_COMMIT_VERSION' "$valid"$'\n'"$valid" \
        "$valid"$'\narg PRE_COMMIT_VERSION=bad' 'ARG PRE_COMMIT_VERSION=v1.2.3' \
        'ARG PRE_COMMIT_VERSION=01.2.3' 'ARG PRE_COMMIT_VERSION=1.2.3rc1'; do
        echo "$declaration" > checkout/Dockerfile
        run bash checkout/scripts/pre-commit-version.sh
        assert_failure
        assert_output --partial PRE_COMMIT_VERSION
    done
}

@test "CI provisions the checked-out pre-commit pin" {
    cd "$BATS_TEST_TMPDIR"
    mkdir -p scripts/ci bin
    cp "$CI_SCRIPTS/updatecli-version.sh" scripts/ci/
    cp "$REPO_ROOT/scripts/pre-commit-version.sh" scripts/
    printf '%s\n' 'ARG UPDATECLI_VERSION=1.2.3' 'ARG PRE_COMMIT_VERSION=91.2.3' > Dockerfile
    jq -er '.jobs.source.steps[1].run' "$WORKFLOW_JSON" > provision
    export RUNNER_TEMP="$PWD" GITHUB_PATH="$PWD/path" GITHUB_OUTPUT="$PWD/output"
    printf '#!/bin/bash\nexit 99\n' > bin/sudo
    cp bin/sudo bin/socat
    cat > bin/python3 <<'SH'
#!/bin/bash
set -eu
[[ $* == '-m venv --help' ]] && exit 0
[[ $1 == -m && $2 == venv ]]
mkdir -p "$3/bin"
printf '#!/bin/bash\necho "$*" >> installs\n' > "$3/bin/python"
chmod +x "$3/bin/python"
SH
    chmod +x bin/*
    run env PATH="$PWD/bin:$PATH" bash -e provision
    assert_success
    [[ $(cat installs) == '-m pip install pre-commit==91.2.3' ]]
    rm installs
    sed -i 's/91.2.3/bad/' Dockerfile
    run env PATH="$PWD/bin:$PATH" bash -e provision
    assert_failure
    [[ ! -s installs ]]
}

@test "host pin ignores image symlink" {
    ln -s missing "$BATS_TEST_TMPDIR/.tool-versions"
    pin_fixture $'# ARG UPDATECLI_VERSION=bad\nARG UPDATECLI_VERSION_EXTRA=bad\n\targ\tUPDATECLI_VERSION=0.126.0'
    run pin
    assert_success
    assert_output 'updatecli=v0.126.0'
    echo 'updatecli 9.0.0' > "$BATS_TEST_TMPDIR/missing"
    run pin
    assert_success
    assert_output 'updatecli=v0.126.0'
}

@test "parser check stays offline and setup repairs only the host cache" {
    local bin="$BATS_TEST_TMPDIR/bin" helper="$CI_SCRIPTS/workflow-parser.sh"
    export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache" PATH="$bin:$PATH"
    mkdir -p "$bin" "$XDG_CACHE_HOME/devcontainer-tests"
    touch "$XDG_CACHE_HOME/devcontainer-tests/sentinel"
    cat > "$bin/python3" <<'SH'
#!/usr/bin/env bash
set -eu
[[ $* == '-m venv --help' ]] && exit 0
[[ $1 == -m && $2 == venv ]]
mkdir -p "$3/bin"
cp "$0.pip" "$3/bin/python"
SH
    cat > "$bin/python3.pip" <<'SH'
#!/usr/bin/env bash
set -eu
[[ $* == '-m pip install yq==3.4.3' ]]
echo install >> "$XDG_CACHE_HOME/events"
[[ ${FAIL_PIP:-} != 1 ]]
p=${0%/*}/yq
printf '%s\n' '#!/bin/bash' 'if [[ $1 == --version ]]; then echo "yq 3.4.3"; else echo '\''{"on":"push","enabled":false}'\''; fi' > "$p"
chmod +x "$p"
SH
    chmod +x "$bin"/python3*
    run bash "$helper" check
    assert_failure
    assert_output --partial 'workflow-parser.sh setup'
    [[ ! -e $XDG_CACHE_HOME/events ]]
    FAIL_PIP=1 run bash "$helper" setup
    assert_failure
    run bash "$helper" check
    assert_failure
    bash "$helper" setup
    local parser
    parser=$(bash "$helper" check)
    bash "$helper" setup
    assert_equal "$(wc -l < "$XDG_CACHE_HOME/events")" 2
    for broken in 'echo "yq 4"' 'exit 1'; do
        printf '#!/bin/bash\n%s\n' "$broken" > "$parser"
        run bash "$helper" check
        assert_failure
        bash "$helper" setup
    done
    assert_equal "$(wc -l < "$XDG_CACHE_HOME/events")" 4
    [[ -e $XDG_CACHE_HOME/devcontainer-tests/sentinel ]]
}

@test "invalid pin never emits output" {
    for bad in '' 'ARG UPDATECLI_VERSION' 'ARG UPDATECLI_VERSION=' \
        'ARG UPDATECLI_VERSION=v1.2.3' 'ARG UPDATECLI_VERSION=1.2' \
        'ARG UPDATECLI_VERSION=1.b.3' 'ARG UPDATECLI_VERSION=01.2.3' \
        'ARG UPDATECLI_VERSION=1.2.3 junk' \
        $'ARG UPDATECLI_VERSION=1.2.3\nARG OTHER=1 \\\n  UPDATECLI_VERSION=broken' \
        $'ARG UPDATECLI_VERSION=1.2.3\nARG \\\n# comment\n  UPDATECLI_VERSION' \
        $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=bad' \
        $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=1.2.3' \
        $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=1.2.4'; do
        pin_fixture "$bad"
        run --separate-stderr pin
        assert_failure
        assert_output ''
        [[ $stderr == *UPDATECLI_VERSION* ]]
    done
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

@test "edition mapping rejects collisions and unknown builds" {
    # shellcheck source=scripts/ci/editions.sh
    source "$CI_SCRIPTS/editions.sh"
    validate_editions
    assert_equal "${primary_repo[opencode1]}:${primary_tag[opencode1]}" ghcr.io/cwimmer/devcontainer-opencode1:latest
    local fault
    for fault in collision opencode1-forgotten opencode2-forgotten base-legacy; do
        # shellcheck source=scripts/ci/editions.sh
        source "$CI_SCRIPTS/editions.sh"
        case $fault in
            collision) primary_repo[opencode1]=${primary_repo[base]} ;;
            opencode1-forgotten) legacy_repo[opencode1]='' legacy_tag[opencode1]='' ;;
            opencode2-forgotten) legacy_repo[opencode2]='' legacy_tag[opencode2]='' ;;
            base-legacy) legacy_repo[base]=${primary_repo[base]} legacy_tag[base]=old ;;
        esac
        run validate_editions
        assert_failure
    done
    oci_fixture amd64
    run record amd64 latest
    assert_failure
}

@test "each recipe declares its edition and base declares the source" {
    grep -Fx 'LABEL org.opencontainers.image.source="https://github.com/cwimmer/devcontainer"' "$REPO_ROOT/Dockerfile"
    while read -r id file; do
        grep -Fx "LABEL io.cwimmer.edition=\"$id\"" "$REPO_ROOT/$file"
    done <<'RECIPES'
base Dockerfile
opencode1 Dockerfile.OpenCode
opencode2 Dockerfile.OpenCode2
RECIPES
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
    for GITHUB_EVENT_NAME in pull_request pull_request_target; do
        run stage
        assert_failure
    done
    export GITHUB_EVENT_NAME=workflow_dispatch
    export GITHUB_REF=refs/heads/topic
    run stage
    assert_failure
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

@test "six records or zero tags; corrupted content prevents all promotion" {
    release_fixture
    local records=$REG/records-amd64.json digest
    for edit in '.[0].run_id="old"' '.[1].sha="foreign"' 'del(.[0])' '.+=[.[0]]' \
        '.[1].repository="foreign"' '.[1].image="opencode2"' '.[0].run_number="wrong"' \
        '.[2].arch="arm64"' '.[1].manifest.platform.os="windows"' \
        '.[2].manifest.digest="sha256:wrong"' '.[2].config.size+=1' \
        '.[0].attestations=[]' '.[1].attestations=.[0].attestations' \
        '.[1].layers[0].size+=1' '.[1].image="opencode2" | .[2].image="opencode1"'; do
        jq "$edit" "$REG/amd64/records-amd64.json" > "$records"
        run promote
        assert_failure
        [[ ! -s $REG/tags ]]
    done
    cp "$REG/amd64/records-amd64.json" "$records"
    : > "$GITHUB_STEP_SUMMARY"
    GH_TOKEN='' run promote
    assert_failure
    grep -F 'Release failed in release_preflight' "$GITHUB_STEP_SUMMARY"
    grep -F '| ghcr.io/cwimmer/devcontainer:latest | pending |' "$GITHUB_STEP_SUMMARY"
    CORRUPT="ghcr.io/cwimmer/devcontainer@$(jq -r '.[2].manifest.digest' "$records")" run promote
    assert_failure
    [[ ! -s $REG/tags ]]
    digest=$(jq -er '.[]|select(.image=="opencode2")|.attestations[0].digest' "$REG/records-arm64.json")
    rm "$REG/repos/devcontainer-opencode2/$digest"
    run promote
    assert_failure
    [[ ! -s $REG/tags ]]
}

@test "co-located complete child graphs cannot legitimize swapped editions" {
    release_fixture
    a=$REG/repos/devcontainer-opencode1
    b=$REG/repos/devcontainer-opencode2
    cp "$a"/sha256:* "$b/"
    cp "$b"/sha256:* "$a/"
    for arch in amd64 arm64; do
        jq 'map(if .image=="opencode1" then .image="opencode2"
                elif .image=="opencode2" then .image="opencode1" else . end)' \
            "$REG/$arch/records-$arch.json" > "$REG/records-$arch.json"
    done
    run promote
    assert_failure
    assert_output --partial 'edition mismatch'
    [[ ! -s $REG/tags ]]
    run grep -E ':(latest|opencode|opencode2)$' "$REG/manifest.writes"
    assert_failure 1
    for arch in amd64 arm64; do
        cp "$REG/$arch/records-$arch.json" "$REG/"
    done
    run promote
    assert_success
    assert_equal "$(wc -l < "$REG/tags")" 5
    cmp "$a/latest" "$REG/repos/devcontainer/opencode"
    cmp "$b/latest" "$REG/repos/devcontainer/opencode2"
}

@test "migration preflight protects every existing path" {
    local fault
    for fault in missing-legacy duplicate-linux missing-arm64 denied-primary; do
        release_fixture
        case $fault in
            missing-legacy) rm "$REG/repos/devcontainer/opencode" ;;
            duplicate-linux) edit_registry_index devcontainer/latest '.manifests += [.manifests[0]]' ;;
            missing-arm64) edit_registry_index devcontainer/opencode2 \
                '.manifests |= map(select(.platform.architecture!="arm64"))' ;;
            denied-primary) export DENY=ghcr.io/cwimmer/devcontainer-opencode2:latest ;;
        esac
        run promote
        assert_failure
        [[ ! -s $REG/tags && ! -s $REG/manifest.writes ]]
    done

    release_fixture
    # shellcheck disable=SC2016 # jq reads the fixture SHA from its environment.
    edit_registry_index devcontainer/opencode2 \
        '.annotations["org.opencontainers.image.revision"]=$ENV.GITHUB_SHA |
         .annotations["io.cwimmer.run-number"]="11"'
    run promote
    assert_success
    [[ ! -s $REG/tags && ! -s $REG/manifest.writes ]]
}

@test "migration preflight rejects a trailing newline in a same-SHA run number" {
    release_fixture
    # shellcheck disable=SC2016 # jq reads the fixture SHA from its environment.
    edit_registry_index devcontainer/opencode2 \
        '.annotations["org.opencontainers.image.revision"]=$ENV.GITHUB_SHA |
         .annotations["io.cwimmer.run-number"]="9\n"'
    run promote
    assert_failure
    assert_output --partial 'invalid run number on existing index'
    [[ ! -s $REG/tags && ! -s $REG/manifest.writes ]]
}

@test "migration preflight rejects a trailing newline in an index descriptor digest" {
    release_fixture
    edit_registry_index devcontainer/opencode2 '.manifests[0].digest += "\n"'
    run promote
    assert_failure
    assert_output --partial 'expected an OCI index with one Linux manifest per platform'
    [[ ! -s $REG/tags && ! -s $REG/manifest.writes ]]
}

@test "new primary tags accept ORAS 1.3.0 absence and reject ambiguous errors" {
    release_fixture
    local ref=ghcr.io/cwimmer/devcontainer-opencode2:latest reply
    local missing="Error response from registry: failed to fetch the content of \"$ref\": $ref: not found"
    override_oras_reply manifest fetch "$ref"
    for reply in 'Error response from registry: denied: not found' \
        "Error response from registry: failed to fetch the content of \"$ref\": another: not found" \
        'Error response from registry: denied: MANIFEST_UNKNOWN'; do
        LOOKUP_STATUS=1 LOOKUP_REPLY="$reply" run promote
        assert_failure
        [[ ! -s $REG/manifest.writes ]]
    done
    LOOKUP_STATUS=1 LOOKUP_REPLY="$missing" LOOKUP_STDOUT=unexpected run promote
    assert_failure
    [[ ! -s $REG/manifest.writes ]]
    # Let the double read back the real bytes once the write lands.
    LOOKUP_STATUS=1 LOOKUP_REPLY="$missing" OVERRIDE_UNTIL_WRITE="$ref" run promote
    assert_success
    assert_equal "$(wc -l < "$REG/tags")" 5
}

@test "main moving during preflight stops promotion before the first tag" {
    release_fixture
    NEXT_SHA=1111111111111111111111111111111111111111 run promote
    assert_success
    [[ -e $REG/first-head && ! -s $REG/tags ]]

    rm "$REG/first-head"
    : > "$GITHUB_STEP_SUMMARY"
    NEXT_SHA=invalid run promote
    assert_failure
    run grep -F 'Release failed in release_preflight' "$GITHUB_STEP_SUMMARY"
    assert_success
    refute_output --partial 'ghcr.io/'
    [[ ! -s $REG/tags ]]
}

@test "current release survives both queue orders and a stale retry after a partial write" {
    local older=1111111111111111111111111111111111111111 order tag before n path
    local root=ghcr.io/cwimmer/devcontainer
    for order in stale-first current-first; do
        release_fixture
        if [[ $order == stale-first ]]; then
            HEAD_SHA=$older run promote
            assert_success
            [[ ! -s $REG/tags ]]
        fi
        before=$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})
        FAIL_TAG="$root-opencode2:latest" run promote
        assert_failure 2
        assert_equal "$(cat "$REG/tags")" "$root-opencode1:latest"
        assert_equal "$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})" "$before"
        [[ ! -e $REG/repos/devcontainer-opencode2/latest ]]
        if [[ $order == current-first ]]; then
            GITHUB_SHA=$older run promote
            assert_success
        fi
        run older_same_sha
        assert_success
        assert_equal "$(cat "$REG/tags")" "$root-opencode1:latest"
        : > "$REG/blob.reads"
        : > "$GITHUB_STEP_SUMMARY"
        run promote
        assert_success
        assert_equal "$(cat "$REG/tags")" "$(printf '%s\n' "$root-opencode1:latest" \
            "$root-opencode2:latest" "$root:latest" "$root:opencode" "$root:opencode2")"
        for n in 1 2; do
            tag=opencode; [[ $n == 1 ]] || tag=opencode2
            cmp "$REG/repos/devcontainer-opencode$n/latest" "$REG/repos/devcontainer/$tag"
        done
        [[ -s $REG/blob.reads && -z $(sort "$REG/blob.reads" | uniq -d) ]]
        grep -q release_verification "$GITHUB_STEP_SUMMARY"
        for path in devcontainer/{latest,opencode,opencode2} devcontainer-opencode{1,2}/latest; do
            jq -e '(.manifests|length)==4 and
              ([.manifests[]|select(.platform.os=="linux")|.platform.architecture]==["amd64","arm64"]) and
              .annotations["org.opencontainers.image.revision"]==$ENV.GITHUB_SHA and
              .annotations["io.cwimmer.run-id"]==$ENV.GITHUB_RUN_ID and
              .annotations["io.cwimmer.run-number"]==$ENV.GITHUB_RUN_NUMBER' "$REG/repos/$path"
        done
    done

    # Once complete, a retry must verify existing tags without rewriting them.
    : > "$REG/tags"
    run promote
    assert_success
    [[ ! -s $REG/tags ]]
    CORRUPT="$root:latest" run promote
    assert_failure
}

@test "lost acknowledgement retries from retained records without rewriting" {
    release_fixture
    ref=ghcr.io/cwimmer/devcontainer-opencode2:latest
    before=$(sha256sum "$REG"/records-*.json)
    LOSE_REPLY="$ref" run promote
    assert_failure
    grep -F "$ref" "$GITHUB_STEP_SUMMARY" | grep -F uncertain
    grep -F 'ghcr.io/cwimmer/devcontainer:opencode2' "$GITHUB_STEP_SUMMARY" | grep -F pending
    assert_equal "$(wc -l < "$REG/tags")" 2
    run promote
    assert_success
    assert_equal "$(sha256sum "$REG"/records-*.json)" "$before"
    assert_equal "$(grep -Fxc "$ref" "$REG/tags")" 1
    assert_equal "$(wc -l < "$REG/tags")" 5
}

@test "failed immediate readback reports every tag and retry requires staged content" {
    release_fixture
    local ref=ghcr.io/cwimmer/devcontainer-opencode1:latest before hash path writes digest
    before=$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})
    FAIL_READ_AFTER_WRITE="$ref" run promote
    assert_failure
    assert_output --partial 'read after tag write failed'
    assert_equal "$(cat "$REG/tags")" "$ref"
    assert_equal "$(cat "$REG/manifest.writes")" "$ref"
    assert_equal "$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})" "$before"
    hash=$(sha256sum < "$REG/repos/devcontainer-opencode1/latest")
    grep -Fx "| $ref | uncertain | sha256:${hash%% *} | — |" "$GITHUB_STEP_SUMMARY"
    grep -E '^\| ghcr\.io/cwimmer/devcontainer-opencode2:latest \| pending \| sha256:[0-9a-f]{64} \| — \|$' "$GITHUB_STEP_SUMMARY"
    for path in latest opencode opencode2; do
        hash=$(sha256sum < "$REG/repos/devcontainer/$path")
        grep -E "^\| ghcr\.io/cwimmer/devcontainer:$path \| pending \| sha256:[0-9a-f]{64} \| sha256:${hash%% *} \|$" \
            "$GITHUB_STEP_SUMMARY"
    done

    writes=$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")
    digest=$(jq -er '.[]|select(.image=="opencode2")|.config.digest' "$REG/records-amd64.json")
    path="$REG/repos/devcontainer-opencode2/$digest"
    mv "$path" "$REG/removed-config"
    : > "$GITHUB_STEP_SUMMARY"
    run promote
    assert_failure
    grep -F release_preflight "$GITHUB_STEP_SUMMARY" |
        grep -F 'ghcr.io/cwimmer/devcontainer-opencode2:latest' | grep -F "$digest"
    assert_equal "$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")" "$writes"

    mv "$REG/removed-config" "$path"
    : > "$GITHUB_STEP_SUMMARY"
    run promote
    assert_success
    assert_equal "$(grep -Fxc "$ref" "$REG/tags")" 1
    assert_equal "$(wc -l < "$REG/tags")" 5
    hash=$(sha256sum < "$REG/repos/devcontainer-opencode1/latest")
    grep -F "| $ref | unchanged | sha256:${hash%% *} | sha256:${hash%% *} |" "$GITHUB_STEP_SUMMARY"
    hash=$(sha256sum < "$REG/repos/devcontainer-opencode2/latest")
    grep -F "| ghcr.io/cwimmer/devcontainer-opencode2:latest | changed and verified | sha256:${hash%% *} | sha256:${hash%% *} |" \
        "$GITHUB_STEP_SUMMARY"
}

@test "final live verification detects a shared layer lost only in v2" {
    release_fixture
    d=$(jq -r '.[] | select(.image=="base") | .layers[0].digest' "$REG/records-amd64.json")
    repo=ghcr.io/cwimmer/devcontainer-opencode2
    target=$repo@$d
    before=$(sha256sum "$REG"/records-*.json)
    MISSING_LIVE="$target" run promote
    assert_failure
    assert_equal "$(wc -l < "$REG/tags")" 5
    for p in devcontainer devcontainer-opencode1 devcontainer-opencode2; do
        grep -Fx "ghcr.io/cwimmer/$p@$d" "$REG/blob.reads"
    done
    assert_equal "$(cat "$REG/live.misses")" "$target"
    grep -F release_verification "$GITHUB_STEP_SUMMARY" | grep -F "$repo:latest" | grep -F "$d"
    grep -F "$repo:latest" "$GITHUB_STEP_SUMMARY" | grep -F uncertain
    run grep -F 'ghcr.io/cwimmer/devcontainer:opencode2' "$GITHUB_STEP_SUMMARY"
    assert_success
    refute_output --partial uncertain
    hash=$(sha256sum < "$REG/repos/devcontainer-opencode2/latest")
    assert_equal "$(grep -F '| uncertain |' "$GITHUB_STEP_SUMMARY")" \
        "| $repo:latest | uncertain | sha256:${hash%% *} | sha256:${hash%% *} |"
    writes=$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")
    : > "$REG/descriptor.lookups"
    : > "$GITHUB_STEP_SUMMARY"
    run promote
    assert_success
    grep -Fx "$target" "$REG/descriptor.lookups"
    assert_equal "$(sha256sum "$REG"/records-*.json)" "$before"
    assert_equal "$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")" "$writes"
}

@test "final live verification marks all legacy package references sharing a missing layer" {
    release_fixture
    local repo=ghcr.io/cwimmer/devcontainer digest target before writes tag hash
    digest=$(jq -er '.[] | select(.image=="base") | .layers[0].digest' "$REG/records-amd64.json")
    target=$repo@$digest
    before=$(sha256sum "$REG"/records-*.json)
    MISSING_LIVE="$target" run promote
    assert_failure
    assert_equal "$(wc -l < "$REG/tags")" 5
    assert_equal "$(cat "$REG/live.misses")" "$target"
    grep -Fx "Release failed in release_verification for $repo:latest at $digest." "$GITHUB_STEP_SUMMARY"
    for tag in latest opencode opencode2; do
        hash=$(sha256sum < "$REG/repos/devcontainer/$tag")
        grep -Fx "| $repo:$tag | uncertain | sha256:${hash%% *} | sha256:${hash%% *} |" "$GITHUB_STEP_SUMMARY"
    done
    for tag in opencode1 opencode2; do
        hash=$(sha256sum < "$REG/repos/devcontainer-$tag/latest")
        grep -Fx "| $repo-$tag:latest | changed and verified | sha256:${hash%% *} | sha256:${hash%% *} |" \
            "$GITHUB_STEP_SUMMARY"
    done

    writes=$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")
    : > "$REG/descriptor.lookups"
    : > "$GITHUB_STEP_SUMMARY"
    run promote
    assert_success
    grep -Fx "$target" "$REG/descriptor.lookups"
    assert_equal "$(grep -Fc '| unchanged |' "$GITHUB_STEP_SUMMARY")" 5
    assert_equal "$(sha256sum "$REG"/records-*.json)" "$before"
    assert_equal "$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")" "$writes"
}

@test "final live verification isolates a missing child config in the legacy package" {
    release_fixture
    local repo=ghcr.io/cwimmer/devcontainer digest hash
    digest=$(jq -er '.[] | select(.image=="opencode2") | .config.digest' "$REG/records-arm64.json")
    MISSING_LIVE="$repo@$digest" run promote
    assert_failure
    grep -Fx "Release failed in release_verification for $repo:opencode2 at $digest." "$GITHUB_STEP_SUMMARY"
    hash=$(sha256sum < "$REG/repos/devcontainer/opencode2")
    assert_equal "$(grep -F '| uncertain |' "$GITHUB_STEP_SUMMARY")" \
        "| $repo:opencode2 | uncertain | sha256:${hash%% *} | sha256:${hash%% *} |"
    assert_equal "$(grep -Fc '| changed and verified |' "$GITHUB_STEP_SUMMARY")" 4
}
