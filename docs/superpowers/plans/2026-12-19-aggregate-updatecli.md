# Aggregate Updatecli Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `make upgrade` iterate all eighteen individual upgrade targets,
sequentially, stopping immediately with an error on the first failure.

**Architecture:** Use the approved explicit `UPGRADE_TARGETS` list in Makefile
order and a shell loop invoking `$(MAKE) "$$target" || exit $$?`. Each existing
individual target remains the authority for its Updatecli selection policy.

**Tech Stack:** GNU Make, POSIX shell, BATS/Bash, existing Updatecli manifests.

**Spec:** The complete Makefile change shown in the conversation and explicitly
approved by the owner; no separate design document is needed for that shown change.

**Status:** Implemented, verified and independently reviewed with no findings.
Not merged or pushed; integration awaits the owner's choice.

## Global Constraints

- Iterate, in order: terraform, golang, kubectl, tflint, trivy, terraform-docs,
  doctl, gh, bats, helm, kind, kubectx, updatecli, runner-server, asdf, nodejs,
  opencode, opencode2, each with the `upgrade-` prefix.
- Sequential even under `make -j`; no parallel prerequisites or multi-goal submake.
- First failure returns nonzero immediately; earlier edits remain, without rollback.
- Adopt existing individual policies, including GitHub Latest stable 2.x for
  OpenCode v2. Do not edit manifests or individual recipes.
- No new backups, validation, builds, staging, commits or pushes from upgrades.
- Preserve Bash updater, its standalone interfaces and corresponding tests.
- Tests use disposable fixtures and stubs: no live owner-pin upgrades or image builds.
- Add no Python. Keep owner pins, existing backups and unrelated files unchanged.
- Preserve inline execution with one independent final whole-branch review;
  do not merge or push without authorization.

## Review Focus

- Success: all eighteen exact CLI calls occur once in the approved order.
- Early, middle and final failure: nonzero result, no calls after the failed one.
- Parallel invocation: `make -j8 upgrade` never overlaps individual CLI calls.
- Dry run: recursive Make prints all individual routes without executing the stub.
- Partial success: earlier fixture edits survive failure; backups and unrelated
  bytes remain untouched, without invoking the Bash fallback or validation.

## Task 1: Replace aggregate routing and document the contract

**Files:**
- Modify: `Makefile` — approved list and fail-fast recursive loop.
- Modify: `tests/test-opencode-support.bats` — replace obsolete Bash aggregate
  routing assertions; retain tests invoking the standalone Bash updater.
- Remove obsolete test only: `tests/test_validation_contracts.py` —
  `test_upgrade_targets_remain_pin_only` requires Bash routing; its validation
  exclusions are covered by the new BATS aggregate dry-run contract.
- Create: `tests/test_helper/aggregate-updatecli.bash` — disposable checkout,
  append-only CLI argument log, overlap guard and optional failure injection.
- Modify: `CONTRIBUTING.md`, `docs/wiki/operations.md`,
  `docs/wiki/architecture.md` — aggregate behavior and stale routing descriptions.

**Interfaces:** `make upgrade` consumes the existing eighteen individual targets;
its observable result is ordered pin-only execution and nonzero first failure.
The Bash fixture exposes setup and assertion helpers only to the BATS suite.

- [x] **Step 1: Write failing BATS contracts.** Assert the literal eighteen-route
  order and exact existing CLI flags, both normal and `-j8` success; inject status
  29 at terraform, gh and opencode2, asserting only the corresponding prefix ran.
  Use an atomic directory guard to detect overlapping stub calls. Check dry-run
  output and zero stub calls. Let successful stubs edit only fixture pins and
  compare the resulting tree on failure, with backups present and absent.
  A Bash fallback sentinel must remain absent throughout.
- [x] **Step 2: Run RED.** Run
  `bash tests/run-source-tests.sh --bats tests/test-opencode-support.bats`.
  Confirm new aggregate contracts fail because the current route invokes Bash.
- [x] **Step 3: Implement.** Apply exactly the approved Makefile list and loop;
  update aggregate documentation to state sequential fail-fast behavior, retained
  earlier edits, no backups, and the inherited individual selection policies.
  Describe standalone Bash behavior separately, without implying retirement.
- [x] **Step 4: Verify GREEN.** Rerun the focused command, then
  `bash tests/run-source-tests.sh` and `pre-commit run --all-files`, using
  900000 ms timeouts. Require exit zero. Check `git diff --check` and confirm
  pins, backups, manifests and the standalone Bash updater are unchanged.
- [x] **Step 5: Review and commit.** Obtain one independent whole-branch review;
  fix findings test-first and rerun affected gates. Record measured results here.
  Commit only intended paths with
  `feat(upgrade): run individual Updatecli targets sequentially`.
  Report the branch and verification evidence without merging or pushing.

## Measured outcomes

- Baseline: 97 Python tests and 136 BATS scenarios passed.
- RED: four new/updated aggregate routing contracts failed against Bash routing.
- GREEN: 119 focused BATS scenarios; 96 Python tests and 138 full BATS scenarios;
  all six configured pre-commit hooks passed.
- Mutation checks caught removal of the explicit exit and replacement of the
  loop with parallel prerequisites.
- Removed one obsolete Python aggregate test rather than add Python; standalone
  Bash tests remain. No owner pins, backups, manifests or Bash updater changed.
- Independent whole-branch review of `e5e6744` found no Critical, Important or
  Minor issues and independently passed 96 Python tests and 138 BATS scenarios.
  The final inline source gate also passed those counts.
- Live upstream discovery, real-pin upgrades and image builds were not exercised.
  Current upstream availability and runtime behavior remain unverified.
- Implementation committed as `e5e6744` on `feat/aggregate-updatecli`; not merged
  or pushed. Ignored execution evidence and caches are retained in the worktree.
