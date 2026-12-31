# RM-024 Continuous U24 Releases Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Publish one recoverable shared version per eligible successful `main` push, starting with the approved U24 implementation push at `v1.0.0`.

**Architecture:** Serialize whole push workflows while keeping source and both native runners parallel. Reconstruct readiness from Git, GitHub Activity, Actions attempts and GHCR; reuse RM-022 and RM-023 for calculation and image verification. Freeze inputs in immutable run artifacts, reconcile 14 registry references and create the annotated Git tag last.

**Tech Stack:** Bash, Git, jq, GitHub Actions, gh, curl, unzip, GNU tools, svu 3.4.4, ORAS 1.3.0, OCI, GHCR, Make, BATS.

**Spec:** [Approved design at 8c569de](../specs/2026-12-31-rm-024-continuous-releases-design.md). Read it and this plan before execution.

## Global Constraints

- Review this plan separately before implementation. No branch creation, push, dispatch, publication, credentials, grant changes or downstream edits are authorized by this document. Never push intermediate commits.
- Only ordinary forward pushes to `cwimmer/devcontainer`, `refs/heads/main` qualify. Preserve direct, merge, docs-only and single-edition pushes, RM-021 recovery and RM-022 validation, ranking, history and replay.
- Keep Ubuntu 24.04, `linux/amd64` and `linux/arm64`, aggregate `build`, verified checkout Base ancestry, all three primary packages and both legacy pull paths. No RM-025, RM-026 or unrelated changes.
- No dedicated state store, automatic queue correction, waiting loop, abandonment workflow, manual validation override, scratch remote refs or routine approval. Never overwrite a conflicting exact tag.
- Use `queue: max`, `cancel-in-progress: false`. The queue holds up to 100 pending runs. A blocked validated push retains its release. Failed and cancelled attempts at the same stage have equal consequences.
- Follow `AGENTS.md`: existing CLI tools and BATS first; focused Go only where necessary. No repository-authored Python. No live network, Docker or publisher credentials in source fixtures.
- Treat Git and registry evidence as independent. Stop on missing history, uncertainty, disagreement or lack of authority. Preserve publication bytes across recovery.

## Review Focus

1. A repeated pagination cursor or a second page disappearing mid-read must block a calculation even if page one looks sufficient (Task 1).
2. A queued retry behind the running workflow must neither deadlock it nor erase a prior validated entitlement (Task 2).
3. An extra archive member, duplicate path or mismatched archive digest must fail before extracting any untrusted file (Task 3).
4. A commit subject containing shell syntax, workflow commands or Markdown must remain inert in the annotation and summary (Task 5).
5. A verified alias changed back to its initial value must be detected even if the remaining destinations resemble a valid prefix (Task 6).

---

## File map and execution convention

| Responsibility | Files relative to the repository |
|---|---|
| Read-only GitHub and Git evidence | New `scripts/ci/release-evidence.sh`, `scripts/ci/release-outcomes.jq` |
| Artifact identity, upload inputs and retry selection | New `scripts/ci/release-artifacts.sh`; `.github/actions/native-image/action.yml` stages records; `.github/workflows/image-build.yaml` owns all uploads and bindings |
| Destination enumeration, preflight and history | `scripts/ci/editions.sh`, `scripts/ci/registry.sh`; new `scripts/ci/release-inventory.sh` |
| RM-022 adapter and immutable proposal | New `scripts/ci/release-prepare.sh`; reuse `scripts/ci/{version-preview.sh,release-history.sh,push-range.sh,release.jq,identity.sh,oci.sh,oci.jq}` |
| Reconciliation, single writes, summary and recovery | New `scripts/ci/release-publish.sh`, `scripts/ci/recover-release.sh`; retire `scripts/ci/release.sh` at cutover |
| Trust, activation, concurrency and setup | `.github/workflows/image-build.yaml`, `scripts/ci/aggregate.sh`; new `scripts/ci/setup-svu.sh`; retire hosted `scripts/ci/preview-push.sh` at cutover |
| Offline tests | New `tests/test-release-support.bats`, `tests/test_helper/{release,release-gh}.bash`, `tests/test_helper/release-zip.go`; reuse `tests/test_helper/runner-server-go.bash`; extend `tests/test_helper/{native-ci,native-oras,version-preview}.bash`, `tests/test_helper/native-workflow.jq`, `tests/test-{native-ci,version-preview,source-runner}-support.bats`, `tests/run-source-tests.sh` |
| Operator, consumer and delivery records | `README.md`, `CONTRIBUTING.md`, `docs/wiki/` paths in Tasks 9–10 |

Before changing files inspect `git status -sb`, `git log -8 --oneline` and
`git ls-remote --symref https://github.com/cwimmer/devcontainer.git HEAD refs/heads/main 'refs/tags/*'`.
At review time local `main` was six commits ahead. Preserve those commits
and all user changes. Re-read `AGENTS.md`, the wiki index, architecture,
repo map, open questions, operations, testing, roadmap and RM-024 brief.
Use both wiki skills for roadmap and audit work. No worktree is needed for
planning; obtain separate authority before any branch creation at execution.

Run commands from the checkout root. Set `ASDF_SVU_VERSION=3.4.4` if needed.
Check `svu --version`, `bash scripts/bats-tools.sh check` and
`bash scripts/ci/workflow-parser.sh check` before RED. Resolve environment
failures separately. Use these shell functions in the executing session:

```bash
release_tests() { bash tests/run-bats.sh tests/test-release-support.bats "$@"; }
ship_task() {
    local subject=$1 impact=$2
    shift 2
    git add -- "$@" &&
    git diff --cached --check -- "$@" &&
    git diff --cached --stat -- "$@" &&
    git commit -m "$subject" -m "Release-Bump: $impact" -- "$@"
}
```

For each commit review `git diff` and staged paths first. Call `ship_task`
with the subject and impact shown and only that task's changed paths, including
deletions. Split mixed user edits before staging. Never bypass hooks. Patch
is for internal maintenance, minor for the consumer capability at cutover;
reassess actual impact across all editions. A failed check stops that task.

**Contracts used below.** `D` is a fresh private work directory outside
the checkout. Bash entry points run as `bash scripts/ci/NAME.sh ...`.
Unless noted: success 0; blocked or conflicting state nonzero with reason
and relevant push/run on stderr; JSON output is one object. Persist phases
across Actions steps in `$RUNNER_TEMP`, never trust scratch state on retry.
No credential in JSON, Git config, command traces or summaries. Keep remote
targets fixed in production; intercept external commands only in fixtures.

**One read-only pipeline (Tasks 1–8).** Expose `release-prepare.sh ready D`
in Task 6. Run this exact sequence in both Actions jobs, fresh-runner
tests and local inspection. Each stage consumes the preceding verified
files; errors prevent downstream mutation.

1. `release-inventory.sh scan D` observes Git and GHCR. Select `START_SHA`
   at the last matching completion preceding the original event, otherwise
   the approved activation `before`. This is a discovery bound only. Include
   any outstanding earlier candidate; a gap cannot be bypassed by that bound.
2. `release-evidence.sh collect D START_SHA` joins Activity to attempts
   through current main. `release-artifacts.sh select D evidence-only`
   authenticates retained bundles, resume links and outcome evidence for
   all potentially unresolved writers, including later runs on older retries.
3. `release-publish.sh reconcile D` associates observations with those
   attempts, verifies completed history and assigns facts or conflicts.
   `release-evidence.sh classify D > D/classification.json` computes the
   predecessor chain and disposition. Do not pipe partial JSON on failure.
4. `release-prepare.sh decide D` produces the decision. For `prepare` or
   `resume`, run `release-evidence.sh authority D` (Task 7). A denial
   blocks automated promotion. Task 7 allows a read-only report on required
   local rights, never automated fallback. For `prepare`, run full `select D`
   to verify current producers and `render D` to compute the candidate
   identity. After proven zero, compare it to any earlier verified proposal:
   if identical, return `resume` with that owner; if changed, keep `prepare`
   and identify the superseded proposal and proof. For a partial `resume`,
   retain the original bundle without rendering a replacement.
   Never freeze, admit or write for a blocked, included or replayed push.
5. The writer repeats 1–4 on a clean runner and calls `admit D` below
   **before** any upload. Only its verified `prepare` or `resume` result
   allows an upload, verification and arming. Recheck immediately before
   mutation, excluding only this attempt's as-yet unarmed candidate and
   unstarted mutation steps. Any further change stops this attempt.
   The read-only pipeline never uploads.

### Admission across attempts (Tasks 5, 6 and 8)

GitHub [reruns the selected jobs and their dependents](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs).
An omitted successful `publication_ready` retains its outputs. Distinguish
the **admission** it granted from the **operation** now required. Do not
compare a digest of today's action with yesterday's digest and do not
disable digest checks on retry.

- `ready D` writes the current `decision.json`. For a writable decision
  also produce `identity.json` using Task 5's read-only rendering. Include
  repository, workflow path, ref, original push tuple/flags and Activity
  ID/time, run ID/number, activation pair, prior completion (tag, direct OID
  and SHA or null), ordered predecessor outcomes, validated producer job
  and artifact IDs/attempts/digests, winning declaration and SHA, proposed
  version, ordered 14 prior/desired refs, three index digests and planned
  Git tag OID. Exclude current progress, runner paths, present main tip,
  publisher attempt and credentials. Hash the exact `jq -cS` bytes with
  one trailing LF using SHA-256. On recovery derive this identity from the
  authenticated **original** proposal and verify against fresh evidence
  and permitted progress; never substitute the current mixed alias state.
- The successful readiness job emits `action`, `admission_b64` (single-line
  base64 of canonical JSON) and `admission_sha256` (lowercase hex of the
  decoded bytes). The JSON is `{schema:1,readiness_job_id,readiness_attempt,
  run_id,action,identity_sha256,owner}`. `owner` is null for fresh `prepare`
  or `{id,digest}` of the original archive for `resume`. Use positive numeric
  IDs and attempt, and Task 3's `sha256:<hex>` format for archive digests.
  An originating `release.json` embeds the admission and identity; each
  `resume.json` binds its own admission to the original ID and digest.
  The admission never hashes its containing ZIP. No-op/blocked jobs cannot
  issue writable admissions.
- `release-prepare.sh admit D` reads `READY_ACTION`, `ADMISSION_B64` and
  `ADMISSION_SHA256` **only** from `needs.publication_ready.outputs` via
  environment. Recompute the digest, validate the exact schema/action and
  verify the successful job ID and attempt against this run's authenticated
  attempt history. Require the effective prerequisite: current if rerun,
  otherwise its last retained success with no intervening replacement.
  Never infer job outputs from the Jobs API. Persist the validated operation
  in `D/admitted.json` and expose `operation` to subsequent steps. A retry
  must use the same run and event; the publisher attempt can advance.

