#!/usr/bin/env bats
# push_batch sets before and after in the disposable repository.
# shellcheck disable=SC2154
load ../test_helper/common
load ../test_helper/native-ci
load ../test_helper/version-preview
load_bats_helpers

@test "publisher verifies 14 registry tags and the matching annotated Git tag" {
    new_history
    seed_release v1.0.0 annotated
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
    bash scripts/ci/release.sh "$REG"
    assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
    cmp "$REG/tags" "$REG/manifest.writes"
    assert_equal "$(git --git-dir="$BATS_TEST_TMPDIR/origin" rev-parse 'v1.0.1^{}')" "$after"
    assert_equal "$(git cat-file -t v1.0.1)" tag
}
