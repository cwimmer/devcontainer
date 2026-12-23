bats_tools_fixture() {
    local utility executable project source
    fixture="$BATS_TEST_TMPDIR/bats tools"
    workspace="$fixture/work space"
    cache="$fixture/cache space"
    trace="$fixture/clones"
    share="$fixture/share"
    mkdir -p -- "$fixture"/{bin,home,tmp,origins,share} \
        "$workspace"/{scripts,tests/nested,tests/test_helper}
    for utility in awk basename bash cat cp cut dirname env find flock grep ln \
        mkdir mktemp mv nl readlink realpath rm rmdir sort touch uniq; do
        executable="$(type -P "$utility")" || return
        ln -s -- "$executable" "$fixture/bin/$utility"
    done
    ln -s -- "$(type -P git)" "$fixture/bin/real-git"
    cat > "$fixture/bin/git" <<'BASH'
#!/usr/bin/env bash
set -eu
export GIT_ALLOW_PROTOCOL=file
if [[ $1 == -C && ${3:-} == fetch ]]; then
    url=${@: -2:1}
    refspec=${@: -1}
    project=${url##*/}
    project=${project%.git}
    printf '%s\n' "$project" >> "$TRACE"
    case "$project" in
        bats-core|bats-support|bats-assert) ;;
        *) exit 91 ;;
    esac
    [[ $url == "https://github.com/bats-core/$project.git" ]]
    [[ ${DENY_CLONE:-} != all && ${DENY_CLONE:-} != "$project" ]] || exit 92
    if [[ ${PAUSE_CLONE:-} == "$project" ]]; then
        printf 'ready\n' > "$CLONE_READY"
        read -r -t 15 release <&8
        [[ $release == release ]]
    fi
    [[ $refspec == refs/tags/v* && ${refspec%:*} == "${refspec#*:}" ]]
    [[ ! ${GIT_CONFIG_COUNT+x} && ! ${GIT_CONFIG_KEY_0+x} && ! ${GIT_CONFIG_VALUE_0+x} ]]
    exec real-git -C "$2" fetch --quiet --depth 1 -- \
        "file://$ORIGINS/$project" "$refspec"
fi
if [[ $1 == clone || $1 == fetch || ( $1 == -C && ${3:-} == clone ) ]]; then
    printf 'unexpected git provisioning: %s\n' "$*" >> "$TRACE"
    exit 91
fi
exec real-git "$@"
BASH
    chmod +x -- "$fixture/bin/git"
    : > "$trace"

    grep -E '^ARG BATS(_SUPPORT|_ASSERT)?_VERSION=' "$REPO_ROOT/Dockerfile" > "$workspace/Dockerfile"
    cp -- "$workspace/Dockerfile" "$fixture/pins"
    bats_pin="$(sed -n 's/^ARG BATS_VERSION=//p' "$workspace/Dockerfile")"
    support_pin="$(sed -n 's/^ARG BATS_SUPPORT_VERSION=//p' "$workspace/Dockerfile")"
    assert_pin="$(sed -n 's/^ARG BATS_ASSERT_VERSION=//p' "$workspace/Dockerfile")"
    bats_prefix="$BATS_ROOT"
    cat > "$fixture/bin/asdf" <<'BASH'
