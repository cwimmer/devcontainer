# Bash Version Updater Retirement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Delete the unused Bash updater and its exclusive support code without
changing the completed Make/Updatecli upgrade flow.

**Architecture:** Remove the implementation and obsolete interface tests together;
decouple retained native fixtures from production-script copies. Preserve
self-contained fallback sentinels and existing native/aggregate behavior checks,
then update current instructions and source maps in the same bounded change.

**Tech Stack:** GNU Make, native Updatecli, BATS/Bash, existing source gate and hooks.

**Spec:** [Retire the Bash Version Updater](../specs/2026-12-19-retire-bash-updater-design.md),
explicitly approved by the owner in conversation on 2026-12-19. That approval
supersedes the document's original draft label; it does not mean implementation.

**Status:** Implemented and independently reviewed with no findings.
Focused/full gates and all six hooks passed; not merged or pushed.
Execution remains inline with one independent final whole-branch review.

## Global Constraints

- Preserve the Makefile, all eighteen manifests, installed tools and owner pins.
- Preserve aggregate target order, sequential execution under `make -j`,
  first-failure exit, and retention of earlier successful edits.
- Preserve each native selection policy, endpoint, transformer and destination.
  Do not restore the retired Bash OpenCode v2 npm policy or other legacy behavior.
- Preserve native preview/apply/repeat, transport/source error, missing destination,
  dirty-file, whitespace, no-backup and CLI-failure regression coverage.
- Preserve installation, generated-defaults, image orchestration, runtime-verifier,
  workflow, devcontainer and remote-driver checks unrelated to the retired script.
- Use BATS/Bash and existing tools. Add no Python, wrapper, selector, report parser,
  provisioning mechanism or new dependency.
- Remove the standalone Bash interface without a compatibility shim or replacement.
- Keep backup ignore patterns, owner backups, historical records and unrelated
  staged/unstaged work. Keep negative fallback sentinels self-contained.
- No live release discovery, real-pin updates, image operations, remote workflows,
  publication, merge or push is authorized by this implementation plan.

## Review Focus

- Missing implementation: retained native fixtures must work with no production
  updater; demonstrate their current copy failure and post-cleanup success.
- Missing/failing CLI: fallback sentinels must still detect accidental Bash routing,
  without depending on a copy of the retired implementation.
- Partial success and dirty trees: native and aggregate checks must still protect
  backups, unrelated bytes, earlier edits and fail-fast ordering under `-j8`.
- Interspersed tests: deleting obsolete updater cases must not remove installation,
  runtime, workflow, image, listener-cleanup or native-policy assertions.
- Documentation and backups: current examples/maps must not advertise deleted
  interfaces, while historical references and all three backup ignores remain.

## Task 1: Retire the implementation, decouple fixtures and update instructions

**Files:**
- Delete: `scripts/update-versions.sh`, `tests/test_helper/updater.bash`,
  `tests/test_helper/updater-curl.bash`.
- Modify: `tests/test-opencode-support.bats`, `tests/test-bats-support.bats`,
  `tests/test-gh-support.bats` — remove only direct Bash-interface cases and
  obsolete suite loads/setup.
- Modify: `tests/test_helper/terraform-updatecli.bash`,
  `tests/test_helper/opencode-updatecli.bash`,
  `tests/test_helper/opencode2-updatecli.bash`,
  `tests/test_helper/github-latest-updatecli.bash` — remove production-script copies.
- Modify: `CONTRIBUTING.md`, `.github/prompts/update-devcontainer.prompt.md`,
  `.opencode/commands/update-devcontainer.md`, `.gitignore`.
- Modify: `docs/wiki/architecture.md`, `docs/wiki/operations.md`,
  `docs/wiki/repo-map.md`, `docs/wiki/testing.md`.
- Update execution status and measured results in this plan only after verification.

**Interfaces:**
- Consumes: existing individual Make targets and aggregate `make upgrade`;
  existing `setup_*_make`/native fixture helpers and their assertion contracts.
- Produces: the same Make/Updatecli interfaces, with no standalone Bash entry point
  or fixture-copy dependency. Helper signatures stay unchanged. The GitHub helper
  retains its generated fallback-marker script and exit `97`; the aggregate helper
  continues to consume `setup_github_latest_make terraform` unchanged.

- [x] **Step 1: Establish baseline and protect existing work.** Use an isolated
  named-branch worktree from the then-current local integration HEAD, not an old
  remote base. Read the approved spec, record BASE, inspect fresh callers and run
  `bash tests/run-source-tests.sh` (900000 ms); require exit zero before editing.
  Record baseline BATS test names and backup checksums/absence in the execution
  ledger. Do not stage or modify unrelated RM-004 documents or other owner work.

