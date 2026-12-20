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

@test "GitHub Latest batch Make uses exact direct CLI arguments" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# direct route: $tool" >&3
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
    done < <(github_latest_make_cases)
}

@test "GitHub Latest batch Make propagates CLI failures" {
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
    done < <(github_latest_make_cases)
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
    for failed_tool in terraform gh opencode2; do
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
    refute_output --regexp 'test_source|test_all|setup_tests|pre-commit|docker |scripts/update-versions.sh'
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

@test "Runner.Server runtime check compares the checkout pin and bounds startup" {
    grep -F 'ARG RUNNER_SERVER_VERSION=' "$REPO_ROOT/tests/runtime/test-base-runtime.bats"
    grep -F 'runner_server_runtime.py' "$REPO_ROOT/tests/runtime/test-base-runtime.bats"
}

@test "README identifies Updatecli and Runner.Server installation and startup" {
    grep -Fx '| updatecli | asdf |' "$REPO_ROOT/README.md"
    grep -Fx '| Runner.Server | upstream release |' "$REPO_ROOT/README.md"
    grep -Fx 'Runner.Server is installed but is not started automatically.' "$REPO_ROOT/README.md"
}

@test "make test_opencode target is available" {
    run make -s -n -C "$REPO_ROOT" test_opencode
    assert_success
}

@test "make test_native_opencode target is available" {
    run make -s -n -C "$REPO_ROOT" test_native_opencode
    assert_success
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

@test "Makefile runs opencode --version in container" {
    run grep -Fq -- "docker run --rm \$(CONTAINER_NAME):\$(OPENCODE_TAG) opencode --version" "$REPO_ROOT/Makefile"
    assert_success
}

@test "clean target removes OpenCode image" {
    run grep -Fq -- "docker rmi \$(CONTAINER_NAME):\$(OPENCODE_TAG)" "$REPO_ROOT/Makefile"
    assert_success
}

@test "image-build workflow tags the opencode image" {
    run grep -Fq -- 'ghcr.io/cwimmer/devcontainer:opencode' "$REPO_ROOT/.github/workflows/image-build.yaml"
    assert_success
}

@test "workflow verifies v2 before conditional multiarch publication" {
    run python3 "$REPO_ROOT/tests/test_helper/workflow_assertions.py" "$REPO_ROOT/.github/workflows/image-build.yaml" v2
    assert_success
}

@test "workflow preserves base v1 and failure gates" {
    run python3 "$REPO_ROOT/tests/test_helper/workflow_assertions.py" "$REPO_ROOT/.github/workflows/image-build.yaml" existing
    assert_success
}

@test "v2 verifier reads the Dockerfile pin and uses a local ID" {
    setup_image_build
    local image_ref=example/opencode-v2:test
    local image_id=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
    local pin
    pin="$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")"

    IMAGE_ID="$image_id" IMAGE_VERSION_OUTPUT="$pin" \
        run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_success
    assert_output --partial "$pin"
    assert_image_calls "[[\"image\",\"inspect\",\"--format\",\"{{.Id}}\",\"$image_ref\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"cat\",\"/usr/local/share/asdf-tool-versions\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"opencode\",\"--version\"]]"

    : > "$IMAGE_LOG"
    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=2.8.14/' "$IMAGE_REPO/Dockerfile.OpenCode2"
    IMAGE_ID="$image_id" IMAGE_VERSION_OUTPUT="OpenCode v2.8.14" \
        run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_success
    assert_output --partial '2.8.14'
    assert_image_calls "[[\"image\",\"inspect\",\"--format\",\"{{.Id}}\",\"$image_ref\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"cat\",\"/usr/local/share/asdf-tool-versions\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"opencode\",\"--version\"]]"
}

@test "v2 verifier works outside the repository with spaced paths" {
    setup_image_build
    local image_ref=example/opencode-v2:spaced
    local image_id=sha256:fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210
    local pin
    pin="$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")"

    cd "$BATS_TEST_TMPDIR"
    IMAGE_ID="$image_id" IMAGE_VERSION_OUTPUT="v$pin" \
        run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_success
    assert_output --partial "$pin"
    assert_image_calls "[[\"image\",\"inspect\",\"--format\",\"{{.Id}}\",\"$image_ref\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"cat\",\"/usr/local/share/asdf-tool-versions\"],[\"run\",\"--rm\",\"--pull=never\",\"$image_id\",\"opencode\",\"--version\"]]"
}

