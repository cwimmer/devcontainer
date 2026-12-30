#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/image-build'
load_bats_helpers

@test "base image pins yq to stable v4" {
    grep -Ex 'ARG YQ_VERSION=4\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server keeps a target-architecture self-contained release" {
    grep -Ex 'ARG RUNNER_SERVER_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
    grep -Fx 'ARG TARGETARCH' "$REPO_ROOT/Dockerfile"
    grep -F 'amd64) runtime_arch=x64' "$REPO_ROOT/Dockerfile"
    grep -F 'arm64) runtime_arch=arm64' "$REPO_ROOT/Dockerfile"
    grep -F 'Unsupported architecture' "$REPO_ROOT/Dockerfile"
    grep -F "runner.server-linux-\${runtime_arch}.tar.gz" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server installation validates upstream release identity" {
    grep -F 'Runner.Server.deps.json' "$REPO_ROOT/Dockerfile"
    grep -F "\"Runner.Server/\" + \$version" "$REPO_ROOT/Dockerfile"
    grep -F '".NETCoreApp,Version=")' "$REPO_ROOT/Dockerfile"
    grep -F "endswith(\"/linux-\" + \$arch)" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server build verifies essential self-contained files" {
    local file
    for file in Runner.Server.dll Runner.Server.runtimeconfig.json System.Private.CoreLib.dll libcoreclr.so libhostfxr.so libhostpolicy.so; do
        grep -E '^[[:space:]]*&& for file in .*; do \\$' "$REPO_ROOT/Dockerfile" | grep -Fw "$file"
    done
    grep -F "test -f \"/opt/runner-server/\$file\" || exit 1" "$REPO_ROOT/Dockerfile"
    grep -F '(.runtime // {}) + (.native // {})' "$REPO_ROOT/Dockerfile"
    grep -F "test -f \"/opt/runner-server/\${asset##*/}\"" "$REPO_ROOT/Dockerfile"
    grep -F 'System.Private.CoreLib.dll' "$REPO_ROOT/Dockerfile"
    grep -F 'appsettings.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot' "$REPO_ROOT/Dockerfile"
    grep -F 'asset-manifest.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot/index.html' "$REPO_ROOT/Dockerfile"
    grep -F '.resources' "$REPO_ROOT/Dockerfile"
    grep -F 'Runner.Server.dll")' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server native prerequisites preserve existing image variants" {
    local dependency variant
    for dependency in ca-certificates libc6 libgcc-s1 libgssapi-krb5-2 libicu74 libssl3t64 libstdc++6 tzdata zlib1g; do
        awk -v name="$dependency" '$1 == name { found = 1 } END { exit !found }' "$REPO_ROOT/Dockerfile"
    done
    grep -F 'DEBIAN_FRONTEND=noninteractive apt-get install' "$REPO_ROOT/Dockerfile"
    for variant in Dockerfile.OpenCode Dockerfile.OpenCode2; do
        grep -Fx 'FROM ghcr.io/cwimmer/devcontainer:latest' "$REPO_ROOT/$variant"
    done
}

@test "image trace rejects invalid JSONL and incorrect calls" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" record
    : > "$expected"
    assert_image_trace "$expected"

    image_call run -v '/copied repo:/repo' 'repo:latest' > "$expected"
    cp -- "$expected" "$IMAGE_LOG"
    assert_image_trace "$expected"

    for record in '' 'not-json' '{}' '[]' '[""]' '["run",1]' \
        '["run"] ["run"]' $'["run",\n"repo:latest"]' $'\357\273\277["run"]'; do
        cat -- "$expected" > "$IMAGE_LOG"
        printf '%s\n' "$record" >> "$IMAGE_LOG"
        run assert_image_trace "$expected"
        assert_failure
        assert_output --partial 'record 2'
    done
    cat -- "$expected" > "$IMAGE_LOG"
    printf '["\377"]\n' >> "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'UTF-8'

    image_call run -v /copied repo:/repo 'repo:latest' > "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'image traces differ'

    cp -- "$expected" "$IMAGE_LOG"
    image_call unknown >> "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'image traces differ'

    cp -- "$expected" "$IMAGE_LOG"
    image_call run 'repo:latest' gh --version >> "$expected"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'image traces differ'
}

@test "image Docker recorder rejects incomplete inspect calls" {
    setup_image_build
    run "$IMAGE_BIN/docker" image inspect --format
    assert_failure 1
    [[ "$(wc -l < "$IMAGE_LOG")" -eq 1 ]]
    jq -e -s '. == [["image","inspect","--format"]]' "$IMAGE_LOG"
}

@test "image Docker recorder rejects a lossy argument record before dispatch" {
    setup_image_build
    run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" \
        image inspect --format '{{.Id}}' $'example/opencode-v2:\377'
    assert_failure 1
    refute_output --partial "$TRACE_IMAGE_ID"
    [[ ! -s "$IMAGE_LOG" ]]
}

