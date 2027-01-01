#!/usr/bin/env bats

load '../test_helper/common'
load '../test_helper/opencode-updatecli'
load '../test_helper/opencode2-updatecli'
load '../test_helper/github-latest-updatecli'
load '../test_helper/final-individual-updatecli'
load '../test_helper/aggregate-updatecli'
load_bats_helpers

# Resolve before fixtures change HOME and move outside the checkout.
native_updatecli_binary() {
    if ! command -v asdf >/dev/null 2>&1; then
        command -v updatecli
        return
    fi
    local defaults=/usr/local/share/asdf-tool-versions
    if [[ -z ${ASDF_UPDATECLI_VERSION:-} && -r $defaults ]]; then
        local ASDF_UPDATECLI_VERSION
        ASDF_UPDATECLI_VERSION=$(awk '$1 == "updatecli" {print $2}' "$defaults") || return
        export ASDF_UPDATECLI_VERSION
    fi
    asdf which updatecli
}

teardown() {
    stop_npm_fixture
    stop_final_release_fixture
}

install_upgrade_guards() {
    local checkout=$1 tool
    export UPGRADE_FORBIDDEN_LOG="$checkout.forbidden"
    : > "$UPGRADE_FORBIDDEN_LOG" || return
    mkdir -p -- "$checkout/tests" || return
    cat > "$checkout/bin/upgrade-guard" <<'SH' || return
#!/bin/bash
{
    printf '%s' "${0##*/}"
    if (( $# )); then
        printf ' %s' "$@"
    fi
    printf '\n'
} >> "$UPGRADE_FORBIDDEN_LOG"
exit 97
SH
    chmod +x -- "$checkout/bin/upgrade-guard" || return
    for tool in pre-commit git python3 docker; do
        ln -s -- upgrade-guard "$checkout/bin/$tool" || return
    done
    ln -s -- ../bin/upgrade-guard "$checkout/tests/run-source-tests.sh"
}

@test "each individual upgrade calls its own manifest without side effects" {
    local tool
    while read -r tool; do
        echo "# direct route: $tool" >&3
        setup_github_latest_make "$tool"
        touch "$GITHUB_LATEST_REPO/upgrade-$tool"
        stub_github_latest_updatecli
        install_upgrade_guards "$GITHUB_LATEST_REPO"
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"

        : > "$GITHUB_LATEST_ARGS"
        GITHUB_LATEST_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'Error 29'
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done < <(aggregate_upgrade_tools)
}

@test "upgrade-tflint fails without edits when Updatecli is missing" {
    setup_github_latest_make tflint
    stub_github_latest_updatecli
    rm "$GITHUB_LATEST_REPO/bin/updatecli"
    mkdir "$BATS_TEST_TMPDIR/no-cli"
    ln -s "$(command -v uname)" "$BATS_TEST_TMPDIR/no-cli/uname"
    ln -s "$(command -v bash)" "$BATS_TEST_TMPDIR/no-cli/bash"
    snapshot_github_latest_fixture
    run env PATH="$BATS_TEST_TMPDIR/no-cli" "$GITHUB_LATEST_MAKE_BINARY" \
        --no-print-directory -s -C "$GITHUB_LATEST_REPO" upgrade-tflint
    assert_failure
    assert_output --partial 'updatecli'
    assert_github_latest_fixture_unchanged
}

@test "PyPI preview and repeated apply preserve existing backups" {
    setup_native_pypi pre-commit pre-commit PRE_COMMIT_VERSION present
    snapshot_github_latest_fixture
    run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
    assert_success
    assert_output --partial '-ARG PRE_COMMIT_VERSION=1.2.3'
    assert_output --partial '+ARG PRE_COMMIT_VERSION=9.8.7'
    assert_github_latest_fixture_unchanged
    assert_json_pin PRE_COMMIT_VERSION 1.2.3 9.8.7
    snapshot_github_latest_fixture
    run make --no-print-directory -s upgrade-pre-commit
    assert_success
    assert_github_latest_fixture_unchanged
}

@test "REUSE updates only its PyPI pin without creating backups" {
    setup_native_pypi reuse reuse REUSE_VERSION absent
    assert_json_pin REUSE_VERSION 1.2.3 9.8.7
}

@test "PyPI requires an explicitly non-yanked canonical release" {
    local tool package arg edit
    while IFS='|' read -r tool package arg; do
        setup_native_pypi "$tool" "$package" "$arg" present
        for edit in '.info.yanked=true' 'del(.info.yanked)' '.info.yanked="false"' \
            'del(.info.version)' '.info.version="9.8.7rc1"' '.info.version="v9.8.7"' \
            '.info.version="09.8.7"' '.info.version="9.8"' '.info.version="9.8.7+local"'; do
            echo "# $tool: $edit" >&3
            jq -n "{info:{version:\"9.8.7\",yanked:false}} | $edit" > "$GITHUB_LATEST_RESPONSE"
            if [[ $tool == pre-commit && $edit == .info.yanked=true ]]; then
                snapshot_github_latest_fixture
                run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
                assert_failure
                assert_github_latest_fixture_unchanged
            fi
            assert_native_github_latest_failure
        done
    done < <(pypi_cases)
}

@test "upgrade-yq strips the release prefix and changes only its pin" {
    setup_native_github_latest yq mikefarah/yq YQ_VERSION present 4.55.1
    printf '%s\n' '{"tag_name":"v4.56.0","draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
    assert_json_pin YQ_VERSION 4.55.1 4.56.0
}

@test "upgrade-yq rejects releases outside canonical stable v4 without edits" {
    setup_native_github_latest yq mikefarah/yq YQ_VERSION present 4.55.1
    local release
    for release in \
        '{"tag_name":"v5.0.0","draft":false,"prerelease":false}' \
        '{"tag_name":"v4.56.0-rc.1","draft":false,"prerelease":false}' \
        '{"tag_name":"v4.056.0","draft":false,"prerelease":false}' \
        '{"tag_name":"v4.56.0","draft":true,"prerelease":false}' \
        '{"tag_name":"v4.56.0","draft":false,"prerelease":true}'; do
        printf '%s\n' "$release" > "$GITHUB_LATEST_RESPONSE"
        assert_native_github_latest_failure
    done
}

@test "GitHub Latest upgrades strip the prefix and edit only the selected pin" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# $tool" >&3
        setup_native_github_latest "$tool" "$repository" "$arg" present
        assert_json_pin "$arg" 1.2.3 9.8.7
    done < <(github_latest_cases)
}

@test "GitHub Latest accepts an unprefixed tag without release flags" {
    setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION absent
    printf '%s\n' '{"tag_name":"9.8.7"}' > "$GITHUB_LATEST_RESPONSE"
    assert_json_pin TFLINT_VERSION 1.2.3 9.8.7
}

@test "GitHub Latest batch native source failures leave all files unchanged" {
    local failure
    for failure in malformed missing-field missing-file; do
        echo "# source failure: $failure" >&3
        setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
        case "$failure" in
            malformed) printf '%s\n' '{broken' > "$GITHUB_LATEST_RESPONSE" ;;
            missing-field) printf '%s\n' '{}' > "$GITHUB_LATEST_RESPONSE" ;;
            missing-file) rm "$GITHUB_LATEST_RESPONSE" ;;
        esac
        assert_native_github_latest_failure
    done
}

