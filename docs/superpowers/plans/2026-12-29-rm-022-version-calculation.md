# RM-022 Read-only Image Version Previews Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show one reproducible, conditional version preview for Base, OpenCode v1 and OpenCode v2 on each eligible `main` push.

**Architecture:** Share RM-021's checked walk and message validation with an offline Bash entry point. Git establishes applicable completed history, `svu` performs explicit increments, and the existing read-only `source` job supplies live inputs. RM-024 owns activation approval, durable outcomes, allocation and publication.

**Tech Stack:** Bash, Git, jq, svu 3.4.4, BATS, GitHub Actions on Ubuntu 24.04.

**Spec:** [Approved design at fa9b257](../specs/2026-12-29-rm-022-version-calculation-design.md). Read alongside the [working agreement](../../wiki/roadmap.md#working-agreement) and [RM-022 brief](../../wiki/briefs/rm-022-version-calculation.md).

## Global Constraints

- Only original pushes to `refs/heads/main` or reruns of those events qualify. Direct pushes, docs and merges all count.
- Preserve RM-021's boundary `8decb626a8cf06bd7b9b1b84159ac0bc262ae687`, default behavior, diagnostics and exit codes.
- Validate every commit in `before..after` across all parents once per calculation. Highest explicit declaration wins once: `major > minor > patch`; smallest full SHA breaks ties.
- Use `svu` 3.4.4, exact `--tag.pattern`, never `svu next`, an implicit patch, custom increment arithmetic or synthetic release tags. First approved U24 version: `v1.0.0`.
- No network or persistent writes from the calculator. Preserve all U24 gates, permissions, concurrency and superseded-run behavior. No new publication inputs.
- No repository-authored Python, tool downloads during source tests or devcontainer configuration changes. Owner handles local `svu` provisioning.
- Wait for explicit plan approval. No branch creation, pushes, publication or downstream edits without separate authorization.
- Use scoped commits on the authorized checkout. Each commit command below assumes compatible internal maintenance; reassess consumer impact per `AGENTS.md` before committing. Never include unrelated changes.

## Review Focus

- A failed walk or parser that already emitted valid output must never yield a partial winner (Task 1).
- Empty output from a failed tag query must never enable bootstrap (Tasks 2, 5).
- A local `.svu.yml`, environment override or asdf shim must never change the returned version (Task 3).
- A merged maintenance line or a future tag on a rerun must never silently redefine the main baseline (Tasks 3–4).
- A retry after several failures have been folded into a release must never manufacture a new push (Task 4).

---

## File and interface map

| File | Responsibility |
|---|---|
| `scripts/validate-commit-message.sh`, `scripts/ci/validate-push.sh` | Add opt-in declaration output and reuse the existing range reader. |
| New `scripts/ci/push-range.sh` | Shared checked Git reads, fixed exemption and validation outcomes. |
| New `scripts/ci/version-preview.sh` | Offline request, ordering, winner, `svu` and JSON result. |
| New `scripts/ci/release-history.sh` | Tag inventory, peeling, main lineage, replay and conflict checks. |
| New `scripts/ci/preview-push.sh` | Hosted event adapter, remote inventory and safe summary. |
| `.github/workflows/image-build.yaml` | Pinned host tool and advisory push step only. |
| `tests/test-validation-hooks-support.bats` | Parser parity, stored messages and push-driver regressions. |
| New `tests/test-version-preview-support.bats`, `tests/test_helper/version-preview.bash` | Disposable repositories, real tool, offline contract and write checks. |
| `tests/run-source-tests.sh`, `tests/test-source-runner-support.bats` | Register suite in the runner; exercise the unchanged automatic inventory comparison. |
| `tests/test-native-ci-support.bats`, `tests/test_helper/native-workflow.jq` | Provisioning and workflow mutation tests. |
| `CONTRIBUTING.md`, affected wiki pages listed in Task 6 | Offline usage, handoff, evidence and limits. |

Use a single JSON object on stdin. This is the **hypothetical** live form; replace illustrative IDs with full Git IDs in fixtures:

```json
{
  "event":"push","repository":"cwimmer/devcontainer","ref":"refs/heads/main",
  "before":"BASE","after":"TIP","created":false,"deleted":false,"forced":false,
  "mode":"preview","tags":[],"activation":null,"prior_release":null,
  "predecessors":[],"disposition":null
}
```

`tags` is a required array of `{ref,oid}` using direct `refs/tags/...` object IDs.
An empty array means a successfully captured empty snapshot. `activation` is
the approved `{before,after}` on the same repository/ref. `prior_release`
is `{tag,sha}`. `predecessors` is oldest first, each `{before,after,outcome}`
on the same ref; supported outcomes: `failed_checks`, `invalid_messages`,
`pending`, `awaiting_publication`. Optional `main_releases` lists ordered
`{tag,sha}` main endpoints from activation through the baseline to disambiguate
merged lines. `disposition` is null for a new calculation, or
`{kind:"completed"|"included",tag,sha,before,after}` for the original tuple.
Run/attempt numbers are diagnostic only. No input can override validation.

Return exactly the design's JSON fields, including null fields and
`invalid_ancestor_shas:[]`. Add `covering_release:{tag,sha}` for
`already_included`. Exit 0 for `preview`, `pending`, `replay`; exit 1 for
policy refusal and 2 for input/history/tool errors, both `refused` with a
stable reason and no proposal. Print diagnostics to stderr. Use
`run --separate-stderr` in BATS. All shell helpers below return an exit
status; output types describe stdout or named files.

### Task 1: Expose valid declarations without changing enforcement

**Files:** Modify both validators and `tests/test-validation-hooks-support.bats`; create `scripts/ci/push-range.sh`.

**Interfaces:** `bash scripts/validate-commit-message.sh [--print-bump] FILE [SHA]` optionally emits one lowercase word. Sourced `validate_range BEFORE AFTER CREATED DIR` writes `DIR/valid` (`SHA<TAB>bump`) and `DIR/invalid` (one SHA per line). Return 0 valid, 1 policy errors, 2 infrastructure failure. Caller owns fresh scratch directory and cleanup.

- [ ] **Write the failing test.** Use existing `store_message`/`run_range` fixtures and real Git. Assert ordinary success stays silent, opt-in normalizes Git whitespace, and duplicate, breaking mismatch, partial parser output and partial walk never yield usable declarations.

```bash
@test "only accepted Git trailers emit a declaration" {
    printf 'docs: note\n\nRelease-Bump:   minor\n' > message
    run bash "$validator" --print-bump message
    assert_success
    assert_output minor
    printf 'fix!: change\n\nRelease-Bump: patch\n' > message
    run --separate-stderr bash "$validator" --print-bump message
    assert_failure 1
    assert_output ''
}
```

- [ ] **Red:** `bash tests/run-bats.sh test-validation-hooks-support.bats` must fail the new valid opt-in assertion before changes.
- [ ] **Expose the accepted value** only after the existing isolated Git parser and all policy checks pass. Keep default file/SHA invocation and error handling intact.
- [ ] **Share the walk** by moving the boundary, object checks, checked `rev-list`, message extraction and validation loop into `push-range.sh`. Preserve original creation and non-forward validation behavior. Separate the driver's `HEAD == after` check from historical range reads; both public entry points check their own event tip. Collect all policy failures, discard results on tool error. Keep the ordinary driver silent on success.
- [ ] **Adapt `run_range`** to copy the shared helper and substitute its fixed boundary exactly once in the disposable copy. Exercise `make_mixed_push`: assert two valid rows, the exact bad SHA, status 1 and no accepted partial range. Keep the existing partial-read faults and temporary cleanup assertions.
- [ ] **Green:** `bash tests/run-bats.sh test-validation-hooks-support.bats` passes the full corpus, local hooks, bypassed merge, creation, history, parser and tool errors.
- [ ] **Commit:** `git commit -m 'refactor(ci): share validated push declarations' -m 'Release-Bump: patch' -- scripts/validate-commit-message.sh scripts/ci/validate-push.sh scripts/ci/push-range.sh tests/test-validation-hooks-support.bats` after staging only those paths.

### Task 2: Validate push inputs and preview first activation

**Files:** Create `scripts/ci/version-preview.sh`, `scripts/ci/release-history.sh`, `tests/test-version-preview-support.bats`, `tests/test_helper/version-preview.bash`; modify `tests/run-source-tests.sh`. Exercise `tests/test-source-runner-support.bats`.

**Interfaces:** `bash scripts/ci/version-preview.sh` uses the JSON contract above and Task 1. `verify_inventory REQUEST DIR` writes checked canonical `tag<TAB>sha` rows to `DIR/releases`. Fixture `new_history` initializes a disposable repo and boundary, `push_batch BUMP...` sets `$before`, `$after`, `$request` (file path) and `$commits` (indexed SHA array); `missing` creates a bypassed message. `preview` runs the entry point with `$request` and captures status/stdout/stderr; `change_request FILTER` applies jq to the request. `snapshot_tags` refreshes fixture inventory explicitly.

- [ ] **Write failing BATS cases** using `test_helper/common`, `load_bats_helpers` and the new helpers. Include a direct valid batch, invalid final declaration, multiple real merges sharing a side ancestor, an invalid side commit and a winning merge. Compare the unique validated SHA set against `git rev-list "$before..$after"`. Exercise each event flag, zero, equal, shortened and missing IDs, wrong HEAD, wrong ref, non-ancestor, shallow, missing parent and unreachable boundary.

```bash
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
    assert_failure 2
    jq -e '.status=="refused" and .proposed_version==null' <<<"$output"
}
```

- [ ] **Red for registration:** `bash tests/run-bats.sh test-source-runner-support.bats` fails the inventory comparison with the unregistered `test-*-support.bats` file. Add the suite to `tests/run-source-tests.sh`; retain the existing glob comparison without duplicating its list.
- [ ] **Red for behavior:** `bash tests/run-bats.sh test-version-preview-support.bats` fails on absent calculator. Keep fixtures independent of production checkout history: copy scripts, substitute only the fixture boundary as in Task 1, isolate Git identity/config/hooks, use real commits and capture inventory independently of the calculator.
- [ ] **Implement input checks and output** in `version-preview.sh`. Require one well-typed request, exact event flags and full IDs, `HEAD == after`, full forward ancestry and boundary reachable from `before`. Disable lazy fetch and replacement objects. Reject shallow, grafted or incomplete walks. Use Task 1 for the current range; surface all invalid SHAs without a winner. Rank valid rows by impact then bytewise SHA. Use one JSON emitter for every terminal status.
- [ ] **Test annotated inventory in isolation.** In a disposable history create `git tag -a v1.4.2 -m 'U24 release' HEAD`. Capture `oid=$(git rev-parse refs/tags/v1.4.2)` and `sha=$(git rev-parse 'refs/tags/v1.4.2^{commit}')`; assert `[[ $oid != "$sha" ]]`. Have `snapshot_tags` record the direct OID (`git show-ref --tags` without dereferencing). Call `verify_inventory` directly: expect success and the exact row `v1.4.2<TAB>$sha` in `DIR/releases`. Substitute the peeled SHA in the supplied inventory and require rejection. Keep the annotated noncommit and other mismatch cases.
- [ ] **Implement inventory checks** in `release-history.sh`: compare direct local and supplied canonical ref/OID sets before peeling. Reject duplicates and mismatches, then peel annotated or lightweight targets to commits and use only those commit SHAs for ancestry and baseline identity. Check ancestry read status. Ignore unrelated names, aliases, prereleases, leading-zero and build suffixes. Require successful enumeration before using empty results.
- [ ] **Implement bootstrap rules.** Empty verified release history allows only hypothetical `preview` or `activate` matching the exact approved tuple. Return `v1.0.0` for valid input and no baseline. Reject mismatched approvals, unexpected full tags and active mode missing activation. Repeating hypothetical previews consumes nothing. Task 4 will handle completed activation replays before these bootstrap checks.
- [ ] **Green:** `bash tests/run-bats.sh test-version-preview-support.bats test-source-runner-support.bats` passes, including absent vs empty inventory, unmatched tags, annotated noncommit, valid activation and invalid activation.
- [ ] **Commit** staged task paths only with `git commit -m 'feat(ci): preview the first validated U24 release' -m 'Release-Bump: patch'`.

### Task 3: Select completed history and increment with real svu

**Files:** Modify both new calculator scripts, the version suite/helper, `.github/workflows/image-build.yaml`, `tests/test_helper/native-workflow.jq`, `tests/test-native-ci-support.bats`.

**Interfaces:** `select_prior REQUEST DIR` validates activation and expected baseline against `DIR/releases`, returning `{tag,sha}`. `increment BUMP TAG` returns a canonical full tag or fails. Fixture `seed_release TAG` creates an approved `v1.0.0` endpoint and, if later, a known baseline on main. `complete_release TAG` tags the fixture tip and updates the next request's history. Only fixture setup creates tags.

- [ ] **Write the acceptance tests** with `push_batch` inheriting active mode from `seed_release`. Assert exact winner SHA, smallest SHA on ties, all handoff fields and null proposal on rejection. Keep the first four pushes consecutive:

```bash
@test "one explicit svu increment per successful main push" {
    new_history
    seed_release v1.4.2
    while read -r expected impacts; do
        read -ra batch <<<"$impacts"
        push_batch "${batch[@]}"
        preview
        assert_success
        assert_equal "$(jq -r .proposed_version <<<"$output")" "$expected"
        complete_release "$expected"
    done <<'CASES'
v1.4.3 patch patch patch
v1.5.0 patch minor patch
v2.0.0 major minor patch
v2.0.1 patch
CASES
}
@test "minor crosses nine numerically" {
    new_history
    seed_release v1.9.9
    push_batch minor
    preview
    assert_success
    assert_equal "$(jq -r .proposed_version <<<"$output")" v1.10.0
}
@test "major cannot mask missing impact" {
    new_history
    seed_release v2.1.2
    push_batch major missing
    preview
    assert_failure 1
    jq -e '.winning_sha==null and .proposed_version==null' <<<"$output"
}
```

- [ ] **Exercise the annotated baseline end to end.** Extend `seed_release TAG [annotated]` to create the selected baseline as an annotated tag when requested, using Task 2's direct inventory and peeled baseline. Verify ancestry, handoff and the real `svu` increment:

```bash
@test "annotated release uses the tag object for inventory and commit for history" {
    new_history
    seed_release v1.4.2 annotated
    oid=$(git rev-parse refs/tags/v1.4.2)
    sha=$(git rev-parse 'refs/tags/v1.4.2^{commit}')
    [[ $oid != "$sha" ]]
    push_batch minor
    git merge-base --is-ancestor "$sha" "$before"
    jq -e --arg oid "$oid" 'any(.tags[]; .ref=="refs/tags/v1.4.2" and .oid==$oid)' "$request"
    preview
    assert_success
    jq -e --arg sha "$sha" '.prior_release=={tag:"v1.4.2",sha:$sha} and
      .proposed_version=="v1.5.0"' <<<"$output"
}
```

- [ ] **Add history and tool regressions.** Assert `v1.10.0` outranks `v1.9.9`, later off-line v1 and confirmed merged maintenance tags leave v2 intact, ambiguous merges refuse, and stale baseline, same-commit conflicts, regression, target collision, missing activation or wrong tag OID fail. Assert `svu` invocation uses exact prior even with newer unrelated tags. Test hostile `.svu.yml` and `SVU_*`, unavailable tool, malformed output and nonzero exit after valid output. Mutate workflow setup to remove version or digest and expect `workflow_check` failure.
- [ ] **Test provisioning offline in `tests/test-native-ci-support.bats`.** Extract the entire actual setup body with `jq -er '.jobs.source.steps[4].run' "$WORKFLOW_JSON" > provision` and run `bash -e provision` in a disposable checkout with fresh `RUNNER_TEMP` and empty `GITHUB_PATH` per case. Stub the parser setup, download and checksum input at the fixture boundary. Supply a local tarball containing an executable `svu` stub; verify the checksum command receives the pinned digest and archive path. Exercise real extraction, version parsing and path export without copying the workflow logic into the test.
  - Valid digest and `GitVersion:    3.4.4` amid other version fields: `assert_success`, exactly one path line pointing to the extracted executable's directory, and `[[ -x "$(cat "$GITHUB_PATH")/svu" ]]`.
  - Digest failure: `assert_failure`, `[[ ! -s $GITHUB_PATH ]]` and no invocation of the archive's executable.
  - Valid digest and `GitVersion:    3.4.40` with `3.4.4` in another field: `assert_failure` and `[[ ! -s $GITHUB_PATH ]]`.
- [ ] **Red:** `bash tests/run-bats.sh test-version-preview-support.bats test-native-ci-support.bats` fails on active history and missing pinned setup.
- [ ] **Resolve the real executable before fixture isolation.** Follow `native_updatecli_binary` in `tests/test-updatecli-support.bats`. At the start of BATS `setup`, before `new_history`, `cd`, or changes to `HOME`, `PATH` or configuration, resolve `command -v svu`; for an asdf shim use `asdf which svu` with the checkout's original version selection. Retain the absolute executable path, verify it is executable and expose its directory ahead of shims on the fixture `PATH`. Confirm a real increment still works outside the checkout with isolated `HOME` and no asdf selection there. Keep intentional tool-failure stubs first for their own cases.
- [ ] **Provision `svu` with this task** so the first mandatory real-tool tests can pass in hosted CI. Append to source step 4 after workflow parser setup to retain step 5/6 positions. On `ubuntu-24.04` x64 download `https://github.com/caarlos0/svu/releases/download/v3.4.4/svu_3.4.4_linux_amd64.tar.gz` under `$RUNNER_TEMP`, verify SHA-256 `f113776c1c4c2a2a3c6e27991efaa8071aafc1ec5644fa77ff809ec69aacd5da` before extracting `svu`. Capture the extracted executable's successful `--version` output; compare `awk '$1=="GitVersion:" {print $2}'` output exactly to `3.4.4` regardless of whitespace padding. Only then append its directory to `$GITHUB_PATH`. Check the pinned commands in `native-workflow.jq`; keep strict setup failure behavior and the independent push validation guard.
- [ ] **Select history** by verified ancestry through `before`, sorting canonical versions numerically with Git version sort. Require `v1.0.0` at activation, expected baseline present and matching, one tag per applicable endpoint, increasing versions on a single chain. For ambiguous merged lines verify supplied main endpoints against actual tags and ancestry; refuse missing or contradictory evidence. Exclude later descendants and unrelated lines from baseline selection; check proposed-name collisions globally.
- [ ] **Delegate arithmetic** to `"$svu_bin" "$bump" --tag.pattern "$prior"` only after validating the arguments. Resolve the absolute executable in the original caller environment before any directory or configuration isolation, following the same shim rule as the fixture. Use that path for both the whitespace-independent `GitVersion` check above and the increment. Run with isolated home/config and clean environment, explicit empty config file in scratch, Git read restrictions and verified 3.4.4. Check successful, single canonical increasing output. Never synthesize a missing tag.
- [ ] **Green:** `bash tests/run-bats.sh test-version-preview-support.bats test-native-ci-support.bats` passes all six rows, setup and existing workflow contracts offline.
- [ ] **Commit** staged task paths only with `git commit -m 'feat(ci): preview increments from verified release tags with svu' -m 'Release-Bump: patch'`.

### Task 4: Resolve ordering, failed ranges and retries

**Files:** Modify `scripts/ci/version-preview.sh`, `scripts/ci/release-history.sh`, `tests/test-version-preview-support.bats`, `tests/test_helper/version-preview.bash`.

**Interfaces:** `resolve_push REQUEST DIR` consumes checked event, inventory and current declarations; returns terminal JSON for pending/retry/refusal or appends eligible historical rows to `DIR/valid` for ranking. `preceding OUTCOME BEFORE AFTER` appends a predecessor to the fixture request.

- [ ] **Write ordered-push tests** for two direct pushes on main in reverse build order. Save A's request separately, rerun at its original checkout, then refresh B's inventory and baseline after fixture completion. Cover all four success/failure combinations from the design. Failed current pushes receive no fixture release.

```bash
@test "B waits for A and carries a failed minor" {
    new_history
    seed_release v1.4.2
    push_batch minor
    a=$before; b=$after
    push_batch patch
    preceding pending "$a" "$b"
    preview
    assert_success
    jq -e --arg b "$b" '.status=="pending" and
      .unresolved_predecessor.after==$b and .proposed_version==null' <<<"$output"
    change_request '.predecessors[0].outcome="failed_checks"'
    preview
    assert_success
    jq -e --arg b "$b" '.winning_sha==$b and .proposed_version=="v1.5.0"' <<<"$output"
}
```

- [ ] **Test recovery and replay.** Assert `v1.5.1` for B after A completes at `v1.5.0`; consecutive failed major/minor then patch gives `v2.0.0`. An invalid prior push fails independently; its compliant follow-up preserves other valid declarations and reports `invalid_ancestor_shas`. Assert gaps pending, overlaps/rewinds refused, partial reads fatal and `awaiting_publication` pending. Replay activation and later completed tuples after newer tags and verify original identity, prior and winning SHA. Assert `refusal_reason=="already_included"` plus covering release for a folded retry, and refusal for missing or mismatched historical disposition.
- [ ] **Red:** `bash tests/run-bats.sh test-version-preview-support.bats` fails on predecessor and retry assertions.
- [ ] **Resolve identity before increments.** Verify dispositions against original tuple and actual tagged commit. A completed release requires its tag at `after`; recompute historical winner from original evidence, return recorded tag without increment. Replay the approved activation tuple with `v1.0.0` at `after` and null prior even when newer tags exist. An included push requires a verified later covering release. Refuse unknown historical retries and conflicting completed identities.
- [ ] **Resolve the chain** from baseline to current `before`. Require adjacent, strictly forward original pushes. For a provable gap report pending with the missing endpoint; reject invalid graph or outcome evidence. Revalidate failed ranges separately via Task 1. `failed_checks` requires all messages valid; `invalid_messages` requires actual policy rejection. Carry only valid rows, retain invalid SHAs and never swallow tool failures. Re-rank once; stop at completed history.
- [ ] **Green:** `bash tests/run-bats.sh test-version-preview-support.bats test-validation-hooks-support.bats` passes the ordering table, retries, follow-up limits and RM-021 regression suite.
- [ ] **Commit** staged task paths only with `git commit -m 'feat(ci): account for pending pushes and unreleased impact' -m 'Release-Bump: patch'`.

### Task 5: Show a conditional preview without publication side effects

**Files:** Create `scripts/ci/preview-push.sh`; modify `.github/workflows/image-build.yaml`, `tests/test_helper/native-workflow.jq`, `tests/test-native-ci-support.bats`, `tests/test-version-preview-support.bats`, `tests/test_helper/version-preview.bash`.

**Interfaces:** `bash scripts/ci/preview-push.sh` consumes native GitHub event variables, `$GITHUB_EVENT_PATH`, `$GITHUB_STEP_SUMMARY` and the push validator's step outcome. Only this adapter queries the remote; pass the hypothetical request to Task 2. `assert_read_only` compares refs, worktree and denied command traces around the last `preview` invocation.

- [ ] **Isolate the existing reorder mutation** in `tests/test-native-ci-support.bats`. Replace the truncating swap with `.jobs.source.steps |= (.[0:5]+[.[6],.[5]]+.[7:])`. Before calling `workflow_check`, compare the mutated array to the accepted original: same length, identical `[0:5]` and `[7:]` (including preview), and original steps 5 and 6 exchanged. Require rejection (`assert_failure 5`) with only the file-check and push-validation order changed. Keep missing-step and count mutations separate.
- [ ] **Add workflow mutation tests** for omitted/unguarded preview, permission elevation, checkout drift, loss of validation, validation bypass, skipped setup, non-push execution and changed release dependencies. Preserve the other existing negative cases. Test the adapter with recorded Git responses and temp event/summary files:

```bash
@test "failed advertisement cannot bootstrap a live preview" {
    new_history
    push_batch patch
    run_adapter failed_advertisement
    assert_failure
    grep -F 'PREVIEW' "$GITHUB_STEP_SUMMARY"
    grep -F 'refused' "$GITHUB_STEP_SUMMARY"
    refute_output --partial 'v1.0.0'
    ! grep -F 'v1.0.0' "$GITHUB_STEP_SUMMARY"
}
```

- [ ] **Add `run_adapter SCENARIO`** to the version helper. Stub only remote discovery. Test successful empty advertisement, nonzero after partial output, changed OID, event SHA mismatch, validation failure and safe rendering of untrusted text. Assert PRs and dispatches never invoke it. For `preview`, `pending`, `replay` and `refused`, call `assert_read_only`: snapshot all refs, HEAD, index and working files including untracked paths outside scratch; deny Git mutation, network, registry, package and publishing commands with logged PATH wrappers. Run against a read-only fixture, accounting for root bypass of mode bits by checking traces and before/after snapshots. Assert no release-record files or unexpected writes.
- [ ] **Red:** `bash tests/run-bats.sh test-native-ci-support.bats test-version-preview-support.bats` fails on missing step and adapter.
- [ ] **Implement the adapter.** Verify event origin and SHA, capture checked `git ls-remote --refs --tags` from the event repository over HTTPS, convert raw rows to `{ref,oid}` with jq only after success. Skip discovery on failed validation and report refusal. Use the exact heading `PREVIEW — conditional on successful checks and builds`, present status, prior, winner, proposal and reason/pending endpoint with safely encoded values. On error emit a visible warning and no proposal. Keep live mode hypothetical until RM-024 supplies active context.
- [ ] **Wire source step 7** after giving mandatory step 6 `id: validate_push`. Require push, `refs/heads/main`, successful checkout, no cancellation and completed validation. Pass `steps.validate_push.outcome` via env. Allow `continue-on-error: true` exclusively on this advisory step. In `native-workflow.jq` constrain the exact step count, guard, command and outcome binding; preserve all earlier strict assertions, jobs, permissions, setup, matrix, aggregate and release conditions. Never suppress step 6 failure.
- [ ] **Green:** `bash tests/run-bats.sh test-native-ci-support.bats test-version-preview-support.bats test-source-runner-support.bats` passes, including stale publication, retry, write-denial and selection checks.
- [ ] **Commit** staged task paths only with `git commit -m 'ci: report conditional main push version previews' -m 'Release-Bump: patch'`.

### Task 6: Verify and document the handoff

**Files:** `CONTRIBUTING.md`, `docs/wiki/{architecture,operations,testing,repo-map,roadmap}.md`, `docs/wiki/briefs/rm-022-version-calculation.md`; update `docs/wiki/README.md` if its descriptions change. Follow both wiki skills for edits.

**Interfaces:** Document the actual CLI, event fields, status/exit contract, data provenance, evidence and operational boundaries from Tasks 1–5.

- [ ] **Check the missing guide first:** `grep -F 'scripts/ci/version-preview.sh' CONTRIBUTING.md` should initially find no offline command. Add a runnable hypothetical example with an independently captured inventory, required `svu` version, activation/active examples and exact RM-024 output. Explain missing history, conditional previews, CI setup failures, current recovery, retained declarations, Ubuntu major policy and manual dispatch limits.
- [ ] **Run the documented example** against a disposable full fixture with empty verified inventory. Check `jq -e '.status=="preview" and .proposed_version=="v1.0.0"'` on stdout and unchanged refs. Repeat with missing inventory and expect refusal.
- [ ] **Run focused verification:** `bash tests/run-bats.sh test-validation-hooks-support.bats test-version-preview-support.bats test-native-ci-support.bats test-source-runner-support.bats` must report zero failures and no unexpected skips.
- [ ] **Run the complete gate:** `make test_source` must exit 0 with the new suite selected. Run `env -u SKIP pre-commit run --all-files` and require source checks, ShellCheck, actionlint and yamllint to pass. Record exact results and failure-first evidence.
- [ ] **Verify integration** with `implementation_sha=$(git rev-parse HEAD)`, `git merge-base --is-ancestor "$implementation_sha" main` and `git ls-remote --symref https://github.com/cwimmer/devcontainer.git HEAD refs/heads/main`. Distinguish local integration from remote delivery. Set `before` to the advertised full `main` SHA. Require `git merge-base --is-ancestor "$before" HEAD` before `bash scripts/ci/validate-push.sh "$before" "$(git rev-parse HEAD)"`. Stop on missing history or remote drift.
- [ ] **Update wiki evidence.** Reconcile RM-021 at `3601a81` with [run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630) at `294e1b9` and local rejection of `9214693`. Record RM-022 implementation SHA, checks and gaps. Keep roadmap status consistent with verified delivery. Refresh each edited page's date, links and `## Source map`; check each referenced path exists, and run `git diff --check`.
- [ ] **Commit** staged documentation paths only with `git commit -m 'docs(ci): explain version previews and record local evidence' -m 'Release-Bump: patch'`. Recheck the full proposed range including this commit.
- [ ] **Hosted gate:** Without push authorization stop and report the missing hosted evidence. When authorized, inspect the matching push's actual preview, mandatory validation, native builds, aggregate and unchanged release behavior. Record the integrated SHA and run URL, distinguish registry evidence or its absence, and commit only verified evidence using `git commit -m 'docs(wiki): record verified RM-022 delivery' -m 'Release-Bump: patch'` once all delivery criteria hold. Identify RM-023 as next and stop.