@test "v2 verifier rejects invalid pins and runtime failures" {
    setup_image_build
    local image_ref=example/opencode-v2:failure
    local pin
    pin="$(sed -n 's/^ARG OPENCODE_VERSION=//p' "$IMAGE_REPO/Dockerfile.OpenCode2")"

    rm "$IMAGE_REPO/Dockerfile.OpenCode2"
    run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_failure
    assert_no_image_calls

    cp "$REPO_ROOT/Dockerfile.OpenCode2" "$IMAGE_REPO/Dockerfile.OpenCode2"
    for pin_case in absent empty duplicate; do
        case "$pin_case" in
            absent) sed -i '/^ARG OPENCODE_VERSION=/d' "$IMAGE_REPO/Dockerfile.OpenCode2" ;;
            empty) sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=/' "$IMAGE_REPO/Dockerfile.OpenCode2" ;;
            duplicate) printf '\nARG OPENCODE_VERSION=%s\n' "$pin" >> "$IMAGE_REPO/Dockerfile.OpenCode2" ;;
        esac
        : > "$IMAGE_LOG"
        run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
        assert_failure
        assert_no_image_calls
        cp "$REPO_ROOT/Dockerfile.OpenCode2" "$IMAGE_REPO/Dockerfile.OpenCode2"
    done

    run sh "$IMAGE_REPO/scripts/verify-opencode2.sh"
    assert_failure
    assert_output --partial 'Usage:'
    run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref" extra
    assert_failure
    assert_output --partial 'Usage:'

    for failure in missing-image metadata version; do
        : > "$IMAGE_LOG"
        if [[ "$failure" == version ]]; then
            IMAGE_FAIL=version IMAGE_VERSION_OUTPUT="$pin" \
                run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
        else
            IMAGE_FAIL="$failure" run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
        fi
        assert_failure
        assert_runtime_failure_stops_at_expected_stage "$failure"
    done

    : > "$IMAGE_LOG"
    IMAGE_ID='' run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_failure
    assert_output --partial 'image ID'
    : > "$IMAGE_LOG"
    IMAGE_VERSION_OUTPUT="$pin" IMAGE_VERSION_STATUS=9 \
        run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_failure
    : > "$IMAGE_LOG"
    IMAGE_VERSION_OUTPUT='' run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_failure
    : > "$IMAGE_LOG"
    IMAGE_VERSION_OUTPUT=0.0.0 run sh "$IMAGE_REPO/scripts/verify-opencode2.sh" "$image_ref"
    assert_failure
    assert_output --partial "expected $pin"
    assert_output --partial 'actual 0.0.0'
}

@test "image targets select their Dockerfiles tags and native platforms" {
    setup_image_build
    local arch target expected
    for arch in x86_64 arm64 aarch64; do
        if [[ "$arch" == x86_64 ]]; then
            expected=linux/amd64
        else
            expected=linux/arm64
        fi
        for target in test test_native test_opencode test_native_opencode test_opencode2 test_native_opencode2; do
            : > "$IMAGE_LOG"
            run make -s -C "$IMAGE_REPO" "HOST_ARCH=$arch" "$target"
            assert_success
            case "$target" in
                test)
                    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"linux/amd64,linux/arm64\",false,false],[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"$expected\",true,false]]"
                    ;;
                test_native)
                    assert_image_builds '[["Dockerfile","ghcr.io/cwimmer/devcontainer:latest","",true,false]]'
                    ;;
                test_opencode)
                    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"linux/amd64,linux/arm64\",false,false],[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"$expected\",true,false],[\"Dockerfile.OpenCode\",\"ghcr.io/cwimmer/devcontainer:opencode\",\"linux/amd64,linux/arm64\",false,false],[\"Dockerfile.OpenCode\",\"ghcr.io/cwimmer/devcontainer:opencode\",\"$expected\",true,false]]"
                    ;;
                test_native_opencode)
                    assert_image_builds '[["Dockerfile","ghcr.io/cwimmer/devcontainer:latest","",true,false],["Dockerfile.OpenCode","ghcr.io/cwimmer/devcontainer:opencode","",true,false]]'
                    ;;
                test_opencode2)
                    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"linux/amd64,linux/arm64\",false,false],[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"$expected\",true,false],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"linux/amd64,linux/arm64\",false,true],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"$expected\",true,true]]"
                    ;;
                test_native_opencode2)
                    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"\",true,false],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"$expected\",true,true]]"
                    ;;
            esac
        done
    done
}

@test "all Make test targets stop after a failed BATS suite" {
    setup_image_build
    local target
    for target in test test_native test_opencode test_native_opencode test_opencode2 test_native_opencode2; do
        : > "$IMAGE_LOG"
        run env IMAGE_BATS_STATUS=17 make -s -C "$IMAGE_REPO" "$target"
        assert_failure
        assert_suite_failure_stops_followup_builds
    done
}

@test "v2 multi target builds both platforms before loading native" {
    setup_image_build
    local native=linux/amd64
    [[ "$(uname -m)" == arm64 || "$(uname -m)" == aarch64 ]] && native=linux/arm64
    run make -s -C "$IMAGE_REPO" test_opencode2
    assert_success
    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"linux/amd64,linux/arm64\",false,false],[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"$native\",true,false],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"linux/amd64,linux/arm64\",false,true],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"$native\",true,true]]"
    assert_image_commands '[["image","inspect","--format","{{.Id}}","ghcr.io/cwimmer/devcontainer:opencode2"],["run","--rm","--pull=never","sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","cat","/usr/local/share/asdf-tool-versions"],["run","--rm","--pull=never","sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","opencode","--version"]]'
    assert_v2_builds_precede_verification
}

