#!/usr/bin/env bats
# push_batch sets before and after in the disposable repository.
# shellcheck disable=SC2154,SC2030,SC2031
load ../test_helper/common
load ../test_helper/native-ci
load ../test_helper/version-preview
load_bats_helpers

setup() {
    bats_require_minimum_version 1.5.0
    # Resolve the local asdf shim before new_history isolates HOME.
    if [[ $(command -v svu) == */shims/svu ]]; then
        PATH="$(dirname "$(asdf which svu)"):$PATH"
    fi
    new_history
    push_batch missing
    seed_release v1.8.2 annotated
    push_batch patch
    export GIT_ALLOW_PROTOCOL=file GITHUB_SHA="$after" GITHUB_RUN_ID=100 GITHUB_RUN_NUMBER=10
    export CI_SCRIPTS="$PWD/scripts/ci"
    cp "$REPO_ROOT"/scripts/ci/*.jq scripts/ci/
    git init --bare -q "$BATS_TEST_TMPDIR/origin"
    git remote add origin "$BATS_TEST_TMPDIR/origin"
    git push -q --tags origin main
    registry_fixture
    jq --arg before "$before" '.before=$before' "$GITHUB_EVENT_PATH" > "$REG/push"
    export GITHUB_EVENT_PATH="$REG/push"
    for arch in amd64 arm64; do
        family_fixture "$arch"
        stage
        cp "$OUT/records-$arch.json" "$REG/"
    done
    : > "$REG/manifest.writes"
    repo=ghcr.io/cwimmer/devcontainer
}

event() {
    export GITHUB_REF="refs/heads/$1" GITHUB_SHA="$after"
    export GITHUB_WORKFLOW_REF="$GITHUB_REPOSITORY/.github/workflows/image-build.yaml@$GITHUB_REF"
    jq -n --arg before "$before" '{before:$before,after:env.GITHUB_SHA,ref:env.GITHUB_REF,
        created:($before=="0"*40),forced:false,deleted:false,repository:{full_name:env.GITHUB_REPOSITORY}}' > "$GITHUB_EVENT_PATH"
    if [[ $1 == main ]]; then git push -q origin HEAD:refs/heads/main; fi
    # Reuse staged fixture graphs; bind each index to this checkout.
    for arch in amd64 arm64; do
        jq 'map(.sha=env.GITHUB_SHA)' "$REG/$arch/records-$arch.json" > "$REG/records-$arch.json"
    done
}

publish() {
    local version=$1 tag suffix
    local tags=("$version" "${version%.*}" "${version%%.*}")
    if [[ $GITHUB_REF == refs/heads/main ]]; then tags+=(latest); fi
    {
        for tag in "${tags[@]}"; do
            for suffix in -opencode1 -opencode2 ''; do echo "$repo$suffix:$tag"; done
        done
    } > "$REG/expected"
    : > "$REG/tags"
    : > "$REG/manifest.writes"
    bash scripts/ci/release.sh "$REG"
    cmp "$REG/expected" "$REG/tags"
    cmp "$REG/expected" "$REG/manifest.writes"
    assert_equal "$(git --git-dir="$BATS_TEST_TMPDIR/origin" rev-parse "$version^{}")" "$after"
    assert_equal "$(git cat-file -t "$version")" tag
}

transition() {
    publish v1.8.3
    # The last U24 publisher had already populated the two legacy tags.
    cp "$REG/repos/devcontainer-opencode1/v1.8.3" "$REG/repos/devcontainer/opencode"
    cp "$REG/repos/devcontainer-opencode2/v1.8.3" "$REG/repos/devcontainer/opencode2"
    git branch v1
    push_batch major
    event main
    publish v2.0.0
    check_frozen_tags
}

check_frozen_tags() {
    cmp "$REG/repos/devcontainer-opencode1/v1.8.3" "$REG/repos/devcontainer/opencode"
    cmp "$REG/repos/devcontainer-opencode2/v1.8.3" "$REG/repos/devcontainer/opencode2"
}

@test "v1 creation validates the unreleased range only and rejects invalid ancestry or declarations before staging" {
    local zero=0000000000000000000000000000000000000000
    publish v1.8.3
    git switch -qc v1
    push_batch patch
    before=$zero
    event v1
    run bash scripts/ci/registry.sh check
    assert_failure
    git switch -q main
    push_batch major
    event main
    publish v2.0.0
    git switch -q --detach v1.8.3
    after=$(git rev-parse HEAD)
    before=$zero
    event v1
    : > "$REG/manifest.writes"
    bash scripts/ci/release.sh "$REG"
    [[ ! -s $REG/manifest.writes ]]
    push_batch patch
    before=$zero
    event v1
    run bash scripts/ci/validate-push.sh "$before" "$after" true
    assert_failure
    bash scripts/ci/registry.sh check
    GITHUB_WORKFLOW_REF=wrong run bash scripts/ci/registry.sh check
    assert_failure
    for edit in '.deleted=true' '.forced=true' '.created=false'; do
        jq "$edit" "$GITHUB_EVENT_PATH" > "$REG/invalid"
        GITHUB_EVENT_PATH="$REG/invalid" run bash scripts/ci/registry.sh check
        assert_failure
    done
    for file in "$OUT"/*/record.json; do
        jq '.sha=env.GITHUB_SHA' "$file" > "$REG/new"
        mv "$REG/new" "$file"
    done
    stage
    : > "$REG/manifest.writes"
    : > "$REG/blob.writes"
    for bump in missing minor major; do
        git switch -q --detach v1
        push_batch "$bump" patch
        before=$zero
        event v1
        run bash scripts/ci/registry.sh check
        assert_failure
        run stage
        assert_failure
    done
    git switch -q main
    push_batch patch
    before=$zero
    event v1
    run bash scripts/ci/registry.sh check
    assert_failure
    run stage
    assert_failure
    [[ ! -s $REG/manifest.writes && ! -s $REG/blob.writes ]]
}

