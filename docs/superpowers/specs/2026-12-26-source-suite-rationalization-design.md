# Faster, failure-oriented source tests

**Status:** Proposed for review. Approach A selected. Source snapshot: `9a52d29`.

## Intent and scope

Developers should be able to run the source gate frequently and understand what
each failure means. Target a warm median of **60 seconds or less** for
`make test_source` on the owner's normal development machine. The reported
three minutes is an estimate. Phase 1 establishes the baseline. The target
does not set a CI timeout or justify dropping a unique protection.

Preserve supported images, tools, installation, upgrade and publication
behavior, developer entry points, offline operation and external-command
guards. No live discovery, Docker performance work, new dependencies,
repository Python, replacement framework, permanent benchmark harness or
test-count quota. Use BATS, Bash and existing commands; use focused Go checks
for behavior that is difficult to exercise reliably in Bash.

## Approaches

- **A. Consolidate by failure, then decide on separation (selected).** Remove
  obsolete contracts, measure representative coverage, and keep one gate if
  practical. Reviewing the scenarios takes time but makes each trade-off visible.
- **B. Reduce integration calls first.** Cheaper mapping checks could save
  time sooner, but risk duplicating Updatecli logic or overlooking broken
  manifests. Use targeted substitutions only where equivalent detection is proven.
- **C. Retain more edge cases for an extended gate.** Preserves uncommon
  scenarios at the price of ongoing maintenance and potentially two gates.
  Decide whether that cost is justified after measuring Phase 3.

## Delivery and evidence

This document sets boundaries. After design approval, prepare **only the
Phase 1 plan**. Each phase needs its own approved plan before edits. Finish
with a working checkout, independently reviewable changes, updated contributor
guidance and affected wiki pages, and the report below. Pause for review
before planning the next phase. Use Conventional Commits. A later phase must
never be needed to restore a check removed earlier.

### How to measure

1. Record revision and local changes, host/container, OS, architecture, CPU
   limits, cache state, relevant environment overrides and versions of Bash,
   Make, Git, the cache-selected BATS and helpers, Updatecli, jq, workflow
   parser, Go and pre-commit. Identify whether this is the target machine.
   Keep machine, filesystem, tools, output handling and load comparable.
2. Verify provisioned dependencies offline. Run one successful unmeasured
   warm-up, then time at least three consecutive successful, serial
   `make test_source` runs using shell `time` with elapsed seconds. Include
   Make, cache verification and guards. Record all samples, median and range.
   Report failures and interruptions; resolve or isolate them and restart the
   series. Never compare a partial run with a successful gate.
3. Separately profile the same inventory using native BATS `--timing`.
   For example, use a temporary sibling copy of `tests/run-source-tests.sh`
   with only `--timing` added to the final BATS invocation. Keep the checkout
   root, pin selection, Make isolation and denial trap intact. Remove the copy
   before wall-clock measurements. Group test times by suite; use guarded
   focused runs for ambiguous names or suite overhead. Count BATS cases from
   the actual run and reconcile with the on-disk inventory. Report costly
   loops and fixture invocations separately: one BATS case can run dozens of
   integrations. Summed case times exclude some runner and file setup costs.
4. Repeat before and after every implementation phase. Reuse the previous
   after-series as the next baseline only for unchanged code and conditions.
   If the machine differs, label results provisional and confirm on the
   owner's machine before claiming success or deciding to split. Store raw
   diagnostics outside the repository. No parallel timing runs.

### How to decide and verify

For each scenario or equivalent group, name the current failure, the
observable result and the cheapest reliable place to detect it. Use current
requirements and runnable behavior. Historical specs and test names are
leads. Remove retired requirements; combine cases only when they expose
the same failure. For relocation, identify the receiving assertion and when
it runs. Preserve ambiguous consequential coverage pending a separate decision.
Keep this reasoning in the phase review, without a second permanent inventory.

Run affected suites through `bash tests/run-bats.sh <suite> ...`, then the
whole source gate and applicable configured lint checks. Exercise consequential
changes with reversible faults in disposable checkouts: show the expected
failure for the right reason, restore, and show success. Keep guards active;
never publish, contact upstreams or build images from source checks. Validate
changed image-runtime checks separately on a capable host. Distinguish
stubbed orchestration evidence from real image or CI results. Report blockers
and do not retire the last check on an unverified assumption.

**Phase report:** before/after samples, medians, change in seconds and percent,
suite and case counts, slowest remaining cases and their costs, scenarios
removed or combined and why, retained or relocated protection, unused helpers
removed, commands and outcomes, deliberate regressions, documentation changes,
uncertainties and recommendation. Report fast and complete costs separately
if gates split. No performance claim based solely on fewer tests.

## Phase 1 — Establish the baseline and retire vestiges

