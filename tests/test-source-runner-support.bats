#!/usr/bin/env bats
# The loaded fixture and BATS run command populate the shared test variables.
# shellcheck disable=SC2154

load 'test_helper/common'
load 'test_helper/source-runner'
load_bats_helpers
bats_require_minimum_version 1.5.0

setup() {
    source_runner_fixture
}

@test "default source run selects exactly the source suite inventory" {
    local suite
    local -a expected=()
    for suite in "$REPO_ROOT"/tests/test-*-support.bats; do
        expected+=("$runner_checkout/tests/${suite##*/}")
    done

    unset BATS_LIB_PATH DEVCONTAINER_BATS_LIB_PATH
    run run_source_runner run-source-tests.sh
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args --unordered "${expected[@]}"
    assert_equal "$(cat "$runner_library_inputs")" \
        $'BATS_LIB_PATH is unset\nDEVCONTAINER_BATS_LIB_PATH is unset'
}

@test "integration mode selects only the offline integration inventory" {
    local suite
    local -a expected=()
    for suite in "$REPO_ROOT"/tests/integration/*.bats; do
        expected+=("$runner_checkout/tests/integration/${suite##*/}")
    done
    run run_source_runner run-source-tests.sh --integration
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args --unordered "${expected[@]}"
}

@test "focused integration runs accept only registered integration suites" {
    run run_source_runner run-source-tests.sh --integration tests/integration/test-updatecli.bats test-release.bats
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args "$runner_checkout/tests/integration/test-updatecli.bats" \
        "$runner_checkout/tests/integration/test-release.bats"
    assert_rejected_selection 'unknown integration suite:' run-source-tests.sh --integration test-devcontainer-support.bats
    assert_rejected_selection 'unknown integration suite:' run-source-tests.sh --integration tests/runtime/test-base-runtime.bats
}

assert_rejected_selection() {
    local diagnostic="$1"
    shift
    run --separate-stderr run_source_runner "$@"
    assert_failure 2
    [[ $stderr == *"$diagnostic"* ]] || fail "Expected '$diagnostic' in stderr: $stderr"
    assert_runner_events
    [[ ! -s $runner_bats_args ]]
}

@test "invalid source selections stop before child tools run" {
    local outside_suite="$runner_outside/test-devcontainer-support.bats"
    touch -- "$outside_suite"
    assert_rejected_selection 'usage:' run-bats.sh
    assert_rejected_selection 'unknown source suite: unknown.bats' run-bats.sh unknown.bats
    assert_rejected_selection 'unknown source suite: tests/runtime/test-base-runtime.bats' \
        run-bats.sh tests/runtime/test-base-runtime.bats
    assert_rejected_selection 'unknown source suite: --filter' run-bats.sh --filter 'case name'
    assert_rejected_selection 'unknown source suite: unknown.bats' run-bats.sh test-devcontainer-support.bats unknown.bats
    assert_rejected_selection "unknown source suite: $outside_suite" run-bats.sh "$outside_suite"
    assert_rejected_selection 'usage:' run-source-tests.sh --bats
    assert_rejected_selection 'usage:' run-source-tests.sh --bogus
    local suite
    for suite in "$REPO_ROOT"/tests/integration/*.bats; do
        assert_rejected_selection 'unknown source suite:' run-bats.sh "tests/integration/${suite##*/}"
    done
    assert_rejected_selection 'unknown source suite:' run-bats.sh tests/test-release-support.bats
}

@test "focused source runner selects only the direct message validator checks" {
    run run_source_runner run-bats.sh tests/test-validation-hooks-support.bats
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args "$runner_checkout/tests/test-validation-hooks-support.bats"
}

@test "source runner stops at the first failing stage" {
    local stage
    local -a attempted=()
    for stage in check bats; do
        attempted+=("$stage")
        echo "# failed stage: $stage" >&3
        FAIL_STAGE="$stage" run run_source_runner run-source-tests.sh
        assert_failure 42
        assert_runner_events "${attempted[@]}"
        if [[ $stage != bats ]]; then
            [[ ! -s $runner_bats_args ]]
        fi
    done
}

@test "source runner strips inherited Make controls" {
    CHECK_MAKE_ISOLATION=1 MAKEFLAGS=' -- CONTAINER_NAME=poison' MFLAGS='' \
        MAKELEVEL=4 MAKEOVERRIDES='CONTAINER_NAME=poison' \
        GNUMAKEFLAGS='OPENCODE_TAG=poison' MAKEFILES="$runner_outside/poison.mk" \
        run run_source_runner run-source-tests.sh
    assert_success
    assert_runner_events check bats
}

@test "swallowed external calls still fail the source runner" {
    local command
    for command in docker curl wget; do
        EXTERNAL_COMMAND="$command" run --separate-stderr run_source_runner run-source-tests.sh
        [[ ! -s $runner_fallback_log ]] || fail "Reached fallback sentinel: $(cat -- "$runner_fallback_log")"
        assert_failure 97
        [[ $stderr == *"unmocked external command: $command"* ]] || fail "Missing denial for $command: $stderr"
        assert_runner_events check bats
    done
}
