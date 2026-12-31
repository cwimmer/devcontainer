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

@test "release queue covers the whole trusted push and writer requires readiness" {
    jq -e '
        .concurrency.queue == "max" and .concurrency["cancel-in-progress"] == false and
        (.jobs.release | has("concurrency") | not) and
        .jobs.publication_ready.permissions == {actions:"read",contents:"read",packages:"read"} and
        .jobs.release.needs == ["publication_ready"] and
        .jobs.release.permissions == {actions:"read",contents:"write",packages:"write"} and
        ([.jobs.release.steps[].name] | index("Admit publication") < index("armed"))
    ' "$WORKFLOW_JSON"
}

@test "source exports only the verified svu archive with exact GitVersion" {
    cd "$BATS_TEST_TMPDIR" || return
    mkdir -p scripts/ci bin
    jq -er '.jobs.source.steps[4].run' "$WORKFLOW_JSON" > provision
    echo "[[ \$1 == setup ]]" > scripts/ci/workflow-parser.sh
    cp "$CI_SCRIPTS/setup-svu.sh" scripts/ci/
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
        'del(.jobs.source.steps[7])' \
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
        'del(.jobs.release.permissions.packages)' 'del(.jobs.release.steps[4].env.GH_TOKEN)' \
        '.jobs.publication_ready.permissions.packages="write"' \
        '.jobs.release.steps[0].with.ref="main"' 'del(.jobs.release.steps[0])' \
        'del(.concurrency.queue)' '.concurrency.queue="single"' '.concurrency.group="other"' \
        '.concurrency["cancel-in-progress"]=true' '.jobs.source.steps[4].if="false"' \
        'del(.jobs.source.steps[4])' '.jobs.source.steps[4]["continue-on-error"]=true' \
        '.jobs.source.steps[4].run |= sub("setup-svu.sh";"true")' \
        '.jobs.source.steps[1].id=[]' '.jobs.source.steps[5].run=[]' \
        '.jobs.release.if|=sub("!cancelled\\(\\) && ";"")' \
        '.jobs.publication_ready.if|=sub("needs.source.result == .success. && ";"")' \
        '.jobs.publication_ready.if|=sub(" && needs.build.result == .success.";"")' \
        '.jobs.release.if|=sub("&&";"||")'; do
        echo "# rejected workflow edit: $edit" >&3
        run action_fixture workflow_check "$edit"
        assert_failure 5
        assert_output --partial 'jq: error'
    done
    [[ -n $edit ]]
}