Measure before changing tests. Start from 12 explicit source suites and 211
BATS cases, including 97 in `test-opencode-support.bats`. Verify those counts
again at implementation. Inspect the most expensive cases for repeated
checkout creation, copying, parsing, subprocesses, waits and nested loops.

- Retire synthetic Bash updater scripts and fallback-only expectations. Keep
  native CLI failure propagation and side-effect detection working throughout.
  Keep unrelated fallback behavior such as Docker builder creation.
- Remove redundant Make dry-run availability checks where real invocation
  covers the route, README row and wording checks, and tests that grep other
  tests. Review Dockerfile assertions individually. A working executable
  cannot by itself prove pin identity, correct architecture or release validation.
- Retire the `file` source suite: its only case checks a README row; runtime
  BATS checks real file identification. For `gh`, routing and documentation
  checks are redundant and the keyring URL is an implementation detail.
  Preserve the pin guarantee: compare the installed `gh` package version
  from `dpkg-query` with `GH_VERSION` in the mounted checkout Dockerfile,
  following the existing base runtime pin checks. Demonstrate that a
  mismatched version fails. Until an
  equivalent check is verified, keep the narrow existing pin check and defer
  full `gh` retirement. Do not change image installation to facilitate testing.
- Remove orphaned helpers and fixture files. Update the explicit runner list,
  focused examples and affected runner fixtures together. Keep the independent
  disk inventory comparison. Prove an omitted suite is caught and a retired
  filename is rejected before executing child tools.

Leave integration matrix reduction to Phase 2 and wider fixture changes to
Phase 3 so their savings remain identifiable.

## Phase 2 — Consolidate Updatecli coverage

Separate individual routing from release selection and aggregate ordering.
Exercise every Make route with recorded CLI arguments and forbidden-command
guards. Verify every pin manifest's upstream identity **before** substituting
offline data. Run a native successful update per pin against distinguishable
fixture values and compare the resulting tree with the expected single edit.
Use independent expected destinations so an incorrectly wired manifest cannot
define its own expected result. Keep discovery separate from pin replacement.

| Current family | Observable distinction to preserve |
| --- | --- |
| Terraform, tflint, trivy, terraform-docs, doctl, gh, bats, helm, kind, kubectx | GitHub Latest `tag_name`, trim a leading `v`; accept unprefixed values |
| asdf | Preserve the upstream tag verbatim, including its prefix |
| Runner.Server, Updatecli | Explicit non-draft, non-prerelease flags and canonical `vX.Y.Z` |
| yq | Strict release flags and canonical v4 only |
| OpenCode v1 | npm `opencode-ai`, highest eligible stable 1.x, including eligible deprecated versions, v1 Dockerfile |
| OpenCode v2 | GitHub Latest canonical stable 2.x, optional `v`, separate v2 Dockerfile |
| pre-commit, REUSE | PyPI explicitly non-yanked release and canonical bare version |
| Go | First line of version text, remove `go` |
| kubectl | Stable designation, optional `v`, redirect handling |
| Node.js | First index entry's major in the v1 Dockerfile, independent of LTS or sorting |
| GitHub Actions | Native discovery of both workflows and the native composite, excluding unrelated files |

Exercise a positive and a discriminating rejection or permissive boundary for
each distinct policy. Keep representative preview, second unchanged apply,
missing executable, nonzero CLI, malformed source, transport failure, missing
ARG and missing file. Check failure leaves dirty unrelated content and pins
unchanged. Cover both preserving an existing backup and creating none. Retain
protection against staging, committing, pushing, validation and image work.
Do not multiply these cases by every tool and backup state. Retain additional
cases only where a different handler or contract would otherwise go unchecked.

For aggregate execution use parallel Make with a complete sequential success
trace and failures at first (`terraform`), middle (`gh`) and last
(`github-actions`). Check status, exact attempted prefix, preserved earlier
edits and no later writes. Detect overlap without relying on a fixed delay.
Evaluate dry-run behavior on its own merits.

Profile command discovery, copying and listener startup. Reuse immutable
inputs only; isolate writable trees and clean up listeners on failure. Remove
unnecessary sleeps without replacing readiness checks with timing assumptions.
Separate upgrade and image suites if it enables useful focused execution;
keep the current image assertions intact until Phase 3. Demonstrate detection
of a misrouted manifest, an incorrect policy boundary, and continuing past a
failed aggregate target.

## Phase 3 — Simplify the remaining suites

Use the latest timings to order small changes. Review every remaining suite,
including retained Phase 1 exceptions.

