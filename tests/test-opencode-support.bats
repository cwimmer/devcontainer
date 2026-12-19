#!/usr/bin/env bats

load 'test_helper/common'
load 'test_helper/updater'
load 'test_helper/image-build'
load 'test_helper/data-copy.bash'
load 'test_helper/terraform-updatecli'
load 'test_helper/opencode-updatecli'
load 'test_helper/opencode2-updatecli'
load 'test_helper/github-latest-updatecli'
load 'test_helper/final-individual-updatecli'
load_bats_helpers

setup() {
    setup_updater
    setup_data_copy
}

teardown() {
    stop_npm_fixture
    stop_final_release_fixture
}

@test "GitHub Latest batch Make uses exact direct CLI arguments" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# direct route: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -e "$GITHUB_LATEST_FALLBACK"
        run make -sn -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        refute_output --regexp 'test_source|test_all|setup_tests|pre-commit|docker '
    done < <(github_latest_make_cases)
}

@test "GitHub Latest batch Make propagates CLI failures" {
    local tool repository arg
    while IFS='|' read -r tool repository arg; do
        echo "# failed CLI: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        GITHUB_LATEST_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'Error 29'
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -e "$GITHUB_LATEST_FALLBACK"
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
}

@test "Terraform Make target propagates an Updatecli command failure" {
    setup_terraform_make
    stub_terraform_updatecli
    TERRAFORM_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$TERRAFORM_REPO" upgrade-terraform
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$TERRAFORM_UPDATECLI_ARGS"
}

@test "final individual Make uses exact direct CLI arguments" {
    local tool _url _file _arg _old _expected
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        echo "# final direct route: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" \
            --commit=false --push=false --disable-changelog --disable-version-check \
            > "$BATS_TEST_TMPDIR/expected-arguments"
        cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
        test ! -e "$GITHUB_LATEST_FALLBACK"
        run make -sn -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_success
        refute_output --regexp 'test_source|test_all|setup_tests|pre-commit|docker '
    done < <(final_individual_cases)
}

@test "final individual Make propagates CLI failures" {
    local tool _url _file _arg _old _expected
    while IFS='|' read -r tool _url _file _arg _old _expected; do
        echo "# final failed CLI: $tool" >&3
        setup_github_latest_make "$tool"
        stub_github_latest_updatecli
        GITHUB_LATEST_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$tool"
        assert_failure
        assert_output --partial 'Error 29'
        test ! -e "$GITHUB_LATEST_FALLBACK"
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

@test "aggregate Make upgrade keeps the Bash updater" {
    run make -sn -C "$REPO_ROOT" upgrade
    assert_success
    assert_output --partial 'bash scripts/update-versions.sh --all'
    refute_output --partial 'updatecli pipeline'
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
}

@test "OpenCode v2 Make propagates CLI failure" {
    setup_opencode2_make
    stub_opencode2_updatecli
    OPENCODE2_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$OPENCODE2_REPO" upgrade-opencode2
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$OPENCODE2_UPDATECLI_ARGS"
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
}

@test "OpenCode v1 Make target propagates an Updatecli command failure" {
    setup_opencode_make
    stub_opencode_updatecli
    OPENCODE_UPDATECLI_STATUS=29 run make --no-print-directory -s -C "$OPENCODE_REPO" upgrade-opencode
    assert_failure
    assert_output --partial 'Error 29'
    test -f "$OPENCODE_UPDATECLI_ARGS"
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
    # setup_updater stubs curl; use socat to check the real loopback socket.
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

@test "new release discovery rejects NUL bytes in transport response" {
    local tool
    for tool in updatecli runner-server; do
        printf '{"tag_\000name":"v1.2.3","draft":false,"prerelease":false}' > "$UPDATER_RESPONSES/$tool"
        snapshot_updater
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
        assert_failure
        assert_updater_unchanged
    done
}

@test "new release tags reject a trailing newline without touching files" {
    local tool mode
    for tool in updatecli runner-server; do
        printf '%s\n' '{"tag_name":"v1.2.3\n","draft":false,"prerelease":false}' > "$UPDATER_RESPONSES/$tool"
        for mode in normal check-only; do
            rm -rf "$BATS_TEST_TMPDIR/before"
            snapshot_updater
            if [[ "$mode" == normal ]]; then
                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
            else
                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --check-only
            fi
            assert_failure
            assert_updater_unchanged
        done
    done
}

@test "new release discovery rejects multiple JSON values" {
    local tool
    for tool in updatecli runner-server; do
        printf '%s\n' 'null' '{"tag_name":"v1.2.3","draft":false,"prerelease":false}' > "$UPDATER_RESPONSES/$tool"
        snapshot_updater
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
        assert_failure
        assert_updater_unchanged
    done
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

@test "data preparation help and malformed arguments are handled before Docker" {
    run "$DATA_COPY_SCRIPT" --help
    assert_success
    assert_output --partial 'POSIX shell'
    assert_output --partial 'Docker CLI'
    assert_output --partial 'cp -a'
    assert_output --partial 'mkdir, ln, rm, mktemp'
    assert_output --partial 'writable /tmp'
    assert_output --partial 'other-repo-v1 other-repo-v2 local-helper:fixture'
    assert_output --partial 'Migration has not run'
    assert_output --partial 'all other writers'
    assert_output --partial 'cannot atomically combine'
    assert_output --partial 'DOCKER_CONTEXT'
    assert_output --partial 'DOCKER_HOST (overrides the selected context endpoint)'
    assert_data_copy_calls help

    for args in none one two extra empty-source empty-destination empty-image equal invalid-source invalid-destination; do
        : > "$DATA_COPY_LOG"
        case "$args" in
            none) run "$DATA_COPY_SCRIPT" ;;
            one) run "$DATA_COPY_SCRIPT" other-repo-v1 ;;
            two) run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 ;;
            extra) run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture extra ;;
            empty-source) run "$DATA_COPY_SCRIPT" '' other-repo-v2 local-helper:fixture ;;
            empty-destination) run "$DATA_COPY_SCRIPT" other-repo-v1 '' local-helper:fixture ;;
            empty-image) run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 '' ;;
            equal) run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v1 local-helper:fixture ;;
            invalid-source) run "$DATA_COPY_SCRIPT" '_invalid' other-repo-v2 local-helper:fixture ;;
            invalid-destination) run "$DATA_COPY_SCRIPT" other-repo-v1 'x' local-helper:fixture ;;
        esac
        assert_failure
        assert_equal 2 "$status"
        assert_data_copy_calls usage
    done
}

