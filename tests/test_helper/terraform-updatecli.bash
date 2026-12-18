setup_terraform_make() {
    export TERRAFORM_REPO="$BATS_TEST_TMPDIR/terraform checkout"
    export TERRAFORM_UPDATECLI_ARGS="$BATS_TEST_TMPDIR/updatecli-arguments"
    mkdir -p "$TERRAFORM_REPO/scripts" "$TERRAFORM_REPO/bin"
    cp "$REPO_ROOT/Makefile" "$TERRAFORM_REPO/"
    cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$TERRAFORM_REPO/"
    cp "$REPO_ROOT/scripts/update-versions.sh" "$TERRAFORM_REPO/scripts/"
    export PATH="$TERRAFORM_REPO/bin:$PATH"
}

stub_terraform_updatecli() {
    cat > "$TERRAFORM_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$TERRAFORM_UPDATECLI_ARGS"
exit "${TERRAFORM_UPDATECLI_STATUS:-0}"
SH
    chmod +x "$TERRAFORM_REPO/bin/updatecli"
}

setup_native_terraform() {
    setup_terraform_make
    local binary
    if command -v asdf >/dev/null 2>&1; then
        binary="$(ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli)" || return
    else
        binary="$(command -v updatecli)" || return
    fi
    test -x "$binary" || return
    ln -s "$binary" "$TERRAFORM_REPO/bin/updatecli"
    export TERRAFORM_NATIVE_BINARY="$binary"
    mkdir -p "$TERRAFORM_REPO/updatecli.d"
    cp "$REPO_ROOT/updatecli.d/terraform.yaml" "$TERRAFORM_REPO/updatecli.d/"
    export TERRAFORM_MANIFEST="$TERRAFORM_REPO/updatecli.d/terraform.yaml"
    export TERRAFORM_RESPONSE="$TERRAFORM_REPO/terraform-latest.json"
    grep -Fq 'file: https://api.github.com/repos/hashicorp/terraform/releases/latest' "$TERRAFORM_MANIFEST" || return
    sed -i "s|https://api.github.com/repos/hashicorp/terraform/releases/latest|file://$TERRAFORM_RESPONSE|" "$TERRAFORM_MANIFEST"
    printf '%s\n' '{"tag_name":"v9.8.7"}' > "$TERRAFORM_RESPONSE"
    sed -i 's/^ARG TERRAFORM_VERSION=.*/ARG TERRAFORM_VERSION=1.2.3/' "$TERRAFORM_REPO/Dockerfile"
    printf '\n# unrelated dirty line\nARG TERRAFORM_VERSION_EXTRA=keep-me\n' >> "$TERRAFORM_REPO/Dockerfile"
    printf '\n# unrelated derived-image edit\n' >> "$TERRAFORM_REPO/Dockerfile.OpenCode"
    local file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf 'existing owner backup: %s\n' "$file" > "$TERRAFORM_REPO/$file.backup"
    done
    export OTEL_TRACES_EXPORTER=none
    cd "$TERRAFORM_REPO" || return
}

snapshot_terraform_fixture() {
    export TERRAFORM_BEFORE="$BATS_TEST_TMPDIR/terraform-before"
    cp -a "$TERRAFORM_REPO" "$TERRAFORM_BEFORE"
}

assert_terraform_fixture_unchanged() {
    diff -r "$TERRAFORM_BEFORE" "$TERRAFORM_REPO"
}

assert_native_terraform_failure() {
    snapshot_terraform_fixture
    run make --no-print-directory -s upgrade-terraform
    assert_failure
    assert_terraform_fixture_unchanged
}
