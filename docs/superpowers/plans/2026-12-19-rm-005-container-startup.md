# RM-005: Test Container Startup from the Shell Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Python startup suite with BATS scenarios that prove repeated starts prepare only the intended checkout.

**Architecture:** Run an unchanged copy of the startup script in offline, disposable Git repositories. Stub setup stages for deterministic failures, use real pre-commit for hook behavior, and use the built base image for prerequisite and cache checks.

**Tech Stack:** BATS, Bash, GNU CLI tools, Git, pre-commit, GNU Make, Docker/Buildx.

**Spec:** [Approved RM-005 design](../specs/2026-12-19-rm-005-container-startup-design.md)

## Global Constraints

- Leave startup, dependency setup, and hook policy unchanged. No follow-up project is needed to use the checkout.
- Add no repository-authored Python, including inline code and fixtures. Only amend the existing suite list in `tests/test_validation_contracts.py`; preserve downstream Python and Python-based tools.
- Keep source tests offline. Isolate Git and pre-commit state and never install fixture hooks in the working checkout.
- Demonstrate surviving coverage before removal. Land the two source suite registrations, retirement, and guide/wiki updates in one implementation change.
- Follow `AGENTS.md`, use Conventional Commits, and preserve unrelated work and historical records. Keep RM-005 planned until default-branch verification.

## Review Focus

- Relative entries on the host's `PATH` must still find real tools after changing directories; repeat the focused tests with a relative pre-commit entry (Task 2).
- A missing hook fixture must not look like a successful commit that exercised both hooks; compare exact marker counts after a real commit (Task 2).
- A Git selector aimed at a foreign index must not mutate it; use an existing staged index and compare its bytes (Task 2).
- A nested workspace must stop even if every later command would succeed; make those commands observable and demonstrate the guard regression (Task 2).
- A successful image build alone does not establish offline availability; run the runtime suite against the built image with networking disabled (Task 1).

## File map

| Paths | Responsibility |
| --- | --- |
| `tests/runtime/test-base-runtime.bats` | Check the image inputs required by the existing startup prerequisite command. |
| `tests/test-container-startup-support.bats` | Disposable checkout fixtures and startup scenarios. |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Matching explicit source-suite registrations. |
| `tests/test_container_setup.py` | Remove only after source and image replacement checks pass. |
| `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`, `docs/wiki/roadmap.md` | Focused command, current coverage, source maps, readiness, and verified delivery or gaps. Inspect every other wiki source map for drift. |

## Before implementation

- [ ] After plan review, check the current branch and index. Commit just the approved spec and this plan by explicit path as `docs: plan RM-005 startup coverage`. The first spec-only attempt overlapped the retirement of the Bash updater (`aac911a`); start from a stable checkout and let normal hooks run. Preserve any unrelated changes.
- [ ] Use the chosen Superpowers execution method and its worktree setup. Confirm both approved documents are present in the implementation worktree, and run `make test_source` there as the baseline. Record the result; diagnose a baseline failure before proceeding.

### Task 1: Verify startup prerequisites in the built image

**Files:** Modify `tests/runtime/test-base-runtime.bats`.

**Interfaces:** The existing `tests/run-image-tests.sh` runs the runtime suite inside the base image. The checkout CLI `python3 /repo/tests/test_helper/test_environment.py prerequisites` validates tools and image-shipped inputs; `check` validates the seeded cache without installing anything.

- [ ] In `tests/runtime/test-base-runtime.bats`, add the startup prerequisite CLI invocation to the existing installed-tools case and require exit zero. Keep the Git/jq, Python venv/pip, and pre-commit version checks. Keep the separate seeded-cache case. Add no inline Python and no duplicate recipe assertions.
- [ ] Run `make test_native CONTAINER_NAME=localhost/rm-005-base TAG=verify` so the build does not replace the usual image tag. Require the built-image runtime suite to pass. Then run the same suite with no external networking:

  ```bash
  docker run --rm --network none \
    -e ASDF_BATS_VERSION="$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)" \
    --mount "type=bind,src=$PWD,dst=/repo,readonly" -w /repo/tests \
    localhost/rm-005-base:verify bash /repo/tests/run-image-tests.sh
  ```

  Expect all seven runtime cases to pass, including the prerequisite and cache checks and the loopback Runner.Server check. If the Docker daemon cannot see the worktree for a bind mount, use the same locally built image and stream `Dockerfile` and `tests/` as a tar archive into `/repo` inside a disposable `--network none` container, then invoke the same runner. Do not substitute a pulled image. Record the checked image ID and results. Keep the Python checks if replacement evidence is missing.
- [ ] Run `git diff --check` and commit the verified runtime test as `test: verify startup prerequisites in the base image`.

### Task 2: Prove and adopt the BATS startup scenarios

**Files:** Create `tests/test-container-startup-support.bats`; modify `tests/run-source-tests.sh`, `tests/test_validation_contracts.py`, `CONTRIBUTING.md` and affected wiki pages; delete `tests/test_container_setup.py` only after proof.

**Interfaces:** `bash tests/run-bats.sh tests/test-container-startup-support.bats` selects the suite. Inside it, use `in_fixture DIR COMMAND [ARG ...]` to run a command in the supplied directory under the clean fixture environment. A fixture-local launcher calls the absolute `.devcontainer/post-start.sh` copy from `outside/`. Command recorders preserve each executable, working directory, and exact argument vector.