- [x] **Step 2: Demonstrate RED without touching the owner script.** Archive BASE
  into a new disposable directory under `/tmp/opencode`, move only that copy's
  `scripts/update-versions.sh` aside, and run the existing focused suite:

  ```sh
  bash tests/run-source-tests.sh --bats tests/test-bats-support.bats tests/test-gh-support.bats tests/test-opencode-support.bats
  ```

  Run from the disposable directory with 900000 ms timeout; retain the log.
  Expected: nonzero and missing-copy diagnostics naming the absent production
  script in setup, including retained native cases. This is the regression probe:
  reuse real existing behavior tests rather than add a permanent deletion-only
  test or a test that exercises the retired interface. Leave the execution
  worktree's script intact until Step 3.

- [x] **Step 3: Remove exclusive support and decouple retained fixtures.** Delete
  the three files listed for deletion. In the three BATS suites remove the updater
  load and `setup_updater`; delete an empty `setup()` rather than leave a no-op.
  Remove the direct check-only case in each bats/gh suite. In the OpenCode suite
  remove exactly cases directly invoking the old script, not broad line ranges.
  The baseline contains 23 such cases: three release-response validation cases;
  five new-tool discovery/explicit/backup cases; the Node check-only case; and
  fourteen OpenCode/legacy-aggregate/argument cases. Re-inventory if BASE changed.

  Preserve every other test name and assertion body. Retain the installation and
  runtime checks interspersed between those groups. Change only the obsolete
  `setup_updater` comment in the native v1 listener-reaping case; keep its socat
  and process-lifecycle assertions.

  Remove the four `cp "$REPO_ROOT/scripts/update-versions.sh" ...` operations.
  Drop `scripts/` directory creation in the Terraform/v1/v2 helpers where now
  unused; retain it in the GitHub helper because its sentinel still writes there.
  Preserve installed CLI resolution before HOME isolation, response fixtures,
  snapshots, PATH setup, failure statuses and helper signatures. Do not edit the
  aggregate helper, Makefile, manifests or surviving native matrix values.

- [x] **Step 4: Update current instructions atomically with retirement.** Follow
  the spec's per-file documentation boundary. Remove standalone examples,
  discovery/validation/backup prose and source-map entries for deleted files.
  Keep native `pipeline diff` previews. Update both command prompts to describe
  sequential fail-fast individual-target iteration without weakening remote
  validation. Update the new-tool checklist to include the manifest, individual
  Make route and aggregate list alongside pins/install/defaults/docs/tests.
  Update the four named wiki pages' affected descriptions and source maps; retain
  correct metadata and do not rewrite historical records or the separate roadmap.
  Change only `.gitignore`'s updater comment, retaining all three backup patterns.

- [x] **Step 5: Verify GREEN and preserve coverage.** From the execution worktree,
  where the production script is now absent, rerun the exact focused command in
  Step 2 with 900000 ms timeout; require exit zero. Compare test-name inventories:
  only the identified exclusive Bash-interface cases may disappear.
  Check the real retained assertions include:
  - exact CLI flags and fatal command/missing-executable failures;
  - native preview/apply/repeat, source/transport/destination failures, dirty bytes,
    whitespace, backup-present/absent and selection-policy matrices;
  - all three `aggregate Make upgrade ...` cases: exact eighteen-call order,
    normal/`-j8` execution, status `29` at terraform/gh/opencode2, prefix-only calls,
    retained earlier edits, unchanged backups, dry-run nonexecution and no fallback;
  - `native v1 fixture listener is reaped after a failing child operation`,
    Updatecli/Runner.Server installation/runtime contracts and all remaining
    image/workflow/verifier cases.

- [x] **Step 6: Run complete gates and retirement audit.** Run
  `bash tests/run-source-tests.sh`, `pre-commit run --all-files` (both 900000 ms),
  and `git diff --check`; require exit zero. Inspect tracked references using
  `git grep` for `update-versions.sh`, `test_helper/updater`, `updater-curl`,
  `setup_updater`, `snapshot_updater`, `assert_updater_unchanged` and `UPDATER_`.
  Expected: no live copies, imports, calls or current invocation instructions;
  classify intentional sentinel/negative-assertion and historical matches rather
  than requiring zero textual matches. Inspect affected document links.
  Compare protected source paths with BASE and verify owner backups and ignore
  patterns are unchanged. No test edits to unrelated Python suites are needed.

- [x] **Step 7: Commit the bounded cleanup.** Record the RED/GREEN commands,
  logs, removed case names and actual final counts in this plan and the ledger.
  At the inspected baseline, retiring 23 OpenCode plus one bats and one gh case
  predicts 113 full BATS scenarios instead of 138; this is an explanation, not a
  quota. Concurrent legitimate tests may change totals. Retain all unrelated
  Python checks rather than migrate them as part of this task.
  Stage only the explicit deletion/modification paths and this plan; commit with
  `refactor(upgrade): retire the unused Bash version updater`.

