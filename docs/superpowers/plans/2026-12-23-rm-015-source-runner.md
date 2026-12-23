# RM-015: Source Runner Boundaries Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Python runner regressions with offline BATS coverage of the real focused wrapper and source runner, including independent detection of the replacement suite's omission.

**Architecture:** The two BATS suites share a disposable fixture that runs real runner scripts with recording shell stubs. The new suite checks the default inventory; the existing BATS support suite explicitly requests the new suite and catches its omission through ordinary source validation.

**Tech Stack:** Bash, pinned BATS and its existing helpers, GNU coreutils, Git, GNU Make.

**Spec:** [Approved RM-015 design](../specs/2026-12-23-rm-015-source-runner-design.md) at `9bcf7f1`.

## Global Constraints

- Keep Make, startup, the shared test environment, Ruff and its pin checks, remaining Python regressions, downstream Python tools, image tooling, and CI policy in place.
- Add no Python code or fixtures. Bash and existing CLI tools suffice. This change is scoped to RM-015.
- Preserve offline validation after setup and keep this checkout usable before the later setup switch.
- The fixture must never execute real Python, Ruff, unittest discovery, or nested BATS. Use a restricted `PATH` and independent external-command sentinels.
- Keep the Python coverage until the registered BATS replacement passes and both omission probes have been demonstrated and restored.
- Preserve the existing roadmap edits. Use Conventional Commits and verify the integrated commit on the actual default branch before marking RM-015 delivered.

## Review Focus

- The runner fixture must keep using the selected relative `dirname` after changing directories (isolated fixture probe in Task 1).
- A readable, unregistered `.bats` file with the same basename as a source suite must still be rejected (Task 1, invalid selections).
- Empty-but-present Make controls can still have special meaning to child tools; assert absence, not just an empty value (Task 1, Make isolation).
- A child that silences both output streams must not suppress the runner's external-denial diagnostic (Task 1, denial case).
- A repeated default suite is extra work even if membership is otherwise correct; preserve multiplicity in the comparison (Task 1, default inventory).

---

## File map

| Path | Responsibility |
| --- | --- |
| `tests/test_helper/source-runner.bash` | Shared disposable runner fixture, restricted tool path, stage/argument recording, and assertions. |
| `tests/test-bats-support.bats` | Add the independently executed focused-selection and exit-status scenario; keep existing cases. |
| `tests/test-source-runner-support.bats` | Default inventory and stage order, rejected selections, failure propagation, Make isolation, and external denials. |
| `tests/run-source-tests.sh` | Register the new suite and complete inherited Make cleanup. The real wrapper and denial script are used as written. |
| `tests/test_opencode_helpers.py`, `tests/test_validation_contracts.py` | Retire the runner-only module and remove only the replaced class and unused imports from the mixed module. |
| `CONTRIBUTING.md`, `docs/wiki/` | Update source coverage, historical references, audit findings, and verified roadmap delivery. |

## Execution prerequisites

- [ ] At execution time, use `using-git-worktrees` and the chosen execution skill. Verify the default branch from authoritative repository metadata, record the base commit, and preserve the existing unstaged roadmap changes. Include this plan in the project branch without staging the user's pending edits.
- [ ] Recheck that RM-015 is planned and next eligible with RM-014 integrated. Run `python3 tests/test_helper/test_environment.py check` and `bash scripts/ci/workflow-parser.sh check` using the existing caches. If necessary, repair dependencies through the existing setup separately, then run validation offline. Record any setup or baseline blocker.

### Task 1: Add the BATS replacement and prove its failure detection

**Files:** Create `tests/test_helper/source-runner.bash` and `tests/test-source-runner-support.bats`; modify `tests/test-bats-support.bats` and `tests/run-source-tests.sh`.

**Interfaces:** `source_runner_fixture` initializes `$runner_checkout`, `$runner_outside`, `$runner_events`, `$runner_bats_args`, and `$runner_fallback_log` under `$BATS_TEST_TMPDIR`. `run_source_runner RUNNER [ARG ...]` runs `run-bats.sh` or `run-source-tests.sh` from `$runner_outside`, returns the runner's status, and truncates the three logs for each call. Pass only fixture paths and explicit test controls into the clean environment: `FAIL_STAGE`, `EXTERNAL_COMMAND`, `CHECK_MAKE_ISOLATION`, and the six Make variables under test. Preserve their unset versus empty distinction. `assert_runner_events [STAGE ...]` and `assert_runner_bats_args [PATH ...]` compare exact traces.