@test "workflow rejects missing authentication, competing proposal branches and early writes" {
    local edit
    for edit in \
        'del(.jobs.trusted.steps[4])' '.jobs.trusted.steps[4].id="upload_resume"' \
        '.jobs.trusted.steps[6].env.ARTIFACT_ID |= sub("upload_native";"verify_native")' \
        '.jobs.trusted.steps[5].if="always()"' '.jobs.trusted.steps[4].with.overwrite=true' \
        '.jobs.trusted.steps[4].with.path="/tmp/*.json"' '.jobs.trusted.steps[4].with["if-no-files-found"]="warn"' \
        '.jobs.release.steps[4].run |= sub("prepare.sh admit";"prepare.sh ready")' \
        'del(.jobs.release.steps[5].env.GH_TOKEN)' \
        '.jobs.release.steps[8].if=.jobs.release.steps[5].if' \
        '.jobs.release.steps[11].env.BINDING |= sub("bind_release";"bind_resume")' \
        '.jobs.release.steps[11].run |= sub(" arm "; " write ")' \
        '.jobs.release.steps[12].if="always()"' \
        '.jobs.release.steps |= (.[0:12]+[.[13],.[12]]+.[14:])' \
        '.jobs.release.steps[27].if="always()"' '.jobs.release.steps[29].if="always()"' \
        '.jobs.release.steps[30].if=.jobs.release.steps[29].if'; do
        run action_fixture workflow_check "$edit"
        assert_failure 5
    done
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

@test "composite login and visible uploads accept stable future tags" {
    local tag
    for tag in v99 v99.2.1; do
        run action_fixture composite_check ".runs.steps[4].uses=\"docker/login-action@$tag\""
        assert_success
        run action_fixture workflow_check "(.jobs[].steps[] | select(.uses? | strings | startswith(\"actions/upload-artifact@\")) | .uses)=\"actions/upload-artifact@$tag\""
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
workflow_check|.jobs.release.steps[6].uses="actions/upload-artifact@v8@v9"|release: actions/upload-artifact has invalid tag
workflow_check|.jobs.release.steps[9].uses="actions/upload-artifact@v8\n"|release: actions/upload-artifact has invalid tag
composite_check|.runs.steps[4].uses="docker/login-action@v8-rc.1"|native-image: docker/login-action has invalid tag
workflow_check|.jobs.source.steps[2].with.version="v99"|source: updatecli/updatecli-action has incorrect with.version
CASES
}

@test "only selected matrix may satisfy build; actual cancellation-aware release guard" {
    workflow_check "$WORKFLOW_JSON"
    export GATES="$WORKFLOW_JSON"
    local ref event result native trusted expected repo action
    while read -r event ref repo; do
        export GITHUB_REPOSITORY=$repo
        expected=false native=success trusted=skipped
        if [[ $event/$ref/$repo == push/refs/heads/main/cwimmer/devcontainer ]]; then
            expected=true native=skipped trusted=success
        fi
        assert_equal "$(gate trusted "$event" "$ref" success success success false "$repo")" "$expected"
        assert_equal "$(gate native "$event" "$ref" success success success false "$repo")" "$([[ $expected == true ]] && echo false || echo true)"
        bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success "$native" "$trusted"
        assert_equal "$(gate publication_ready "$event" "$ref" success success success false "$repo")" "$expected"
        assert_equal "$(gate publication_ready "$event" "$ref" success success success true "$repo")" false
        for action in prepare resume replay included blocked; do
            if [[ $action == prepare || $action == resume ]]; then
                assert_equal "$(gate release "$event" "$ref" success success success false "$repo" success "$action")" "$expected"
            else
                assert_equal "$(gate release "$event" "$ref" success success success false "$repo" success "$action")" false
            fi
        done
        assert_equal "$(gate release "$event" "$ref" success success success true "$repo")" false
        for result in failure skipped cancelled; do
            assert_equal "$(gate build "$event" "$ref" "$result" "$trusted" failure false)" true
            assert_equal "$(gate publication_ready "$event" "$ref" "$result" success success false "$repo")" false
            assert_equal "$(gate publication_ready "$event" "$ref" success "$result" success false "$repo")" false
            assert_equal "$(gate publication_ready "$event" "$ref" success success "$result" false "$repo")" false
            assert_equal "$(gate release "$event" "$ref" success success success false "$repo" "$result")" false
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" "$result" "$native" "$trusted"
            assert_failure
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success skipped "$result"
            assert_failure
            run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success "$result" skipped
            assert_failure
        done
        run bash "$CI_SCRIPTS/aggregate.sh" "$event" "$ref" success success success
        assert_failure
    done <<'EVENTS'
push refs/heads/main cwimmer/devcontainer
push refs/heads/main someone/devcontainer
push refs/tags/v1.0.0 cwimmer/devcontainer
workflow_dispatch refs/heads/main cwimmer/devcontainer
pull_request refs/pull/123/merge cwimmer/devcontainer
workflow_dispatch refs/heads/feature cwimmer/devcontainer
schedule refs/heads/main cwimmer/devcontainer
EVENTS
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

@test "only trusted composite runs can stage; uploads are forbidden inside the composite" {
    local edit
    run composite_check "$COMPOSITE_JSON"
    assert_success
    for edit in 'del(.runs.steps[4].if)' '.runs.steps[2].env.TRUSTED="true"' \
        '.runs.steps += [{uses:"actions/upload-artifact@v7"}]' \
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
cat > "$p" <<'PARSER'
#!/bin/bash
if [[ $1 == --version ]]; then
    echo "yq 3.4.3"
else
    [[ $1 == . && $(cat) == $'on: push\nenabled: false' ]] || exit 1
    echo '{"on":"push","enabled":false}'
fi
PARSER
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
