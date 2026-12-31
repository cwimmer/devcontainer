#!/usr/bin/env bats
# Fixture functions populate the shared case variables.
# Each BATS test runs in its own subshell.
# shellcheck disable=SC2154,SC2030,SC2031

load 'test_helper/common'
load 'test_helper/native-ci'
load 'test_helper/version-preview'
load 'test_helper/runner-server-go'
load 'test_helper/release'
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
}

@test "interrupted minor then two patches all keep their releases through hosted steps" {
    workflow_abc
    run run_push A 02 lost:01
    assert_failure
    run run_push B 03
    assert_failure
    assert_output --partial awaiting_publication
    run run_push A 04
    assert_success
    assert_output --partial v1.5.0
    run run_push C 05
    assert_failure
    assert_output --partial "$B"
    run run_push B 06
    assert_success
    assert_output --partial v1.5.1
    run run_push C 07
    assert_success
    assert_output --partial v1.5.2
    local version sha
    while read -r version sha; do
        assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse "$version^{}")" "$sha"
    done <<< "$(printf 'v1.5.0 %s\nv1.5.1 %s\nv1.5.2 %s\n' "$A" "$B" "$C")"
    cmp "$REG/repos/devcontainer-opencode1/latest" "$REG/repos/devcontainer/opencode"
    cmp "$REG/repos/devcontainer-opencode2/latest" "$REG/repos/devcontainer/opencode2"
    assert_equal "$(wc -l < "$ORACLE/git-sends")" 3
}

@test "reversed admission releases the queue slot without absorbing the waiting patch" {
    workflow_abc
    run run_push B 02
    assert_failure
    test ! -s "$REG/tags"
    run run_push A 03
    assert_success
    assert_output --partial v1.5.0
    run run_push C 04
    assert_failure
    assert_output --partial "$B"
    run run_push B 05
    assert_success
    assert_output --partial v1.5.1
    run run_push C 06
    assert_success
    assert_output --partial v1.5.2
    assert_equal "$(wc -l < "$ORACLE/git-sends")" 3
}

@test "cancelled after binding folds the minor once and the original rerun writes nothing" {
    workflow_abc
    run run_push A 02 cancel
    assert_failure
    test ! -s "$REG/manifest.writes"
    run run_push B 03
    assert_success
    assert_output --partial v1.5.0
    jq -e --arg a "$A" '.request.predecessors | any(.after==$a and .outcome=="failed_checks")' \
        "$FIXTURE_API/source-931008"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.5.0^{}')" "$B"
    assert_equal "$(wc -l < "$ORACLE/git-sends")" 1
    assert_equal "$(wc -l < "$REG/tags")" 14
    snapshot_mutations
    run run_push A 04
    assert_success
    assert_output --partial already_included
    assert_mutations_unchanged
}

@test "historical pre-arm cancellation requires complete uncontested evidence on a fresh successor" {
    history_142
    history_end cancel
    successor_ready
    cp -a "$FIXTURE_API" "$REG/clean"
    local fault reason
    for fault in missing_first truncated_tail started_first missing_release_binding active_writer \
        denied blocked_predecessor unexplained_alias; do
        cp -a "$REG/clean/." "$FIXTURE_API/"
        history_fault "$fault"
        fresh_runner
        run cli release-prepare ready
        assert_failure
        case $fault in
            missing_first|truncated_tail) reason=incomplete_or_contradictory_mutation_steps ;;
            started_first) reason=possible_write ;;
            missing_release_binding) reason='cannot download binding step' ;;
            active_writer) reason=active_writer ;;
            denied) reason=not_admitted ;;
            blocked_predecessor) reason=readiness ;;
            unexplained_alias) reason=unexplained_destination_drift ;;
        esac
        assert_output --partial "$reason"
        assert_output --partial "$A"
        if [[ $fault == missing_release_binding ]]; then
            jq -e --arg a "$A" '.[$a] | .writes=="unknown" and .publication=="blocked" and
                .run_id=="92" and .reason=="invalid_artifact_evidence"' "$D/facts.json"
        fi
        test ! -s "$REG/manifest.writes"
    done
}

@test "historical rejection allows folding only with authenticated non-application and no block" {
    history_142
    history_rejection
    successor_ready
    jq -e --arg a "$A" '.[$a].publication=="failed_zero"' "$D/facts.json"
    cp -a "$FIXTURE_API" "$REG/clean"
    local fault
    for fault in missing_upload forged_receipt contradictory_receipt authority stale collision \
        armed_authority armed_stale armed_collision blocked_predecessor_receipt cancelled_before_send; do
        cp -a "$REG/clean/." "$FIXTURE_API/"
        history_fault "$fault"
        fresh_runner
        run cli release-prepare ready
        if [[ $fault == cancelled_before_send ]]; then
            assert_success
            jq -e --arg a "$A" '.[$a].publication=="failed_zero"' "$D/facts.json"
        else
            assert_failure
            assert_output --partial "$A"
            case $fault in
                missing_upload) assert_output --partial 'cannot download outcome' ;;
                forged_receipt) assert_output --partial invalid_outcome_evidence ;;
                contradictory_receipt) assert_output --partial contradictory_outcome_for_skipped_mutations ;;
                *)
                    jq -e --arg a "$A" '.[$a]|.writes=="zero" and .publication=="blocked"' "$D/facts.json"
                    jq -e '.predecessors[0].outcome=="awaiting_publication"' "$D/classification.json" ;;
            esac
        fi
        assert_equal "$(wc -l < "$REG/manifest.writes")" 1
        test ! -s "$REG/tags"
    done
}

@test "historical delayed first PUT survives a later skipped writer and only its owner can finish" {
    history_142
    local ref expected_digest oid package
    ref=$(jq -er '.targets.registry[0].ref' "$D/release.json")
    package=${ref%:*}
    package=${package##*/}
    expected_digest=$(jq -er '.targets.registry[0].desired' "$D/release.json")
    oid=$(jq -er '.tag.oid' "$D/release.json")
    cli release-publish arm
    DELAY_PUT=$ref run cli release-publish write 1
    assert_failure
    history_end started
    if successor_ready; then return 1; fi
    jq -e --arg a "$A" '.[$a].writes=="uncertain"' "$D/facts.json"
    test ! -s "$REG/tags"
    history_end blocked
    history_start 92 04 retained 1
    jq -e '.operation=="resume" and .owner.id==9210' "$D/admitted.json"
    history_upload
    history_end cancel_resume
    if history_start 93 05; then return 1; fi
    jq -e --arg a "$A" '.[$a].writes=="uncertain"' "$D/facts.json"
    cp "$REG/delayed-index" "$REG/repos/$package/v1.5.0"
    printf '%s\n' "$ref" >> "$REG/tags"
    fresh_runner
    run cli release-prepare ready
    assert_failure
    assert_output --partial "$A"
    jq -e --arg a "$A" '.[$a].writes=="partial"' "$D/facts.json"
    cp "$REG/repos/$package/v1.4.2" "$REG/repos/$package/v1.5.0"
    fresh_runner
    run cli release-prepare ready
    assert_failure
    assert_output --partial destination_drift
    assert_output --partial "$A"
    cp "$REG/delayed-index" "$REG/repos/$package/v1.5.0"
    history_end blocked
    history_start 92 06
    history_writer
    history_upload
    history_finish
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
    assert_equal "$(inventory_fixture_digest "$REG/repos/$package/v1.5.0")" "$expected_digest"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse v1.5.0)" "$oid"
}

