setup_opencode2_make() {
    export OPENCODE2_REPO="$BATS_TEST_TMPDIR/opencode2 checkout"
    export OPENCODE2_UPDATECLI_ARGS="$BATS_TEST_TMPDIR/opencode2-updatecli-arguments"
    mkdir -p "$OPENCODE2_REPO/scripts" "$OPENCODE2_REPO/bin"
    cp "$REPO_ROOT/Makefile" "$OPENCODE2_REPO/"
    cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$OPENCODE2_REPO/"
    cp "$REPO_ROOT/scripts/update-versions.sh" "$OPENCODE2_REPO/scripts/"
    export PATH="$OPENCODE2_REPO/bin:$PATH"
}

stub_opencode2_updatecli() {
    cat > "$OPENCODE2_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$OPENCODE2_UPDATECLI_ARGS"
exit "${OPENCODE2_UPDATECLI_STATUS:-0}"
SH
    chmod +x "$OPENCODE2_REPO/bin/updatecli"
}

setup_native_opencode2() {
    setup_opencode2_make
    local binary
    if command -v asdf >/dev/null 2>&1; then
        binary="$(ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli)" || return
    else
        binary="$(command -v updatecli)" || return
    fi
    test -x "$binary" || return
    ln -s "$binary" "$OPENCODE2_REPO/bin/updatecli"
    export HOME="$BATS_TEST_TMPDIR/opencode2-home"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
    unset GITHUB_TOKEN GH_TOKEN UPDATECLI_GITHUB_TOKEN
    mkdir -p "$HOME" "$OPENCODE2_REPO/updatecli.d"
    export OPENCODE2_MANIFEST="$OPENCODE2_REPO/updatecli.d/opencode2.yaml"
    export OPENCODE2_RESPONSE="$BATS_TEST_TMPDIR/opencode2-latest.json"
    cp "$REPO_ROOT/updatecli.d/opencode2.yaml" "$OPENCODE2_MANIFEST"
    grep -Fq 'file: https://api.github.com/repos/anomalyco/opencode/releases/latest' "$OPENCODE2_MANIFEST" || return
    sed -i "s|https://api.github.com/repos/anomalyco/opencode/releases/latest|file://$OPENCODE2_RESPONSE|" "$OPENCODE2_MANIFEST"
    printf '%s\n' '{"tag_name":"v2.6.4"}' > "$OPENCODE2_RESPONSE"
    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=2.0.0/' "$OPENCODE2_REPO/Dockerfile.OpenCode2"
    printf '\n# unrelated dirty edit\nARG OPENCODE_VERSION_EXTRA=keep-me\n' >> "$OPENCODE2_REPO/Dockerfile.OpenCode2"
    printf '\n# unrelated base-image edit\n' >> "$OPENCODE2_REPO/Dockerfile"
    local file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf 'existing owner backup: %s\n' "$file" > "$OPENCODE2_REPO/$file.backup"
    done
    export OTEL_TRACES_EXPORTER=none
    cd "$OPENCODE2_REPO" || return
}

snapshot_opencode2_fixture() {
    OPENCODE2_BEFORE="$(mktemp -d "$BATS_TEST_TMPDIR/opencode2-before.XXXXXX")"
    export OPENCODE2_BEFORE
    cp -a "$OPENCODE2_REPO/." "$OPENCODE2_BEFORE/"
}

assert_opencode2_fixture_unchanged() {
    diff -r "$OPENCODE2_BEFORE" "$OPENCODE2_REPO"
}

assert_native_opencode2_failure() {
    snapshot_opencode2_fixture
    run make --no-print-directory -s upgrade-opencode2
    assert_failure
    assert_opencode2_fixture_unchanged
}