@test "a missing pin fails without changing similarly named ARGs" {
    setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
    sed -i '/^ARG TFLINT_VERSION=/d' Dockerfile
    assert_native_github_latest_failure
}

@test "GitHub Latest batch native missing Dockerfile fails unchanged" {
    setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
    rm "$GITHUB_LATEST_REPO/Dockerfile"
    assert_native_github_latest_failure
}

@test "asdf keeps the full tag while strict GitHub upgrades strip the prefix" {
    local tool repository arg old version
    while IFS='|' read -r tool repository arg old version; do
        echo "# $tool" >&3
        setup_native_github_final_three "$tool" "$repository" "$arg" present "$old"
        assert_json_pin "$arg" "$old" "$version"
    done < <(github_final_three_cases)
}

@test "asdf preserves unprefixed and noncanonical release tags" {
    local tag
    for tag in 9.8.7 v9.8.7+build; do
        setup_native_github_final_three asdf asdf-vm/asdf ASDF_VERSION present v1.2.3
        jq -n --arg tag "$tag" '{tag_name:$tag,draft:false,prerelease:false}' > "$GITHUB_LATEST_RESPONSE"
        assert_json_pin ASDF_VERSION v1.2.3 "$tag"
    done
}

@test "asdf does not adopt strict release flag filtering" {
    setup_native_github_final_three asdf asdf-vm/asdf ASDF_VERSION present v1.2.3
    printf '%s\n' '{"tag_name":"v9.8.7","draft":true,"prerelease":true}' > "$GITHUB_LATEST_RESPONSE"
    assert_json_pin ASDF_VERSION v1.2.3 v9.8.7
}