@test "historical minor cancellation folds once; a retry after the first exact cannot displace B" {
    history_142
    history_end cancel
    successor_ready
    jq -e --arg a "$A" '.[$a] | .writes=="zero" and .publication=="failed_zero"
        and any(.proof[];.basis=="all_skipped")' "$D/facts.json"
    jq -e '.predecessors[0].outcome=="failed_checks"' "$D/classification.json"
    jq -e '.proposed_version=="v1.5.0"' "$D/result.json"
    history_writer
    history_upload
    cli release-publish arm
    cli release-publish write 1
    history_end partial
    if history_start 92 04; then return 1; fi
    jq -e --arg b "$B" '.blocker.after==$b' "$D/classification.json"
    jq -e --arg b "$B" '.[$b].writes=="partial"' "$D/facts.json"
    local first
    first=$(head -1 "$REG/tags")
    first=${first##*/}
    first="$REG/repos/${first/:/\/}"
    mv "$first" "$REG/vanished"
    fresh_runner
    run cli release-prepare ready
    assert_failure
    assert_output --partial destination_drift
    assert_output --partial "$B"
    mv "$REG/vanished" "$first"
    history_end blocked
    history_start 93 05
    jq -e '.action=="resume" and .version=="v1.5.0"' "$D/decision.json"
    jq -e --arg b "$B" '.[$b].claim_context | .attempt==1 and .job_id==9310 and
        .start=="2026-12-30T16:03:00Z" and .end=="2026-12-30T16:03:50Z"' "$D/facts.json"
    # Equal-second bounds, an earlier block, and an undated send are
    # ambiguous even with the same matching remote and frozen identity.
    fixture_clock 92 2 '2026-12-30T16:03:50Z' '2026-12-30T16:04:50Z'
    cli release-evidence collect
    run cli release-evidence classify
    assert_failure
    fixture_clock 92 2 '2026-12-30T16:02:51Z' '2026-12-30T16:02:59Z'
    cli release-evidence collect
    run cli release-evidence classify
    assert_failure
    fixture_clock 92 2 '2026-12-30T16:04:00Z' '2026-12-30T16:04:50Z'
    artifact_edit jobs-93-1 '(.jobs[].steps[]|select(.name=="registry-01")).started_at=null'
    run cli release-prepare ready
    assert_failure
    fixture_clock 93 1 '2026-12-30T16:03:00Z' '2026-12-30T16:03:50Z'
    history_writer
    history_upload
    history_end cancel_resume
    history_start 93 06 retained 2
    jq -e '.operation=="resume" and .owner.id==9310' "$D/admitted.json"
    local original=$ADMISSION_B64 hash=$ADMISSION_SHA256
    local fault
    for fault in wrong_owner wrong_gate_job wrong_gate_digest wrong_action; do
        READY_ACTION=resume
        # All substitutions except the digest fault have valid hashes.
        base64 -d <<< "$original" | jq -cS --arg fault "$fault" '
            if $fault=="wrong_owner" then .owner.id+=1
            elif $fault=="wrong_gate_job" then .readiness_job_id+=1
            elif $fault=="wrong_action" then .action="prepare"|.owner=null else . end
        ' > "$D/substitution"
        ADMISSION_B64=$(base64 -w0 "$D/substitution")
        ADMISSION_SHA256=$(sha256sum < "$D/substitution" | cut -d' ' -f1)
        if [[ $fault == wrong_gate_digest ]]; then ADMISSION_SHA256=$(printf '%064d' 0); fi
        if [[ $fault == wrong_action ]]; then READY_ACTION=prepare; fi
        : > "$GITHUB_OUTPUT"
        run cli release-prepare admit
        assert_failure
        test ! -e "$D/admitted.json"
        test ! -s "$GITHUB_OUTPUT"
    done
    READY_ACTION=resume ADMISSION_B64=$original ADMISSION_SHA256=$hash
    cli release-prepare admit
    history_upload
    history_finish
    history_start 92 07
    jq -e '.action=="included" and .reason=="already_included"' "$D/decision.json"
    fixture_clock 92 2 '2026-12-30T16:05:55Z' '2026-12-30T16:06:05Z'
    cli release-evidence collect
    run cli release-evidence classify
    assert_failure
    assert_equal "$(wc -l < "$REG/tags")" 14
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.5.0^{}')" "$B"
}

@test "historical patch supersedes zero v1.5.0 only after fresh readiness following denied admission" {
    history_142
    history_end cancel
    successor_ready
    history_writer
    history_upload
    history_end cancel
    local old=$ARTIFACT_DIGEST
    history_start 92 04 retained 1
    jq -e '.operation=="resume" and .owner.id==9210' "$D/admitted.json"
    history_upload
    history_finish
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.5.0^{}')" "$A"
    if history_start 93 05 retained 1 2>"$REG/denial"; then return 1; fi
    grep fresh_admission_required "$REG/denial"
    test ! -e "$D/admitted.json"
    history_end denied
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
    cp "$FIXTURE_API/jobs-93-2" "$REG/denied-job"
    artifact_edit jobs-93-2 '(.jobs[].steps) |= map(select(.name!="registry-01"))'
    # Use a disposable attempt for the incomplete-evidence branch.
    if history_start 93 06 2>"$REG/incomplete"; then return 1; fi
    grep incomplete_or_contradictory_mutation_steps "$REG/incomplete"
    cp "$REG/denied-job" "$FIXTURE_API/jobs-93-2"
    history_end blocked
    history_start 93 07
    jq -e --arg b "$B" 'any(.[$b].proof[];.job_id==9320 and .basis=="all_skipped")' "$D/facts.json"
    history_writer
    history_upload
    jq -e --arg old "$old" '.version=="v1.5.1" and .superseded.id==9310 and .superseded.digest==$old
        and [.superseded.proof[].attempt]==[1,2,3]' "$D/release.json"
    history_finish
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.5.1^{}')" "$B"
    history_start 93 08
    jq -e '.action=="replay" and .version=="v1.5.1"' "$D/decision.json"
    artifact_edit source-9340 '.superseded.proof |= map(select(.attempt!=2))'
    artifact_reseal release 9340 9340 53
    run cli release-prepare ready
    assert_failure
    assert_output --partial invalid_supersession
    assert_equal "$(wc -l < "$REG/manifest.writes")" 28
}

@test "activation uses the exact approved endpoints regardless of major" {
    artifact_setup
    scenario activate_major
    run cli release-prepare decide
    assert_success
    jq -e '.mode=="activate" and .proposed_version=="v1.0.0" and .winning_declaration=="major"' "$D/result.json"
}

@test "summary treats the literal subject as data" {
    artifact_setup
    scenario inert_subject
    prepare_selection
    fixture_prepare_admission
    run cli release-prepare freeze
    assert_success
    test ! -e "$D/executed"
    jq -e '.summary|contains("$(touch") and contains("[click]") and contains("::error::")' "$D/release.json"
    jq -e '.summary|contains("&lt;b&gt;") and contains("new: OPENCODE_VERSION=99.1.2")' "$D/release.json"
    run ! grep -E '^::error::' "$GITHUB_STEP_SUMMARY"
    run verify_prepared_upload
    assert_success
    jq -e '.id==901 and .job_id==832 and .attempt==2' <<< "$output"
}

@test "tag bytes use the original Activity time across retries" {
    artifact_setup
    scenario distinct_clocks
    prepare_selection
    fixture_prepare_admission
    cp "$REG/manifest.writes" "$D/writes-before"
    run cli release-prepare freeze
    assert_success
    cmp "$REG/manifest.writes" "$D/writes-before"
    local first="$BATS_TEST_TMPDIR/first.tag" identity="$D/identity.json"
    cp "$D/prepared/tag" "$first"
    grep -Fx 'tagger github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com> 1798645949 +0000' "$first"
    jq -e '.schema==1 and .attempt==2 and .job_id==832 and .run_id==9007199254740993 and
        .activity.timestamp=="2026-12-30T15:52:29Z" and (.targets.registry|length)==14 and
        (.migration|length)==5 and (.records|map(length)|add)==6 and
        (.producers.amd64|{id,job_id,attempt})=={id:201,job_id:811,attempt:1}' "$D/release.json"
    jq -er '.tag.bytes' "$D/release.json" | base64 -d | cmp "$first" -
    jq -er '.indexes.base.bytes' "$D/release.json" | base64 -d | cmp "$D/prepared/base" -
    local oid
    oid=$(git hash-object -t tag "$first")
    retry_freeze_with_new_clock
    cmp "$first" "$D/prepared/tag"
    cmp "$identity" "$D/identity.json"
    assert_equal "$(git hash-object -t tag "$D/prepared/tag")" "$oid"
    run git show-ref --tags
    assert_failure 1
    run ! grep -Fx push "$GIT_TRANSPORT_LOG"
}

@test "render rejects missing or invalid original Activity clocks" {
    artifact_setup
    scenario distinct_clocks
    prepare_selection
    cp "$D/evidence.json" "$D/original"
    local filter
    for filter in 'del(.pushes[0])' \
        '.pushes[0].timestamp="2026-12-30T15:52:29"' \
        '.pushes[0].timestamp="2026-02-30T15:52:29Z"' \
        '.pushes[0].timestamp="2026-12-30T15:52:60Z"'; do
        jq "$filter" "$D/original" > "$D/evidence.json"
        run cli release-prepare render
        assert_failure
        assert_output --partial 'Activity'
        test ! -e "$D/identity.json"
    done
}

@test "active preparation chooses the minor over the patch and refuses missing history" {
    artifact_setup
    scenario prepare_active
    run cli release-prepare decide
    assert_success
    jq -e '.mode=="active" and .winning_declaration=="minor" and .proposed_version=="v1.1.0"' "$D/result.json"
    jq '.completed={}' "$D/inventory.json" > "$D/empty-inventory"
    mv "$D/empty-inventory" "$D/inventory.json"
    run cli release-prepare decide
    assert_failure
    jq -e '.action=="blocked"' "$D/decision.json"
}

@test "render summarizes a forward merge that introduces a parentless commit" {
    artifact_setup
    scenario prepare_merge_root
    prepare_selection
    jq -e --arg root "$imported_root" '
        .status=="preview" and .winning_sha==$root and .proposed_version=="v1.1.0"
    ' "$D/result.json"
    run cli release-prepare render
    assert_success
    grep -Fx "$imported_root [shared] feat: start imported history" "$D/prepared/summary"
    grep -Fx "$GITHUB_SHA [shared] feat: merge imported history" "$D/prepared/summary"
}

@test "an empty inventory never authorizes an unapproved activation pair" {
    artifact_setup
    scenario activate_major
    local wrong_pair
    wrong_pair=$(jq -cn --arg before "$boundary" --arg after "$before" '{$before,$after}')
    RELEASE_ACTIVATION=$wrong_pair run cli release-prepare decide
    assert_failure
    jq -e '.action=="blocked"' "$D/decision.json"
}

@test "active decisions preserve the tie rule and folded invalid SHAs" {
    artifact_setup
    (
        scenario prepare_tie
        winner=$(printf '%s\n' "${commits[@]}" | sort | head -n1)
        run cli release-prepare decide
        assert_success
        jq -e --arg winner "$winner" '.winning_sha==$winner and .proposed_version=="v1.1.0"' "$D/result.json"
    )
    scenario prepare_invalid
    run cli release-prepare decide
    assert_success
    jq -e --arg bad "$before" '.invalid_ancestor_shas==[$bad] and .proposed_version=="v1.1.0"' "$D/result.json"
}

@test "an invalid follow-up cannot consume a folded predecessor" {
    artifact_setup
    scenario prepare_bad_followup
    run cli release-prepare decide
    assert_failure
    jq -e '.action=="blocked" and .reason=="invalid_messages"' "$D/decision.json"
}

@test "completed original release replays its own version after newer tags" {
    artifact_setup
    scenario prepare_replay
    cp "$GIT_TRANSPORT_LOG" "$D/transports-before"
    cp "$REG/manifest.writes" "$D/writes-before"
    run cli release-prepare decide
    assert_success
    jq -e '.action=="replay" and .version=="v1.1.0"' "$D/decision.json"
    jq -e '.prior_release.tag=="v1.0.0" and .status=="replay"' "$D/result.json"
    cmp "$D/writes-before" "$REG/manifest.writes"
    assert_equal "$(grep -c '^push$' "$D/transports-before")" "$(grep -c '^push$' "$GIT_TRANSPORT_LOG")"
    run cli release-prepare freeze
    assert_failure
    test ! -e "$D/release.json"
}

@test "render rejects mixed producer records and wrong Base ancestry" {
    artifact_setup
    (
        scenario prepare_active
        prepare_selection
        jq '.[0].run_id="81"' "$D/records-amd64.json" > "$D/changed"
        mv "$D/changed" "$D/records-amd64.json"
        run cli release-prepare render
        assert_failure
        assert_output --partial 'records'
        test ! -e "$D/identity.json"
    )
    scenario prepare_wrong_parent
    prepare_selection
    run cli release-prepare render
    assert_failure
    assert_output --partial 'ghcr.io/cwimmer/devcontainer-opencode1:latest'
    test ! -e "$D/identity.json"
}

@test "freeze refuses a changed admission before creating a release bundle" {
    artifact_setup
    scenario prepare_active
    prepare_selection
    fixture_prepare_admission
    jq '.identity_sha256="bad"' "$D/admitted.json" > "$D/changed"
    mv "$D/changed" "$D/admitted.json"
    run cli release-prepare freeze
    assert_failure
    assert_output --partial 'admission'
    test ! -e "$D/release.json"
}

@test "a minor release advances 14 names and leaves v1.4 untouched" {
    scenario minor_from_142
    cp "$REG/manifest.writes" "$D/writes-before"
    run cli release-inventory scan
    assert_success
    local oid
    oid=$(git rev-parse refs/tags/v1.4.2)
    jq -e --arg endpoint "$activation_after" --arg oid "$oid" '
      .completed[$endpoint][0] |
      .tag=="v1.4.2" and .oid==$oid and .sha==$endpoint and .run=={id:"72",number:"7"}
    ' "$D/inventory.json"
    run cli release-inventory snapshot v1.5.0
    assert_success
    oid=$(git hash-object -t tag "$D/prepared/tag")
    jq -e --arg oid "$oid" --slurpfile expected "$D/expected-targets.json" '
      .registry == $expected[0] and (.registry|length)==14 and
      ([.registry[:3][].edition]==["opencode1","opencode2","base"]) and
      all(.registry[]; .ref|endswith(":v1.4")|not) and
      .git=={ref:"refs/tags/v1.5.0",prior:null,desired:$oid}' "$D/targets.json"
    cmp "$D/writes-before" "$REG/manifest.writes"
    test ! -s "$REG/tags"
    test -z "$(git tag -l v1.5.0)"
}

@test "scan reports unpaired versions even outside the proposed series" {
    scenario orphan_other_major
    run cli release-inventory scan
    assert_success
    jq -e '.unpaired==["v19.0.0"] and (.completed|length)==1' "$D/inventory.json"
    run cli release-inventory snapshot v1.5.0
    assert_failure
    test ! -e "$D/targets.json"
}

@test "a full registry page without a Link cannot hide a later exact tag" {
    scenario inventory_full_page
    run cli release-inventory scan
    assert_success
    jq -e '.unpaired==["v19.0.0"]' "$D/inventory.json"
}

@test "scan follows a same-host absolute registry pagination link" {
    scenario inventory_absolute_link
    run cli release-inventory scan
    assert_success
    jq -e '.migration | length==5 and all(.[]; .present)' "$D/inventory.json"
}

@test "snapshot checks the previous minor alias even when it will not write it" {
    local fault ref
    for fault in wrong_minor_alias missing_minor_alias; do (
        scenario "inventory_$fault"
        ref=ghcr.io/cwimmer/devcontainer:v1.4
        run cli release-inventory scan
        assert_success
        run cli release-inventory snapshot v1.5.0
        assert_failure
        assert_output --partial "$ref"
        test ! -e "$D/targets.json"
    ); done
}

@test "scan fails when a matching Git tag claims a missing before commit" {
    scenario inventory_missing_before
    run cli release-inventory scan
    assert_failure
    assert_output --partial 'cannot verify Git ancestry'
    assert_output --partial "$(printf '%040d' 1)"
    test ! -e "$D/inventory.json"
}

@test "scan reports readable but nonforward annotated history as unpaired" {
    scenario inventory_nonforward_before
    run cli release-inventory scan
    assert_success
    jq -e '.completed=={} and .unpaired==["v1.4.2"]' "$D/inventory.json"
}

@test "scan retains mixed activation observations pending ownership checks" {
    scenario activation_after_legacy1
    run cli release-inventory scan
    assert_success
    jq -e '(.completed|length)==0 and (.unpaired|length)==1 and
      (.migration|length)==5 and ([.migration[].run]|unique|length)==2' "$D/inventory.json"
    run cli release-inventory snapshot v1.0.0
    assert_failure
}

@test "a fresh activation snapshots five independent registry reads and new empty names" {
    scenario inventory_activation
    run cli release-inventory scan
    assert_success
    run cli release-inventory snapshot v1.0.0
    assert_success
    jq -e --slurpfile expected "$D/expected-targets.json" '.registry==$expected[0]' "$D/targets.json"
    local bytes
    bytes=$(jq -er '.migration[]|select(.ref=="ghcr.io/cwimmer/devcontainer:opencode").bytes' "$D/inventory.json")
    base64 -d <<< "$bytes" > "$D/decoded"
    cmp "$D/decoded" "$REG/repos/devcontainer/opencode"
    cat "$D/baseline.json" "$D/baseline.json" > "$D/ambiguous-baseline"
    mv "$D/ambiguous-baseline" "$D/baseline.json"
    run cli release-inventory snapshot v1.0.0
    assert_failure
    assert_output --partial 'missing verified baseline or migration run'
    test ! -e "$D/targets.json"
}

@test "fresh snapshot refuses missing or mismatched migration references and Git-only tags" {
    for fault in missing_primary mixed_initial_run git_only wrong_major_alias wrong_ancestry; do (
        scenario "inventory_$fault"
        run cli release-inventory scan
        assert_success
        case $fault in
            missing_primary)
                jq -e 'any(.migration[]; .ref=="ghcr.io/cwimmer/devcontainer-opencode1:latest" and .present==false)' "$D/inventory.json" ;;
            mixed_initial_run) jq -e '([.migration[].run]|unique|length)==2' "$D/inventory.json" ;;
            git_only)
                jq -e '.unpaired==["v1.0.0"] and .git.tags[0].object!=null' "$D/inventory.json" ;;
        esac
        run cli release-inventory snapshot "$INVENTORY_VERSION"
        assert_failure
        test ! -e "$D/targets.json"
    ); done
}

