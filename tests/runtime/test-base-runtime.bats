#!/usr/bin/env bats

load '../test_helper/common'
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
