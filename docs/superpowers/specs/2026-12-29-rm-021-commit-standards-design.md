# RM-021 — Commit standards and enforcement

2026-12-29 · Phase 1 of 6 · Proposed for owner review

## Purpose and scope

Give coding agents and human authors one rule for recording the impact of
each commit on consumers of the base and both OpenCode images. Give Git and
GitHub Actions one validator and actionable errors. RM-022 can use the
explicit declarations on validated pushes.

The owner chose push-scoped enforcement, immutable published history, a fixed
last exempt commit, and an intentional manual publication override. These
choices mean a successful run does **not** certify every ancestor of its tip.
No version calculation, aggregation, tags, image naming, registry changes,
release automation, maintenance work or Ubuntu migration belongs here.

## Approaches

1. **Selected: Bash with `git interpret-trailers --parse`.** Reuse installed
   tools and Git's parser. Check raw structure too: Git can normalize malformed
   input or silently drop a spaced breaking footer or a `Refs #123` footer.
2. **Standalone Bash grammar.** Full control over diagnostics, at the cost
   of maintaining a separate interpretation of Git trailers.
3. **Go validator.** Structured parsing would be easier to extend, but
   introduces compilation and toolchain handling on the commit path.

## What authors write

Keep [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).
Require `type[optional scope][optional !]: description` with a nonempty
type, nonempty scope when supplied, and a nonblank description. Use the
same syntax for real merges (for example `merge: integrate build fixes`).
Do not add a type allowlist, subject length limit or type-to-bump mapping.
An exclamation mark in the description is ordinary punctuation.

```text
docs: clarify image selection

Release-Bump: patch
```

```text
feat(image): add Ansible to the base image

Release-Bump: minor
Signed-off-by: Example Author <author@example.org>
```

```text
build(base)!: move the base image to Ubuntu 26.04

BREAKING CHANGE: consumers must support the new Ubuntu generation
Release-Bump: major
```

Every commit, including docs, tests, metadata, empty changes and merges,
needs exactly one explicit declaration. Choose `patch` for compatible fixes
or maintenance, `minor` for backward-compatible capabilities, `major` for
incompatibilities. An internal tooling `feat` can be `patch`. Never guess
from files, type, PR metadata or other commits. A breaking indicator requires
`major`; `major` does not require an indicator.

## Shared message contract

Proposed interface: `bash scripts/validate-commit-message.sh FILE [SHA]`.
Read the message without editing it. Exit zero only on success. The optional
SHA affects diagnostics alone. Both callers use this entry point.

1. Work on a private copy. Account for normal Git editor comments and
   trailing blank lines, using the same deterministic cleanup for both
   callers. Preserve indentation, boundaries and original key/value spelling.
   Validate the subject. Require a blank line before the body or footers.
2. Identify the final blank-line-separated trailer block in the original
   structure. Require actual header lines at column one; allow unrelated
   trailers and indented continuations of unrelated values. Reject prose,
   quotes, fenced examples or an indented declaration as substitutes for
   headers. A standalone final paragraph consisting solely of a literal
   `Release-Bump: patch` is a declaration; quote examples explicitly.
   Reject standalone declaration headers outside the block even if a valid
   one follows. Ordinary mentions in sentences and quoted examples are inert.
3. Identify headers from the original block **before** adapting it for Git.
   Conventional Commits rule 8 allows unrelated footers with either `: `
   or ` #` between a token and a nonempty value, in any order around the
   bump. In the private parsing copy only, keep `Refs: #123` as written
   and translate `Refs #123` to `Refs: #123`. Apply this to any valid
   unrelated token at column one, preserving the hash and following text.
   Leave embedded hashes and continuation text alone. Translate the exact
   `BREAKING CHANGE:` header to `BREAKING-CHANGE:` for Git only.
   Never apply the space-hash conversion to a bump candidate in any case
   or use it to manufacture a breaking indicator.

   Parse the isolated block with a neutral subject and blank separator
   using Git. Match parsed headers one-for-one in order against the expected
   transformed headers, including repeated unrelated tokens. Reject silent
   loss, folding of the bump, or config-dependent rewriting. Keep the raw
   headers authoritative for cardinality, syntax and breaking indicators.
   Isolate Git trailer configuration from user and repository overrides.
   Never use a successful parser exit alone as evidence of valid structure.