@test "inventory discovery fails closed on incomplete or unreadable evidence" {
    for fault in denied git_oid truncated repeated_cursor empty_page unlisted malformed; do (
        scenario "inventory_$fault"
        run cli release-inventory scan
        assert_failure
        case $fault in
            denied) assert_output --partial 'cannot read registry reference' ;;
            git_oid) assert_output --partial 'Git tag inventory disagrees' ;;
            truncated|repeated_cursor|empty_page) assert_output --partial 'cannot list registry tags' ;;
            unlisted) assert_output --partial 'registry listing disagrees' ;;
            malformed) assert_output --partial 'malformed OCI index' ;;
        esac
        test ! -e "$D/inventory.json"
    ); done
}

@test "real native archive and attempt fixtures remain isolated across valid corrupt valid reads" {
    artifact_setup
    for fixture in rerun_failed_arm64 bad_digest rerun_failed_arm64; do (
        scenario "$fixture"
        local zip="$FIXTURE_API/zip-202" digest metadata arch_attempt arch_id
        assert_equal "$(unzip -Z1 "$zip")" native.json
        unzip -p "$zip" native.json > "$D/streamed"
        cmp "$D/streamed" "$FIXTURE_API/source-202"
        digest=$(sha256sum "$zip")
        metadata=$(jq -r '.artifacts[] | select(.id==202).digest' "$FIXTURE_API/artifacts-$GITHUB_RUN_ID")
        if [[ $fixture == bad_digest ]]; then
            [[ sha256:${digest%% *} != "$metadata" ]]
        else
            assert_equal "sha256:${digest%% *}" "$metadata"
        fi
        for arch_attempt in 1 2; do
            if [[ $arch_attempt == 1 ]]; then arch_id=811; else arch_id=815; fi
            gh api --hostname github.com --include --method GET \
                "repos/cwimmer/devcontainer/actions/runs/$GITHUB_RUN_ID/attempts/$arch_attempt/jobs?per_page=100" |
                sed '1,/^\r$/d' | jq -e --argjson id "$arch_id" \
                    'any(.jobs[]; .id==$id and .conclusion=="success")'
        done
        [[ $PWD == "$BATS_TEST_TMPDIR/repo" && $HOME == "$BATS_TEST_TMPDIR/home" ]]
    ); done
}

@test "release-only retry retains the successful producer of each architecture" {
    artifact_setup
    for fixture in rerun_failed_arm64 paged_artifacts; do (
        scenario "$fixture"
        run cli release-artifacts select
        assert_success
        jq -e '.pushes[-1].run.run_attempt==3 and [.pushes[-1].run.attempts[-1].jobs[].name]==["release"]' \
            "$D/evidence.json"
        jq -e '.producers.amd64.attempt==1 and .producers.arm64.attempt==2' "$D/selection.json"
        jq -e 'length==3 and all(.[]; .arch=="arm64")' "$D/records-arm64.json"
    ); done
}

@test "untrusted or ambiguous archives cannot supply records" {
    artifact_setup
    for fault in duplicate_member extra_member traversal bad_digest wrong_run failed_replacement duplicate_id \
        missing_arm64 composite_only swapped_attempt stale_log expired_input; do (
        scenario "$fault"
        run cli release-artifacts select
        assert_failure
        case $fault in
            duplicate_member|extra_member|traversal) assert_output --partial 'unexpected ZIP members' ;;
            bad_digest) assert_output --partial 'archive digest mismatch' ;;
            wrong_run|swapped_attempt) assert_output --partial 'invalid envelope identity' ;;
            failed_replacement|missing_arm64) assert_output --partial 'matching native producers' ;;
            duplicate_id) assert_output --partial 'duplicate run artifact metadata' ;;
            composite_only) assert_output --partial 'invalid producer or binding steps' ;;
            stale_log|expired_input) assert_output --partial 'invalid, expired or missing metadata' ;;
        esac
        test ! -e "$D/selection.json"
        test ! -e "$D/records-arm64.json"
    ); done
}

@test "bind each artifact to its own successful top-level step" {
    artifact_setup
    for kind in native release resume outcome; do (
        scenario "binding_$kind"
        run cli release-artifacts binding "$kind" "$job_id" "$attempt"
        assert_success
        jq -e --argjson n "$binding_number" --argjson id "$artifact_id" \
            '.step_number==$n and .id==$id' <<< "$output"
        grep -Fx "repos/cwimmer/devcontainer/actions/jobs/$job_id/steps/$binding_number/logs" "$API_CALLS"
        run ! grep -Fx "repos/cwimmer/devcontainer/actions/jobs/$job_id/logs" "$API_CALLS"
    ); done
}

@test "another step cannot establish an artifact binding" {
    artifact_setup
    for kind in native release resume outcome; do (
        scenario "forged_elsewhere_$kind"
        run cli release-artifacts binding "$kind" "$job_id" "$attempt"
        assert_failure
        assert_output --partial 'binding'
    ); done
}

@test "each binding rejects ambiguous failed missing mismatched or expired evidence" {
    artifact_setup
    for kind in native release resume outcome; do
        for fault in duplicate_name duplicate_number failed_producer failed_upload skipped_binding \
            duplicate_line digest_mismatch id_mismatch wrong_attempt absent_log expired_redirect; do (
            scenario "fault_${kind}_$fault"
            run cli release-artifacts binding "$kind" "$job_id" "$attempt"
            assert_failure
            case $fault in
                duplicate_number) assert_output --partial 'missing collected producer evidence' ;;
                duplicate_line) assert_output --partial 'invalid or missing binding' ;;
                digest_mismatch|id_mismatch) assert_output --partial 'invalid, expired or missing metadata' ;;
                wrong_attempt) assert_output --partial 'does not belong to the specified attempt' ;;
                absent_log) assert_output --partial 'cannot download binding step' ;;
                expired_redirect) assert_output --partial 'cannot download'; assert_output --partial 'binding archive' ;;
                *) assert_output --partial 'producer or binding steps' ;;
            esac
        ); done
    done
}

@test "evidence-only verifies every writer and retains the original ZIP bytes" {
    artifact_setup
    scenario writer_chain
    run cli release-artifacts select evidence-only
    assert_success
    jq -e '.producers=={} and [.bundles[].id]==[301] and [.resumes[].id]==[302] and [.outcomes[].id]==[303] and
        .resumes[0].data.proposal.id==301 and .outcomes[0].data.reason=="possible_write"' "$D/selection.json"
    cmp "$(jq -er '.bundles[0].archive' "$D/selection.json")" "$FIXTURE_API/zip-301"
    test ! -e "$D/records-amd64.json"
    if grep -Fx "repos/cwimmer/devcontainer/actions/artifacts/201/zip" "$API_CALLS"; then return 1; fi
}

@test "evidence-only keeps all proposals on an earlier push retried before selection" {
    artifact_setup
    scenario predecessor_writer
    run cli release-artifacts select evidence-only
    assert_success
    jq -e --arg sha "$activation_after" '
        [.bundles[] | [.id,.attempt,.data.run_id,.data.event.after]]==[[401,1,72,$sha],[402,2,72,$sha]] and
        .producers=={}
    ' "$D/selection.json"
}

@test "a fresh attempt cannot select from the previous attempt's collected evidence" {
    artifact_setup
    scenario native_live
    export GITHUB_RUN_ATTEMPT=3
    run cli release-artifacts select
    assert_failure
    assert_output --partial 'stale original run'
    test ! -e "$D/selection.json"
}

@test "evidence-only blocks forged or ambiguous writer evidence" {
    artifact_setup
    for fault in forged_receipt duplicate_receipt swapped_proposal both_proposals; do (
        scenario "$fault"
        run cli release-artifacts select evidence-only
        assert_failure
        case $fault in
            forged_receipt) assert_output --partial 'invalid envelope identity' ;;
            duplicate_receipt) assert_output --partial 'duplicate run artifact metadata' ;;
            swapped_proposal) assert_output --partial 'proposal binding mismatch' ;;
            both_proposals) assert_output --partial 'ambiguous writer binding candidates' ;;
        esac
        test ! -e "$D/selection.json"
    ); done
}

