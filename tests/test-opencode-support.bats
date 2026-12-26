#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/image-build'
load 'test_helper/terraform-updatecli'
load 'test_helper/opencode-updatecli'
load 'test_helper/opencode2-updatecli'
load 'test_helper/github-latest-updatecli'
load 'test_helper/final-individual-updatecli'
load 'test_helper/aggregate-updatecli'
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

@test "GitHub and PyPI Make targets use exact direct CLI arguments" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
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
        test ! -e "$GITHUB_LATEST_FALLBACK"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done < <(json_make_cases)
}

@test "GitHub and PyPI Make targets propagate CLI failures" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# failed CLI: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        install_upgrade_guards "$GITHUB_LATEST_REPO"
        GITHUB_LATEST_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'Error 29'
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -e "$GITHUB_LATEST_FALLBACK"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done < <(json_make_cases)
}

@test "PyPI preview and repeated upgrades edit only the selected pin" {
    local tool package arg backups expected attempt
    while IFS='|' read -r tool package arg; do
        for backups in present absent; do
            setup_native_pypi "$tool" "$package" "$arg" "$backups"
            snapshot_github_latest_fixture
            run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
            assert_success
            assert_output --partial "-ARG ${arg}=1.2.3"
            assert_output --partial "+ARG ${arg}=9.8.7"
            assert_github_latest_fixture_unchanged
            expected=$(mktemp -d "$BATS_TEST_TMPDIR/pypi-expected.XXXXXX")
            cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
            sed -i "s/^ARG ${arg}=1.2.3$/ARG ${arg}=9.8.7/" "$expected/Dockerfile"
            for attempt in 1 2; do
                run make --no-print-directory -s "upgrade-$tool"
                assert_success
                diff -r "$expected" "$GITHUB_LATEST_REPO"
            done
        done
    done < <(pypi_cases)
}

@test "PyPI rejects unusable releases without edits" {
    local tool package arg edit
    while IFS='|' read -r tool package arg; do
        setup_native_pypi "$tool" "$package" "$arg" present
        for edit in '.info.yanked=true' 'del(.info.yanked)' '.info.yanked="false"' \
            'del(.info.version)' '.info.version="9.8.7rc1"' '.info.version="v9.8.7"' \
            '.info.version="09.8.7"' '.info.version="9.8"' '.info.version="9.8.7+local"'; do
            echo "# $tool: $edit" >&3
            jq -n "{info:{version:\"9.8.7\",yanked:false}} | $edit" > "$GITHUB_LATEST_RESPONSE"
            assert_native_github_latest_rejected_release
        done
        echo '{' > "$GITHUB_LATEST_RESPONSE"
        assert_native_github_latest_rejected_release
        setup_native_pypi "$tool" "$package" "$arg" absent
        sed -i "s|file://$GITHUB_LATEST_RESPONSE|http://127.0.0.1:0/latest.json|" "$GITHUB_LATEST_MANIFEST"
        assert_native_github_latest_rejected_release
        setup_native_pypi "$tool" "$package" "$arg" absent
        sed -i "/^ARG ${arg}=/d" Dockerfile
        assert_native_github_latest_failure
        rm Dockerfile
        assert_native_github_latest_failure
    done < <(pypi_cases)
}

@test "GitHub Latest batch missing executable fails without Bash fallback" {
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
    test ! -e "$GITHUB_LATEST_FALLBACK"
    assert_github_latest_fixture_unchanged
}

@test "base recipe installs yq with the same v4 pin used by asdf defaults" {
    local dockerfile="$REPO_ROOT/Dockerfile"
    grep -Ex 'ARG YQ_VERSION=4\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$dockerfile"
    grep -Fx 'RUN asdf plugin add yq https://github.com/sudermanjr/asdf-yq.git' "$dockerfile"
    grep -Fx "RUN asdf install yq \$YQ_VERSION" "$dockerfile"
    grep -Fx "    \"yq \$YQ_VERSION\" \\" "$dockerfile"
}

@test "upgrade-yq strips the release tag prefix and changes only the yq pin" {
    setup_native_github_latest yq mikefarah/yq YQ_VERSION present 4.55.1
    printf '%s\n' '{"tag_name":"v4.56.0","draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
    snapshot_github_latest_fixture
    local expected="$BATS_TEST_TMPDIR/yq-expected"
    cp -a "$GITHUB_LATEST_BEFORE" "$expected"
    sed -i 's/^ARG YQ_VERSION=4\.55\.1$/ARG YQ_VERSION=4.56.0/' "$expected/Dockerfile"

    run make --no-print-directory -s upgrade-yq
    assert_success
    diff -r "$expected" "$GITHUB_LATEST_REPO"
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

@test "GitHub Latest batch native preview apply and repeat preserve other bytes" {
    local tool repository arg backups expected attempt
    while IFS='|' read -r tool repository arg; do
        for backups in present absent; do
            echo "# native apply: $tool backups=$backups" >&3
            setup_native_github_latest "$tool" "$repository" "$arg" "$backups"
            snapshot_github_latest_fixture
            run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
            assert_success
            assert_output --partial "-ARG ${arg}=1.2.3"
            assert_github_latest_fixture_unchanged
            expected="$(mktemp -d "$BATS_TEST_TMPDIR/github-latest-expected.XXXXXX")"
            cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
            sed -i "s/^ARG ${arg}=1.2.3$/ARG ${arg}=9.8.7/" "$expected/Dockerfile"
            for attempt in 1 2; do
                echo "# apply: $tool backups=$backups attempt=$attempt" >&3
                run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
                assert_success
                diff -r "$expected" "$GITHUB_LATEST_REPO"
            done
        done
    done < <(github_latest_cases)
}

@test "GitHub Latest batch native accepts an unprefixed tag" {
    setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
    printf '%s\n' '{"tag_name":"9.8.7"}' > "$GITHUB_LATEST_RESPONSE"
    snapshot_github_latest_fixture
    local expected="$BATS_TEST_TMPDIR/github-latest-expected"
    cp -a "$GITHUB_LATEST_BEFORE" "$expected"
    sed -i 's/^ARG TFLINT_VERSION=1.2.3$/ARG TFLINT_VERSION=9.8.7/' "$expected/Dockerfile"
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" upgrade-tflint
    assert_success
    diff -r "$expected" "$GITHUB_LATEST_REPO"
}

@test "GitHub Latest batch native source failures leave all files unchanged" {
    local failure
    for failure in malformed missing-field missing-file transport; do
        echo "# source failure: $failure" >&3
        setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
        case "$failure" in
            malformed) printf '%s\n' '{broken' > "$GITHUB_LATEST_RESPONSE" ;;
            missing-field) printf '%s\n' '{}' > "$GITHUB_LATEST_RESPONSE" ;;
            missing-file) rm "$GITHUB_LATEST_RESPONSE" ;;
            transport)
                sed -i "s|file://$GITHUB_LATEST_RESPONSE|http://127.0.0.1:0/latest.json|" "$GITHUB_LATEST_MANIFEST"
                ;;
        esac
        assert_native_github_latest_failure
    done
}