| Area | Preserve | Consolidate where equivalent |
| --- | --- | --- |
| Native CI | Checked-in workflows and composite, permissions, trust, release dependencies, architecture, OCI identity, provenance, registry readback, stale prevention and partial recovery | Parse unchanged YAML once where safe; retain representative positive and negative validator fixtures. Distinct publication attacks remain distinct failures. |
| Docker | All six Make targets, platform arguments, image identity, ordering, cleanup and stop-on-failure | Exercise shared host mapping separately where possible; reduce the 3 × 6 matrix. Keep recorder checks proving incorrect calls, missing records and lossy arguments cannot pass. |
| BATS | Cold provision, warm offline reuse, changed pins, damaged cache repair, installed verification, failure safety, integrity and safe publication | Group Git metadata variants by actual corruption, redirection or mutation risk; keep independent bypasses. |
| Devcontainer | Real configuration and lock, negative checks for material requirements | Reduce synthetic permutations of the jq validator. |
| Runner.Server | Package and architecture identity, executable selection, readiness, bounded shutdown and failures | Combine malformed inputs reaching the same rejection; preserve distinct parser and lifecycle failures. |
| Hooks | Actual configured invocation, file selection, staged isolation, restoration and failure protection | Remove repeated demonstrations of native pre-commit behavior. |
| Startup, full validation, remote updates, source runner | Checkout and environment isolation, order, shared prerequisites, failure propagation, complete selection and denied commands | Remove duplicate scenarios only after demonstrating equivalent protection, including parallel Make ordering where relevant. |

Representative faults include allowing untrusted staging, accepting a wrong
digest, skipping a Make target, accepting damaged cache content and hiding a
staged failure with an unstaged repair. Choose relevant faults per changed
area; avoid building a permanent mutation framework.

## Phase 4 — Decide whether a second gate is justified

If the Phase 3 median is at most 60 seconds and the suite is coherent, retain
one gate. Record the decision using Phase 3 results; no implementation or
invented before/after delta. If results straddle the target, repeat comparable
measurements. If a material excess persists, show the remaining costs, which
failures would be detected later and estimated savings. Seek approval for the
specific division before changing selection. Consider parallelism only after
removing waste and demonstrating fixture isolation and a measured benefit.

If approved, prefer disjoint lists of whole focused suites in the existing
guarded runner. Keep fast checks in `make test_source` and local pre-commit.
Require the union exactly once in the CI source job and in the full validation
gate before image work. `make test_all` currently invokes pre-commit with
`SKIP` cleared, so count that fast run and add only the extended complement.
Account separately for the remote driver's earlier pre-upgrade hook run,
which validates a different checkout state. Preserve failure propagation,
CI dependencies, offline checks and focused access to either set.

Prove disjointness and completeness against files on disk, rejection of
unknown selections, and that an extended failure blocks full validation and
publication. Document which command to use and when. If no safe division
meets the objective, present the measured alternatives for a decision.

## Separate decisions outside test cleanup

1. `e47e98d` removed explicit discovery filters. `tests/test_helper/action-refs.jq`
   still accepts only `vN` or `vN.N.N`. Discovery and publication validation
   serve different purposes. Decide separately whether to retain that
   restriction; preserve action identity and consistency checks either way.
2. `Makefile` lists 22 routes, including Actions. `CONTRIBUTING.md` and
   wiki architecture and operations still say 21. Propose a separate docs
   correction referring to `UPGRADE_TARGETS` and explaining discovery.
3. `scripts/update-devcontainer.sh` and its recording test stage three
   Dockerfiles and `.pre-commit-config.yaml`. Changed Actions files can
   remain unstaged even though `git diff HEAD` includes them. Decide
   separately whether to stage managed workflow and composite paths, including
   how to protect unrelated edits. Preserve current behavior pending approval.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md):
  entry points and ownership.
- [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md):
  upgrade flow, image verification, staging and publication.
- [Testing](../../wiki/testing.md): source, focused, hook and runtime boundaries.
- [Open questions](../../wiki/open-questions.md) and [roadmap](../../wiki/roadmap.md):
  historical verification limits; previous measurements cover different revisions.

## Source-grounding notes

- **Confirmed from source:** `tests/run-source-tests.sh`, `tests/run-bats.sh`,
  `tests/test-source-runner-support.bats`, `.pre-commit-config.yaml`, `Makefile`
  and `.github/workflows/image-build.yaml` establish the current gate paths.
  Cache-selected BATS 1.14.0 counted 211 source cases. `updatecli.d/`,
  `tests/test-opencode-support.bats` and `tests/test_helper/` expose the
  policies and repeated integrations. `Dockerfile`, `tests/test-gh-support.bats`,
  `tests/test-file-support.bats` and `tests/runtime/test-base-runtime.bats`
  distinguish installation checks from runtime behavior.
- **Inferred from source:** repeated native processes, fixture construction
  and validation loops are plausible costs. Their ranking remains unmeasured.
- **Still uncertain:** target-machine timings, savings, feasibility of a
  verified runtime replacement for the `gh` assertion, and the separate
  policy decisions above. None requires changing production behavior to start.