| Readiness → current decision | Required proof and result |
|---|---|
| `prepare → prepare` | Equal identity hash, no unresolved writes and no reusable or competing owner. Allow first preparation or unchanged retry before any bundle existed. Supersession requires the fresh admission below. |
| `prepare → resume` on a later publisher attempt | Find exactly one authenticated owning bundle from an earlier writer for this run. Its embedded original admission must match the retained bytes and digest, including job ID/attempt. Verify identity, producer evidence and the partial or uncertain prefix, or prove zero and identical recalculated inputs. Bind the new resume link to that bundle; execute outstanding writes only. |
| `resume → resume` | Same explicit owner ID/digest and identity, valid link chain and monotonic verified progress. A newly rerun readiness job may grant this admission; preserve the original bundle and originating admission as well. |
| `prepare` or `resume → replay` after lost Git acknowledgement | Require the same owner proof as above, a prior attempted Git finalization, byte-identical direct annotated object, peeled original SHA and all three exact indexes. Verify aliases against the bundle or proved later completions. Return `operation=complete`, success with a read-only report. Skip freeze, uploads, arm, all mutations and outcome production. |
| Proven zero, changed baseline, version, producer, target snapshot or other identity input | Refuse retained admission with `fresh_admission_required`. Explicitly rerun **`publication_ready` and its dependent `release`**, even if readiness had succeeded. Only the new successful admission permits supersession with Task 6's zero-write proof. Rerun validation too if producer evidence must change. |
| Missing or inconsistent admission, different owner, `resume → prepare`, unexplained completion, included/blocked decision, regression or any other mismatch | Fail closed before upload or mutation. Report the blocking evidence. No downgrade to fresh preparation, implicit reapproval or folding. A fresh readiness job handles ordinary historical replay/inclusion without scheduling a publisher. |

After a full readiness rerun, verify the **new** job's outputs. It may
select `resume` for an existing partial even if newer build artifacts exist;
those artifacts cannot replace the frozen inputs. The changed identity rule
applies to a zero-write proposal only. Historic completion checks outside
the retained publisher path continue to use Git and GHCR per the design.

### Task 1: Discover original pushes and attempts without guessing

**Files:** Create `scripts/ci/release-evidence.sh`, `tests/test-release-support.bats`,
`tests/test_helper/release.bash`, `tests/test_helper/release-gh.bash`.
Modify `tests/run-source-tests.sh`, `tests/test-source-runner-support.bats`.

**Interfaces:** `release-evidence.sh collect D [START_SHA]` consumes original Actions
environment, event file and `RELEASE_ACTIVATION`; writes `D/evidence.json`
with `{event,activation,head,tags,pushes}`. `event` is the RM-022 event
object; `head` is the advertised main SHA; `tags` contains direct `{ref,oid}`;
`pushes` is oldest first with `{activity_id,before,after,timestamp,run}`.
`activity_id` is the repository Activity ID and `timestamp` is its original
RFC 3339 string. Preserve it in every proposal and authenticated recovery
archive. Keep the RM-022 request shape unchanged. Each `run` carries
`id,run_number,head_sha,run_attempt,status,conclusion,attempts`; retain job
IDs, matrix names, steps, statuses and conclusions per attempt. Preserve
API IDs losslessly; convert run ID and number to decimal strings for OCI.

- [ ] **1.1 Isolate scenarios before RED.** Load `common`, `native-ci`,
  `version-preview` and `runner-server-go`. In BATS `setup` at `$REPO_ROOT`
  capture absolute real Git, Go and svu executables (resolve asdf shims
  with `asdf which` before changing HOME), original PATH and test temp root.
  Run **each** `scenario NAME` and its assertions together in a subshell,
  including each iteration of fault loops. Single-case tests already have
  BATS process isolation. Run multi-case subshells as standalone commands
  under BATS fail-fast handling, never in conditional lists that suppress
  error propagation. `scenario` must set a new `BATS_TEST_TMPDIR` via `mktemp -d`
  under the captured root, reset PATH, faults, credentials, mock logs and
  test-specific variables, then call `new_history`. Its `cd`, private HOME,
  Git configuration and empty `GIT_ALLOW_PROTOCOL` stay inside that case.
  Copy required jq sources too. Use `push_batch` and independent registry
  inputs; avoid the shared release seed for mutable histories.
- [ ] **1.2 Scope Git access to the fixture.** Keep `GIT_ALLOW_PROTOCOL=`
  by default. Set up a private bare `$REMOTE` inside the case. A PATH Git
  adapter forwards ordinary commands unchanged; for exact expected
  `ls-remote`, fetch and push forms only, require the fixed repository URL
  or verified origin, replace it with the canonical absolute `$REMOTE`,
  then `exec env GIT_ALLOW_PROTOCOL=file "$REAL_GIT" ...` for that one
  invocation. Use the same single-command scope to seed the bare repo.
  Reject alternate paths, URLs, remote helpers and unexpected transports
  before invoking Git. Never export file access to the calculator. Preserve
  `protected_preview` and its deny log unchanged. Mock gh/ORAS/curl privately,
  reject unexpected calls and never read real credentials. `cli NAME CMD
  [ARGS...]` runs `bash "$CI_SCRIPTS/NAME.sh" CMD "$D" [ARGS...]` with
  `CI_SCRIPTS` absolute; exercise the real producer logic.
- [ ] **1.3 Prove the harness works before testing production.** In a
  separate positive fixture test use the adapter to advertise the seeded
  tip, fetch it into a second empty repository and push a disposable tag
  back. Assert the exact SHA and empty parent transport allowance. Reject
  external HTTPS, SSH and a second local path; the adapter log must show
  no transport invocation for those cases. Prove the isolated real svu
  works and `protected_preview; assert_read_only` passes in its own case.
  Then add the discovery tests:

```bash
@test "activity preserves the original multi-commit boundary" {
    scenario two_pages
    run cli release-evidence collect
    assert_success
    jq -e --arg b "$before" --arg a "$after" \
      '.pushes[-1] | .before==$b and .after==$a and .run.run_attempt==2 and
       .timestamp=="2026-12-30T15:52:29Z"' "$D/evidence.json"
}
@test "incomplete discovery never becomes empty history" {
    for fault in cursor_cycle lost_page missing_run duplicate_run forced gap shallow tag_drift missing_timestamp; do (
        scenario "$fault"
        run cli release-evidence collect
        assert_failure
        test ! -e "$D/evidence.json"
    ); done
}
```

- [ ] **1.4 Verify RED.** Run `bash tests/run-bats.sh tests/test-source-runner-support.bats`
  before registration; inventory must miss the new suite. Register it beside
  native CI and exercise focused selection through the disposable runner
  (`assert_runner_bats_args` for its exact checkout path). Run `release_tests`;
  record passing transport and calculator controls. Log the exact production
  invocation from `cli` before execution. Require the positive failure at
  `release-evidence.sh collect` (missing entry point or wrong evidence),
  not fixture setup. Run the positive control again after a fault case.
- [ ] **1.5 Implement `collect D [START_SHA]`.** Validate repository, payload flags,
  `HEAD == after`, full Git ancestry and membership in freshly fetched
  main. Capture `ls-remote --refs --tags` independently. Traverse Activity
  for `refs/heads/main` across the required interval: from the last verified
  completion through current main, or the original preceding completion
  through current main on retry. Start at the activation pair when there
  is no earlier release. Include later pushes needed to detect an older
  retry racing a partial publication. Let `collect D [START_SHA]` take
  the boundary from Task 4's verified history. Do not require expired
  jobs for releases already proved complete.
  Follow authenticated same-repository pagination, checking continuity,
  terminal pages and duplicates. Require one matching Activity row including
  the original timestamp; reject malformed, missing or contradictory times.
  Match original image workflow push runs
  by workflow path, repo, ref and head SHA, query attempts `1..run_attempt`
  and jobs including steps. Query per SHA to avoid broad filtered list caps.
  Missing required earlier evidence blocks; a queued later push need not have jobs.
  Do not require the current writer to have finished. Write output atomically.
- [ ] **1.6 Verify GREEN.** `release_tests tests/test-source-runner-support.bats tests/test-version-preview-support.bats`:
  discovery, selection and denial cases pass without external traffic.
- [ ] **1.7 Commit** `feat(ci): collect validated main push evidence` (`patch`).

### Task 2: Classify predecessors and preserve blocked releases

**Files:** Create `scripts/ci/release-outcomes.jq`; modify `scripts/ci/release-evidence.sh`,
`tests/test-release-support.bats`, `tests/test_helper/release.bash`.

**Interfaces:** `release-evidence.sh classify D` reads collected evidence
and `D/facts.json` (verified by Tasks 4–6; fixture data here). Each fact
keyed by `after` has `writes` = `zero|uncertain|partial|complete|unknown`,
`publication` = `not_admitted|blocked|failed_zero|unresolved|completed`,
`reason`, `proof` (verified job/step and artifact references), optional
`covering_release:{tag,sha}`. Emit
`{predecessors,disposition,blocker}` using the exact RM-022 fields from
`CONTRIBUTING.md#rm-024-request-and-result`. `blocker` is null or
`{after,run_id,reason}`. No version arithmetic.

**Durable evidence contract (Tasks 2, 3, 6, 8).** Distinguish permission to
fold a push from proof that it wrote nothing. The authenticated Actions
attempt/jobs API establishes validation, readiness, successful verification
steps and unreachable steps. An immutable proposal or resume link binds
the attempt to its targets. For information absent from Actions conclusions,
the trusted release job uploads one create-only `outcome-<run_id>-<attempt>`
archive containing only `outcome.json` after termination of the mutation
sequence, including failure paths where the runner survives. A hard kill
can prevent upload. Do not trust the absence of an archive as negative proof.

```text
schema: 1
repository, workflow_path, ref, before, after: string
run_id, attempt, job_id, readiness_job_id, readiness_attempt: positive integer
admission_sha256: lowercase hex digest of the effective admission
proposal: null | {id: integer, digest: "sha256:<hex>"}
phase: preflight | armed | registry-01 .. registry-14 | git-final
reason: blocked_predecessor | authority | stale | collision | invalid_evidence |
        cancelled_before_send | failed_before_send | definitive_rejection |
        possible_write | verified
request: null | {ordinal: integer, ref: string, desired: string,
                 sends: integer, redirects: integer, retries: integer,
                 transport_exit: integer, http_status: integer|null,
                 registry_code: string|null, response_sha256: string|null,
                 rejection_body_base64: string|null}
verified: [{ordinal: integer, ref: string, observed: string}]
```

`proposal` always identifies the original release bundle once armed.
Ordinal 15 is Git. `verified` is cumulative within the attempt. Record only
sanitized response evidence, never tokens. A missing definitive result
after entering the first mutation defaults to `possible_write`. Task 3
authenticates the archive, Task 6 cross-checks it against attempted steps,
the frozen proposal and remote observations. The report and `progress.json`
cannot independently prove any historical outcome.