@test "GitHub Latest batch native missing ARG fails unchanged" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# missing ARG: $tool" >&3
        setup_native_github_latest "$tool" "$repository" "$arg" present
        sed -i "/^ARG ${arg}=/d" "$GITHUB_LATEST_REPO/Dockerfile"
        assert_native_github_latest_failure
    done < <(github_latest_cases)
}

@test "GitHub Latest batch native missing Dockerfile fails unchanged" {
    setup_native_github_latest tflint terraform-linters/tflint TFLINT_VERSION present
    rm "$GITHUB_LATEST_REPO/Dockerfile"
    assert_native_github_latest_failure
}

@test "final GitHub tools preview apply and repeat preserve exact pins and backups" {
    local tool repository arg old_version version backups expected attempt
    while IFS='|' read -r tool repository arg old_version version; do
        for backups in present absent; do
            echo "# final tool: $tool backups=$backups" >&3
            setup_native_github_final_three "$tool" "$repository" "$arg" "$backups" "$old_version"
            snapshot_github_latest_fixture
            run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
            assert_success
            assert_output --partial "-ARG ${arg}=${old_version}"
            assert_github_latest_fixture_unchanged
            expected="$(mktemp -d "$BATS_TEST_TMPDIR/github-final-expected.XXXXXX")"
            cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
            sed -i "s/^ARG ${arg}=${old_version}$/ARG ${arg}=${version}/" "$expected/Dockerfile"
            for attempt in 1 2; do
                echo "# final apply: $tool backups=$backups attempt=$attempt" >&3
                run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
                assert_success
                diff -r "$expected" "$GITHUB_LATEST_REPO"
            done
        done
    done < <(github_final_three_cases)
}

@test "asdf preserves unprefixed and noncanonical release tags" {
    local tag expected
    for tag in 9.8.7 v9.8.7+build; do
        echo "# asdf tag: $tag" >&3
        setup_native_github_final_three asdf asdf-vm/asdf ASDF_VERSION present v1.2.3
        jq -n --arg tag "$tag" '{tag_name:$tag,draft:false,prerelease:false}' > "$GITHUB_LATEST_RESPONSE"
        snapshot_github_latest_fixture
        expected="$(mktemp -d "$BATS_TEST_TMPDIR/asdf-expected.XXXXXX")"
        cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
        sed -i "s/^ARG ASDF_VERSION=v1.2.3$/ARG ASDF_VERSION=$tag/" "$expected/Dockerfile"
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" upgrade-asdf
        assert_success
        diff -r "$expected" "$GITHUB_LATEST_REPO"
    done
}

@test "asdf does not adopt strict release flag filtering" {
    setup_native_github_final_three asdf asdf-vm/asdf ASDF_VERSION present v1.2.3
    printf '%s\n' '{"tag_name":"v9.8.7","draft":true,"prerelease":true}' > "$GITHUB_LATEST_RESPONSE"
    snapshot_github_latest_fixture
    local expected="$BATS_TEST_TMPDIR/asdf-expected"
    cp -a "$GITHUB_LATEST_BEFORE" "$expected"
    sed -i 's/^ARG ASDF_VERSION=v1.2.3$/ARG ASDF_VERSION=v9.8.7/' "$expected/Dockerfile"
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" upgrade-asdf
    assert_success
    diff -r "$expected" "$GITHUB_LATEST_REPO"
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
            assert_native_github_latest_rejected_release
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
            assert_native_github_latest_rejected_release
        done
    done < <(github_final_three_cases)
}

@test "strict GitHub tools accept zero version" {
    local tool repository arg old_version version expected
    while IFS='|' read -r tool repository arg old_version version; do
        if [[ "$tool" == asdf ]]; then continue; fi
        echo "# zero version: $tool" >&3
        setup_native_github_final_three "$tool" "$repository" "$arg" present "$old_version"
        printf '%s\n' '{"tag_name":"v0.0.0","draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
        snapshot_github_latest_fixture
        expected="$(mktemp -d "$BATS_TEST_TMPDIR/github-zero-expected.XXXXXX")"
        cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
        sed -i "s/^ARG ${arg}=1.2.3$/ARG ${arg}=0.0.0/" "$expected/Dockerfile"
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        diff -r "$expected" "$GITHUB_LATEST_REPO"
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
            assert_native_github_latest_rejected_release
        done
    done < <(github_final_three_cases)
}

@test "final GitHub source failures preserve all files" {
    local failure
    for failure in malformed missing-file missing-tag transport; do
        echo "# final source failure: $failure" >&3
        setup_native_github_final_three updatecli updatecli/updatecli UPDATECLI_VERSION present 1.2.3
        case "$failure" in
            malformed) printf '%s\n' '{broken' > "$GITHUB_LATEST_RESPONSE" ;;
            missing-file) rm "$GITHUB_LATEST_RESPONSE" ;;
            missing-tag) printf '%s\n' '{"draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE" ;;
            transport)
                sed -i "s|file://$GITHUB_LATEST_RESPONSE|http://127.0.0.1:0/latest.json|" "$GITHUB_LATEST_MANIFEST"
                ;;
        esac
        assert_native_github_latest_rejected_release
    done
}

@test "final GitHub tools missing ARG fails unchanged" {
    local tool repository arg old_version version
    while IFS='|' read -r tool repository arg old_version version; do
        echo "# final missing ARG: $tool" >&3
        setup_native_github_final_three "$tool" "$repository" "$arg" present "$old_version"
        sed -i "/^ARG ${arg}=/d" "$GITHUB_LATEST_REPO/Dockerfile"
        assert_native_github_latest_failure
    done < <(github_final_three_cases)
}

