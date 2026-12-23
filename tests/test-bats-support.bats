#!/usr/bin/env bats
# The loaded fixture and BATS run command populate the shared test variables.
# shellcheck disable=SC2154

load 'test_helper/common'
load 'test_helper/bats-tools'
load 'test_helper/source-runner'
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

@test "focused wrapper selects requested source suites in order" {
    source_runner_fixture
    local -a requested=(
        test-source-runner-support.bats
        tests/test-native-ci-support.bats
        "$runner_checkout/tests/test-bats-support.bats"
    )
    local -a expected=(
        "$runner_checkout/tests/test-source-runner-support.bats"
        "$runner_checkout/tests/test-native-ci-support.bats"
        "$runner_checkout/tests/test-bats-support.bats"
    )

    BATS_LIB_PATH='' DEVCONTAINER_BATS_LIB_PATH='' run run_source_runner run-bats.sh "${requested[@]}"
    assert_success
    assert_runner_events check bats
    assert_runner_bats_args "${expected[@]}"
    assert_equal "$(cat "$runner_library_inputs")" $'BATS_LIB_PATH=\'\'\nDEVCONTAINER_BATS_LIB_PATH=\'\''

    BATS_LIB_PATH="$runner_outside/wrong upstream" DEVCONTAINER_BATS_LIB_PATH="$runner_outside/wrong repo" \
        FAIL_STAGE=bats run run_source_runner run-bats.sh "${requested[@]}"
    assert_failure 42
    assert_runner_events check bats
    assert_runner_bats_args "${expected[@]}"
    assert_equal "$(cat "$runner_library_inputs")" \
        "$(printf 'BATS_LIB_PATH=%q\nDEVCONTAINER_BATS_LIB_PATH=%q' \
            "$runner_outside/wrong upstream" "$runner_outside/wrong repo")"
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

@test "installed verification needs neither cache nor lock" {
    bats_tools_fixture
    rm -- "$fixture/bin/flock"
    run bats_tools check-installed DEVCONTAINER_BATS_CACHE=/ DENY_CLONE=all
    assert_success
    assert_output ''
    [[ ! -e $cache && ! -s $trace ]]
}

@test "missing asdf fetches only core" {
    bats_tools_fixture
    rm -- "$fixture/bin/asdf"
    run --separate-stderr bats_tools setup
    assert_success
    [[ $(cat "$trace") == bats-core ]]
    run run_nested_bats "$output"
    assert_success
}

@test "cold BATS provisioning stages runtime files from a tagged source checkout" {
    bats_tools_fixture
    [[ $(fixture_git -C "$fixture/origins/bats-core" ls-tree "v$bats_pin" test/fixtures/link) == 120000* ]]
    remove_installs
    run --separate-stderr bats_tools setup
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

@test "cold BATS provisioning uses tags when same-named branches exist" {
    bats_tools_fixture
    local project pin destination environment
    for project in bats-core bats-support bats-assert; do
        case "$project" in
            bats-core) pin=$bats_pin; destination=lib/bats-core/branch-only ;;
            bats-support) pin=$support_pin; destination=branch-only ;;
            bats-assert) pin=$assert_pin; destination=branch-only ;;
        esac
        fixture_git -C "$fixture/origins/$project" switch --quiet -c "v$pin"
        printf 'not part of the tag\n' > "$fixture/origins/$project/$destination"
        fixture_git -C "$fixture/origins/$project" add -- "$destination"
        fixture_git -C "$fixture/origins/$project" -c user.name=Fixture \
            -c user.email=fixture@example.invalid commit -qm branch-only
    done
    remove_installs
    run --separate-stderr bats_tools setup \
        GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.file:///unexpected.insteadOf \
        GIT_CONFIG_VALUE_0=https://github.com/
    assert_success
    environment=$output
    [[ ! -e $environment/bats/lib/bats-core/branch-only &&
        ! -e $environment/bats-support/branch-only && ! -e $environment/bats-assert/branch-only ]]
    [[ $(sort "$trace") == $'bats-assert\nbats-core\nbats-support' ]]
    run run_nested_bats "$environment"
    assert_success
}