### Measured task outcomes

- Execution base: `e76ff27` (including the separately committed RM-004 planning
  documents). No RM-004 implementation or documentation was changed here.
- Baseline: `bash tests/run-source-tests.sh` passed 96 Python tests and 138 BATS
  scenarios. The missing-script disposable archive failed the focused command
  with copy/setup errors, including retained native cases (RED).
- GREEN: the exact focused command in Step 2 passed 105 BATS scenarios with the
  implementation absent. The full source gate passed 96 Python tests and 113 BATS
  scenarios. All six `pre-commit run --all-files` hooks passed.
- All retained BATS bodies were compared with BASE and match byte-for-byte apart
  from the approved listener comment. Exactly 25 direct Bash-interface cases
  disappeared, with no added/renamed cases.
- Current-reference audit found only the generated fallback sentinel and the
  aggregate dry-run negative assertion. Historical documents remain unchanged.
- Makefile, manifests, Dockerfiles, runtime checks, remote driver, source runners,
  provisioning, Python suites, installed CLI identity and owner backup states
  match BASE; `.gitignore` changes only its legacy-backup comment.
- Evidence: this plan's ignored execution ledger retains `baseline.log`,
  `red.log`, `green-focused.log`, `green-full.log`, `hooks.log`, retained-body
  comparisons, backup/CLI identities and the classified reference inventory.
  No live release APIs, real-pin upgrades or image/remote operations were run.

Removed cases (`tests/test-opencode-support.bats` except the first two):

1. `upgrade check for bats succeeds` (`tests/test-bats-support.bats`)
2. `upgrade check for gh succeeds` (`tests/test-gh-support.bats`)
3. `--all aggregates an OpenCode v2 failure while other lanes update`
4. `--all check-only preserves Dockerfiles and existing backup sentinels`
5. `--all checks every required Dockerfile before making requests`
6. `--all updates every base tool and both OpenCode variants exactly`
7. `OpenCode check-only preserves files and backup state for discovery and explicit versions`
8. `OpenCode discovery independently selects stable numeric majors`
9. `OpenCode discovery sorts arbitrarily large numeric components exactly`
10. `OpenCode failures preserve all files and backups in normal and check-only modes`
11. `OpenCode rejects invalid and wrong-major explicit versions without writes`
12. `OpenCode unchanged and no-backup operations preserve backup state for both variants`
13. `OpenCode v1 update changes only Dockerfile.OpenCode and records its original`
14. `OpenCode v2 update changes only Dockerfile.OpenCode2 and records its original`
15. `aggregate new-tool discovery failure preserves the failed pin`
16. `missing and empty OpenCode version arguments are rejected with a diagnostic`
17. `new base tools discover and explicitly update only their own pin`
18. `new base tools preserve files for invalid discovery and nonmutating operations`
19. `new release discovery rejects NUL bytes in transport response`
20. `new release discovery rejects multiple JSON values`
21. `new release tags reject a trailing newline without touching files`
22. `new tool backup and discovery failure modes preserve existing semantics`
23. `new tools preserve both backup states across failures and check-only modes`
24. `single-tool checks require only the mapped Dockerfile`
25. `upgrade check for nodejs succeeds`

## Final Review and Handoff

- [x] Obtain one independent whole-branch review against the approved spec, BASE,
  Review Focus and execution ledger. Review the retained coverage and classified
  references deliberately. No implementer subagents or per-task review rounds.
- [x] Fix any Critical/Important findings inline, reproducing each failure before
  its fix and rerunning complete gates. Record Minor findings and any scope rulings;
  do not silently expand the cleanup or discard execution evidence.
- [x] Record final review/verification outcomes and commit intended documentation
  updates with a Conventional Commit. Report branch, commits, checks, actual counts,
  verification limits and retained evidence. Wait for integration/cleanup authority;
  do not merge, push, archive or remove the worktree automatically.

### Final review outcome

- Independent review of `6767d0a` found no Critical, Important or Minor issues.
  No fix pass was needed. The reviewer independently reran the offline source
  gate: 96 Python tests and 113 BATS scenarios passed; whitespace checks passed.
- Review limitations accepted under the approved scope: no compatibility check
  for private standalone-script consumers (owner confirmed none need preservation);
  no preservation of retired Bash-only policies; no live upstream, image or remote
  execution; no unrelated RM-004 modernization. An undisclosed private caller or
  legacy-policy dependency could break; live compatibility remains unverified;
  RM-004 work is not delivered by this cleanup.
- Implementation remains on `feat/retire-bash-updater`, not merged or pushed.
  Execution evidence and caches remain in its worktree pending owner disposition.
