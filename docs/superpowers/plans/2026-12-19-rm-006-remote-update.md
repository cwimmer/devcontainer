# RM-006: Protect the Remote Update Sequence Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep direct upgrades pin-only and prove the remote driver validates unchanged pins and stops at the first failure.

**Architecture:** Run the real remote script in a disposable checkout against recording Make and Git stubs. Extend the existing real-Make routing cases with fixture-local guards and retain native Updatecli checks for actual pin edits.

**Tech Stack:** BATS, Bash, GNU Make, GNU CLI tools, existing Updatecli fixtures.

**Spec:** [Approved RM-006 design](../specs/2026-12-19-rm-006-remote-update-design.md)

## Global Constraints

- Leave the Make recipes, remote driver, and image behavior unchanged.
- No live update, image build, or publication is needed.
- Use BATS, Bash, and existing CLI tools; add no Python code or fixtures, and preserve downstream Python tooling. Amend the existing Python selection list and delete only the replaced class.
- Keep fixture operations offline and isolated. The checkout must remain usable without any later roadmap work.
- Demonstrate surviving coverage before removal. Follow `AGENTS.md` and use Conventional Commits.

## Review Focus

- A zero-output `git diff HEAD` still requires `make test_all`; prove the test rejects a missing final call (Task 2).
- An argument containing spaces can imitate several arguments in a flattened log; prove collapsed `git add` arguments fail the trace comparison (Task 2).
- Launching from outside a path with spaces can leave commands in the wrong directory; compare the root in every record (Task 2).
- An ignored forbidden call can leave a successful upgrade green or preserve the expected failure of a broken upgrade; prove the guard catches both (Task 1).
- The recorder must not use a host tool or Git state when launched from the sibling directory; exercise the launcher with a poisoned inherited `PATH` entry and Git selector (Task 2).

## File map

| Paths | Responsibility |
| --- | --- |
| `tests/test-opencode-support.bats` | Existing aggregate and individual routing cases; shared fixture guard setup local to the suite. |
| `tests/test-remote-update-support.bats` | Disposable checkout, exact call trace, success and failure scenarios. |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Matching selection lists; remove only `RemoteUpdateTests` after proof. |
| `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`, `docs/wiki/operations.md`, `docs/wiki/roadmap.md` | Focused command, coverage references, source maps, and verified delivery or gaps. Inspect all wiki source maps and edit only affected claims. |

## Before implementation

- [ ] After plan approval, check the branch and index. Commit just this plan by path as `docs: plan RM-006 remote update coverage`; the approved spec is already committed at `ae035fe`.
- [ ] Use the selected execution skill and `using-git-worktrees` for isolation. Confirm the approved spec and plan are present in the implementation worktree; run `make test_source` there and record the baseline. Diagnose any baseline failure before proceeding.

### Task 1: Enforce pin-only Make routing

**Files:** Modify `tests/test-opencode-support.bats`. Consume existing `tests/test_helper/{aggregate-updatecli,github-latest-updatecli,final-individual-updatecli,terraform-updatecli,opencode-updatecli,opencode2-updatecli}.bash`.

**Interfaces:** Add suite-local `install_upgrade_guards CHECKOUT` (exports `UPGRADE_FORBIDDEN_LOG`; returns nonzero on fixture setup failure). Keep real Make and the fixture's Updatecli on `PATH`. Use an empty, fresh log outside the checkout for each invocation.

