#!/usr/bin/env bats

load 'test_helper/common'
load_bats_helpers

setup_file() {
    installed_pre_commit=$(pre-commit --version) || return
    export installed_pre_commit
}

setup() {
    local tool executable
    fixture="$BATS_TEST_TMPDIR/startup fixture"
    repo="$fixture/work space"
    outside="$fixture/outside"
    mkdir -p -- "$fixture"/{bin,home,tmp} "$outside" "$repo"

    for tool in awk bash cp dirname env git jq make pre-commit sed uname; do
        if ! executable=$(type -P "$tool"); then
            fail "$tool is required for the startup fixture"
            return 1
        fi
        # Anchor relative PATH entries without resolving venv symlinks.
        if [[ "$executable" != /* ]]; then
            executable="$PWD/$executable"
        fi
        ln -s -- "$executable" "$fixture/bin/$tool"
    done
    mv -- "$fixture/bin/pre-commit" "$fixture/bin/real-pre-commit"
    mv -- "$fixture/bin/make" "$fixture/bin/real-make"

    cat > "$fixture/bin/python3" <<'BASH'
#!/usr/bin/env bash
case "$*" in
    --version) printf '%s\n' "${PYTHON_VERSION:-Python 3.10.0}" ;;
    '-m venv --help'|'-m ensurepip --version') [[ $2 != "${FAIL_MODULE:-}" ]] ;;
    *) exit 2 ;;
esac
BASH
    chmod +x -- "$fixture/bin/python3"

    cat > "$fixture/bin/startup-command" <<'BASH'
#!/usr/bin/env bash
set -e
command_name=${0##*/}
if [[ $# == 1 && $1 == --version ]]; then
    if [[ $command_name == pre-commit && -n ${BAD_VERSION:-} ]]; then
        printf '%s\n' "$BAD_VERSION"
        exit 0
    fi
    exec "real-$command_name" "$@"
fi
printf '%s\0' "$PWD" "$command_name" "$#" "$@" >> "$STAGE_LOG"
if [[ "$command_name" == "${FAIL_COMMAND:-}" ]]; then
    exit "$FAIL_STATUS"
fi
if [[ "$command_name" == pre-commit ]]; then
    exec real-pre-commit "$@"
fi
BASH
    chmod +x -- "$fixture/bin/startup-command"
    for tool in make workflow-parser pre-commit; do
        ln -s startup-command "$fixture/bin/$tool"
    done

    install_fixture_files "$repo"
    init_repo "$repo"
}

in_fixture() {
    local directory=$1
    shift
    (
        cd -- "$directory" || exit
        "$fixture/bin/env" -i PATH="$fixture/bin" HOME="$fixture/home" TMPDIR="$fixture/tmp" \
            PRE_COMMIT_HOME="$fixture/pre-commit" GIT_CONFIG_GLOBAL=/dev/null \
            GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL= \
            STAGE_LOG="$fixture/stages" HOOK_LOG="$fixture/hooks" "$@"
    )
}

init_repo() {
    in_fixture "$1" git init -q --template=
    in_fixture "$1" git config --local user.name 'Startup tests'
    in_fixture "$1" git config --local user.email 'startup@example.invalid'
}

install_fixture_files() {
    local workspace=$1
    mkdir -p "$workspace/scripts/ci"
    cp -- "$REPO_ROOT/Makefile" "$workspace/"
    cp -- "$REPO_ROOT/scripts/pre-commit-version.sh" "$workspace/scripts/"
    sed "s/^ARG PRE_COMMIT_VERSION=.*/ARG PRE_COMMIT_VERSION=${installed_pre_commit#pre-commit }/" \
        "$REPO_ROOT/Dockerfile" > "$workspace/Dockerfile"
    cp -- "$REPO_ROOT/scripts/image-prerequisites.sh" "$workspace/scripts/real-prerequisites.sh"
    cat > "$workspace/scripts/image-prerequisites.sh" <<'BASH'
printf '%s\0' "$PWD" prerequisites "$#" "$@" >> "$STAGE_LOG"
if [[ ${FAIL_COMMAND:-} == prerequisites ]]; then
    exit "$FAIL_STATUS"
fi
exec bash scripts/real-prerequisites.sh "$@"
BASH
    echo 'exec workflow-parser "$@"' > "$workspace/scripts/ci/workflow-parser.sh"
    cat > "$workspace/.pre-commit-config.yaml" <<'YAML'
repos:
  - repo: local
    hooks:
      - id: fixture-check
        name: Fixture check
        entry: bash check-fixture.bash
        language: system
        always_run: true
        pass_filenames: false
YAML
    cat > "$workspace/check-fixture.bash" <<'BASH'
printf '%s\n' installed >> "$HOOK_LOG"
BASH
}

write_legacy_hook() {
    mkdir -p -- "${1%/*}"
    cat > "$1" <<'SH'
#!/bin/sh
printf '%s\n' legacy >> "$HOOK_LOG"
SH
    chmod +x -- "$1"
}

startup() {
    local workspace=$1
    shift
    in_fixture "$outside" env "$@" real-make -C "$workspace" install-dev-tools
}

assert_stages() {
    local workspace=$1 count=$2
    {
        printf '%s\0' "$workspace" prerequisites 0
        if (( count >= 2 )); then
            printf '%s\0' "$workspace" make 1 setup_tests
        fi
        if (( count >= 3 )); then
            printf '%s\0' "$workspace" workflow-parser 1 setup
        fi
        if (( count >= 4 )); then
            printf '%s\0' "$workspace" pre-commit 2 install --install-hooks
        fi
    } > "$fixture/expected-stages"
    if ! cmp -s -- "$fixture/expected-stages" "$fixture/stages"; then
        echo 'Expected stage records (directory, executable, argument count, arguments):'
        tr '\0' '\n' < "$fixture/expected-stages"
        if [[ -f "$fixture/stages" ]]; then
            echo 'Actual stage records:'
            tr '\0' '\n' < "$fixture/stages"
        fi
        fail 'startup ran different commands, or ran them in a different checkout'
    fi
}

assert_stage_failure() {
    local expected_status=$1 stage=$2
    assert_failure 2
    assert_line "Development container setup failed: $stage (exit $expected_status)"
    refute_output --partial 'Development container setup complete.'
}

@test "repeated startup runs in the spaced checkout and preserves both hooks" {
    write_legacy_hook "$repo/.git/hooks/pre-commit"

    run startup "$repo"
    assert_success
    assert_line 'Development container setup complete.'
    assert_stages "$repo" 4
    rm -- "$fixture/stages"

    run startup "$repo"
    assert_success
    assert_line 'Development container setup complete.'
    assert_stages "$repo" 4

    in_fixture "$repo" git add -- .pre-commit-config.yaml check-fixture.bash
    run in_fixture "$repo" git commit -qm fixture
    assert_success
    run sort -- "$fixture/hooks"
    assert_success
    assert_output $'installed\nlegacy'
}

@test "incompatible pre-commit blocks setup until restored" {
    sed -i 's/^ARG PRE_COMMIT_VERSION=.*/ARG PRE_COMMIT_VERSION=91.2.3/' "$repo/Dockerfile"
    run startup "$repo" BAD_VERSION='pre-commit 91.2.2'
    assert_stage_failure 1 'image prerequisites; rebuild with the updated published base'
    assert_output --partial 'pre-commit 91.2.3 required'
    assert_stages "$repo" 1
    [[ ! -e $repo/.git/hooks/pre-commit ]]
    rm -- "$fixture/stages"
    run startup "$repo" BAD_VERSION='pre-commit 91.2.3'
    assert_success
    assert_stages "$repo" 4
    [[ -x $repo/.git/hooks/pre-commit ]]
}

assert_prerequisite_failure() {
    local diagnostic=$1
    shift
    run startup "$repo" "$@"
    assert_stage_failure 1 'image prerequisites; rebuild with the updated published base'
    assert_stages "$repo" 1
    assert_output --partial "$diagnostic"
    rm -- "$fixture/stages"
}

@test "Python and jq prerequisites fail before setup" {
    local python_diagnostic='Python 3.10+ required; upgrade Python or rebuild with the updated published base'
    assert_prerequisite_failure "$python_diagnostic" PYTHON_VERSION='Python 3.9.24'
    assert_prerequisite_failure "$python_diagnostic" PYTHON_VERSION='Python unknown'
    assert_prerequisite_failure 'Python venv and ensurepip are required' FAIL_MODULE=venv
    assert_prerequisite_failure 'Python venv and ensurepip are required' FAIL_MODULE=ensurepip
    mv -- "$fixture/bin/jq" "$fixture/jq"
    assert_prerequisite_failure 'jq required in the development container'
    mv -- "$fixture/jq" "$fixture/bin/jq"

    run startup "$repo" PYTHON_VERSION='Python 3.10.0'
    assert_success
    assert_stages "$repo" 4
}

@test "prerequisites failure stops startup" {
    run startup "$repo" FAIL_COMMAND=prerequisites FAIL_STATUS=41

    assert_stage_failure 41 'image prerequisites; rebuild with the updated published base'
    assert_stages "$repo" 1
}

@test "dependency setup failure stops startup" {
    run startup "$repo" FAIL_COMMAND=make FAIL_STATUS=42

    assert_stage_failure 42 'test dependencies'
    assert_stages "$repo" 2
}

@test "parser setup failure prevents hook installation" {
    run startup "$repo" FAIL_COMMAND=workflow-parser FAIL_STATUS=44
    assert_stage_failure 44 'workflow parser'
    assert_stages "$repo" 3
    [[ ! -e "$repo/.git/hooks/pre-commit" ]]
}

@test "hook installation failure stops startup" {
    run startup "$repo" FAIL_COMMAND=pre-commit FAIL_STATUS=43

    assert_stage_failure 43 'Git hooks'
    assert_stages "$repo" 4
}

@test "conflicting hooksPath blocks installation" {
    local hook="$repo/custom-hooks/pre-commit"
    write_legacy_hook "$hook"
    cp -- "$hook" "$fixture/hook-before"
    in_fixture "$repo" git config --local core.hooksPath custom-hooks

    run startup "$repo"

    assert_stage_failure 1 'Git hooks'
    assert_output --partial 'core.hooksPath'
    assert_stages "$repo" 4
    assert_equal "$(in_fixture "$repo" git config --local core.hooksPath)" custom-hooks
    cmp -- "$fixture/hook-before" "$hook"
    [[ -x "$hook" && ! -e "$hook.legacy" ]]
    [[ ! -e "$repo/.git/hooks/pre-commit" && ! -e "$repo/.git/hooks/pre-commit.legacy" ]]
}

@test "inherited Git state cannot redirect installation" {
    local foreign="$fixture/other repo"
    mkdir -- "$foreign"
    init_repo "$foreign"
    write_legacy_hook "$foreign/.git/hooks/pre-commit"
    cp -- "$foreign/.git/hooks/pre-commit" "$fixture/hook-before"
    printf '%s\n' sentinel > "$foreign/staged"
    in_fixture "$foreign" git add -- staged
    cp -- "$foreign/.git/index" "$fixture/index-before"

    run startup "$repo" GIT_DIR="$foreign/.git" GIT_WORK_TREE="$foreign" \
        GIT_INDEX_FILE="$foreign/.git/index"

    assert_success
    [[ -x "$repo/.git/hooks/pre-commit" ]]
    cmp -- "$fixture/hook-before" "$foreign/.git/hooks/pre-commit"
    cmp -- "$fixture/index-before" "$foreign/.git/index"
    [[ -x "$foreign/.git/hooks/pre-commit" && ! -e "$foreign/.git/hooks/pre-commit.legacy" ]]
}

@test "nested workspace cannot install into its parent" {
    local child="$repo/nested workspace" hook="$repo/.git/hooks/pre-commit"
    install_fixture_files "$child"
    write_legacy_hook "$hook"
    cp -- "$hook" "$fixture/hook-before"

    run startup "$child"

    assert_stages "$child" 1
    assert_stage_failure 1 'Git checkout root'
    assert_line 'Expected the workspace itself to be the Git checkout root.'
    cmp -- "$fixture/hook-before" "$hook"
    [[ -x "$hook" && ! -e "$hook.legacy" ]]
}
