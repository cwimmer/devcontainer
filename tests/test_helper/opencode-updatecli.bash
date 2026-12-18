setup_opencode_make() {
    export OPENCODE_REPO="$BATS_TEST_TMPDIR/opencode checkout"
    export OPENCODE_UPDATECLI_ARGS="$BATS_TEST_TMPDIR/opencode-updatecli-arguments"
    mkdir -p "$OPENCODE_REPO/scripts" "$OPENCODE_REPO/bin"
    cp "$REPO_ROOT/Makefile" "$OPENCODE_REPO/"
    cp "$REPO_ROOT"/Dockerfile{,.OpenCode,.OpenCode2} "$OPENCODE_REPO/"
    cp "$REPO_ROOT/scripts/update-versions.sh" "$OPENCODE_REPO/scripts/"
    export PATH="$OPENCODE_REPO/bin:$PATH"
}

stub_opencode_updatecli() {
    cat > "$OPENCODE_REPO/bin/updatecli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$OPENCODE_UPDATECLI_ARGS"
exit "${OPENCODE_UPDATECLI_STATUS:-0}"
SH
    chmod +x "$OPENCODE_REPO/bin/updatecli"
}

start_npm_fixture() {
    if ! command -v socat >/dev/null 2>&1; then
        printf 'OpenCode native tests require socat (included in the devcontainer).\n' >&2
        return 1
    fi
    export NPM_RESPONSE="$BATS_TEST_TMPDIR/npm-response.json"
    export NPM_STATUS="$BATS_TEST_TMPDIR/npm-status"
    export NPM_REQUESTS="$BATS_TEST_TMPDIR/npm-requests"
    export NPM_HANDLER="$REPO_ROOT/tests/test_helper/npm-registry-response.bash"
    printf '200\n' > "$NPM_STATUS"
    : > "$NPM_REQUESTS"
    jq -n '
        ["1.9.9", "1.20.9", "1.20.10", "1.99.0-beta.1", "1.99.0+build", "2.5.0"] |
        {
            name: "opencode-ai",
            "dist-tags": {latest: "2.5.0"},
            versions: (map({key: ., value: {name: "opencode-ai", version: .}}) | from_entries)
        } |
        .versions["1.20.10"].deprecated = "Fixture: still eligible under existing policy"
    ' > "$NPM_RESPONSE"
    # socat reports the kernel-assigned port before accepting any connections.
    # Expand NPM_HANDLER in socat's child shell, preserving spaces in its path.
    # shellcheck disable=SC2016
    socat -d -d TCP4-LISTEN:0,bind=127.0.0.1,reuseaddr,fork \
        SYSTEM:'exec bash "$NPM_HANDLER"' \
        > "$BATS_TEST_TMPDIR/npm-server.out" 2> "$BATS_TEST_TMPDIR/npm-server.log" 3>&- &
    NPM_PID=$!
    local attempt port
    for ((attempt = 0; attempt < 100; attempt++)); do
        port="$(sed -nE 's/.*listening on AF=2 127\.0\.0\.1:([0-9]+)$/\1/p' "$BATS_TEST_TMPDIR/npm-server.log")"
        if [[ -n "$port" ]]; then
            export NPM_URL="http://127.0.0.1:$port/"
            return 0
        fi
        kill -0 "$NPM_PID" 2>/dev/null || break
        sleep 0.05
    done
    cat "$BATS_TEST_TMPDIR/npm-server.log" >&2
    stop_npm_fixture
    return 1
}

stop_npm_fixture() {
    if [[ -n "${NPM_PID:-}" ]]; then
        kill "$NPM_PID" 2>/dev/null || true
        wait "$NPM_PID" 2>/dev/null || true
        unset NPM_PID
    fi
}

setup_native_opencode() {
    setup_opencode_make
    local binary
    if command -v asdf >/dev/null 2>&1; then
        binary="$(ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli)" || return
    else
        binary="$(command -v updatecli)" || return
    fi
    test -x "$binary" || return
    ln -s "$binary" "$OPENCODE_REPO/bin/updatecli"
    export HOME="$BATS_TEST_TMPDIR/opencode-home"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
    mkdir -p "$HOME" "$OPENCODE_REPO/updatecli.d"
    export OPENCODE_MANIFEST="$OPENCODE_REPO/updatecli.d/opencode.yaml"
    cp "$REPO_ROOT/updatecli.d/opencode.yaml" "$OPENCODE_MANIFEST"
    start_npm_fixture || return
    grep -Fq 'url: https://registry.npmjs.org/' "$OPENCODE_MANIFEST" || return
    sed -i "s|https://registry.npmjs.org/|$NPM_URL|" "$OPENCODE_MANIFEST"
    sed -i 's/^ARG OPENCODE_VERSION=.*/ARG OPENCODE_VERSION=1.2.3/' "$OPENCODE_REPO/Dockerfile.OpenCode"
    printf '\n# unrelated dirty edit\nARG OPENCODE_VERSION_EXTRA=keep-me\n' >> "$OPENCODE_REPO/Dockerfile.OpenCode"
    printf '\n# unrelated base-image edit\n' >> "$OPENCODE_REPO/Dockerfile"
    local file
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf 'existing owner backup: %s\n' "$file" > "$OPENCODE_REPO/$file.backup"
    done
    export OTEL_TRACES_EXPORTER=none
    cd "$OPENCODE_REPO" || return
}

snapshot_opencode_fixture() {
    export OPENCODE_BEFORE="$BATS_TEST_TMPDIR/opencode-before"
    cp -a "$OPENCODE_REPO" "$OPENCODE_BEFORE"
}

assert_opencode_fixture_unchanged() {
    diff -r "$OPENCODE_BEFORE" "$OPENCODE_REPO"
}

assert_npm_requested() {
    grep -Fx 'GET /opencode-ai HTTP/1.1' "$NPM_REQUESTS"
}

assert_native_opencode_failure() {
    snapshot_opencode_fixture
    run make --no-print-directory -s upgrade-opencode
    assert_failure
    assert_opencode_fixture_unchanged
}
