# Docs-only source hook exception Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Skip the local source-tests hook for docs-only commits using pre-commit filename exclusion.

**Architecture:** Remove always-run and exclude `docs/` paths from the existing local hook. Exercise real pre-commit in the existing disposable Git fixture and document the resulting deletion-only limitation.

**Tech Stack:** pre-commit, Git, Make, Bash, BATS.

**Spec:** `docs/superpowers/specs/2026-12-21-docs-only-source-hook-design.md`

## Global Constraints

- Keep all other hooks and CI configuration unchanged.
- Use BATS; do not add repository-authored Python.
- Full source validation remains available explicitly and runs in CI.
- Follow Conventional Commits; do not overwrite unrelated user files.

## Review Focus

- A nested docs-only addition skips the hook; add an actual Git commit test.
- A mixed docs and configuration commit still runs it; add an actual Git commit test.
- A non-doc deletion-only commit skips the hook; update the existing deletion test to capture the accepted tradeoff.
- A source file renamed into `docs/` may skip the hook; test the actual Git/pre-commit behavior.
- An explicit `pre-commit run source-tests --all-files` still runs the hook in the fixture; test its Make call.

---

### Task 1: Configure and verify the source hook exception

**Files:**
- Modify: `.pre-commit-config.yaml`
- Modify and test: `tests/test-validation-hooks-support.bats`
- Modify: `tests/test_helper/native-docker.bash` (user-approved existing lint fix)
- Modify: `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md`, `docs/wiki/configuration.md`
- Create: approved design and this plan under `docs/superpowers/`

**Interfaces:**
- Consumes: the existing `copy_source_hook`, `in_fixture`, `stage_valid_config`, and `assert_one_source_call` BATS helpers.
- Produces: local `source-tests` with `exclude: ^docs/`, no `always_run`, and otherwise unchanged invocation of `make test_source` without filenames.

- [x] **Step 1: Add behavioral tests before changing the hook.** In `tests/test-validation-hooks-support.bats`, add cases that: (a) create and stage `docs/nested/note.md`, commit, and assert no `$fixture/make-calls`; (b) stage that docs file and `stage_valid_config`, commit, and call `assert_one_source_call`; (c) rename tracked `config.json` to `docs/config.json`, commit, and assert no Make call; and (d) run `in_fixture pre-commit run source-tests --all-files`, assert success, and call `assert_one_source_call`. Replace the existing deletion-only rejection assertion with a successful `git rm config.json` commit and an assertion that no Make call occurred. Retain the non-doc configuration, staged isolation, and missing-tool tests.
- [x] **Step 2: Run the focused suite to confirm failure.** Run `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`; expect docs-only/deletion/rename tests to fail under the old always-run configuration.
- [x] **Step 3: Change the hook.** In `.pre-commit-config.yaml`, replace `always_run: true` with `exclude: ^docs/`; retain `pass_filenames: false`.
- [x] **Step 4: Run the focused suite.** Run `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`; all cases must pass. If real pre-commit rename behavior differs, report the discrepancy rather than silently changing the approved contract.
- [x] **Step 5: Update documentation.** Describe the docs exception and deletion/rename limitation in `CONTRIBUTING.md`; update the always-run claims in the three affected wiki pages and their update dates as needed. Do not change unrelated wiki records.
- [x] **Approved lint fix:** Change the existing `cp -r` in `tests/test_helper/native-docker.bash` to `cp -R` after reproducing ShellCheck SC2336; verify ShellCheck passes. The user explicitly approved this unrelated one-line fix.
- [x] **Step 6: Run full validation.** Run `make test_source` and `pre-commit run --all-files`; both must pass. Inspect `git diff --check` and the complete diff.
- [x] **Step 7: Commit the scoped changes.** Stage only the configuration, BATS tests and approved fixture fix, three wiki pages, contributor guide, approved design, and plan; commit with a Conventional Commit message. Finish by merging to `main` and removing the worktree only if clean, as the user requested.
