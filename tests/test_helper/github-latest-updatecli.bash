github_latest_cases() {
    cat <<'CASES'
tflint|terraform-linters/tflint|TFLINT_VERSION
trivy|aquasecurity/trivy|TRIVY_VERSION
terraform-docs|terraform-docs/terraform-docs|TERRAFORM_DOCS_VERSION
doctl|digitalocean/doctl|DOCTL_VERSION
gh|cli/cli|GH_VERSION
bats|bats-core/bats-core|BATS_VERSION
helm|helm/helm|HELM_VERSION
kind|kubernetes-sigs/kind|KIND_VERSION
kubectx|ahmetb/kubectx|KUBECTX_VERSION
CASES
}

github_final_three_cases() {
    cat <<'CASES'
asdf|asdf-vm/asdf|ASDF_VERSION|v1.2.3|v9.8.7
updatecli|updatecli/updatecli|UPDATECLI_VERSION|1.2.3|9.8.7
runner-server|ChristopherHX/runner.server|RUNNER_SERVER_VERSION|1.2.3|9.8.7
CASES
}

pypi_cases() {
    printf '%s\n' 'pre-commit|pre-commit|PRE_COMMIT_VERSION' 'reuse|reuse|REUSE_VERSION'
}

json_make_cases() {
    github_latest_cases
    github_final_three_cases | cut -d'|' -f1-3
    printf '%s\n' 'yq|mikefarah/yq|YQ_VERSION'
    pypi_cases
}

setup_github_latest_make() {
    GITHUB_LATEST_REPO="$(mktemp -d "$BATS_TEST_TMPDIR/github latest checkout.XXXXXX")" || return
    export GITHUB_LATEST_REPO GITHUB_LATEST_TOOL="$1"
    export GITHUB_LATEST_ARGS="$GITHUB_LATEST_REPO.arguments"
    export GITHUB_LATEST_FALLBACK="$GITHUB_LATEST_REPO.fallback"
    GITHUB_LATEST_MAKE_BINARY="$(command -v make)" || return
    export GITHUB_LATEST_MAKE_BINARY
    mkdir -p "$GITHUB_LATEST_REPO/scripts" "$GITHUB_LATEST_REPO/bin" || return
    cp "$REPO_ROOT/Makefile" "$GITHUB_LATEST_REPO/" || return
    cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$GITHUB_LATEST_REPO/" || return
    export PATH="$GITHUB_LATEST_REPO/bin:$PATH"
}

stub_github_latest_updatecli() {
    cat > "$GITHUB_LATEST_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$GITHUB_LATEST_ARGS"
exit "${GITHUB_LATEST_UPDATECLI_STATUS:-0}"
SH
    chmod +x "$GITHUB_LATEST_REPO/bin/updatecli" || return
    cat > "$GITHUB_LATEST_REPO/scripts/update-versions.sh" <<'SH'
printf '%s\n' "$@" > "$GITHUB_LATEST_FALLBACK"
exit 97
SH
}

setup_native_github_latest() {
    setup_native_json "$1" "https://api.github.com/repos/$2/releases/latest" "$3" "$4" "${5:-1.2.3}" || return
    printf '%s\n' '{"tag_name":"v9.8.7"}' > "$GITHUB_LATEST_RESPONSE"
}

setup_native_pypi() {
    setup_native_json "$1" "https://pypi.org/pypi/$2/json" "$3" "$4" 1.2.3 || return
    printf '%s\n' '{"info":{"version":"9.8.7","yanked":false}}' > "$GITHUB_LATEST_RESPONSE"
}

setup_native_json() {
    if [[ -z "${GITHUB_LATEST_NATIVE_BINARY:-}" ]]; then
        if command -v asdf >/dev/null 2>&1; then
            GITHUB_LATEST_NATIVE_BINARY="$(ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli)" || return
        else
            GITHUB_LATEST_NATIVE_BINARY="$(command -v updatecli)" || return
        fi
        export GITHUB_LATEST_NATIVE_BINARY
    fi
    test -x "$GITHUB_LATEST_NATIVE_BINARY" || return
    setup_github_latest_make "$1" || return
    ln -s "$GITHUB_LATEST_NATIVE_BINARY" "$GITHUB_LATEST_REPO/bin/updatecli" || return
    export GITHUB_LATEST_ARG="$3"
    export GITHUB_LATEST_MANIFEST="$GITHUB_LATEST_REPO/updatecli.d/$1.yaml"
    export GITHUB_LATEST_RESPONSE="$GITHUB_LATEST_REPO.response.json"
    mkdir -p "$GITHUB_LATEST_REPO/updatecli.d" || return
    cp "$REPO_ROOT"/updatecli.d/*.yaml "$GITHUB_LATEST_REPO/updatecli.d/" || return
    local url=$2
    grep -Fxq "      file: $url" "$GITHUB_LATEST_MANIFEST" || return
    sed -i "s|$url|file://$GITHUB_LATEST_RESPONSE|" "$GITHUB_LATEST_MANIFEST" || return
    sed -i "s/^ARG $3=.*/ARG $3=${5:-1.2.3}/" "$GITHUB_LATEST_REPO/Dockerfile" || return
    printf '\n# unrelated dirty edit\nARG %s_EXTRA=keep-me\n' "$3" >> "$GITHUB_LATEST_REPO/Dockerfile"
    printf '\n# unrelated v1 edit\n' >> "$GITHUB_LATEST_REPO/Dockerfile.OpenCode"
    printf '\n# unrelated v2 edit\n' >> "$GITHUB_LATEST_REPO/Dockerfile.OpenCode2"
    local file
    if [[ "$4" == present ]]; then
        for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
            printf 'owner backup: %s\n' "$file" > "$GITHUB_LATEST_REPO/$file.backup"
        done
    fi
    export HOME="$GITHUB_LATEST_REPO.home"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
    mkdir -p "$HOME" || return
    unset GITHUB_TOKEN GH_TOKEN UPDATECLI_GITHUB_TOKEN
    export OTEL_TRACES_EXPORTER=none
    cd "$GITHUB_LATEST_REPO" || return
}

setup_native_github_final_three() {
    setup_native_github_latest "$@" || return
    printf '%s\n' '{"tag_name":"v9.8.7","draft":false,"prerelease":false}' > "$GITHUB_LATEST_RESPONSE"
}

snapshot_github_latest_fixture() {
    GITHUB_LATEST_BEFORE="$(mktemp -d "$BATS_TEST_TMPDIR/github-latest-before.XXXXXX")" || return
    export GITHUB_LATEST_BEFORE
    cp -a "$GITHUB_LATEST_REPO/." "$GITHUB_LATEST_BEFORE/"
}

assert_github_latest_fixture_unchanged() {
    diff -r "$GITHUB_LATEST_BEFORE" "$GITHUB_LATEST_REPO"
}

assert_native_github_latest_failure() {
    snapshot_github_latest_fixture
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"
    assert_failure
    assert_github_latest_fixture_unchanged
}

assert_native_github_latest_rejected_release() {
    snapshot_github_latest_fixture
    run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" \
        --disable-changelog --disable-version-check
    assert_failure
    assert_github_latest_fixture_unchanged
    assert_native_github_latest_failure
}