@test "final GitHub tools missing Dockerfile fails unchanged" {
    setup_native_github_final_three updatecli updatecli/updatecli UPDATECLI_VERSION present 1.2.3
    rm "$GITHUB_LATEST_REPO/Dockerfile"
    assert_native_github_latest_failure
}

@test "Terraform Make target invokes Updatecli directly with approved arguments" {
    setup_terraform_make
    stub_terraform_updatecli
    install_upgrade_guards "$TERRAFORM_REPO"
    run make --no-print-directory -s -C "$TERRAFORM_REPO" upgrade-terraform
    assert_success
    test -f "$TERRAFORM_UPDATECLI_ARGS"
    cat > "$BATS_TEST_TMPDIR/expected-arguments" <<'ARGS'
pipeline
apply
--config
updatecli.d/terraform.yaml
--commit=false
--push=false
--disable-changelog
--disable-version-check
ARGS
    cmp "$BATS_TEST_TMPDIR/expected-arguments" "$TERRAFORM_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "Terraform Make target propagates an Updatecli command failure" {
    setup_terraform_make
    stub_terraform_updatecli
    install_upgrade_guards "$TERRAFORM_REPO"
    TERRAFORM_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$TERRAFORM_REPO" upgrade-terraform
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$TERRAFORM_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "final individual Make uses exact direct CLI arguments" {
    local tool _url _file _arg _old _expected
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        echo "# final direct route: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        install_upgrade_guards "$GITHUB_LATEST_REPO"
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -e "$GITHUB_LATEST_FALLBACK"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done < <(final_individual_cases)
}

@test "final individual Make propagates CLI failures" {
    local tool _url _file _arg _old _expected
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        echo "# final failed CLI: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        install_upgrade_guards "$GITHUB_LATEST_REPO"
        GITHUB_LATEST_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'Error 29'
        test ! -e "$GITHUB_LATEST_FALLBACK"
        test ! -s "$UPGRADE_FORBIDDEN_LOG"
    done < <(final_individual_cases)
}

@test "final individual missing CLI has no Bash fallback" {
    local tool _url _file _arg _old _expected
    mkdir "$BATS_TEST_TMPDIR/final-no-cli"
    ln -s "$(command -v uname)" "$BATS_TEST_TMPDIR/final-no-cli/uname"
    ln -s "$(command -v bash)" "$BATS_TEST_TMPDIR/final-no-cli/bash"
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        echo "# final missing CLI: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        rm "$GITHUB_LATEST_REPO/bin/updatecli"
        snapshot_github_latest_fixture
        run env PATH="$BATS_TEST_TMPDIR/final-no-cli" "$GITHUB_LATEST_MAKE_BINARY" \
            --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'updatecli'
        test ! -e "$GITHUB_LATEST_FALLBACK"
        assert_github_latest_fixture_unchanged
    done < <(final_individual_cases)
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
    local jobs backups
    for jobs in 1 8; do
        for backups in present absent; do
            echo "# aggregate success: jobs=$jobs backups=$backups" >&3
            setup_aggregate_upgrade "$backups"
            install_upgrade_guards "$GITHUB_LATEST_REPO"
            snapshot_github_latest_fixture
            run make --no-print-directory -s -j"$jobs" -C "$GITHUB_LATEST_REPO" upgrade
            assert_success
            assert_aggregate_upgrade_result
            test ! -s "$UPGRADE_FORBIDDEN_LOG"
        done
    done
}

@test "aggregate Make upgrade stops on first middle or final failure retaining earlier edits" {
    local failed_tool backups
    for failed_tool in terraform gh opencode2 pre-commit reuse github-actions; do
        for backups in present absent; do
            echo "# aggregate failure: tool=$failed_tool backups=$backups" >&3
            setup_aggregate_upgrade "$backups"
            install_upgrade_guards "$GITHUB_LATEST_REPO"
            snapshot_github_latest_fixture
            export AGGREGATE_FAIL_TOOL="$failed_tool"
            run make --no-print-directory -s -j8 -C "$GITHUB_LATEST_REPO" upgrade
            assert_failure
            assert_output --partial 'Error 29'
            assert_aggregate_upgrade_result "$failed_tool"
            test ! -s "$UPGRADE_FORBIDDEN_LOG"
        done
    done
}

@test "aggregate Make upgrade dry run prints every individual route without executing it" {
    setup_aggregate_upgrade present
    run make --no-print-directory -sn -j8 -C "$GITHUB_LATEST_REPO" upgrade
    assert_success
    local tool
    while read -r tool; do
        assert_output --partial "updatecli pipeline apply --config updatecli.d/$tool.yaml"
    done < <(aggregate_upgrade_tools)
    refute_output --regexp 'test_source|test_all|setup_tests|docker |scripts/update-versions.sh'
    refute_line --regexp '^[[:space:]]*(make[[:space:]]+)?pre-commit([[:space:]]|$)'
    test ! -s "$AGGREGATE_LOG"
    test ! -e "$GITHUB_LATEST_FALLBACK"
    assert_github_latest_fixture_unchanged
}

@test "final individuals preview apply and repeat preserve exact trees" {
    local tool _url _file _arg _old expected backups
    while IFS='|' read -r tool _url _file _arg _old expected; do
        for backups in present absent; do
            echo "# final native: $tool backups=$backups" >&3
            setup_native_final_individual "$tool" "$backups"
            assert_final_individual_version "$expected" 2
        done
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
    assert_final_individual_rejected
}

@test "kubectl preserves designation with or without prefix and newline" {
    local body expected
    while IFS='|' read -r body expected; do
        echo "# kubectl body: $body" >&3
        setup_native_final_individual kubectl present
        printf '%b' "$body" > "$FINAL_RESPONSE"
        assert_final_individual_version "$expected"
    done <<'CASES'
v9.8.7\n|9.8.7
v9.8.7|9.8.7
9.8.7\n|9.8.7
9.8.7|9.8.7
v9.8rc1\n|9.8rc1
CASES
}

@test "Go preserves first-line trailing whitespace" {
    local backups suffix
    for backups in present absent; do
        for suffix in ' ' $'\t'; do
            echo "# Go trailing whitespace: backups=$backups suffix=$(printf %q "$suffix")" >&3
            setup_native_final_individual golang "$backups"
            printf 'go9.8.7%s\nmetadata\n' "$suffix" > "$FINAL_RESPONSE"
            assert_final_individual_version "9.8.7$suffix"
        done
    done
}

@test "kubectl preserves designation trailing whitespace" {
    local backups suffix
    for backups in present absent; do
        for suffix in ' ' $'\t'; do
            echo "# kubectl trailing whitespace: backups=$backups suffix=$(printf %q "$suffix")" >&3
            setup_native_final_individual kubectl "$backups"
            printf 'v9.8.7%s\n' "$suffix" > "$FINAL_RESPONSE"
            assert_final_individual_version "9.8.7$suffix"
        done
    done
}

@test "kubectl follows HTTP redirects natively" {
    setup_native_final_individual kubectl present
    sed -i "s|$FINAL_URL|${FINAL_URL%/release}/redirect|" "$FINAL_MANIFEST"
    : > "$FINAL_REQUESTS"
    assert_final_individual_version 9.8.7
    grep -Fxq 'GET /redirect HTTP/1.1' "$FINAL_REQUESTS"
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
v9.8.7|9
v0.1.0|0
v09.8.7|09
v9.8.7-rc.1|9
CASES
}

@test "final individual source failures preserve dirty files" {
    local tool _url _file _arg _old _expected backups body
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        for backups in present absent; do
            echo "# empty source: $tool backups=$backups" >&3
            setup_native_final_individual "$tool" "$backups"
            : > "$FINAL_RESPONSE"
            assert_final_individual_rejected
            echo "# refused transport: $tool backups=$backups" >&3
            setup_native_final_individual "$tool" "$backups"
            sed -i "s|$FINAL_URL|http://127.0.0.1:0/release|" "$FINAL_MANIFEST"
            assert_final_individual_rejected
        done
    done < <(final_individual_cases)
    for backups in present absent; do
        for body in '{broken' '[]' '[{}]' '[{"version":""}]' '[{"version":"not-a-version"}]'; do
            echo "# bad Node source: $body backups=$backups" >&3
            setup_native_final_individual nodejs "$backups"
            printf '%s\n' "$body" > "$FINAL_RESPONSE"
            assert_final_individual_rejected
        done
    done
}

@test "final individual missing destinations fail unchanged" {
    local tool _url file arg _old _expected backups missing
    while IFS='|' read -r tool _url file arg _old _expected; do
        for backups in present absent; do
            for missing in arg file; do
                echo "# missing $missing: $tool backups=$backups" >&3
                setup_native_final_individual "$tool" "$backups"
                if [[ "$missing" == arg ]]; then
                    sed -i "/^ARG $arg=/d" "$GITHUB_LATEST_REPO/$file"
                else
                    rm "$GITHUB_LATEST_REPO/$file"
                fi
                assert_final_individual_rejected
            done
        done
    done < <(final_individual_cases)
}

@test "OpenCode v2 Make invokes Updatecli directly" {
    setup_opencode2_make
    stub_opencode2_updatecli
    install_upgrade_guards "$OPENCODE2_REPO"
    run make --no-print-directory -s -C "$OPENCODE2_REPO" upgrade-opencode2
    assert_success
    test -f "$OPENCODE2_UPDATECLI_ARGS"
    cat > "$BATS_TEST_TMPDIR/expected-arguments" <<'ARGS'
pipeline
apply
--config
updatecli.d/opencode2.yaml
--commit=false
--push=false
--disable-changelog
--disable-version-check
ARGS
    cmp "$BATS_TEST_TMPDIR/expected-arguments" "$OPENCODE2_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "OpenCode v2 Make propagates CLI failure" {
    setup_opencode2_make
    stub_opencode2_updatecli
    install_upgrade_guards "$OPENCODE2_REPO"
    OPENCODE2_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$OPENCODE2_REPO" upgrade-opencode2
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$OPENCODE2_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "native OpenCode v2 preview works without GitHub credentials and changes nothing" {
    setup_native_opencode2
    snapshot_opencode2_fixture
    run updatecli pipeline diff --config updatecli.d/opencode2.yaml --disable-changelog --disable-version-check
    assert_success
    assert_output --partial '2.6.4'
    assert_opencode2_fixture_unchanged
}

@test "native OpenCode v2 apply changes only its ARG and repeats unchanged without credentials" {
    setup_native_opencode2
    snapshot_opencode2_fixture
    local expected="$BATS_TEST_TMPDIR/opencode2-expected"
    cp -a "$OPENCODE2_BEFORE" "$expected"
    sed -i 's/^ARG OPENCODE_VERSION=2.0.0$/ARG OPENCODE_VERSION=2.6.4/' "$expected/Dockerfile.OpenCode2"
    run make --no-print-directory -s upgrade-opencode2
    assert_success
    diff -r "$expected" "$OPENCODE2_REPO"
    run make --no-print-directory -s upgrade-opencode2
    assert_success
    diff -r "$expected" "$OPENCODE2_REPO"
}

@test "native OpenCode v2 apply creates no backups when none exist" {
    setup_native_opencode2
    rm "$OPENCODE2_REPO"/*.backup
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

@test "native OpenCode v2 rejects malformed source JSON" {
    setup_native_opencode2
    printf '%s\n' '{broken' > "$OPENCODE2_RESPONSE"
    assert_native_opencode2_failure
}

@test "native OpenCode v2 rejects a missing source field" {
    setup_native_opencode2
    printf '%s\n' '{}' > "$OPENCODE2_RESPONSE"
    assert_native_opencode2_failure
}

@test "native OpenCode v2 rejects a missing source file" {
    setup_native_opencode2
    rm "$OPENCODE2_RESPONSE"
    assert_native_opencode2_failure
}

@test "native OpenCode v2 rejects a loopback transport failure" {
    setup_native_opencode2
    sed -i "s|file://$OPENCODE2_RESPONSE|http://127.0.0.1:0/opencode2-latest.json|" "$OPENCODE2_MANIFEST"
    assert_native_opencode2_failure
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

@test "OpenCode v1 Make target invokes Updatecli directly with approved arguments" {
    setup_opencode_make
    stub_opencode_updatecli
    install_upgrade_guards "$OPENCODE_REPO"
    run make --no-print-directory -s -C "$OPENCODE_REPO" upgrade-opencode
    assert_success
    test -f "$OPENCODE_UPDATECLI_ARGS"
    cat > "$BATS_TEST_TMPDIR/expected-arguments" <<'ARGS'
pipeline
apply
--config
updatecli.d/opencode.yaml
--commit=false
--push=false
--disable-changelog
--disable-version-check
ARGS
    cmp "$BATS_TEST_TMPDIR/expected-arguments" "$OPENCODE_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
}

@test "OpenCode v1 Make target propagates an Updatecli command failure" {
    setup_opencode_make
    stub_opencode_updatecli
    install_upgrade_guards "$OPENCODE_REPO"
    OPENCODE_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$OPENCODE_REPO" upgrade-opencode
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$OPENCODE_UPDATECLI_ARGS"
    test ! -s "$UPGRADE_FORBIDDEN_LOG"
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

@test "native v1 apply changes only its ARG and repeat is unchanged" {
    setup_native_opencode
    snapshot_opencode_fixture
    local expected="$BATS_TEST_TMPDIR/opencode-expected"
    cp -a "$OPENCODE_BEFORE" "$expected"
    sed -i 's/^ARG OPENCODE_VERSION=1.2.3$/ARG OPENCODE_VERSION=1.20.10/' "$expected/Dockerfile.OpenCode"
    run make --no-print-directory -s upgrade-opencode
    assert_success
    assert_npm_requested
    diff -r "$expected" "$OPENCODE_REPO"
    run make --no-print-directory -s upgrade-opencode
    assert_success
    diff -r "$expected" "$OPENCODE_REPO"
}

@test "native v1 apply creates no backups when none exist" {
    setup_native_opencode
    rm "$OPENCODE_REPO"/*.backup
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

@test "native v1 registry 404 fails" {
    setup_native_opencode
    printf '404\n' > "$NPM_STATUS"
    assert_native_opencode_failure
    assert_npm_requested
}

@test "native v1 connection failure fails" {
    setup_native_opencode
    stop_npm_fixture
    sed -i "s|$NPM_URL|http://127.0.0.1:0/|" "$OPENCODE_MANIFEST"
    assert_native_opencode_failure
    test ! -s "$NPM_REQUESTS"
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

@test "native v1 fixture listener is reaped after a failing child operation" {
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

@test "native Terraform preview leaves all fixture files unchanged" {
    setup_native_terraform
    snapshot_terraform_fixture
    run updatecli pipeline diff --config updatecli.d/terraform.yaml --disable-changelog --disable-version-check
    assert_success
    assert_terraform_fixture_unchanged
}

@test "native Terraform Make apply changes only its ARG and repeats unchanged" {
    setup_native_terraform
    snapshot_terraform_fixture
    local expected="$BATS_TEST_TMPDIR/terraform-expected"
    cp -a "$TERRAFORM_BEFORE" "$expected"
    sed -i 's/^ARG TERRAFORM_VERSION=1.2.3$/ARG TERRAFORM_VERSION=9.8.7/' "$expected/Dockerfile"
    run make --no-print-directory -s upgrade-terraform
    assert_success
    diff -r "$expected" "$TERRAFORM_REPO"
    run make --no-print-directory -s upgrade-terraform
    assert_success
    diff -r "$expected" "$TERRAFORM_REPO"
}

@test "native Terraform rejects malformed source JSON" {
    setup_native_terraform
    printf '%s\n' '{broken' > "$TERRAFORM_RESPONSE"
    assert_native_terraform_failure
}

@test "native Terraform rejects a missing source file" {
    setup_native_terraform
    rm "$TERRAFORM_RESPONSE"
    assert_native_terraform_failure
}

@test "native Terraform rejects a missing source field" {
    setup_native_terraform
    printf '%s\n' '{}' > "$TERRAFORM_RESPONSE"
    assert_native_terraform_failure
}

@test "native Terraform rejects a loopback transport failure" {
    setup_native_terraform
    sed -i "s|file://$TERRAFORM_RESPONSE|http://127.0.0.1:0/terraform-latest.json|" "$TERRAFORM_MANIFEST"
    assert_native_terraform_failure
}

@test "native Terraform rejects a missing target ARG" {
    setup_native_terraform
    sed -i '/^ARG TERRAFORM_VERSION=/d' Dockerfile
    assert_native_terraform_failure
}

@test "native Terraform rejects a missing Dockerfile" {
    setup_native_terraform
    rm Dockerfile
    assert_native_terraform_failure
}

@test "Updatecli installation and generated defaults share the ARG pin" {
    grep -Ex 'ARG UPDATECLI_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
    grep -F 'asdf plugin add updatecli https://github.com/updatecli/asdf-updatecli.git' "$REPO_ROOT/Dockerfile"
    grep -F "asdf install updatecli \$UPDATECLI_VERSION" "$REPO_ROOT/Dockerfile"
    grep -F "\"updatecli \$UPDATECLI_VERSION\"" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server keeps a target-architecture self-contained release" {
    grep -Ex 'ARG RUNNER_SERVER_VERSION=(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' "$REPO_ROOT/Dockerfile"
    grep -Fx 'ARG TARGETARCH' "$REPO_ROOT/Dockerfile"
    grep -F 'amd64) runtime_arch=x64' "$REPO_ROOT/Dockerfile"
    grep -F 'arm64) runtime_arch=arm64' "$REPO_ROOT/Dockerfile"
    grep -F 'Unsupported architecture' "$REPO_ROOT/Dockerfile"
    grep -F "runner.server-linux-\${runtime_arch}.tar.gz" "$REPO_ROOT/Dockerfile"
    grep -F 'tar -xzf /tmp/runner-server.tar.gz -C /opt/runner-server' "$REPO_ROOT/Dockerfile"
    grep -F 'ln -s /opt/runner-server/Runner.Server /usr/local/bin/Runner.Server' "$REPO_ROOT/Dockerfile"
    grep -F 'rm /tmp/runner-server.tar.gz' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server installation validates upstream release identity" {
    grep -F 'Runner.Server.deps.json' "$REPO_ROOT/Dockerfile"
    grep -F "\"Runner.Server/\" + \$version" "$REPO_ROOT/Dockerfile"
    grep -F '".NETCoreApp,Version=")' "$REPO_ROOT/Dockerfile"
    grep -F "endswith(\"/linux-\" + \$arch)" "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server build verifies essential self-contained files" {
    local file
    for file in Runner.Server.dll Runner.Server.runtimeconfig.json System.Private.CoreLib.dll libcoreclr.so libhostfxr.so libhostpolicy.so; do
        grep -E '^[[:space:]]*&& for file in .*; do \\$' "$REPO_ROOT/Dockerfile" | grep -Fw "$file"
    done
    grep -F "test -f \"/opt/runner-server/\$file\" || exit 1" "$REPO_ROOT/Dockerfile"
    grep -F '(.runtime // {}) + (.native // {})' "$REPO_ROOT/Dockerfile"
    grep -F "test -f \"/opt/runner-server/\${asset##*/}\"" "$REPO_ROOT/Dockerfile"
    grep -F 'System.Private.CoreLib.dll' "$REPO_ROOT/Dockerfile"
    grep -F 'appsettings.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot' "$REPO_ROOT/Dockerfile"
    grep -F 'asset-manifest.json' "$REPO_ROOT/Dockerfile"
    grep -F 'wwwroot/index.html' "$REPO_ROOT/Dockerfile"
    grep -F '.resources' "$REPO_ROOT/Dockerfile"
    grep -F 'Runner.Server.dll")' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server jq expression is a valid Dockerfile continuation" {
    awk '/as \$entries \|/ || /\(\$entries \| length\)/ || /\$entries\[0\]\.value\.type/ {
        count++; if ($0 !~ /\\[[:space:]]*$/) exit 1
    } END { if (count != 3) exit 1 }' "$REPO_ROOT/Dockerfile"
}