@test "selection requires a resume admission for the authenticated original identity" {
    artifact_setup
    scenario binding_resume
    cp "$FIXTURE_API/source-302" "$D/retained-resume.json"
    for mode in retained fresh retained_wrong_hash fresh_wrong_hash retained_wrong_readiness; do
        cp "$D/retained-resume.json" "$FIXTURE_API/source-302"
        fixture_resume_admission "$mode"
        run cli release-artifacts select evidence-only
        case $mode in
            retained|fresh)
                assert_success
                jq -e '[.resumes[].id]==[302]' "$D/selection.json" ;;
            *)
                assert_failure
                assert_output --partial 'proposal binding mismatch'
                test ! -e "$D/selection.json" ;;
        esac
    done
}

@test "standalone binding requires a resume admission for the authenticated original identity" {
    artifact_setup
    scenario binding_resume
    cp "$FIXTURE_API/source-302" "$D/retained-resume.json"
    for mode in retained fresh fresh_wrong_hash retained_wrong_hash retained_wrong_readiness; do
        cp "$D/retained-resume.json" "$FIXTURE_API/source-302"
        fixture_resume_admission "$mode"
        run cli release-artifacts binding resume "$job_id" "$attempt"
        case $mode in
            retained|fresh)
                assert_success
                jq -e '.id==302 and .attempt==2' <<< "$output" ;;
            *)
                assert_failure
                assert_output --partial 'proposal binding mismatch' ;;
        esac
    done
}

@test "a frozen release can be read without still-retained native ZIPs" {
    artifact_setup
    scenario frozen_bundle
    run cli release-artifacts select evidence-only
    assert_success
    jq -e '[.bundles[].id]==[301]' "$D/selection.json"
    run cli release-artifacts select
    assert_failure
    test ! -e "$D/selection.json"
}

@test "native stages for the Actions job and live verify does not read unfinished logs" {
    artifact_setup
    scenario native_live
    artifact_edit "jobs-$GITHUB_RUN_ID-2" \
        '(.jobs[]|select(.id==815)) |= (. + {status:"in_progress",conclusion:null})'
    jq '.records' "$FIXTURE_API/source-202" > "$D/runner-records.json"
    run cli release-artifacts native arm64 "$D/runner-records.json"
    assert_success
    diff -u <(jq -S . "$FIXTURE_API/source-202") <(jq -S . "$D/native.json")
    # The upload uses the staged file itself, including its original bytes.
    cp "$D/native.json" "$FIXTURE_API/source-202"
    artifact_reseal native 202 815 33
    local digest
    digest=$(jq -er '.artifacts[1].digest' "$FIXTURE_API/artifacts-$GITHUB_RUN_ID")
    rm "$FIXTURE_API/log-815-33"
    run cli release-artifacts verify "$archive_name" 202 "$digest"
    assert_success
    printf ' ' >> "$D/native.json"
    run cli release-artifacts verify "$archive_name" 202 "$digest"
    assert_failure
    assert_output --partial 'Release artifacts:'
}

@test "bind prints precisely one normalized record from fixed Actions inputs" {
    artifact_setup
    scenario binding_native
    local -x ARTIFACT_ID=202 ARTIFACT_DIGEST NATIVE_ARCH=arm64
    ARTIFACT_DIGEST=$(
        jq -r '.artifacts[1].digest|sub("^sha256:";"")|ascii_upcase' "$FIXTURE_API/artifacts-$GITHUB_RUN_ID"
    )
    run bash "$CI_SCRIPTS/release-artifacts.sh" bind native
    assert_success
    assert_output "RM024_ARTIFACT native-$GITHUB_RUN_ID-2-arm64 202 sha256:${ARTIFACT_DIGEST,,}"
    ARTIFACT_ID=$'202\nRM024_ARTIFACT forged'
    run bash "$CI_SCRIPTS/release-artifacts.sh" bind native
    assert_failure
    refute_output --partial 'RM024_ARTIFACT'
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

@test "collect retains authenticated job and step timestamps" {
    scenario first_covering_release
    jq -e '
        .pushes[1].run.attempts[0].jobs[] | select(.name=="release") |
        .started_at=="2026-12-30T16:30:00Z" and .completed_at=="2026-12-30T16:31:00Z" and
        any(.steps[]; .name=="git-final" and
            .started_at=="2026-12-30T16:30:00Z" and .completed_at=="2026-12-30T16:31:00Z")
    ' "$D/evidence.json"
}

@test "collect rejects a Git finalization timestamp outside its authenticated job" {
    scenario first_covering_release
    jq '(.jobs[]|select(.name=="release")|.steps[]|select(.name=="git-final")|
           .started_at)="2026-12-30T16:29:59Z"' "$FIXTURE_API/jobs-81-1" > "$D/jobs"
    mv "$D/jobs" "$FIXTURE_API/jobs-81-1"
    run cli release-evidence collect "$PRIOR_SHA"
    assert_failure 2
    assert_output --partial 'invalid or missing jobs for attempt 1'
    test ! -e "$D/evidence.json"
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

@test "verified completion restores folds after lost Git acknowledgement or local Git-only recovery" {
    scenario admitted_cancel_before_arm
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    fixture_job "$GITHUB_RUN_ID" 2 815 release success
    fixture_job "$GITHUB_RUN_ID" 1 813 release failure
    local jobs="$FIXTURE_API/jobs-$GITHUB_RUN_ID-1"
    jq '(.jobs[] | select(.name=="release") | .steps[]) |=
        (.conclusion=(if .name=="git-final" then "failure" else "success" end))' \
        "$jobs" > "$D/jobs"
    mv "$D/jobs" "$jobs"
    fixture_clock "$GITHUB_RUN_ID" 1 '2026-12-30T16:30:00Z' '2026-12-30T16:31:00Z'
    cli release-evidence collect "$PRIOR_SHA"

    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
    jq --arg b "$B" --arg run_id "$GITHUB_RUN_ID" '
        .[$b] |= . + {original_context:(.covering_release + {$run_id,
            start:"2026-12-30T16:29:00Z",end:"2026-12-30T16:32:00Z"})}
    ' "$D/facts.json" > "$D/context"
    cp "$D/context" "$D/facts.json"
    run cli release-evidence classify
    assert_success
    jq -e --arg a "$A" '.blocker==null and .disposition.kind=="completed" and
        .predecessors[0].after==$a and .predecessors[0].outcome=="failed_checks"' <<< "$output"

    # Local recovery had no Actions finalization attempt at all.
    jq '(.jobs[].steps[] | select(.name=="git-final").conclusion)="skipped"' "$jobs" > "$D/jobs"
    mv "$D/jobs" "$jobs"
    cli release-evidence collect "$PRIOR_SHA"
    run cli release-evidence classify
    assert_success
    jq -e '.disposition.kind=="completed" and .predecessors[0].outcome=="failed_checks"' <<< "$output"

    local change
    for change in '.run_id="81"' '.tag="v1.2.0"' '.start=.end+"x"' \
        '.end="2026-12-30T16:28:00Z"' '.start="2026-12-30T16:01:00Z"'; do
        jq --arg b "$B" ".[\$b].original_context |= ($change)" "$D/context" > "$D/facts.json"
        run --separate-stderr cli release-evidence classify
        assert_failure 2
        assert_output ''
    done
    jq --arg a "$A" '.[$a].publication="blocked"' "$D/context" > "$D/facts.json"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
}

@test "verified local completion separates a later included retry and rejects conflicting Actions timing" {
    scenario first_covering_release
    jq --arg b "$B" '.[$b] |= . + {original_context:(.covering_release + {
        run_id:"81",start:"2026-12-30T16:40:00Z",end:"2026-12-30T16:41:00Z"})}
    ' "$D/facts.json" > "$D/context"
    mv "$D/context" "$D/facts.json"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''

    fixture_run "$B" 81 8 1 completed
    cli release-evidence collect "$PRIOR_SHA"
    run cli release-evidence classify
    assert_success
    jq -e --arg b "$B" '.blocker==null and .disposition.kind=="included" and
        .disposition.sha==$b and .predecessors==[]' <<< "$output"
}

@test "replay restores a folded predecessor after that predecessor validates on retry" {
    scenario first_covering_release
    # A's second attempt validated and reported inclusion without running a writer.
    fixture_run "$A" 72 7 2 completed
    fixture_job 72 1 701 build failure
    fixture_job 72 2 702 build success
    fixture_job 72 2 703 publication_ready success
    local record
    for record in run-72 attempt-72-2 "list-$A"; do
        jq 'if has("workflow_runs") then .workflow_runs[0].conclusion="success"
            else .conclusion="success" end' "$FIXTURE_API/$record" > "$D/record"
        mv "$D/record" "$FIXTURE_API/$record"
    done
    jq --arg a "$A" --arg b "$B" '
        .[$a]={writes:"zero",publication:"blocked",reason:"already_included",proof:[],
            covering_release:{tag:"v1.1.0",sha:$b}}
    ' "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"

    git tag -a v1.1.0 "$B" -m 'Fixture release B'
    git tag -a v1.1.1 "$tip" -m 'Later fixture release'
    git push origin refs/tags/v1.1.0
    git push origin refs/tags/v1.1.1
    git checkout -q --detach "$B"
    export GITHUB_SHA=$B GITHUB_RUN_ID=81 GITHUB_RUN_NUMBER=8
    fixture_run "$B" 81 8 2 in_progress
    fixture_job 81 2 812 build success
    fixture_git_final 81
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    fixture_clock 72 2 '2026-12-30T17:00:00Z' '2026-12-30T17:01:00Z'
    jq --arg before "$A" --arg after "$B" '. + {$before,$after}' "$GITHUB_EVENT_PATH" > "$D/event-original"
    mv "$D/event-original" "$GITHUB_EVENT_PATH"
    cli release-evidence collect "$PRIOR_SHA"

    run cli release-evidence classify
    assert_success
    jq -e --arg prior "$PRIOR_SHA" --arg a "$A" --arg b "$B" '
        .blocker==null and .predecessors==[{before:$prior,after:$a,outcome:"failed_checks"}] and
        .disposition=={kind:"completed",tag:"v1.1.0",sha:$b,before:$a,after:$b}
    ' <<< "$output"
    preview_classified_push "$output"
    assert_success
    jq -e --arg a "$A" '
        .status=="replay" and .proposed_version=="v1.1.0" and .winning_sha==$a and
        .winning_declaration=="minor"
    ' <<< "$output"
}

@test "replay rejects a block before Git creation despite a later included retry" {
    scenario admitted_cancel_before_arm
    fixture_run "$A" 72 7 3 completed
    fixture_job 72 1 701 build failure
    fixture_job 72 2 702 build success
    fixture_job 72 2 703 publication_ready failure
    fixture_job 72 3 704 build success
    fixture_job 72 3 705 publication_ready success
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    fixture_clock 72 2 '2026-12-30T16:15:00Z' '2026-12-30T16:16:00Z'
    fixture_clock 72 3 '2026-12-30T17:00:00Z' '2026-12-30T17:01:00Z'
    fixture_git_final
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    jq --arg a "$A" --arg b "$B" '
        .[$a]={writes:"zero",publication:"blocked",reason:"already_included",proof:[],
            covering_release:{tag:"v1.1.0",sha:$b}}
    ' "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    cli release-evidence collect "$PRIOR_SHA"

    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''

    # The same attempts cannot establish entitlement when the clocks overlap.
    fixture_clock 72 2 '2026-12-30T16:30:00Z' '2026-12-30T16:31:00Z'
    cli release-evidence collect "$PRIOR_SHA"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
}