@test "v2 native target builds only native" {
    setup_image_build
    local native=linux/amd64
    [[ "$(uname -m)" == arm64 || "$(uname -m)" == aarch64 ]] && native=linux/arm64
    run make -s -C "$IMAGE_REPO" test_native_opencode2
    assert_success
    assert_image_builds "[[\"Dockerfile\",\"ghcr.io/cwimmer/devcontainer:latest\",\"\",true,false],[\"Dockerfile.OpenCode2\",\"ghcr.io/cwimmer/devcontainer:opencode2\",\"$native\",true,true]]"
    assert_image_commands '[["image","inspect","--format","{{.Id}}","ghcr.io/cwimmer/devcontainer:opencode2"],["run","--rm","--pull=never","sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","cat","/usr/local/share/asdf-tool-versions"],["run","--rm","--pull=never","sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","opencode","--version"]]'
    assert_v2_builds_precede_verification
}

@test "v2 Make targets propagate failures instead of checking stale images" {
    setup_image_build
    local target failure
    for target in test_opencode2 test_native_opencode2; do
        for failure in base-build v2-native-build; do
            : > "$IMAGE_LOG"
            run env IMAGE_FAIL="$failure" IMAGE_ID=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
                IMAGE_VERSION_OUTPUT=2.10.0 make -s -C "$IMAGE_REPO" "$target"
            assert_failure
            case "$failure" in
                base-build) assert_build_failure_stops_verification base-build ;;
                v2-native-build) assert_build_failure_stops_verification v2-native-build ;;
            esac
        done
        if [[ "$target" == test_opencode2 ]]; then
            : > "$IMAGE_LOG"
            run env IMAGE_FAIL=v2-multi-build IMAGE_ID=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
                IMAGE_VERSION_OUTPUT=2.10.0 make -s -C "$IMAGE_REPO" "$target"
            assert_failure
            assert_build_failure_stops_verification v2-multi-build
        fi
    done

    for failure in missing-image version mismatch; do
        : > "$IMAGE_LOG"
        case "$failure" in
            missing-image) run env IMAGE_FAIL=missing-image make -s -C "$IMAGE_REPO" test_native_opencode2 ;;
            version) run env IMAGE_FAIL=version IMAGE_VERSION_OUTPUT=2.10.0 make -s -C "$IMAGE_REPO" test_native_opencode2 ;;
            mismatch) run env IMAGE_VERSION_OUTPUT=0.0.0 make -s -C "$IMAGE_REPO" test_native_opencode2 ;;
        esac
        assert_failure
        assert_runtime_failure_stops_at_expected_stage "$failure"
    done
}

@test "builder fallback preserves failure propagation" {
    setup_image_build
    run env IMAGE_FAIL=builder-inspect make -s -C "$IMAGE_REPO" test_native_opencode2
    assert_success
    assert_builder_fallback_behavior builder-inspect

    : > "$IMAGE_LOG"
    run env IMAGE_FAIL=builder-create make -s -C "$IMAGE_REPO" test_native_opencode2
    assert_failure
    assert_builder_fallback_behavior builder-create
}

@test "clean attempts all three images despite removal failure" {
    setup_image_build
    run env IMAGE_FAIL=remove make -s -k -C "$IMAGE_REPO" clean
    assert_success
    assert_cleanup_attempts_all_removals
}

image_call() {
    # shellcheck disable=SC2016 # jq receives the arguments after --.
    jq -cn --args '$ARGS.positional' -- "$@"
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
        '["run"] ["run"]' $'["run",\n"repo:latest"]'; do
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

@test "image Docker stub records the runtime suite and rejects decoys" {
    setup_image_build
    local expected="$BATS_TEST_TMPDIR/expected.jsonl"
    local image=ghcr.io/cwimmer/devcontainer:latest runner=/repo/tests/run-image-tests.sh
    local scenario
    local -a prefix=(run --rm -e ASDF_BATS_VERSION=1.14.0 -v '/copied repo:/repo' -w /repo/tests "$image")
    local -a arguments

    for scenario in success injected environment mount trailing unsupported; do
        : > "$IMAGE_LOG"
        case "$scenario" in
            success|injected) arguments=("${prefix[@]}" bash "$runner") ;;
            environment) arguments=(run --rm -e "TEST=$runner" "$image" not-a-command) ;;
            mount) arguments=(run --rm -v "$runner:/data" "$image" not-a-command) ;;
            trailing) arguments=("${prefix[@]}" bash "$runner" unexpected.bats) ;;
            unsupported) arguments=("${prefix[@]}" bash /repo/tests/run-bats.sh) ;;
        esac
        if [[ "$scenario" == injected ]]; then
            run env IMAGE_BATS_STATUS=17 docker "${arguments[@]}"
            assert_failure 17
        else
            run docker "${arguments[@]}"
            if [[ "$scenario" == success ]]; then assert_success; else assert_failure 1; fi
        fi
        image_call "${arguments[@]}" > "$expected"
        assert_image_trace "$expected"
    done
}