- [ ] In the existing aggregate success and first/middle/final failure cases and the existing direct-routing success and Updatecli failure cases (GitHub Latest, final individual, Terraform, OpenCode v1 and v2), call `install_upgrade_guards "$checkout"` before each `run make`. Assert `test ! -s "$UPGRADE_FORBIDDEN_LOG"` after the existing result and routing assertions and, in the two direct cases that have them, before the dry-run commands. Keep the existing status and `Error 29` checks, exact Updatecli assertions, and aggregate order and retained edits. Refresh the aggregate snapshot after adding guard files so the exact-tree comparison includes them. Reuse the current cases; add no routing matrix.
- [ ] Implement `install_upgrade_guards CHECKOUT` with fixture-local executable guards for `pre-commit`, `git`, `python3`, and `docker`, plus `tests/run-source-tests.sh` in the fixture. Each records its command and arguments in `UPGRADE_FORBIDDEN_LOG`, then exits `97` without forwarding. Put fixture tools ahead of host tools and fail setup if a guard cannot be installed. The setup target calls `python3`; the source target calls the fixture script; `test_all` first calls `pre-commit`; image work calls Docker. Keep these guards confined to the stubbed routing cases and leave native-manifest cases unchanged.
- [ ] Run the failed-upgrade probe in a disposable source copy. In `upgrade-tflint`, wrap the existing Updatecli command so its failure branch saves the original status, attempts `git add -- Dockerfile` through the guard, ignores the guard's status, and exits with the saved status. In the aggregate `upgrade` loop, apply the same failure-branch change around the recursive Make call. Run provisioned BATS with `--no-tempdir-cleanup --filter 'GitHub Latest batch Make propagates CLI failures|aggregate Make upgrade stops'`. Require the original Make failure checks, `Error 29` diagnostics, and route/edit assertions to pass, then require both cases to fail at the new empty-log assertion. Inspect the retained logs for `git add -- Dockerfile`. Restore the Makefile copy and require both filtered cases to pass.
- [ ] With both individual dry-run blocks still present, run the successful-upgrade probe in a separate disposable source copy. Append ignored-failure recipe calls after Updatecli to `upgrade-tflint` (GitHub Latest) and `upgrade-golang` (final individual): `pre-commit autoupdate`, `git add -- Dockerfile`, recursive Make calls to `setup_tests`, `test_source`, and `test_all`, and `docker build .`. Run provisioned BATS with `--no-tempdir-cleanup --filter 'GitHub Latest batch Make uses exact direct CLI arguments|final individual Make uses exact direct CLI arguments'`. Require Make success and the original Updatecli route assertions to pass in both groups, then require failure at the executed empty-log check before either dry run. Verify each forbidden call via its guard record, including `pre-commit run --all-files` from `test_all`. Restore the Makefile copy and require both filtered cases to pass.
- [ ] For both probes, resolve `environment=$(python3 tests/test_helper/test_environment.py check)` in the worktree and use `"$environment/bats/bin/bats"` with `DEVCONTAINER_BATS_LIB_PATH="$environment"`. Run only the named guarded cases against the mutated copies. Check that fixture recorders intercept Git, Docker, and pre-commit before running either probe; the probes must never invoke live staging, builds, or hook refresh. Keep both mutations out of the committed tree.
- [ ] Keep the aggregate dry-run test for its distinct no-execution contract. Remove a denial assertion from the GitHub Latest or final individual dry-run block only when the corresponding executed case has demonstrated equivalent protection for it. Retain any assertion whose independent protection has not been demonstrated. Keep native pin edits, backup preservation, and stop-on-first-failure coverage.
- [ ] Run `bash tests/run-bats.sh tests/test-opencode-support.bats` with the original Makefile; require exit `0`. Run `git diff --check` and commit as `test: enforce pin-only Make upgrade routing`.

### Task 2: Prove and adopt remote-driver coverage

**Files:** Create `tests/test-remote-update-support.bats`; modify `tests/run-source-tests.sh`, `tests/test_validation_contracts.py`, `CONTRIBUTING.md`, and affected wiki pages from the file map.

**Interfaces:** `bash tests/run-bats.sh tests/test-remote-update-support.bats` selects the suite. Inside it, `run_remote_driver [FAIL_STAGE]` runs from the sibling launch directory under a cleared environment, returning the driver's status. `FAIL_STAGE` is empty for success or a `command:first-argument` key. The log stores NUL-delimited `command`, `cwd`, `argc`, and each argument in order for every call.