| Fresh-runner proof, evaluated across all attempts | Fact and consequence |
|---|---|
| Matching Git completion and exact triplet | `complete/completed`; replay or covered push, no writes. |
| At least one observed matching attempted write, no completion | `partial/unresolved`; lock original proposal, including any uncertain next target. |
| Mutation possible, missing or conflicting proof, unexplained drift | `uncertain/unresolved` or `unknown/blocked`; no competing allocation. |
| All writers unreachable because validation failed/cancelled; no prior validation entitlement, unchanged inventory | `zero/not_admitted`; revalidate for the RM-022 floor. |
| Successful validation, blocked/skipped readiness, denied admission, failed access check, stale evidence or collision | `blocked` even if `writes=zero`; preserve `awaiting_publication`. |
| Successful readiness and admission, real terminal publisher failure/cancellation, confirmed zero across attempts by Task 6.3 | `zero/failed_zero`; eligible to fold, including cancellation before `armed` with complete skipped-write evidence and no receipt. |

Use the validated job dependency graph to prove unreachable writes even
when no `release` job ran. Missing evidence that a writer was unreachable
is `unknown`. A new attempt cannot erase an older uncertain or partial write.
Record the proof for each writer attempt in `proof` with its attempt,
job ID, relevant step numbers and basis (`unreachable`, `all_skipped`,
`pre_send` or `rejected` for zero). Determine `writes` first. Then check
admission and the reason for termination separately. A denied retry with
`all_skipped` accounts for that attempt without consuming the push's
entitlement or invalidating earlier proof. A later fresh admission can
resolve the block; retain all prior attempts when checking supersession.

- [ ] **2.1 Add RED scenarios.** Supply failed, cancelled, invalid, blocked,
  admitted, queued and conflicting attempts; model the actual `build`
  and `publication_ready` results separately. Extend `scenario` per test.

```bash
@test "C cannot fold validated B after A recovers" {
    scenario recovered_A_blocked_B
    run cli release-evidence classify
    assert_success
    jq -e --arg b "$B" '.blocker.after==$b and
      .predecessors[-1].outcome=="awaiting_publication"' <<<"$output"
}
@test "a queued failed-push retry cannot deadlock a running successor" {
    scenario queued_retry_of_failed_A
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<<"$output"
}
@test "zero writes alone never convert an authority block into failed checks" {
    scenario zero_authority_block
    run cli release-evidence classify
    assert_success
    jq -e '.predecessors[0].outcome=="awaiting_publication" and .blocker!=null' <<<"$output"
}
@test "admitted cancellation before armed carries a valid minor forward" {
    scenario admitted_cancel_before_arm
    run cli release-evidence classify
    assert_success
    jq -e '.blocker==null and .predecessors[0].outcome=="failed_checks"' <<<"$output"
}
```

- [ ] **2.2 Verify RED.** `release_tests` fails on missing classification.
- [ ] **2.3 Implement `classify D`.** Apply the spec's ordering table
  across attempts, preserving successful validation through skipped gates
  and later failed retries. Distinguish a queued first attempt from a queued
  retry; never infer failure from missing data. Check global uncertain/partial
  claims before claiming failed ranges. Only the matching original can
  resume. Only for foldable zero-write terminal failures run `validate_range` from
  `push-range.sh` with the original endpoints: 0 → `failed_checks`,
  1 → `invalid_messages`, 2 → stop. Keep interrupted readiness pending.
  For a completed or included event use the first covering completion.
- [ ] **2.4 Verify GREEN.** `release_tests tests/test-version-preview-support.bats`:
  also assert reversal blocks B on A, cancelled blocked B still blocks C,
  an admitted zero-write cancellation folds, an invalid ancestor retains
  valid minor impact and a partial B excludes a retry of failed A.
- [ ] **2.5 Commit** `feat(ci): distinguish blocked publication from failed pushes` (`patch`).

### Task 3: Bind immutable evidence to successful producer attempts

**Files:** Create `scripts/ci/release-artifacts.sh` and
`tests/test_helper/release-zip.go` for real ZIP fixtures; extend
`tests/test-release-support.bats`, `tests/test_helper/{release,release-gh}.bash`.

**Interfaces:** `release-artifacts.sh native D ARCH RECORDS` writes
`D/native.json` with `{event,run_id,run_number,attempt,job_id,arch,records}`.
`select D [evidence-only]` verifies original run archives and writes `D/selection.json`
and the selected `D/records-{amd64,arm64}.json`. `verify D NAME ID DIGEST`
authenticates one uploaded archive against the API and original file.
`selection.json` holds `{producers,bundles,resumes,outcomes}` with numeric IDs,
attempts, archive digests and verified local data. Enumerate all candidates;
Task 6 decides which one owns any writes. `release-artifacts.sh bind KIND`
is a dedicated top-level logging step, where `KIND` is `native`, `release`,
`resume` or `outcome`. `release-artifacts.sh binding D KIND JOB_ID ATTEMPT`
authenticates an earlier binding and emits the matching artifact reference
`{id,digest,name,job_id,attempt,step_number}`. `select` invokes it for
every archive it consumes.

**Observable producer contract.** Move the native upload out of the composite.
Use these exact top-level `name` values in the workflow, fixtures and
verifier. The job name for native is `trusted (amd64, ubuntu-24.04)` or
`trusted (arm64, ubuntu-24.04-arm)`; the other three use `release`.

| Kind | Required successful producer steps in order | Upload step (`id`) | Dedicated logging step |
|---|---|---|---|
| native | `Build and stage native images` (composite), `Prepare native records` | `Upload native` (`upload_native`) | `Bind native` |
| release | `Admit publication`, `Freeze release` | `Upload release` (`upload_release`) | `Bind release` |
| resume | `Admit publication`, `Prepare resume` | `Upload resume` (`upload_resume`) | `Bind resume` |
| outcome | `Collect outcome` | `Upload outcome` (`upload_outcome`) | `Bind outcome` |

The numeric Actions **job ID** comes from the unique matching job in
the run-attempt API, never `github.job` (a YAML key). Keep `job_id`,
`attempt`, original `run_id` and event identity inside every envelope,
including release and resume. `resume.json` also carries the original
`proposal:{id,digest}` and verified admission. Validate the workflow path,
repository, head, trusted event, job name and attempt independently.
The YAML `id` routes outputs; the Jobs API exposes `name`, `number`,
`status` and `conclusion`, not the YAML step ID or composite internals.

- [ ] **3.1 Add RED cases.** Use real small ZIPs (Go standard `archive/zip`).
  Before `new_history`, build the fixture once per test using the repository's
  `runner_server_go "$REAL_GO" build -o "$ZIP_HELPER" "$REPO_ROOT/tests/test_helper/release-zip.go"`
  with an absolute destination under the original BATS temp root. Use
  `"$ZIP_HELPER" OUTPUT MEMBER FILE [MEMBER FILE ...]` after isolation,
  all paths absolute except ZIP member names. The helper runs Go at the
  repo root with local toolchain, modules, workspace, proxy and sum DB off.
  Mock the API, not digest calculation.

