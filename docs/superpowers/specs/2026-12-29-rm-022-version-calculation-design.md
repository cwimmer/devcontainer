# RM-022: Read-only image version previews

2026-12-29 · Design for owner review · Ubuntu 24.04

## Purpose and scope

Show one proposed image version for Base, OpenCode v1 and OpenCode v2
on each valid `main` push, including direct and docs-only pushes. A preview
is conditional on source and both native builds succeeding. It never reserves
a version. OpenCode editions, tool pins and commit types have no bearing on
the increment. An Ubuntu generation change requires the author to declare
`major`; other incompatible changes also require `major`. Keep RM-021's
message policy, including its breaking markers. Do not infer impact from files.

Keep the existing U24 publishing workflow, permissions, gates, parallel builds,
queue, and superseded-run behavior. Exclude allocation, durable records, Git or
image tag writes, registry access, package changes, restructuring, maintenance
automation and Ubuntu migration. The owner manages devcontainer `svu` setup.

## Approaches

1. **Chosen: preview in `source`.** Reuse its full push checkout and existing
   validation. Results arrive early and must be labeled conditional.
2. **Separate job after successful builds.** Avoid showing predictions for
   failed builds at the cost of another checkout and another workflow job.

The owner chose the first approach and `svu` for arithmetic. The remaining
integration details below are design proposals.

## One offline operation

Use an offline Bash entry point, Git, jq and `svu` 3.4.4. Read a JSON request
on stdin and write one JSON result on stdout; diagnostics go to stderr.
Reuse the same operation in CI and disposable histories. No network, lazy
fetches, configuration changes, ref updates, release records or registry tools.
Temporary validation files follow the existing push driver's cleanup pattern.

- Identify the event by repository, full ref, `before` and `after` commit
  IDs. Run ID and attempt are diagnostics. Require an original push to
  `refs/heads/main`, with `created`, `deleted` and `forced` false. Require
  distinct nonzero full SHAs, commit objects, `HEAD == after`, and proven
  `before` ancestry of `after`. Reject creation, deletion, rewinds, missing
  objects, shallow history, incomplete walks and inconsistent event evidence.
  A rerun uses the original event even if remote `main` has moved.
- Supply a complete tag inventory (full ref names and object IDs), mode
  (`preview`, `activate`, `active`), and, when applicable, approved activation
  push identity, expected completed baseline (tag and SHA), and an ordered
  list of intervening push identities and outcomes. These are transient
  inputs, supplied by fixtures or eventually RM-024. Git cannot reconstruct
  event boundaries or build outcomes. Never treat missing evidence as failure
  or success.
- Use RM-021's validator with opt-in output of the accepted declaration.
  Share its stored-message reader and checked all-parent walk with the push
  driver. Keep default hook and driver behavior, exit codes, fixed exemption
  and diagnostics intact. Require the exemption boundary to be reachable
  from `before` for versioned pushes, so the governed set is exactly
  `before..after`. Use one set per range, including every merge and side
  commit once. Check the entire walk and every message even after a `major`.
  Reject the current push on any invalid declaration. No partial winner.
- Take the highest valid impact across the current push and eligible
  unreleased changes below. Break ties by lexicographically smallest full
  commit SHA. Invoke `svu "$bump" --tag.pattern "$prior"` with an exact
  canonical tag, isolating user config and `SVU_*` overrides. Never invoke
  `svu next`, default a bump, create a synthetic tag or implement increments
  locally. Require successful execution and a canonical, increasing result
  with no existing conflicting target. Patch increments patch, minor clears
  patch, major clears minor and patch.

## History and activation

Keep `source` checkout pinned to `github.sha` with push depth zero and
credentials disabled. Separately obtain the advertised tag snapshot via
read-only `git ls-remote --refs --tags` against the event repository.
Check command success even for empty output. Compare relevant refs and
object IDs with local Git, peel annotated tags to commits and verify the
required ancestry walks. Refuse missing, extra or mismatched release refs,
unreadable targets or inconsistent snapshots. Retry from fresh inputs on
drift. Offline callers supply an independently captured snapshot or a known
fixture inventory. A local tag listing alone cannot prove completeness.