@test "data preparation refuses missing source and every existing destination" {
    local scenario
    for scenario in missing-source existing-destination existing-destination-empty; do
        reset_data_copy_fixture
        DATA_COPY_SCENARIO="$scenario" run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
        assert_failure
        assert_data_copy_calls "$scenario"
    done
}

@test "data preparation fails closed on Docker, inspect, image, and helper preflight errors" {
    local scenario
    for scenario in daemon-failure context-failure context-endpoint-failure list-failure source-inspect-failure consumer-failure image-failure preflight-failure; do
        reset_data_copy_fixture
        DATA_COPY_SCENARIO="$scenario" run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
        assert_failure
        assert_data_copy_calls "$scenario"
        refute_output --partial 'Creating destination'
    done
}

@test "data preparation names running consumers and never stops or removes them" {
    local scenario
    for scenario in running-source running-destination; do
        reset_data_copy_fixture
        DATA_COPY_SCENARIO="$scenario" run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
        assert_failure
        assert_output --partial 'fixture-writer'
        assert_output --partial 'stop'
        assert_data_copy_calls "$scenario"
    done
}

@test "data preparation copies with immutable image and quiet verification" {
    run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 'local-helper:fixture'
    assert_success
    assert_output --partial 'Docker context: fixture-context'
    assert_output --partial 'other-repo-v1'
    assert_output --partial 'other-repo-v2'
    assert_output --partial 'DOCKER_CONTEXT'
    assert_output --partial 'DOCKER_HOST'
    assert_output --partial 'fixture-daemon'
    assert_output --partial 'Selected context endpoint: unix:///fixture/docker.sock'
    assert_output --partial 'Effective Docker endpoint: unix:///fixture/docker.sock (selected Docker context endpoint)'
    assert_output --partial 'migration has not run'
    assert_data_copy_calls success
}

@test "data preparation shows Docker endpoint override precedence" {
    reset_data_copy_fixture
    run env DOCKER_HOST=tcp://docker-host.invalid:2375 "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
    assert_success
    assert_output --partial 'Selected context endpoint: unix:///fixture/docker.sock'
    assert_output --partial 'Effective Docker endpoint: tcp://docker-host.invalid:2375 (DOCKER_HOST (overrides selected context endpoint))'
    assert_data_copy_calls success

    reset_data_copy_fixture
    run env DOCKER_HOST=tcp://lower-precedence.invalid:2375 DOCKER_CONTEXT=fixture-override "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
    assert_success
    assert_output --partial 'Docker context: fixture-override'
    assert_output --partial 'Selected context endpoint: unix:///override/context.sock'
    assert_output --partial 'Effective Docker endpoint: unix:///override/context.sock (DOCKER_CONTEXT (overrides DOCKER_HOST))'
    assert_data_copy_calls success
}

@test "data preparation rejects a destination populated at mount time" {
    DATA_COPY_SCENARIO=destination-race run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
    assert_failure
    assert_output --partial 'empty'
    assert_data_copy_calls destination-race
}

@test "data preparation rechecks consumers after destination creation" {
    DATA_COPY_SCENARIO=consumer-race run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
    assert_failure
    assert_output --partial 'fixture-writer'
    assert_data_copy_calls consumer-race
}

@test "data preparation retains and reports a possibly partial destination after failure" {
    local scenario
    for scenario in create-failure copy-failure compare-failure interrupt; do
        reset_data_copy_fixture
        DATA_COPY_SCENARIO="$scenario" run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
        assert_failure
        assert_output --partial 'partial'
        refute_output --partial 'Preparation complete'
        test "$(printf '%s\n' "$output" | grep -c 'may be partial')" -eq 1
        assert_data_copy_calls "$scenario"
    done
}

