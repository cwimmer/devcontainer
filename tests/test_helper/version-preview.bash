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