@test "Runner.Server native prerequisites preserve existing image variants" {
    local dependency variant
    for dependency in ca-certificates libc6 libgcc-s1 libgssapi-krb5-2 libicu74 libssl3t64 libstdc++6 tzdata zlib1g; do
        awk -v name="$dependency" '$1 == name { found = 1 } END { exit !found }' "$REPO_ROOT/Dockerfile"
    done
    grep -F 'DEBIAN_FRONTEND=noninteractive apt-get install' "$REPO_ROOT/Dockerfile"
    for variant in Dockerfile.OpenCode Dockerfile.OpenCode2; do
        grep -Fx 'FROM ghcr.io/cwimmer/devcontainer:latest' "$REPO_ROOT/$variant"
    done
}

@test "Updatecli runtime check preserves installed asdf data and normal defaults" {
    local runtime="$REPO_ROOT/tests/runtime/test-base-runtime.bats"
    grep -F "temp=\"\$(mktemp -d)\"" "$runtime"
    grep -F "ln -s /usr/local/share/asdf-tool-versions \"\$temp/.tool-versions\"" "$runtime"
    grep -F "cd \"\$temp\"" "$runtime"
    grep -F "run env -u ASDF_UPDATECLI_VERSION HOME=\"\$temp\" ASDF_DATA_DIR=/root/.asdf updatecli version --disable-version-check" "$runtime"
    grep -F "test \"\$actual\" = \"\$expected\"" "$runtime"
}

