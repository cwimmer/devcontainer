github_latest_cases() {
    cat <<'CASES'
terraform|hashicorp/terraform|TERRAFORM_VERSION
tflint|terraform-linters/tflint|TFLINT_VERSION
trivy|aquasecurity/trivy|TRIVY_VERSION
terraform-docs|terraform-docs/terraform-docs|TERRAFORM_DOCS_VERSION
doctl|digitalocean/doctl|DOCTL_VERSION
gh|cli/cli|GH_VERSION
bats|bats-core/bats-core|BATS_VERSION
helm|helm/helm|HELM_VERSION
kind|kubernetes-sigs/kind|KIND_VERSION
kubectx|ahmetb/kubectx|KUBECTX_VERSION
svu|caarlos0/svu|SVU_VERSION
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

setup_github_latest_make() {
    GITHUB_LATEST_REPO="$(mktemp -d "$BATS_TEST_TMPDIR/github latest checkout.XXXXXX")" || return
    export GITHUB_LATEST_REPO GITHUB_LATEST_TOOL="$1"
    export GITHUB_LATEST_ARGS="$GITHUB_LATEST_REPO.arguments"
    GITHUB_LATEST_MAKE_BINARY="$(command -v make)" || return
    export GITHUB_LATEST_MAKE_BINARY
    mkdir -p "$GITHUB_LATEST_REPO/bin" || return
    cp "$REPO_ROOT/Makefile" "$GITHUB_LATEST_REPO/" || return
    cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$GITHUB_LATEST_REPO/" || return
    export PATH="$GITHUB_LATEST_REPO/bin:$PATH"
}

stub_github_latest_updatecli() {
    cat > "$GITHUB_LATEST_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$GITHUB_LATEST_ARGS"
exit "${GITHUB_LATEST_UPDATECLI_STATUS:-0}"
SH
    chmod +x "$GITHUB_LATEST_REPO/bin/updatecli"
}

setup_native_github_latest() {
    setup_native_json "$1" "https://api.github.com/repos/$2/releases/latest" "$3" "$4" "${5:-1.2.3}" || return
    printf '%s\n' '{"tag_name":"v9.8.7"}' > "$GITHUB_LATEST_RESPONSE"
}

setup_native_pypi() {
    setup_native_json "$1" "https://pypi.org/pypi/$2/json" "$3" "$4" 1.2.3 || return
    printf '%s\n' '{"info":{"version":"9.8.7","yanked":false}}' > "$GITHUB_LATEST_RESPONSE"
}

# Only the selected manifest enters the checkout. Reject a changed upstream
# before Updatecli can issue its own HTTP requests, bypassing shell guards.
localize_manifest() {
    local manifest=$1 upstream=$2 fixture=$3
    awk -v upstream="$upstream" -v fixture="$fixture" -v key="${4:-file}:" '
        /^[[:space:]]*#/ { print; next }
        /https?:\/\// {
            if ($1 != key || $2 != upstream || ++seen != 1) exit 1
            $0 = substr($0, 1, index($0, upstream) - 1) fixture
        }
        { print }
        END { if (seen != 1) exit 1 }
    ' "$REPO_ROOT/updatecli.d/${manifest##*/}" > "$manifest" || {
        echo "Expected one upstream $upstream in ${manifest##*/}" >&2
        return 1
    }
    grep -Fq -- "$fixture" "$manifest"
}

setup_native_json() {
    if [[ -z "${GITHUB_LATEST_NATIVE_BINARY:-}" ]]; then
        GITHUB_LATEST_NATIVE_BINARY="$(native_updatecli_binary)" || return
        export GITHUB_LATEST_NATIVE_BINARY
    fi
    test -x "$GITHUB_LATEST_NATIVE_BINARY" || return
    setup_github_latest_make "$1" || return
    ln -s "$GITHUB_LATEST_NATIVE_BINARY" "$GITHUB_LATEST_REPO/bin/updatecli" || return
    export GITHUB_LATEST_MANIFEST="$GITHUB_LATEST_REPO/updatecli.d/$1.yaml"
    export GITHUB_LATEST_RESPONSE="$GITHUB_LATEST_REPO.response.json"
    mkdir -p "$GITHUB_LATEST_REPO/updatecli.d" || return
    localize_manifest "$GITHUB_LATEST_MANIFEST" "$2" "file://$GITHUB_LATEST_RESPONSE" || return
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

assert_json_pin() {
    local arg=$1 old=$2 new=$3 expected
    grep -Fxq "ARG $arg=$old" "$GITHUB_LATEST_REPO/Dockerfile" || return
    expected=$(mktemp -d "$BATS_TEST_TMPDIR/expected.XXXXXX") || return
    cp -a "$GITHUB_LATEST_REPO/." "$expected/" || return
    sed -i "s/^ARG $arg=.*/ARG $arg=$new/" "$expected/Dockerfile" || return
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"
    assert_success
    diff -r "$expected" "$GITHUB_LATEST_REPO"
}