@test "strict GitHub tools accept zero version" {
    local tool repository arg old version
    while IFS='|' read -r tool repository arg old version; do
        if [[ $tool == asdf ]]; then continue; fi
        setup_native_github_final_three "$tool" "$repository" "$arg" present "$old"
        printf '%s\n' '{"tag_name":"v0.0.0","draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
        assert_json_pin "$arg" "$old" 0.0.0
    done < <(github_final_three_cases)
}

@test "strict GitHub release without a tag fails unchanged" {
    setup_native_github_final_three updatecli updatecli/updatecli UPDATECLI_VERSION present
    printf '%s\n' '{"draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
    assert_native_github_latest_failure
}

@test "strict GitHub tools reject draft and prerelease flags" {
    local tool repository arg old_version version flag
    while IFS='|' read -r tool repository arg old_version version; do
        if [[ "$tool" == asdf ]]; then continue; fi
        for flag in draft prerelease; do
            echo "# rejected flag: $tool $flag" >&3
            setup_native_github_final_three "$tool" "$repository" "$arg" present "$old_version"
            jq --arg flag "$flag" '.[$flag] = true' "$GITHUB_LATEST_RESPONSE" > "$GITHUB_LATEST_RESPONSE.changed"
            mv "$GITHUB_LATEST_RESPONSE.changed" "$GITHUB_LATEST_RESPONSE"
            assert_native_github_latest_failure
        done
    done < <(github_final_three_cases)
}

@test "strict GitHub tools reject noncanonical tags" {
    local tool repository arg old_version version tag
    while IFS='|' read -r tool repository arg old_version version; do
        if [[ "$tool" == asdf ]]; then continue; fi
        for tag in 9.8.7 v09.8.7 v9.08.7 v9.8.07 v9.8 v9.8.7-rc.1 v9.8.7+build prefix-v9.8.7 ' v9.8.7' 'v9.8.7 '; do
            echo "# rejected tag: $tool [$tag]" >&3
            setup_native_github_final_three "$tool" "$repository" "$arg" present "$old_version"
            jq -n --arg tag "$tag" '{tag_name:$tag,draft:false,prerelease:false}' > "$GITHUB_LATEST_RESPONSE"
            assert_native_github_latest_failure
        done
    done < <(github_final_three_cases)
}

@test "strict GitHub tools reject missing release flags" {
    local tool repository arg old_version version flag
    while IFS='|' read -r tool repository arg old_version version; do
        if [[ "$tool" == asdf ]]; then continue; fi
        for flag in draft prerelease; do
            echo "# missing flag: $tool $flag" >&3
            setup_native_github_final_three "$tool" "$repository" "$arg" present "$old_version"
            jq --arg flag "$flag" 'del(.[$flag])' "$GITHUB_LATEST_RESPONSE" > "$GITHUB_LATEST_RESPONSE.changed"
            mv "$GITHUB_LATEST_RESPONSE.changed" "$GITHUB_LATEST_RESPONSE"
            assert_native_github_latest_failure
        done
    done < <(github_final_three_cases)
}

