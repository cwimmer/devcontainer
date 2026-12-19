final_individual_cases() {
    cat <<'CASES'
golang|https://go.dev/VERSION?m=text|Dockerfile|GOLANG_VERSION|1.2.3|9.8.7
kubectl|https://dl.k8s.io/release/stable.txt|Dockerfile|KUBECTL_VERSION|1.2.3|9.8.7
nodejs|https://nodejs.org/dist/index.json|Dockerfile.OpenCode|NODE_MAJOR|1|9
CASES
}

start_final_release_fixture() {
    stop_final_release_fixture
    command -v socat >/dev/null 2>&1 || return
    export FINAL_HANDLER="$REPO_ROOT/tests/test_helper/release-response.bash"
    : > "$FINAL_REQUESTS"
    # Expand the handler path in the child shell, preserving spaces.
    # shellcheck disable=SC2016
    socat -d -d -T 5 TCP4-LISTEN:0,bind=127.0.0.1,reuseaddr,fork \
        SYSTEM:'exec bash "$FINAL_HANDLER"' \
        > "$FINAL_RESPONSE.server.out" 2> "$FINAL_RESPONSE.server.log" 3>&- &
    export FINAL_PID=$!
    local attempt port
    for ((attempt = 0; attempt < 100; attempt++)); do
        port="$(sed -nE 's/.*listening on AF=2 127\.0\.0\.1:([0-9]+)$/\1/p' "$FINAL_RESPONSE.server.log")"
        if [[ -n "$port" ]]; then
            export FINAL_URL="http://127.0.0.1:$port/release"
            return 0
        fi
        kill -0 "$FINAL_PID" 2>/dev/null || break
        sleep 0.05
    done
    cat "$FINAL_RESPONSE.server.log" >&2
    stop_final_release_fixture
    return 1
}

stop_final_release_fixture() {
    if [[ -n "${FINAL_PID:-}" ]]; then
        kill "$FINAL_PID" 2>/dev/null || true
        wait "$FINAL_PID" 2>/dev/null || true
        unset FINAL_PID
    fi
}

setup_native_final_individual() {
    if [[ -z "${FINAL_NATIVE_BINARY:-}" ]]; then
        if command -v asdf >/dev/null 2>&1; then
            FINAL_NATIVE_BINARY="$(ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli)" || return
        else
            FINAL_NATIVE_BINARY="$(command -v updatecli)" || return
        fi
        export FINAL_NATIVE_BINARY
    fi
    test -x "$FINAL_NATIVE_BINARY" || return
    setup_github_latest_make "$1" || return
    ln -s "$FINAL_NATIVE_BINARY" "$GITHUB_LATEST_REPO/bin/updatecli" || return
    local tool url file arg old expected
    while IFS='|' read -r tool url file arg old expected; do
        [[ "$tool" == "$1" ]] && break
    done < <(final_individual_cases)
    test "$tool" = "$1" || return
    export FINAL_FILE="$file" FINAL_ARG="$arg" FINAL_OLD="$old"
    export FINAL_MANIFEST="$GITHUB_LATEST_REPO/updatecli.d/$1.yaml"
    export FINAL_RESPONSE="$GITHUB_LATEST_REPO.response"
    export FINAL_REQUESTS="$GITHUB_LATEST_REPO.requests"
    mkdir -p "$GITHUB_LATEST_REPO/updatecli.d" || return
    cp "$REPO_ROOT"/updatecli.d/*.yaml "$GITHUB_LATEST_REPO/updatecli.d/" || return
    grep -Fxq "      file: $url" "$FINAL_MANIFEST" || return
    case "$1" in
        golang) printf 'go9.8.7\ntime 2026-12-01T00:00:00Z\n' > "$FINAL_RESPONSE" ;;
        kubectl) printf 'v9.8.7\n' > "$FINAL_RESPONSE" ;;
        nodejs) printf '%s\n' '[{"version":"v9.8.7","lts":false},{"version":"v99.0.0","lts":"Example"}]' > "$FINAL_RESPONSE" ;;
    esac
    start_final_release_fixture || return
    sed -i "s|$url|$FINAL_URL|" "$FINAL_MANIFEST" || return
    sed -i "s/^ARG $arg=.*/ARG $arg=$old/" "$GITHUB_LATEST_REPO/$file" || return
    for file in Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2; do
        printf '\n# unrelated dirty edit: %s\nARG %s_EXTRA=keep-me\n' "$file" "$arg" >> "$GITHUB_LATEST_REPO/$file"
        if [[ "$file" != "$FINAL_FILE" ]]; then
            if grep -q "^ARG $arg=" "$GITHUB_LATEST_REPO/$file"; then
                sed -i "s/^ARG $arg=.*/ARG $arg=wrong-file-keep/" "$GITHUB_LATEST_REPO/$file"
            else
                printf 'ARG %s=wrong-file-keep\n' "$arg" >> "$GITHUB_LATEST_REPO/$file"
            fi
        fi
        if [[ "$2" == present ]]; then
            printf 'owner backup: %s\n' "$file" > "$GITHUB_LATEST_REPO/$file.backup"
        fi
    done
    export HOME="$GITHUB_LATEST_REPO.home"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
    mkdir -p "$HOME" || return
    unset GITHUB_TOKEN GH_TOKEN UPDATECLI_GITHUB_TOKEN
    export OTEL_TRACES_EXPORTER=none
    cd "$GITHUB_LATEST_REPO" || return
}

assert_final_individual_rejected() {
    snapshot_github_latest_fixture
    run updatecli pipeline diff --config "$FINAL_MANIFEST" \
        --disable-changelog --disable-version-check
    assert_failure
    assert_github_latest_fixture_unchanged
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"
    assert_failure
    assert_github_latest_fixture_unchanged
}

assert_final_individual_version() {
    snapshot_github_latest_fixture
    run updatecli pipeline diff --config "$FINAL_MANIFEST" \
        --disable-changelog --disable-version-check
    assert_success
    assert_output --partial "-ARG $FINAL_ARG=$FINAL_OLD"
    assert_github_latest_fixture_unchanged
    local expected attempt
    expected="$(mktemp -d "$BATS_TEST_TMPDIR/final-expected.XXXXXX")" || return
    cp -a "$GITHUB_LATEST_BEFORE/." "$expected/" || return
    sed -i "s/^ARG $FINAL_ARG=.*/ARG $FINAL_ARG=$1/" "$expected/$FINAL_FILE" || return
    for ((attempt = 0; attempt < ${2:-1}; attempt++)); do
        run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"
        assert_success
        diff -r "$expected" "$GITHUB_LATEST_REPO"
    done
    grep -Fxq 'GET /release HTTP/1.1' "$FINAL_REQUESTS"
}
