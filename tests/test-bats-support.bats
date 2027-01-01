#!/usr/bin/env bats
# The loaded fixture and BATS run command populate the shared test variables.
# shellcheck disable=SC2154

load 'test_helper/common'
load 'test_helper/source-runner'
load_bats_helpers
bats_require_minimum_version 1.5.0

@test "focused wrapper selects requested source suites in order" {
    source_runner_fixture
    local -a requested=(
        test-source-runner-support.bats
        tests/test-native-ci-support.bats
        "$runner_checkout/tests/test-bats-support.bats"
    )
    local -a expected=(
        "$runner_checkout/tests/test-source-runner-support.bats"
        "$runner_checkout/tests/test-native-ci-support.bats"
        "$runner_checkout/tests/test-bats-support.bats"
    )

    BATS_LIB_PATH='' DEVCONTAINER_BATS_LIB_PATH='' run run_source_runner run-bats.sh "${requested[@]}"
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args "${expected[@]}"
    assert_equal "$(cat "$runner_library_inputs")" $'BATS_LIB_PATH=\'\'\nDEVCONTAINER_BATS_LIB_PATH=\'\''

    BATS_LIB_PATH="$runner_outside/wrong upstream" DEVCONTAINER_BATS_LIB_PATH="$runner_outside/wrong repo" \
        FAIL_STAGE=bats run run_source_runner run-bats.sh "${requested[@]}"
    assert_failure 42
    assert_runner_events check bats
    assert_runner_bats_args "${expected[@]}"
    assert_equal "$(cat "$runner_library_inputs")" \
        "$(printf 'BATS_LIB_PATH=%q\nDEVCONTAINER_BATS_LIB_PATH=%q' \
            "$runner_outside/wrong upstream" "$runner_outside/wrong repo")"
}
