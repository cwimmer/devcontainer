#!/usr/bin/env bats
# Fixture functions populate the shared case variables.
# shellcheck disable=SC2154

load 'test_helper/common'
load 'test_helper/native-ci'
load 'test_helper/version-preview'
load 'test_helper/runner-server-go'
load 'test_helper/release'
load_bats_helpers
bats_require_minimum_version 1.5.0

setup() {
    release_setup
}

@test "release fixture confines transport to the seeded bare repository" {
    (
        scenario transport
        run git ls-remote --refs origin refs/heads/main
        assert_success
        assert_output "$tip"$'\t'refs/heads/main
        git init -q --template= -b main "$BATS_TEST_TMPDIR/second"
        cd "$BATS_TEST_TMPDIR/second"
        git fetch --no-tags --no-recurse-submodules --refmap= \
            https://github.com/cwimmer/devcontainer.git refs/heads/main
        assert_equal "$(git rev-parse FETCH_HEAD)" "$tip"
        git tag disposable FETCH_HEAD
        git push https://github.com/cwimmer/devcontainer.git refs/tags/disposable
        run git ls-remote --refs --tags https://github.com/cwimmer/devcontainer.git
        assert_success
        assert_output "$tip"$'\t'refs/tags/disposable
        assert_equal "${GIT_ALLOW_PROTOCOL-unset}" ""

        cp "$GIT_TRANSPORT_LOG" "$D/expected-transports"
        local target
        for target in https://example.invalid/other.git ssh://example.invalid/repo \
            "$BATS_TEST_TMPDIR/second" ext::unexpected; do
            run git ls-remote --refs "$target" refs/heads/main
            assert_failure 98
            git remote add origin "$target"
            run git ls-remote --refs origin refs/heads/main
            assert_failure 98
            git remote remove origin
        done
        diff -u "$D/expected-transports" "$GIT_TRANSPORT_LOG"
    )
}

@test "isolated real svu increments without accessing the fixture remote" {
    (
        scenario calculator
        PATH="${REAL_GIT%/*}:$PATH" protected_preview
        assert_success
        jq -e '.proposed_version=="v1.3.0"' <<< "$output"
        assert_read_only
        test ! -s "$GIT_TRANSPORT_LOG"
    )
}

@test "activity preserves the original multi-commit boundary" {
    (
        scenario two_pages
        run cli release-evidence collect
        assert_success
        jq -e --arg b "$before" --arg a "$after" '
          .pushes[-1] | .before==$b and .after==$a and .run.run_attempt==2 and
          .timestamp=="2026-12-30T15:52:29Z" and (.activity_id|tostring)=="9007199254741003" and
          (.run.id|tostring)=="9007199254740993" and
          [.run.attempts[].run_attempt]==[1,2] and
          .run.attempts[-1].jobs[1].name=="build" and
          (.run.attempts[-1].jobs[0] |
              (.id|tostring)=="9007199254749982" and
              .name=="trusted (arm64, ubuntu-24.04-arm)" and .steps[0].conclusion=="success")
        ' "$D/evidence.json"
        jq -e --arg b "$before" --arg a "$after" '
          .head==$a and .activation.after==$b and .tags==[] and
          [.pushes[].after]==[$b,$a] and
          (.event | .before==$b and .after==$a and .event=="push" and .forced==false)
        ' "$D/evidence.json"
    )
}

@test "incomplete discovery never becomes empty history" {
    local fault diagnostic
    for fault in cursor_cycle lost_page missing_run duplicate_run forced gap shallow tag_drift \
        missing_timestamp contradictory_timestamp incomplete_jobs duplicate_job mismatched_attempt foreign_run; do (
        scenario "$fault"
        case $fault in
            cursor_cycle|lost_page) run cli release-evidence collect "$activation_after" ;;
            *) run cli release-evidence collect ;;
        esac
        assert_failure
        # A missing collector or an unexpected mock call must not satisfy RED.
        case $fault in
            cursor_cycle) diagnostic='pagination cursor' ;;
            lost_page) diagnostic='missing pagination page' ;;
            missing_run|duplicate_run|foreign_run) diagnostic='matching workflow run' ;;
            forced) diagnostic='invalid Activity chain' ;;
            gap) diagnostic='gap in Activity chain' ;;
            shallow) diagnostic='shallow checkout' ;;
            tag_drift) diagnostic='tag inventory disagrees' ;;
            *timestamp) diagnostic='Activity timestamp' ;;
            incomplete_jobs) diagnostic='incomplete jobs pagination' ;;
            duplicate_job) diagnostic='duplicate job ID across attempts' ;;
            mismatched_attempt) diagnostic='invalid attempt' ;;
        esac
        assert_output --partial "$diagnostic"
        test ! -e "$D/evidence.json"
    ); done
}

