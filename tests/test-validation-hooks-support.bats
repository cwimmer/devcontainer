#!/usr/bin/env bats

load 'test_helper/common'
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
    for tool in bash dirname git jq pre-commit; do
        executable=$(fixture_tool_path "$tool")
        ln -s -- "$executable" "$fixture/bin/$tool"
    done
    real_make=$(fixture_tool_path make)
    cd -- "$fixture/repo" || return
    copy_source_hook > .pre-commit-config.yaml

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
    in_fixture git add -- .
    in_fixture git commit -qm baseline
    in_fixture pre-commit install
}

copy_source_hook() {
    # Keep the checked-in hook fields intact while excluding remote hooks and
    # refusing non-system hooks, which could provision an environment.
    awk '
        BEGIN { print "repos:\n  - repo: local\n    hooks:" }
        /^  - repo:/ {
            local_repo = ($0 ~ /^  - repo: local[[:space:]]*$/)
            hook = 0
        }
        local_repo && /^      - / {
            hook = ($0 ~ /^      - id: source-tests[[:space:]]*$/)
            if (hook) {
                hooks++
                print
            }
            next
        }
        hook && /^        / {
            if ($0 ~ /^        language:/) {
                languages++
                if ($0 ~ /^        language: system[[:space:]]*$/) system_hooks++
            }
            print
        }
        END {
            if (hooks != 1 || languages != 1 || system_hooks != 1) {
                print "expected one local source-tests system hook" > "/dev/stderr"
                exit 1
            }
        }
    ' "$REPO_ROOT/.pre-commit-config.yaml"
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

    run in_fixture git commit -qm 'valid config change'
    assert_success
    assert_one_source_call
    rm -- "$fixture/make-calls"

    mkdir -p docs/nested
    printf '%s\n' 'documentation' > docs/nested/note.md
    in_fixture git add -- docs/nested/note.md

    run in_fixture git commit -qm 'documentation change'
    assert_success
    [[ ! -e "$fixture/make-calls" ]]

    printf '%s\n' 'updated documentation' > docs/nested/note.md
    printf '%s\n' '{"valid":true,"mixed":true}' > config.json
    in_fixture git add -- config.json docs/nested/note.md
    run in_fixture git diff --cached --name-only
    assert_success
    assert_output $'config.json\ndocs/nested/note.md'

    run in_fixture git commit -qm 'mixed change'
    assert_success
    assert_one_source_call
}

@test "non-doc symlink commit runs the source hook once" {
    ln -s config.json tool-versions
    in_fixture git add -- tool-versions

    run in_fixture git commit -qm 'add tool symlink'
    assert_success
    assert_one_source_call
}

@test "non-doc submodule commit runs the source hook once" {
    local commit
    commit=$(in_fixture git rev-parse HEAD)
    mkdir superpowers
    in_fixture git update-index --add --cacheinfo "160000,$commit,superpowers"

    run in_fixture git commit -qm 'add submodule'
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
    in_fixture git commit -qm 'add file hook'
    mkdir docs
    touch docs/note.md
    in_fixture git add -- docs/note.md

    run_all_files
    assert_success
    assert_one_source_call
    assert_equal "$(<"$fixture/seen")" config.json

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

    run in_fixture git commit -qm 'invalid staged config'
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

    run in_fixture git commit -qm 'valid config without jq'
    assert_failure
    assert_output --partial 'jq required for validation'
}
