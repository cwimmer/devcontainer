#!/usr/bin/env bats

load '../test_helper/common'
load '../test_helper/image-build'
load_bats_helpers

setup() {
    setup_image_build
    mkdir -p -- "$IMAGE_REPO/tests" "$BATS_TEST_TMPDIR/home"

    local tool executable
    for tool in make bash sh env uname grep cut jq cmp sed dirname awk mkdir rm; do
        executable=$(type -P "$tool") || return
        [[ "$executable" == /* ]] || executable="$PWD/$executable"
        ln -s -- "$executable" "$IMAGE_BIN/$tool"
    done

    cat > "$IMAGE_BIN/pre-commit" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
record=$(jq -cn --args '$ARGS.positional' -- pre-commit "$@")
printf '%s\n' "$record" >> "$IMAGE_LOG"
if [[ -v SKIP ]]; then
    printf 'pre-commit received SKIP=%s\n' "$SKIP" >&2
    exit 24
fi
if [[ $# != 2 || $1 != run || $2 != --all-files ]]; then
    printf 'unexpected pre-commit arguments\n' >&2
    exit 25
fi
if [[ ${SOURCE_STATUS-0} != 0 ]]; then
    exit "$SOURCE_STATUS"
fi
printf '%s\n' '["pre-commit-ok"]' >> "$IMAGE_LOG"
SH
    chmod +x -- "$IMAGE_BIN/pre-commit"

    cat > "$IMAGE_REPO/tests/run-source-tests.sh" <<'SH'
#!/usr/bin/env bash
set -eu
[[ $# == 1 && $1 == --integration ]] || exit 26
printf '%s\n' '["integration"]' >> "$IMAGE_LOG"
exit "${INTEGRATION_STATUS:-0}"
SH
    chmod +x -- "$IMAGE_REPO/tests/run-source-tests.sh"
}

run_full_make() {
    local mode=$1 arch=$2
    shift 2
    local -a jobs=()
    [[ "$mode" != parallel ]] || jobs=(-j4)
    : > "$IMAGE_LOG" || return
    "$IMAGE_BIN/env" -i PATH="$IMAGE_BIN" HOME="$BATS_TEST_TMPDIR/home" \
        IMAGE_LOG="$IMAGE_LOG" IMAGE_REPO="$IMAGE_REPO" IMAGE_ID="$TRACE_IMAGE_ID" \
        SKIP=source-tests "$@" \
        make -s -C "$IMAGE_REPO" "${jobs[@]}" "HOST_ARCH=$arch" test_all
}

assert_full_trace() {
    local platform=$1 failed_lane=${2-} attempted=${3:-0}
    local common="$BATS_TEST_TMPDIR/common.jsonl" v1="$BATS_TEST_TMPDIR/v1.jsonl"
    local v2="$BATS_TEST_TMPDIR/v2.jsonl" expected="$BATS_TEST_TMPDIR/full-expected.jsonl"
    {
        image_call pre-commit run --all-files
        image_call pre-commit-ok
        image_call integration
        expected_builder_calls
        expected_base_calls "$platform"
    } > "$common"
    expected_variant_calls test_opencode "$platform" > "$v1"
    expected_variant_calls test_opencode2 "$platform" > "$v2"

    # Allow both lanes to interleave, but each call must be the next exact
    # expected array in its own lane. A failed lane ends at the attempted call.
    # shellcheck disable=SC2016 # jq variables are supplied by --arg and --slurpfile.
    jq -c -s --slurpfile common "$common" --slurpfile v1 "$v1" --slurpfile v2 "$v2" \
        --arg failed "$failed_lane" --argjson attempted "$attempted" '
        if $failed == "base" then $common[:($attempted + 3)][]
        elif .[:($common | length)] != $common then
            error("incorrect common prefix: \( .[:($common | length)] | tojson )")
        else
            ($v1 | if $failed == "v1" then .[:$attempted] else . end) as $want_v1
            | ($v2 | if $failed == "v2" then .[:$attempted] else . end) as $want_v2
            | reduce .[($common | length):][] as $call ({v1: 0, v2: 0, calls: $common};
                if $call == $want_v1[.v1] then
                    .calls += [$want_v1[.v1]] | .v1 += 1
                elif $call == $want_v2[.v2] then
                    .calls += [$want_v2[.v2]] | .v2 += 1
                else
                    error("unexpected Docker call: \($call | tojson)")
                end)
            | if (($failed != "v2") and .v1 != ($want_v1 | length)) or
                 (($failed != "v1") and .v2 != ($want_v2 | length)) then
                error("incomplete variant trace: \( .calls | tojson )")
              else .calls[] end
        end' "$IMAGE_LOG" > "$expected" || return
    # The shared comparator also rejects malformed physical JSONL records.
    assert_image_trace "$expected"
}

@test "full Make serial waits for source and shares the base" {
    run run_full_make serial x86_64
    assert_success
    assert_full_trace linux/amd64
}

@test "full Make parallel waits for source and shares the base" {
    local poison="$BATS_TEST_TMPDIR/inherited.mk"
    printf '%s\n' "\$(error inherited MAKEFILES)" > "$poison"
    MAKEFLAGS=' -- BASE_REF=poison OPENCODE1_REF=poison' GNUMAKEFLAGS='OPENCODE2_REF=poison' \
        MAKEFILES="$poison" run run_full_make parallel aarch64
    assert_success
    assert_full_trace linux/arm64
}

assert_source_failure() {
    local expected="$BATS_TEST_TMPDIR/source-only.jsonl"
    # Keep this independent of the full-graph expectation builders.
    printf '%s\n' '["pre-commit","run","--all-files"]' > "$expected"
    assert_image_trace "$expected"
    assert_output --partial 'Error 23'
    assert_failure
}

@test "full Make serial blocks Docker after source failure" {
    run run_full_make serial x86_64 SOURCE_STATUS=23
    assert_source_failure
}

@test "full Make parallel blocks Docker after source failure" {
    run run_full_make parallel aarch64 SOURCE_STATUS=23
    assert_source_failure
}

@test "full Make stops before Docker when integration fails" {
    run run_full_make parallel x86_64 INTEGRATION_STATUS=27
    assert_failure
    assert_output --partial 'Error 27'
    local expected="$BATS_TEST_TMPDIR/integration.jsonl"
    printf '%s\n' '["pre-commit","run","--all-files"]' '["pre-commit-ok"]' '["integration"]' > "$expected"
    assert_image_trace "$expected"
}

@test "full Make propagates build runtime and verifier failures" {
    local setting lane attempted diagnostic
    while IFS='|' read -r setting lane attempted diagnostic; do
        echo "# test_all failure: $setting" >&3
        run run_full_make parallel aarch64 "$setting"
        assert_failure
        assert_output --partial "$diagnostic"
        assert_full_trace linux/arm64 "$lane" "$attempted"
    done <<'CASES'
IMAGE_FAIL=base-build|base|4|stubbed base-build failure
IMAGE_BATS_STATUS=17|base|10|Error 17
IMAGE_FAIL=v1-build|v1|1|stubbed v1-build failure
IMAGE_FAIL=v2-multi-build|v2|1|stubbed v2-multi-build failure
IMAGE_FAIL=v2-native-build|v2|2|stubbed v2-native-build failure
IMAGE_FAIL=version|v2|6|verify-opencode2: version check failed
CASES
}