Only canonical `vMAJOR.MINOR.PATCH` decimal tags count (no leading zeros
except zero). Ignore partial aliases, prereleases and unrelated names.
Compare components numerically, for example using Git's version sort on
canonical names. Use completed tags on the main release path through
`before`; ignore future descendants on replay and off-line backports.
Use the recorded main push endpoints to disambiguate merged maintenance
lines where ancestry alone is ambiguous. A later v1 backport cannot replace
v2. Refuse ambiguous lineage, multiple applicable tags at one commit,
regression along the main release chain, disagreement with the expected
baseline, or a proposed name already assigned elsewhere. Never substitute
a lower tag for a missing expected release. RM-024 must exclude incomplete
publication attempts from completed history and resolve discrepancies first.

- **Preview today:** explicitly request a hypothetical first U24 release
  for this push while the verified inventory has no full release tags.
  Report `v1.0.0` as a conditional preview only. No activation occurs.
  Unexpected full release history requires established context; never
  silently bootstrap from a missing tag.
- **Activation:** RM-024 explicitly approves one exact `main` push tuple
  before its first versioned U24 publication and verifies no prior release
  or partial attempt exists. Validate that push fully, retain its winner
  for explanation and propose `v1.0.0` once regardless of impact. Earlier
  previews and pre-activation history (including `9214693`) are outside
  this range. A failed first push consumes nothing; a replacement requires
  an explicitly approved successful activation tuple.
- **Active:** require the activation tag at its approved SHA and verified
  completed history. Missing activation evidence never re-enters bootstrap.
  Check for replay before incrementing: an exact completed push returns its
  original tag and SHA, even after later tags appear. Reconstruct its prior
  and winner from the original context; refuse contradictory identity or
  missing required evidence. A manual rebuild supplies no new push.

## Ordering and failures

Each predecessor's `after` must equal its successor's `before`. Follow this
chain back to the completed baseline. Reject contradictory, overlapping or
non-forward ranges. A gap with no known outcome yields `pending` with the
unresolved endpoint and no numeric prediction. RM-024 must resolve in push
order and recalculate against fresh completed tags before publication.
An earlier successful build awaiting publication remains pending, including
after interrupted publication. Neither completion time nor the current
release job's skip result proves release order.

| From `v1.4.2`, A minor then B patch on `main` | A release | B release |
|---|---|---|
| Both pass, even if B finishes first | v1.5.0 | v1.5.1 |
| A fails, B passes | none | v1.5.0 |
| A passes, B fails | v1.5.0 | none |
| Both fail | none | none |

For a definitively failed build or file check, carry all valid declarations
from its unreleased range into the next successful calculation. Repeat
through consecutive failures, then stop at the completed release. Retain
declared impact conservatively; no diff-based inference about reversions.
An unknown outcome, tool error or interrupted run requires resolution first.
RM-024 must settle retry eligibility before folding a failed range into a
success; a later retry of a folded push cannot create another release.
RM-024 supplies the disposition for a historical retry. If already folded,
return `refused` with `already_included` and the covering tag and SHA.
If a later applicable main release exists and the original push has neither
an exact completed identity nor a known disposition, refuse for missing
retry evidence. Never recalculate such a push as new.