@test "replay keeps verified zero-write failure before Git creation despite a later included retry" {
    scenario admitted_cancel_before_arm
    fixture_run "$A" 72 7 2 completed
    fixture_job 72 1 701 build success
    fixture_job 72 1 702 publication_ready success
    fixture_job 72 1 703 release cancelled
    fixture_job 72 2 704 build success
    fixture_job 72 2 705 publication_ready success
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    fixture_clock 72 2 '2026-12-30T17:00:00Z' '2026-12-30T17:01:00Z'
    fixture_git_final
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    jq --arg a "$A" --arg b "$B" '
        .[$a] += {publication:"blocked",reason:"already_included",covering_release:{tag:"v1.1.0",sha:$b}}
    ' "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    cli release-evidence collect "$PRIOR_SHA"

    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"

    # A verified receipt also supports an actual failure, not just cancellation.
    jq '(.jobs[]|select(.name=="release")|.conclusion)="failure"' \
        "$FIXTURE_API/jobs-72-1" > "$D/jobs"
    mv "$D/jobs" "$FIXTURE_API/jobs-72-1"
    jq --arg a "$A" '.[$a].proof[0].reason="failed_before_send"' \
        "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    cli release-evidence collect "$PRIOR_SHA"
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"

    # A replacement readiness gate blocked before creation even though it
    # reused the original build and that earlier publisher wrote nothing.
    jq '.jobs |= map(select(.name!="build") |
            if .name=="publication_ready" then .conclusion="failure" else . end) |
        .total_count=(.jobs|length)' "$FIXTURE_API/jobs-72-2" > "$D/jobs"
    mv "$D/jobs" "$FIXTURE_API/jobs-72-2"
    fixture_clock 72 2 '2026-12-30T16:15:00Z' '2026-12-30T16:16:00Z'
    cli release-evidence collect "$PRIOR_SHA"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''

    # The otherwise eligible replay must stop if the later attempt might
    # have happened before the tag was created.
    fixture_clock 72 2 '2026-12-30T16:31:00Z' '2026-12-30T16:32:00Z'
    cli release-evidence collect "$PRIOR_SHA"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
}

@test "replay revalidates an invalid folded range without retained predecessor proofs" {
    scenario invalid_ancestor
    git tag -a v1.1.0 "$B" -m 'Fixture release B'
    git push origin refs/tags/v1.1.0
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    fixture_git_final
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    jq --arg a "$A" 'del(.[$a])' "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    cli release-evidence collect "$PRIOR_SHA"

    run cli release-evidence classify
    assert_success
    jq -e --arg prior "$PRIOR_SHA" --arg a "$A" '
        .blocker==null and .predecessors==[{before:$prior,after:$a,outcome:"invalid_messages"}]
    ' <<< "$output"
    preview_classified_push "$output"
    assert_success
    jq -e --arg bad "$A" '
        .status=="replay" and .proposed_version=="v1.1.0" and .winning_declaration=="minor" and
        .invalid_ancestor_shas==[$bad]
    ' <<< "$output"
}

@test "replay refuses a validated predecessor whose readiness was historically blocked" {
    scenario admitted_cancel_before_arm
    fixture_run "$A" 72 7 1 completed
    fixture_job 72 1 701 build success
    fixture_job 72 1 702 publication_ready failure
    fixture_fact "$A" zero blocked blocked_predecessor \
        '[{"attempt":1,"job_id":702,"steps":[],"basis":"unreachable"}]'
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    fixture_git_final
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    cli release-evidence collect "$PRIOR_SHA"

    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''

    # Even without a surviving aggregate fact, the authenticated jobs show
    # successful validation, a failed gate, and no potentially foldable attempt.
    jq --arg a "$A" 'del(.[$a])' "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
}

@test "replay distinguishes a foldable publisher cancellation from a post-admission block" {
    scenario admitted_cancel_before_arm
    fixture_fact "$B" complete completed verified '[]' v1.1.0
    fixture_git_final
    fixture_clock 72 1 '2026-12-30T16:00:00Z' '2026-12-30T16:01:00Z'
    cli release-evidence collect "$PRIOR_SHA"
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"

    jq --arg a "$A" '.[$a] += {publication:"blocked",reason:"stale"}' \
        "$D/facts.json" > "$D/facts-next"
    mv "$D/facts-next" "$D/facts.json"
    run --separate-stderr cli release-evidence classify
    assert_failure 2
    assert_output ''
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

@test "pre-send and rejection proofs must cite real steps of the authenticated writer" {
    scenario admitted_cancel_before_arm
    jq '(.jobs[]|select(.name=="release")|.steps[]|select(.name=="armed")|
           .conclusion)="success" |
        (.jobs[]|select(.name=="release")|.steps[]|select(.name=="registry-01")|
           .conclusion)="failure"' "$FIXTURE_API/jobs-72-1" > "$D/jobs"
    mv "$D/jobs" "$FIXTURE_API/jobs-72-1"
    cli release-evidence collect "$PRIOR_SHA"

    local basis steps proof
    for basis in pre_send rejected; do
        for steps in '[]' '[999]' '[3,999]' '[3,3]' '[3]'; do
            proof=$(jq -cn --arg basis "$basis" --argjson steps "$steps" '
                [{attempt:1,job_id:703,$steps,$basis}]
            ')
            fixture_fact "$A" zero failed_zero "$basis" "$proof"
            run cli release-evidence classify
            assert_success
            if [[ $steps == '[3]' ]]; then
                jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<< "$output"
            else
                jq -e --arg a "$A" '.blocker.after==$a and .predecessors[0].outcome=="pending"' <<< "$output"
            fi
        done
    done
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

@test "admit requires the effective successful readiness job and exact canonical output bytes" {
    artifact_setup
    scenario prepare_active
    prepare_selection
    fixture_prepare_admission
    export GITHUB_OUTPUT="$D/writer-outputs" READY_ACTION=prepare
    export ADMISSION_B64 ADMISSION_SHA256
    ADMISSION_B64=$(base64 -w0 "$D/admission.json")
    ADMISSION_SHA256=$(sha256sum < "$D/admission.json")
    ADMISSION_SHA256=${ADMISSION_SHA256%% *}
    rm "$D/admitted.json" "$D/admission.json"

    run cli release-prepare admit
    assert_success
    assert_equal "$(cat "$GITHUB_OUTPUT")" operation=prepare
    jq -e --arg hash "$ADMISSION_SHA256" \
        '.operation=="prepare" and .owner==null and .admission_sha256==$hash' "$D/admitted.json"

    artifact_edit "jobs-$GITHUB_RUN_ID-2" \
        '.jobs += [(.jobs[0] | . + {name:"publication_ready",id:841,steps:[]})] |
         .total_count=(.jobs|length)'
    cli release-evidence collect
    : > "$GITHUB_OUTPUT"
    run cli release-prepare admit
    assert_failure
    assert_output --partial 'effective_readiness'
    test ! -s "$GITHUB_OUTPUT"
    test ! -e "$D/admitted.json"
}

@test "ready independently verifies migration and emits a writable admission for its running gate" {
    artifact_setup
    scenario activate_major
    fixture_run "$activation_before" 71 6 1 completed
    fixture_job 71 1 710 release success
    local file
    for file in "run-71" "attempt-71-1"; do
        artifact_edit "$file" '.conclusion="success"'
    done
    jq '{total_count:1,workflow_runs:[.]}' "$FIXTURE_API/run-71" > "$FIXTURE_API/list-$activation_before"
    printf '%s\n' '{"total_count":0,"artifacts":[]}' > "$FIXTURE_API/artifacts-71"
    fixture_running_readiness
    rm "$D"/{facts,classification,baseline}.json

    run cli release-prepare ready
    assert_success
    jq -e '.action=="prepare" and .version=="v1.0.0"' "$D/decision.json"
    sed -n 's/^admission_b64=//p' "$GITHUB_OUTPUT" | base64 --decode > "$D/gate.json"
    jq -e '.action=="prepare" and .readiness_attempt==2 and .readiness_job_id==834 and
           .owner==null' "$D/gate.json"
    test ! -s "$REG/tags"
}

@test "tag authority requires reviewed visible policy and unchanged workflow trees on advanced main" {
    scenario ordinary
    run cli release-evidence collect
    assert_success
    run cli release-evidence authority
    assert_failure
    assert_output --partial 'reviewed tag policy'
    fixture_authority
    run cli release-evidence authority
    assert_success
    "$REAL_GIT" commit --allow-empty -qm 'advance main without changing workflow files'
    GIT_ALLOW_PROTOCOL='file' "$REAL_GIT" push -q "$REMOTE" HEAD:refs/heads/main
    local advanced
    advanced=$("$REAL_GIT" rev-parse HEAD)
    "$REAL_GIT" checkout -q --detach "$GITHUB_SHA"
    run cli release-evidence authority
    assert_success
    "$REAL_GIT" checkout -q --detach "$advanced"
    mkdir -p .github/workflows
    printf 'name: Changed\n' > .github/workflows/new.yml
    "$REAL_GIT" add .github
    "$REAL_GIT" commit -qm change
    GIT_ALLOW_PROTOCOL='file' "$REAL_GIT" push -q "$REMOTE" HEAD:refs/heads/main
    "$REAL_GIT" checkout -q --detach "$GITHUB_SHA"
    run cli release-evidence authority
    assert_failure
    assert_output --partial 'historical workflow tree'
}

@test "on day 31 a blocked run publishes its reviewed first local proposal after interruption" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    recovery_fixture_clock 2027-01-30T16:05:00Z
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    local before_writes before_tags
    before_writes=$(wc -l < "$REG/manifest.writes")
    before_tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    GITHUB_ACTIONS=true run bash "$CI_SCRIPTS/recover-release.sh" inspect "$D" 101
    assert_failure
    assert_output --partial 'use the trusted local checkout'
    run cli recover-release inspect 101
    assert_success
    jq -e --arg now "$RECOVERY_FIXTURE_NOW" '
        .action=="prepare" and .original_bundle==null and .reruns_used==0 and
        ($now|fromdateiso8601)-(.rerun_deadline|fromdateiso8601)>=86400
    ' "$D/recovery.json"
    run cli recover-release prepare 101 "$ARCHIVE" B-first "$PIN"
    assert_success
    jq -e --arg b "$B" '.event.after==$b and .result.proposed_version=="v1.5.1"
        and .run_id==101 and .archive_id=="B-first" and .attempt==null' "$ARCHIVE/B-first/release.json"
    assert_equal "$(sha256sum < "$ARCHIVE/B-first/manifest.json" | cut -d ' ' -f1)" "$(<"$PIN")"
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$before_writes"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$before_tags"
    recovery_reviewed_identity "$ARCHIVE/B-first/release.json"
    authorize_fixture "$PIN" B-first
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    local first
    first=$(jq -er '.targets.registry[0].ref' "$ARCHIVE/B-first/release.json")
    LOSE_REPLY="$first" run cli recover-release resume 101 "$ARCHIVE" B-first "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'registry write not verified'
    fresh_runner
    local interrupted
    interrupted=$(wc -l < "$REG/manifest.writes")
    artifact_edit rulesets '. + [{id:17,source_type:"Repository",source:"cwimmer/devcontainer"}]'
    printf '%s\n' '{"id":17,"source_type":"Repository","source":"cwimmer/devcontainer", "enforcement":"active", "rules":[], "conditions":{}}' \
        > "$FIXTURE_API/ruleset-17"
    run cli recover-release resume 101 "$ARCHIVE" B-first "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'tag authority changed during interrupted recovery'
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$interrupted"
    printf '[]\n' > "$FIXTURE_API/rulesets"
    run cli recover-release resume 101 "$ARCHIVE" B-first "$approved_sha" < "$APPROVAL"
    assert_success
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$((before_writes+14))"
    jq -e --arg now "$RECOVERY_FIXTURE_NOW" '.observed_at==$now' \
        "$RELEASE_RECOVERY_REPORT_DIR/101-B-first/15-verified.json"
    recovery_published_identity
}

@test "a failed attempted report write never saves a pin or sends a mutation" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    cli recover-release prepare 101 "$ARCHIVE" attempted "$PIN"
    authorize_fixture "$PIN" attempted
    recovery_test_write_failure
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    local writes tags pins="$BATS_TEST_TMPDIR/.recovery-pins-101-attempted"
    writes=$(wc -l < "$REG/manifest.writes")
    tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    RECOVERY_FAILED_RECORD=attempted run cli recover-release resume 101 "$ARCHIVE" attempted "$approved_sha" < "$APPROVAL"
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$writes"
    assert_failure
    assert_output --partial 'cannot save checkpoint and separate digest'
    test -w "$pins"
    test ! -e "$pins/01-attempted.json.sha256"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
}