@test "README identifies Updatecli and Runner.Server installation and startup" {
    grep -Fx '| updatecli | asdf |' "$REPO_ROOT/README.md"
    grep -Fx '| Runner.Server | upstream release |' "$REPO_ROOT/README.md"
    grep -Fx 'Runner.Server is installed but is not started automatically.' "$REPO_ROOT/README.md"
}

@test "make upgrade-nodejs target is available" {
    run make -s -n -C "$REPO_ROOT" upgrade-nodejs
    assert_success
}

@test "make upgrade-opencode target is available" {
    run make -s -n -C "$REPO_ROOT" upgrade-opencode
    assert_success
}

@test "individual Make upgrade targets route to the intended OpenCode lane" {
    run make -s -n -C "$REPO_ROOT" upgrade-opencode2
    assert_success
    assert_output --partial 'updatecli pipeline apply --config updatecli.d/opencode2.yaml'

    run make -s -n -C "$REPO_ROOT" upgrade-opencode
    assert_success
    assert_output --partial 'updatecli pipeline apply --config updatecli.d/opencode.yaml'
    refute_output --partial '--tool opencode2'
}

@test "image trace rejects invalid JSONL and incorrect calls" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" record
    : > "$expected"
    assert_image_trace "$expected"

    image_call run -v '/copied repo:/repo' 'repo:latest' > "$expected"
    cp -- "$expected" "$IMAGE_LOG"
    assert_image_trace "$expected"

    for record in '' 'not-json' '{}' '[]' '[""]' '["run",1]' \
        '["run"] ["run"]' $'["run",\n"repo:latest"]' $'\357\273\277["run"]'; do
        cat -- "$expected" > "$IMAGE_LOG"
        printf '%s\n' "$record" >> "$IMAGE_LOG"
        run assert_image_trace "$expected"
        assert_failure
        assert_output --partial 'record 2'
    done
    cat -- "$expected" > "$IMAGE_LOG"
    printf '["\377"]\n' >> "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'UTF-8'

    image_call run -v /copied repo:/repo 'repo:latest' > "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'image traces differ'

    cp -- "$expected" "$IMAGE_LOG"
    image_call unknown >> "$IMAGE_LOG"
    run assert_image_trace "$expected"
    assert_failure
    assert_output --partial 'image traces differ'

    image_call buildx build --tag 'repo:latest' --platform linux/amd64 . > "$expected"
    for record in '["buildx","build","--tag"]' \
        '["buildx","build","--tag","repo:latest","--platform"]'; do
        printf '%s\n' "$record" > "$IMAGE_LOG"
        run assert_image_trace "$expected"
        assert_failure
        assert_output --partial 'image traces differ'
    done
}