- [ ] Add `"container-startup"` to `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. Select the existing cache with `environment=$(python3 tests/test_helper/test_environment.py check)`, then run `PYTHONPATH=tests "$environment/venv/bin/python" -m unittest test_validation_contracts.SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`; expect the new filename assertion to fail. Add `"$repo/tests/test-container-startup-support.bats"` to the runner array and rerun that test successfully.
- [ ] Use `test_helper/common` and `load_bats_helpers`. Under `BATS_TEST_TMPDIR`, separate `outside/`, the spaced checkout, and fixture state. Resolve real executables before changing directories; anchor relative paths without changing symlink targets. Run fixture commands with `env -i`, a fixture tool path, `HOME`, temp directory and `PRE_COMMIT_HOME`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, and `GIT_ALLOW_PROTOCOL=`. Initialize each Git fixture with `git init --template=`. Stub `python3` and `make`; use a recording `pre-commit` executable that either returns the injected failure or forwards `"$@"` to real pre-commit. Use a single local `language: system` hook (`always_run: true`, `pass_filenames: false`), with no remote entries. Give the fixture commit its own Git identity and clear environment inheritance at the fixture boundary.
- [ ] Write `repeated startup runs in the spaced checkout and preserves both hooks`: install an executable legacy hook that records a marker; start twice from `outside/`. Each run must exit `0`, report `Development container setup complete.`, and log these exact argv from the checkout, in order: `python3 tests/test_helper/test_environment.py prerequisites`, `make setup_tests`, `pre-commit install --install-hooks`. Stage a fixture file and run real `git commit`; require exit `0` and exactly one marker each from the legacy hook and installed local check.
- [ ] Write `prerequisites failure stops startup`, `dependency setup failure stops startup`, and `hook installation failure stops startup`. Inject statuses `41`, `42`, and `43` respectively. Assert the exact `Development container setup failed: <stage> (exit <status>)` line (stage strings `image prerequisites; rebuild with the updated published base`, `test dependencies`, `Git hooks`), the same process exit status, and exactly the first one, two, or three command records. Reject any completion message. Use one assertion helper for the shared failure contract.
- [ ] Write `conflicting hooksPath blocks installation`: configure `core.hooksPath=custom-hooks` with an executable sentinel. Real pre-commit must fail with `core.hooksPath` in its diagnostic; startup must report the `Git hooks` stage and the returned status, and omit completion. Compare the setting, custom hook bytes and executability before and after; require no default hook or legacy copy.
- [ ] Write `inherited Git state cannot redirect installation`: create a foreign repo with a staged index and executable sentinel hook. Pass its `GIT_DIR`, `GIT_WORK_TREE`, and `GIT_INDEX_FILE` through `env` inside the isolated launcher. Require a successful start and an executable hook in the intended checkout, unchanged foreign index and hook bytes, and no foreign legacy copy.
- [ ] Write `nested workspace cannot install into its parent`: copy startup into a child without Git metadata. Give the parent an executable sentinel hook and permit later stages to run if the guard is broken. Require exit `1`, `Development container setup failed: Git checkout root (exit 1)`, and `Expected the workspace itself to be the Git checkout root.` Require only the prerequisite call, no completion message, an unchanged parent hook, and no parent legacy copy.
- [ ] With the Python suite still present, run `bash tests/run-bats.sh tests/test-container-startup-support.bats` and require all seven cases to pass. Rerun with real pre-commit reachable first through a relative `PATH` symlink and require the same result.
- [ ] Copy `.devcontainer/post-start.sh`, `Dockerfile`, and `tests/` to a disposable source tree, keeping the real checkout unchanged. In the copy, replace `run_stage "Git checkout root" check_checkout` with `run_stage "Git checkout root" true`. Run the same focused wrapper from the copy. Require the nested-workspace case to fail because startup continued, with the other cases still passing. Rerun the unmodified focused suite successfully and record both outcomes.
- [ ] After both source and image proof, remove `tests/test_container_setup.py`. Add the focused command and scope to `CONTRIBUTING.md`. Search all wiki `## Source map` sections against changed and deleted paths. Replace stale live references with the startup suite, update the source suite count and runtime coverage, and add grounded references to the new coverage where relevant. Set `updated:` to the edit date on changed wiki pages. Leave RM-005's prior status in place.
- [ ] Run the focused wrapper and `make test_source` with the real script; require exit zero for both. Run `git diff --check` and commit as `test: exercise container startup in BATS`. Keep RM-004 and the setup helper's inherited-Git check active.

## Review, integration, and delivery

- [ ] Complete the normal Superpowers whole-branch review and resolve relevant findings. Follow `finishing-a-development-branch` for integration. Confirm the remote's actual default branch with `git ls-remote --symref origin HEAD`.
- [ ] On the integrated default-branch commit, inspect the files and rerun the focused wrapper and `make test_source`. Verify the Task 1 built-image and network-disabled commands against the integrated commit. Record the exact commit, covered files, mutation and isolation results, test commands, and outcomes. Keep local verification separate from CI and publication.
- [ ] Mark RM-005 delivered only after those checks are verified. If integration or a required verification is blocked, retain the prior status and document the gap. Refresh the BATS-first summary using current readiness.
- [ ] Apply the full `repo-wiki-superpowers` checklist and `personal-repo-wiki` roadmap checks, plus `llm-wiki` if available. Check contradictions and stale claims against sources, links and anchors, orphans and index completeness, frontmatter and required sections, committed history and working-tree drift, and every roadmap ID, field, status authority and delivery record. Report page and line findings before edits, fix drift, date changed pages, and recheck. Commit verified delivery evidence and audit fixes by path.
- [ ] Report the next eligible project's title and rationale, followed by `Roadmap ID = RM-…`, or report the blocker. Leave the next project for a separate session.