@test "a failed completion report write never reports or pins a sealed recovery" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    cli recover-release prepare 101 "$ARCHIVE" completion "$PIN"
    authorize_fixture "$PIN" completion
    recovery_test_write_failure
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    local pins="$BATS_TEST_TMPDIR/.recovery-pins-101-completion"
    RECOVERY_FAILED_RECORD=completion run cli recover-release resume 101 "$ARCHIVE" completion "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'cannot retain completion proof'
    assert_output --partial 'fixture: report write failed'
    test -s "$pins/15-verified.json.sha256"
    test -w "$pins"
    test ! -e "$pins/completion.json.sha256"
}

@test "mid-promotion policy drift and a newly queued writer each stop the next send" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    cli recover-release prepare 101 "$ARCHIVE" mid-send "$PIN"
    authorize_fixture "$PIN" mid-send
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    printf '%s\n' '[{"id":17,"source_type":"Repository","source":"cwimmer/devcontainer"}]' > "$FIXTURE_API/rulesets-after-send"
    printf '%s\n' '{"id":17,"source_type":"Repository","source":"cwimmer/devcontainer","enforcement":"active","rules":[],"conditions":{}}' \
        > "$FIXTURE_API/ruleset-17"
    printf '%s\n' '{"total_count":1,"workflow_runs":[{"id":400,"status":"queued"}]}' > "$FIXTURE_API/queued-after-send"
    local writes tags first second
    writes=$(wc -l < "$REG/manifest.writes")
    tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    first=$(jq -er '.targets.registry[0].ref' "$ARCHIVE/mid-send/release.json")
    second=$(jq -er '.targets.registry[1].ref' "$ARCHIVE/mid-send/release.json")
    RECOVERY_DRIFT=policy RECOVERY_DRIFT_REF="$first" run cli recover-release resume 101 "$ARCHIVE" mid-send "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$((writes+1))"
    assert_output --partial 'visible rules differ from reviewed tag policy'
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
    fresh_runner
    RECOVERY_DRIFT=queue RECOVERY_DRIFT_REF="$second" run cli recover-release resume 101 "$ARCHIVE" mid-send "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'competing workflow run (queued)'
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$((writes+2))"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
}

@test "retained native bindings survive unavailable logs with matching live metadata" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    cli recover-release prepare 101 "$ARCHIVE" retained "$PIN"
    authorize_fixture "$PIN" retained
    local binding="$ARCHIVE/retained/artifacts/native-101-1-amd64/binding.json" job step writes
    read -r job step < <(jq -er '[.job_id,.step_number]|@tsv' "$binding")
    mv "$FIXTURE_API/log-$job-$step" "$ORACLE/expired-producer-log"
    writes=$(wc -l < "$REG/manifest.writes")
    jq -c --arg directory "$ARCHIVE/retained" --arg sha256 "$approved_sha" \
        '.retained={$directory,$sha256}' "$RELEASE_RECOVERY_CONFIG" > "$ORACLE/config"
    cat "$ORACLE/config" > "$RELEASE_RECOVERY_CONFIG"
    fresh_runner
    run cli recover-release inspect 101
    assert_success
    jq -e '.action=="prepare" and .version=="v1.5.1"' "$D/recovery.json"
    # shellcheck disable=SC2016
    artifact_edit artifacts-101 --argjson job "$job" \
        '(.artifacts[]|select(.id==$job)).workflow_run.head_branch="other"'
    run cli recover-release inspect 101
    assert_failure
    assert_output --partial 'live metadata conflicts with retained'
    # shellcheck disable=SC2016
    artifact_edit artifacts-101 --argjson job "$job" \
        '(.artifacts[]|select(.id==$job)).workflow_run.head_branch="main"'
    sed -E 's/sha256:[a-f0-9]{64}/sha256:0000000000000000000000000000000000000000000000000000000000000000/' \
        "$ORACLE/expired-producer-log" > "$FIXTURE_API/log-$job-$step"
    run cli recover-release inspect 101
    assert_failure
    assert_output --partial 'live binding conflicts with retained'
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$writes"
}

@test "local recovery refuses isolated before flags producer timestamp and retained archive substitutions" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    cli recover-release prepare 101 "$ARCHIVE" substitutions "$PIN"
    authorize_fixture "$PIN" substitutions
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    local writes tags producer step fault earlier clean="$ORACLE/clean"
    local artifact="$ARCHIVE/substitutions/artifacts/native-101-1-amd64"
    read -r producer step < <(jq -er '[.job_id,.step_number]|@tsv' "$artifact/binding.json")
    mkdir "$clean"
    cp "$FIXTURE_API"/{artifacts-101,activity-first,jobs-101-1,"source-$producer","zip-$producer","log-$producer-$step"} "$clean/"
    writes=$(wc -l < "$REG/manifest.writes")
    tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    earlier=$("$REAL_GIT" rev-parse "$A^")
    for fault in before created deleted forced; do
        # Rebind the altered live ZIP so envelope validation, rather than
        # its byte-integrity check alone, has to reject the substitution.
        # shellcheck disable=SC2016
        artifact_edit "source-$producer" --arg fault "$fault" --arg before "$earlier" '
            .event[$fault]=(if $fault=="before" then $before else true end)'
        artifact_reseal native "$producer" "$producer" "$step"
        run cli recover-release inspect 101
        assert_failure
        assert_output --partial 'invalid envelope identity or schema'
        assert_equal "$(wc -l < "$REG/manifest.writes")" "$writes"
        assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
        cp "$clean"/{artifacts-101,"source-$producer","zip-$producer","log-$producer-$step"} "$FIXTURE_API/"
    done
    local expected
    for fault in producer timestamp bytes; do
        case $fault in
            producer)
                # shellcheck disable=SC2016
                artifact_edit jobs-101-1 --argjson id "$producer" '(.jobs[]|select(.id==$id)).id+=90000'
                expected='invalid retained binding' ;;
            timestamp)
                # shellcheck disable=SC2016
                artifact_edit activity-first --arg after "$B" '(.[]|select(.after==$after)).timestamp="2026-12-30T15:54:02Z"'
                expected='remote preconditions changed after review' ;;
            bytes)
                printf 'substitution' >> "$artifact/archive.zip"
                expected='archive files, ID or original run do not match the manifest' ;;
        esac
        run cli recover-release resume 101 "$ARCHIVE" substitutions "$approved_sha" < "$APPROVAL"
        assert_failure
        assert_output --partial "$expected"
        assert_equal "$(wc -l < "$REG/manifest.writes")" "$writes"
        assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
        cp "$clean"/{activity-first,jobs-101-1} "$FIXTURE_API/"
        cp "$clean/zip-$producer" "$artifact/archive.zip"
    done
}

@test "owner-approved Git-only recovery writes the original annotation after a denied push" {
    recovery_history_A
    export RECOVERY_CREDENTIAL_LOG="$BATS_TEST_TMPDIR/credential-trace"
    local tag_oid
    tag_oid=$(jq -er .tag.oid "$D/release.json")
    recovery_deny_git
    recovery_blocked_B
    fresh_runner 100
    recovery_source 100
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    run cli release-prepare ready
    assert_failure
    assert_output --partial 'historical workflow tree'
    run cli recover-release inspect 100
    assert_success
    jq -e '.remaining==["git"] and .required_authority.historical_workflow_gap' "$D/recovery.json"
    run cli recover-release prepare 100 "$ARCHIVE" git-only "$PIN"
    assert_success
    authorize_fixture "$PIN" git-only
    artifact_edit artifacts-100 '.artifacts |= map(.expired=true)'
    fresh_runner
    run cli recover-release inspect 100
    assert_failure
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < /dev/null
    assert_failure
    assert_output --partial 'exact owner confirmation'
    run cli recover-release resume 100 "$ARCHIVE" git-only "$(printf '%064d' 0)" < "$APPROVAL"
    assert_failure
    assert_output --partial 'separately approved digest'
    mv "$ARCHIVE/git-only" "$ARCHIVE/wrong-ID"
    run cli recover-release resume 100 "$ARCHIVE" wrong-ID "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'do not match the manifest'
    mv "$ARCHIVE/wrong-ID" "$ARCHIVE/git-only"
    printf '%s\n' tampered > "$ARCHIVE/git-only/substitution"
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'do not match the manifest'
    rm "$ARCHIVE/git-only/substitution"
    printf '%s\n' '{"id":400,"status":"queued"}' > "$FIXTURE_API/run-400"
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial 'competing workflow run'
    rm "$FIXTURE_API/run-400"
    cp "$REG/repos/devcontainer/latest" "$ORACLE/approved-alias"
    cp "$REG/repos/devcontainer/v1.4.2" "$REG/repos/devcontainer/latest"
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < "$APPROVAL"
    assert_failure
    cp "$ORACLE/approved-alias" "$REG/repos/devcontainer/latest"
    assert_equal "$(<"$RECOVERY_CREDENTIAL_LOG")" 'Actions credential'
    GIT_LOSE_REPLY=true run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < "$APPROVAL"
    assert_failure
    assert_output --partial git_acknowledgement_lost
    fresh_runner
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha" < "$APPROVAL"
    assert_success
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse refs/tags/v1.5.0)" "$tag_oid"
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
    assert_equal "$(<"$RECOVERY_CREDENTIAL_LOG")" $'Actions credential\nowner Git credential'
    local completion_sha
    completion_sha=$(<"$BATS_TEST_TMPDIR/.recovery-pins-100-git-only/completion.json.sha256")
    unset RELEASE_GIT_TOKEN
    run cli recover-release replay 100 "$ARCHIVE" git-only "$approved_sha" "$completion_sha"
    assert_success
    jq -e '.decision.action=="replay" and .decision.version=="v1.5.0"' "$D/recovery.json"
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
    assert_equal "$(<"$RECOVERY_CREDENTIAL_LOG")" $'Actions credential\nowner Git credential'
}

