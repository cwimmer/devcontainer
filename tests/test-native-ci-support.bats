#!/usr/bin/env bats
load test_helper/common
load test_helper/native-ci
load_bats_helpers

setup() {
    bats_require_minimum_version 1.5.0
    export CI_SCRIPTS="$REPO_ROOT/scripts/ci"
    export GITHUB_RUN_ID=100 GITHUB_RUN_NUMBER=10 GITHUB_SHA=0123456789012345678901234567890123456789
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