@test "standalone BATS pins select only the intended tools" {
    bats_tools_fixture
    local pin declaration invalid environment original="$fixture/pins"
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

@test "standalone BATS validates logical Dockerfile declarations" {
    bats_tools_fixture
    local expected
    sed 's/$/\r/' "$fixture/pins" > "$workspace/Dockerfile"
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    expected=$output
    printf 'ARG \\\n# comment in a continued instruction\n  BATS_VERSION\n' >> "$workspace/Dockerfile"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure BATS_VERSION
    sed 's/^ARG BATS_VERSION=/ARG \\\n    BATS_VERSION=/' "$fixture/pins" > "$workspace/Dockerfile"
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$expected"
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

@test "failed cold BATS provisioning does not publish an entry" {
    bats_tools_fixture
    remove_installs
    run --separate-stderr bats_tools setup DENY_CLONE=bats-support
    require_tools_failure bats-support
    [[ $(cat "$trace") == $'bats-core\nbats-support' ]]
    [[ -z $(find "$cache" -mindepth 1 -print -quit) ]]
    : > "$trace"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure 'bats-tools.sh setup'
    [[ ! -s $trace && -z $(find "$cache" -mindepth 1 -print -quit) ]]
}

@test "standalone BATS check detects and setup repairs a damaged runtime" {
    bats_tools_fixture
    remove_installs
    run --separate-stderr bats_tools setup
    assert_success
    local environment=$output before
    run run_nested_bats "$environment"
    assert_success
    rm -- "$environment/bats/libexec/bats-core/bats-exec-test"
    run "$environment/bats/bin/bats" --version
    assert_success
    assert_output "Bats $bats_pin"
    recording_tool bats
    before="$(fixture_snapshot "$environment")"
    : > "$trace"
    run --separate-stderr bats_tools check DENY_CLONE=all BATS_LIBEXEC="$fixture/bin"
    require_tools_failure 'bats-tools.sh setup'
    [[ $stderr == *'incomplete or stale bats'* ]]
    [[ ! -e $fixture/ambient-called && ! -s $trace ]]
    [[ $(fixture_snapshot "$environment") == "$before" ]]
    run --separate-stderr bats_tools setup
    assert_success
    assert_output "$environment"
    [[ $(cat "$trace") == bats-core ]]
    run run_nested_bats "$environment"
    assert_success
    before="$(fixture_snapshot "$environment")"
    : > "$trace"
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ ! -s $trace && $(fixture_snapshot "$environment") == "$before" ]]
}

@test "standalone BATS check does not borrow bats-exec-suite from PATH" {
    bats_tools_fixture
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    local environment=$output before
    rm -- "$environment/bats/libexec/bats-core/bats-exec-suite"
    run "$environment/bats/bin/bats" --version
    assert_success
    assert_output "Bats $bats_pin"
    recording_tool bats-exec-suite "$fixture/installed bats/libexec/bats-core/bats-exec-suite"
    before="$(fixture_snapshot "$environment")"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure 'bats-tools.sh setup'
    [[ ! -e $fixture/ambient-called && ! -s $trace ]]
    [[ $(fixture_snapshot "$environment") == "$before" ]]
}

