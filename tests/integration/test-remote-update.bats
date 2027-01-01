#!/usr/bin/env bats

load '../test_helper/common'
load_bats_helpers

setup() {
    local tool executable
    fixture=$(cd -- "$BATS_TEST_TMPDIR" && pwd -P)
    repo="$fixture/remote checkout"
    mkdir -p -- "$fixture"/{bin,home,outside} "$repo/scripts"
    cp -- "$REPO_ROOT/scripts/update-devcontainer.sh" "$repo/scripts/"

    for tool in bash dirname env; do
        executable=$(type -P "$tool")
        # Anchor relative PATH entries before launching from outside the fixture checkout.
        if [[ "$executable" != /* ]]; then
            executable="$PWD/$executable"
        fi
        ln -s -- "$executable" "$fixture/bin/$tool"
    done

    cat > "$fixture/bin/record-command" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
command_name=${0##*/}
printf '%s\0' "$command_name" "$PWD" "$#" "$@" >> "$CALL_LOG"
if [[ "$command_name:${1-}" == "$FAIL_STAGE" ]]; then
    exit 23
fi
SH
    chmod +x -- "$fixture/bin/record-command"
    ln -s -- record-command "$fixture/bin/make"
    ln -s -- record-command "$fixture/bin/git"
}

run_remote_driver() {
    : > "$fixture/calls" || return
    (
        cd -- "$fixture/outside" || exit
        "$fixture/bin/env" -i PATH="$fixture/bin" HOME="$fixture/home" \
            CALL_LOG="$fixture/calls" FAIL_STAGE="${1-}" \
            bash "$repo/scripts/update-devcontainer.sh"
    )
}

assert_call_trace() {
    local remaining=$1
    local -a call
    while (( remaining > 0 )) && read -r -a call; do
        printf '%s\0' "${call[0]}" "$repo" "$((${#call[@]} - 1))" "${call[@]:1}"
        remaining=$((remaining - 1))
    done > "$fixture/expected" <<'CALLS'
make pre-commit
make upgrade
git add -- Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 .pre-commit-config.yaml
git status --short
git diff HEAD
make setup_tests
make test_all
CALLS
    cmp -- "$fixture/expected" "$fixture/calls"
}

@test "remote update validates unchanged pins from the checkout root" {
    run run_remote_driver
    assert_success
    assert_call_trace 7
}

@test "remote update returns the first failing stage status" {
    local stage count=0
    for stage in make:pre-commit make:upgrade git:add git:status git:diff make:setup_tests make:test_all; do
        echo "# failed stage: $stage" >&3
        count=$((count + 1))
        run run_remote_driver "$stage"
        assert_failure 23
        assert_call_trace "$count"
    done
}
