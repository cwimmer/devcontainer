#!/usr/bin/env bats

load '../test_helper/common'
load '../test_helper/runner-server-package'
load '../test_helper/runner-server-go'
load_bats_helpers

@test "file --version succeeds" {
    run file --version
    assert_success
}

@test "file identifies /etc/passwd as text" {
    run file /etc/passwd
    assert_success
    assert_output --partial "text"
}

@test "file identifies /usr/bin/ls as ELF" {
    run file /usr/bin/ls
    assert_success
    assert_output --partial "ELF"
}

@test "image provides required GNU tools, Python venv, and pinned pre-commit" {
    run python3 /repo/tests/test_helper/test_environment.py prerequisites
    assert_success

    run bash -c 'set -e
        test "${BASH_VERSINFO[0]}" -ge 4
        make --version | grep -q "GNU Make"
        sed --version | grep -q "GNU sed"
        cp --version | grep -q "GNU coreutils"
        git --version
        jq --version
        test "$(pre-commit --version)" = "pre-commit 4.7.0"
        python3 -c "import sys; assert sys.version_info >= (3, 10)"
        directory="$(mktemp -d)"
        trap '\''rm -rf "$directory"'\'' EXIT
        python3 -m venv "$directory/venv"
        "$directory/venv/bin/python" -m pip --version'
    assert_success
}

@test "image-seeded source dependencies pass offline verification" {
    run python3 /repo/tests/test_helper/test_environment.py check
    assert_success
}

@test "Updatecli reports its Dockerfile pin through generated asdf defaults" {
    local expected temp actual command_status
    expected="$(sed -n 's/^ARG UPDATECLI_VERSION=//p' /repo/Dockerfile)"
    grep -Fx "updatecli $expected" /usr/local/share/asdf-tool-versions
    temp="$(mktemp -d)"
    ln -s /usr/local/share/asdf-tool-versions "$temp/.tool-versions"
    cd "$temp"
    run env -u ASDF_UPDATECLI_VERSION HOME="$temp" ASDF_DATA_DIR=/root/.asdf updatecli version --disable-version-check
    command_status="$status"
    actual="$(printf '%s\n' "$output" | sed -n 's/^[[:space:]]*Application:[[:space:]]*//p')"
    cd /
    rm -rf "$temp"
    test "$command_status" -eq 0
    test "$actual" = "$expected"
}

@test "yq uses the pinned asdf default and queries YAML" {
    local expected
    expected="$(sed -n 's/^ARG YQ_VERSION=//p' /repo/Dockerfile)"
    test -n "$expected"
    grep -Fx "yq $expected" /usr/local/share/asdf-tool-versions
    ln -s /usr/local/share/asdf-tool-versions "$BATS_TEST_TMPDIR/.tool-versions"
    cd "$BATS_TEST_TMPDIR"
    unset ASDF_YQ_VERSION
    export ASDF_DATA_DIR=/root/.asdf
    test "$(command -v yq)" = "$ASDF_DATA_DIR/shims/yq"

    run yq --version
    assert_success
    assert_output "yq (https://github.com/mikefarah/yq/) version v$expected"

    printf 'name: devcontainer\n' > sample.yaml
    run yq '.name' sample.yaml
    assert_success
    assert_output 'devcontainer'
}

@test "Runner.Server matches its release pin and serves connection data" {
    local expected arch probe="$BATS_TEST_TMPDIR/runner-server-probe"
    expected="$(sed -n 's/^ARG RUNNER_SERVER_VERSION=//p' "$REPO_ROOT/Dockerfile")"
    case "$(dpkg --print-architecture)" in
        amd64) arch=x64 ;;
        arm64) arch=arm64 ;;
        *) return 1 ;;
    esac
    run verify_runner_server_package /opt/runner-server "$expected" "$arch"
    assert_success
    run runner_server_go /usr/bin/go build -o "$probe" \
        "$REPO_ROOT/tests/test_helper/runner-server-http.go" \
        "$REPO_ROOT/tests/test_helper/runner-server-probe.go"
    assert_success
    run "$probe" /opt/runner-server/Runner.Server
    assert_success
}