@test "retry walks through current main and retains a queued later push" {
    (
        scenario later
        run cli release-evidence collect
        assert_success
        local direct
        direct=$(git rev-parse refs/tags/v1.0.0)
        [[ $direct != "$activation_after" ]]
        jq -e --arg tip "$tip" --arg original "$after" --arg oid "$direct" '
            .tags==[{ref:"refs/tags/v1.0.0",$oid}] and
            .head==$tip and .event.after==$original and .pushes[-2].after==$original and
            (.pushes[-1] | .after==$tip and .run.status=="queued" and .run.attempts[0].jobs==[])
        ' "$D/evidence.json"
    )
}

@test "verified starting boundary does not require expired earlier jobs" {
    (
        scenario verified_boundary
        run cli release-evidence collect "$activation_after"
        assert_success
        jq -e --arg b "$before" --arg a "$after" '
            (.pushes|length)==1 and (.pushes[0] | .before==$b and .after==$a)
        ' "$D/evidence.json"
    )
}

@test "a queued predecessor retry preserves completed attempt evidence" {
    (
        scenario earlier_queued_retry
        run cli release-evidence collect
        assert_success
        jq -e --arg sha "$activation_after" '
            .pushes[0] | .after==$sha and .run.status=="queued" and
            (.run.attempts | length==2 and
                (.[0] | .status=="completed" and .conclusion=="failure" and (.jobs|length)==1) and
                (.[1] | .status=="queued" and .jobs==[]))
        ' "$D/evidence.json"
    )
}

@test "a blank Link cannot terminate an otherwise sufficient Activity page" {
    (
        scenario blank_activity_link
        run cli release-evidence collect "$activation_after"
        assert_failure 2
        assert_output --partial 'activity pagination Link'
        test ! -e "$D/evidence.json"
    )
}

@test "an Activity Link to a later last page requires a continuation" {
    (
        scenario activity_last_without_next
        run cli release-evidence collect "$activation_after"
        assert_failure 2
        assert_output --partial 'activity pagination Link'
        test ! -e "$D/evidence.json"
    )
}

@test "completed attempts cannot contain active jobs" {
    (
        scenario active_job_in_completed_attempt
        run cli release-evidence collect
        assert_failure 2
        assert_output --partial 'invalid or missing jobs for attempt 1'
        test ! -e "$D/evidence.json"
    )
}

@test "completed jobs cannot contain active steps" {
    (
        scenario active_step_in_completed_job
        run cli release-evidence collect
        assert_failure 2
        assert_output --partial 'invalid or missing jobs for attempt 1'
        test ! -e "$D/evidence.json"
    )
}

@test "C cannot fold validated B after A recovers" {
    scenario recovered_A_blocked_B
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" --arg b "$B" '
        .blocker=={after:$b,run_id:81,reason:"blocked_predecessor"} and
        .predecessors==[{before:$a,after:$b,outcome:"awaiting_publication"}]
    ' <<< "$output"
}

@test "a queued failed-push retry cannot deadlock a running successor" {
    scenario queued_retry_of_failed_A
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"
}

@test "zero writes alone never convert an authority block into failed checks" {
    scenario zero_authority_block
    run cli release-evidence classify
    assert_success
    jq -e '.predecessors[0].outcome=="awaiting_publication" and .blocker!=null' <<< "$output"
}

@test "admitted cancellation before armed carries a valid minor forward" {
    scenario admitted_cancel_before_arm
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"
    preview_classified_push "$output"
    assert_success
    jq -e '.proposed_version=="v1.1.0" and .winning_declaration=="minor"' <<< "$output"
}