@test "standalone BATS rejects incomplete image tools individually" {
    bats_tools_fixture
    local scenario expected before tool pin runtime="$fixture/installed bats"
    for scenario in execution version missing-library stale-library modified-loader; do
        run --separate-stderr bats_tools setup DENY_CLONE=all
        assert_success
        [[ ! -s $trace ]]
        tool=bats
        pin=$bats_pin
        expected=bats-core
        case "$scenario" in
            execution)
                ln -s -- "$output/bats/bin/bats" "$fixture/bin/bats"
                ln -s -- "$output/bats/libexec/bats-core/bats-exec-test" "$fixture/bin/bats-exec-test"
                mv -- "$runtime/libexec/bats-core/bats-exec-test" "$fixture/saved"
                run "$runtime/bin/bats" --version
                assert_success
                assert_output "Bats $bats_pin"
                ;;
            version)
                mv -- "$runtime/bin/bats" "$fixture/saved"
                printf '#!/bin/bash\nprintf "Bats 98.0.0\\\\n"\n' > "$runtime/bin/bats"
                chmod +x -- "$runtime/bin/bats"
                ;;
            missing-library)
                mv -- "$share/bats-support" "$fixture/saved"
                tool=bats-support
                pin=$support_pin
                expected=$tool
                ;;
            stale-library)
                fixture_git -C "$share/bats-assert" -c user.name=Fixture \
                    -c user.email=fixture@example.invalid commit --allow-empty -qm stale
                tool=bats-assert
                pin=$assert_pin
                expected=$tool
                ;;
            modified-loader)
                printf '\n# modified loader\n' >> "$share/bats-support/load.bash"
                tool=bats-support
                pin=$support_pin
                expected=$tool
                ;;
        esac
        before="$(fixture_snapshot "$cache" "$fixture/share" "$runtime")"
        run bats_tools check-installed DENY_CLONE=all
        assert_failure
        assert_output --partial "$tool"
        assert_output --partial "$pin"
        [[ ! -s $trace && $(fixture_snapshot "$cache" "$fixture/share" "$runtime") == "$before" ]]
        run --separate-stderr bats_tools setup "DEVCONTAINER_BATS_CACHE=$cache-$scenario"
        assert_success
        [[ $(cat "$trace") == "$expected" ]]
        run run_nested_bats "$output"
        assert_success
        [[ $(fixture_snapshot "$cache" "$fixture/share" "$runtime") == "$before" ]]
        case "$scenario" in
            execution)
                rm -- "$fixture/bin/bats" "$fixture/bin/bats-exec-test"
                mv -- "$fixture/saved" "$runtime/libexec/bats-core/bats-exec-test"
                ;;
            version) mv -- "$fixture/saved" "$runtime/bin/bats" ;;
            missing-library) mv -- "$fixture/saved" "$share/bats-support" ;;
            stale-library) fixture_git -C "$share/bats-assert" checkout -q --detach "v$assert_pin" ;;
            modified-loader) fixture_git -C "$share/bats-support" checkout -- load.bash ;;
        esac
        : > "$trace"
        run bats_tools check-installed DENY_CLONE=all
        assert_success
    done
}

@test "standalone BATS reuses matching libraries despite inherited Git selectors" {
    bats_tools_fixture
    local foreign="$fixture/foreign" before
    mkdir -- "$foreign"
    printf 'foreign repository\n' > "$foreign/sentinel"
    fixture_repo "$foreign" 99.98.97
    before="$(fixture_snapshot "$foreign")"
    run --separate-stderr bats_tools setup DENY_CLONE=all "GIT_DIR=$foreign/.git" "GIT_WORK_TREE=$foreign"
    [[ ! -s $trace ]] || fail "Matching libraries attempted a fetch: $(cat "$trace")"
    assert_success
    run run_nested_bats "$output"
    assert_success
    [[ $(fixture_snapshot "$foreign") == "$before" ]]
}

@test "standalone BATS rejects a modified library despite a clean Git decoy" {
    bats_tools_fixture
    local foreign="$fixture/foreign" before
    mkdir -- "$foreign"
    printf 'foreign repository\n' > "$foreign/sentinel"
    fixture_repo "$foreign" "$support_pin"
    printf '\n# modified library fixture\n' >> "$share/bats-support/load.bash"
    before="$(fixture_snapshot "$foreign")"
    run --separate-stderr bats_tools setup "GIT_DIR=$foreign/.git" "GIT_WORK_TREE=$foreign" \
        GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.file:///unexpected.insteadOf \
        GIT_CONFIG_VALUE_0=https://github.com/
    assert_success
    [[ $(cat "$trace") == bats-support ]] || fail 'Modified installed library was reused'
    run run_nested_bats "$output"
    assert_success
    [[ $(fixture_snapshot "$foreign") == "$before" ]]
}

@test "standalone BATS checks tracked library contents despite index flags" {
    bats_tools_fixture
    local flag environment
    for flag in assume-unchanged skip-worktree; do
        run --separate-stderr bats_tools setup DENY_CLONE=all "DEVCONTAINER_BATS_CACHE=$cache-$flag"
        assert_success
        environment=$output
        fixture_git -C "$environment/bats-support" update-index "--$flag" load.bash
        printf '\n# modified despite index flag\n' >> "$environment/bats-support/load.bash"
        run --separate-stderr bats_tools check DENY_CLONE=all "DEVCONTAINER_BATS_CACHE=$cache-$flag"
        require_tools_failure 'incomplete or stale bats-support'
    done
}