4. Count original candidate bump headers before interpreting values or
   reporting individual syntax errors. Include empty, wrong-case, malformed
   separator (`Release-Bump #patch`) and repeated keys; reject zero or multiple,
   including identical repeats. Require the exact case-sensitive
   `Release-Bump: ` prefix and a single lowercase `patch`, `minor` or `major`.
   Reject malformed separators and extra value text. Check `!` immediately
   before the subject colon. Scan all post-subject paragraphs for unquoted,
   column-one `BREAKING CHANGE:` or `BREAKING-CHANGE:` headers, including
   a breaking description separated from the final trailers by a blank line.
   Either spelling requires `major` regardless of trailer order. Ignore
   fenced examples, quoted lines and inline mentions. This conservative
   interpretation prevents a blank line from concealing a breaking change.
5. Report the reason and SHA when available. Show a complete corrected
   example, label it as an example, and explain the consumer choices.
   For a conflict, show `Release-Bump: major`; for duplicates, tell the
   author to replace all declarations with one. Never insert a default,
   echo untrusted message content as workflow commands, or edit the file.
   Distinguish unreadable input or parser failure from a policy rejection.

## Local integration

Use pre-commit's `default_install_hook_types: [pre-commit, commit-msg]`.
Keep the existing four checks on `pre-commit` via `default_stages` and
explicit stages where required by hook manifests. Add a local system hook
on `commit-msg` only, passing Git's message filename, with no changed-path
filter. Keep `^docs/` scoped to `source-tests`. Verify the actual stage
separation, including all-files runs and empty commits.

The existing `make install-dev-tools`, `pre-commit install --install-hooks`,
plain `pre-commit install` and `make pre-commit` use the same config.
Preserve the latter's autoupdate warning. Keep migration mode, existing
hooks, checkout-root checks, cleared Git selectors, `core.hooksPath` refusal,
staged isolation and startup failure propagation. No hook overwrites.

## Push range and publication

Last exempt commit **B**: `8decb626a8cf06bd7b9b1b84159ac0bc262ae687`.
Keep this full fixed SHA in one production location in the range driver.
On 2026-12-29 local `main` was B; live GitHub HEAD and `main` were
`bc17db7a2b6750ba7560abe6a0ad97a2ad67cc47`, its parent. Neither had a
declaration. All subsequent work, including design and plan commits, must
comply. Automatic checking starts with the workflow's installation; include
all governed commits in the first rollout push and check the range locally
beforehand. A push made before installation cannot be checked retroactively
by the next push's range.

In the image workflow's existing read-only `source` job, obtain full history
for pushes (`fetch-depth: 0`), preserving SHA checkout and disabled credential
persistence. Give the unconditional source checkout `id: checkout`. Keep
RM-020's exact `env -u SKIP pre-commit run --all-files` step and its existing
failure behavior. Add a separate required message step after it with this
exact condition:

```yaml
if: ${{ !cancelled() && github.event_name == 'push' && steps.checkout.outcome == 'success' }}
```

