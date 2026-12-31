# RM-024 — Continuous U24 releases

2026-12-31 · Phase 4 of 6 · Revised draft for owner review

## Outcome and boundaries

Every eligible successful `main` push, including docs-only and single-edition
changes, publishes one shared version for Base, OpenCode v1 and OpenCode v2.
Consumers can pin an exact image or follow a compatible series. No PR, merge
or routine approval is required. Keep U24, both legacy pull paths, RM-021
message rules and RM-022 arithmetic. Exclude maintenance releases, U26,
downstream edits, unrelated tool updates and legacy removal.

## RM-023 prerequisite: verified results and remaining rollout checks

**Verified.** Remote default `main` at `27afab0ab3fbe3934f4621b8f434e1b7c02e8715`
contains RM-023. [Push 52785257983](https://github.com/cwimmer/devcontainer/actions/runs/52785257983)
passed source, trusted AMD64 and ARM64, aggregate and release. GitHub showed
all three packages public and linked to this repository; successful staging
and promotion demonstrate effective writes. The owner confirmed Actions
publication. [Local results](../../wiki/testing.md#rm-023-local-verification--2026-12-30)
predate the final reporting fix.

Independent anonymous readback on December 30: index SHA-256, under
`ghcr.io/cwimmer/`:

| Primary | Digest hex | Identical legacy tag on `devcontainer` |
|---|---|---|
| `devcontainer:latest` | `d96996c2b2f85f019632e0957a5d120fd1f71204f7befe6864cb4d17220577c6` | — |
| `devcontainer-opencode1:latest` | `bc505bcd507140a942fe2b9aa9152cc1666bda08f794938dc744520e1fe33fc3` | `opencode` |
| `devcontainer-opencode2:latest` | `546c36e2563e8ee94683444442a0cbbfb798d1a3b37ab842c6880b3253ec2bd0` | `opencode2` |

All five indexes identified that run and revision. The repository OCI walker
and ancestry checks verified both platforms, configs, source labels, layers,
diff IDs, subjects and Base materials from GHCR. Run artifacts required
authentication; no separate comparison to downloaded Actions artifacts.
Anonymous ARM64 pulls matched all five indexes and verified config IDs.
Base: 11 passes, two known RM-027 skips. Both paths: v1 1.19.6 with Node
27 alpha, v2 2.6.7 without Node. A disposable Dev Containers CLI 0.93.0
workspace pinned to the v2 primary ran on Ubuntu 24.04.5. `svu` initially
lacked a selection; with the documented `.tool-versions` link, svu, BATS,
Go and yq passed alongside Git, gh and OpenCode.

**Owner-approved exception.** ARM64 consumer testing suffices for RM-023.
AMD64 passed hosted native checks and independent graph verification;
consumer execution on AMD64 remains untested. This exception does not
remove either architecture from RM-024 validation.

**Remaining gate.** [RM-023](../../wiki/roadmap.md#rm-023) still says
`in-progress` and describes an earlier checkout. Before RM-024 rollout,
reconcile the [rollout checklist](../../../CONTRIBUTING.md#image-repository-rollout-checklist)
and roadmap with this evidence. Confirm actual owner inventory, creation
policy, package grants and intended visibility. Record any available
historical authorization and pre-rollout pull evidence or obtain explicit
owner disposition of missing historical evidence. Later success cannot
establish those earlier checks. Record the exception and delivery decision
in the roadmap before activating. Recheck live access, grants and all five
references for RM-024. This draft makes no status change or rollout approval.

## Approaches and decisions

The owner chose existing GitHub and GHCR evidence. A dedicated Git branch
would support guarded updates but duplicate history and need protection.
A fourth OCI package adds dependency on the registry during recovery; a
transactional database adds operations and credentials. Use none of these.

Serialize entire main push workflows. Waiting before the release job burns
runner time; publishing other runs' work requires cross-run coordination.
The owner accepts the small risk of reversed queue admission. Serialize
builds across pushes and test reversed admission separately. Accept the
manual retry burden; no permission to discard a blocked push was given.
No polling, automatic reordering or abandonment workflow. Activate on the explicitly
approved implementation push; a separate dormant rollout costs another build.

Owner decisions: failure and cancellation at the same stage have the same
consequences. A definitively failed push remains retryable until a later
push claims the range. A blocked publisher remains entitled to its own
release. After a write, require explicit recovery. Write the Git tag last
as completion marker. The mechanisms below are proposed implementation choices.

## Execution and authority

- Only an ordinary forward `push` to `cwimmer/devcontainer` `refs/heads/main`
  can publish. Exclude tag pushes. Use a fixed workflow concurrency group
  for these pushes including retries, `queue: max`, `cancel-in-progress: false`.
  Give other events independent groups. Remove job-level release concurrency,
  both `check_head` calls and run-number supersession. Verify the pushed
  commit remains on remote main; it need not be the current tip.
- Keep parallel read-only source and native AMD64/ARM64 validation, including
  the parallel children on each runner, mandatory all-parent message checks
  after checkout, and aggregate `build`. Only trusted main pushes select the
  staging matrix (`contents: read`, `packages: write`). PRs and all manual
  dispatches select read-only native checks, preserving fresh-build selection.
  Update the aggregate matrix expectation and the registry trust guard too.
- Require successful source, message, trusted matrix and aggregate checks
  before promotion. Separate the read-only ordering decision from the
  release job with an observable required `publication_ready` step or job.
  A blocked decision fails visibly for retry, reports the predecessor and
  skips the writer. Keep `build` as the validation aggregate. Use
  `actions: read` for run, job and artifact queries, `contents: read` for
  history and `packages: read` for registry reads. Only the trusted release
  job also needs package write and Git tag creation authority. Disable
  persisted checkout credentials. Use fixed targets and trusted code; never
  execute artifact contents. The release job alone promotes in Actions.
- Before activation verify tag creation policy, protect full tags against
  changes/deletion, restrict package writers and exclude competing publishers.
  GHCR check-then-write assumes one writer. Drain pre-activation workflows;
  never retry legacy promotion code after cutover. Neither a GitHub token
  nor rulesets can make the 14 registry writes atomic.

### Authority for the final Git tag

Default to the release job's `GITHUB_TOKEN` with `contents: write`. GitHub's
[workflow permissions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#permissions)
do not offer `workflows: write`. The supplied
[historical-tag reproduction](https://github.com/swarm-routing/sim-tools/issues/105#issuecomment-6795875013)
reports refusal of annotated and lightweight tags and REST ref creation
when an older target would introduce differing workflow files relative to
the available refs. Some non-tip SHAs succeeded. This is observed behavior
in another repository, not a documented ref-selection algorithm. An
[annotated tag object](https://docs.github.com/en/rest/git/tags#create-a-tag-object)
alone does not create a ref.

- Before GHCR mutation, verify effective policy and compare the complete
  `.github/workflows/` trees at `after` and freshly fetched main. If the
  target is historical and the trees differ, conservatively stop at the
  readiness gate with an authority diagnostic unless separately approved
  authority is available. Treat missing policy evidence or a known denial
  as blocked. No scratch refs, speculative writes or reliance on a dry run.
  Recheck at finalization: main can advance during promotion.
- For exceptional recovery the owner can authorize a maintainer with
  sufficient Git rights to push only the verified annotated tag from a
  trusted checkout, following the exclusive recovery procedure below. For
  repeated unattended historical tagging, an **optional, separately approved**
  repository-only GitHub App installation token with
  [Contents and Workflows write](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps)
  can perform the final ref creation. Verify repository rules and token
  scope before use. Mint it only for finalization, keep credentials out of
  build jobs and artifacts, revoke promptly and reduce the job token to
  contents read on that path. No automatic credential fallback, new grants,
  personal token in CI or ruleset bypass. Neither this spec nor its approval
  authorizes credentials or permission changes. Keep tag events excluded
  even for a principal whose pushes can trigger workflows.
- If Git refuses after GHCR succeeds, retain the partial release and block
  successors. Re-read the ref: exact object means verify completion, conflict
  means stop, absence means only Git remains after fresh registry verification.
  A retry with identical insufficient privileges cannot fix the denial.
  Never move the release to the newer main SHA or rewrite the images.

## Activation and history

1. Before the authorized push, verify the exact proposed range with full
   history, remote main, mandatory validation and the U24 recipes. Record
   the approved `before` and final local `after` in one owner-controlled
   Actions repository variable `RELEASE_ACTIVATION` as a JSON pair. This
   is one-time configuration; the commit cannot contain its own SHA. Keep
   it fixed for subsequent calculations. Changing repository settings,
   pushing and publishing require separate authorization. Never infer the
   pair from an empty inventory. A failed first push with confirmed zero writes may
   be retried; replacing it requires fresh explicit approval.
2. Use the original push payload including flags and full lowercase SHAs.
   Check the original SHA with complete Git history, direct advertised tag
   IDs, local tags, peeled targets and ancestry per RM-022. Require complete
   authenticated, paginated tag discovery across all three GHCR packages.
   Reject access errors, gaps and drift. Before first activation require no
   prior full Git releases, versioned registry tags or orphaned aliases;
   verify and snapshot the five existing U24 refs as specified below.
   Resume a matching partial activation only via recovery.
   Only the approved tuple can call `activate`, producing
   `v1.0.0` regardless of winner. Later pushes require that completed release.
3. Match completed Git tags to all three exact indexes, revision and shared
   originating run. Check for unpaired versions in either direction, including
   a partial publication from any earlier push even if its version differs
   from today's proposal. Use the latest verified applicable completion as
   baseline. A conflicting or incomplete set blocks new allocation. Recheck
   inventories and destinations immediately before promotion.
4. Use [repository activity](https://docs.github.com/en/rest/repos/repos#list-repository-activities)
   for original main endpoints. Follow pagination until the required range
   is covered. Validate adjacency and forward ancestry; never reconstruct
   push boundaries from Git parents. Match the configured image workflow's
   `push` runs by repository, branch and SHA. Use jobs and steps by attempt,
   including successful prerequisites retained on failed-job reruns.
   Unknown, ambiguous, active or missing evidence blocks publication.
   GitHub limits the queue to 100 pending runs. Diagnostics identify the
   blocking push and any run to rerun.
   Warn maintainers against Actions skip directives in main pushes. If
   no run exists, there is no failure to classify or rerun. Stop for owner
   intervention; a dispatch cannot replace a missing push. Restore evidence
   or obtain a separately reviewed recovery decision before proceeding.
5. Classify each push using the decision table below. For foldable failures
   revalidate the complete original range offline. Tool or history errors
   block. Preserve invalid SHAs, require a compliant follow-up and retain
   every valid declaration as a floor, including reverted changes. Never
   invent missing impact. Recheck eligibility immediately before writing.
6. Supply RM-022 `active` context with original activation, completed history,
   ordered predecessors and disposition. Reuse the pinned `svu` and existing
   validator, winner and tie rules. A completed push replays its original
   release; a covered push reports `already_included` with its covering
   release. Neither writes. Restore original context for replay, excluding
   later releases from its baseline. Refuse contradictory evidence. Replace
   the hypothetical live preview with the authoritative release calculation
   and summary; keep the offline preview interface and mandatory source gates.

## Ordering, failure and retry

Use the original run's attempt history plus Git and registry evidence.
Apply these rules in order. A workflow's overall conclusion cannot tell
whether a validated push was waiting, failed promotion or completed.

| Evidence | Decision for later pushes |
|---|---|
| Verified Git completion and matching exact indexes | Replay or already included; no writes. |
| Partial or uncertain release write | Block allocation. Recover or reconcile that proposal first. |
| Missing evidence, inconsistent history or unresolved earlier validation | `pending`; stop. A queued retry behind the current serialized run has not started and cannot displace an established outcome. |
| Validation passed; publication blocked, skipped, awaiting readiness or interrupted before readiness | `awaiting_publication`; preserve this individual release. A later failed retry cannot erase that successful validation. |
| Readiness affirmatively passed, then this push's own publication failed or was cancelled with confirmed zero writes | Supply `failed_checks` when calculating the next release. Retryable until claimed; after completion report `already_included`. No version consumed. |
| Validation/build failed or was cancelled, no successful validation to honor, confirmed zero writes | Retryable until included. `invalid_messages` if offline validation finds policy violations, otherwise `failed_checks`. |

Require positive evidence of successful admission and an actual failed or
cancelled publisher for the zero-write exception. An unsuccessful ordering
check, access block, collision, stale evidence or uncertainty is never such
evidence. A blocked run can leave `awaiting_publication` only by subsequently
being admitted and reaching a real publication outcome. Resolve prior
attempts first; a later skipped or failed job cannot clear a partial write.
Check active retries before claiming failed ranges. The first exact write
binds the range to the publishing push; an uncertain attempt freezes it.
Completion makes inclusion permanent. Confirmed zero releases the claim.
No later run publishes on behalf of a blocked run.

**Example from `v1.4.2`.** A (minor) writes one `v1.5.0` exact tag.
B (patch) passes `build` but is blocked by A. A is explicitly recovered
at `v1.5.0`. C (patch) arrives before B's retry: C sees B awaiting publication,
reports B's run ID and moves no tags. Rerun B's failed gate and dependent
publisher using B's original validated inputs, yielding `v1.5.1`. Rerun C
to obtain `v1.5.2`. If B entered the queue before A, its missing or queued
predecessor likewise blocks B; release the slot, run A, then retry B in
order. No idle wait or automatic correction. If A instead failed validation
without writes, B would include A's minor floor once and publish `v1.5.0`.

## Publication evidence

For `v1.4.2` the 14 GHCR destinations are three exact tags, three `v1.4`,
three `v1`, three `latest` and the two legacy U24 tags. No short Git tags.

### Select immutable inputs

- Enumerate attempts 1 through `run_attempt`, paginating
  [jobs for each attempt](https://docs.github.com/en/rest/actions/workflow-jobs#list-jobs-for-a-workflow-run-attempt)
  and [run artifacts](https://docs.github.com/en/rest/actions/artifacts).
  Use immutable names `native-<run_id>-<attempt>-<arch>`
  and `release-<run_id>-<attempt>`; no overwrite. Resolve each to exactly
  one numeric artifact ID and SHA-256 archive digest. Verify repository,
  workflow, event, branch, run ID/number, original SHA, producer job and
  attempt, expiry and downloaded bytes. Reject missing digest, ambiguity,
  untrusted producer, mismatch or unexpected files. Names alone confer
  no trust. Cross-check the producing step and artifact metadata; include
  job ID, attempt and push tuple in the native artifact envelope.
- Start with the successful aggregate for the original run. For each
  required job use its execution on that validation attempt, or its last
  successful execution carried forward when GitHub reran only failed jobs.
  A failed replacement cannot silently fall back to an older success.
  Select exactly one successful producer per architecture for that aggregate.
  A release-only retry reuses that selection. Before any writes verify
  all six records, all ten destination graphs, Base provenance, ordered
  layers and diff IDs, deterministic indexes and revision/run annotations.
- After preflight and **before** a separately named first-exact-write
  step, upload one immutable release bundle and verify its download by
  ID and digest. Include run and attempt, original event, activation,
  validated job IDs and attempts, both native artifact IDs and digests,
  copies of the six records, baseline, predecessors, RM-022 result,
  version, exact serialized index bytes and digests, destination map with
  prior and desired values, and exact annotated Git tag object bytes and
  expected OID (including fixed tagger, timestamp and summary). Record
  bundle ID and archive digest in the run summary. A cancelled summary
  is recoverable from the unique attempt name and authenticated API.
  This is evidence for retry, never a completed baseline.
- Inspect attempts in order. Pair every possible first write with its
  verified proposal. A resume attempt references the original bundle ID
  and digest in a verified immutable `resume-<run_id>-<attempt>` artifact
  before writing; it cannot substitute a new build or proposal. Follow
  references back to the unique original. Match observed exact contents,
  annotations, source SHA and run against it. Conflicting candidates,
  missing required links or contradictory writes stop recovery. Never pick
  the newest artifact by timestamp.
- Only after proving zero writes for a proposal may a fresh attempt
  recalculate from current verified history. If the result or inputs
  change, create a new immutable bundle identifying the superseded ID,
  digest and zero-write evidence. Keep old artifacts untouched. For example,
  a failed minor A, then a patch B prepared at `v1.5.0` but stopped before
  writing, may be followed by A's successful retry at `v1.5.0`. B now
  calculates `v1.5.1`. The verified completion for A explains occupation
  of B's old destination; it cannot establish that B once wrote there.
  Require positive evidence B never wrote before permitting A's retry.
  A partial B must retain its original version and bytes forever.

### Preflight and activation snapshot

Capture the Git destination and all 14 registry destinations, recording
full names, authenticated absence or observed digest, and desired OID or
digest. Verify expected previous aliases against completed exact images,
including the prior series and legacy mapping. Allow absence only for
new exact names and genuinely new series. On activation, record **all five**
existing primary `latest` and legacy `:opencode` and `:opencode2` indexes
in the first bundle: raw bytes, computed digests, revision, run and both
platform descriptors. Verify the common U24 run and revision, graphs and
legacy equality before accepting the snapshot. The historical RM-023 table
is evidence only. Verify fresh values against the last successful migration
run at cutover. Preserve that snapshot across retries; never recapture a
mixed activation as the starting state.

Under exclusive publication, refresh inventories and compare each target
again before mutation. On resume accept only its recorded prior state
(including explicit absence) or exact desired bytes. Skip and verify
matching writes; write only outstanding values. Require a possible prefix
of the specified write order, allowing unchanged entries. Use a distinct
named Actions step per destination in that order, successful only after
readback. Across all attempts bound to this proposal, every previously
successful step requires the desired value even if the old value reappears.
Preserve equivalent per-target evidence in the local recovery report.
An interrupted step can be uncertain; later mutation steps must be skipped.
An unexplained desired value at a never-attempted step also stops. A changed prior
digest, unexplained absence, unexpected alias, conflicting exact or Git
tag, or alias advanced before all exacts blocks writes. Never delete, force
or replace a conflicting exact tag. A completed historical replay verifies
its own exact content; current aliases belong to subsequent releases.

### Confirmed zero and uncertain writes

Digest-only staging, artifacts and local Git objects are outside release
writes. Establish zero for **every** relevant attempt before folding or
superseding. Require terminal job evidence with no active writer, unchanged
prior Git and registry state and no unexplained partial versions. Compare
with the preflight snapshot if prepared, otherwise the last verified
completion or pre-activation inventory. In addition require one of:

1. The gated writer could not run, or complete job/step evidence proves
   that the first mutation step never started. No other step may mutate
   destinations before it.
2. The only possible request was definitively rejected before mutation,
   with affirmative evidence of non-application, no outstanding requests
   or hidden automatic retries, and authenticated unchanged readback.

Missing logs, cancellation, timeout, lost response or a single absence
read cannot prove zero after the step started. Disable implicit mutation
retries. If a request might still land, freeze conflicting allocation even
when a GET returns 404. On fresh readback an exact match binds recovery
to the bundle; a conflict stops. If absence persists without authoritative
negative evidence, require explicit recovery of the **same** proposal:
after full reconciliation resend only the identical bytes to the same
exact name and verify them. Any delayed identical write is harmless.
Otherwise stay blocked pending authoritative resolution. Never infer
zero from elapsed time. Check this before handling even an older retry
whose proposed version differs. Once a later authorized write has changed
the inventory, use its recorded preflight and verified completion to
explain that change; unexplained drift always stops.

## Write order and recovery

1. Write all three exact indexes first. Verify each and the complete set
   before moving any aliases. Then advance only the selected minor, major,
   `latest` and legacy tags, using the same bytes per edition. For each
   group use the existing child-first order, then Base where applicable.
   Legacy copies use the corresponding child bytes. Read back each write
   immediately, then verify all destinations and live graphs again.
2. Create one annotated full Git tag at `after`, without force. Include
   the three verified digests, push endpoints and one consumer summary
   covering Base and both editions. Summarize the full unreleased range
   using commit subjects and changes to published tool pins; label shared
   changes and invalid ancestors. Treat messages as data. Never infer impact
   from paths. Read back the direct Git object, annotation and peeled SHA.
   Matching Git marker plus verified exact content establishes completion
   even after lost acknowledgement. Historical aliases may have advanced.
3. Report completed, unchanged, pending and uncertain destinations, expected
   and observed digests, failing phase and recovery action in Actions.
   Interruption can expose a mixed set temporarily. After any possible
   write, inspect remote state before deciding. On partial writes, block
   successors and explicitly rerun the original failed release job using
   its verified artifacts. Recompute and compare every input, resume only
   missing writes; rerun any blocked successors manually afterward. Never
   rebuild just to move tags. A full rerun cannot substitute new bytes for
   a partial release. For an ambiguous alias write, confirm the original
   request has settled before permitting a later version to advance it.

### Recovery outside the rerun window

GitHub [allows reruns](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)
for 30 days from the initial run and at most 50 reruns, including subsets.
Reruns retain the original SHA, ref and triggering actor's privileges.
Artifact expiry is independent: for example, the RM-023 run's two native
artifacts reported March 30, 2027 expiry. Report deadlines and preserve
verified bundles, original archive digests and attempt evidence before
expiry when recovery is delayed.

If either limit is reached or the original job lacks Git authority:

1. Require explicit owner authorization for the exact push, outstanding
   operations and any extra credentials. The sole maintainer pauses main
   pushes and retries, drains queued/running writers and verifies exclusive
   access before and throughout recovery. Stop if exclusivity cannot be
   established. Use the same reviewed release verifier and resumption logic
   from a trusted local checkout, with the original SHA and event as data.
   No new push, manual validation override or synthetic successful jobs.
2. Start read-only. Retrieve and verify the original bundle and run evidence
   by ID and digest, or an independently authenticated archive of those
   same bytes and metadata. Recheck history, all validation gates, graphs,
   preflight snapshot and current targets. A verified self-contained bundle
   can supply the original records if native downloads expired. If a blocked
   push never reached proposal creation, require original successful job
   evidence and verified native artifacts; resolve predecessors, then prepare
   its first proposal normally. For a local proposal use the original run
   ID and a unique owner archive ID with a separately retained SHA-256 digest
   instead of inventing an Actions attempt. Preserve the bundle and write evidence
   with the owner before local mutation, and keep automated writers paused
   through reconciliation and completion.
3. Use only the authority needed for missing operations: registry read for
   Git-only recovery; separately approved package write only for missing
   registry writes; authorized Git identity only for the final tag. Verify
   all 14 refs before pushing the saved annotated object to its exact ref
   without force. Read back Git and registry, retain the recovery report,
   and release the pause only after verification. On interruption resume
   from the same verified evidence under the same exclusion.
4. Expired or conflicting evidence without an authentic replacement, missing
   staged content or denied authority blocks completion. Restore the exact
   data/access or escalate for a separately reviewed owner decision. Never
   guess, rebuild a partial release, reuse its version or bypass protections.

## Verification and delivery

Demonstrate failures first in BATS with disposable Git, paginated Actions
responses and isolated registry fixtures. Replace current-tip supersession
tests. Assert observed write order, byte identities, calls skipped, exit
status, actionable diagnostics and unchanged unrelated refs. Start each
version example at `v1.4.2` unless stated otherwise.

| Scenario to inject | Required observation |
|---|---|
| First U24 push; repeat it; missing activation, shallow history, truncated inventory or missing activation tag | Approved tuple publishes `v1.0.0` once; replay writes nothing; incomplete evidence never restarts numbering. |
| Patch + minor in one push; two sequential minor then patch pushes | One `v1.5.0` preserving `v1.4`; separate pushes yield `v1.5.0`, `v1.5.1`. |
| B admitted before queued A; C admitted before B retries | Serialized runs, parallel checks within each; B waits logically and exits without writes, A releases, C cannot absorb B; explicit B then C retries release in order. |
| A partial minor, B validated patch blocked, A recovers, C patch before B retry | `v1.5.0` once; B and C remain pending until B publishes `v1.5.1`, then C `v1.5.2`. Cancelling the blocked B or failing its gate again does not fold B. |
| A failed/cancelled validation or admitted publisher with proven zero writes; B patch succeeds | Carry A's minor once to `v1.5.0`; A's later retry is already included. Invalid messages retain only valid declarations. Missing run or tool error blocks. |
| A retries before B's zero-write proposal is claimed | A publishes `v1.5.0`; B supersedes its old bundle by ID and publishes `v1.5.1`. A retry after B's first write cannot displace B. |
| Cancel before first mutation vs during it; lose first PUT reply before/after application; delayed write after 404 | Only proven zero can fold. Uncertainty blocks other versions. Recover the identical proposal; conflict stops. No automatic retries with different bytes. |
| Several attempts, carried-forward producers, newer rebuild, duplicate or absent artifact, wrong digest, wrong run, missing ARM64 or incorrect Base | Bind original successful producers and proposal by ID. Never replace partial inputs. Invalid evidence moves no tags. |
| Interrupt activation after each exact, each alias including legacy, and Git; alter one of the five old refs or remove a previously verified write | Resume only a valid prefix using the original snapshot. Skip identical writes. Reject drift, rollback of verified writes and mixed initial snapshots. |
| Historical SHA with changed workflows, or main advances during promotion and Git denies creation after all GHCR writes | Known risk blocks before mutation. Late denial blocks successors. Authorized Git-only recovery verifies 14 refs, writes the original object once and changes no image. |
| Lost Git reply, conflicting tag, stale replay after newer release | Verify matching direct object and peeled commit, reject conflict, never regress aliases or allocate again. |
| 30-day or 50-rerun limit, artifacts still available; expired artifacts with/without verified archive; recovery interrupted | Exclusive authorized recovery preserves original version, commit and three digests. Missing proof, competing writer or denied authority stops. |
| Tag pushes, PRs, dispatches, untrusted repositories, permission changes | No recursive publication or unauthorized writer. Keep aggregate and native matrix selection correct. |

Use existing Bash/jq tools, BATS and focused Go only if warranted. No new
Python. Register new suites in the runner and selection tests. Run focused
checks, `make test_source`, `make test_all` and `make -j3 test_all`.
Update consumer version selection, digest pins and rollback, maintainer
activation and recovery, affected wiki pages, source maps and dates. Audit
the wiki and report findings before corrections.

Separately authorize rollout. Record integrated SHA, hosted job results,
Git target, all three digests, both platforms, independent alias reads and
subsequent automatic release preserving older exact content. Separate
simulated, local, hosted and independent evidence. Only then mark RM-024
delivered, identify RM-025 and stop. Builder chooses helper boundaries,
fixture layout and command details. Owner reviews this design and then
the implementation plan separately before implementation.

## Wiki context used

- [Index](../../wiki/README.md), [map](../../wiki/repo-map.md),
  [architecture](../../wiki/architecture.md), [open questions](../../wiki/open-questions.md):
  entry points, image relationships and historical evidence limits.
- [Roadmap](../../wiki/roadmap.md#versioned-devcontainer-releases),
  [RM-024](../../wiki/briefs/rm-024-continuous-releases.md),
  [testing](../../wiki/testing.md) and [operations](../../wiki/operations.md):
  prior decisions, local checks, promotion and recovery.

## Source-grounding notes

- **Confirmed:** `CONTRIBUTING.md`, `scripts/ci/{version-preview.sh,release-history.sh,validate-push.sh}`
  define the RM-022 handoff. `.github/workflows/image-build.yaml`,
  `.github/actions/native-image/action.yml`, `scripts/ci/{aggregate.sh,native.sh,editions.sh,registry.sh,release.jq,release.sh}`
  implement current gates, replaceable artifacts, staging and five-tag promotion.
  `tests/test-{native-ci,version-preview}-support.bats` and
  `tests/test_helper/{native-ci.bash,native-oras.bash,native-workflow.jq}`
  cover those contracts. Activity returned 93 main pushes with contiguous
  history and matches for all 62 available image push runs on December 30.
- **Inferred:** Existing GitHub and registry evidence plus run artifacts can
  support normal recovery. [Queue admission](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency)
  can differ from push order.
- **Still uncertain:** Future evidence retention, effective tag permissions,
  exact activation endpoints and live recovery remain to be verified.
  The public rulesets query returned an empty list on December 31. This
  cannot establish effective write access. The linked historical-tag
  reproduction was reviewed, not executed against this repository.