@test "image Docker recorder rejects incomplete inspect calls" {
    setup_image_build
    run "$IMAGE_BIN/docker" image inspect --format
    assert_failure 1
    [[ "$(wc -l < "$IMAGE_LOG")" -eq 1 ]]
    jq -e -s '. == [["image","inspect","--format"]]' "$IMAGE_LOG"
}

@test "image Docker recorder rejects a lossy argument record before dispatch" {
    setup_image_build
    run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" \
        image inspect --format '{{.Id}}' $'example/opencode-v2:\377'
    assert_failure 1
    refute_output --partial "$TRACE_IMAGE_ID"
    [[ ! -s "$IMAGE_LOG" ]]
}

@test "image Docker stub records the runtime suite and rejects decoys" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl"
    local image=ghcr.io/cwimmer/devcontainer:latest runner=/repo/tests/run-image-tests.sh
    local scenario bats_pin
    bats_pin=$(sed -n 's/^ARG BATS_VERSION=//p' "$IMAGE_REPO/Dockerfile")
    local -a prefix=(run --rm -e "ASDF_BATS_VERSION=$bats_pin" -v "$IMAGE_REPO:/repo" -w /repo/tests "$image")
    local -a arguments

    for scenario in success injected environment mount trailing unsupported extra-option; do
        : > "$IMAGE_LOG"
        case "$scenario" in
            success|injected) arguments=("${prefix[@]}" bash "$runner") ;;
            environment) arguments=(run --rm -e "TEST=$runner" "$image" not-a-command) ;;
            mount) arguments=(run --rm -v "$runner:/data" "$image" not-a-command) ;;
            trailing) arguments=("${prefix[@]}" bash "$runner" unexpected.bats) ;;
            unsupported) arguments=("${prefix[@]}" bash /repo/tests/run-bats.sh) ;;
            extra-option) arguments=(run --rm --pull=never "${prefix[@]:2}" bash "$runner") ;;
        esac
        case "$scenario" in
            success)
                run "$IMAGE_BIN/docker" "${arguments[@]}"
                assert_success
                ;;
            injected|extra-option)
                run env IMAGE_BATS_STATUS=17 "$IMAGE_BIN/docker" "${arguments[@]}"
                if [[ "$scenario" == injected ]]; then assert_failure 17; else assert_failure 1; fi
                ;;
            *)
                run "$IMAGE_BIN/docker" "${arguments[@]}"
                assert_failure 1
                ;;
        esac
        image_call "${arguments[@]}" > "$expected"
        assert_image_trace "$expected"
    done
}