@test "image Docker stub records the runtime suite and rejects decoys" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl"
    local image=ghcr.io/cwimmer/devcontainer:latest runner=/repo/tests/run-image-tests.sh
    local scenario bats_pin
    bats_pin=$(sed -n 's/^ARG BATS_VERSION=//p' "$IMAGE_REPO/Dockerfile")
    local -a prefix=(run --rm -e "ASDF_BATS_VERSION=$bats_pin" -v "$IMAGE_REPO:/repo" -w /repo/tests "$image")
    local -a arguments

    for scenario in success injected environment mount trailing unsupported extra-option; do
        : > "$IMAGE_LOG"
        case "$scenario" in
            success|injected) arguments=("${prefix[@]}" bash "$runner") ;;
            environment) arguments=(run --rm -e "TEST=$runner" "$image" not-a-command) ;;
            mount) arguments=(run --rm -v "$runner:/data" "$image" not-a-command) ;;
            trailing) arguments=("${prefix[@]}" bash "$runner" unexpected.bats) ;;
            unsupported) arguments=("${prefix[@]}" bash /repo/tests/run-bats.sh) ;;
            extra-option) arguments=(run --rm --pull=never "${prefix[@]:2}" bash "$runner") ;;
        esac
        case "$scenario" in
            success)
                run "$IMAGE_BIN/docker" "${arguments[@]}"
                assert_success
                ;;
            injected|extra-option)
                run env IMAGE_BATS_STATUS=17 "$IMAGE_BIN/docker" "${arguments[@]}"
                if [[ "$scenario" == injected ]]; then assert_failure 17; else assert_failure 1; fi
                ;;
            *)
                run "$IMAGE_BIN/docker" "${arguments[@]}"
                assert_failure 1
                ;;
        esac
        image_call "${arguments[@]}" > "$expected"
        assert_image_trace "$expected"
    done
}

@test "image Docker recorder preserves malformed arguments and requires a writable log" {
    setup_image_build
    local scenario expected
    local wrong_id=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    local -a arguments
    for scenario in no-arguments empty-reference incomplete-build quoted-argument wrong-id; do
        : > "$IMAGE_LOG"
        case "$scenario" in
            no-arguments)
                arguments=()
                expected='[[]]'
                ;;
            empty-reference)
                arguments=(image inspect --format '{{.Id}}' '')
                expected='[["image","inspect","--format","{{.Id}}",""]]'
                ;;
            incomplete-build)
                arguments=(buildx build --tag)
                expected='[["buildx","build","--tag"]]'
                ;;
            quoted-argument)
                arguments=(rmi --unexpected $'space "quote"\nnext')
                expected='[["rmi","--unexpected","space \"quote\"\nnext"]]'
                ;;
            wrong-id)
                arguments=(run --rm --pull=never "$wrong_id" opencode --version)
                expected="[[\"run\",\"--rm\",\"--pull=never\",\"$wrong_id\",\"opencode\",\"--version\"]]"
                ;;
        esac
        run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" "${arguments[@]}"
        assert_failure 1
        [[ "$(wc -l < "$IMAGE_LOG")" -eq 1 ]]
        jq -e -s --argjson expected "$expected" '. == $expected' "$IMAGE_LOG"
    done

    : > "$IMAGE_LOG"
    local saved_log="$BATS_TEST_TMPDIR/inspect-success.jsonl"
    local -a inspect_args=(image inspect --format '{{.Id}}' example/opencode-v2:logging)
    run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" "${inspect_args[@]}"
    assert_success
    assert_output "$TRACE_IMAGE_ID"
    cp -- "$IMAGE_LOG" "$saved_log"

    run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_LOG="$IMAGE_REPO" "$IMAGE_BIN/docker" "${inspect_args[@]}"
    assert_failure
    refute_output --partial "$TRACE_IMAGE_ID"
    cmp -- "$saved_log" "$IMAGE_LOG"
}

@test "image traces cover all six Make targets" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" arch platform target
    local -a targets
    for arch in x86_64 arm64 aarch64; do
        platform=linux/arm64
        targets=(test test_opencode test_opencode2 test_native_opencode2)
        if [[ $arch == x86_64 ]]; then
            platform=linux/amd64
            # These two recipes leave platform selection to Docker.
            targets+=(test_native test_native_opencode)
        elif [[ $arch == aarch64 ]]; then
            # Exercise the shared arm64 alias once.
            targets=(test_native_opencode2)
        fi
        for target in "${targets[@]}"; do
            echo "# image target: $target, HOST_ARCH=$arch" >&3
            run run_image_make "HOST_ARCH=$arch" "$target"
            assert_success
            expected_make_image_calls "$target" "$platform" > "$expected"
            assert_image_trace "$expected"
        done
    done
}

