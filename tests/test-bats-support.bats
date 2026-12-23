#!/usr/bin/env bats
# The loaded fixture and BATS run command populate the shared test variables.
# shellcheck disable=SC2154

load 'test_helper/common'
load 'test_helper/bats-tools'
load_bats_helpers
bats_require_minimum_version 1.5.0

@test "make upgrade-bats target is available" {
    run make -s -n -C "$REPO_ROOT" upgrade-bats
    assert_success
}

@test "Dockerfile pins BATS_VERSION" {
    run grep -Fq -- "ARG BATS_VERSION=" "$REPO_ROOT/Dockerfile"
    assert_success
}

@test "Dockerfile installs bats via asdf" {
    run grep -Fq -- "RUN asdf plugin add bats https://github.com/timgluz/asdf-bats.git" "$REPO_ROOT/Dockerfile"
    assert_success
}

@test "Dockerfile includes bats in asdf-tool-versions generation" {
    run grep -Fq -- "\"bats \$BATS_VERSION\" \\" "$REPO_ROOT/Dockerfile"
    assert_success
}

@test "README lists bats as asdf-managed" {
    run grep -Fq -- '| bats | asdf |' "$REPO_ROOT/README.md"
    assert_success
}

@test "standalone BATS setup runs a nested suite without Python" {
    bats_tools_fixture
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    [[ ${#lines[@]} == 1 && $output == "$cache/"* && ! -s $trace ]]
    local environment=$output
    run run_nested_bats "$environment"
    assert_success
    assert_output --partial 'ok 1 nested suite exercises the installed helpers'
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ ! -s $trace ]]
    for tool in python python3 pip bats; do
        [[ ! -e $fixture/bin/$tool ]]
    done
}

@test "cold BATS provisioning stages runtime files from a tagged source checkout" {
    bats_tools_fixture
    [[ $(fixture_git -C "$fixture/origins/bats-core" ls-tree "v$bats_pin" test/fixtures/link) == 120000* ]]
    run --separate-stderr bats_tools setup "DEVCONTAINER_BATS_IMAGE_ROOT=$fixture/absent"
    assert_success
    local environment=$output
    [[ $environment == "$cache/"* && ! -e $environment/bats/test && ! -e $environment/bats/.git ]]
    [[ $(sort "$trace") == $'bats-assert\nbats-core\nbats-support' ]]
    : > "$trace"
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ ! -s $trace ]]
    run run_nested_bats "$environment"
    assert_success
}

@test "standalone BATS pins select only the intended tools" {
    bats_tools_fixture
    local pin declaration invalid environment original="$fixture/pins"
    cp -- "$workspace/Dockerfile" "$original"
    for pin in BATS_VERSION BATS_SUPPORT_VERSION BATS_ASSERT_VERSION; do
        declaration="$(grep "^ARG $pin=" "$original")"
        for invalid in missing duplicate malformed bare trailing-bare; do
            grep -v "^ARG $pin=" "$original" > "$workspace/Dockerfile"
            case "$invalid" in
                duplicate) printf '%s\n%s\n' "$declaration" "$declaration" >> "$workspace/Dockerfile" ;;
                malformed) printf 'ARG %s=broken\n' "$pin" >> "$workspace/Dockerfile" ;;
                bare) printf 'ARG %s\n' "$pin" >> "$workspace/Dockerfile" ;;
                trailing-bare) printf '%s\nARG %s\n' "$declaration" "$pin" >> "$workspace/Dockerfile" ;;
            esac
            run --separate-stderr bats_tools setup DENY_CLONE=all
            require_tools_failure "$pin"
            [[ ! -e $cache && ! -s $trace ]]
        done
    done
    printf '%s' "$(cat "$original")" > "$workspace/Dockerfile"
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    environment=$output
    for pin in BATS_VERSION BATS_SUPPORT_VERSION BATS_ASSERT_VERSION; do
        sed "s/^ARG $pin=.*/ARG $pin=90.91.92/" "$original" > "$workspace/Dockerfile"
        run --separate-stderr bats_tools check DENY_CLONE=all
        require_tools_failure 'bats-tools.sh setup'
    done
    cp -- "$original" "$workspace/Dockerfile"
    printf 'ARG UNRELATED_VERSION=invalid\n' >> "$workspace/Dockerfile"
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ ! -s $trace ]]
}

@test "standalone BATS cache defaults stay outside the checkout" {
    bats_tools_fixture
    cd -- "$workspace"
    local before expected override xdg
    before="$(find . -printf '%P\n' | sort)"
    for xdg in '' "$fixture/xdg"; do
        expected="${xdg:-$fixture/home/.cache}/devcontainer-bats"
        run --separate-stderr bats_tools setup DEVCONTAINER_BATS_CACHE= "XDG_CACHE_HOME=$xdg" DENY_CLONE=all
        assert_success
        [[ $output == "$expected/"* && -x $output/bats/bin/bats ]]
    done
    for override in relative "$workspace/new-cache"; do
        run --separate-stderr bats_tools setup "DEVCONTAINER_BATS_CACHE=$override" DENY_CLONE=all
        require_tools_failure cache
    done
    [[ $(find . -printf '%P\n' | sort) == "$before" && ! -s $trace ]]
    rm -- "$fixture/bin/git"
    run --separate-stderr bats_tools setup DENY_CLONE=all
    require_tools_failure git
}