@test "data preparation is standalone with spaced script path and quoted image argument" {
    cd "$BATS_TEST_TMPDIR"
    run "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 'local-helper:fixture with spaces'
    assert_success
    assert_data_copy_calls success-quoted-image
    test "$(find "$DATA_COPY_REPO" -type f | wc -l)" -eq 1
}

@test "data preparation has matching sh and dash argument behavior" {
    local shell
    for shell in sh dash; do
        command -v "$shell" >/dev/null 2>&1 || continue
        reset_data_copy_fixture
    DATA_COPY_SCENARIO=success run "$shell" "$DATA_COPY_SCRIPT" other-repo-v1 other-repo-v2 local-helper:fixture
        assert_success
        assert_data_copy_calls success

        reset_data_copy_fixture
        run "$shell" "$DATA_COPY_SCRIPT" other-repo-v1
        assert_failure
        assert_equal 2 "$status"
        assert_data_copy_calls usage
    done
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

@test "Make upgrade targets route to the intended OpenCode lane and all tools" {
    run make -s -n -C "$REPO_ROOT" upgrade-opencode2
    assert_success
    assert_output --partial 'updatecli pipeline apply --config updatecli.d/opencode2.yaml'

    run make -s -n -C "$REPO_ROOT" upgrade-opencode
    assert_success
    assert_output --partial 'updatecli pipeline apply --config updatecli.d/opencode.yaml'
    refute_output --partial '--tool opencode2'

    run make -s -n -C "$REPO_ROOT" upgrade
    assert_success
    assert_output --partial 'scripts/update-versions.sh --all'
}

@test "new base tools discover and explicitly update only their own pin" {
    local tool arg url selection
    for tool in updatecli runner-server; do
        case "$tool" in
            updatecli) arg=UPDATECLI_VERSION; url=https://api.github.com/repos/updatecli/updatecli/releases/latest ;;
            runner-server) arg=RUNNER_SERVER_VERSION; url=https://api.github.com/repos/ChristopherHX/runner.server/releases/latest ;;
        esac
        for selection in discovery explicit; do
            cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$UPDATER_REPO/"
            rm -f "$UPDATER_REPO"/*.backup
            rm -rf "$BATS_TEST_TMPDIR/before"
            : > "$UPDATER_REQUESTS"
            snapshot_updater
            if [[ "$selection" == discovery ]]; then
                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
                printf '%s\n' "$url" > "$BATS_TEST_TMPDIR/expected-requests"
                cmp "$BATS_TEST_TMPDIR/expected-requests" "$UPDATER_REQUESTS"
                version=9.9.9
            else
                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version 8.7.6
                test ! -s "$UPDATER_REQUESTS"
                version=8.7.6
            fi
            assert_success
            sed "s/^ARG ${arg}=.*/ARG ${arg}=${version}/" "$BATS_TEST_TMPDIR/before/Dockerfile" > "$BATS_TEST_TMPDIR/expected"
            cmp "$BATS_TEST_TMPDIR/expected" "$UPDATER_REPO/Dockerfile"
            cmp "$BATS_TEST_TMPDIR/before/Dockerfile" "$UPDATER_REPO/Dockerfile.backup"
            cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode" "$UPDATER_REPO/Dockerfile.OpenCode"
            cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode2" "$UPDATER_REPO/Dockerfile.OpenCode2"
        done
    done
}

@test "new base tools preserve files for invalid discovery and nonmutating operations" {
    local tool payload mode
    for tool in updatecli runner-server; do
        for payload in '' 'bad' 'null' '[]' '{}' '{"tag_name":null,"draft":false,"prerelease":false}' '{"tag_name":9,"draft":false,"prerelease":false}' '{"tag_name":"v1.2.3","draft":true,"prerelease":false}' '{"tag_name":"v1.2.3","draft":false,"prerelease":true}' '{"tag_name":"v01.2.3","draft":false,"prerelease":false}' '{"tag_name":"v1.2.3-rc.1","draft":false,"prerelease":false}'; do
            printf '%s\n' "$payload" > "$UPDATER_RESPONSES/$tool"
            for mode in normal check-only; do
                rm -rf "$BATS_TEST_TMPDIR/before"
                snapshot_updater
                if [[ "$mode" == normal ]]; then
                    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
                else
                    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --check-only
                fi
                assert_failure
                assert_updater_unchanged
            done
        done
        for payload in v1.2.3 1.2 01.2.3 1.02.3 1.2.03 1.2.3-rc.1 1.2.3+build ' 1.2.3'; do
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$payload"
            assert_failure
            assert_updater_unchanged
        done
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version 8.7.6 --check-only
        assert_success
        assert_updater_unchanged
    done
}