@test "a successor running before its queued predecessor stops on pending evidence" {
    scenario queued_predecessor
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" '.blocker.after==$a and .predecessors[0].outcome=="pending"' <<< "$output"
}

@test "cancelling a blocked gate preserves its validated release" {
    scenario cancelled_blocked_B
    run cli release-evidence classify
    assert_success
    jq -e --arg b "$B" '.blocker.after==$b and .predecessors[-1].outcome=="awaiting_publication"' <<< "$output"
}

@test "an interrupted readiness gate is still awaiting publication" {
    scenario interrupted_readiness
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" '.blocker.after==$a and .predecessors[0].outcome=="awaiting_publication"' <<< "$output"
}

@test "a partial successor owns the range before a failed ancestor retry can claim it" {
    scenario partial_successor
    run cli release-evidence classify
    assert_success
    jq -e --arg b "$B" '.blocker.after==$b and .blocker.run_id==81 and .disposition==null' <<< "$output"
}

@test "an invalid failed push is recognized from its full original range" {
    scenario invalid_ancestor
    run cli release-evidence classify
    assert_success
    jq -e --arg b "$activation_before" --arg a "$A" '
        .blocker==null and .predecessors==[{before:$b,after:$a,outcome:"invalid_messages"}]
    ' <<< "$output"
    preview_classified_push "$output"
    assert_success
    jq -e --arg bad "$A" '
        .proposed_version=="v1.1.0" and .winning_declaration=="minor" and .invalid_ancestor_shas==[$bad]
    ' <<< "$output"
}

@test "a historical retry keeps the first release covering its original push" {
    scenario first_covering_release
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" --arg b "$B" --arg before "$activation_before" '
        .blocker==null and .disposition=={kind:"included",tag:"v1.1.0",sha:$b,$before,after:$a}
    ' <<< "$output"
}

@test "a completed original push replays its own release before later completions" {
    scenario first_covering_release
    fixture_fact "$A" complete completed verified '[]' v1.0.1
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" --arg before "$activation_before" '
        .blocker==null and .predecessors==[] and
        .disposition=={kind:"completed",tag:"v1.0.1",sha:$a,$before,after:$a}
    ' <<< "$output"
}

@test "a contradictory completion cannot conceal a competing write claim" {
    scenario first_covering_release
    fixture_fact "$A" uncertain unresolved possible_write
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
    [[ $stderr == *"$A, run 72"* ]]
}

@test "only the matching original can continue with its partial proposal" {
    scenario partial_successor
    fixture_fact "$A" partial unresolved possible_write
    fixture_run "$B" 81 8 1 queued
    fixture_run "$tip" 92 9 1 queued
    fixture_fact "$B" unknown blocked pending
    fixture_fact "$tip" unknown blocked pending
    cli release-evidence collect
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .disposition==null and .predecessors==[]' <<< "$output"
}

@test "zero-write failure claims require matching Actions evidence" {
    local fault
    for fault in contradictory_zero missing_fact missing_validation conflicting_write_history; do (
        scenario "$fault"
        run cli release-evidence classify
        assert_success
        jq -e --arg a "$A" '.blocker.after==$a and .predecessors[0].outcome=="pending"' <<< "$output"
    ); done
}

@test "a denied retry cannot erase an admitted terminal zero-write failure" {
    scenario retained_ready_failed_writer
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"
}

@test "a definitive no-send proof does not erase a verified admission block" {
    scenario denied_retry_of_failed_writer
    run cli release-evidence classify
    assert_success
    jq -e '.blocker.reason=="stale" and .predecessors[0].outcome=="awaiting_publication"' <<< "$output"
}

@test "a failed retry cannot erase a successful validation that was blocked" {
    scenario failed_retry_after_block
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" '.blocker.after==$a and .predecessors[0].outcome=="awaiting_publication"' <<< "$output"
}

@test "offline validation errors abort classification without emitting a result" {
    scenario invalid_ancestor
    sed -i "s/^readonly boundary=.*/readonly boundary=1111111111111111111111111111111111111111/" \
        "$CI_SCRIPTS/push-range.sh"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
    [[ $stderr == *'cannot revalidate original predecessor range'* && $stderr == *"$A, run 72"* ]]
}