```bash
@test "release-only retry retains the successful producer of each architecture" {
    scenario rerun_failed_arm64
    run cli release-artifacts select
    assert_success
    jq -e '.producers.amd64.attempt==1 and .producers.arm64.attempt==2' "$D/selection.json"
}
@test "untrusted or ambiguous archives cannot supply records" {
    for fault in duplicate_member extra_member traversal bad_digest wrong_run failed_replacement duplicate_id; do (
        scenario "$fault"
        run cli release-artifacts select
        assert_failure
        test ! -e "$D/selection.json"
    ); done
}
@test "bind each artifact to its own successful top-level step" {
    for kind in native release resume outcome; do (
        scenario "binding_$kind"
        run cli release-artifacts binding "$kind" "$job_id" "$attempt"
        assert_success
        jq -e --argjson n "$binding_number" --argjson id "$artifact_id" \
          '.step_number==$n and .id==$id' <<<"$output"
        grep -Fx "repos/cwimmer/devcontainer/actions/jobs/$job_id/steps/$binding_number/logs" "$API_CALLS"
        run ! grep -Fx "repos/cwimmer/devcontainer/actions/jobs/$job_id/logs" "$API_CALLS"
    ); done
}
@test "another step cannot establish an artifact binding" {
    for kind in native release resume outcome; do (
        scenario "forged_elsewhere_$kind"
        run cli release-artifacts binding "$kind" "$job_id" "$attempt"
        assert_failure
        assert_output --partial 'binding'
    ); done
}
```

  Base the native fixture on [run 52785257983](https://github.com/cwimmer/devcontainer/actions/runs/52785257983)
  attempt 1, ARM64 job `163384218481`: setup, checkout, a single composite
  invocation and runner post steps, no internal upload steps. That original
  shape alone must fail the new contract. For the planned workflow use
  the table's composite name, add the three real top-level steps and keep
  non-contiguous step numbers, unrelated setup/post entries, and skipped
  conditional steps. Vary the binding number across attempts. Serve step
  logs independently by `(job_id,number)`; fail any whole-job log request.
  Model a failed overall publisher with successful release/resume producers
  and a successful outcome collector, plus a failed native job. Store only
  actual Jobs API fields. Output values belong to the simulated runner
  and log endpoint, never invented fields on the Jobs API response.

- [ ] **3.2 Verify RED.** In the isolated valid fixture, independently
  assert `unzip -Z1 "$zip"` gives only `native.json`, `unzip -p` matches
  the source bytes, and `sha256sum` matches fixture API metadata. Fetch
  both producer jobs via the mock. Repeat valid → corrupt → valid in
  independent cases with a fresh HOME and repo each time. Run `release_tests`:
  controls pass, the logged `release-artifacts.sh select` invocation fails
  on the valid pair for missing selection behavior. A Go, ZIP, path,
  Git transport or mock failure is not RED evidence.
- [ ] **3.3 Implement `native`, `select`, `verify`.** Match attempt jobs
  by exact trusted matrix name and architecture, including the running job
  for envelope generation. Require its success before use. Carry forward
  only prerequisites omitted by failed-job reruns. Name archives
  `native-<run_id>-<attempt>-<arch>`, `release-<run_id>-<attempt>` or
  `resume-<run_id>-<attempt>`; include Task 2's outcome archives. List
  paginated artifacts, verify SHA-256 of
  original downloaded ZIP by numeric ID before streaming exactly one
  expected `native.json`, `release.json`, `resume.json` or `outcome.json` with `unzip -p`.
  No path extraction. Check schema, identity and original bytes. Keep a
  complete verified release bundle usable if native downloads later expire.
  Use `evidence-only` to omit native selection: a failed predecessor
  need not have produced records. Read its writer evidence when needed.
  A completed replay or included retry requires no new native selection.
- [ ] **3.4 Emit the binding.** Each `Bind KIND` runs only the fixed
  `bind KIND` command. Pass `ARTIFACT_ID` and `ARTIFACT_DIGEST` via `env`
  directly from `steps.upload_KIND.outputs.artifact-id` and
  `steps.upload_KIND.outputs.artifact-digest`. Use fixed kind, verified
  run ID, producing attempt and matrix arch to derive the expected name.
  Require a positive decimal ID and a SHA-256 digest, normalizing a bare
  64-hex value to `sha256:<lowercase hex>`. Reject empty values and control
  characters. Emit exactly one line `RM024_ARTIFACT <name> <id> sha256:<hex>`.
  Do not print artifact data, event strings, user messages or shell traces.
  Live writers use the upload outputs, API metadata and verified downloaded
  bytes before `armed`; do not depend on availability of unfinished job logs.
- [ ] **3.5 Verify retained bindings.** Require one matching attempt job
  and exactly one occurrence of every required producer, upload and binding
  step from the table, with unique positive increasing `number` values,
  `status=completed`, `conclusion=success`. Require the native job's overall
  success. A failed/cancelled publisher may retain successful evidence;
  never require the failed mutation itself to succeed for `outcome`.
  Ignore the skipped *other* proposal branch, reject both branches producing
  artifacts together. Reject failed producers even if a plausible archive
  exists. Do not infer producer identity from the archive name alone.

  Read only the exact logging step via the authenticated
  [step log endpoint](https://docs.github.com/en/rest/actions/workflow-jobs#download-step-logs-for-a-workflow-run-job)
  `GET /repos/cwimmer/devcontainer/actions/jobs/{job_id}/steps/{number}/logs`.
  Use the API `number`, never an array offset. Follow the short-lived
  HTTPS download redirect without forwarding the API credential or recording
  its signed URL. Strip only runner timestamp prefixes and line endings;
  require exactly one full matching record. Reject malformed, duplicate
  (even identical), missing, inaccessible or ambiguous bindings. Output
  in any other step is ineligible; no whole-job fallback. Match the ID,
  name and digest to the run artifact API and downloaded ZIP, and the
  envelope to the producing attempt, job and push. Follow resume links to
  the authenticated original; reject cycles and substitutions. An owner
  export must preserve authenticated attempt/jobs responses, exact step
  numbers and logs, artifact metadata and original bytes before expiry.
  Without live proof or its separately authenticated equivalent, block;
  missing outcome proof cannot establish rejection.
- [ ] **3.6 Verify GREEN.** `release_tests` also rejects missing ARM64,
  forged receipt producer, swapped attempt, duplicate receipt, stale log binding,
  expired unbacked inputs and replacing a successful job with a failed one.
  For each kind exercise duplicate names/numbers, failed producer, failed
  upload, skipped binding, forged line in another step only, duplicated
  binding lines, digest/ID mismatch, wrong attempt, absent step logs and
  expired redirect without verified archive. Include a valid binding with
  misleading output elsewhere; only the dedicated step is authoritative.
- [ ] **3.7 Commit** `feat(ci): verify run artifacts by producer and digest` (`patch`).

### Task 4: Verify completed history and all destinations

**Files:** Create `scripts/ci/release-inventory.sh`; extend
`scripts/ci/editions.sh`, `tests/test-release-support.bats`,
`tests/test_helper/{release,native-oras,native-ci}.bash`.

**Interfaces:** Add `release_refs VERSION` emitting ordered tab-separated
`edition,full_ref` rows. Preserve `promotion_refs` for the existing graph
walk. `release-inventory.sh scan D` writes `D/inventory.json` with
`{git,registry,completed,unpaired,aliases,migration}` from remote bytes.
`git` captures the direct and peeled refs and annotated objects. `registry`
captures each destination with `ref`, `present`, raw index bytes (base64),
digest, revision, run, platform descriptors and graph verification result.
`completed` contains matching candidates for discovery, `unpaired` lists
incomplete versions, `aliases` and `migration` index observed references
without requiring agreement. Only Task 6 can authorize use as a baseline.
`snapshot D VERSION` writes `D/targets.json` with ordered
`{edition,ref,prior,desired}` and Git `{ref,prior,desired}`. Null prior
means confirmed absence. Inputs include Task 5's prepared bytes or fixture
equivalents. Use `ghcr.io/cwimmer/` and the fixed edition mapping only.

- [ ] **4.1 Add RED cases.** Reuse `registry_fixture`, `family_fixture` and
  `stage` directly; avoid `release_fixture`'s old gh override and cached
  seed. Reproduce its original three migration references with two new primary
  copies matching the legacy indexes. Provide real bare annotated tags and
  independent expected registry values. Extend doubles with tag pagination.

```bash
@test "a minor release advances 14 names and leaves v1.4 untouched" {
    scenario minor_from_142
    run cli release-inventory snapshot v1.5.0
    assert_success
    jq -e '(.registry|length)==14 and
      ([.registry[:3][].edition]==["opencode1","opencode2","base"]) and
      all(.registry[]; .ref|endswith(":v1.4")|not)' "$D/targets.json"
}
@test "scan reports unpaired versions even outside the proposed series" {
    scenario orphan_other_major
    run cli release-inventory scan
    assert_success
    jq -e '.unpaired|length==1' "$D/inventory.json"
}
@test "scan retains mixed activation observations pending ownership checks" {
    scenario activation_after_legacy1
    run cli release-inventory scan
    assert_success
    jq -e '(.completed|length)==0 and (.unpaired|length)==1 and
      (.migration|length)==5 and ([.migration[].run]|unique|length)==2' "$D/inventory.json"
}
```

- [ ] **4.2 Verify RED.** `release_tests` fails on missing discovery and target mapping.
- [ ] **4.3 Implement `release_refs`, `scan` and `snapshot`.** Enumerate
  exact, minor, major and latest in child-first order, then both legacy
  aliases. Check authenticated complete tag listings in all three packages,
  including pagination failures, with direct GET and SHA-256 of raw bytes.
  Compare remote Git OIDs, annotation metadata and peeled commits against
  the exact triplets and shared revision/run. Parse the annotation as a
  single first-line JSON object `{before,after,run_id,run_number,digests}`
  followed by a blank line and the human summary. Index each verified release
  by main endpoint. Fail incomplete discovery, ambiguous HTTP responses,
  unreadable objects and malformed descriptors. Preserve *observable*
  disagreement (including absent migration names, unmatched versions,
  mixed aliases and missing Git completion) for Task 6. Never infer a
  conflict, initial migration baseline or authorization from this alone.
  `snapshot` runs only for a newly approved preparation after reconciliation.
  There verify previous series values and, for fresh activation, the five
  original U24 indexes against the last successful migration run, graph
  contents and legacy equality. For partial activation use only the frozen
  snapshot; never call `snapshot` on its current mixed inventory.
- [ ] **4.4 Verify GREEN.** `release_tests tests/test-native-ci-support.bats`:
  denied lookup containing “not found”, mismatched advertised/fetched Git
  OID, truncated listing and malformed descriptor fail discovery. Missing
  migration primary, mixed initial run and Git-only tag are visible to
  reconciliation; fresh snapshot refuses them. Old workflow still passes.
- [ ] **4.5 Commit** `feat(ci): reconcile release inventories and migration references` (`patch`).

### Task 5: Calculate and freeze the proposal before promotion

**Files:** Create `scripts/ci/release-prepare.sh`; extract shared family
verification from `scripts/ci/release.sh` into `scripts/ci/registry.sh`
without changing the old caller's behavior. Extend `tests/test-release-support.bats`
and `tests/test_helper/release.bash`.

**Interfaces:** `release-prepare.sh decide D` consumes verified evidence,
facts, inventory and classification. Write `D/request.json`, `D/result.json`
and `D/decision.json` (`action` = `prepare|resume|replay|included|blocked`,
`reason`, `run_id`, `version`). `render D` creates `D/prepared/` and
`D/identity.json` without uploads or ref writes. `freeze D` consumes the
admitted preparation, verified selection and same rendering, emits
`D/release.json`. Only Task 6 may accept a resume. Provide fixture facts
until that integration. Blocked exits nonzero; historical no-ops skip writes.

- [ ] **5.1 Add RED cases.** Run the real calculator and deterministic
  serializer in a full disposable checkout. Use shell metacharacters,
  `::error::` and Markdown in otherwise valid subjects.

```bash
@test "activation uses the exact approved endpoints regardless of major" {
    scenario activate_major
    run cli release-prepare decide
    assert_success
    jq -e '.mode=="activate" and .proposed_version=="v1.0.0"' "$D/result.json"
}
@test "summary treats the literal subject as data" {
    scenario inert_subject
    run cli release-prepare freeze
    assert_success
    test ! -e "$D/executed"
    jq -e '.summary|contains("$(touch")' "$D/release.json"
    run ! grep -E '^::error::' "$GITHUB_STEP_SUMMARY"
}
@test "tag bytes use the original Activity time across retries" {
    scenario distinct_clocks
    run cli release-prepare freeze
    assert_success
    local first="$BATS_TEST_TMPDIR/first.tag"
    cp "$D/prepared/tag" "$first"
    grep -Fx 'tagger github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com> 1798645949 +0000' "$first"
    local oid
    oid=$(git hash-object -t tag "$first")
    retry_freeze_with_new_clock
    cmp "$first" "$D/prepared/tag"
    assert_equal "$(git hash-object -t tag "$D/prepared/tag")" "$oid"
}
```

- [ ] **5.2 Verify RED.** `release_tests` fails on missing decisions.
  `distinct_clocks` sets commit time `2026-12-30T14:00:00Z`, Activity
  `2026-12-30T15:52:29Z`, workflow creation `2026-12-30T16:00:00Z`.
  `retry_freeze_with_new_clock` keeps the same inputs, changes attempt,
  runner TZ, Git user and workflow start to the following day, and runs
  `freeze` in a new directory. Also reject Activity times with no zone,
  impossible calendar values or missing rows. No clock fallback.
- [ ] **5.3 Implement `decide D`.** Use the exact `RELEASE_ACTIVATION`
  JSON pair; require U24, original flags, fresh main ancestry and complete
  empty version inventories for initial activation. Permit matching partial
  activation only for recovery. Assemble `activate` or `active` requests
  for `version-preview.sh`, including `main_releases`, original predecessors
  and disposition for replay. Check both status and exit code (including
  `already_included` exit 1). Refuse missing activation or history. Never
  allocate from the advisory preview. Preserve the RM-022 offline interface.
- [ ] **5.4 Implement `render D` and `freeze D`.** Use `release.jq` with verified original
  run context, `jq -ceS` serialization and existing OCI walker/ancestry
  calls for ten graphs from six records. Extract `verify_family RECORDS_DIR LEDGER_DIR` with
  explicit records/ledger paths and preserve errexit and affected-ref
  reporting. Produce a combined summary across the unreleased range
  including tool pin changes, shared changes and invalid SHAs. Escape
  rendered text. Match the unique Activity `before,after,ref` row; validate
  its RFC 3339 timestamp with an explicit `Z` or numeric offset, calendar
  validity and seconds 00–59. Convert via `LC_ALL=C TZ=UTC0 date -u
  --date="$timestamp" +%s` to whole Unix seconds, discarding fractional
  seconds. Preserve the source string and activity ID separately.
  Write `D/prepared/tag` in UTF-8 with LF delimiters in this exact order:

```text
object <after>
type commit
tag <version>
tagger github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com> <epoch> +0000

<metadata>

<summary>
```

  `<metadata>` is one `jq -cS` object `{before,after,run_id,run_number,digests}`
  with lowercase SHA strings, decimal string run identifiers and
  `digests:{base,opencode1,opencode2}` as `sha256:<hex>`. Normalize the
  summary to LF with one final LF; use deterministic Git traversal and
  fixed edition order. Never include attempt, wall clock or environment
  identity. `git mktag < "$D/prepared/tag"` stores the object without
  creating a ref. Require its OID to match `git hash-object -t tag` on
  those bytes. Calculate desired registry digests and
  Git OID before calling `snapshot D VERSION`. Finish `render` by generating
  the immutable identity defined above. On fresh preparation `freeze` must
  recompute that identity and match the approved admission. Use fixture
  admissions for Task 5 tests until Task 6 provides the real checks.
  Freeze exact tag object and
  index bytes as base64, expected OID/digests, snapshot, six records,
  producer IDs/digests, job evidence, original event, attempt, job ID,
  identity, originating admission and digest, request,
  result and summary in one self-contained bundle per the spec.
- [ ] **5.5 Verify GREEN.** `release_tests tests/test-version-preview-support.bats tests/test-native-ci-support.bats`:
  validate patch + minor, tie, invalid follow-up, major activation, wrong
  pair, missing history, mixed records, wrong parent, fresh repeated bytes,
  no remote writes and successful original replay after newer tags.
- [ ] **5.6 Commit** `feat(ci): prepare verified release bundles with the existing calculator` (`patch`).

### Task 6: Reconcile uncertain writes and promote Git last

**Files:** Create `scripts/ci/release-publish.sh`; modify
`scripts/ci/{release-artifacts,release-prepare,release-inventory}.sh`,
`tests/test-release-support.bats`, `tests/test_helper/{release,native-oras}.bash`.

**Interfaces:** `release-prepare.sh ready D` runs the shared pipeline;
`release-prepare.sh admit D` validates the supplied readiness outputs and
writes `{operation,identity_sha256,owner,admission_sha256}` to
`D/admitted.json` and the operation to `$GITHUB_OUTPUT`. Valid operations
are `prepare`, `resume` and `complete`; a rejected transition returns
nonzero without an operation. Local recovery uses Task 7's independent
manifest approval instead of simulating retained Actions outputs.
`release-publish.sh reconcile D` builds `D/facts.json`
and selects the owning bundle. `arm D` verifies the uploaded release or
resume archive by ID/digest, refreshes evidence and prepares local per-target
progress. `write D N` handles one registry ordinal 1–14; `git D` finalizes;
`outcome D` emits the Task 2 receipt for authenticated upload; `report D`
summarizes. Each mutating invocation requires a verified bundle
and the matching execution context. `D/progress.json` is disposable across
attempts; use named Actions steps or authenticated local evidence on retry.

- [ ] **6.1 Write RED interruption tests.** `publish_until N` runs real
  phase commands through ordinal N with the configured fault. `retry_run`
  reruns readiness and publisher together. Task 8 separately exercises
  retries that retain the successful gate. `fresh_runner` deletes the entire simulated
  runner (including `D`, worktree, refs, progress, environment and caches)
  and provisions a clean checkout from the fixture bare remote. Preserve
  only mocked authenticated API data including logs/archives, Git and GHCR
  remotes and a write trace invisible to production. Recreate the original
  event via the fixture service. No copied facts or prior shell decisions.
  Use `REG/tags` for applied writes
  and `REG/manifest.writes` for attempts. Add delayed PUT and stale GET
  behavior to the fixture. Run the following across 1–14 and Git.

```bash
@test "lost acknowledgement at every destination resumes only outstanding writes" {
    for n in {1..14} git; do (
        scenario "lost_reply_$n"
        run publish_until "$n"
        assert_failure
        run retry_run
        assert_success
        assert_equal "$(wc -l < "$REG/tags")" 14
        assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
        assert_equal "$(git --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$after"
    ); done
}
@test "a previously verified alias restored to its old digest stops recovery" {
    scenario reverted_verified_alias
    run retry_run
    assert_failure
    assert_output --partial 'drift'
    cmp "$ORACLE/writes-before-retry" "$REG/manifest.writes"
}
@test "fresh runner distinguishes a proven rejection from a lost response" {
    scenario first_put_rejected
    run publish_until 1
    assert_failure
    fresh_runner
    run successor_ready
    assert_success
    jq -e --arg a "$A" '.[$a] | .writes=="zero" and .publication=="failed_zero"' "$D/facts.json"
}
@test "missing receipt after first PUT and a 404 still freeze the range" {
    scenario first_put_delayed_no_receipt
    run publish_until 1
    assert_failure
    fresh_runner
    run successor_ready
    assert_failure
    jq -e --arg a "$A" '.[$a].writes=="uncertain"' "$D/facts.json"
    test ! -s "$REG/tags"
}
@test "complete skipped mutations prove zero before armed without a receipt" {
    scenario cancel_before_arm_no_receipt
    fresh_runner
    run successor_ready
    assert_success
    jq -e --arg a "$A" '.[$a] | .writes=="zero" and .publication=="failed_zero"
      and any(.proof[]; .basis=="all_skipped")' "$D/facts.json"
    jq -e '.predecessors[0].outcome=="failed_checks"' "$D/classification.json"
    jq -e '.proposed_version=="v1.5.0"' "$D/result.json"
}
@test "incomplete or contradictory cancellation evidence blocks the successor" {
    for fault in missing_first truncated_tail started_first contradictory_receipt \
        unexplained_alias earlier_uncertain earlier_partial active_writer missing_release_binding; do (
        scenario "cancel_before_arm_$fault"
        fresh_runner
        run successor_ready
        assert_failure
        assert_output --partial "$A"
        test ! -s "$REG/manifest.writes"
    ); done
}
```

  Seed `cancel_before_arm_no_receipt` from `v1.4.2` with minor A and
  patch B. A's authenticated `publication_ready`, `Admit publication`,
  `Freeze release`, `Upload release` and `Bind release` succeeded. Retain
  the verified bundle and binding log. Cancel the publisher before `armed`;
  mark `armed`, all 15 mutations and outcome cleanup skipped. Supply no
  receipt. Keep all prior attempts terminal and clean and both remotes
  unchanged. Each negative fixture changes one condition only; for
  `started_first` allow `armed` to succeed and interrupt `registry-01`
  with no definitive response. Seed prior remote state outside the trace
  of successor writes. Assert the specific blocking reason and A's SHA
  even when verification stops before facts are emitted.

- [ ] **6.2 Verify RED.** `release_tests` must fail when reconciliation or
  promotion is absent, not from fixture setup. `successor_ready` selects
  the following patch push and invokes the actual `ready D`. In the
  rejection and lost-response pair
  give A identical failed job/step conclusions and unchanged visible refs.
  Only the first case retains authenticated proof of non-application.
- [ ] **6.3 Implement `reconcile D`.** Examine all attempts, matching
  `release-…` and `resume-…` by original ID and digest. Bind partial writes
  before calculating; reject ambiguous ownership or missing evidence.
  Join each attempt to `publication_ready`, the original successful aggregate,
  any produced release/resume archive, named mutation steps and any Task 2
  outcome archive. Require Task 3 authentication for every claimed upload.
  Record the exact proof IDs, decision and reason per attempt. Confirm
  zero only when every relevant historical writer is terminal, no active
  writer or earlier partial/uncertain write remains, and Git and registry
  observations match the frozen snapshot (otherwise the last verified
  completion or migration inventory), accounting only for independently
  verified subsequent releases. Require one proof per attempt:
  - The validation gate made the writer unreachable. A blocked readiness
    gate also proves no send but preserves the individual release.
  - **All mutations skipped.** Match the complete authenticated terminal
    job history to the trusted workflow for that attempt. Require exactly
    one ordered entry each for `registry-01` through `registry-14` and
    `git-final`, all `status=completed`, `conclusion=skipped`. Only these
    steps can mutate release destinations. This proves zero independently
    of `armed` success or an outcome receipt. Missing, truncated, duplicate
    or contradictory evidence fails closed. A possibly started mutation
    cannot use this proof.
  - **Authenticated pre-send evidence.** A verified zero-send receipt
    consistent with complete step history can prove no request was issued.
    If a request may have started, require the definitive proof below.
  - For a started first PUT, require the trusted writer's `definitive_rejection`
    receipt for the original proposal, first destination and digest, exactly
    one send, no redirect, retry or outstanding operation, authenticated
    terminal rejection and unchanged direct readback. Test with a complete
    OCI `400 MANIFEST_INVALID` response explicitly rejecting the submitted
    manifest; validate and retain the credential-free OCI error body and
    its hash. Recompute that hash and check the exact reject code on replay.
    If the response cannot safely be retained, keep the result uncertain.
    Accept only documented non-application; unsupported/ambiguous
    responses, timeouts or a missing rejection receipt after a possible
    PUT remain uncertain. An
    authorization failure, collision, stale input or invalid producer
    blocks even if a response proves zero writes.

  Unknown or lost first PUT freezes allocation
  even after 404. Permit explicit resend of identical exact bytes only.
  Record contact with an uncertain alias as blocking until it settles.
  Compare every previously successful named step against desired bytes;
  allow only the spec's ordered prefix. Preserve original migration bytes.
  Use `verified` and the union of successful destination steps as a lower
  bound. An interrupted step may already equal desired; a never-attempted
  changed destination must still equal prior. Resolve completed Git tags
  against their exact triplets, account for subsequent completed changes
  and compare the outstanding prefix to its original 14-target snapshot.
  Only now reject unexplained unpaired versions, orphan aliases, rolled
  back verified refs or competing claims. Before initial activation require
  one intact original migration set; during a bound partial activation
  verify the five frozen prior indexes independently and accept the
  observed old/new mix only at the proven positions. A partial cannot
  become a baseline. Emit blocking facts even on conflict.
- [ ] **6.4 Implement `ready D`, `admit D`, proposal selection and `arm D`.**
  Follow the shared pipeline and transition table, using a test-only
  authority stub until Task 7 wires `authority D`. Verify job/attempt
  provenance and the original immutable identity before accepting a
  retained gate. A partial resume rechecks the frozen baseline and verified
  prefix without creating a replacement snapshot. For an acknowledged
  or lost-response Git completion, derive the original identity from the
  authenticated bundle; do not treat the newly completed tag as its prior.
  On zero-only
  recalculation record superseded ID, digest and proof if inputs changed.
  For an unchanged zero-write retry with the same admission, reuse the
  verified original through `resume.json`. If fresh readiness is rerun
  for the same authenticated proposal, emit `resume` with its explicit
  owner. Require a new `prepare` admission for changed inputs and retain
  the supersession proof. `arm` accepts only `prepare` or `resume`, checks
  the actual uploaded ID and digest and the specific admitted operation.
  Match fresh inventories, gate, original producer provenance, exact tag
  object and all destination bytes before writing. Never count the current
  unstarted writer as its own unresolved predecessor.
- [ ] **6.5 Implement `write D N`, `git D`, `outcome D`, `report D`.** Enforce order
  independently of YAML. Use a single authenticated OCI manifest PUT
  without automatic mutation retries (curl with protected credentials,
  fixed GHCR origin, no redirects); retain ORAS staging and graph reads.
  Skip verified equal bytes, mark possible send before invoking the client,
  capture transport exit and exact HTTP status/body evidence, read back
  immediately. Verify all exacts before aliases and all destinations plus
  live graphs before Git. Push the saved tag object to only its full ref,
  without force; verify advertised OID, annotation and peeled SHA. Preserve
  the RM-023 shared-descriptor failure report across aliases, add Git state,
  original run, completed/pending/uncertain, expected/observed and next action.
  Produce the Task 2 receipt from actual request results, never from a
  generic nonzero exit. Missing client result defaults to `possible_write`.
  Preserve the original failure if cleanup, reporting or upload fails.
- [ ] **6.6 Exercise the fresh-runner matrix.** Repeat the first two fresh
  cases with `blocked_predecessor`, 403, stale evidence, conflicting
  exact, forged receipt, missing upload, proof of pre-send cancellation,
  and successful first PUT followed by a hard kill. Assert `blocked` for
  the first four, no fold for missing/forged proof, `failed_zero` only
  with valid proof and `partial` for confirmed matching content. Reapply
  the delayed PUT after the 404; only the owning bundle may finish.
  Repeat the all-skipped case with blocked readiness, denied admission,
  failed access, stale inputs and collision. Assert no `failed_checks`;
  preserve the validated entitlement even when zero is proven. Only a
  genuine failed/cancelled publisher after successful admission qualifies.
- [ ] **6.7 Verify GREEN.** `release_tests` must also show cancellation
  before PUT vs delayed application after 404, rejection with proof vs
  unknown outcome, conflicting exact, vanished verified write, drift in
  each migration ref, wrong prefix, loss of activation bundle, identical
  retry, A retry before/after B claims, superseded `v1.5.0` → `v1.5.1`,
  and no additional writes on stale reruns. Compare saved OIDs and digests.
  Exercise each permitted and denied admission transition independently
  of YAML. A `complete` operation must never reach `arm`.
- [ ] **6.8 Commit** `feat(ci): reconcile interrupted promotions and finalize Git last` (`patch`).

### Task 7: Recover historical targets and exhausted runs

**Files:** Create `scripts/ci/recover-release.sh`; modify
`scripts/ci/{release-evidence,release-prepare,release-publish}.sh`,
`tests/test-release-support.bats`, `tests/test_helper/{release,release-gh}.bash`.

**Interfaces:** `release-evidence.sh authority D` checks target membership,
workflow trees and policy. Run the following from the trusted reviewed
checkout, with `D` private scratch, `ARCHIVE` a new owner-controlled
absolute directory outside the repo and scratch, `ID` a unique owner
archive ID, and `PIN` a file in a separate owner-controlled location.
The CLI never dispatches, builds or changes settings.

```text
bash scripts/ci/recover-release.sh inspect D RUN_ID
bash scripts/ci/recover-release.sh prepare D RUN_ID ARCHIVE ID PIN
bash scripts/ci/recover-release.sh resume D RUN_ID ARCHIVE ID APPROVED_SHA256
```

`inspect` writes only `D/recovery.json` and private readback data.
`prepare` requires read access only and saves a complete proposal for
review. `resume` requires explicit authorization and an independently
supplied lowercase 64-hex archive digest. It must work with empty `D`.

- [ ] **7.1 Add RED tests.** Use a changed `.github/workflows/` tree
  on the new main, a controlled bare-remote rejection and a credential
  recorder. Make the positive recovery case depend on correct authority.

```bash
@test "after Git denial only the original annotated object is missing" {
    scenario git_denied_after_14
    run cli recover-release inspect 100
    assert_success
    jq -e '.remaining==["git"]' "$D/recovery.json"
    run cli recover-release prepare 100 "$ARCHIVE" git-only "$PIN"
    assert_success
    authorize_fixture "$PIN" git-only
    run cli recover-release resume 100 "$ARCHIVE" git-only "$approved_sha"
    assert_success
    assert_equal "$(git --git-dir="$REMOTE" rev-parse refs/tags/v1.5.0)" "$tag_oid"
    test ! -s "$REG/recovery-puts"
}
@test "day 31 blocked push gets a reviewable first proposal without writes" {
    scenario expired_window_blocked_B
    run cli recover-release inspect 101
    assert_success
    jq -e '.action=="prepare" and .original_bundle==null' "$D/recovery.json"
    run cli recover-release prepare 101 "$ARCHIVE" B-first "$PIN"
    assert_success
    jq -e --arg b "$B" '.event.after==$b and .result.proposed_version=="v1.5.1"
      and .run_id==101 and .archive_id=="B-first"' "$ARCHIVE/B-first/release.json"
    assert_no_remote_writes
    authorize_fixture "$PIN" B-first
    fresh_runner
    run cli recover-release resume 101 "$ARCHIVE" B-first "$approved_sha"
    assert_success
    assert_equal "$(git --git-dir="$REMOTE" rev-parse 'v1.5.1^{}')" "$B"
    cmp "$ORACLE/reviewed-digests" "$ORACLE/published-digests"
    test ! -e "$ORACLE/historical-code-executed"
}
```

- [ ] **7.2 Verify RED.** `release_tests` fails to recover an eligible saved
  proposal and to prepare B without a prior bundle. Seed B with successful
  original producers and validation, a blocked gate, no mutation, and
  malicious historical scripts that would touch the sentinel if invoked.
  A has since completed. `assert_no_remote_writes` compares registry, Git,
  dispatch, permission and build traces against their initial snapshots.
  `authorize_fixture` independently checks the manifest against `PIN`,
  models owner approval and saves reviewed digests outside the discarded
  runner. Keep only owner archives, independent approval and fixture
  services on local restart; regenerate observed digests from remote bytes.
- [ ] **7.3 Implement authority checks.** Compare freshly fetched workflow
  trees before readiness and final Git creation. Accept advanced main with
  matching trees and verified policy; block changed trees or missing policy
  evidence under `GITHUB_TOKEN`. Check ruleset and effective grant evidence
  with the owner at rollout, and check visible restrictions on each attempt.
  A late denial leaves GHCR intact. No REST bypass or unapproved App setup.
- [ ] **7.4 Implement `inspect` without a historical checkout.** Query the
  authenticated run, attempt jobs, producer logs and artifacts by `RUN_ID`.
  Recover the original event projection from the two verified native
  envelopes (or the original verified release bundle); both must agree
  on repository, ref, flags, `before`, `after`, run and head. Match Activity
  ID, timestamp and endpoints independently and verify source, mandatory
  message step, matrix and aggregate. Workflow-run `head_sha` alone cannot
  recover `before` or flags. Missing originals require an independently
  authenticated archive of that evidence; otherwise stop. Read the approved
  activation pair from verified owner configuration. Use Tasks 1–6 with
  that verified event input, never fabricated job successes or dispatch.
  For local use let `collect` read the verified projection via an internal
  argument available only to the recovery path. Use a private full Git
  repository with detached HEAD at `after` and no historical worktree files:
  run the reviewed calculator and its relative `scripts/` dependencies
  from a trusted copy at the scratch root with that `.git` (svu clears
  environment). Read historical pins via `git show SHA:path`. Disable
  hooks, replacement refs and lazy fetch; never source historical code.
  Report required rights and allow read-only preparation for an explicitly
  identified historical-tag authority gap; keep the ordinary CI gate closed.
- [ ] **7.5 Implement `prepare` and the owner review boundary.** Repeat
  inspection. For partial/uncertain ownership retain the original bundle
  unchanged. If no bundle ever existed, prove that all writers were
  unreachable, earlier releases have resolved and B still has an individual
  entitlement. Run full native selection, RM-022 decision, graph verification,
  fresh preflight and `freeze` once. Use original run ID, authenticated
  producer attempts and `archive_id:ID` in place of a fabricated publishing
  attempt. No tag, package, ref, settings or Actions writes.

  With `umask 077` create `ARCHIVE/ID/` exclusively. Reject unsafe IDs,
  links, overwrite and colocated PIN. Save `release.json`, original API
  evidence, verified upload bindings, original archives and `review.json`
  containing source revision of trusted tooling, push, baseline, version,
  three digests, Git object ID, summary, prior/desired states, remaining
  operations and required authority. Keep only credential-free evidence.
  Write `manifest.json` as sorted compact JSON with archive ID, run ID
  and ordered relative paths, sizes and SHA-256 of every input file.
  Print the SHA-256 of its exact bytes and retain that value separately
  at `PIN` without overwriting. The owner reviews the report, verifies the
  manifest and separately authorizes **that digest**, run, ID, operations
  and credentials. A generated PIN alone is never approval.
- [ ] **7.6 Implement `resume` under exclusive recovery.** Require owner-confirmed pause,
  no queued/running writers and exact push/operation approval; repeat checks
  before each mutation. Reject Actions execution of the local writer.
  Reuse Tasks 1–6 with independently verified archives or live artifacts.
  Preserve original context as data, use trusted code, separate Git and
  registry credentials and require package write only when necessary.
  Compare manifest bytes to the separately approved digest, verify every
  file and reject missing/extra paths, substitutions, mismatched run,
  changed tools, wrong ID or stale remote preconditions. Recompute checks
  against original evidence without replacing the proposal. Confirm the
  reviewed tuple and pause interactively with the maintainer before
  mutation. Resume only matching outstanding targets. Write per-step
  attempted/verified evidence outside the immutable manifest in a separate
  owner-held recovery report, retaining independently pinned checkpoints
  before sends and after readback. Interrupted recovery retains the pause,
  original manifest and uncertainty. Report deadlines and next action.
- [ ] **7.7 Verify GREEN.** `release_tests` covers day 31 and exhausted
  50 reruns with valid artifacts, expired natives with self-contained bundle,
  complete archive vs unauthenticated replacement, competing writer, no
  approval, Git-only recovery, blocked first proposal and local interruption.
  Repeat first-proposal tests at 50 reruns. Mutate `before`, flags, producer,
  timestamp, archive bytes, the digest supplied from the independent PIN,
  archive ID and alias after review
  individually. Require no mutation on mismatch. Assert zero rebuilds
  and unchanged original version/commit/three digests.
- [ ] **7.8 Commit** `feat(ci): verify historical tag authority and recover retained releases` (`patch`).

### Task 8: Switch the workflow and run the full ordering scenarios

**Files:** Modify `.github/workflows/image-build.yaml`,
`.github/actions/native-image/action.yml`, `scripts/ci/{aggregate,registry}.sh`,
`tests/test-{native-ci,version-preview,release}-support.bats`,
`tests/test_helper/{native-ci,native-oras,version-preview,release}.bash` and
`tests/test_helper/native-workflow.jq`. Create `scripts/ci/setup-svu.sh`.
Remove obsolete `scripts/ci/{preview-push,release}.sh` after porting coverage.

**Interfaces:** `setup-svu.sh` installs the existing checksum-verified 3.4.4
binary to runner temp and exports PATH. Keep `aggregate.sh EVENT REF SOURCE
NATIVE TRUSTED` with `GITHUB_REPOSITORY` from Actions. `publication_ready`
outputs `action`, `admission_b64` and `admission_sha256` as defined in
the admission contract. `release` repeats `ready`, then `admit` decides
the current operation. The original action alone never selects mutation
steps. Pass outputs as data via `env`, never executable shell interpolation.

- [ ] **8.1 Add RED contract tests.** Update `gate` for repository, readiness
  and action outputs. Use parsed YAML with strict allowlisted expressions.
  Reject permission expansion, cancelled guards, wrong queue, bypassed
  readback, reordered writes, replaceable artifacts and untrusted staging.
  Replace stale-head tests with the following integrated history assertions.
  `run_push LABEL` runs the real phase sequence against one shared isolated
  history and returns its resulting version or blocking diagnostic. On a
  repeated label it runs a **new readiness job** and its dependent release
  when eligible. `retry_publisher LABEL` runs only a new `release` job,
  retaining byte-identical `needs.publication_ready.outputs` supplied
  by the fixture runner. Store them outside the discarded runner as
  simulated Actions outputs, never production files or Jobs API fields.
  Its new attempt has a new publisher job ID and no new prerequisite jobs.
  `fresh_runner` must clear all local copies; log actual gate invocations,
  operation selected, authenticated bundle ID/digest, OID and remote writes
  in fixture-only traces. Keep the first attempt's binding logs available.

```bash
@test "interrupted minor then two patches all keep their releases" {
    scenario abc_partial
    run run_push A; assert_failure
    run run_push B; assert_failure; assert_output --partial 'awaiting_publication'
    run run_push A; assert_success; assert_output --partial 'v1.5.0'
    run run_push C; assert_failure; assert_output --partial "$B"
    run run_push B; assert_success; assert_output --partial 'v1.5.1'
    run run_push C; assert_success; assert_output --partial 'v1.5.2'
}
@test "reversed admission releases the slot without absorbing B" {
    scenario abc_reversed
    run run_push B; assert_failure; test ! -s "$REG/tags"
    run run_push A; assert_success
    run run_push C; assert_failure
    run run_push B; assert_success; assert_output --partial 'v1.5.1'
    run run_push C; assert_success; assert_output --partial 'v1.5.2'
}
@test "full readiness rerun resumes activation across primary and legacy alias writes" {
    for n in 10 11 12 13 14; do (
        scenario "activation_interrupt_after_$n"
        run run_push A
        assert_failure
        assert_equal "$(wc -l < "$REG/tags")" "$n"
        run ! git --git-dir="$REMOTE" show-ref --verify refs/tags/v1.0.0
        fresh_runner
        run run_push A
        assert_success
        assert_output --partial 'v1.0.0'
        assert_equal "$(wc -l < "$ORACLE/readiness-jobs")" 2
        assert_equal "$(tail -1 "$ORACLE/readiness-actions")" resume
        assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
        assert_equal "$(wc -l < "$REG/tags")" 14
        assert_equal "$(git --git-dir="$REMOTE" rev-parse 'v1.0.0^{}')" "$A"
        cmp "$ORACLE/original-snapshot" "$ORACLE/resumed-snapshot"
    ); done
}
@test "publisher-only retry resumes exact and alias interruptions under retained prepare" {
    for n in 1 2 5 11 13; do (
        scenario "activation_interrupt_after_$n"
        run run_push A
        assert_failure
        fresh_runner
        run retry_publisher A
        assert_success
        assert_equal "$(cat "$ORACLE/readiness-actions")" prepare
        cmp "$ORACLE/original-outputs" "$ORACLE/retry-inputs"
        assert_equal "$(tail -1 "$ORACLE/operations")" resume
        cmp "$ORACLE/original-owner" "$ORACLE/resume-owner"
        assert_equal "$(wc -l < "$REG/tags")" 14
        assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
        assert_equal "$(git --git-dir="$REMOTE" rev-parse refs/tags/v1.0.0)" \
          "$(cat "$ORACLE/planned-oid")"
    ); done
}
@test "publisher-only retry verifies a lost Git reply without another upload or write" {
    scenario lost_reply_git
    run run_push A
    assert_failure
    snapshot_mutations
    fresh_runner
    run retry_publisher A
    assert_success
    assert_equal "$(tail -1 "$ORACLE/operations")" complete
    cmp "$ORACLE/original-outputs" "$ORACLE/retry-inputs"
    assert_mutations_unchanged
}
@test "cancelled minor before armed is included exactly once by the next patch" {
    scenario minor_A_cancel_after_bind_from_142
    run run_push A
    assert_failure
    test ! -s "$REG/manifest.writes"
    fresh_runner
    run run_push B
    assert_success
    assert_output --partial 'v1.5.0'
    assert_equal "$(git --git-dir="$REMOTE" rev-parse 'v1.5.0^{}')" "$B"
    assert_equal "$(wc -l < "$REG/tags")" 14
    assert_equal "$(sort -u "$REG/tags" | wc -l)" 14
    snapshot_mutations
    fresh_runner
    run run_push A
    assert_success
    assert_output --partial 'already_included'
    assert_mutations_unchanged
}
@test "retained readiness cannot authorize a changed zero-write proposal" {
    scenario zero_B_then_A_released
    snapshot_mutations
    fresh_runner
    run retry_publisher B
    assert_failure
    assert_output --partial fresh_admission_required
    assert_mutations_unchanged
    assert_denied_attempt_skipped_all_writes
    fresh_runner
    run run_push B
    assert_success
    assert_output --partial 'v1.5.1'
    jq -e --arg b "$B" --argjson job "$(cat "$ORACLE/denied-job-id")" \
      'any(.[$b].proof[]; .job_id==$job and .basis=="all_skipped")' "$ORACLE/fresh-gate-facts.json"
}
@test "publisher-only retry rejects substituted admission or recovery evidence" {
    for fault in wrong_gate_job wrong_gate_digest wrong_owner changed_index conflicting_git missing_binding; do (
        scenario "partial_retry_$fault"
        snapshot_mutations
        fresh_runner
        run retry_publisher A
        assert_failure
        assert_mutations_unchanged
    ); done
}
```

- [ ] **8.2 Verify RED.** `release_tests tests/test-native-ci-support.bats`:
  the existing release-only queue, dispatch writer and overwrite behavior
  fail the new contract. Confirm tests reject intentional YAML mutations.
  Drive activation through the same ordered `ready` and writer commands
  extracted from parsed YAML, using the real scripts and mocked services.
  For each case assert authenticated bundle selection and `resume` in
  both jobs with no fresh activation snapshot. Repeat with the same mixed
  observations but missing bundle, unrelated alias and wrong run; each
  must block before any additional write. Simulate loss of the outcome
  upload after a hard kill. Verified prefix evidence must survive it.
  For `minor_A_cancel_after_bind_from_142` drive real preparation through
  `Bind release`, then simulate Task 6's pre-arm cancellation in Actions.
  Start the write trace after seeding `v1.4.2`. Verify B's request carries
  A as `failed_checks`, one Git creation and three exact indexes at B.
  Retry A through readiness only; no builds or publisher should run.
  `assert_denied_attempt_skipped_all_writes` saves the rejected publisher
  job ID in the test oracle and verifies its terminal API history: failed
  `Admit publication`, skipped proposal chains, `armed`, all 15 writes
  and outcome steps. No new bundle or receipt is expected. Save the
  fresh gate's `facts.json` as `fresh-gate-facts.json` in the test oracle
  before publication, for assertions only. Check the new bundle's
  supersession link to B's original zero-write proposal. Repeat with
  the denied attempt's `registry-01` entry removed: fresh readiness must
  block without writes.
  `snapshot_mutations` and `assert_mutations_unchanged` compare Git push
  attempts, registry PUTs, artifact uploads and build calls. Include a
  second interruption after a fresh `resume` admission followed by a
  publisher-only retry retaining `resume`; require the same original owner.
  Mutate a retained `resume` into an apparent fresh `prepare` and require
  refusal. Also cover unchanged zero-write retry and partial recovery
  after full workflow rerun with newer native artifacts; use original bytes.
- [ ] **8.3 Assert visible producers in parsed YAML.** In `native-workflow.jq`
  and `native-ci.bash` enforce Task 3's names, action refs, ordering, IDs,
  fixed artifact name/path by kind, `overwrite: false`, missing-file error,
  and exact `env` bindings from each matching upload. Require successful
  producer and corresponding upload before each logging step, including
  cleanup after failed publication. Mutate YAML to hide an upload in the
  composite, swap IDs, log from an unrelated step, allow skipped/failed
  producers, enable both proposal branches or bypass `admit`; reject each.
  Assert that only the 15 named mutation steps invoke destination writes,
  starting with `registry-01` after `armed` succeeds. Reject an early
  write in preparation, binding, arming, reporting or cleanup.
  Update `composite_check`, `matrix`, `strict`, `gate` and mutations of
  positional steps together. Keep untrusted lanes free of uploads.
- [ ] **8.4 Switch producer and workflow trust together.** Move concurrency
  to workflow level (`main-image-release` for trusted main pushes, unique
  run ID otherwise). Validate original flags before staging, narrow
  `trusted_run`, select read-only native for PRs and every dispatch, keep
  `fresh`, cache boundaries, both runners and aggregate. Grant trusted
  producer only contents/actions read and packages write for matching job
  metadata and staging. Remove the composite's internal artifact upload;
  leave build, verification and trusted digest staging there. The trusted
  workflow invokes the composite as `Build and stage native images`, then
  runs `Prepare native records` against the staged architecture's records
  in runner temp, `Upload native` and `Bind native` at workflow level. Each
  envelope includes the original push event projection (repository, ref,
  before, after, created, deleted, forced and event type) from the payload;
  never archive the entire webhook or infer flags from workflow metadata.
  Emit and verify the Task 3 artifact binding after upload. Keep
  checkout pinned with credentials disabled. Preserve mandatory push
  validation after setup failure, extract the current svu provisioning and
  retire hosted hypothetical preview and only its adapter tests.
- [ ] **8.5 Wire readiness and publication.** Use a dedicated read-only
  `publication_ready` job after source/trusted/build success with full
  checkout, svu, ORAS and read-only Actions/package access. Invoke
  `release-prepare.sh ready D` exactly as defined above. Fail blocked
  gates with predecessor/run diagnostics. On `prepare|resume` only, run
  `release` with `actions: read`, `contents: write`, `packages: write`;
  pass the effective prerequisite outputs and run `ready D` then `admit D`
  in `Admit publication` (`id: admit`). For `steps.admit.outputs.operation`
  equal to `prepare`, run only Task 3's release producer/upload/binding
  chain. For `resume`, run only the resume chain. Use top-level
  `actions/upload-artifact` steps and dedicated `Bind` steps. For `complete`
  run only the verification report after admission; no artifact or tag writes.
  A denied transition fails before any upload. Check `admit` success and
  the selected chain's success explicitly; the skipped alternative cannot
  authorize or suppress the selected path. Verify the selected upload.
  Name the final pre-send check `armed`; it succeeds only after a verified
  bundle and all admission checks. Name steps `registry-01` through
  `registry-14` and `git-final`; require successful predecessors. Add
  `always()` cleanup for a successfully admitted `prepare` or `resume`
  operation: top-level `Collect outcome` runs `outcome D`, `Upload outcome`
  requires successful collection, `Bind outcome` requires successful upload.
  Keep `report D` independent of cleanup success. No Git or registry writes
  in cleanup. A rejected admission cannot masquerade as a zero-write failure.
  Preserve failures. Record the original readiness attempt/job ID on
  publisher-only reruns. Never treat a skipped cleanup as proof. Bind
  `GH_TOKEN` only where needed. No writes on replay or inclusion.
- [ ] **8.6 Port old tests before removing old entry points.** Retain
  corruption, live descriptor sharing, lost acknowledgement, aggregate,
  action-reference and checkout checks. Replace fixed two-download and
  hypothetical-preview assertions with authenticated archive and setup
  checks. Verify legacy references still resolve to child bytes. Preserve
  existing offline RM-022 arithmetic, pending, replay and refusal scenarios.
- [ ] **8.7 Verify GREEN.** `release_tests tests/test-native-ci-support.bats tests/test-version-preview-support.bats tests/test-source-runner-support.bats`:
  all pass, including the two sequences above, failed/cancelled A → B minor
  once, unchanged older exacts, manual/PR/tag events, stale retries and
  advanced main with unchanged workflow trees. Confirm distinct gate counts
  for publisher-only and full readiness reruns and all four step-log bindings.
- [ ] **8.8 Commit** `feat(release): publish versioned U24 images on main pushes` (`minor`).

### Task 9: Validate locally and document the release contract

**Files:** `README.md`, `CONTRIBUTING.md`, `docs/wiki/{README,repo-map,architecture,operations,testing,configuration,roadmap}.md`,
`docs/wiki/briefs/rm-024-continuous-releases.md`. Review `overview.md`,
`open-questions.md` and `briefs/rm-023-image-repositories.md` under
`docs/wiki/`; edit only for confirmed drift.

**Interfaces:** Consume actual CLI names, diagnostics and local evidence
from Tasks 1–8. Produce a checked operator runbook and consumer guide.

- [ ] **9.1 Demonstrate stale guidance.** `rg -n 'override|supersed|preview|native-image-release|release.sh|preview-push.sh' README.md CONTRIBUTING.md docs/wiki`
  identifies live instructions needing replacement. Preserve dated historical
  evidence. Report wiki findings by page and line before edits.
- [ ] **9.2 Run `make test_source`.** Require all registered suites to
  pass with no unintended skips or external calls; record counts and SHA.
- [ ] **9.3 Run `make test_all` on a capable isolated Docker host.** Record
  host architecture, both platform builds, four file checks, native runtime,
  OpenCode versions and any skips. Failures and unavailable checks stay open.
- [ ] **9.4 Run `make -j3 test_all` independently.** Require the same
  evidence, including one shared Base prerequisite and both children.
- [ ] **9.5 Update the guides.** Show exact, minor, major, latest, legacy
  and per-package digest pulls and rollback to an older verified digest.
  Document activation, skip-directive risk, original run lookup, ordered
  retries, zero/uncertain handling, archive retention, authority denial,
  exclusive local recovery and all three Task 7 CLI commands. Explain
  when to rerun only `release` versus `publication_ready` and dependents,
  retained outcome and step-log evidence, the separate owner PIN, no-write
  review and exact approval before resume. Label proposed
  versions as examples until hosted verification.
- [ ] **9.6 Reconcile RM-023.** Record the spec's verified SHA, run,
  graph and pull evidence, the accepted AMD64 exception and remaining
  owner checks separately. Obtain the checklist evidence or explicit owner
  disposition of missing historical facts. Leave `in-progress` if unresolved;
  do not activate until the delivery decision is recorded. Keep RM-024
  `in-progress` with local evidence only.
- [ ] **9.7 Audit and recheck.** Apply both wiki skills' full checklists,
  including history, dates, roadmap authority, links, source maps, orphans,
  status, contradictions and working-tree drift. Report findings before
  corrections, refresh affected `updated:` dates and index, then recheck.
  `git diff --check` must be clean. Rerun affected checks after corrections.
- [ ] **9.8 Commit** `docs(release): explain version selection and interrupted release recovery` (`patch`).

### Task 10: Separately authorized activation and delivery evidence

**Files:** Evidence only in `docs/wiki/{testing,operations,roadmap}.md` and
affected wiki index/brief. No downstream edits. No live fault injection.

**Interfaces:** Use the approved implementation push pair, validated Git
and registry inventories, Actions run URLs, exact OIDs and three independent
index digests per release. No authorization is implicit in these steps.

- [ ] **10.1 Stop at the rollout gate.** Verify RM-023 closure, local
  checks, clean checkout, real default branch and remote main. Confirm
  policy, package visibility/linkage/grants, exclusive writer, no pending
  legacy run, anonymous migration pulls and available retained evidence.
  Inspect all commits with `git log --format=fuller "$before..$after"` and
  run `bash scripts/ci/validate-push.sh "$before" "$after"` on the exact
  proposed endpoints. Require full history and verified Git/GHCR absence
  of an earlier versioned rollout. Stop on drift.
- [ ] **10.2 Obtain separate approval for the exact activation pair,
  setting `RELEASE_ACTIVATION`, push and publication.** With authorization
  only, set and read back the JSON pair, recheck main and push precisely
  `git push origin "$after:refs/heads/main"` without force. Do not add an
  activation commit. On interruption follow the approved recovery runbook.
- [ ] **10.3 Verify every hosted attempt, the annotated object and independent
  registry bytes.** Use a fresh private evidence directory `$E`, `version=v1.0.0`
  and the actual approved push's `run_id`. Run under `set -euo pipefail`:

```bash
repo=cwimmer/devcontainer
api="repos/$repo/actions/runs/$run_id"
gh api "$api" > "$E/run.json"
attempts=$(jq -er '.run_attempt | select(.>=1 and floor==.)' "$E/run.json")
for ((i=1; i<=attempts; i++)); do
    gh api "$api/attempts/$i" > "$E/attempt-$i.json"
    gh api --paginate --slurp "$api/attempts/$i/jobs?per_page=100" > "$E/jobs-$i.json"
done
gh api --paginate --slurp "$api/artifacts?per_page=100" > "$E/artifacts.json"
gh api "$api" | jq -e --argjson n "$attempts" '.run_attempt==$n and .status=="completed"'
remote="https://github.com/$repo.git"
ref="refs/tags/$version"
git ls-remote --exit-code "$remote" "$ref" "$ref^{}" > "$E/refs"
oid=$(awk -v r="$ref" '$2==r {print $1}' "$E/refs")
peeled=$(awk -v r="$ref^{}" '$2==r {print $1}' "$E/refs")
test "$peeled" = "$after"
git init -q --bare "$E/objects.git"
git -C "$E/objects.git" fetch --no-tags "$remote" "$ref"
test "$(git -C "$E/objects.git" rev-parse FETCH_HEAD)" = "$oid"
test "$(git -C "$E/objects.git" cat-file -t "$oid")" = tag
git -C "$E/objects.git" cat-file tag "$oid" > "$E/tag"
test "$(git hash-object -t tag "$E/tag")" = "$oid"
test "$(git -C "$E/objects.git" rev-parse "$oid^{commit}")" = "$after"
```

  Verify run repository, trusted workflow path, push event, branch, original
  head, attempt numbers and every page count against `total_count`. Inspect
  all step outcomes, including failures, skips, cancellations and carried
  producers. For each actual publisher attempt identify the effective
  readiness job and verify its admission and allowed transition against
  retained evidence. For each selected artifact record Task 3's producer
  job, attempt, upload and binding step numbers, authenticated step log,
  artifact ID and verified ZIP digest. Never infer omitted outputs from
  the jobs listing. For a read-only `complete` retry verify the prior
  proposal and Git attempt, skipped uploads and skipped mutation steps.
  Link the successful validation, readiness, per-target readbacks and Git
  finalization to the original proposal or documented recovery. Retain
  URLs and results by attempt. Restart observation on drift.

  Require exactly two advertised rows. Compare `E/tag` byte for byte to
  the verified frozen object and its OID. Independently parse the Task 5
  headers, Activity-derived epoch, tagger, first-line JSON, separator and
  complete summary. Require the expected tag, `type commit`, pushed SHA,
  both approved endpoints, original run ID/number and three digest keys.
  Compare the summary against the actual unreleased subjects and pin changes
  across all editions. With separate anonymous access, fetch raw index
  bytes for all 14 destinations. Hash each response and compare directly
  with `metadata.digests[edition]` and bundle digest; require identical
  legacy child bytes. Verify revision/run, both platforms, configs, layers,
  diff IDs, provenance and Base ancestry independently. Save the three
  exact responses and hashes. Re-advertise Git and require unchanged refs.
- [ ] **10.4 Obtain separate authorization for a subsequent normal push
  and publication.** Prefer a genuine docs-only evidence update declaring
  patch (`docs(release): record initial U24 publication`, `patch`). Expect
  `v1.0.1` for that single patch push. Repeat 10.3 with a new evidence
  directory, version, run and endpoints. Verify the same hosted and independent
  evidence, moving aliases and byte-identical `v1.0.0` exacts in all packages.
- [ ] **10.5 Record delivery only when proven.** Distinguish simulations,
  local runs, hosted jobs, independent pulls and outstanding limits. Repeat
  the wiki audit and `git diff --check`. Commit verified results locally
  as `docs(roadmap): record verified continuous U24 releases` (`patch`).
  Any further push is another release requiring separate authorization.
  If blocked, retain `in-progress` with the exact gap. After verified
  delivery identify RM-025 as next and stop.
