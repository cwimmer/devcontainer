copy_local_hooks() {
    local root=$1 dest=$2
    mkdir -p -- "$dest/scripts"
    cp -- "$root/scripts/validate-commit-message.sh" "$dest/scripts/"
    # Preserve production defaults and the local list without fetching remotes.
    awk '
        /^repos:/ { repos = 1 }
        /^  - repo:/ { keep = ($0 == "  - repo: local") }
        !repos || /^repos:/ || keep { print }
        keep && /^      - id:/ {
            hooks++
            source += ($3 == "source-tests")
            message += ($3 == "commit-message")
        }
        keep && /^        language: system$/ { systems++ }
        END {
            if (source != 1 || message != 1 || hooks != 2 || systems != 2) {
                print "expected source-tests and commit-message system hooks" > "/dev/stderr"
                exit 1
            }
        }
    ' "$root/.pre-commit-config.yaml" > "$dest/.pre-commit-config.yaml"
}

capture_incoming_message() {
    cat > "$1/.git/hooks/prepare-commit-msg" <<'SH'
#!/bin/sh
cp -- "$1" .git/incoming
SH
    chmod +x -- "$1/.git/hooks/prepare-commit-msg"
}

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

setup_message_fixture() {
    local tool executable
    # Each suite chooses its own temporary fixture directory in setup().
    # shellcheck disable=SC2154
    mkdir -p -- "$fixture"/{bin,home,tmp,repo}
    for tool in bash dirname env git grep mktemp rm cat sed "$@"; do
        executable=$(fixture_tool_path "$tool")
        ln -s -- "$executable" "$fixture/bin/$tool"
    done
    cd -- "$fixture/repo" || return
}

in_fixture() {
    env -i PATH="$fixture/bin" HOME="$fixture/home" TMPDIR="$fixture/tmp" \
        PRE_COMMIT_HOME="$fixture/pre-commit" GIT_CONFIG_GLOBAL=/dev/null \
        GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL= \
        MAKE_CALLS="$fixture/make-calls" REAL_MAKE="${real_make:-}" "$@"
}

message_cases() {
    local check=$1 subject footer marker
    "$check" $'docs: clarify image selection\n\nRelease-Bump: patch\n' 0
    "$check" $'feat: internal\n\nRefs: #123\nRelease-Bump: patch\n' 0
    "$check" $'feat(image): add Ansible to the base image\n\nRelease-Bump: minor\nSigned-off-by: Example Author <author@example.org>\n' 0
    "$check" $'build(base)!: move the base image to Ubuntu 26.04\n\nBREAKING CHANGE: consumers must support the new Ubuntu generation\nRelease-Bump: major\n' 0
    "$check" $'custom: new generation\n\nRelease-Bump: major' 0
    # Git normalizes whitespace and counts only the final trailer block.
    "$check" $'docs: edit\n\nRelease-Bump: patch\n\nBody\n\nRelease-Bump:minor\n' 0
    for subject in 'edit' 'docs(): edit' 'docs: ' 'docs:edit' 'docs!x: edit'; do
        "$check" "$subject"$'\n\nRelease-Bump: patch\n' 1 subject
    done
    "$check" $'docs: edit\nRelease-Bump: patch\n' 1 missing
    "$check" $'docs: edit\n\nRelease-Bump: patch\n\nMore prose\n' 1 missing
    "$check" $'docs: edit\n\n> Release-Bump: patch\n' 1 missing
    for footer in 'Release-Bump:' 'Release-Bump: patched' 'release-bump: patch' 'Release-Bump: PATCH'; do
        "$check" $'docs: edit\n\n'"$footer"$'\n' 1 invalid
    done
    for footer in 'Release-Bump: patch' 'Release-Bump: minor' 'release-bump: unknown'; do
        "$check" $'docs: edit\n\n'"$footer"$'\nRelease-Bump: patch\n' 1 duplicate
    done
    for marker in $'feat!: change\n\n' $'feat(image)!: change\n\n' \
        $'feat: change\n\nBREAKING CHANGE: change\n' $'feat: change\n\nBREAKING-CHANGE: change\n'; do
        "$check" "$marker"$'Release-Bump: patch\n' 1 breaking
        "$check" "$marker"$'Release-Bump: minor\n' 1 breaking
        "$check" "$marker"$'Release-Bump: major\nRefs: #123\n' 0
    done
    "$check" $'feat: change\n\nRelease-Bump: patch\nBREAKING CHANGE: change\n' 1 breaking
    "$check" $'docs: edit\n\nBREAKING CHANGE: change\n\nRelease-Bump: patch\n' 1 breaking
}