@test "fifty exhausted reruns publish the first local proposal using only original producers" {
    recovery_history_A
    history_finish
    recovery_blocked_B
    recovery_source 101
    exhaust_recovery_reruns 101
    recovery_fixture_clock 2027-01-01T16:05:00Z
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    local before_writes before_tags
    before_writes=$(wc -l < "$REG/manifest.writes")
    before_tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    run cli recover-release inspect 101
    assert_success
    jq -e --arg now "$RECOVERY_FIXTURE_NOW" '.reruns_used==50 and .version=="v1.5.1" and
        .action=="prepare" and .original_bundle==null and $now<.rerun_deadline' "$D/recovery.json"
    run cli recover-release prepare 101 "$ARCHIVE" B-exhausted "$PIN"
    assert_success
    jq -e '
        .event.after as $sha | .pushes[] | select(.after==$sha) | .run.attempts |
        map(.run_attempt)==[range(1;52)] and
        all(.[]; .status=="completed" and .conclusion=="failure") and
        all(.[1:][]; (.jobs | map({name,conclusion}))==[
            {name:"publication_ready",conclusion:"failure"}, {name:"release",conclusion:"skipped"}])
    ' "$ARCHIVE/B-exhausted/evidence.json"
    recovery_reviewed_identity "$ARCHIVE/B-exhausted/release.json"
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$before_writes"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$before_tags"
    authorize_fixture "$PIN" B-exhausted
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    fresh_runner
    run cli recover-release resume 101 "$ARCHIVE" B-exhausted "$approved_sha" < "$APPROVAL"
    assert_success
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$((before_writes+14))"
    jq -e --arg now "$RECOVERY_FIXTURE_NOW" '.observed_at==$now' \
        "$RELEASE_RECOVERY_REPORT_DIR/101-B-exhausted/15-verified.json"
    recovery_published_identity
}

@test "reconcile proves zero before armed only from a complete terminal mutation list" {
    artifact_setup
    scenario activate_major
    prepare_selection
    fixture_prepare_admission
    cli release-prepare freeze
    verify_prepared_upload
    fixture_cancel_frozen_writer

    cli release-evidence collect
    cli release-artifacts select evidence-only
    run cli release-publish reconcile
    assert_success
    jq -e --arg sha "$GITHUB_SHA" '.[$sha] | .writes=="zero" and .publication=="failed_zero"
        and any(.proof[]; .basis=="all_skipped" and .attempt==2 and (.steps|length)==15)' "$D/facts.json"

    artifact_edit "jobs-$GITHUB_RUN_ID-2" \
        '(.jobs[]|select(.name=="release")|.steps) |= map(select(.name!="git-final"))'
    cli release-evidence collect
    cli release-artifacts select evidence-only
    run cli release-publish reconcile
    assert_failure
    assert_output --partial "$GITHUB_SHA"
    jq -e --arg sha "$GITHUB_SHA" '.[$sha].writes=="unknown"' "$D/facts.json"
}

@test "armed publisher writes one verified version in order and creates Git last" {
    artifact_setup
    scenario activate_major
    publication_activation
    run cli release-publish arm
    assert_success
    run cli release-publish write 2
    assert_failure
    test ! -s "$REG/tags"
    local n
    for n in {1..14}; do
        cli release-publish write "$n"
        run ! "$REAL_GIT" --git-dir="$REMOTE" show-ref --verify refs/tags/v1.0.0
    done
    run cli release-publish git
    assert_success
    assert_equal "$(wc -l < "$REG/tags")" 14
    assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$after"
    cmp "$REG/tags" "$REG/manifest.writes"
    cli release-publish outcome
    jq -e '.phase=="git-final" and .reason=="verified" and
        .proposal.id==901 and (.verified|length)==15' "$D/outcome.json"
}

@test "arming uses the successful workflow binding without unfinished job steps or logs" {
    artifact_setup
    scenario activate_major
    publication_activation
    local log="$FIXTURE_API/log-832-33" marker
    marker=$(<"$log")
    rm "$log"
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '(.jobs[]|select(.name=="release")).steps=[]'
    export BIND_OUTCOME=failure BINDING="$marker"
    run cli release-publish arm
    assert_failure
    assert_output --partial 'binding'
    test ! -e "$D/armed.json"
    run cli release-publish report
    assert_success
    assert_line --partial "Pending \`refs/tags/v1.0.0\`"
    assert_line --partial "Pending \`ghcr.io/cwimmer/devcontainer-opencode1:v1.0.0\`"
    assert_equal "$(grep -c '^- .*expected' <<< "$output")" 15
    BIND_OUTCOME=success BINDING=${marker/ 901 / 904 }
    run cli release-publish arm
    assert_failure
    assert_output --partial 'binding'
    BINDING=$marker
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '(.jobs[]|select(.name=="release")) |= del(.steps)'
    run cli release-publish arm
    assert_success
    test ! -s "$REG/manifest.writes"
    GITHUB_OUTPUT="$D/binding-output" bash "$CI_SCRIPTS/release-artifacts.sh" bind release > "$D/binding-stdout"
    assert_equal "$(<"$D/binding-output")" "binding=$marker"
    assert_equal "$(<"$D/binding-stdout")" "$marker"
}

@test "arming refuses fresh preparation after a native producer binding disappears" {
    artifact_setup
    scenario activate_major
    publication_activation
    local job step
    read -r job step < <(jq -r '.producers.arm64|[.job_id,.step_number]|@tsv' "$D/selection.json")
    rm "$FIXTURE_API/log-$job-$step"
    run cli release-publish arm
    assert_failure
    assert_output --partial 'binding'
    test ! -e "$D/armed.json"
    test ! -s "$REG/manifest.writes"
}

@test "a cancelled successfully armed writer with every mutation skipped folds on a successor" {
    history_142
    cli release-publish arm
    history_end cancel
    artifact_edit jobs-92-1 '(.jobs[].steps[]|select(.name=="armed")).conclusion="success"'
    successor_ready
    jq -e --arg a "$A" '.[$a] | .writes=="zero" and .publication=="failed_zero" and
        any(.proof[];.basis=="all_skipped")' "$D/facts.json"
    jq -e '.predecessors[0].outcome=="failed_checks"' "$D/classification.json"
    jq -e '.proposed_version=="v1.5.0"' "$D/result.json"
}

@test "a proven pre-send alias read failure can resume when access is restored" {
    artifact_setup
    scenario activate_major
    publication_activation
    run publish_until 4 denied_read
    assert_failure
    assert_output --partial 'cannot read destination'
    jq -e '.phase=="registry-04" and .request==null and .reason=="authority"' "$D/outcome.json"
    local native
    native=$(jq -er .producers.amd64.id "$D/release.json")
    # shellcheck disable=SC2016
    artifact_edit "artifacts-$GITHUB_RUN_ID" --argjson id "$native" '(.artifacts[]|select(.id==$id)).expired=true'
    rm "$FIXTURE_API/zip-$native"
    fresh_runner
    run retry_run
    assert_success
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$after"
}

@test "partial recovery refuses a replaced prior annotated tag with identical exact images" {
    history_142
    cli release-publish arm
    cli release-publish write 1
    history_end partial
    local replacement
    replacement=$({
        "$REAL_GIT" --git-dir="$REMOTE" cat-file tag refs/tags/v1.4.2
        printf '\nDifferent annotation; same machine metadata.\n'
    } | "$REAL_GIT" --git-dir="$REMOTE" mktag)
    "$REAL_GIT" --git-dir="$REMOTE" update-ref refs/tags/v1.4.2 "$replacement"
    history_begin 92 03
    run cli release-prepare ready
    assert_failure
    assert_output --partial frozen_baseline_drift
    assert_output --partial "$A"
    assert_equal "$(wc -l < "$REG/manifest.writes")" 1
}

@test "ready uses v1.4.2 as its discovery bound without completed release archives" {
    history_seed_142
    local bound=$after
    rm "$FIXTURE_API/list-$activation_after" "$FIXTURE_API/list-$bound" \
        "$FIXTURE_API/zip-901" "$FIXTURE_API/zip-9110"
    history_push 92 minor
    history_start 92 02 first
    jq -e --arg a "$after" '[.pushes[].after]==[$a]' "$D/evidence.json"
    jq -e --arg sha "$bound" '.identity.prior_release // .prior_release | .sha==$sha and .tag=="v1.4.2"' \
        "$D/identity.json"
    jq -e '.proposed_version=="v1.5.0"' "$D/result.json"
}

@test "fresh replay uses verified completed history when its release archive expires" {
    history_seed_142
    artifact_edit artifacts-91 '(.artifacts[]|select(.id==9110)).expired=true'
    rm "$FIXTURE_API/zip-9110"
    history_start 91 02
    jq -e '.action=="replay" and .version=="v1.4.2"' "$D/decision.json"
    test ! -e "$D/owner.json"
    test ! -s "$REG/manifest.writes"
    # The same direct marker and exact triplet outlive a missing Git response.
    artifact_edit jobs-91-1 '(.jobs[]|select(.name=="release")) |=
        (.conclusion="failure" | (.steps[]|select(.name=="git-final")).conclusion="failure")'
    artifact_edit attempt-91-1 '.conclusion="failure"'
    run cli release-prepare ready
    assert_success
    jq -e '.action=="replay" and .version=="v1.4.2"' "$D/decision.json"
}

@test "an unpaired older exact widens discovery before it can be bypassed" {
    history_seed_142
    cp "$REG/repos/devcontainer/v1.0.0" "$REG/repos/devcontainer/v1.3.9"
    history_push 92 minor
    history_begin 92 02 first
    run cli release-prepare ready
    assert_failure
    jq -e --arg activation "$activation_after" '.pushes[0].after==$activation' "$D/evidence.json"
    test ! -s "$REG/manifest.writes"
}

@test "a later verified write settles an interrupted alias in completed history" {
    artifact_setup
    scenario activate_major
    publication_activation
    run publish_until 13 lost
    assert_failure
    # The first writer disappeared before it could publish the receipt.
    artifact_edit "artifacts-$GITHUB_RUN_ID" '.artifacts|=map(select(.id!=902)) | .total_count=(.artifacts|length)'
    artifact_edit "jobs-$GITHUB_RUN_ID-2" '
        (.jobs[].steps[]|select(.name|endswith("outcome"))).conclusion="skipped"'
    fresh_runner
    retry_run
    history_time=2026-12-30T16:02 history_end complete_resume
    fresh_runner
    cli release-inventory scan
    cli release-evidence collect
    cli release-artifacts select evidence-only
    run cli release-publish reconcile
    assert_success
    jq -e --arg sha "$GITHUB_SHA" '.[$sha].writes=="complete"' "$D/facts.json"
    assert_equal "$(wc -l < "$REG/manifest.writes")" 14
}

