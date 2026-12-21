#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/runner-server-package'
load 'test_helper/runner-server-go'
load_bats_helpers

setup() {
    package="$BATS_TEST_TMPDIR/package with spaces"
    manifest="$package/Runner.Server.deps.json"
    bin="$BATS_TEST_TMPDIR/bin"
    export STARTUP_MARKER="$BATS_TEST_TMPDIR/started"
    mkdir "$package" "$bin"
    cat > "$package/Runner.Server" <<'SH'
#!/bin/sh
touch "$STARTUP_MARKER"
SH
    chmod +x "$package/Runner.Server"
    ln -s "$package/Runner.Server" "$bin/Runner.Server"
    files=(Runner.Server.dll Runner.Server.runtimeconfig.json System.Private.CoreLib.dll
        libcoreclr.so libhostfxr.so libhostpolicy.so)
    local file
    for file in "${files[@]}"; do
        touch "$package/$file"
    done
    export PATH="$bin:$PATH"
    write_manifest 3.14.0 x64
    cp "$manifest" "$BATS_TEST_TMPDIR/valid.json"
}

write_manifest() {
    jq -n --arg project "Runner.Server/$1" --arg target ".NETCoreApp,Version=v8.0/linux-$2" '{
        libraries: {($project): {type: "project"}, "Other/1.0.0": {type: "package"}},
        runtimeTarget: {name: $target},
        metadata: ["café", "雪", "�", "01", "+1", ".1", "1."]
    }' > "$manifest"
}

reject_package() {
    local diagnostic="$1"
    run verify_runner_server_package "$package" "${2-3.14.0}" "${3-x64}"
    assert_failure
    assert_output --partial "$diagnostic"
    test ! -e "$STARTUP_MARKER"
}

append_raw_metadata() {
    sed '$d' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    printf ', "extra": %s\n}\n' "$1" >> "$manifest"
}

@test "Runner.Server accepts both release architectures and changed pins" {
    local version architecture
    for version in 3.14.0 9.8.7; do
        for architecture in x64 arm64; do
            write_manifest "$version" "$architecture"
            run verify_runner_server_package "$package" "$version" "$architecture"
            assert_success
            test ! -e "$STARTUP_MARKER"
        done
    done
}

@test "Runner.Server rejects invalid expected identity and dependency metadata" {
    reject_package 'expected version' ''
    reject_package 'unsupported runtime architecture' 3.14.0 s390x
    reject_package 'project library' 9.8.7
    reject_package 'runtime target' 3.14.0 arm64

    jq '.runtimeTarget.name = "other/linux-x64"' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    reject_package 'runtime target'
    jq '.libraries["Runner.Server/3.14.0"].type = "package"' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    reject_package 'project library'
    jq '.libraries["Runner.Server/3.14.0"] = 1' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    reject_package 'project library'
    jq '.runtimeTarget = 1' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    reject_package 'runtime target'
    rm "$manifest"
    reject_package 'Runner.Server.deps.json'
    printf '{\n' > "$manifest"
    reject_package 'invalid JSON'
    printf '{}\n' > "$manifest"
    cat "$BATS_TEST_TMPDIR/valid.json" >> "$manifest"
    reject_package 'invalid JSON'
}

@test "Runner.Server rejects a nonregular dependency manifest without blocking" {
    rm "$manifest"
    mkfifo "$manifest"
    # The child Bash expands its own positional parameters.
    # shellcheck disable=SC2016
    run timeout 2s bash -c 'source "$1"; verify_runner_server_package "$2" 3.14.0 x64' \
        bash "$REPO_ROOT/tests/test_helper/runner-server-package.bash" "$package"
    assert_failure
    assert_output --partial 'Runner.Server.deps.json: expected a readable regular file'
    test ! -e "$STARTUP_MARKER"
}

@test "Runner.Server rejects invalid UTF-8 in dependency metadata" {
    append_raw_metadata $'"\377"'
    reject_package 'Runner.Server.deps.json: expected readable UTF-8'
}

@test "Runner.Server rejects non-JSON numeral 01" {
    append_raw_metadata 01
    reject_package 'valid JSON literals and numbers'
}

@test "Runner.Server rejects non-JSON numeral +1" {
    append_raw_metadata +1
    reject_package 'valid JSON literals and numbers'
}

@test "Runner.Server rejects non-JSON numeral .1" {
    append_raw_metadata .1
    reject_package 'valid JSON literals and numbers'
}

@test "Runner.Server rejects non-JSON numeral 1." {
    append_raw_metadata 1.
    reject_package 'valid JSON literals and numbers'
}

@test "Runner.Server rejects duplicate project entries" {
    jq '.libraries["Runner.Server/9.9.9"] = {type:"project"}' "$BATS_TEST_TMPDIR/valid.json" > "$manifest"
    reject_package 'project library'
}

@test "Runner.Server rejects missing or nonexecutable package files" {
    local file
    for file in Runner.Server "${files[@]}"; do
        mv "$package/$file" "$package/saved"
        reject_package "missing $file"
        mv "$package/saved" "$package/$file"
    done
    rm "$package/Runner.Server.dll"
    mkdir "$package/Runner.Server.dll"
    reject_package 'missing Runner.Server.dll'
    rmdir "$package/Runner.Server.dll"
    touch "$package/Runner.Server.dll"
    chmod 0644 "$package/Runner.Server"
    reject_package 'Runner.Server is not executable'
}

@test "Runner.Server rejects absent and shadowed PATH apphosts" {
    local tools="$BATS_TEST_TMPDIR/tools" command tool
    mkdir "$tools"
    for command in jq cmp realpath; do
        tool="$(command -v "$command")"
        ln -s "$tool" "$tools/$command"
    done
    PATH="$tools" reject_package 'Runner.Server PATH'
    cp "$package/Runner.Server" "$tools/Runner.Server"
    PATH="$tools:$PATH" reject_package 'Runner.Server PATH'
}

@test "Runner.Server rejects a shadowing apphost even when Bash cached the installed path" {
    local first="$BATS_TEST_TMPDIR/earlier"
    mkdir "$first"
    export PATH="$first:$PATH"
    hash Runner.Server
    cp "$package/Runner.Server" "$first/Runner.Server"
    reject_package 'Runner.Server PATH'
}

@test "Runner.Server rejects a shadowing symlink whose target ends in a newline" {
    local other="$package/"$'Runner.Server\n'
    cp "$package/Runner.Server" "$other"
    ln -sfn "$other" "$bin/Runner.Server"
    reject_package 'Runner.Server PATH'
}

@test "Runner.Server Go probe regressions pass offline" {
    local helpers="$REPO_ROOT/tests/test_helper"
    GOROOT=/nonexistent GOFIPS140=v1.99.0 \
        run runner_server_go go test -count=1 -timeout=30s \
        "$helpers/runner-server-http.go" "$helpers/runner-server-http_test.go" \
        "$helpers/runner-server-probe.go" "$helpers/runner-server-probe_test.go"
    assert_success
}