- [ ] Build the shared fixture using `test_helper/common.bash` and the restricted-path pattern from `test-remote-update-support.bats`. Copy the two runners and `test_helper/deny-external.sh` from `$REPO_ROOT`. Use paths with spaces for the checkout, fake environment and scratch directory. Start the fixture with `env -i` and a `PATH` consisting solely of approved shell utilities, shell stubs and fail-and-record sentinels. Anchor relative utility paths before changing directories. The `python3` stub accepts only the copied entry point's environment `check` call and prints the fake environment path; the cached `venv/bin/python` stub accepts only the two Ruff invocations and unittest discovery. The `bats/bin/bats` stub logs the complete argument vector using NUL separators. Record command attempts before applying per-stage failure injection; use `42` for injected stage failures. The `docker`, `curl`, and `wget` sentinels record their names and fail without invoking host tools.
- [ ] In `test-bats-support.bats`, add `focused wrapper selects requested source suites in order`. Use `source_runner_fixture` and pass these three arguments in order: `test-source-runner-support.bats`, `tests/test-native-ci-support.bats`, and `"$runner_checkout/tests/test-bats-support.bats"`. Run `run-bats.sh`; assert status `0`, exactly `environment ruff-check ruff-format bats`, and exactly those three resolved absolute paths in request order. Repeat with `FAIL_STAGE=bats`, expect `42` and the same logs. Never conditionally skip an unregistered filename.
- [ ] In `test-source-runner-support.bats`, add the cases below. Use the existing BATS helper loader and capture stderr separately where diagnostics matter.

  | BATS case | Assertions |
  | --- | --- |
  | `default source run selects exactly the source suite inventory` | `run_source_runner run-source-tests.sh` exits `0`; the trace is exactly `environment ruff-check ruff-format unittest bats`. Expand `"$REPO_ROOT"/tests/test-*-support.bats` and map each basename to its absolute path under `$runner_checkout/tests/`. Compare sorted NUL-delimited vectors with `LC_ALL=C sort -z` and `cmp`, without deduplication. On mismatch, display the expected and actual paths so the missing or extra suite is identifiable. |
  | `invalid source selections stop before child tools run` | Create a readable `"$runner_outside/test-bats-support.bats"`. The wrapper rejects no arguments, `unknown.bats`, `tests/runtime/test-base-runtime.bats`, `--filter` and a value, a valid suite followed by `unknown.bats`, and the absolute outside file path. The source runner rejects bare `--bats` and `--bogus`. Every call exits `2` with usage or the offending-suite diagnostic, and leaves both stage and BATS argument logs empty. |
  | `source runner stops at the first failing stage` | Inject `42` at each of `environment ruff-check ruff-format unittest bats`. Require exact exit `42` and the trace ending at the injected stage; the BATS argument log is empty whenever BATS was not reached. |
  | `source runner strips inherited Make controls` | Set `CHECK_MAKE_ISOLATION=1` and pass values for `MAKEFLAGS`, `MFLAGS`, `MAKELEVEL`, `MAKEOVERRIDES`, `GNUMAKEFLAGS`, and `MAKEFILES`, including an empty-but-present `MFLAGS`. Have the stubs use presence checks (`[[ ! -v NAME ]]`) for all six and name any inherited variable in the failure. Require exit `0` and all default stages. |
  | `swallowed external calls still fail the source runner` | Run once per `docker`, `curl`, and `wget`. In the BATS stub invoke the named command with stdout and stderr discarded, swallow its failure, and exit `0`. Assert the fallback log is empty, showing its contents on failure. Require the outer exit `97`, stderr containing `unmocked external command: <command>`, and BATS reached. |