@test "a candidate direct read conflict persists the blocked owner and target" {
    history_142
    local ref path
    ref=$(jq -er '.targets.registry[0].ref' "$D/release.json")
    history_end cancel
    fresh_runner
    cli release-inventory scan
    cli release-evidence collect
    cli release-artifacts select evidence-only
    path=${ref##*/}
    cp "$REG/repos/${path%:*}/v1.4.2" "$REG/repos/${path/:/\/}"
    run cli release-publish reconcile
    assert_failure
    assert_output --partial "$A"
    jq -e --arg sha "$A" --arg ref "$ref" '.[$sha] |
        .writes=="unknown" and .publication=="blocked" and .target.ref==$ref and
        .target.expected==null and (.target.observed|startswith("sha256:"))' "$D/facts.json"
    run cli release-publish report
    assert_output --partial "$ref"
}

@test "report records final descriptor failure on every affected alias and Git remains pending" {
    artifact_setup
    scenario activate_major
    publication_activation
    cli release-publish arm
    local n repo=ghcr.io/cwimmer/devcontainer digest
    for n in {1..14}; do cli release-publish write "$n"; done
    digest=$(jq -er '.[]|select(.image=="base")|.layers[0].digest' "$REG/records-amd64.json")
    MISSING_LIVE="$repo@$digest" run cli release-publish git
    assert_failure
    run cli release-publish report
    assert_success
    assert_output --partial "$digest"
    local tag
    for tag in v1.0.0 v1.0 v1 latest opencode opencode2; do
        assert_line --partial "Uncertain \`$repo:$tag\`"
    done
    assert_line --partial "Pending \`refs/tags/v1.0.0\`"
    assert_line --partial "Verified \`ghcr.io/cwimmer/devcontainer-opencode1:v1.0.0\`"
}

@test "report retains the observed digest at a destination that changed after arming" {
    artifact_setup
    scenario activate_major
    publication_activation
    cli release-publish arm
    local ref path actual
    ref=$(jq -er '.targets.registry[0].ref' "$D/release.json")
    path=${ref##*/}
    cp "$REG/repos/${path%:*}/latest" "$REG/repos/${path/:/\/}"
    actual=$(inventory_fixture_digest "$REG/repos/${path/:/\/}")
    run cli release-publish write 1
    assert_failure
    run cli release-publish report
    assert_success
    assert_line --regexp "Uncertain .*${ref}.*observed .${actual}."
    test ! -s "$REG/manifest.writes"
}

assert_workflow_interruptions() {
    local n fault run first try
    for n in "$@"; do (
        workflow_activation
        if [[ $n == 1 ]]; then workflow_native_arm; fi
        cd "$BATS_TEST_TMPDIR" || return
        run=$GITHUB_RUN_ID first=$GITHUB_RUN_ATTEMPT
        if [[ $n == git ]]; then fault=git
        elif [[ $n == 11 ]]; then fault=hard:11
        else printf -v fault 'lost:%02d' "$n"; fi
        run run_push A 02 "$fault"
        assert_failure
        assert_output --partial "$(if [[ $n == git ]]; then printf git_acknowledgement_lost; else printf 'registry write not verified'; fi)"
        fresh_runner
        cd "$BATS_TEST_TMPDIR" || return
        if [[ $n == git ]]; then snapshot_mutations; fi
        if [[ $n =~ ^1[0-4]$ ]]; then
            run run_push A 03
            assert_success
            assert_equal "$(wc -l < "$ORACLE/readiness-jobs")" 2
            assert_equal "$(tail -1 "$ORACLE/readiness-actions")" resume
            cmp "$ORACLE/original-snapshot" "$ORACLE/resumed-snapshot"
        else
            run retry_publisher A 03
            assert_success
            assert_equal "$(cat "$ORACLE/readiness-actions")" prepare
            try=$((first+1))
            cmp "$ORACLE/publisher-inputs-$run-$first" "$ORACLE/publisher-inputs-$run-$try"
            if [[ $n == git ]]; then
                assert_equal "$(tail -1 "$ORACLE/operations")" complete
                assert_mutations_unchanged
            fi
        fi
        assert_success
        if [[ $n != git ]]; then assert_equal "$(tail -1 "$ORACLE/operations")" resume; fi
        cmp "$ORACLE/original-owner" "$ORACLE/resume-owner"
        assert_equal "$(wc -l < "$REG/tags")" 14
        assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
        assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse refs/tags/v1.0.0)" "$(cat "$ORACLE/planned-oid")"
        assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$GITHUB_SHA"
    ); done
}

@test "publisher-only retry resumes registry-01 after native staging" {
    assert_workflow_interruptions 1
}

@test "publisher-only retry resumes registry-02" {
    assert_workflow_interruptions 2
}

@test "publisher-only retry resumes registry-03" {
    assert_workflow_interruptions 3
}

@test "publisher-only retry resumes registry-04" {
    assert_workflow_interruptions 4
}

@test "publisher-only retry resumes registry-05" {
    assert_workflow_interruptions 5
}

@test "publisher-only retry resumes registry-06" {
    assert_workflow_interruptions 6
}

@test "publisher-only retry resumes registry-07" {
    assert_workflow_interruptions 7
}

@test "publisher-only retry resumes registry-08" {
    assert_workflow_interruptions 8
}

@test "publisher-only retry resumes registry-09" {
    assert_workflow_interruptions 9
}

@test "fresh readiness resumes registry-10" {
    assert_workflow_interruptions 10
}

@test "fresh readiness resumes registry-11 after hard cancellation" {
    assert_workflow_interruptions 11
}

@test "fresh readiness resumes registry-12" {
    assert_workflow_interruptions 12
}

@test "fresh readiness resumes registry-13" {
    assert_workflow_interruptions 13
}

@test "fresh readiness resumes registry-14" {
    assert_workflow_interruptions 14
}

@test "publisher-only retry verifies lost Git acknowledgement without another upload or write" {
    assert_workflow_interruptions git
}

@test "a previously verified alias restored to its prior digest stops recovery" {
    artifact_setup
    scenario activate_major
    publication_activation
    run publish_until 13 lost
    assert_failure
    jq -er '.migration[]|select(.ref=="ghcr.io/cwimmer/devcontainer:latest")|.bytes' \
        "$D/release.json" | base64 -d > "$REG/repos/devcontainer/latest"
    cp "$REG/manifest.writes" "$REG/writes-before-retry"
    fresh_runner
    run retry_run
    assert_failure
    assert_output --partial 'drift'
    cmp "$REG/writes-before-retry" "$REG/manifest.writes"
}

@test "retained admission treats a verified lost Git reply as complete and cannot arm" {
    artifact_setup
    scenario activate_major
    publication_activation
    run publish_until git lost
    assert_failure
    assert_output --partial git_acknowledgement_lost
    cp "$REG/manifest.writes" "$REG/writes-before-retry"
    fresh_runner
    run retry_completed_publisher
    assert_success
    jq -e '.operation=="complete" and .owner.id==901' "$D/admitted.json"
    jq -e --arg sha "$GITHUB_SHA" '.[$sha].original_context |
        .run_id=="9007199254740993" and .start=="2026-12-30T16:00:00Z" and .end=="2026-12-30T16:01:00Z"' \
        "$D/facts.json"
    run cli release-publish arm
    assert_failure
    assert_output --partial no_writable_operation
    cmp "$REG/writes-before-retry" "$REG/manifest.writes"
}

@test "first rejection receipt proves zero but a delayed first PUT stays uncertain after 404" {
    artifact_setup
    local fault
    for fault in reject delay; do (
        scenario activate_major
        publication_activation
        run publish_until 1 "$fault"
        assert_failure
        assert_output --partial 'registry write not verified'
        fresh_runner
        cli release-inventory scan
        cli release-evidence collect
        cli release-artifacts select evidence-only
        run cli release-publish reconcile
        assert_success
        if [[ $fault == reject ]]; then
            jq -e --arg sha "$GITHUB_SHA" '.[$sha] | .writes=="zero" and .publication=="failed_zero"
                and any(.proof[]; .basis=="rejected")' "$D/facts.json"
        else
            jq -e --arg sha "$GITHUB_SHA" '.[$sha] | .writes=="uncertain"' "$D/facts.json"
            test ! -s "$REG/tags"
            local ref
            ref=$(<"$REG/delayed-ref")
            local package=${ref%:*}
            cp "$REG/delayed-index" "$REG/repos/${package##*/}/${ref##*:}"
            printf '%s\n' "$ref" >> "$REG/tags"
            run retry_run
            assert_success
            assert_equal "$(wc -l < "$REG/tags")" 14
        fi
    ); done
}

@test "a pinned local completion replays the folded minor without a hosted Git acknowledgment" {
    history_seed_142
    history_push 99 minor
    local failed=$after
    history_begin 99 02 first
    history_end blocked
    artifact_edit jobs-99-1 '.jobs |= map(select(.name=="build")|.conclusion="failure") | .total_count=(.jobs|length)'
    history_push 100 patch
    history_begin 100 03 first
    history_end blocked
    recovery_source 100
    export ARCHIVE="$BATS_TEST_TMPDIR/owner" PIN="$BATS_TEST_TMPDIR/pin"
    run cli recover-release prepare 100 "$ARCHIVE" folded "$PIN"
    assert_success
    jq -e --arg failed "$failed" '.version=="v1.5.0" and .identity.predecessors[0].after==$failed' \
        "$ARCHIVE/folded/release.json"
    authorize_fixture "$PIN" folded
    export RELEASE_REGISTRY_WRITE_TOKEN=fixture-token
    run cli recover-release resume 100 "$ARCHIVE" folded "$approved_sha" < "$APPROVAL"
    assert_success
    local completion_sha report wrong_sha writes tags
    completion_sha=$(<"$BATS_TEST_TMPDIR/.recovery-pins-100-folded/completion.json.sha256")
    artifact_edit artifacts-100 '.artifacts |= map(.expired=true)'
    fresh_runner
    unset RELEASE_REGISTRY_WRITE_TOKEN RELEASE_GIT_TOKEN
    report="$RELEASE_RECOVERY_REPORT_DIR/100-folded/completion.json"
    wrong_sha=$(printf '%064d' 0)
    writes=$(wc -l < "$REG/manifest.writes")
    tags=$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)
    run cli release-prepare ready
    assert_failure
    assert_output --partial unexplained_git_completion
    run cli recover-release replay 100 "$ARCHIVE" folded "$approved_sha" "$wrong_sha"
    assert_failure
    assert_output --partial 'independently pinned digest'
    cp "$report" "$D/completion"
    printf '\n' >> "$report"
    run cli recover-release replay 100 "$ARCHIVE" folded "$approved_sha" "$completion_sha"
    assert_failure
    assert_output --partial 'missing or changed completion pin'
    cp "$D/completion" "$report"
    GITHUB_ACTIONS=true run bash "$CI_SCRIPTS/recover-release.sh" replay "$D" 100 \
        "$ARCHIVE" folded "$approved_sha" "$completion_sha"
    assert_failure
    assert_output --partial 'use the trusted local checkout'
    run cli recover-release replay 100 "$ARCHIVE" folded "$approved_sha" "$completion_sha"
    assert_success
    jq -e --arg failed "$failed" '
        .decision.action=="replay" and .result.proposed_version=="v1.5.0" and
        .result.winning_sha==$failed and
        (.classification.predecessors[0] | .after==$failed and .outcome=="failed_checks")
    ' "$D/recovery.json"
    assert_equal "$(wc -l < "$REG/manifest.writes")" "$writes"
    assert_equal "$("$REAL_GIT" --git-dir="$REMOTE" for-each-ref refs/tags)" "$tags"
    run grep -E '^(push|-c)$' "$GIT_TRANSPORT_LOG"
    assert_failure 1
}

@test "authority failure on the first destination read preserves validated entitlement" {
    artifact_setup
    scenario activate_major
    publication_activation
    run publish_until 1 denied_read
    assert_failure
    assert_output --partial 'cannot read destination'
    test ! -s "$REG/manifest.writes"
    fresh_runner
    cli release-inventory scan
    cli release-evidence collect
    cli release-artifacts select evidence-only
    run cli release-publish reconcile
    assert_success
    jq -e --arg sha "$GITHUB_SHA" '.[$sha] | .writes=="zero" and .publication=="blocked"
        and any(.proof[]; .basis=="pre_send" and .reason=="authority")' "$D/facts.json"
}
