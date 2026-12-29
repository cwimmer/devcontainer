#!/usr/bin/env bats

load 'test_helper/common'
# shellcheck source=tests/test_helper/version-preview.bash
source "$BATS_TEST_DIRNAME/test_helper/version-preview.bash"
load_bats_helpers
bats_require_minimum_version 1.5.0

assert_refused() {
    assert_failure "$1"
    jq -se 'length==1 and (.[0] | .status=="refused" and .proposed_version==null
        and (.refusal_reason | type=="string"))' <<<"$output"
    [[ -n $stderr ]]
}

@test "first push validates major without incrementing activation" {
    new_history
    push_batch major patch
    change_request '.mode="activate" | .activation={before,after}'
    preview
    assert_success
    jq -e '.status=="preview" and .winning_declaration=="major" and
      .prior_release==null and .proposed_version=="v1.0.0"' <<<"$output"
    change_request 'del(.tags)'
    preview
    assert_refused 2
}

@test "repeated hypothetical pushes retain the smallest winning SHA and ignore aliases" {
    new_history
    push_batch minor patch minor
    for name in other v1 v1.2 v1.2.3-rc1 v01.2.3 v1.02.3 v1.2.03 v1.2.3+build; do
        git tag "$name"
    done
    snapshot_tags
    winner=$(printf '%s\n' "${commits[0]}" "${commits[2]}" | LC_ALL=C sort | head -1)
    preview
    assert_success
    jq -e --arg winner "$winner" --slurpfile req "$request" '. == ($req[0] |
        {mode,repository,ref,before,after,status:"preview",winning_sha:$winner,
         winning_declaration:"minor",prior_release:null,proposed_version:"v1.0.0",
         unresolved_predecessor:null,refusal_reason:null,invalid_ancestor_shas:[]})' <<<"$output"
    first=$output
    preview
    assert_success
    assert_output "$first"
}

@test "invalid declarations through the last commit refuse activation without a partial winner" {
    new_history
    push_batch major missing missing
    change_request '.mode="activate" | .activation={before,after}'
    preview
    assert_refused 1
    jq -e --arg a "${commits[1]}" --arg b "$after" '.winning_sha==null and
        .winning_declaration==null and (.invalid_ancestor_shas|sort)==([$a,$b]|sort)' <<<"$output"
}

@test "invalid SHA lists larger than one command argument survive refusal intact" {
    new_history
    push_batch patch
    seq -f '%040g' 1 4096 > "$BATS_TEST_TMPDIR/expected"
    cat >> scripts/ci/push-range.sh <<'BASH'
validate_range() {
    cp "$BATS_TEST_TMPDIR/expected" "$4/invalid"
    return 1
}
BASH
    preview
    assert_refused 1
    jq -e --rawfile expected "$BATS_TEST_TMPDIR/expected" '
        .refusal_reason=="invalid_messages" and
        .invalid_ancestor_shas==($expected | split("\n")[:-1])' <<<"$output"
}

@test "two merges validate shared side history once, including invalid side commits and winning merge" {
    new_history
    # shellcheck disable=SC2016 # Expand inside the fixture validator.
    sed -i '2i printf "%s\\n" "$3" >> "$BATS_TEST_TMPDIR/seen"' scripts/validate-commit-message.sh
    git checkout -q --detach
    push_batch minor patch
    shared=${commits[0]}
    side=$after
    git checkout -q --detach "$shared"
    push_batch minor
    other=$after
    git checkout -q main
    push_batch patch
    git merge -q --no-ff "$side" -m $'feat: merge side\n\nRelease-Bump: patch'
    git merge -q --no-ff "$other" -m $'feat: merge other\n\nRelease-Bump: major'
    tip=$(git rev-parse HEAD)
    change_request ".after=\"$tip\""
    preview
    assert_success
    jq -e '.winning_sha==.after and .winning_declaration=="major"' <<<"$output"
    diff <(git rev-list "$before..$tip" | sort) <(sort "$BATS_TEST_TMPDIR/seen")
    git checkout -q --detach "$shared"
    push_batch missing
    bad=$after
    git checkout -q main
    git merge -q --no-ff "$bad" -m $'feat: merge bad\n\nRelease-Bump: major'
    change_request ".before=\"$boundary\" | .after=\"$(git rev-parse HEAD)\""
    preview
    assert_refused 1
    jq -e --arg bad "$bad" '.invalid_ancestor_shas==[$bad] and .winning_sha==null' <<<"$output"
}