@test "aggregate new-tool discovery failure preserves the failed pin" {
    local tool arg before file
    : > "$UPDATER_REQUESTS"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --all --no-backup
    assert_success
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        cp "$UPDATER_REPO/$file" "$BATS_TEST_TMPDIR/aggregate-$file"
    done
    LC_ALL=C sort "$UPDATER_REQUESTS" > "$BATS_TEST_TMPDIR/aggregate-requests"
    for tool in updatecli runner-server; do
        cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$UPDATER_REPO/"
        case "$tool" in updatecli) arg=UPDATECLI_VERSION ;; runner-server) arg=RUNNER_SERVER_VERSION ;; esac
        before="$(grep "^ARG $arg=" "$UPDATER_REPO/Dockerfile")"
        sed "s/^ARG ${arg}=.*/${before}/" "$BATS_TEST_TMPDIR/aggregate-Dockerfile" > "$BATS_TEST_TMPDIR/expected-base"
        : > "$UPDATER_REQUESTS"
        touch "$UPDATER_RESPONSES/$tool.fail"
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --all --no-backup
        assert_failure
        assert_output --partial "$tool"
        cmp "$BATS_TEST_TMPDIR/expected-base" "$UPDATER_REPO/Dockerfile"
        for file in Dockerfile.OpenCode Dockerfile.OpenCode2; do
            cmp "$BATS_TEST_TMPDIR/aggregate-$file" "$UPDATER_REPO/$file"
        done
        LC_ALL=C sort "$UPDATER_REQUESTS" > "$BATS_TEST_TMPDIR/actual-requests"
        cmp "$BATS_TEST_TMPDIR/aggregate-requests" "$BATS_TEST_TMPDIR/actual-requests"
        rm "$UPDATER_RESPONSES/$tool.fail"
    done
}

@test "new tool backup and discovery failure modes preserve existing semantics" {
    local tool arg current payload
    for tool in updatecli runner-server; do
        case "$tool" in updatecli) arg=UPDATECLI_VERSION ;; runner-server) arg=RUNNER_SERVER_VERSION ;; esac
        cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$UPDATER_REPO/"
        printf 'backup sentinel\n' > "$UPDATER_REPO/Dockerfile.backup"
        current="$(sed -n "s/^ARG ${arg}=//p" "$UPDATER_REPO/Dockerfile")"
        rm -rf "$BATS_TEST_TMPDIR/before"
        snapshot_updater
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$current"
        assert_success
        assert_updater_unchanged
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --check-only
        assert_success
        assert_updater_unchanged
        touch "$UPDATER_RESPONSES/$tool.fail"
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
        assert_failure
        assert_output --partial "$tool"
        assert_updater_unchanged
        rm "$UPDATER_RESPONSES/$tool.fail"
        for payload in '{"tag_name":[],"draft":false,"prerelease":false}' '{"tag_name":{},"draft":false,"prerelease":false}' '{"tag_name":"v1.2.3"}' '{"tag_name":"v1.2.3","draft":"false","prerelease":false}' '{"tag_name":"v1.2.3+build","draft":false,"prerelease":false}'; do
            printf '%s\n' "$payload" > "$UPDATER_RESPONSES/$tool"
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool"
            assert_failure
            assert_updater_unchanged
        done
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version 8.7.6 --no-backup
        assert_success
        cmp "$BATS_TEST_TMPDIR/before/Dockerfile.backup" "$UPDATER_REPO/Dockerfile.backup"
        grep -Fx "ARG ${arg}=8.7.6" "$UPDATER_REPO/Dockerfile"
    done
}

