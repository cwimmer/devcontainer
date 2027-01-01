#!/usr/bin/env bats
load test_helper/common
load test_helper/native-ci
load_bats_helpers

setup_file() {
    load_native_workflow
}

@test "workflow parser ignores PATH and reads YAML 1.2" {
    printf '#!/bin/bash\nexit 99\n' > "$BATS_TEST_TMPDIR/yq"
    chmod +x "$BATS_TEST_TMPDIR/yq"
    printf 'on: push\nenabled: false\n' > "$BATS_TEST_TMPDIR/spaced file.yml"
    env PATH="$BATS_TEST_TMPDIR:$PATH" "$WORKFLOW_YQ" '.' "$BATS_TEST_TMPDIR/spaced file.yml" |
        jq -e '.on=="push" and .enabled==false'
}

setup() {
    bats_require_minimum_version 1.5.0
    export CI_SCRIPTS="$REPO_ROOT/scripts/ci"
    export GITHUB_RUN_ID=100 GITHUB_RUN_NUMBER=10 GITHUB_SHA=0123456789012345678901234567890123456789
}

@test "release queue covers the whole trusted push and writer requires successful checks" {
    jq -e '
        .concurrency.queue == "max" and .concurrency["cancel-in-progress"] == false and
        (.jobs.release | has("concurrency") | not) and
        .jobs.release.needs == ["source","trusted","build"] and
        .jobs.release.permissions == {contents:"write",packages:"write"}
    ' "$WORKFLOW_JSON"
}

@test "the one-time v1 filter edit preserves the workflow contract" {
    sed '0,/branches: \[main\]/s//branches: [v1]/' "$REPO_ROOT/.github/workflows/image-build.yaml" > "$BATS_TEST_TMPDIR/v1.yaml"
    "$WORKFLOW_YQ" '.' "$BATS_TEST_TMPDIR/v1.yaml" > "$BATS_TEST_TMPDIR/v1.json"
    jq -e '.on.push.branches==["v1"]' "$BATS_TEST_TMPDIR/v1.json"
    workflow_check "$BATS_TEST_TMPDIR/v1.json"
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
        'del(.jobs.release.permissions.packages)' 'del(.jobs.release.steps[4].with.password)' \
        '.jobs.release.steps[0].with.ref="main"' 'del(.jobs.release.steps[0])' \
        'del(.concurrency.queue)' '.concurrency.queue="single"' '.concurrency.group="other"' \
        '.concurrency["cancel-in-progress"]=true' '.jobs.source.steps[4].if="false"' \
        'del(.jobs.source.steps[4])' '.jobs.source.steps[4]["continue-on-error"]=true' \
        '.jobs.source.steps[4].run |= sub("setup-svu.sh";"true")' \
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

@test "workflow rejects missing native records and early writes" {
    local edit
    for edit in \
        'del(.jobs.trusted.steps[3])' '.jobs.trusted.steps[3].with.path="/tmp/*.json"' \
        '.jobs.trusted.steps[3].with["if-no-files-found"]="warn"' \
        'del(.jobs.release.steps[2])' '.jobs.release.steps[5].if="always()"'; do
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
workflow_check|.jobs.trusted.steps[3].uses="actions/upload-artifact@v8@v9"|trusted: actions/upload-artifact has invalid tag
workflow_check|.jobs.release.steps[2].uses="actions/download-artifact@v8\n"|release: actions/download-artifact has invalid tag
composite_check|.runs.steps[4].uses="docker/login-action@v8-rc.1"|native-image: docker/login-action has invalid tag
workflow_check|.jobs.source.steps[2].with.version="v99"|source: updatecli/updatecli-action has incorrect with.version
CASES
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
    "$WORKFLOW_YQ" . "$REPO_ROOT/.github/actionlint.yaml" |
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

@test "edition mapping rejects collisions and missing aliases" {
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
