new_history() {
    unset ASDF_SVU_VERSION
    local var
    while read -r var; do unset "$var"; done < <(git rev-parse --local-env-vars)
    export HOME="$BATS_TEST_TMPDIR/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    export GIT_ALLOW_PROTOCOL=
    mkdir -p "$HOME" "$BATS_TEST_TMPDIR/repo/scripts/ci"
    cd "$BATS_TEST_TMPDIR/repo" || return
    git init -q --template= -b main
    git config user.name Fixture
    git config user.email fixture@example.invalid
    git commit -q --allow-empty -m historical
    boundary=$(git rev-parse HEAD)
    cp "$REPO_ROOT/scripts/validate-commit-message.sh" scripts/
    cp "$REPO_ROOT"/scripts/ci/*.sh scripts/ci/
    sed -i "s/8decb626a8cf06bd7b9b1b84159ac0bc262ae687/$boundary/" scripts/ci/push-range.sh
    request="$BATS_TEST_TMPDIR/request"
}

push_batch() {
    local bump args
    before=$(git rev-parse HEAD)
    commits=()
    for bump do
        args=()
        if [[ $bump != missing ]]; then
            args=(-m "Release-Bump: $bump")
        fi
        git commit -q --allow-empty -m "docs: $bump" "${args[@]}"
        commits+=("$(git rev-parse HEAD)")
    done
    after=$(git rev-parse HEAD)
    jq -n --arg before "$before" --arg after "$after" '{
        event:"push",repository:"cwimmer/devcontainer",ref:"refs/heads/main",
        $before,$after,created:false,deleted:false,forced:false,mode:"preview",
        tags:[],activation:null,prior_release:null,predecessors:[],disposition:null
    }' > "$request"
    if [[ -f $request.history ]]; then
        change_request ". + $(cat "$request.history")"
        snapshot_tags
    fi
}

seed_release() {
    push_batch patch
    jq '{mode:"active",activation:{before,after}}' "$request" > "$request.history"
    if [[ $1 != v1.0.0 ]]; then
        complete_release v1.0.0
        push_batch minor
    fi
    complete_release "$@"
}

complete_release() {
    if [[ ${2-} == annotated ]]; then
        git tag -a "$1" -m release
    else
        git tag "$1"
    fi
    jq --arg tag "$1" --arg sha "$(git rev-parse HEAD)" \
        '.prior_release={$tag,$sha}' "$request.history" > "$request.next"
    mv "$request.next" "$request.history"
}

change_request() {
    jq "$1" "$request" > "$request.next"
    mv "$request.next" "$request"
}

snapshot_tags() {
    git show-ref --tags > "$request.refs" || [[ $? == 1 ]]
    jq -R -s 'split("\n") | map(select(length>0) | split(" ") | {oid:.[0],ref:.[1]})' \
        "$request.refs" > "$request.tags"
    jq --slurpfile tags "$request.tags" '.tags=$tags[0]' "$request" > "$request.next"
    mv "$request.next" "$request"
}

preceding() {
    change_request ".predecessors += [{outcome:\"$1\",before:\"$2\",after:\"$3\"}]"
}

preview() {
    run --separate-stderr bash scripts/ci/version-preview.sh < "$request"
}

run_adapter() {
    local bin="$BATS_TEST_TMPDIR/discovery"
    export GITHUB_EVENT_PATH="$BATS_TEST_TMPDIR/event" GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary"
    export GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_SHA="$after"
    export GITHUB_REPOSITORY=cwimmer/devcontainer VALIDATION_OUTCOME=success
    export DISCOVERY="$BATS_TEST_TMPDIR/discovery.log" SCENARIO="$1"
    mkdir -p "$bin"
    ln -sf "$(command -v git)" "$bin/real-git"
    : > "$DISCOVERY"
    : > "$GITHUB_STEP_SUMMARY"
    jq '{repository:{full_name:.repository},ref,before,after,created,deleted,forced}' "$request" > "$GITHUB_EVENT_PATH"
    case $1 in
        validation_failed) VALIDATION_OUTCOME=failure ;;
        wrong_sha) GITHUB_SHA=$before ;;
        wrong_event_sha) jq '.after=.before' "$GITHUB_EVENT_PATH" > "$bin/event"; GITHUB_EVENT_PATH="$bin/event" ;;
        wrong_repository) GITHUB_REPOSITORY=other/repo ;;
        pull_request|workflow_dispatch) GITHUB_EVENT_NAME=$1 ;;
    esac
    cat > "$bin/git" <<'STUB'
#!/usr/bin/env bash
[[ $1 == ls-remote ]] || exec "${0%/*}/real-git" "$@"
echo "$*" >> "$DISCOVERY"
case $SCENARIO in
    failed_advertisement) exit 1 ;;
    partial) printf '%s\trefs/tags/alias\n' "$GITHUB_SHA"; exit 1 ;;
    changed) printf '%s\trefs/tags/v1.0.0\n' "$GITHUB_SHA" ;;
    hostile)
        echo '::warning::evil' >&2
        printf '%s\trefs/tags/<img>```evil\n' "$GITHUB_SHA" ;;
    malformed) echo 'bad row' ;;
esac
STUB
    chmod +x "$bin/git"
    run --separate-stderr env PATH="$bin:$PATH" bash scripts/ci/preview-push.sh
}

snapshot_fixture() {
    git show-ref --head
    find . "$HOME" -printf '%m %p %l\n' | LC_ALL=C sort
    find . "$HOME" -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
}

protected_preview() {
    local bin="$BATS_TEST_TMPDIR/deny" tool
    local -x RECORDS_DIR="$HOME/records" GITHUB_OUTPUT="$HOME/output" GITHUB_STEP_SUMMARY="$HOME/summary"
    mkdir -p "$RECORDS_DIR"
    touch "$GITHUB_OUTPUT" "$GITHUB_STEP_SUMMARY"
    mkdir -p "$bin"
    ln -sf "$(command -v git)" "$bin/real-git"
    # Both svu and the trailer parser clear the environment. Locate the log via PATH.
    cat > "$bin/deny" <<'DENY'
#!/usr/bin/env bash
bin=${0%/*}
if [[ ${0##*/} == git ]]; then
    case "$*" in
        "cat-file "*|"rev-list "*|"merge-base "*|"rev-parse "*|"for-each-ref "*|\
        "-C / interpret-trailers --parse"|"-c log.showSignature=false rev-parse --show-toplevel"|\
        "-c log.showSignature=false -c versionsort.suffix=- tag --sort=-version:refname")
            exec "$bin/real-git" "$@" ;;
    esac
fi
echo "${0##*/} $*" >> "$bin/log"
exit 99
DENY
    chmod +x "$bin/deny"
    for tool in git gh curl wget ssh scp rsync docker podman crane skopeo oras cosign \
        npm pip pip3 apt apt-get make updatecli goreleaser; do
        ln -sf deny "$bin/$tool"
    done
    : > "$bin/log"
    chmod -R a-w . "$HOME"
    snapshot_fixture > "$bin/before"
    PATH="$bin:$PATH" preview
    snapshot_fixture > "$bin/after"
    chmod -R u+w . "$HOME"
}

assert_read_only() {
    local bin="$BATS_TEST_TMPDIR/deny"
    diff -u "$bin/before" "$bin/after"
    diff -u /dev/null "$bin/log"
}