A message-invalid push always fails as a whole and gets no version. Preserve
the invalid SHA and diagnostic. On a later compliant push follow
[RM-021 recovery](../../../CONTRIBUTING.md#push-preflight-and-recovery):
the author assesses the retained changes and declares impact in the follow-up.
Carry valid declarations from other commits in the failed range as a floor.
Never assign a value to the invalid commit, retroactively pass its push,
rewrite history or require new recovery metadata. Surface the gap: automation
cannot prove that the author covered every retained change. A current-main
manual dispatch can still publish legacy U24 images without message checks;
it neither repairs history nor creates a versioned push.

## CI and RM-024 handoff

Keep mandatory push validation independently runnable after successful
checkout even when earlier checks fail. Add a push-only informational
preview in `source` after validation. Preserve the original validation exit
status. An invalid push reports refusal; a preview-only failure reports a
visible warning and no version without changing the existing publication
gate. Keep PRs and dispatches out of the preview. Show a concise
`PREVIEW — conditional on successful checks and builds` step summary.
No publication job consumes it. Provision pinned `svu` on the CI host
before source tests; use the installed tool offline, with no test-time
download. As with existing required test tools, failed provisioning or
verification fails `source`: silently skipping the new BATS coverage would
weaken the gate. Push message validation still runs after successful checkout.
Only failures in the informational live preview are nonblocking.
Extend the strict workflow assertions for only the intended
setup and preview steps.

Illustrative handoff (abbreviated SHAs for display only):

```json
{
  "status": "preview", "mode": "active", "repository": "cwimmer/devcontainer",
  "ref": "refs/heads/main", "before": "aaaaaaa", "after": "bbbbbbb",
  "prior_release": {"tag": "v1.4.2", "sha": "aaaaaaa"},
  "winning_declaration": "minor", "winning_sha": "bbbbbbb",
  "proposed_version": "v1.5.0", "unresolved_predecessor": null,
  "refusal_reason": null, "invalid_ancestor_shas": []
}
```

Use `preview`, `pending`, `replay` or `refused`. Use null for unavailable
fields; pending identifies the missing predecessor by its `after` SHA
and includes `before` when known. Refusal includes a reason and relevant
SHA, with nonzero exit. Pending and refusal have no proposed version.
Replay returns the completed identity. RM-024 owns durable push evidence,
serialization, final eligibility, rechecking tags, allocation and publication.

## Evidence required for delivery

Demonstrate a failing BATS case first. Use disposable Git histories and
real `svu`. Preserve these cases exactly: first four consecutive successful
pushes, final two independent.

| Prior release | Declarations in one push | Expected result |
|---|---|---|
| v1.4.2 | patch, patch, patch | v1.4.3 |
| v1.4.3 | patch, minor, patch | v1.5.0 |
| v1.5.0 | major, minor, patch | v2.0.0 |
| v2.0.0 | patch | v2.0.1 |
| v1.9.9 | minor | v1.10.0 |
| v2.1.2 | major, missing | Fail validation |

Cover direct pushes, multiple merges and shared ancestors, mixed invalid
messages, first activation without double increment, absent and unrelated
tags, annotated tags, conflicts, backports, shallow or missing history,
unsupported events, adjacent and reordered pushes, consecutive failures,
follow-up limitations, retries and the table above. Snapshot all refs and
working files before and after success, pending, replay and refusal. Run
with writes denied to the fixture repository, record/deny network, registry,
package and publishing commands and check for release record writes.
Keep existing native workflow, stale-run and source selection regressions.
Register the new `test-*-support.bats` suite in `tests/run-source-tests.sh`
and verify the inventory test selects it. No repository-authored Python.

Run focused BATS and `make test_source`. Update affected guides and wiki
pages, source maps and dates. Record exact integration SHA, local evidence,
authorized hosted preview and gaps separately from any registry evidence.
No branch, push, publication or downstream edits without authorization.
After verified delivery identify RM-023 and stop.

## Wiki context used

- [Index](../../wiki/README.md), [repo map](../../wiki/repo-map.md),
  [architecture](../../wiki/architecture.md) and [open questions](../../wiki/open-questions.md):
  image relationships, existing gates and historical verification limits.
- [Roadmap](../../wiki/roadmap.md#versioned-devcontainer-releases),
  [RM-021](../../wiki/briefs/rm-021-commit-standards.md) and
  [testing](../../wiki/testing.md): working agreement and enforcement evidence.
- [RM-022](../../wiki/briefs/rm-022-version-calculation.md) and
  [RM-024](../../wiki/briefs/rm-024-continuous-releases.md): scope and handoff.

## Source-grounding notes

- **Confirmed-from-source:** `scripts/validate-commit-message.sh` uses Git
  trailers; `scripts/ci/validate-push.sh` checks full history across all
  parents. `.github/workflows/image-build.yaml`, `scripts/ci/release.sh`
  and `scripts/ci/release.jq` gate legacy promotion and skip stale runs.
  `tests/test-native-ci-support.bats`, `tests/test_helper/native-ci.bash`,
  `tests/test_helper/native-workflow.jq`, `tests/run-source-tests.sh` and
  `tests/test-source-runner-support.bats` constrain integration. Local
  `svu --version` reported 3.4.4; its [source](https://github.com/caarlos0/svu/tree/v3.4.4)
  supports explicit increments and exact tag filtering.
- **Confirmed prerequisite:** `3601a81` is on default `main` at `294e1b9`.
  The roadmap's hosted-pending note predates [run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630).
  Checkout, file checks and both trusted builds passed; message validation
  and aggregate failed; release skipped. Recorded local preflight identifies
  `9214693` as missing its trailer. This demonstrates enforcement. Hosted
  step results alone do not identify the offending SHA or prove a later
  successful push or publication. RM-021 remains listed as in-progress.
- **Inferred-from-source:** Git tags and ancestry cannot distinguish a
  pending predecessor from a failed build without event outcome evidence.
- **Still-uncertain:** RM-024's persistence mechanism and actual activation
  tuple are future decisions. No RM-022 implementation, hosted preview or
  registry verification is claimed. File names, helper factoring and fixture
  layout remain builder choices.