- [ ] Add `"remote-update"` to `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. With `environment=$(python3 tests/test_helper/test_environment.py check)`, run `PYTHONPATH=tests "$environment/venv/bin/python" -m unittest test_validation_contracts.SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`; expect a missing-filename failure. Add `"$repo/tests/test-remote-update-support.bats"` to the runner array and rerun the selection test; require success.
- [ ] Write `remote update validates unchanged pins from the checkout root` and `remote update returns the first failing stage status`. Use the shared BATS loader. Build the expected records from the following literal vectors, with the spaced checkout root and exact argument count in each record. Assert `0` and `cmp` of the full trace for success; loop over these seven stages in sequence, asserting exit `23` and `cmp` of the exact prefix including the injected call. Reset the log before each run and label failures by stage.

  ```text
  make pre-commit
  make upgrade
  git add -- Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 .pre-commit-config.yaml
  git status --short
  git diff HEAD
  make setup_tests
  make test_all
  ```

- [ ] Implement the suite fixture and `run_remote_driver [FAIL_STAGE]`. Copy the driver verbatim to `$BATS_TEST_TMPDIR/remote checkout/scripts/`; launch its absolute path from `$BATS_TEST_TMPDIR/outside/`. Resolve and anchor `env`, Bash, and `dirname` before changing directories. Use `env -i` and a tool path containing only the fixture Make and Git recorders and the Bash and `dirname` executables needed by the real script. Give the fixture its own `HOME` and log outside the checkout. The recorder writes the NUL fields before checking `FAIL_STAGE`, returns `23` on a match, and otherwise returns `0` without output or edits.
- [ ] With `RemoteUpdateTests` still present, pass both cases via `bash tests/run-bats.sh tests/test-remote-update-support.bats`. Verify isolation using a fresh host `PATH` entry containing marker executables named `make` and `git`, plus `GIT_INDEX_FILE` pointing at a disposable sentinel. Run the suite with provisioned BATS and `DEVCONTAINER_BATS_LIB_PATH="$environment"`; require both cases to pass, no host markers, and unchanged sentinel bytes.
- [ ] In a disposable source copy, change `git diff HEAD` to `diff=$(git diff HEAD)` and replace the final `make test_all` with `if [[ -n "$diff" ]]; then make test_all; fi`. Run the new suite and require the unchanged-pin case to reject the trace with exactly the first six calls present and the seventh missing. Restore the copy and separately quote the four staging filenames as one argument; require the unchanged-pin case to reject that vector. Rerun the unmodified suite successfully before deleting `RemoteUpdateTests`. Record the observed results without committing any mutation.
- [ ] Remove just `RemoteUpdateTests`. Add the focused command and coverage boundary to `CONTRIBUTING.md`. Grep every wiki `## Source map` for changed or removed paths; in particular, move live remote-driver test references in `testing.md` and `repo-map.md` from Python to BATS, update the source suite count, and ground relevant operations and architecture claims. Preserve historical records and the prior roadmap status; set `updated:` to the edit date on each changed wiki page.
- [ ] Run `bash tests/run-bats.sh tests/test-opencode-support.bats tests/test-remote-update-support.bats`, `make test_source`, and `git diff --check`; require all to exit `0`. Commit the suite, both registrations, retirement, and guide/wiki updates together as `test: exercise the remote update sequence in BATS`. A stubbed `test_all` is invocation evidence only.

## Review, integration, and delivery

- [ ] Complete the normal Superpowers whole-branch review and resolve relevant findings. Use `finishing-a-development-branch` and obtain integration approval before merging. Confirm GitHub's actual default branch independently of the checkout (`git ls-remote --symref origin HEAD` or the GitHub repository API).
- [ ] Inspect the integrated commit and files on the actual default branch; rerun both focused suites through `bash tests/run-bats.sh` and `make test_source` there. Record the exact commit, covered files, mutation and isolation results, test commands, and outcomes. Separate local evidence from CI and publication; no image validation is claimed.
- [ ] Mark RM-006 delivered only after default-branch verification; otherwise retain `planned` and record the gap. Refresh the BATS-first readiness summary. Apply the full `repo-wiki-superpowers` audit and `personal-repo-wiki` roadmap checks, plus `llm-wiki` if available. Check contradictions and stale claims against sources, links and anchors, orphans and index completeness, frontmatter and required sections, committed history and working-tree drift, and all roadmap IDs, fields, authority and delivery records. Report findings with page and line references before fixes, date changed pages, and recheck. Commit verified delivery evidence and audit fixes by path.
- [ ] Report the next eligible project's title and rationale followed by `Roadmap ID = RM-…`, or report the blocker. Do not design, plan, or start that project.
