#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/commit-hooks'
load_bats_helpers
bats_require_minimum_version 1.5.0

setup() {
    fixture="$BATS_TEST_TMPDIR/message fixture"
    env_bin=$(fixture_tool_path env)
    validator="$REPO_ROOT/scripts/validate-commit-message.sh"
    setup_message_fixture
    parser_env=()
    fixture_sha=0123456789012345678901234567890123456789
}

check_message() {
    local file="$fixture/message" example=patch
    printf '%s' "$1" > "$file"
    run in_fixture "$env_bin" "${parser_env[@]}" bash "$validator" "$file" "$fixture_sha"
    printf '%s' "$1" | cmp - "$file"
    refute_output --partial '::error::untrusted'
    if [[ $2 == 0 ]]; then
        assert_success
        assert_output ''
        return
    fi
    assert_failure "$2"
    assert_output --partial "$fixture_sha"
    if [[ -n ${3:-} ]]; then
        assert_output --partial "$3"
    fi
    if [[ $2 == 1 ]]; then
        if [[ ${3:-} == breaking ]]; then example=major; fi
        assert_output --partial $'Example:\nfix: update image tooling\n\nRelease-Bump: '"$example"
        assert_output --partial 'consumers'
        assert_output --partial 'patch for compatible fixes or maintenance'
        assert_output --partial 'minor for backward-compatible capabilities'
        assert_output --partial 'major for incompatibilities'
        if [[ ${3:-} == duplicate ]]; then
            assert_output --partial 'replace all declarations with one'
        fi
    fi
}


@test "Git determines the final trailer block and normalizes whitespace" {
    message_cases check_message
}

check_raw_parser() {
    run in_fixture "$env_bin" "${parser_env[@]}" git interpret-trailers --parse <<< "$1"
    assert_success
    assert_output "$2"
}
check_parser_baseline() {
    valid=$'docs: edit\n\nRelease-Bump: patch\n'
    invalid=$'docs: edit\n\nRelease-Bump=patch\n'
    check_raw_parser "$valid" 'Release-Bump: patch'
    check_raw_parser "$invalid" ''
}
check_parser_isolation() {
    check_raw_parser "$valid" ''
    check_raw_parser "$invalid" 'Release-Bump= patch'
    check_message "$valid" 0
    check_message "$invalid" 1
}

@test "repository trailer settings cannot change message decisions" {
    in_fixture git init -q --template=
    check_parser_baseline
    in_fixture git config --local trailer.separators '='
    check_parser_isolation
}
@test "user trailer settings cannot change message decisions" {
    check_parser_baseline
    in_fixture git config --file "$fixture/global.gitconfig" trailer.separators '='
    parser_env=(GIT_CONFIG_GLOBAL="$fixture/global.gitconfig")
    check_parser_isolation
}
@test "injected trailer settings cannot change message decisions" {
    check_parser_baseline
    parser_env=(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=trailer.separators GIT_CONFIG_VALUE_0='=')
    check_parser_isolation
}

@test "without SHA the same rules apply without a commit identifier" {
    printf 'docs: edit\n\nRelease-Bump: patch\n' > "$fixture/message"
    run in_fixture bash "$validator" "$fixture/message"
    assert_success
    printf 'docs: edit\n\n::error::untrusted\n' > "$fixture/message"
    run in_fixture bash "$validator" "$fixture/message"
    assert_failure 1
    assert_line --index 0 'Commit message: missing Release-Bump declaration'
    refute_output --partial '::error::untrusted'
}

@test "only accepted Git trailers emit a declaration" {
    printf 'docs: note\n\nRelease-Bump:   minor\n' > message
    run bash "$validator" --print-bump message
    assert_success
    assert_output minor
    printf 'fix!: change\n\nRelease-Bump: patch\n' > message
    run --separate-stderr bash "$validator" --print-bump message
    assert_failure 1
    assert_output ''
    printf 'docs: note\n\nRelease-Bump: patch\nRelease-Bump: minor\n' > message
    run --separate-stderr bash "$validator" --print-bump message
    assert_failure 1
    assert_output ''
}

@test "input and parser errors fail distinctly even after complete parser output" {
    run in_fixture bash "$validator" "$fixture/missing"
    assert_failure 2
    rm "$fixture/bin/git"
    printf '#!/bin/bash\necho "Release-Bump: patch"\nexit 42\n' > "$fixture/bin/git"
    chmod +x "$fixture/bin/git"
    check_message $'docs: edit\n\nRelease-Bump: patch\n' 2 parser
    run --separate-stderr in_fixture bash "$validator" --print-bump "$fixture/message"
    assert_failure 2
    assert_output ''
    [[ $stderr == *'parser failed'* ]]
}