@test "image Docker recorder preserves malformed arguments and requires a writable log" {
    setup_image_build
    local scenario expected
    local wrong_id=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    local -a arguments
    for scenario in no-arguments empty-reference incomplete-build quoted-argument wrong-id; do
        : > "$IMAGE_LOG"
        case "$scenario" in
            no-arguments)
                arguments=()
                expected='[[]]'
                ;;
            empty-reference)
                arguments=(image inspect --format '{{.Id}}' '')
                expected='[["image","inspect","--format","{{.Id}}",""]]'
                ;;
            incomplete-build)
                arguments=(buildx build --tag)
                expected='[["buildx","build","--tag"]]'
                ;;
            quoted-argument)
                arguments=(rmi --unexpected $'space "quote"\nnext')
                expected='[["rmi","--unexpected","space \"quote\"\nnext"]]'
                ;;
            wrong-id)
                arguments=(run --rm --pull=never "$wrong_id" opencode --version)
                expected="[[\"run\",\"--rm\",\"--pull=never\",\"$wrong_id\",\"opencode\",\"--version\"]]"
                ;;
        esac
        run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" "${arguments[@]}"
        assert_failure 1
        [[ "$(wc -l < "$IMAGE_LOG")" -eq 1 ]]
        jq -e -s --argjson expected "$expected" '. == $expected' "$IMAGE_LOG"
    done

    : > "$IMAGE_LOG"
    local saved_log="$BATS_TEST_TMPDIR/inspect-success.jsonl"
    local -a inspect_args=(image inspect --format '{{.Id}}' example/opencode-v2:logging)
    run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" "${inspect_args[@]}"
    assert_success
    assert_output "$TRACE_IMAGE_ID"
    cp -- "$IMAGE_LOG" "$saved_log"

    run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_LOG="$IMAGE_REPO" "$IMAGE_BIN/docker" "${inspect_args[@]}"
    assert_failure
    refute_output --partial "$TRACE_IMAGE_ID"
    cmp -- "$saved_log" "$IMAGE_LOG"
}

@test "image traces cover all six Make targets" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" arch platform target
    for arch in x86_64 arm64 aarch64; do
        platform=linux/arm64
        [[ "$arch" != x86_64 ]] || platform=linux/amd64
        for target in test test_native test_opencode test_native_opencode test_opencode2 test_native_opencode2; do
            echo "# image target: $target, HOST_ARCH=$arch" >&3
            run run_image_make "HOST_ARCH=$arch" "$target"
            assert_success
            expected_make_image_calls "$target" "$platform" > "$expected"
            assert_image_trace "$expected"
        done
    done
}

@test "image trace selects the detected host platform" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" platform other_arch
    case "$(uname -m)" in
        aarch64|arm64) platform=linux/arm64; other_arch=x86_64 ;;
        *) platform=linux/amd64; other_arch=arm64 ;;
    esac
    # A caller's GNU Make flags must not override the fixture's detection.
    GNUMAKEFLAGS="HOST_ARCH=$other_arch" run run_image_make test_native_opencode2
    assert_success
    expected_make_image_calls test_native_opencode2 "$platform" > "$expected"
    assert_image_trace "$expected"
}

run_image_make() {
    : > "$IMAGE_LOG" || return
    env -u MAKEFLAGS -u GNUMAKEFLAGS -u MFLAGS -u MAKELEVEL -u MAKEOVERRIDES -u MAKEFILES \
        -u HOST_ARCH -u NATIVE_PLATFORM IMAGE_ID="$TRACE_IMAGE_ID" \
        make -s -C "$IMAGE_REPO" "$@"
}

assert_image_prefix() {
    local expected=$1 count=$2 prefix_file="$BATS_TEST_TMPDIR/expected-prefix.jsonl"
    head -n "$count" -- "$expected" > "$prefix_file" || return
    assert_image_trace "$prefix_file"
}

@test "image traces stop at the failing Make call" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" target count stage diagnostic
    for target in test test_native test_opencode test_native_opencode test_opencode2 test_native_opencode2; do
        echo "# failed runtime suite: $target" >&3
        IMAGE_BATS_STATUS=17 run run_image_make HOST_ARCH=x86_64 "$target"
        assert_failure
        assert_output --partial 'Error 17'
        expected_make_image_calls "$target" linux/amd64 > "$expected"
        count=9
        [[ "$target" != test_native* ]] || count=8
        assert_image_prefix "$expected" "$count"
    done

    while read -r target stage count; do
        echo "# failed build: $target, $stage" >&3
        IMAGE_FAIL="$stage" run run_image_make HOST_ARCH=x86_64 "$target"
        assert_failure
        assert_output --partial "stubbed $stage failure"
        expected_make_image_calls "$target" linux/amd64 > "$expected"
        assert_image_prefix "$expected" "$count"
    done <<'CASES'