inventory() {
    (cd "$REG/repos" && sha256sum -- */v* */latest devcontainer/opencode*)
}

@test "retained v1 advances independently, replays safely and recovers alongside main" {
    transition
    push_batch minor
    event main
    publish v2.1.0
    push_batch patch
    event main
    publish v2.1.1
    git switch -q v1
    git commit -q --allow-empty -m 'ci: enable v1 patches [skip ci]' -m 'Release-Bump: patch'
    push_batch patch
    event v1
    for package in "$REG"/repos/*; do cp "$package/v1.8.3" "$package/v1.7"; done
    inventory > "$REG/before"
    publish v1.8.4
    cp "$REG/expected" "$REG/previous"
    inventory > "$REG/after"
    grep -Ev '/v1(\.8)?$' "$REG/before" > "$REG/protected"
    (cd "$REG/repos" && sha256sum -c "$REG/protected")
    for package in "$REG"/repos/*; do
        cmp "$package/v1.8.4" "$package/v1"
        cmp "$package/v1.8.4" "$package/v1.8"
    done
    grep -E '/v(1\.8\.[34]|2\.1\.1)$' "$REG/after" >&3
    : > "$REG/manifest.writes"
    bash scripts/ci/release.sh "$REG"
    [[ ! -s $REG/manifest.writes ]]
    push_batch patch
    event v1
    LOSE_REPLY="$repo-opencode1:v1.8.5" run bash scripts/ci/release.sh "$REG"
    assert_failure
    assert_equal "$(cat "$REG/manifest.writes")" "$repo-opencode1:v1.8.5"
    local fix=$after old=$before
    git switch -q main
    push_batch patch
    event main
    publish v2.1.2
    git switch -q v1
    before=$old after=$fix
    event v1
    : > "$REG/manifest.writes"
    for arch in amd64 arm64; do
        jq 'map(.run_id="101")' "$REG/records-$arch.json" > "$REG/new"
        mv "$REG/new" "$REG/records-$arch.json"
    done
    GITHUB_RUN_ID=101 run bash scripts/ci/release.sh "$REG"
    assert_failure
    assert_output --partial 'Conflicting exact tag'
    [[ ! -s $REG/manifest.writes ]]
    event v1
    : > "$REG/tags"
    bash scripts/ci/release.sh "$REG"
    grep -v 'opencode1:v1.8.4' "$REG/previous" | sed 's/v1.8.4/v1.8.5/' > "$REG/retry"
    cmp "$REG/retry" "$REG/manifest.writes"
    cmp "$REG/retry" "$REG/tags"
    assert_equal "$(git rev-parse 'v1.8.5^{}')" "$fix"
    check_frozen_tags
}
