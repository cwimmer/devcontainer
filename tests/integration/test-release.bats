#!/usr/bin/env bats
# Fixture functions populate the shared case variables.
# shellcheck disable=SC2154

load '../test_helper/common'
load '../test_helper/native-ci'
load '../test_helper/version-preview'
load '../test_helper/runner-server-go'
load '../test_helper/release'
load_bats_helpers
bats_require_minimum_version 1.5.0

setup_file() {
    release_tools || return
    export RELEASE_WORKFLOW_PARSER
    RELEASE_WORKFLOW_PARSER=$(bash "$REPO_ROOT/scripts/ci/workflow-parser.sh" check)
}

setup() {
    cd "$REPO_ROOT" || return
    export RELEASE_TEST_ROOT="$BATS_TEST_TMPDIR" RELEASE_TEST_PATH="$PATH"
    # Exercise push-derived activation even when running outside Actions.
    export GITHUB_ACTIONS=true
}

@test "publisher verifies 14 registry tags and the v1.0.0 Git tag" {
    artifact_setup
    scenario activate_major
    publication_activation
    cli release-publish arm
    local n
    for n in {1..14}; do
        cli release-publish write "$n"
    done
    cli release-publish git
    assert_equal "$(wc -l < "$REG/tags")" 14
    assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$after"
    cmp "$REG/tags" "$REG/manifest.writes"
    cli release-publish outcome
    jq -e '.phase=="git-final" and .reason=="verified" and
        .proposal.id==901 and (.verified|length)==15' "$D/outcome.json"
}