@test "local children need only the published Base" {
    setup_image_build
    for file in Dockerfile.OpenCode Dockerfile.OpenCode2; do
        grep -Fx 'FROM ghcr.io/cwimmer/devcontainer:latest' "$IMAGE_REPO/$file"
    done
    run run_image_make test_opencode test_opencode2
    assert_success
    jq -es 'map(select(.[0]=="buildx" and .[1]=="build") | .[index("--tag")+1])
      | unique == ["ghcr.io/cwimmer/devcontainer-opencode1:latest",
                   "ghcr.io/cwimmer/devcontainer-opencode2:latest",
                   "ghcr.io/cwimmer/devcontainer:latest"]' "$IMAGE_LOG"
}

@test "image trace selects the detected host platform" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" platform other_arch
    case "$(uname -m)" in
        aarch64|arm64) platform=linux/arm64; other_arch=x86_64 ;;
        *) platform=linux/amd64; other_arch=arm64 ;;
    esac
    # A caller's GNU Make flags must not override the fixture's detection.
    GNUMAKEFLAGS="HOST_ARCH=$other_arch" run run_image_make test_native_opencode2
    assert_success
    expected_make_image_calls test_native_opencode2 "$platform" > "$expected"
    assert_image_trace "$expected"
}

run_image_make() {
    : > "$IMAGE_LOG" || return
    env -u MAKEFLAGS -u GNUMAKEFLAGS -u MFLAGS -u MAKELEVEL -u MAKEOVERRIDES -u MAKEFILES \
        -u HOST_ARCH -u NATIVE_PLATFORM IMAGE_ID="$TRACE_IMAGE_ID" \
        make -s -C "$IMAGE_REPO" "$@"
}

assert_image_prefix() {
    local expected=$1 count=$2 prefix_file="$BATS_TEST_TMPDIR/expected-prefix.jsonl"
    head -n "$count" -- "$expected" > "$prefix_file" || return
    assert_image_trace "$prefix_file"
}

@test "image traces stop at the failing Make call" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" target count stage diagnostic
    for target in test test_native test_opencode test_native_opencode test_opencode2 test_native_opencode2; do
        echo "# failed runtime suite: $target" >&3
        IMAGE_BATS_STATUS=17 run run_image_make HOST_ARCH=x86_64 "$target"
        assert_failure
        assert_output --partial 'Error 17'
        expected_make_image_calls "$target" linux/amd64 > "$expected"
        count=9
        [[ "$target" != test_native* ]] || count=8
        assert_image_prefix "$expected" "$count"
    done

    while read -r target stage count; do
        echo "# failed build: $target, $stage" >&3
        IMAGE_FAIL="$stage" run run_image_make HOST_ARCH=x86_64 "$target"
        assert_failure
        assert_output --partial "stubbed $stage failure"
        expected_make_image_calls "$target" linux/amd64 > "$expected"
        assert_image_prefix "$expected" "$count"
    done <<'CASES'
test_opencode2 base-build 4
test_native_opencode2 base-build 4
test_opencode2 v2-multi-build 10
test_opencode2 v2-native-build 11
test_native_opencode2 v2-native-build 9
test_opencode v1-build 10
test_native_opencode v1-build 9
CASES

    expected_make_image_calls test_native_opencode2 linux/amd64 > "$expected"
    for stage in missing-image version mismatch; do
        echo "# failed Make verifier: $stage" >&3
        case "$stage" in
            missing-image)
                IMAGE_FAIL=missing-image run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=10 diagnostic='failed to inspect local image'
                ;;
            version)
                IMAGE_FAIL=version run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=12 diagnostic='version check failed'
                ;;
            mismatch)
                IMAGE_VERSION_OUTPUT=0.0.0 run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=12 diagnostic='version mismatch'
                ;;
        esac
        assert_failure
        assert_output --partial "$diagnostic"
        assert_image_prefix "$expected" "$count"
    done
}

@test "image verifier uses the inspected ID and the checkout pin outside its directory" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin version
    local image_ref=example/opencode-v2:spaced script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")
    expected_v2_verifier_calls "$image_ref" "$TRACE_IMAGE_ID" > "$expected"
    cd -- "$BATS_TEST_TMPDIR"
    for version in "$pin" "v$pin"; do
        : > "$IMAGE_LOG"
        run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_VERSION_OUTPUT="$version" sh "$script" "$image_ref"
        assert_success
        assert_output --partial "OpenCode v2 image verified: $pin"
        assert_image_trace "$expected"
    done

    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=2.8.14/' "$IMAGE_REPO/Dockerfile.OpenCode2"
    : > "$IMAGE_LOG"
    run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_VERSION_OUTPUT='OpenCode v2.8.14' sh "$script" "$image_ref"
    assert_success
    assert_output --partial 'OpenCode v2 image verified: 2.8.14'
    assert_image_trace "$expected"
}

