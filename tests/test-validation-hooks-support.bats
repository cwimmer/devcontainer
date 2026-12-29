#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/commit-hooks'
load_bats_helpers

fixture_tool_path() {
    local executable
    if ! executable=$(type -P "$1"); then
        fail "$1 is required for the hook fixture"
        return 1
    fi
    # Keep symlink paths intact, but anchor relative PATH entries before cd.
    if [[ "$executable" != /* ]]; then
        executable="$PWD/$executable"
    fi
    printf '%s\n' "$executable"
}

setup() {
    local tool executable
    fixture="$BATS_TEST_TMPDIR/hook fixture"
    mkdir -p -- "$fixture"/{bin,home,tmp,repo}
    parser_env=()
    env_bin=$(fixture_tool_path env)
    validator="$REPO_ROOT/scripts/validate-commit-message.sh"
    for tool in bash dirname git jq pre-commit mktemp rm cat cp sed; do
        executable=$(fixture_tool_path "$tool")
        ln -s -- "$executable" "$fixture/bin/$tool"
    done
    real_make=$(fixture_tool_path make)
    cd -- "$fixture/repo" || return
    copy_local_hooks "$REPO_ROOT" .

    cat > "$fixture/bin/make" <<'BASH'
#!/usr/bin/env bash
set -e
printf '%s\0' "$#" "$@" >> "$MAKE_CALLS"
exec "$REAL_MAKE" "$@"
BASH
    chmod +x -- "$fixture/bin/make"

    cat > Makefile <<'MAKE'
.PHONY: test_source
test_source:
	@bash check-config.bash
MAKE
    cat > check-config.bash <<'BASH'
if ! command -v jq >/dev/null; then
    echo 'jq required for validation' >&2
    exit 1
fi
if [[ ! -f config.json ]]; then
    echo 'configuration missing' >&2
    exit 1
fi
if ! jq -e '.valid == true' config.json >/dev/null; then
    echo 'configuration invalid' >&2
    exit 1
fi
BASH
    printf '%s\n' '{"valid":true}' > config.json
    in_fixture git init -q --template=
    in_fixture git config --local user.name 'Hook tests'
    in_fixture git config --local user.email 'hooks@example.invalid'
    in_fixture git commit -q --allow-empty -m historical
    in_fixture git add -- .
    in_fixture git commit -qm baseline
    fixture_sha=$(in_fixture git rev-parse HEAD)
    zero=0000000000000000000000000000000000000000
    in_fixture pre-commit install
    capture_incoming_message .
}

in_fixture() {
    env -i PATH="$fixture/bin" HOME="$fixture/home" TMPDIR="$fixture/tmp" \
        PRE_COMMIT_HOME="$fixture/pre-commit" GIT_CONFIG_GLOBAL=/dev/null \
        GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL= \
        MAKE_CALLS="$fixture/make-calls" REAL_MAKE="$real_make" "$@"
}

stage_valid_config() {
    printf '%s\n' '{"valid":true,"changed":true}' > config.json
    in_fixture git add -- config.json
}

assert_one_source_call() {
    printf '%s\0' 1 test_source > "$fixture/expected-call"
    if ! cmp -s -- "$fixture/expected-call" "$fixture/make-calls"; then
        if [[ -f "$fixture/make-calls" ]]; then
            echo 'Recorded Make calls (argument count followed by arguments):'
            tr '\0' '\n' < "$fixture/make-calls"
        fi
        fail 'expected exactly one make call with only test_source'
    fi
}

@test "config and mixed commits run the source hook once while docs alone skip it" {
    stage_valid_config

    run in_fixture git commit -qm 'test: valid config change' -m 'Release-Bump: patch'
    assert_success
    assert_one_source_call
    rm -- "$fixture/make-calls"

    mkdir -p docs/nested
    printf '%s\n' 'documentation' > docs/nested/note.md
    in_fixture git add -- docs/nested/note.md

    run in_fixture git commit -qm 'test: documentation change' -m 'Release-Bump: patch'
    assert_success
    [[ ! -e "$fixture/make-calls" ]]

    printf '%s\n' 'updated documentation' > docs/nested/note.md
    printf '%s\n' '{"valid":true,"mixed":true}' > config.json
    in_fixture git add -- config.json docs/nested/note.md
    run in_fixture git diff --cached --name-only
    assert_success
    assert_output $'config.json\ndocs/nested/note.md'

    run in_fixture git commit -qm 'test: mixed change' -m 'Release-Bump: patch'
    assert_success
    assert_one_source_call
}

@test "non-doc symlink commit runs the source hook once" {
    ln -s config.json tool-versions
    in_fixture git add -- tool-versions

    run in_fixture git commit -qm 'test: add tool symlink' -m 'Release-Bump: patch'
    assert_success
    assert_one_source_call
}

@test "non-doc submodule commit runs the source hook once" {
    local commit
    commit=$(in_fixture git rev-parse HEAD)
    mkdir superpowers
    in_fixture git update-index --add --cacheinfo "160000,$commit,superpowers"

    run in_fixture git commit -qm 'test: add submodule' -m 'Release-Bump: patch'
    assert_success
    assert_one_source_call
}

run_all_files() {
    local env_bin
    env_bin=$(fixture_tool_path env)
    rm -f "$fixture/make-calls" "$fixture/seen"
    run in_fixture "$env_bin" SKIP=source-tests,file-check "$env_bin" -u SKIP pre-commit run --all-files
}

@test "all-files validation ignores inherited skips and runs source once plus an unchanged file hook" {
    cat >> .pre-commit-config.yaml <<'YAML'
      - id: file-check
        name: file-check
        language: system
        entry: bash ../file-check.bash
        files: ^config[.]json$
YAML
    cat > "$fixture/file-check.bash" <<'BASH'
[[ $# == 1 && $1 == config.json ]] || exit 1
printf '%s\n' "$1" > ../seen
[[ ! -e ../reject ]]
BASH
    in_fixture git add -- .pre-commit-config.yaml
    in_fixture git commit -qm 'test: add file hook' -m 'Release-Bump: patch'
    mkdir docs
    touch docs/note.md
    in_fixture git add -- docs/note.md

    run_all_files
    assert_success
    assert_one_source_call
    refute_output --partial 'commit-message'
    assert_equal "$(<"$fixture/seen")" config.json

    printf 'docs: edit\n\nRelease-Bump: patch\n' > "$fixture/message"
    run in_fixture pre-commit run --hook-stage commit-msg --commit-msg-filename "$fixture/message"
    assert_success
    assert_output --partial 'commit-message'
    refute_output --partial 'file-check'
    refute_output --partial 'Source-only tests'
    assert_one_source_call

    touch "$fixture/reject"
    run_all_files
    assert_failure 1
    assert_output --partial 'hook id: file-check'
    assert_one_source_call

    rm "$fixture/reject"
    printf '%s\n' '{"valid":false}' > config.json
    run_all_files
    assert_failure 1
    assert_output --partial 'configuration invalid'
    assert_one_source_call
}

@test "an unstaged repair cannot hide an invalid staged config or be lost on rejection" {
    local original_head
    original_head=$(in_fixture git rev-parse HEAD)
    printf '%s\n' '{"valid":false}' > config.json
    in_fixture git add -- config.json
    in_fixture git ls-files --stage > "$fixture/index-before"
    printf '%s\n' '{"valid":true,"repair":true}' > config.json
    cp -- config.json "$fixture/config-before"

    run in_fixture git commit -qm 'test: invalid staged config' -m 'Release-Bump: patch'
    assert_failure
    assert_output --partial 'configuration invalid'
    assert_equal "$(in_fixture git rev-parse HEAD)" "$original_head"
    in_fixture git ls-files --stage > "$fixture/index-after"
    cmp -- "$fixture/index-before" "$fixture/index-after"
    cmp -- "$fixture/config-before" config.json
}

@test "a missing validation tool blocks an otherwise valid commit" {
    stage_valid_config
    rm -- "$fixture/bin/jq"

    run in_fixture git commit -qm 'test: valid config without jq' -m 'Release-Bump: patch'
    assert_failure
    assert_output --partial 'jq required for validation'
}

check_message() {
    local file="$fixture/message" example=patch
    printf '%s' "$1" > "$file"
    run in_fixture "$env_bin" "${parser_env[@]}" bash "$validator" "$file" "$fixture_sha"
    printf '%s' "$1" | cmp - "$file"
    refute_output --partial '::error::untrusted'
    if [[ $2 == 0 ]]; then
        assert_success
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

message_cases() {
    local check=$1 subject footer bump signoff marker text
    "$check" $'docs: edit\n\nRelease-Bump: patch\n' 0
    "$check" $'feat: internal\n\nRefs #123\nRelease-Bump: patch\nRefs: #456\n' 0
    "$check" $'docs: edit\n\nRelease-Bump: \nRelease-Bump: BAD\n' 1 'duplicate'
    "$check" $'docs: edit\n\nRelease-Bump #patch\nRelease-Bump: patch\n' 1 'duplicate'
    "$check" $'docs: edit\n\nRelease-Bump: patch\n\nMore prose\n' 1 'misplaced'
    "$check" $'docs: edit\n\n> Release-Bump: patch\n' 1 'missing'

    "$check" $'docs: clarify image selection\n\nRelease-Bump: patch\n' 0
    "$check" $'feat(image): add Ansible to the base image\n\nRelease-Bump: minor\nSigned-off-by: Example Author <author@example.org>\n' 0
    "$check" $'build(base)!: move the base image to Ubuntu 26.04\n\nBREAKING CHANGE: consumers must support the new Ubuntu generation\nRelease-Bump: major\n' 0
    "$check" $'custom: new generation\n\nRelease-Bump: major' 0
    "$check" $'merge: integrate fixes!\n\nMention Release-Bump: major here.\n\nIssue #abc#123\n  continued #value\nRelease-Bump: patch\n\n# editor\n# Release-Bump: major\n\n' 0
    for signoff in '' $'\nSigned-off-by: Example Author <author@example.org>'; do
        "$check" $'docs: edit\n\nRefs #123\nRelease-Bump: patch'"$signoff"$'\n' 0
        "$check" $'docs: edit\n\nRelease-Bump: patch\nRefs #123'"$signoff"$'\n' 0
    done
    for subject in 'edit' ': edit' 'docs(): edit' 'docs( ): edit' 'docs: ' 'docs:edit' 'docs!x: edit' '::error::untrusted'; do
        "$check" "$subject"$'\n\nRelease-Bump: patch\n' 1 subject
    done
    "$check" $'docs: edit\nRelease-Bump: patch\n' 1 blank
    "$check" $'docs: edit\nBody\n\nRelease-Bump: patch\n' 1 blank
    "$check" $'docs: edit\n\nBody only\n' 1 missing
    "$check" $'docs: edit\n\n Release-Bump: patch\n' 1 missing
    "$check" $'docs: edit\n\n```\n\nRelease-Bump: patch\n' 1 missing
    "$check" $'docs: edit\n\nMore prose\nRelease-Bump: patch\n' 1 trailer
    "$check" $'docs: edit\n\nRelease-Bump: patch\n  extra\n' 1 folded
    "$check" $'docs: edit\n\nRelease-Bump: patch\n# editor\n  extra\n' 1 folded
    "$check" $'docs: edit\n\nRelease-Bump: patch\nRefs #\n' 1 trailer
    "$check" $'docs: edit\n\nBREAKING-CHANGE #123\nRelease-Bump: patch\n' 0
    "$check" $'docs: edit\n\nRelease-Bump: patch\n\nBody\n\nRelease-Bump: minor\n' 1 duplicate
    for footer in 'Release-Bump:' 'Release-Bump: ' 'Release-Bump: unknown' 'release-bump: patch' \
        'Release-Bump: PATCH' 'Release-Bump:patch' 'Release-Bump : patch' 'Release-Bump #patch' \
        'Release-Bump=patch' 'Release-Bump:  patch' 'Release-Bump: patch ' 'Release-Bump: patch extra'; do
        "$check" $'docs: edit\n\n'"$footer"$'\n' 1 invalid
    done
    for footer in 'Release-Bump: patch' 'Release-Bump: minor' 'release-bump #patch'; do
        "$check" $'docs: edit\n\n'"$footer"$'\nRelease-Bump: patch\n' 1 duplicate
    done
    for marker in 'BREAKING CHANGE' 'BREAKING-CHANGE'; do
        "$check" $'docs: edit\n\n> '"$marker"$': quoted\n```text\n'"$marker"$': fenced\nRelease-Bump: major\n```\nMention '"$marker"$': here\n\nRelease-Bump: patch\n' 0
    done
    for text in $'feat!: change\n\n' $'feat(image)!: change\n\n' \
        $'feat: change\n\n```example```\nBREAKING CHANGE: incompatible\n```example```\n\n' \
        $'feat: change\n\nBREAKING CHANGE: change\nRefs #123\n' \
        $'feat: change\n\nBREAKING-CHANGE: change\n\n' \
        $'feat: change\n\nBREAKING CHANGE: change\n\n'; do
        for bump in patch minor major; do
            footer="Release-Bump: $bump"$'\nSigned-off-by: Example Author <author@example.org>\n'
            if [[ $bump == major ]]; then
                "$check" "$text$footer" 0
            else
                "$check" "$text$footer" 1 breaking
            fi
        done
    done
    "$check" $'feat: change\n\nRefs #123\nRelease-Bump: major\nBREAKING-CHANGE: change\n' 0
    "$check" $'feat: change\n\nRefs #123\nRelease-Bump: minor\nBREAKING-CHANGE: change\n' 1 breaking
    "$check" $'feat: change\n\nRelease-Bump: patch\nBREAKING CHANGE: change\n' 1 breaking
    "$check" $'feat: change\n\nRelease-Bump: major\nBREAKING CHANGE: change\n' 0
}

check_hook() {
    local before
    before=$(in_fixture git rev-parse HEAD)
    printf '%s' "$1" > "$fixture/message"
    run in_fixture git commit --allow-empty --cleanup=verbatim -F "$fixture/message"
    if [[ $2 == 0 ]]; then
        assert_success
    else
        assert_failure "$2"
        assert_line --regexp "^Commit message: .*${3:-}"
        assert_equal "$(in_fixture git rev-parse HEAD)" "$before"
    fi
    cmp -- "$fixture/message" .git/incoming
    cmp -- .git/incoming .git/COMMIT_EDITMSG
}

@test "installed hook enforces the message corpus without editing it" {
    [[ -x .git/hooks/pre-commit && -x .git/hooks/commit-msg ]]
    message_cases check_hook
}

@test "docs-only commits still need an explicit declaration" {
    mkdir -p docs
    touch docs/example.md
    in_fixture git add -- docs/example.md
    check_hook $'docs: edit\n' 1 missing
    check_hook $'docs: edit\n\nRelease-Bump: patch\n' 0
    [[ ! -e "$fixture/make-calls" ]]
}

@test "editor cleanup drops comments and retains embedded hashes" {
    cat > "$fixture/bin/editor" <<'SH'
#!/bin/sh
printf 'docs: edit\n\nRefs #123\nRelease-Bump: patch\n# Release-Bump: major\n' > "$1"
SH
    chmod +x "$fixture/bin/editor"
    run in_fixture git -c core.editor=editor commit --allow-empty
    assert_success
    assert_output --partial 'commit-message'
    run in_fixture git log -1 --format=%B
    assert_output $'docs: edit\n\nRefs #123\nRelease-Bump: patch'
}

verbose_commit() {
    stage_valid_config
    cat > "$fixture/bin/editor" <<'SH'
#!/bin/sh
set -e
cat .git/above "$1" .git/below > .git/proposed
cp .git/proposed "$1"
SH
    chmod +x "$fixture/bin/editor"
    printf '%s' "$1" > .git/above
    printf '%s' "$2" > .git/below
    run in_fixture git -c core.editor=editor commit -v
    grep -q '^diff --git a/config.json ' .git/proposed
    cmp .git/proposed .git/COMMIT_EDITMSG
}

@test "verbose commit accepts a declaration above the generated diff" {
    verbose_commit $'docs: edit\n\nRelease-Bump: patch\n' ''
    assert_success
    in_fixture git log -1 --format=format:%B | cmp - .git/above
    run_range "$fixture_sha" "$(in_fixture git rev-parse HEAD)"
    assert_success
}

@test "verbose commit rejects a declaration Git discards below the diff" {
    verbose_commit $'docs: edit\n' $'\nRelease-Bump: patch\n'
    assert_failure 1
    assert_output --partial 'Commit message: missing Release-Bump'
    assert_equal "$(in_fixture git rev-parse HEAD)" "$fixture_sha"

    # Replay in the disposable repository to check what Git actually saves.
    in_fixture git -c core.editor=editor commit -v --no-verify
    in_fixture git log -1 --format=format:%B | cmp - .git/above
    run_range "$fixture_sha" "$(in_fixture git rev-parse HEAD)"
    assert_failure 1
    assert_output --partial 'missing Release-Bump'
}

@test "ordinary editor rejects a duplicate retained after literal scissors" {
    cat > "$fixture/bin/editor" <<'SH'
#!/bin/sh
cp .git/proposed "$1"
SH
    chmod +x "$fixture/bin/editor"
    printf '%s\n' 'docs: edit' '' 'Release-Bump: patch' \
        '# ------------------------ >8 ------------------------' 'Release-Bump: minor' > .git/proposed
    run in_fixture git -c core.editor=editor commit --allow-empty
    assert_failure 1
    assert_output --partial 'Commit message: duplicate Release-Bump'
    assert_equal "$(in_fixture git rev-parse HEAD)" "$fixture_sha"
    cmp .git/proposed .git/COMMIT_EDITMSG

    in_fixture git -c core.editor=editor commit --allow-empty --no-verify
    run in_fixture git log -1 --format=%B
    assert_output $'docs: edit\n\nRelease-Bump: patch\nRelease-Bump: minor'
    run_range "$fixture_sha" "$(in_fixture git rev-parse HEAD)"
    assert_failure 1
    assert_output --partial 'duplicate Release-Bump'
}

@test "verbatim and stored messages retain content after literal scissors" {
    local text=$'docs: edit\n\nRelease-Bump: patch\n\n# ------------------------ >8 ------------------------\nRelease-Bump: minor\n'
    check_hook "$text" 1 duplicate
    run in_fixture bash "$validator" .git/COMMIT_EDITMSG
    assert_failure 1
    assert_output --partial 'Commit message: duplicate Release-Bump'
    check_message "$text" 1 duplicate
    check_range "$text" 1 duplicate
}

@test "only one original final declaration counts" {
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

@test "input and parser errors fail distinctly even after complete parser output" {
    run in_fixture bash "$validator" "$fixture/missing"
    assert_failure 2
    printf 'docs: edit\n\nRelease-Bump: pa\0tch\n' > "$fixture/message"
    run in_fixture bash "$validator" "$fixture/message"
    assert_failure 1
    assert_output --partial 'NUL'
    rm "$fixture/bin/git"
    printf '#!/bin/bash\necho "Release-Bump: patch"\nexit 42\n' > "$fixture/bin/git"
    chmod +x "$fixture/bin/git"
    check_message $'docs: edit\n\nRelease-Bump: patch\n' 2 parser
}

@test "successful parsing must preserve repeated headers and the bump value" {
    rm "$fixture/bin/git"
    printf '#!/bin/bash\necho "Refs: #123"\necho "Release-Bump: patch"\n' > "$fixture/bin/git"
    chmod +x "$fixture/bin/git"
    check_message $'docs: edit\n\nRefs #123\nRefs: #456\nRelease-Bump: patch\n' 1 trailer
    check_message $'docs: edit\n\nRefs #123\nRelease-Bump: minor\n' 1 trailer
}

run_range() {
    local driver=scripts/ci/validate-push.sh
    if [[ ! -f $driver ]]; then
        mkdir -p scripts/ci
        awk -v boundary="$fixture_sha" '
            /^readonly boundary=8decb626a8cf06bd7b9b1b84159ac0bc262ae687$/ {
                $0 = "readonly boundary=" boundary
                replacements++
            }
            { print }
            END { if (replacements != 1) exit 1 }
        ' "$REPO_ROOT/$driver" > "$driver"
    fi
    run in_fixture bash "$driver" "$@"
    assert_equal "$(ls -A "$fixture/tmp")" ''
}

store_message() {
    local flags=()
    if [[ $2 == 1 ]]; then flags+=(--no-verify); fi
    printf '%s' "$1" > "$fixture/message"
    in_fixture git commit -q --allow-empty --cleanup=verbatim "${flags[@]}" -F "$fixture/message"
    in_fixture git cat-file commit HEAD > "$fixture/object"
    sed '1,/^$/d' "$fixture/object" | cmp - "$fixture/message"
}

check_range() {
    local start end
    start=$(in_fixture git rev-parse HEAD)
    store_message "$1" "$2"
    end=$(in_fixture git rev-parse HEAD)
    run_range "$start" "$end"
    if [[ $2 == 0 ]]; then
        assert_success
    else
        assert_failure "$2"
        assert_line --regexp "^Commit message \($end\): .*${3:-}"
    fi
}

@test "range matches installed message decisions" {
    message_cases check_range
}

make_mixed_push() {
    before=$(in_fixture git rev-parse HEAD)
    store_message $'docs: start\n\nRelease-Bump: patch\n' 0
    store_message $'docs: bypass\n' 1
    bad=$(in_fixture git rev-parse HEAD)
    store_message $'docs: finish\n\nRelease-Bump: patch\n' 0
    tip=$(in_fixture git rev-parse HEAD)
}

commit_invalid_config() {
    printf '%s\n' '{"valid":false}' > config.json
    in_fixture git add -- config.json
    in_fixture "$env_bin" SKIP=source-tests git commit -qm 'test: break configuration' -m 'Release-Bump: patch'
    tip=$(in_fixture git rev-parse HEAD)
}

@test "file failure and invalid middle message both surface and block promotion" {
    make_mixed_push
    commit_invalid_config
    run_all_files
    assert_failure 1
    assert_output --partial 'configuration invalid'
    run_range "$before" "$tip" false
    assert_failure 1
    assert_output --partial "$bad"
    run bash "$REPO_ROOT/scripts/ci/aggregate.sh" push refs/heads/main failure skipped success
    assert_failure
}

@test "valid push messages cannot erase a file failure" {
    commit_invalid_config
    run_all_files
    assert_failure 1
    assert_output --partial 'configuration invalid'
    run_range "$fixture_sha" "$tip" false
    assert_success
    run bash "$REPO_ROOT/scripts/ci/aggregate.sh" push refs/heads/main failure skipped success
    assert_failure
}

@test "invalid middle blocks its push but not a compliant follow-up" {
    make_mixed_push
    # A tip-only check would pass.
    run in_fixture bash "$validator" "$fixture/message" "$tip"
    assert_success
    run_range "$before" "$tip" false
    assert_failure 1
    assert_output --partial "$bad"
    check_range $'docs: record correction\n\nRelease-Bump: patch\n' 0
}

@test "rollout and creation report every rejection including the first child of B" {
    store_message $'docs: first\n' 1
    first=$(in_fixture git rev-parse HEAD)
    store_message $'docs: next\n\nRelease-Bump: wrong\n' 1
    tip=$(in_fixture git rev-parse HEAD)
    run_range "$(in_fixture git rev-parse "$fixture_sha^")" "$tip"
    assert_failure 1
    assert_output --partial "$first"
    assert_output --partial "$tip"
    run_range "$zero" "$tip" true
    assert_failure 1
    assert_output --partial "$first"
    assert_output --partial "$tip"
}

@test "valid batches exclude B and its ancestors on ordinary pushes, rollout and creation" {
    store_message $'docs: start\n\nRelease-Bump: patch\n' 0
    store_message $'docs: finish\n\nRelease-Bump: patch\n' 0
    tip=$(in_fixture git rev-parse HEAD)
    run_range "$fixture_sha" "$tip" false
    assert_success
    run_range "$(in_fixture git rev-parse "$fixture_sha^")" "$tip"
    assert_success
    run_range "$zero" "$tip" true
    assert_success
}

diverge() {
    side=$(in_fixture git commit-tree 'HEAD^{tree}' -p HEAD -m "$1")
    store_message $'docs: main\n\nRelease-Bump: patch\n' 0
}

@test "a rejected pending merge can be completed with a valid message" {
    diverge $'docs: side\n\nRelease-Bump: patch'
    run in_fixture git merge --no-ff -m 'merge: integrate' "$side"
    assert_failure
    assert_output --partial 'Commit message: missing'
    assert_equal "$(<.git/MERGE_HEAD)" "$side"
    in_fixture git commit -qm 'merge: integrate' -m 'Release-Bump: patch'
    run_range "$fixture_sha" "$(in_fixture git rev-parse HEAD)"
    assert_success
}

@test "a bypassed merge declaration fails even with valid parents" {
    diverge $'docs: side\n\nRelease-Bump: patch'
    in_fixture git merge --no-ff --no-verify -m $'merge: integrate\n\nRelease-Bump: other' "$side"
    tip=$(in_fixture git rev-parse HEAD)
    run_range "$fixture_sha" "$tip"
    assert_failure 1
    assert_output --partial "$tip"
}

@test "a valid merge cannot mask an invalid side commit" {
    diverge 'docs: side'
    in_fixture git merge --no-ff -m $'merge: integrate\n\nRelease-Bump: patch' "$side"
    run_range "$fixture_sha" "$(in_fixture git rev-parse HEAD)"
    assert_failure 1
    assert_output --partial "$side"
}

@test "range requires full commit IDs and a consistent creation flag" {
    run_range
    assert_failure 2
    run_range "$fixture_sha"
    assert_failure 2
    for id in '' "${fixture_sha:0:10}" "$zero" "$(in_fixture git rev-parse 'HEAD^{tree}')" \
        ffffffffffffffffffffffffffffffffffffffff; do
        run_range "$id" "$fixture_sha"
        assert_failure 2
        run_range "$fixture_sha" "$id"
        assert_failure 2
    done
    run_range "$zero" "$fixture_sha" false
    assert_failure 2
    for flag in true '' yes; do
        run_range "$fixture_sha" "$fixture_sha" "$flag"
        assert_failure 2
    done
    run_range "$fixture_sha" "$fixture_sha" false extra
    assert_failure 2
}

@test "range rejects wrong checkout, unreachable boundary and shallow history" {
    root=$(in_fixture git rev-parse HEAD^)
    run_range "$fixture_sha" "$root"
    assert_failure 2
    assert_output --partial 'HEAD'
    in_fixture git checkout -q --detach "$root"
    run_range "$zero" "$root" true
    assert_failure 2
    assert_output --partial 'boundary'
    in_fixture git checkout -q --detach "$fixture_sha"
    printf '%s\n' "$root" > .git/shallow
    run_range "$root" "$fixture_sha"
    assert_failure 2
    assert_output --partial 'shallow'
}

@test "partial walk, commit read and parser failures are tool errors" {
    store_message $'docs: valid\n\nRelease-Bump: patch\n' 0
    tip=$(in_fixture git rev-parse HEAD)
    mv "$fixture/bin/git" "$fixture/bin/real-git"
    cat > "$fixture/bin/git" <<'SH'
#!/bin/bash
case "$(<"$HOME/../fault"):$1" in
    walk:rev-list) real-git rev-parse HEAD; exit 42 ;;
    read:cat-file) if [[ $2 == commit ]]; then exit 42; fi ;;
    parser:interpret-trailers) exit 42 ;;
esac
exec real-git "$@"
SH
    chmod +x "$fixture/bin/git"
    for fault in walk read parser; do
        echo "$fault" > "$fixture/fault"
        run_range "$fixture_sha" "$tip"
        assert_failure 2
        assert_output --partial "$fault"
    done
}