@test "new tools preserve both backup states across failures and check-only modes" {
    local tool backup mode payload current arg
    local -a flags
    for tool in updatecli runner-server; do
        case "$tool" in updatecli) arg=UPDATECLI_VERSION ;; runner-server) arg=RUNNER_SERVER_VERSION ;; esac
        current="$(sed -n "s/^ARG ${arg}=//p" "$UPDATER_REPO/Dockerfile")"
        for backup in absent present; do
            rm -f "$UPDATER_REPO"/*.backup
            if [[ "$backup" == present ]]; then
                for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
                    printf 'sentinel %s\n' "$file" > "$UPDATER_REPO/$file.backup"
                done
            fi
            rm -rf "$BATS_TEST_TMPDIR/before"
            snapshot_updater
            for mode in normal check-only; do
                flags=()
                [[ "$mode" == check-only ]] && flags=(--check-only)
                for payload in '' 'bad' 'null' '[]' '{}' '{"tag_name":null,"draft":false,"prerelease":false}' '{"tag_name":7,"draft":false,"prerelease":false}' '{"tag_name":[],"draft":false,"prerelease":false}' '{"tag_name":{},"draft":false,"prerelease":false}' '{"tag_name":"v1.2.3","draft":true,"prerelease":false}' '{"tag_name":"v1.2.3","draft":false,"prerelease":true}' '{"tag_name":"v1.2.3"}' '{"tag_name":"v1.2.3","draft":"false","prerelease":false}' '{"tag_name":"v1.2","draft":false,"prerelease":false}' '{"tag_name":"v01.2.3","draft":false,"prerelease":false}' '{"tag_name":"v1.2.3-rc.1","draft":false,"prerelease":false}' '{"tag_name":"v1.2.3+build","draft":false,"prerelease":false}'; do
                    printf '%s\n' "$payload" > "$UPDATER_RESPONSES/$tool"
                    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" "${flags[@]}"
                    assert_failure
                    assert_output --partial "$tool"
                    assert_updater_unchanged
                done
                touch "$UPDATER_RESPONSES/$tool.fail"
                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" "${flags[@]}"
                assert_failure
                assert_output --partial "$tool"
                assert_updater_unchanged
                rm "$UPDATER_RESPONSES/$tool.fail"
            done
            printf '%s\n' '{"tag_name":"v9.9.9","draft":false,"prerelease":false}' > "$UPDATER_RESPONSES/$tool"
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --check-only
            assert_success
            assert_updater_unchanged
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version 8.7.6 --check-only
            assert_success
            assert_updater_unchanged
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$current"
            assert_success
            assert_updater_unchanged
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version 8.7.6 --no-backup
            assert_success
            for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
                if [[ "$backup" == present ]]; then
                    cmp "$BATS_TEST_TMPDIR/before/$file.backup" "$UPDATER_REPO/$file.backup"
                else
                    test ! -e "$UPDATER_REPO/$file.backup"
                fi
            done
            cp "$BATS_TEST_TMPDIR/before/Dockerfile" "$UPDATER_REPO/Dockerfile"
        done
    done
}

@test "upgrade check for nodejs succeeds" {
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool nodejs --check-only
    assert_success
}

@test "OpenCode discovery independently selects stable numeric majors" {
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --no-backup
    assert_success
    assert_output --partial "1.20.10"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --no-backup
    assert_success
    assert_output --partial "2.10.0"
    grep -Fx 'ARG OPENCODE_VERSION=1.20.10' "$UPDATER_REPO/Dockerfile.OpenCode"
    grep -Fx 'ARG OPENCODE_VERSION=2.10.0' "$UPDATER_REPO/Dockerfile.OpenCode2"
}

@test "OpenCode discovery sorts arbitrarily large numeric components exactly" {
    printf '%s\n' '{"versions":{"1.9007199254740992.999":{},"1.9007199254740993.0":{}}}' \
        > "$UPDATER_RESPONSES/opencode"

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --check-only
    assert_success
    assert_output --partial 'Latest opencode version: 1.9007199254740993.0'
}

@test "OpenCode rejects invalid and wrong-major explicit versions without writes" {
    snapshot_updater
    local tool version
    for tool in opencode opencode2; do
        for version in 0.9.0 3.0.0 v2.0.29 2.0 02.0.0 2.01.0 2.0.01 ' 2.0.29' '2.0.29 ' 2.0.29-rc.1 2.0.29+build; do
            run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$version"
            assert_failure
            assert_output --partial "$tool"
            assert_updater_unchanged
        done
    done
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --version 2.0.29 --check-only
    assert_failure
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --version 1.19.0 --check-only
    assert_failure
    assert_updater_unchanged
    test ! -s "$UPDATER_REQUESTS"
}

@test "OpenCode failures preserve all files and backups in normal and check-only modes" {
    local tool response backup_state fixture mode
    local -a flags=()

    for backup_state in absent present; do
        for tool in opencode opencode2; do
            case "$tool" in
                opencode)
                    response="$UPDATER_RESPONSES/opencode"
                    printf '%s\n' '{"versions":{"1.9.9":{},"2.99.0":{},"1.20.10":{},"1.20.9":{},"1.99.0-beta":{},"1.99.0+build":{}}}' > "$BATS_TEST_TMPDIR/default-response"
                    ;;
                opencode2)
                    response="$UPDATER_RESPONSES/opencode2"
                    printf '%s\n' '{"versions":{"2.9.9":{},"3.0.0":{},"1.99.0":{},"2.0.30":{},"2.10.0":{},"2.99.0-rc.1":{}}}' > "$BATS_TEST_TMPDIR/default-response"
                    ;;
            esac

            for mode in normal check-only; do
                if [[ "$mode" == check-only ]]; then
                    flags=(--check-only)
                else
                    flags=()
                fi

                for fixture in empty not-json null array empty-versions object no-stable; do
                    cp "$BATS_TEST_TMPDIR/default-response" "$response"
                    rm -f "$response.fail"
                    case "$fixture" in
                        empty) : > "$response" ;;
                        not-json) printf '%s\n' 'not-json' > "$response" ;;
                        null) printf '%s\n' 'null' > "$response" ;;
                        array) printf '%s\n' '[]' > "$response" ;;
                        empty-versions) printf '%s\n' '{"versions":[]}' > "$response" ;;
                        object) printf '%s\n' '{}' > "$response" ;;
                        no-stable) printf '%s\n' '{"versions":{"0.0.0":{},"3.0.0":{},"2.0.0-beta":{}}}' > "$response" ;;
                    esac

                    rm -f "$UPDATER_REPO"/*.backup
                    if [[ "$backup_state" == present ]]; then
                        printf '%s\n' 'Dockerfile backup sentinel' > "$UPDATER_REPO/Dockerfile.backup"
                        printf '%s\n' 'OpenCode v1 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode.backup"
                        printf '%s\n' 'OpenCode v2 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
                    fi
                    rm -rf "$BATS_TEST_TMPDIR/before"
                    snapshot_updater

                    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" "${flags[@]}"
                    assert_failure
                    assert_output --partial "OpenCode"
                    assert_updater_unchanged
                done

                cp "$BATS_TEST_TMPDIR/default-response" "$response"
                rm -f "$response.fail" "$UPDATER_REPO"/*.backup
                if [[ "$backup_state" == present ]]; then
                    printf '%s\n' 'Dockerfile backup sentinel' > "$UPDATER_REPO/Dockerfile.backup"
                    printf '%s\n' 'OpenCode v1 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode.backup"
                    printf '%s\n' 'OpenCode v2 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
                fi
                touch "$response.fail"
                rm -rf "$BATS_TEST_TMPDIR/before"
                snapshot_updater

                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" "${flags[@]}"
                assert_failure
                assert_output --partial "OpenCode"
                assert_updater_unchanged
            done
        done
    done
}

@test "OpenCode v1 update changes only Dockerfile.OpenCode and records its original" {
    local file=Dockerfile.OpenCode version=1.21.0
    snapshot_updater

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --version "$version"
    assert_success
    assert_output --partial "$version"
    sed "s/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=$version/" \
        "$BATS_TEST_TMPDIR/before/$file" > "$BATS_TEST_TMPDIR/expected"
    cmp "$BATS_TEST_TMPDIR/expected" "$UPDATER_REPO/$file"
    cmp "$BATS_TEST_TMPDIR/before/$file" "$UPDATER_REPO/$file.backup"
    cmp "$BATS_TEST_TMPDIR/before/Dockerfile" "$UPDATER_REPO/Dockerfile"
    cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode2" "$UPDATER_REPO/Dockerfile.OpenCode2"
    test ! -e "$UPDATER_REPO/Dockerfile.backup"
    test ! -e "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
    test ! -s "$UPDATER_REQUESTS"
}

@test "OpenCode v2 update changes only Dockerfile.OpenCode2 and records its original" {
    local file=Dockerfile.OpenCode2 version=2.1.0
    snapshot_updater

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --version "$version"
    assert_success
    assert_output --partial "$version"
    sed "s/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=$version/" \
        "$BATS_TEST_TMPDIR/before/$file" > "$BATS_TEST_TMPDIR/expected"
    cmp "$BATS_TEST_TMPDIR/expected" "$UPDATER_REPO/$file"
    cmp "$BATS_TEST_TMPDIR/before/$file" "$UPDATER_REPO/$file.backup"
    cmp "$BATS_TEST_TMPDIR/before/Dockerfile" "$UPDATER_REPO/Dockerfile"
    cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode" "$UPDATER_REPO/Dockerfile.OpenCode"
    test ! -e "$UPDATER_REPO/Dockerfile.backup"
    test ! -e "$UPDATER_REPO/Dockerfile.OpenCode.backup"
    test ! -s "$UPDATER_REQUESTS"
}

@test "OpenCode unchanged and no-backup operations preserve backup state for both variants" {
    local tool file version current
    for tool in opencode opencode2; do
        case "$tool" in
            opencode) file=Dockerfile.OpenCode; version=1.21.0 ;;
            opencode2) file=Dockerfile.OpenCode2; version=2.1.0 ;;
        esac

        current="$(grep '^ARG OPENCODE_VERSION=' "$UPDATER_REPO/$file" | cut -d= -f2)"
        rm -f "$UPDATER_REPO"/*.backup
        rm -rf "$BATS_TEST_TMPDIR/before"
        snapshot_updater
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$current"
        assert_success
        assert_output --partial "$current"
        assert_updater_unchanged
        test ! -e "$UPDATER_REPO/Dockerfile.backup"
        test ! -e "$UPDATER_REPO/Dockerfile.OpenCode.backup"
        test ! -e "$UPDATER_REPO/Dockerfile.OpenCode2.backup"

        printf '%s\n' 'Dockerfile backup sentinel' > "$UPDATER_REPO/Dockerfile.backup"
        printf '%s\n' 'OpenCode v1 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode.backup"
        printf '%s\n' 'OpenCode v2 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
        rm -rf "$BATS_TEST_TMPDIR/before"
        snapshot_updater
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --version "$version" --no-backup
        assert_success
        assert_output --partial "$version"
        cmp "$BATS_TEST_TMPDIR/before/Dockerfile.backup" "$UPDATER_REPO/Dockerfile.backup"
        cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode.backup" "$UPDATER_REPO/Dockerfile.OpenCode.backup"
        cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode2.backup" "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
        grep -Fx "ARG OPENCODE_VERSION=$version" "$UPDATER_REPO/$file"
        for other in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
            [[ "$other" == "$file" ]] || cmp "$BATS_TEST_TMPDIR/before/$other" "$UPDATER_REPO/$other"
        done
        test ! -s "$UPDATER_REQUESTS"
    done
}

@test "OpenCode check-only preserves files and backup state for discovery and explicit versions" {
    local tool current backup_state selection version expected_url
    local -a flags=()
    for backup_state in absent present; do
        for tool in opencode opencode2; do
            case "$tool" in
                opencode) current=1.21.0; expected_url=https://registry.npmjs.org/opencode-ai ;;
                opencode2) current=2.1.0; expected_url=https://registry.npmjs.org/@opencode/cli ;;
            esac
            for selection in discovery explicit; do
                if [[ "$selection" == discovery ]]; then
                    flags=()
                    case "$tool" in opencode) version=1.20.10 ;; opencode2) version=2.10.0 ;; esac
                else
                    case "$tool" in opencode) version=1.21.0 ;; opencode2) version=2.1.0 ;; esac
                    flags=(--version "$version")
                fi

                rm -f "$UPDATER_REPO"/*.backup
                if [[ "$backup_state" == present ]]; then
                    printf '%s\n' 'Dockerfile backup sentinel' > "$UPDATER_REPO/Dockerfile.backup"
                    printf '%s\n' 'OpenCode v1 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode.backup"
                    printf '%s\n' 'OpenCode v2 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
                fi
                : > "$UPDATER_REQUESTS"
                rm -rf "$BATS_TEST_TMPDIR/before"
                snapshot_updater

                run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool "$tool" --check-only "${flags[@]}"
                assert_success
                assert_output --partial "$tool"
                assert_output --partial "$version"
                assert_updater_unchanged
                if [[ "$selection" == discovery ]]; then
                    printf '%s\n' "$expected_url" > "$BATS_TEST_TMPDIR/expected-requests"
                    cmp "$BATS_TEST_TMPDIR/expected-requests" "$UPDATER_REQUESTS"
                else
                    test ! -s "$UPDATER_REQUESTS"
                fi
            done
        done
    done
}

@test "--all updates every base tool and both OpenCode variants exactly" {
    local file arg
    local -a base_args=(TERRAFORM_VERSION GOLANG_VERSION KUBECTL_VERSION TFLINT_VERSION
        TRIVY_VERSION TERRAFORM_DOCS_VERSION DOCTL_VERSION GH_VERSION BATS_VERSION
        HELM_VERSION KIND_VERSION KUBECTX_VERSION ASDF_VERSION UPDATECLI_VERSION RUNNER_SERVER_VERSION)
    snapshot_updater

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --all --no-backup
    assert_success
    assert_output --partial 'All updates completed successfully'

    cp "$BATS_TEST_TMPDIR/before/Dockerfile" "$BATS_TEST_TMPDIR/expected-Dockerfile"
    for arg in "${base_args[@]}"; do
        local value=9.9.9
        [[ "$arg" == ASDF_VERSION ]] && value=v9.9.9
        sed -i "s/^ARG ${arg}=.*/ARG ${arg}=${value}/" "$BATS_TEST_TMPDIR/expected-Dockerfile"
    done
    cp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode" "$BATS_TEST_TMPDIR/expected-Dockerfile.OpenCode"
    sed -i 's/^ARG NODE_MAJOR=.*/ARG NODE_MAJOR=28/; s/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=1.20.10/' \
        "$BATS_TEST_TMPDIR/expected-Dockerfile.OpenCode"
    cp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode2" "$BATS_TEST_TMPDIR/expected-Dockerfile.OpenCode2"
    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=2.10.0/' \
        "$BATS_TEST_TMPDIR/expected-Dockerfile.OpenCode2"

    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        cmp "$BATS_TEST_TMPDIR/expected-$file" "$UPDATER_REPO/$file"
    done
}