@test "GitHub Actions discovery targets workflows and the native composite" {
    local cli
    cli=$(native_updatecli_binary)
    cd "$REPO_ROOT"
    run "$cli" manifest show --config updatecli.d/github-actions.yaml --disable-version-check
    assert_success
    assert_output --partial 'file: .github/workflows/image-build.yaml'
    assert_output --partial 'file: .github/workflows/reuse.yaml'
    assert_output --partial 'file: .github/actions/native-image/action.yml'
    refute_output --partial 'file: .github/dependabot.yml'
}

@test "aggregate Make upgrade runs all individual routes sequentially including under parallel Make" {
    setup_aggregate_upgrade present
    install_upgrade_guards "$GITHUB_LATEST_REPO"
    snapshot_github_latest_fixture
    run make --no-print-directory -s -j8 -C "$GITHUB_LATEST_REPO" upgrade
    assert_success
    assert_aggregate_upgrade_result
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "aggregate Make upgrade stops on first middle or final failure retaining earlier edits" {
    local failed_tool
    for failed_tool in terraform gh github-actions; do
        echo "# aggregate failure: $failed_tool" >&3
        setup_aggregate_upgrade absent
        install_upgrade_guards "$GITHUB_LATEST_REPO"
        snapshot_github_latest_fixture
        export AGGREGATE_FAIL_TOOL="$failed_tool"
        run make --no-print-directory -s -j8 -C "$GITHUB_LATEST_REPO" upgrade
        assert_failure
        assert_output --partial 'Error 29'
        assert_aggregate_upgrade_result "$failed_tool"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done
}

@test "aggregate Make upgrade dry run prints every individual route without executing it" {
    setup_aggregate_upgrade present
    install_upgrade_guards "$GITHUB_LATEST_REPO"
    snapshot_github_latest_fixture
    run make --no-print-directory -sn -j8 -C "$GITHUB_LATEST_REPO" upgrade
    assert_success
    local tool
    while read -r tool; do
        assert_output --partial "updatecli pipeline apply --config updatecli.d/$tool.yaml"
    done < <(aggregate_upgrade_tools)
    refute_output --regexp 'test_source|test_all|setup_tests|docker '
    refute_line --regexp '^[[:space:]]*(make[[:space:]]+)?pre-commit([[:space:]]|$)'
    test ! -s "$AGGREGATE_LOG"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
    assert_github_latest_fixture_unchanged
}

@test "Go, kubectl and Node edit only the intended file and pin" {
    local tool _url _file _arg _old expected
    while IFS='|' read -r tool _url _file _arg _old expected; do
        echo "# $tool" >&3
        setup_native_final_individual "$tool" absent
        assert_final_individual_version "$expected"
    done < <(final_individual_cases)
}

@test "Go uses only its first line without canonical filtering" {
    local body expected
    while IFS='|' read -r body expected; do
        echo "# Go body: $body" >&3
        setup_native_final_individual golang present
        printf '%b' "$body" > "$FINAL_RESPONSE"
        assert_final_individual_version "$expected"
    done <<'CASES'
9.8.7\nignored\n|9.8.7
go9.8rc1\nignored\n|9.8rc1
CASES
    setup_native_final_individual golang present
    printf '\ngo9.8.7\n' > "$FINAL_RESPONSE"
    assert_native_github_latest_failure
}

@test "kubectl preserves designation with or without prefix and newline" {
    local body expected
    while IFS='|' read -r body expected; do
        echo "# kubectl body: $body" >&3
        setup_native_final_individual kubectl present
        printf '%b' "$body" > "$FINAL_RESPONSE"
        assert_final_individual_version "$expected"
    done <<'CASES'
v9.8.7|9.8.7
9.8.7\n|9.8.7
9.8.7|9.8.7
v9.8rc1\n|9.8rc1
CASES
}

@test "Go and kubectl preserve trailing whitespace in version text" {
    local tool suffix
    for tool in golang kubectl; do
        for suffix in ' ' $'\t'; do
            echo "# $tool suffix=$(printf %q "$suffix")" >&3
            setup_native_final_individual "$tool" present
            if [[ $tool == golang ]]; then
                printf 'go9.8.7%s\nmetadata\n' "$suffix" > "$FINAL_RESPONSE"
            else
                printf 'v9.8.7%s\n' "$suffix" > "$FINAL_RESPONSE"
            fi
            assert_final_individual_version "9.8.7$suffix"
        done
    done
}

@test "kubectl follows HTTP redirects natively" {
    setup_native_final_individual kubectl present
    start_final_release_fixture
    sed -i "s|$FINAL_URL|$FINAL_REDIRECT|" "$FINAL_MANIFEST"
    assert_final_individual_version 9.8.7
    grep -Fxq 'GET /redirect HTTP/1.1' "$FINAL_REQUESTS"
    grep -Fxq 'GET /release HTTP/1.1' "$FINAL_REQUESTS"
}

@test "Node takes first entry major without LTS sorting or integer normalization" {
    local version expected
    while IFS='|' read -r version expected; do
        echo "# Node first version: $version" >&3
        setup_native_final_individual nodejs present
        jq -n --arg version "$version" \
            '[{version:$version,lts:false},{version:"v99.0.0",lts:"Example"}]' > "$FINAL_RESPONSE"
        assert_final_individual_version "$expected"
    done <<'CASES'
v0.1.0|0
v09.8.7|09
v9.8.7-rc.1|9
CASES
}

@test "Go transport failure leaves the checkout unchanged" {
    setup_native_final_individual golang present
    sed -i "s|$FINAL_URL|http://127.0.0.1:0/release|" "$FINAL_MANIFEST"
    assert_native_github_latest_failure
    assert_output --partial '127.0.0.1:0/release'
}

@test "kubectl source failure leaves the checkout unchanged" {
    setup_native_final_individual kubectl present
    rm "$FINAL_RESPONSE"
    assert_native_github_latest_failure
    assert_output --partial "$FINAL_RESPONSE"
}

@test "empty Go, kubectl and Node sources fail without edits" {
    local tool
    for tool in golang kubectl nodejs; do
        echo "# $tool" >&3
        setup_native_final_individual "$tool" present
        : > "$FINAL_RESPONSE"
        assert_native_github_latest_failure
    done
}

@test "invalid Node index or first version fails without edits" {
    local body
    setup_native_final_individual nodejs present
    for body in '{broken' '[]' '[{}]' '[{"version":""}]' '[{"version":"not-a-version"}]'; do
        echo "# $body" >&3
        printf '%s\n' "$body" > "$FINAL_RESPONSE"
        assert_native_github_latest_failure
    done
}

@test "missing Go and Node destinations leave wrong-file decoys unchanged" {
    local tool
    for tool in golang nodejs; do
        echo "# $tool" >&3
        setup_native_final_individual "$tool" present
        sed -i "/^ARG $FINAL_ARG=/d" "$FINAL_FILE"
        assert_native_github_latest_failure
        rm "$FINAL_FILE"
        assert_native_github_latest_failure
    done
}

@test "native OpenCode v2 apply changes only its ARG without credentials" {
    setup_native_opencode2
    grep -Fxq 'ARG OPENCODE_VERSION=2.0.0' Dockerfile.OpenCode2
    snapshot_opencode2_fixture
    local expected="$BATS_TEST_TMPDIR/opencode2-expected"
    cp -a "$OPENCODE2_BEFORE" "$expected"
    sed -i 's/^ARG OPENCODE_VERSION=2.0.0$/ARG OPENCODE_VERSION=2.6.4/' "$expected/Dockerfile.OpenCode2"
    run make --no-print-directory -s upgrade-opencode2
    assert_success
    diff -r "$expected" "$OPENCODE2_REPO"
}

@test "native OpenCode v2 accepts an unprefixed stable tag" {
    setup_native_opencode2
    grep -Fxq 'ARG OPENCODE_VERSION=2.0.0' Dockerfile.OpenCode2
    printf '%s\n' '{"tag_name":"2.6.4"}' > "$OPENCODE2_RESPONSE"
    snapshot_opencode2_fixture
    local expected="$BATS_TEST_TMPDIR/opencode2-expected"
    cp -a "$OPENCODE2_BEFORE" "$expected"
    sed -i 's/^ARG OPENCODE_VERSION=2.0.0$/ARG OPENCODE_VERSION=2.6.4/' "$expected/Dockerfile.OpenCode2"
    run make --no-print-directory -s upgrade-opencode2
    assert_success
    diff -r "$expected" "$OPENCODE2_REPO"
}

@test "native OpenCode v2 rejects other majors prereleases builds and partial matches without writes" {
    setup_native_opencode2
    local tag
    for tag in v1.99.0 v3.0.0 v2.99.0-beta.1 v2.99.0+build v2.06.4 prefix-v2.6.4; do
        printf '{"tag_name":"%s"}\n' "$tag" > "$OPENCODE2_RESPONSE"
        assert_native_opencode2_failure
    done
}

@test "native OpenCode v2 rejects a missing target ARG" {
    setup_native_opencode2
    sed -i '/^ARG OPENCODE_VERSION=/d' Dockerfile.OpenCode2
    assert_native_opencode2_failure
}

@test "native OpenCode v2 rejects a missing Dockerfile" {
    setup_native_opencode2
    rm Dockerfile.OpenCode2
    assert_native_opencode2_failure
}

@test "native OpenCode v1 preview is unchanged" {
    setup_native_opencode
    snapshot_opencode_fixture
    run updatecli pipeline diff --config updatecli.d/opencode.yaml --disable-changelog --disable-version-check
    assert_success
    assert_output --partial '1.20.10'
    assert_npm_requested
    assert_opencode_fixture_unchanged
}

@test "native v1 apply changes only its ARG to the highest eligible npm version" {
    setup_native_opencode
    grep -Fxq 'ARG OPENCODE_VERSION=1.2.3' Dockerfile.OpenCode
    snapshot_opencode_fixture
    local expected="$BATS_TEST_TMPDIR/opencode-expected"
    cp -a "$OPENCODE_BEFORE" "$expected"
    sed -i 's/^ARG OPENCODE_VERSION=1.2.3$/ARG OPENCODE_VERSION=1.20.10/' "$expected/Dockerfile.OpenCode"
    run make --no-print-directory -s upgrade-opencode
    assert_success
    assert_npm_requested
    diff -r "$expected" "$OPENCODE_REPO"
}

@test "native v1 no eligible release fails" {
    setup_native_opencode
    jq 'del(.versions["1.9.9"], .versions["1.20.9"], .versions["1.20.10"])' \
        "$NPM_RESPONSE" > "$BATS_TEST_TMPDIR/no-eligible.json"
    cp "$BATS_TEST_TMPDIR/no-eligible.json" "$NPM_RESPONSE"
    assert_native_opencode_failure
    assert_npm_requested
}

@test "native v1 missing target ARG fails" {
    setup_native_opencode
    sed -i '/^ARG OPENCODE_VERSION=/d' Dockerfile.OpenCode
    assert_native_opencode_failure
    assert_npm_requested
}

@test "native v1 missing Dockerfile fails" {
    setup_native_opencode
    rm Dockerfile.OpenCode
    assert_native_opencode_failure
}

@test "native v1 rejects a registry 404 without edits and reaps the listener" {
    setup_native_opencode
    local pid="$NPM_PID" endpoint="${NPM_URL#http://}"
    printf '404\n' > "$NPM_STATUS"
    assert_native_opencode_failure
    assert_npm_requested
    stop_npm_fixture
    run kill -0 "$pid"
    assert_failure
    # Check the real loopback socket after stopping the fixture listener.
    run socat -u /dev/null "TCP4:${endpoint%/},connect-timeout=2"
    assert_failure
}