#!/usr/bin/env bash
[[ $# == 3 && $1 == where && $2 == bats && $3 == "$EXPECTED_PIN" ]] || exit 1
printf '%s\n' "$INSTALLED_BATS"
BASH
    chmod +x -- "$fixture/bin/asdf"
    cp -- "$REPO_ROOT/tests/test_helper/common.bash" "$workspace/tests/test_helper/"
    if [[ -f ${BATS_TOOLS_TEST_SCRIPT:-$REPO_ROOT/scripts/bats-tools.sh} ]]; then
        cp -- "${BATS_TOOLS_TEST_SCRIPT:-$REPO_ROOT/scripts/bats-tools.sh}" "$workspace/scripts/bats-tools.sh"
    fi
    cat > "$workspace/tests/nested/toolchain.bats" <<'BATS'
load '../test_helper/common'
load_bats_helpers

@test "nested suite exercises the installed helpers" {
    [[ $REPO_ROOT == "$EXPECTED_ROOT" ]]
    run fail 'support sentinel'
    assert_failure 1
    assert_output 'support sentinel'
}
BATS
    for project in bats-core bats-support bats-assert; do
        source="$fixture/origins/$project"
        mkdir -- "$source"
        case "$project" in
            bats-core)
                cp -a -- "$bats_prefix"/{bin,lib,libexec} "$source/"
                mkdir -- "$fixture/installed bats"
                cp -a -- "$source"/{bin,lib,libexec} "$fixture/installed bats/"
                mkdir -p -- "$source/test/fixtures"
                printf 'upstream test fixture\n' > "$source/test/fixtures/target"
                ln -s target "$source/test/fixtures/link"
                fixture_repo "$source" "$bats_pin"
                ;;
            *)
                cp -a -- "${DEVCONTAINER_BATS_LIB_PATH:-/usr/local/share}/$project/." "$source/"
                rm -rf -- "$source/.git"
                if [[ $project == bats-support ]]; then
                    fixture_repo "$source" "$support_pin"
                else
                    fixture_repo "$source" "$assert_pin"
                fi
                fixture_git clone -q --template= "$source" "$share/$project"
                ;;
        esac
    done
}

fixture_git() {
    env -i PATH="$fixture/bin" HOME="$fixture/home" \
        GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file \
        "$fixture/bin/real-git" "$@"
}

fixture_repo() {
    local directory=$1 version=$2
    fixture_git init -q --template= "$directory"
    fixture_git -C "$directory" add --all
    fixture_git -C "$directory" -c user.name=Fixture -c user.email=fixture@example.invalid \
        commit -qm fixture
    fixture_git -C "$directory" tag "v$version"
}

remove_installs() {
    rm -- "$fixture/bin/asdf"
    share="$fixture/absent"
}

bats_tools() {
    local action=$1
    shift
    env -i PATH="$fixture/bin" HOME="$fixture/home" TMPDIR="$fixture/tmp" \
        EXPECTED_ROOT="$workspace" TRACE="$trace" ORIGINS="$fixture/origins" \
        EXPECTED_PIN="$bats_pin" INSTALLED_BATS="$fixture/installed bats" \
        DEVCONTAINER_BATS_INSTALL_SHARE="$share" DEVCONTAINER_BATS_CACHE="$cache" \
        "$@" bash "$workspace/scripts/bats-tools.sh" "$action"
}

run_nested_bats() {
    local environment=$1
    env -i PATH="$fixture/bin" HOME="$fixture/home" TMPDIR="$fixture/tmp" \
        EXPECTED_ROOT="$workspace" DEVCONTAINER_BATS_LIB_PATH="$environment" \
        "$environment/bats/bin/bats" --formatter tap "$workspace/tests/nested/toolchain.bats"
}

require_tools_failure() {
    assert_failure
    assert_output ''
    [[ ${stderr-} == *"$1"* ]] || fail "Expected stderr to contain '$1'; got '${stderr-}'"
}

recording_tool() {
    local name=$1 delegate=${2:-}
    {
        printf '#!/bin/bash\nprintf "called\\n" > %q\n' "$fixture/ambient-called"
        if [[ $delegate ]]; then
            printf 'exec %q "$@"\n' "$delegate"
        else
            printf 'printf "Bats %s\\n"\n' "$bats_pin"
        fi
    } > "$fixture/bin/$name"
    chmod +x -- "$fixture/bin/$name"
}

fixture_snapshot() {
    {
        find "$@" -printf '%p %y %i %m %T@ %l\n'
        find "$@" -type f -exec sha256sum -- {} +
    } | LC_ALL=C sort | sha256sum
}