The explicit [status check function](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions#status-check-functions)
overrides GitHub's implicit `success()`. After checkout succeeds, the step
runs on a non-cancelled push even if setup, source tests or lint failed.
It needs only the checkout, Bash and Git, independent of source setup.
Cancellation stops validation; failed checkout fails `source` without
running the driver. Neither permits promotion. Never use `continue-on-error`
or clear a prior failure. Either check failing must fail `source`.

Pass event `before`, `after` and `created` through environment variables,
never shell source. Validate required inputs and history inside the driver;
missing data must fail the step, never cause it to skip. The Bash range
driver is also usable locally with the same two SHAs for ordinary pushes.

- Verify full commit IDs, checkout tip equal to `after`, complete non-shallow
  history and B reachable from `after`. Fail closed on missing inputs,
  unavailable commits, unexpected deletion, or history traversal/read errors.
  A genuine creation event with all-zero `before` has no previous history
  to subtract; require the event's creation flag for that exception.
- Enumerate `git rev-list AFTER ^BEFORE ^B`, omitting `^BEFORE` only on
  creation. This is reachability subtraction across **all** parents. A mixed
  rollout push skips B and its ancestors, checks the design onward, and
  includes newly reachable side commits and actual merge commits. An ordinary
  later push excludes all previously reachable commits, even rejected ones.
  Never truncate to the event commit list or inspect just the tip.
- Check enumeration status before consuming results. Extract each stored
  message from its commit object without patch, notes or log decoration,
  pass a temporary message file and full SHA to the shared validator, and
  clean up on exit. Report every invalid SHA and fail the step if any fail.
  A read error must never look like an empty successful range.

| Event | Message rule | Existing image behavior |
| --- | --- | --- |
| Push to `main` | Require all governed commits introduced by that push | Failure blocks promotion |
| Pull request to `main` | Skip; no synthetic merge validation | Read-only |
| Manual dispatch off `main` | Skip | Read-only |
| Manual dispatch on `main` | **Intentional override**, even for a rejected SHA | Trusted; may publish after existing gates |

Preserve independent native lanes. Trusted builds may stage untagged
content concurrently. Source failure fails aggregate `build` and prevents
`release` and tag promotion. Keep permissions, architecture checks, queue,
provenance and current-head safeguards. No new API lookup, approval input
or prior successful run required. Dispatch permissions remain GitHub's
existing permissions; this design adds no owner-only access control.

## Recovery

On local rejection, the tip stays unchanged. Edit the preserved message
and retry, for example with `git commit -e -F "$(git rev-parse --git-path COMMIT_EDITMSG)"`
after saving a copy if needed. For a rejected merge, complete the pending
merge with a compliant message. Before pushing, check the full proposed range.

After a rejected direct push, read the SHA and reason, assess the impact
and make a compliant follow-up commit documenting the issue and any needed
fix. Push normally. CI checks that new range. A rerun of the failed event
still checks the original range. No amend, rebase, force push or inferred
historical declaration. The old invalid message remains public; a later
successful push may publish its changes. If immediate publication is
necessary, deliberately dispatch on current `main` with the same limitation.
Record this gap for RM-022; no correction protocol in Phase 1.

## Verification and documentation

Demonstrate failures first with BATS, disposable repositories and real
installed hooks. Prefer Bash and existing command-line tools; no new
repository Python. Reuse existing suites. Register any new source suite in
`tests/run-source-tests.sh` and its selection tests.

- Extend `tests/test-validation-hooks-support.bats` beyond its current
  `source-tests` extraction. Preserve production defaults and both local
  hooks, copy the validator, omit network hooks and keep the small Makefile.
  Compare real commit outcomes against CI validation of the same messages
  (use bypassed commits for negatives). For each rejection compare HEAD
  before/after and the proposed message bytes at hook entry and exit.
- Cover the three values, internal `feat`, docs-only, empty changes, real
  merges, sign-offs, ordinary prose, editor comments, invalid subjects,
  missing/empty/unknown/miscased/duplicate/misplaced/folded declarations,
  missing separators, quotes and fences. Exercise each breaking form with
  lower bumps and `major`, before/after unrelated trailers, in a separate
  breaking paragraph, and as inert quoted or fenced text. Probe installed
  Git's raw spaced-key behavior and verify consistent policy despite it.
- Through both the installed hook and CI range driver, accept `Refs #123`
  before and after `Release-Bump: patch`, with and without `Signed-off-by`.
  Include `Refs: #123`, repeated unrelated footers with both separators,
  and a breaking footer with `major`. Verify the original message remains
  intact. Reject the same breaking case with `patch` or `minor`. Reject
  `Release-Bump #patch` alone and next to a valid bump, including a
  wrong-case variant. Check duplicate diagnostics before value errors.
- Test real disposable graphs using a fixture boundary substituted only
  in the test copy. Include valid batches, bypassed bad middle with valid
  tip, subsequent valid recovery, both merge parents, invalid merge itself,
  mixed rollout, creation, shallow/missing history and wrong checkout.
- Exercise a push with successful checkout, a bypassed invalid middle
  commit, a valid tip and a tracked file that fails the all-files step.
  Require evidence of **both** failures: the file diagnostic and a separate
  message-step failure naming the middle SHA. With successful trusted builds,
  `source` and aggregate `build` must fail and `release` must skip promotion.
  Also check that valid messages cannot erase a file failure. Use disposable
  Git and the workflow contract offline; distinguish those checks from
  hosted evidence of actual Actions scheduling and step outcomes.
- Extend `tests/test-container-startup-support.bats` to run both installed
  hooks and legacy hooks after two starts. Retain staged/unstaged, lint,
  checkout isolation and conflict tests. Extend `tests/test_helper/native-workflow.jq`
  and `tests/test-native-ci-support.bats` to require the unconditional
  checkout ID, full push history, exact range inputs and driver invocation,
  and exactly one message step after the unchanged all-files step. Allow
  only that step's exact condition as an exception to the current strict
  step rules. Mutate away the step, checkout ID, history or inputs; reject
  each change. Reject push-only conditions with implicit `success()`,
  explicit success dependencies, `always()`, missing checkout or event
  guards, and tolerated failures. Cover earlier success and failure,
  failed checkout, cancellation, PRs and both dispatch lanes.
  Retain all-files, dispatch, matrix, aggregate and release assertions.
- Run affected focused suites via `bash tests/run-bats.sh`, `make test_source`
  and the exact RM-020 all-files command. Document author rules in `AGENTS.md`;
  put examples, installation, diagnostics, retries, override consequences and
  range checks in `CONTRIBUTING.md`. Refresh affected wiki pages, dates,
  relative links, source maps and confidence gaps.

Keep RM-021 planned pending approved work. Record integration SHA, effective
boundary, local results, hosted push validation and publication-gate evidence,
and remaining gaps separately. Inspect actual integrated files and hosted
run evidence before marking delivered. Offline fixtures cannot prove hosted
enforcement. Do not manufacture a bad public push for testing. No branch
creation, pushes, publication or downstream edits without separate authority.
Obtain approval of this reviewed design, then separate approval of the
reviewed implementation plan. After verification identify RM-022 and stop.

## Wiki context used

- [Index](../../wiki/README.md), [repo map](../../wiki/repo-map.md) and
  [architecture](../../wiki/architecture.md): startup, checks and image lanes.
- [RM-021 brief](../../wiki/briefs/rm-021-commit-standards.md) and
  [roadmap](../../wiki/roadmap.md#versioned-devcontainer-releases): policy,
  RM-020 delivery, working agreement and Phase 1 finish criteria.
- [Testing](../../wiki/testing.md), [operations](../../wiki/operations.md)
  and [open questions](../../wiki/open-questions.md): fixture boundaries,
  publication controls and limits of historical evidence.

## Source-grounding notes

- **Confirmed from source:** `AGENTS.md`, `CONTRIBUTING.md`,
  `.devcontainer/devcontainer.json`, `Makefile` and `.pre-commit-config.yaml`
  establish installation and file checks. The BATS and jq files above
  exercise the current contracts; `tests/test-source-runner-support.bats`
  compares default selection with disk. `.github/workflows/image-build.yaml`,
  `scripts/ci/aggregate.sh` and `scripts/ci/release.sh` establish existing
  gates. Git 2.43.0 returned no trailers for a spaced breaking footer plus
  bump alone; with a sign-off it dropped the breaking footer. It retained
  identical duplicate bump lines. With `Refs #123` on either side of a
  lone bump it returned nothing; adding a sign-off after the bump when
  `Refs #123` came first lost only `Refs`. The parsing copy with `Refs: #123`
  retained the reference and bump. The brief's older tip snapshot is stale.
- **Inferred from source:** native pre-commit defaults should cover both
  install commands. Existing suites should suffice. The specific script
  names, parser isolation and test organization are design proposals;
  helper layout and temporary-file mechanics are left to the implementer.
- **Still uncertain:** actual installed-hook parity and hosted enforcement
  await implementation and verification. No RM-021 delivery is claimed.