- [ ] Add `"$repo/tests/test-source-runner-support.bats"` to the explicit `files` array of `tests/run-source-tests.sh`. Run `bash tests/run-bats.sh tests/test-bats-support.bats tests/test-source-runner-support.bats` before changing Make cleanup. Require the Make case to fail on inherited `GNUMAKEFLAGS` or `MAKEFILES`; verify other cases pass. Keep both Python test classes.
- [ ] Extend the existing `unset` in `tests/run-source-tests.sh` to include `GNUMAKEFLAGS` and `MAKEFILES`. Rerun the same focused command and require all cases to pass. Run `bash -n tests/run-source-tests.sh`, `bash -n tests/test_helper/source-runner.bash`, and `git diff --check`.
- [ ] Probe only the new runner fixture in a disposable shell. Set absolute `REPO_ROOT` and `BATS_TEST_TMPDIR` paths and source `tests/test_helper/source-runner.bash` without launching either suite. From a directory distinct from `$runner_outside`, prepend a relative tool directory containing a shell `dirname` stub with hard-coded absolute paths to its scratch log and the real `dirname`. The stub logs its working directory and delegates to the real tool. Confirm `type -P dirname` selects the relative stub before calling `source_runner_fixture`. Call `run_source_runner run-source-tests.sh`; require exit `0`, the normal default stage trace, and a stub log entry from `$runner_outside`. This proves the selected executable survives the directory change. Keep the relative `PATH` confined to this probe; the normal focused command still runs both suites with the ordinary host `PATH`. Do not change the RM-014 fixture.
- [ ] Prepare an outer disposable checkout from tracked files plus explicit overlays of the pending Task 1 paths. Use the real configured offline environment for the outer commands; keep fixture stubs inside the child fixture. In that checkout remove only the `test-native-ci-support.bats` registration, leaving the file on disk. Run `bash tests/run-bats.sh tests/test-source-runner-support.bats`; require the default inventory case to fail because the native CI suite is missing from actual arguments. Restore the runner and require the same command to pass.
- [ ] In a fresh disposable outer checkout of the same pending changes, remove only the `test-source-runner-support.bats` registration. Run unfiltered `make test_source` offline. Require an overall failure attributed to `focused wrapper selects requested source suites in order` rejecting the unknown runner suite; the new suite itself must not have run. Restore the entry and require unfiltered `make test_source` to pass with both the focused wrapper and default inventory cases in its output.
- [ ] In another disposable copy, bypass the guard's `PATH` prepend and run the new suite through the focused wrapper. Require the denial scenario to fail, with the fallback sentinel recording the attempted command and no route to a host external executable. Restore the runner and rerun successfully. Record the mutation and restoration results; commit only the four Task 1 paths with `test: exercise source runner boundaries in BATS`.

### Task 2: Retire proven overlap and update source guidance

**Files:** Delete `tests/test_opencode_helpers.py`; modify `tests/test_validation_contracts.py`, `CONTRIBUTING.md`, and affected wiki pages.

**Interfaces:** Consume Task 1's focused passes and the two independent omission results. Keep Python unittest discovery and Ruff contracts intact.

- [ ] Check Task 1 evidence before deleting anything. Delete the runner-only `tests/test_opencode_helpers.py`. Remove `SourceRunnerTests` and its now-unused imports (`os`, `shutil`, `subprocess`, `tempfile`) from `tests/test_validation_contracts.py`. Keep its Ruff test class, YAML loader, and direct entry point.
- [ ] Update `CONTRIBUTING.md#source-testing` with the focused command for both affected suites and how the independent selection scenarios work. With `repo-wiki-superpowers` and `personal-repo-wiki`, inspect every `## Source map` under `docs/wiki/` for affected paths, including the deleted file and the changed Python module. Trace each match to actual page claims; update affected content, links and source maps. Use revision-specific sources for historical claims, and cite the new coverage from RM-019 without starting another project. Set every edited wiki page's `updated:` to the edit date. Preserve the owner's roadmap edits and keep RM-015's prior status at this stage.
- [ ] Run the full wiki audit (page structure, frontmatter, index/orphans, links, semantic contradictions and stale claims, committed and working-tree source drift, external evidence limits) plus the personal roadmap checks (IDs, enums, Basis and authority, prerequisites, Delivery and Closure). Report findings with page and line before fixing drift; fix and recheck. Keep the user's existing roadmap edits out of unrelated commits.
- [ ] Run `bash tests/run-bats.sh tests/test-bats-support.bats tests/test-source-runner-support.bats`, `make test_source` offline, and `git diff --check`. Require both BATS suites, all remaining Python regressions, and Ruff to pass. Commit retirement and guidance with `test: retire replaced Python runner coverage`; include only relevant staged changes. Obtain the required independent review of the complete project diff and reprobe any behavior changed during review.

### Task 3: Verify integration and close the roadmap record

**Files:** `docs/wiki/roadmap.md` and any affected wiki pages requiring audit fixes.

**Interfaces:** Consume reviewed implementation commits, exact probe results, and Task 2's audit evidence.

- [ ] Follow `finishing-a-development-branch` for authorized integration. Do not overwrite existing roadmap edits or implicitly include them in a commit. Verify the exact implementation commit on the actual default branch. Run the focused command and offline `make test_source` again from a clean checkout of that commit and record the results, distinguishing them from the earlier disposable omission probes.
- [ ] Only when the delivery gate is met, record RM-015's integrated commit, files, conditions, and checks in `Delivery` and set its status to `delivered`. Otherwise keep the prior status and record the specific gap. Distinguish local source validation from image validation, hosted CI, and publication. Refresh the program summary and recheck prerequisites using the live roadmap and source. Re-run the full composed wiki and roadmap audit after updating delivery and fix/recheck any drift. Commit the scoped record with `docs: record RM-015 delivery evidence` if delivered, or `docs: record RM-015 verification gaps` otherwise.
- [ ] Report the test and audit evidence, including findings by page and line, and name the next eligible BATS-first project with its qualification and one copyable `Roadmap ID = RM-…` line. If none qualifies, state the blocker. Stop at the handoff.
