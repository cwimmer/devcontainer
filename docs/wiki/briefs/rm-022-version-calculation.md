---
title: RM-022 — Automated semantic versioning
type: operations
updated: 2026-12-29
confidence: high
---

# RM-022 — Automated semantic versioning

[Phase 2 of 6](../roadmap.md#rm-022) · [RM-021 enforcement evidence](../testing.md#rm-021-local-verification--2026-12-29)

The [design](../../superpowers/specs/2026-12-29-rm-022-version-calculation-design.md)
and [plan](../../superpowers/plans/2026-12-29-rm-022-version-calculation.md)
address the original requirements below. See the [contributor guide](../../../CONTRIBUTING.md#image-version-preview)
for the executable example and exact RM-024 fields.

## Outcome

Given one push to `main` and an established release history, show the
single next version for Base, OpenCode v1 and OpenCode v2. The owner works
directly on `main`. A branch name, pull request or merge is unnecessary.
The calculation must be testable offline. This phase only reports what
would happen. Retain the existing U24 publication path.

## Inputs and rules

- Use Phase 1's validated declarations. Start from the push's previous tip
  and its new tip. For normal, fast-forward updates, the Git range
  `before..after` includes all newly reachable commits. Include side-branch
  commits introduced by a merge and the merge message itself. Count each
  new commit once. Multiple merges in one push still yield one result.
- The highest declaration wins once. A single `major` outranks any number of
  `minor` and `patch` declarations. Fail the entire input if even one required
  declaration is invalid. Never count commits, merge messages or tool version
  numbers as image releases.
- Use full Git tags `vMAJOR.MINOR.PATCH` as the authoritative history of
  completed releases. Compare components numerically. Ignore unrelated tags,
  partial aliases and tags from an inapplicable release line. Detect conflicting
  history. A later v1 maintenance tag cannot reset v2 on `main`.
- Start the first approved versioned U24 publication at `v1.0.0`. The first
  release consumes its push exactly once. Validate the declarations, but do
  not add an extra increment on top of the initial version. Select a clear
  activation point for Phase 4. Earlier previews never consume a version.
- Each later patch increments the last component. A minor resets patch to zero.
  A major resets both lower components. A new Ubuntu generation is a major
  change. Other breaking changes can also require a major.

## Cases the prompt must preserve

The first four rows below are consecutive successful pushes. The last two
are independent tests with their own starting point.

| Prior release | Trailers in one push | Proposed version |
| --- | --- | --- |
| `v1.4.2` | patch, patch, patch | `v1.4.3` |
| `v1.4.3` | patch, minor, patch | `v1.5.0` |
| `v1.5.0` | major, minor, patch | `v2.0.0` |
| `v2.0.0` | patch | `v2.0.1` |
| `v1.9.9` | minor | `v1.10.0` |
| `v2.1.2` | major, missing | Fail validation |

## Design questions at intake

1. **Complete input.** Show how CI obtains both tips, commits and relevant
   tags. Distinguish first activation from absent tags in a shallow clone.
   Handle missing Git objects, non-forward updates, branch creation,
   deletions and reruns explicitly. An unprovable range cannot silently
   become a patch. Preserve read-only validation on non-release events.
2. **Ordering.** Two pushes can finish building in reverse order. From
   `v1.4.2`, an earlier minor and a later patch must ultimately produce
   `v1.5.0` then `v1.5.1`. Identify each push, its predecessor and how Phase 4
   will resolve a provisional result when the earlier push is still pending.
   A single query for the newest tag at build start is insufficient.
3. **Failures.** A failed validation or build publishes nothing. Specify
   how an unreleased feature or breaking change still present in a later
   corrected build is accounted for. For example, a failed minor followed
   by a patch that fixes the build must not hide the new capability. Keep
   this distinct from two successful pushes, which require two releases.
   Address a failed push whose invalid messages are already on `main`.
4. **Retries.** Distinguish a repeat attempt from a new push. Replaying a
   completed release must yield its original identity. A manual rebuild or
   retry must not manufacture a new push. Keep allocation, storage and
   publication out of this preview.

## Verification and handoff

The [local checks](../testing.md#rm-022-local-verification--2026-12-29)
cover detached implementation `690a38127b73a55bce806057892f1ca6f7dbf318`.
The [adapter](../../../scripts/ci/preview-push.sh) supplies hypothetical
context only. The [calculator](../../../scripts/ci/version-preview.sh)
uses `svu` 3.4.4 for active increments. RM-024 must authorize activation,
persist ordered outcomes and reconcile retries with completed Git tags.
Integration and a matching hosted preview remain outstanding under the
[working agreement](../roadmap.md#working-agreement).

### Original acceptance criteria

Create disposable histories covering direct pushes, mixed commits, merges,
two adjacent pushes, absent or unrelated tags, a backport, reordered runs
and a repeat attempt. Use a known fixture history for successive version
calculations. Against the live repository, label uncommitted predictions
as previews and expose any unresolved predecessor.

Give Phase 4 a documented result containing the ref, before and after SHAs,
prior release, winning declaration with its commit, proposed version and
reason for any refusal. Verify numeric results and failure cases with BATS,
run `make test_source` and capture a CI preview. Prove that the calculator
itself writes no Git refs, image tags, packages or release records.

After verification, name [RM-023](../roadmap.md#rm-023) as next and stop.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `docs/wiki/testing.md` — predecessor and local preview evidence.
- `docs/superpowers/specs/2026-12-29-rm-022-version-calculation-design.md` — approved decisions.
- `docs/superpowers/plans/2026-12-29-rm-022-version-calculation.md` — checks and delivery gate.
- `CONTRIBUTING.md` — examples and result contract.
- `scripts/ci/preview-push.sh` — live hypothetical context.
- `scripts/ci/version-preview.sh` — outcomes and active increments.
- `scripts/ci/release-history.sh` — completed endpoints and replay.
- `tests/test-version-preview-support.bats` — offline acceptance cases.
- `.github/workflows/image-build.yaml` — push inputs, checkout and dispatch paths.
- `scripts/ci/release.sh` — existing current-tip checks and handling of older runs.
- `scripts/ci/release.jq` — current run, commit and platform validation.
- `tests/test-native-ci-support.bats` — stale and repeated publication tests to revisit.
- `tests/test_helper/native-ci.bash` — simulated runs and registry records.
- `tests/test_helper/native-workflow.jq` — workflow job and checkout assumptions.
- `tests/run-source-tests.sh` — offline suite list and command restrictions.
- `tests/test-source-runner-support.bats` — coverage for source suite registration.
- [Git revision ranges](https://git-scm.com/docs/gitrevisions) — ancestry and two-dot selection.
- [Push payload](https://docs.github.com/en/webhooks/webhook-events-and-payloads#push) — event boundaries and commit list limits.
- [Semantic Versioning](https://semver.org/) — numeric version rules.

## Confidence / gaps

- Solid: the owner chose one shared version per push with the highest explicit
  bump. The current release script can skip an older push.
- Uncertain / to verify: hosted summary and unchanged release behavior.
  Offline fixtures cannot establish a real activation or durable push history.