@test "only one typed original main push with distinct full commit IDs qualifies" {
    new_history
    push_batch patch
    cp "$request" "$request.orig"
    for filter in '.created=true' '.deleted=true' '.forced=true' '.created="false"' \
        '.event="workflow_dispatch"' '.ref="refs/heads/topic"' 'del(.forced)' \
        '.repository=[]' '.tags={}' '.predecessors=null' '.before=.after' \
        '.before="0"*40' '.after="0"*40' '.before="a"*40' '.after="a"*40' \
        '.before |= .[:9]' '.after |= .[:9]' 'del(.before)' 'del(.after)' '.,.' 'empty'; do
        jq "$filter" "$request.orig" > "$request"
        preview
        assert_refused 2
    done
}

@test "checkout, forward ancestry and boundary must agree" {
    new_history
    push_batch patch
    git checkout -q --detach "$boundary"
    preview
    assert_refused 2
    git checkout -q main
    divergent=$(git commit-tree -p "$boundary" -m divergent 'HEAD^{tree}')
    change_request ".before=\"$divergent\""
    preview
    assert_refused 2
    jq -e '.refusal_reason=="non_forward_history"' <<<"$output"
    root=$(git commit-tree -m orphan 'HEAD^{tree}')
    change_request ".before=\"$root\""
    preview
    assert_refused 2
    git merge -q --allow-unrelated-histories "$root" -m $'feat: join\n\nRelease-Bump: minor'
    change_request ".after=\"$(git rev-parse HEAD)\""
    preview
    assert_refused 2
}

@test "shallow, grafted and missing parent histories cannot bootstrap" {
    new_history
    push_batch minor patch
    echo "${commits[0]}" > .git/shallow
    preview
    assert_refused 2
    rm .git/shallow
    mkdir -p .git/info
    echo "$after $before" > .git/info/grafts
    preview
    assert_refused 2
    rm .git/info/grafts
    rm ".git/objects/${commits[0]:0:2}/${commits[0]:2}"
    preview
    assert_refused 2
}

@test "activation requires exact approval and active mode never bootstraps" {
    new_history
    push_batch patch
    change_request '.mode="activate" | .activation={before,after:.before}'
    preview
    assert_refused 2
    change_request '.mode="active" | .activation=null'
    preview
    assert_refused 2
    change_request '.mode="preview" | .prior_release={tag:"v1.0.0",sha:.before}'
    preview
    assert_refused 2
}

@test "annotated inventory compares direct OIDs before recording peeled commits" {
    new_history
    push_batch patch
    git tag -a v1.4.2 -m 'U24 release' HEAD
    oid=$(git rev-parse refs/tags/v1.4.2)
    sha=$(git rev-parse 'refs/tags/v1.4.2^{commit}')
    [[ $oid != "$sha" ]]
    snapshot_tags
    source scripts/ci/release-history.sh
    verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_equal "$(cat "$BATS_TEST_TMPDIR/releases")" $'v1.4.2\t'"$sha"
    change_request ".tags[0].oid=\"$sha\""
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
}

@test "duplicate, missing, extra, noncommit and unexpected canonical releases refuse bootstrap" {
    new_history
    push_batch patch
    git tag v1.0.0
    preview
    assert_refused 2
    snapshot_tags
    preview
    assert_refused 2
    source scripts/ci/release-history.sh
    change_request '.tags += .tags'
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
    git tag -d v1.0.0
    change_request '.tags |= .[:1]'
    preview
    assert_refused 2
    git tag -a v1.0.0 -m tree 'HEAD^{tree}'
    snapshot_tags
    run --separate-stderr verify_inventory "$request" "$BATS_TEST_TMPDIR"
    assert_failure
}

@test "failed empty tag enumeration cannot enable bootstrap" {
    new_history
    push_batch patch
    export REAL_GIT
    REAL_GIT=$(command -v git)
    cat > "$BATS_TEST_TMPDIR/git" <<'BASH'
#!/usr/bin/env bash
[[ $1 != for-each-ref ]] || exit 128
exec "$REAL_GIT" "$@"
BASH
    chmod +x "$BATS_TEST_TMPDIR/git"
    export PATH="$BATS_TEST_TMPDIR:$PATH"
    preview
    assert_refused 2
}