@test "--all check-only preserves Dockerfiles and existing backup sentinels" {
    local file
    snapshot_updater
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf 'backup sentinel for %s\n' "$file" > "$UPDATER_REPO/$file.backup"
    done
    cp "$UPDATER_REPO"/*.backup "$BATS_TEST_TMPDIR/"

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --all --check-only
    assert_success

    cat > "$BATS_TEST_TMPDIR/expected-requests" <<'EOF'
https://api.github.com/repos/hashicorp/terraform/releases/latest
https://api.github.com/repos/terraform-linters/tflint/releases/latest
https://api.github.com/repos/aquasecurity/trivy/releases/latest
https://api.github.com/repos/terraform-docs/terraform-docs/releases/latest
https://api.github.com/repos/digitalocean/doctl/releases/latest
https://api.github.com/repos/cli/cli/releases/latest
https://api.github.com/repos/bats-core/bats-core/releases/latest
https://api.github.com/repos/helm/helm/releases/latest
https://api.github.com/repos/kubernetes-sigs/kind/releases/latest
https://api.github.com/repos/ahmetb/kubectx/releases/latest
https://api.github.com/repos/asdf-vm/asdf/releases/latest
https://api.github.com/repos/updatecli/updatecli/releases/latest
https://api.github.com/repos/ChristopherHX/runner.server/releases/latest
https://go.dev/VERSION?m=text
https://dl.k8s.io/release/stable.txt
https://nodejs.org/dist/index.json
https://registry.npmjs.org/opencode-ai
https://registry.npmjs.org/@opencode/cli
EOF
    LC_ALL=C sort "$BATS_TEST_TMPDIR/expected-requests" > "$BATS_TEST_TMPDIR/expected-requests.sorted"
    LC_ALL=C sort "$UPDATER_REQUESTS" > "$BATS_TEST_TMPDIR/actual-requests.sorted"
    cmp "$BATS_TEST_TMPDIR/expected-requests.sorted" "$BATS_TEST_TMPDIR/actual-requests.sorted"

    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        cmp "$BATS_TEST_TMPDIR/before/$file" "$UPDATER_REPO/$file"
        cmp "$BATS_TEST_TMPDIR/$file.backup" "$UPDATER_REPO/$file.backup"
    done
}

@test "--all aggregates an OpenCode v2 failure while other lanes update" {
    local arg value
    local -a base_args=(TERRAFORM_VERSION GOLANG_VERSION KUBECTL_VERSION TFLINT_VERSION
        TRIVY_VERSION TERRAFORM_DOCS_VERSION DOCTL_VERSION GH_VERSION BATS_VERSION
        HELM_VERSION KIND_VERSION KUBECTX_VERSION ASDF_VERSION UPDATECLI_VERSION RUNNER_SERVER_VERSION)
    snapshot_updater
    printf '%s\n' 'v2 backup sentinel' > "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
    printf '%s\n' 'v2 backup sentinel' > "$BATS_TEST_TMPDIR/expected-v2-backup"
    touch "$UPDATER_RESPONSES/opencode2.fail"

    run bash "$UPDATER_REPO/scripts/update-versions.sh" --all
    assert_failure
    assert_output --partial 'opencode2'
    for arg in "${base_args[@]}"; do
        value=9.9.9
        [[ "$arg" == ASDF_VERSION ]] && value=v9.9.9
        grep -Fx "ARG ${arg}=${value}" "$UPDATER_REPO/Dockerfile"
    done
    grep -Fx 'ARG NODE_MAJOR=28' "$UPDATER_REPO/Dockerfile.OpenCode"
    grep -Fx 'ARG OPENCODE_VERSION=1.20.10' "$UPDATER_REPO/Dockerfile.OpenCode"
    cmp "$BATS_TEST_TMPDIR/before/Dockerfile.OpenCode2" "$UPDATER_REPO/Dockerfile.OpenCode2"
    cmp "$BATS_TEST_TMPDIR/expected-v2-backup" "$UPDATER_REPO/Dockerfile.OpenCode2.backup"
}

@test "--all checks every required Dockerfile before making requests" {
    local file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        cp "$UPDATER_REPO/$file" "$BATS_TEST_TMPDIR/$file"
        rm "$UPDATER_REPO/$file"
        : > "$UPDATER_REQUESTS"
        run bash "$UPDATER_REPO/scripts/update-versions.sh" --all --check-only
        assert_failure
        assert_output --partial "$file"
        test ! -s "$UPDATER_REQUESTS"
        cp "$BATS_TEST_TMPDIR/$file" "$UPDATER_REPO/$file"
    done

    rm "$UPDATER_REPO/Dockerfile.OpenCode2"
    : > "$UPDATER_REQUESTS"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --check-only
    assert_success
    printf '%s\n' 'https://registry.npmjs.org/opencode-ai' > "$BATS_TEST_TMPDIR/expected-requests"
    cmp "$BATS_TEST_TMPDIR/expected-requests" "$UPDATER_REQUESTS"

    rm "$UPDATER_REPO/Dockerfile.OpenCode"
    cp "$BATS_TEST_TMPDIR/Dockerfile.OpenCode2" "$UPDATER_REPO/"
    : > "$UPDATER_REQUESTS"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --check-only
    assert_success
    printf '%s\n' 'https://registry.npmjs.org/@opencode/cli' > "$BATS_TEST_TMPDIR/expected-requests"
    cmp "$BATS_TEST_TMPDIR/expected-requests" "$UPDATER_REQUESTS"
}

@test "single-tool checks require only the mapped Dockerfile" {
    rm "$UPDATER_REPO/Dockerfile.OpenCode" "$UPDATER_REPO/Dockerfile.OpenCode2"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool terraform --version 1.2.3 --check-only
    assert_success

    cp "$REPO_ROOT/Dockerfile.OpenCode2" "$UPDATER_REPO/"
    rm -f "$UPDATER_REPO/Dockerfile" "$UPDATER_REPO/Dockerfile.OpenCode"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --version 2.1.0 --check-only
    assert_success
}

@test "missing and empty OpenCode version arguments are rejected with a diagnostic" {
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode2 --version
    assert_failure
    assert_output --partial "--version requires a version argument"
    run bash "$UPDATER_REPO/scripts/update-versions.sh" --tool opencode --version ""
    assert_failure
    assert_output --partial "--version requires a version argument"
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
