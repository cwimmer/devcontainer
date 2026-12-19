# RM-004: Exercise Commit Protection Through Git Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Python commit-hook tests with BATS scenarios that prove the real source hook checks staged content and preserves a rejected change.

**Architecture:** Fresh Git repositories exercise the checked-in local hook with real pre-commit and GNU Make. A small fixture target terminates at a jq check; the source runner continues to select suites explicitly.

**Tech Stack:** BATS, Bash, awk, Git, pre-commit, GNU Make, jq, Markdown.

**Spec:** [Approved RM-004 design](../specs/2026-12-19-rm-004-commit-protection-design.md)

## Global Constraints

- No repository-authored Python, including inline code and fixtures. Only amend the existing suite list in `tests/test_validation_contracts.py`.
- Keep fixture operations offline and confined to BATS temporary storage. Leave hook policy, startup, and dependency setup alone.
- Prove replacement coverage before deleting the old suite. Land registration, removal, and current documentation together. Keep the checkout usable independently of later projects.
- Follow `AGENTS.md`, use Conventional Commits, and preserve unrelated checkout changes and historical records.
- Leave roadmap status unchanged on the feature branch.

## Review Focus

- A fixture pathname with spaces must survive hook installation, logging, and Make execution (Task 1).
- An inherited Git directory, config, or template must not redirect fixture writes (Task 1).
- The source runner clears `MAKEFLAGS`, `MFLAGS`, `MAKELEVEL`, and `MAKEOVERRIDES` before BATS; rely on `SourceRunnerTests.test_source_runner_does_not_pass_outer_make_overrides_to_tests` for the runner boundary. Task 1 probes inherited `MAKEFILES` and pre-commit skip/cache settings that can reach BATS.
- A filename already present on disk must still be detected as an unwanted Make argument even if GNU Make accepts it (Task 1).
- A temporary unstaged repair may change working-copy bytes without changing the staged blob; verify both independently (Task 1).

## File map

| Paths | Responsibility |
| --- | --- |
| `tests/test-validation-hooks-support.bats` | Fixtures, Make argument recording, and four real commit scenarios. |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Matching explicit BATS suite lists. |
| `tests/test_validation_hooks.py` | Remove once replacement coverage is proven. |
| `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`, `docs/wiki/roadmap.md` | Update affected current guides, descriptions, and source maps. |

## Phase: Controller workflow

### Prerequisites — before Task 1

- [ ] After plan approval, commit the approved design and plan by explicit path as `docs: plan Git commit protection scenarios`. Preserve unrelated checkout changes.
- [ ] Start the owner's chosen Superpowers execution method. Use its normal worktree setup to create or verify one isolated worktree on a feature branch containing the documentation commit. Confirm both approved documents are available there before Task 1; reuse that worktree for implementation.

### Review, integration, and delivery — controller only

These are workflow responsibilities outside the implementation task. Begin after the feature branch is complete and verified.

- [ ] Complete the normal Superpowers whole-branch review and resolve findings on the feature branch. Then follow `finishing-a-development-branch` and let the owner choose how to integrate or hand off the branch.
- [ ] Confirm the actual GitHub default branch. After the chosen integration completes, inspect the committed implementation on that branch and rerun `bash tests/run-bats.sh tests/test-validation-hooks-support.bats` and `make test_source`. Record the actual integrated commit and test results. Distinguish local results from remote CI and publication.
- [ ] Only after default-branch verification, mark RM-004 delivered, preserving Basis and intent. Add **Delivery** with the verified commit, paths, mutation and isolation results, and integrated check results. If integration or verification is pending or blocked, retain the prior status and document the gap. Refresh the BATS-first program summary either way.
- [ ] Audit every wiki page with the full `repo-wiki-superpowers` checklist and `personal-repo-wiki` roadmap checks, plus `llm-wiki` if available. Report page and line findings before fixing them. Check current claims, links and anchors, index, frontmatter and required sections, source-map history and working-tree drift, and roadmap IDs, fields, authority and delivery evidence. Fix and date impacted pages, recheck, and commit the evidence separately.
- [ ] Report the verified outcome or blocker. Name the next eligible project by ID and title and explain why it qualifies, or report what blocks it. Check RM-005 against the roadmap's current status and dependencies before naming it. Do not design, plan, or start the next project.

---

### Task 1: Prove and adopt the BATS commit scenarios

**Interfaces:** Select `tests/test-validation-hooks-support.bats` with the existing focused wrapper. Inside each test, Git and pre-commit operate only through a fixture command helper that starts with `env -i` and a fixture working directory. `assert_one_source_call` compares the raw log to exactly one argument vector containing `test_source`.

- [ ] Add `validation-hooks` to `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. Run that test with `PYTHONPATH=tests` and the prepared test environment's `venv/bin/python`; expect a missing-suite failure.
- [ ] Add the suite to `tests/run-source-tests.sh` and rerun the source selection test; require success.
- [ ] Add four cases using `test_helper/common`: valid config-only (`assert_success` and one exact Make call); deletion-only (`assert_failure`, `assert_output --partial 'configuration missing'`, and one exact Make call); invalid staged config with valid unstaged repair (`assert_failure`, `assert_output --partial 'configuration invalid'`, unchanged HEAD, `git ls-files --stage`, and byte-for-byte match for the repaired config); missing jq (`assert_failure` and a diagnostic identifying jq). Stage only the stated change before each real `git commit`. For missing jq, stage a valid config so invalid input cannot account for rejection.
- [ ] Implement setup under a spaced `BATS_TEST_TMPDIR` subdirectory. Use awk for a narrow projection of the checked-in local stanza, rejecting a missing or ambiguous stanza, and keep only the local system hook. Build a fixture-local allowlist of real tools and use fixture `HOME`, XDG paths, temporary storage, `PRE_COMMIT_HOME`, disabled Git system config and transport, and `git init --template=`. Resolve actual executables before switching to the private path. Commit baseline files before `pre-commit install`. Use an executable `make` recorder with NUL-delimited argument and invocation framing; forward `"$@"` to real GNU Make. Implement `test_source` with the missing/config-invalid checks and no source-runner call. Resolve jq only via the fixture path so removing that entry actually hides it.
- [ ] Before deleting the Python suite, run the focused BATS suite against a disposable copy with `pass_filenames: true`. Require the valid-file case to fail the exact Make argument comparison and show the extra `config.json` argument. With the actual policy restored, run `bash tests/run-bats.sh tests/test-validation-hooks-support.bats` and require all four cases to pass.
- [ ] Rerun the focused suite with `GIT_DIR`, `GIT_INDEX_FILE`, `GIT_CONFIG_GLOBAL`, `GIT_TEMPLATE_DIR`, `MAKEFILES`, and `PRE_COMMIT_HOME` aimed only at disposable sentinel paths, and `SKIP=source-tests`. Require all scenarios to pass and the sentinels to remain unchanged. The source runner's existing test covers `MAKEFLAGS`; this probe covers settings that reach BATS.
- [ ] Remove `tests/test_validation_hooks.py`. Grep all wiki `## Source map` sections for removed and changed paths. Update the contributor command examples, the explicit suite count and commit coverage, and the affected source maps; date amended pages `2026-12-19` (or actual edit date if later). Keep the roadmap status unchanged until integration.
- [ ] Rerun the focused command and `make test_source` on the feature branch; require exit zero for both.
- [ ] Run `git diff --check` and commit the verified implementation on the feature branch as `test: exercise commit protection through Git`.
