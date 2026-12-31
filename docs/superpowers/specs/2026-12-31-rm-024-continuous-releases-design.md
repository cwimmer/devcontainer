# RM-024 — Continuous U24 releases

2026-12-31 · Phase 4 of 6 · Draft for owner review

## Outcome and boundaries

Every eligible successful `main` push, including docs-only and single-edition
changes, publishes one shared version for Base, OpenCode v1 and OpenCode v2.
Consumers can pin an exact image or follow a compatible series. No PR, merge
or routine approval is required. Keep U24, both legacy pull paths, RM-021
message rules and RM-022 arithmetic. Exclude maintenance releases, U26,
downstream edits, unrelated tool updates and legacy removal.

## Prerequisite evidence

Remote default `main` at `27afab0ab3fbe3934f4621b8f434e1b7c02e8715`
contains RM-023. [Push 52785257983](https://github.com/cwimmer/devcontainer/actions/runs/52785257983)
passed source, trusted AMD64 and ARM64, aggregate and release. GitHub showed
all three packages public and linked to this repository; successful staging
and promotion demonstrate effective writes. Administrative grants and prior
rollout authorization were not independently inspected. The owner confirmed
Actions publication and accepted ARM64 consumer testing in lieu of a second
consumer host. [Local results](../../wiki/testing.md#rm-023-local-verification--2026-12-30)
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
Go and yq passed alongside Git, gh and OpenCode. AMD64 consumer execution
remains an accepted assumption. The roadmap still records RM-023 in progress.

## Approaches and decisions

The owner chose existing GitHub and GHCR evidence. A dedicated Git branch
would support guarded updates but duplicate history and need protection.
A fourth OCI package adds dependency on the registry during recovery; a
transactional database adds operations and credentials. Use none of these.

Serialize entire main push workflows. Waiting before the release job burns
runner time; publishing other runs' work requires cross-run coordination.
The owner accepts the small risk of reversed queue admission and replaces
the reverse-build acceptance case with serialization checks. No polling,
automatic reordering or extra abandonment workflow. Activate on the explicitly
approved implementation push; a separate dormant rollout costs another build.

Owner decisions: failed and cancelled attempts have the same consequences.
Before any release-tag write, retry is possible until a later push claims
the range. After a write, require explicit recovery. Write the Git tag last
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
- Only the release job after successful source, message, trusted matrix and
  aggregate checks can write consumer refs. Give it `actions: read`,
  `contents: write`, `packages: write` with the job token; disable persisted
  checkout credentials, authenticate Git only for the final create. Use
  trusted repository code, fixed edition mapping, validated data only.
  No personal token or ruleset bypass. Check effective tag creation policy,
  protect full tags against changes/deletion, restrict package writers and
  prevent competing publishers before rollout. GHCR check-then-write assumes
  one writer. Resolve denied permissions before activation. Do not rerun
  pre-activation workflows with legacy promotion logic after cutover; verify
  no such run is queued or active at rollout.

## Activation and history

1. Before the authorized push, verify the exact proposed range with full
   history, remote main, mandatory validation and the U24 recipes. Record
   the approved `before` and final local `after` in one owner-controlled
   Actions repository variable `RELEASE_ACTIVATION` as a JSON pair. This
   is one-time configuration; the commit cannot contain its own SHA. Keep
   it fixed for subsequent calculations. Changing repository settings,
   pushing and publishing require separate authorization. Never infer the
   pair from an empty inventory. A failed first push with zero writes may
   be retried; replacing it requires fresh explicit approval.
2. Use the original push payload including flags and full lowercase SHAs.
   Check the original SHA with complete Git history, direct advertised tag
   IDs, local tags, peeled targets and ancestry per RM-022. Require complete
   authenticated, paginated tag discovery across all three GHCR packages.
   Reject access errors, gaps and drift. Before first activation require no
   prior full Git releases, versioned registry tags or orphaned aliases;
   verify the five existing U24 refs. Resume a matching partial activation
   only via recovery. Only the approved tuple can call `activate`, producing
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
   No automatic retry for queue inversion. A run that fails before writing
   because its predecessor is unresolved can be rerun once the predecessor
   resolves. Like every other zero-write failure, it may be folded into a
   later success before that retry. GitHub limits the queue to 100 pending
   runs. Diagnostics identify the blocking push and any run to rerun.
   Warn maintainers against Actions skip directives in main pushes. If
   no run exists, there is no failure to classify or rerun. Stop for owner
   intervention; a dispatch cannot replace a missing push. Restore evidence
   or obtain a separately reviewed recovery decision before proceeding.
5. For a terminal failed or cancelled predecessor with **confirmed zero**
   release writes, rerun RM-021 validation offline. Map invalid messages
   to `invalid_messages`, otherwise `failed_checks`, including a failed
   publication before writes. Tool or history errors during reconstruction
   block. Preserve invalid SHAs, require a compliant follow-up and retain all
   valid declarations as a floor, including reverted changes. No invented
   bump. Recheck retry eligibility before writing. Under serialization the
   first confirmed exact write claims the failed ranges for this push;
   completion makes inclusion permanent. If no write occurred the claim
   lapses. Never fold an unfinished publication.
6. Supply RM-022 `active` context with original activation, completed history,
   ordered predecessors and disposition. Reuse the pinned `svu` and existing
   validator, winner and tie rules. A completed push replays its original
   release; a covered push reports `already_included` with its covering
   release. Neither writes. Restore original context for replay, excluding
   later releases from its baseline. Refuse contradictory evidence. Replace
   the hypothetical live preview with the authoritative release calculation
   and summary; keep the offline preview interface and mandatory source gates.

## Publication and recovery

For `v1.4.2` the 14 GHCR destinations are three exact tags, three `v1.4`,
three `v1`, three `latest` and the two legacy U24 tags. No short Git tags.

1. Before any write, bind all six successful native records to this SHA,
   workflow run ID and number, both platforms and fixed editions. Recheck
   all ten destination graphs and each child's exact Base provenance,
   ordered layers and diff IDs. Preserve deterministic index bytes and
   revision/run annotations. Use the two existing run artifacts for recovery.
   Prevent replacement of evidence on rebuild: use immutable attempt-specific
   artifact names, selecting the successful producer jobs for this run.
   Before promotion retain the selected artifact IDs, version, push tuple,
   three serialized indexes, expected digests and consumer summary in one
   immutable release artifact on this run. It is a recovery input, never a
   baseline. Reuse it on release-only retry after a write. A failed no-write
   proposal must be recalculated against fresh history.
2. Preflight Git and all destinations. Accept confirmed absence for a new
   series or exact tag. Require existing aliases to match the verified
   previous targets or the expected recovery bytes. Verify continuity of
   the five migration refs on activation. Reject conflicts, malformed reads
   and unavailable evidence. Compare exact bytes and digest; never delete,
   force or replace an exact tag. Identical writes are read back and skipped.
3. Write all three exact indexes first. Verify each and the complete set
   before moving any aliases. Then advance only the selected minor, major,
   `latest` and legacy tags, using the same bytes per edition. For each
   group use the existing child-first order, then Base where applicable.
   Legacy copies use the corresponding child bytes. Read back each write
   immediately, then verify all destinations and live graphs again.
4. Create one annotated full Git tag at `after`, without force. Include
   the three verified digests, push endpoints and one consumer summary
   covering Base and both editions. Summarize the full unreleased range
   using commit subjects and changes to published tool pins; label shared
   changes and invalid ancestors. Treat messages as data. Never infer impact
   from paths. Read back the direct Git object, annotation and peeled SHA.
   Matching Git marker plus verified exact content establishes completion
   even after lost acknowledgement. Historical aliases may have advanced.
5. Report completed, unchanged, pending and uncertain destinations, expected
   and observed digests, failing phase and recovery action in Actions.
   Interruption can expose a mixed set temporarily. After any possible
   write, inspect remote state before deciding. On partial writes, block
   successors and explicitly rerun the original failed release job using
   its verified artifacts. Recompute and compare every input, resume only
   missing writes; rerun any blocked successors manually afterward. Never
   rebuild just to move tags. A full rerun cannot substitute new bytes for
   a partial release. If records expire or disagree, stop, restore original
   evidence and access, and independently reverify. If irretrievable, require
   owner intervention; no automatic reset, abandonment or version reuse.

## Verification and delivery

Demonstrate failures first in BATS with disposable Git, Actions responses
and isolated registry fixtures. Replace stale-run and reversed-build tests
with workflow serialization, advanced main, adjacency gaps and safe refusal.
Check permissions, trust, manual and PR read-only paths, tags, retries,
missing history and activation, mixed records, ancestry, denied reads,
conflicts, cancellation before/after writes, lost replies, stale artifacts
and interruption after every promotion phase including Git. Prove unchanged
reruns and zero writes on failed prerequisites. Test first activation once,
patch + minor from `v1.4.2` → `v1.5.0` preserving `v1.4`, sequential minor
then patch → `v1.5.1`, failed or cancelled minor then patch → `v1.5.0` once.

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