test_opencode2 base-build 4
test_native_opencode2 base-build 4
test_opencode2 v2-multi-build 10
test_opencode2 v2-native-build 11
test_native_opencode2 v2-native-build 9
test_opencode v1-build 10
test_native_opencode v1-build 9
CASES

    expected_make_image_calls test_native_opencode2 linux/amd64 > "$expected"
    for stage in missing-image version mismatch; do
        echo "# failed Make verifier: $stage" >&3
        case "$stage" in
            missing-image)
                IMAGE_FAIL=missing-image run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=10 diagnostic='failed to inspect local image'
                ;;
            version)
                IMAGE_FAIL=version run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=12 diagnostic='version check failed'
                ;;
            mismatch)
                IMAGE_VERSION_OUTPUT=0.0.0 run run_image_make HOST_ARCH=x86_64 test_native_opencode2
                count=12 diagnostic='version mismatch'
                ;;
        esac
        assert_failure
        assert_output --partial "$diagnostic"
        assert_image_prefix "$expected" "$count"
    done
}

@test "image verifier uses the inspected ID and the checkout pin outside its directory" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin version
    local image_ref=example/opencode-v2:spaced script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")
    expected_v2_verifier_calls "$image_ref" "$TRACE_IMAGE_ID" > "$expected"
    cd -- "$BATS_TEST_TMPDIR"
    for version in "$pin" "v$pin"; do
        : > "$IMAGE_LOG"
        run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_VERSION_OUTPUT="$version" sh "$script" "$image_ref"
        assert_success
        assert_output --partial "OpenCode v2 image verified: $pin"
        assert_image_trace "$expected"
    done

    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=2.8.14/' "$IMAGE_REPO/Dockerfile.OpenCode2"
    : > "$IMAGE_LOG"
    run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_VERSION_OUTPUT='OpenCode v2.8.14' sh "$script" "$image_ref"
    assert_success
    assert_output --partial 'OpenCode v2 image verified: 2.8.14'
    assert_image_trace "$expected"
}

@test "image verifier rejects invalid input before touching Docker" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin_case pin diagnostic arguments
    local image_ref=example/opencode-v2:failure script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    local dockerfile="$IMAGE_REPO/Dockerfile.OpenCode2"
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$dockerfile")
    : > "$expected"

    for arguments in missing empty extra; do
        case "$arguments" in
            missing) run sh "$script" ;;
            empty) run sh "$script" '' ;;
            extra) run sh "$script" "$image_ref" extra ;;
        esac
        assert_failure 2
        assert_output --partial 'Usage:'
        assert_image_trace "$expected"
    done

    for pin_case in missing-file absent empty duplicate; do
        diagnostic='expected exactly one non-empty OPENCODE_VERSION pin'
        case "$pin_case" in
            missing-file) rm -- "$dockerfile"; diagnostic='Dockerfile not found' ;;
            absent) sed -i '/^ARG OPENCODE_VERSION=/d' "$dockerfile" ;;
            empty) sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=/' "$dockerfile" ;;
            duplicate) printf '\nARG OPENCODE_VERSION=%s\n' "$pin" >> "$dockerfile" ;;
        esac
        run sh "$script" "$image_ref"
        assert_failure 1
        assert_output --partial "$diagnostic"
        assert_image_trace "$expected"
        cp -- "$REPO_ROOT/Dockerfile.OpenCode2" "$dockerfile"
    done
}

@test "image verifier stops at the failing Docker or version check" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" pin stage count diagnostic
    local image_ref=example/opencode-v2:failure script="$IMAGE_REPO/scripts/verify-opencode2.sh"
    local -a settings
    pin=$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")
    expected_v2_verifier_calls "$image_ref" "$TRACE_IMAGE_ID" > "$expected"

    for stage in missing-image invalid-id metadata version empty-output mismatch; do
        : > "$IMAGE_LOG"
        case "$stage" in
            missing-image) settings=(IMAGE_FAIL=missing-image); count=1 diagnostic='failed to inspect local image' ;;
            invalid-id) settings=(IMAGE_ID=); count=1 diagnostic='invalid or empty image ID' ;;
            metadata) settings=(IMAGE_FAIL=metadata); count=2 diagnostic='metadata check failed' ;;
            version) settings=(IMAGE_VERSION_STATUS=9 "IMAGE_VERSION_OUTPUT=$pin"); count=3 diagnostic='version check failed' ;;
            empty-output) settings=(IMAGE_VERSION_OUTPUT=); count=3 diagnostic='version output was empty' ;;
            mismatch) settings=(IMAGE_VERSION_OUTPUT=0.0.0); count=3 diagnostic="version mismatch: expected $pin, actual 0.0.0" ;;
        esac
        run env IMAGE_ID="$TRACE_IMAGE_ID" "${settings[@]}" sh "$script" "$image_ref"
        assert_failure 1
        assert_output --partial "$diagnostic"
        assert_image_prefix "$expected" "$count"
    done
}

@test "image builder falls back to creation and stops if creation fails" {
    setup_image_build
    local normal="$BATS_TEST_TMPDIR/normal.jsonl" fallback="$BATS_TEST_TMPDIR/fallback.jsonl"
    expected_make_image_calls test_native_opencode2 linux/amd64 > "$normal"
    {
        head -n 1 -- "$normal"
        image_call buildx create --name builder
        tail -n +2 -- "$normal"
    } > "$fallback"

    IMAGE_FAIL=builder-inspect run run_image_make HOST_ARCH=x86_64 test_native_opencode2
    assert_success
    assert_output --partial 'stubbed builder inspection failure'
    assert_image_trace "$fallback"

    IMAGE_FAIL=builder-create run run_image_make HOST_ARCH=x86_64 test_native_opencode2
    assert_failure
    assert_output --partial 'stubbed builder creation failure'
    assert_image_prefix "$fallback" 2
}

@test "image cleanup continues after failed removals" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl" failure diagnostic
    {
        image_call buildx rm builder
        image_call rmi ghcr.io/cwimmer/devcontainer:latest
        image_call rmi ghcr.io/cwimmer/devcontainer:opencode
        image_call rmi ghcr.io/cwimmer/devcontainer:opencode2
    } > "$expected"
    for failure in remove-builder remove; do
        diagnostic='stubbed image removal failure'
        [[ "$failure" != remove-builder ]] || diagnostic='stubbed builder removal failure'
        IMAGE_FAIL="$failure" run run_image_make clean
        assert_success
        assert_output --partial "$diagnostic"
        assert_image_trace "$expected"
    done
}
