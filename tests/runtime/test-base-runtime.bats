#!/usr/bin/env bats

load '../test_helper/common'
load '../test_helper/runner-server-package'
load '../test_helper/runner-server-go'
load_bats_helpers

@test "Base runs Ubuntu 26.04" {
    # shellcheck disable=SC1091
    . /etc/os-release
    assert_equal "$ID" ubuntu
    assert_equal "$VERSION_ID" 26.04
}

@test "doctl is native and reports its pin" {
    local pin elf
    pin=$(sed -n 's/^ARG DOCTL_VERSION=//p' "$REPO_ROOT/Dockerfile")
    [[ -n $pin ]]
    elf=$(file -L "$(command -v doctl)")
    case "$(dpkg --print-architecture)" in
        amd64) [[ $elf == *x86-64* ]] ;;
        arm64) [[ $elf == *aarch64* ]] ;;
        *) return 1 ;;
    esac
    run doctl version
    assert_success
    assert_equal "$(awk 'NR==1 {print $3}' <<< "$output")" "$pin-release"
}

@test "installed gh package matches the checkout pin" {
    local expected
    expected=$(sed -n 's/^ARG GH_VERSION=//p' "$REPO_ROOT/Dockerfile")
    [[ -n $expected ]]
    run dpkg-query -W -f='${Status} ${Version}' gh
    assert_success
    assert_output "install ok installed $expected"
}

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
    run file -L /usr/bin/ls
    assert_success
    assert_output --partial "ELF"
}

@test "installed BATS and helper trees match the checkout pins" {
    run bash "$REPO_ROOT/scripts/bats-tools.sh" check-installed
    assert_success
}

@test "the selected runner reports the checkout pin" {
    expected="$(sed -n 's/^ARG BATS_VERSION=//p' "$REPO_ROOT/Dockerfile")"
    run "$BATS_ROOT/bin/bats" --version
    assert_success
    assert_output "Bats $expected"
}

@test "downstream Python and development commands work offline" {
    run bash "$REPO_ROOT/scripts/image-prerequisites.sh"
    assert_success
    git --version
    jq --version
    python3 -m pip --version
    python3 -m venv "$BATS_TEST_TMPDIR/venv"
    "$BATS_TEST_TMPDIR/venv/bin/python" -m pip --version
    pipx --version
    expected=$(sed -n 's/^ARG REUSE_VERSION=//p' "$REPO_ROOT/Dockerfile")
    [[ -n $expected ]]
    run pipx runpip reuse show reuse
    assert_success
    assert_line "Version: $expected"
    reuse --version
    cz version
}

@test "svu reports its Dockerfile pin through generated asdf defaults" {
    local expected
    expected="$(sed -n 's/^ARG SVU_VERSION=//p' /repo/Dockerfile)"
    test -n "$expected"
    grep -Fx "svu $expected" /usr/local/share/asdf-tool-versions
    ln -s /usr/local/share/asdf-tool-versions "$BATS_TEST_TMPDIR/.tool-versions"
    cd "$BATS_TEST_TMPDIR"
    run env -u ASDF_SVU_VERSION ASDF_DATA_DIR=/root/.asdf svu --version
    assert_success
    assert_equal "$(awk '$1 == "GitVersion:" {print $2}' <<< "$output")" "$expected"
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