@test "standalone BATS check does not refresh a library split index" {
    bats_tools_fixture
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    local environment=$output before
    fixture_git -C "$environment/bats-support" update-index --split-index
    touch -t 200001010000 "$environment/bats-support/.git"/sharedindex.*
    before="$(fixture_snapshot "$environment")"
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ $(fixture_snapshot "$environment") == "$before" ]]
}

@test "standalone BATS rejects Git metadata backed by external repositories" {
    bats_tools_fixture
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    local environment=$output foreign="$fixture/foreign.git" before
    cp -a -- "$environment/bats-support/.git" "$foreign"
    before="$(fixture_snapshot "$foreign")"
    printf '%s\n' "$foreign" > "$environment/bats-support/.git/commondir"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure 'incomplete or stale bats-support'
    rm -- "$environment/bats-support/.git/commondir"
    printf '%s\n' "$foreign/objects" > "$environment/bats-support/.git/objects/info/alternates"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure 'incomplete or stale bats-support'
    [[ $(fixture_snapshot "$foreign") == "$before" && ! -s $trace ]]
}

@test "standalone BATS rejects unsafe cache links without following them" {
    bats_tools_fixture
    local target="$fixture/foreign" before environment bad_cache
    mkdir -- "$target"
    printf 'preserved\n' > "$target/sentinel"
    recording_tool bats
    mv -- "$fixture/bin/bats" "$target/sentinel-bats"
    before="$(fixture_snapshot "$target")"
    ln -s -- "$target" "$cache"
    for bad_cache in "$cache" "$cache/child"; do
        for action in check setup; do
            run --separate-stderr bats_tools "$action" "DEVCONTAINER_BATS_CACHE=$bad_cache" DENY_CLONE=all
            require_tools_failure 'unsafe cache'
        done
    done
    unlink -- "$cache"
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    environment=$output
    for link_target in "$target" "$target/missing"; do
        rm -rf -- "$environment"
        ln -s -- "$link_target" "$environment"
        run --separate-stderr bats_tools check DENY_CLONE=all
        require_tools_failure 'bats-tools.sh setup'
        run --separate-stderr bats_tools setup DENY_CLONE=all
        assert_success
        assert_output "$environment"
    done
    rm -- "$environment/bats/bin/bats"
    ln -s -- "$target/sentinel-bats" "$environment/bats/bin/bats"
    run --separate-stderr bats_tools check DENY_CLONE=all
    require_tools_failure 'bats-tools.sh setup'
    run --separate-stderr bats_tools setup DENY_CLONE=all
    assert_success
    assert_output "$environment"
    [[ ! -e $fixture/ambient-called && ! -s $trace && $(fixture_snapshot "$target") == "$before" ]]
    run run_nested_bats "$environment"
    assert_success
}

@test "concurrent standalone BATS setup publishes one usable environment" {
    bats_tools_fixture
    remove_installs
    local first second ready
    mkfifo -- "$fixture/ready" "$fixture/release"
    exec 7<>"$fixture/ready" 8<>"$fixture/release"
    bats_tools setup PAUSE_CLONE=bats-core "CLONE_READY=$fixture/ready" \
        > "$fixture/first.out" 2> "$fixture/first.err" 3>&- &
    first=$!
    read -r -t 15 ready <&7
    [[ $ready == ready ]]
    (
        printf 'started\n' >&7
        bats_tools setup
    ) > "$fixture/second.out" 2> "$fixture/second.err" 3>&- &
    second=$!
    read -r -t 15 ready <&7
    [[ $ready == started ]]
    printf 'release\n' >&8
    wait "$first" || fail "$(cat "$fixture/first.err")"
    wait "$second" || fail "$(cat "$fixture/second.err")"
    exec 7>&- 8>&-
    cmp -- "$fixture/first.out" "$fixture/second.out"
    [[ $(sort "$trace") == $'bats-assert\nbats-core\nbats-support' ]]
    : > "$trace"
    run --separate-stderr bats_tools check DENY_CLONE=all
    assert_success
    assert_output "$(cat "$fixture/first.out")"
    [[ ! -s $trace ]]
    run run_nested_bats "$output"
    assert_success
}