@test "image verifier rejects invalid input before touching Docker" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin_case pin diagnostic arguments
    local image_ref=example/opencode-v2:failure script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    local dockerfile="$IMAGE_REPO/Dockerfile.OpenCode2"
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$dockerfile")
    : > "$expected"

    for arguments in missing empty extra; do
        case "$arguments" in
            missing) run sh "$script" ;;
            empty) run sh "$script" '' ;;
            extra) run sh "$script" "$image_ref" extra ;;
        esac
        assert_failure 2
        assert_output --partial 'Usage:'
        assert_image_trace "$expected"
    done

    for pin_case in missing-file absent empty duplicate; do
        diagnostic='expected exactly one non-empty OPENCODE_VERSION pin'
        case "$pin_case" in
            missing-file) rm -- "$dockerfile"; diagnostic='Dockerfile not found' ;;
            absent) sed -i '/^ARG OPENCODE_VERSION=/d' "$dockerfile" ;;
            empty) sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=/' "$dockerfile" ;;
            duplicate) printf '\nARG OPENCODE_VERSION=%s\n' "$pin" >> "$dockerfile" ;;
        esac
        run sh "$script" "$image_ref"
        assert_failure 1
        assert_output --partial "$diagnostic"
        assert_image_trace "$expected"
        cp -- "$REPO_ROOT/Dockerfile.OpenCode2" "$dockerfile"
    done
}

@test "image verifier stops at the failing Docker or version check" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin stage count diagnostic
    local image_ref=example/opencode-v2:failure script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    local -a settings
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")
    expected_v2_verifier_calls "$image_ref" "$TRACE_IMAGE_ID" > "$expected"

    for stage in missing-image invalid-id metadata version empty-output mismatch; do
        : > "$IMAGE_LOG"
        case "$stage" in
            missing-image) settings=(IMAGE_FAIL=missing-image); count=1 diagnostic='failed to inspect local image' ;;
            invalid-id) settings=(IMAGE_ID=); count=1 diagnostic='invalid or empty image ID' ;;
            metadata) settings=(IMAGE_FAIL=metadata); count=2 diagnostic='metadata check failed' ;;
            version) settings=(IMAGE_VERSION_STATUS=9 "IMAGE_VERSION_OUTPUT=$pin"); count=3 diagnostic='version check failed' ;;
            empty-output) settings=(IMAGE_VERSION_OUTPUT=); count=3 diagnostic='version output was empty' ;;
            mismatch) settings=(IMAGE_VERSION_OUTPUT=0.0.0); count=3 diagnostic="version mismatch: expected $pin, actual 0.0.0" ;;
        esac
        run env IMAGE_ID="$TRACE_IMAGE_ID" "${settings[@]}" sh "$script" "$image_ref"
        assert_failure 1
        assert_output --partial "$diagnostic"
        assert_image_prefix "$expected" "$count"
    done
}

@test "image builder falls back to creation and stops if creation fails" {
    setup_image_build
    local normal="$BATS_TEST_TMPDIR/normal.jsonl" fallback="$BATS_TEST_TMPDIR/fallback.jsonl"
    expected_make_image_calls test_native_opencode2 linux/amd64 > "$normal"
    {
        head -n 1 -- "$normal"
        image_call buildx create --name builder
        tail -n +2 -- "$normal"
    } > "$fallback"

    IMAGE_FAIL=builder-inspect run run_image_make HOST_ARCH=x86_64 test_native_opencode2
    assert_success
    assert_output --partial 'stubbed builder inspection failure'
    assert_image_trace "$fallback"

    IMAGE_FAIL=builder-create run run_image_make HOST_ARCH=x86_64 test_native_opencode2
    assert_failure
    assert_output --partial 'stubbed builder creation failure'
    assert_image_prefix "$fallback" 2
}

@test "image cleanup continues after failed removals" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" failure diagnostic
    {
        image_call buildx rm builder
        image_call rmi ghcr.io/cwimmer/devcontainer:latest
        image_call rmi ghcr.io/cwimmer/devcontainer-opencode1:latest
        image_call rmi ghcr.io/cwimmer/devcontainer-opencode2:latest
    } > "$expected"
    for failure in remove-builder remove; do
        diagnostic='stubbed image removal failure'
        [[ "$failure" != remove-builder ]] || diagnostic='stubbed builder removal failure'
        IMAGE_FAIL="$failure" run run_image_make clean
        assert_success
        assert_output --partial "$diagnostic"
        assert_image_trace "$expected"
    done
}
