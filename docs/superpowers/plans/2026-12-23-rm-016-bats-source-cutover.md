# RM-016: BATS Source Cutover Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run all source scenarios through BATS without a checkout Python test venv on the previous published base and seedless CI hosts.

**Architecture:** Make provisions the existing pinned BATS cache, and the source runner verifies and consumes it without provisioning. Post-start still gates on the real image prerequisites, calls Make for test setup, and provisions the separate parser before installing hooks. Existing source and runtime BATS suites cover the changed boundaries.

**Tech Stack:** Bash, GNU Make and coreutils, Git, BATS and its pinned libraries, Docker/Buildx, Ubuntu 24.04.

**Spec:** [Approved RM-016 design](../specs/2026-12-23-rm-016-bats-source-cutover-design.md) at `30bd447`.

## Global Constraints

- “Add no Python, including inline scripts and fixtures.” Use existing BATS suites, shell fixtures, and CLI tools. Register and independently test selection of any new source suite in the same change.
- “Keep the Dockerfile seed, its Python helper and requirements, the Ruff pre-commit hooks, downstream Python tooling, the separate workflow parser, CI's pre-commit environment, and CI policy.”
- Preserve startup prerequisite checks, checkout and Git isolation, parser setup, hook installation, and first-failure semantics; preserve the source allowlist, selection and exit status, Make isolation, and external guards.
- `$XDG_CACHE_HOME`/`$HOME` defaults and `DEVCONTAINER_BATS_CACHE` remain the existing `bats-tools.sh` contract. Do not migrate or delete the old cache. Routine checks must never provision or repair.
- Prove surviving coverage detects the relevant failures before deleting either Python test module. Use isolated archives/containers for negative probes, and Conventional Commits.
- Preserve the owner's existing roadmap changes, and verify the integrated commit on the actual default branch before recording delivery. Stop before planning or implementing a subsequent project.

## Review Focus

- Unset, empty, or inherited wrong library paths can resolve global helpers and hide incorrect runner wiring. Assert the exact values and mutate away the project-specific export (Task 2).
- A callable ambient `bats` must not replace the checked executable when both are on the host. Assert invocation path and child lookup with an ambient sentinel present (Task 2).
- A corrupt cache can still answer `--version`; a failed check must neither dispatch a suite nor repair the cache (Task 2).
- A wrong prerequisite version and an incomplete seed are distinct; make the latter fail with normal tool versions, then verify the real gate accepts the restored seed (Task 1).
- A warm path must keep working with fetching unavailable and no image library fallback; repeat both real source entry points in the same seedless host after warm setup (Task 3).

---

## File Map

| Path | Responsibility |
| --- | --- |
| `tests/runtime/test-base-runtime.bats` | Extend the built-base prerequisite case with real invalid-version and invalid-seed checks. |
| `Makefile` | Make `setup_tests` call the shell setup; preserve the other targets. |
| `tests/run-source-tests.sh` | Check the BATS cache, export its paths, and dispatch only BATS. |
| `tests/test_helper/source-runner.bash`, `tests/test-source-runner-support.bats`, `tests/test-bats-support.bats` | Record and assert both runner stages, selected tool and libraries, and existing source boundaries. |
| `.devcontainer/post-start.sh`, `tests/test-container-startup-support.bats` | Existing orchestration and its independent suite; exercise unchanged production entry points and stage semantics. |
| `tests/test_validation_environment.py`, `tests/test_validation_contracts.py` | Delete after proving replacement coverage and retirement rationale. |
| `CONTRIBUTING.md`, `docs/wiki/` | Document cache/setup/recovery, update affected links and Source maps, and record audited verification evidence. |

## Execution Prerequisites

- [ ] At execution time load the chosen execution skill, `using-git-worktrees`, and `test-driven-development`. Reconfirm the remote symbolic `HEAD` using `git ls-remote --symref origin HEAD`, record the starting revision, and check RM-016's status and RM-002–RM-011/RM-014–RM-015 delivery evidence against local history. Inspect and preserve the owner's unstaged `docs/wiki/roadmap.md` changes; use the working roadmap for eligibility and carry its content forward without staging it in unrelated commits. Bring the reviewed plan into the project worktree if it is not yet committed. Stop if RM-016 is no longer next and eligible.
- [ ] Prepare only disposable verification state: a previous base pinned by its public registry digest, a throwaway tag for a fresh native base build, and an Ubuntu 24.04 seedless container or host with the source job's prerequisites from `.github/workflows/image-build.yaml` plus an installed Go toolchain available on `PATH`. Use a path under `/tmp/opencode` for host-side scratch when available. Record image digest/architecture and checkout revisions. For the pre-cutover red tests, bootstrap the **outer** BATS via the existing shell setup and invoke it directly with its verified libraries; the inner fixture must never run real nested BATS. Do not treat the local Ubuntu reproduction as a hosted CI run.

### Task 1: Protect the retained startup prerequisite gate

**Files:** Modify `tests/runtime/test-base-runtime.bats`; verify `tests/test-container-startup-support.bats`.

**Interfaces:** `python3 /repo/tests/test_helper/test_environment.py prerequisites` returns `0` for a supported container and `1` with a diagnostic for invalid input. `bash /repo/tests/run-image-tests.sh` runs only the runtime suite inside a disposable base container.

- [ ] Extend `image provides required GNU tools, Python venv, and pinned pre-commit`. Use a temporary `PATH` shim named `pre-commit` that reports `pre-commit 0.0.0` for `--version`. Run the real gate and assert `assert_failure 1` plus `assert_output --partial 'pre-commit 4.7.0 required'`. For the distinct seed scenario, restore normal `PATH` and temporarily move `/usr/local/share/devcontainer-test-setup/tools/bats-assert` itself aside in the disposable container's writable layer, never the symlink target. Use a scoped cleanup trap so the original alias is back before asserting exit `1` and `'image setup is missing or invalid; rebuild after the updated published base is available'`. Require the real gate to succeed again with the intact seed; retain the existing installed-tool and Python/venv checks.
- [ ] From the Task 1 tree build a native base with `docker buildx build --load --tag rm-016-base:proof .`. Run the following and require the extended prerequisite case and the full base suite to pass. Record both negative diagnostics and the successful intact gate. In a disposable copy of the BATS test, move the wrong-version input off `PATH` for that subcase; require its rejection assertion to fail, then rerun with the intended fixture. This checks that an unexpected success fails the regression.

  ```bash
  docker run --rm --pull=never --network none \
    -e ASDF_BATS_VERSION="$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)" \
    -v "$PWD:/repo:ro" -w /repo/tests rm-016-base:proof \
    bash /repo/tests/run-image-tests.sh
  ```

- [ ] Run `tests/test-container-startup-support.bats` using the verified outer BATS. Require all its cases, including `prerequisites failure stops startup`, to pass unchanged. For one-time compatibility probes, invoke the real post-start in disposable checkouts: first omit `jq` using a restricted `PATH` with the other required commands; separately place a real pre-3.10 `python3` on `PATH` (a separate container with an older interpreter is sufficient, as the floor check precedes the seed check). Require the corresponding missing-tool or `Python 3.10+ required` diagnostic and the startup stage failure. Record that test setup, parser provisioning, and hook installation did not run (use recording stage sentinels and absent output state). Do not add these probes as permanent test cases.
- [ ] Validate the runtime `.bats` file with the built-image BATS run above and `pre-commit run shellcheck --files tests/runtime/test-base-runtime.bats`. Commit only the runtime test change: `test: cover retained startup prerequisite failures`.

### Task 2: Cut over Make and the source runner, then prove the replacement

**Files:** Modify `Makefile`, `tests/run-source-tests.sh`, `tests/test_helper/source-runner.bash`, `tests/test-source-runner-support.bats`, and `tests/test-bats-support.bats`.

**Interfaces:** `bash scripts/bats-tools.sh {setup|check}` prints one absolute verified cache path on success. `run_source_runner RUNNER [ARG ...]`, `assert_runner_events [STAGE ...]` and `assert_runner_bats_args [PATH ...]` retain their calling conventions. The trace is now `check bats`, with injected exit `42` as before.

- [ ] Change the existing fixture and assertions first. Create a shell stub at the fake checkout's `scripts/bats-tools.sh` that accepts only the expected script path and exactly one `check` argument. Reject `setup` with exit `92` and `unexpected bats-tools action: setup`, without running any provisioner. On `check`, record `check` and return the fixture's spaced cache path or injected `42`. Remove the Python stubs. The cached BATS recorder must check its own path and `command -v bats` against `"$ENVIRONMENT/bats/bin/bats"` and both library variables against `"$ENVIRONMENT"`. Set `ENVIRONMENT` from the fixture's `runner_environment`, independently of the library variables under test, and use that same fixed path for the check stub's response. On a library mismatch, exit `94` and name the variable, for example `incorrect DEVCONTAINER_BATS_LIB_PATH`. The recorder never launches BATS; the ambient `bats` is a separate fail-and-record sentinel. Keep NUL-delimited argument comparison and external sentinels.
- [ ] Add `BATS_LIB_PATH` and `DEVCONTAINER_BATS_LIB_PATH` to `run_source_runner`'s existing `controls` allowlist. Use its `[[ -v $variable ]]` check and quoted `NAME=value` entries passed after `env -i`: absent variables have no entry, empty ones pass `NAME=`, and wrong paths pass verbatim. Have the `check` stub record each variable's presence and value in a separate input log, before the runner exports the checked paths. Assert that log for the default run with both variables unset and for focused runs with both empty and both set to distinct incorrect spaced paths. Require the BATS recorder to see both variables replaced with the fixed verified path in each successful run. Keep these overrides inside the subsequent `run_source_runner` call so they do not alter the outer BATS environment.
- [ ] Update `focused wrapper selects requested source suites in order` and the existing default, invalid selection, early failure, Make isolation and swallowed-denial scenarios. Assert `assert_runner_events check bats` in successful dispatch cases; on failure at `check`, assert `assert_failure 42`, only `check` recorded, and no BATS args. With BATS failure require `42` and both stages. Preserve the exact ordered focused argument vector, independent default inventory excluding runtime and including native CI, rejection before any child stage, six Make-variable presence checks, and exit `97` plus the matching diagnostic and empty fallback log for each blocked external command.
- [ ] Run the two runner suites directly with the verified outer BATS against the old runner. Require the changed fixture cases to fail before reaching BATS because the old Python check is still invoked. Separately use a cold disposable cache on the published base and run the old `make setup_tests`; verify that it does not create the expected BATS cache entry. Keep both Python test modules available during these probes.
- [ ] Replace only the `setup_tests` recipe with `bash scripts/bats-tools.sh setup`. In `tests/run-source-tests.sh`, retain selection validation ahead of child work and capture the path from `bash "$repo/scripts/bats-tools.sh" check`. Set both library environment variables to the checked path. Prepend the cache's `bats/bin` to `PATH` while keeping the existing deny guard ahead of host commands. Invoke `"$environment/bats/bin/bats" "${files[@]}"`. Remove the venv path, Ruff/unittest calls and the now-unused focused-mode flag; keep Make cleanup and guard semantics. Post-start already calls `make setup_tests`; do not duplicate provisioning there.
- [ ] Run the real focused wrapper unmodified with the existing BATS, runner, and startup suites. For the mutation probes, append a temporary case to `tests/test-bats-support.bats` in a disposable outer checkout and run it with `bash tests/run-bats.sh tests/test-bats-support.bats`. Keep the outer executable, helper libraries and both outer runner scripts known-good. Inside the temporary case, after `source_runner_fixture` creates the inner checkout, save `"$runner_checkout/tests/run-source-tests.sh"` and mutate **only that copy**. Change `check` to `setup` and call `run_source_runner run-bats.sh` with a valid focused suite: require exit `92`, `unexpected bats-tools action: setup`, and no BATS dispatch. Restore the saved inner runner and repeat the same call: require exit `0`, `check bats`, and the expected focused arguments. Then omit only the inner `DEVCONTAINER_BATS_LIB_PATH` export and use the same focused call with the conflicting library inputs: require exit `94`, `incorrect DEVCONTAINER_BATS_LIB_PATH`, a successful `check`, and rejection by the fake BATS recorder. Restore again and require the same inputs to pass with the expected trace and arguments. The restricted inner checkout has only the setup stub, and its `PATH` has only the fake BATS executables and the approved shell utilities; assert the ambient sentinel was never invoked. Do not retain the mutation case. Also run unfiltered `make test_source` offline with the old Python files still on disk: require a BATS-only run, both selection scenarios, and no runtime suites.
- [ ] Exercise the surviving setup cases in `tests/test-bats-support.bats` against the dispositions in the spec: pin changes, unsafe paths, seed incompatibility, Git isolation, failed cold provision, nested loading, and concurrent/warm setup. In a separate real Make cache remove `bats/libexec/bats-core/bats-exec-test` after confirming the healthy case, and verify that `--version` still matches. With networking disabled, require `make test_source` to fail with `incomplete or stale bats` and `bats-tools.sh setup` before any source-suite TAP output; verify no fetch attempts and that the damaged cache was not changed. Repair via `make setup_tests`, then rerun successfully. Record the failure and pass before retiring overlap.
- [ ] Run `bash -n tests/run-source-tests.sh` and `bash -n tests/test_helper/source-runner.bash` separately. Validate the changed `.bats` files with the focused BATS run above and `pre-commit run shellcheck --files tests/run-source-tests.sh tests/test_helper/source-runner.bash tests/test-bats-support.bats tests/test-source-runner-support.bats`. Run `git diff --check`. Commit the cutover and its runner fixtures together: `refactor: use the checked BATS cache for source validation`.

### Task 3: Retire overlap and verify both real source hosts

**Files:** Delete `tests/test_validation_environment.py` and `tests/test_validation_contracts.py`; modify `CONTRIBUTING.md` and only affected wiki pages.

**Interfaces:** Consume Tasks 1–2's targeted evidence; `make setup_tests`, `bash tests/run-bats.sh SOURCE_FILE ...`, and `make test_source` are the checkout entry points. Parser setup/check remains `bash scripts/ci/workflow-parser.sh {setup|check}`.

- [ ] Check both tasks' evidence against the spec's dispositions. Delete the two modules after the surviving failure cases are proven. Keep `tests/test_helper/test_environment.py`, `tests/requirements.txt`, `.pre-commit-config.yaml`, Dockerfile, and workflows unchanged.
- [ ] On the digest-pinned previous published base, provision an empty `DEVCONTAINER_BATS_CACHE` with `make setup_tests` offline using its seed; verify it with `bash scripts/bats-tools.sh check`. Repeat setup offline and verify the same path and tool files are reused. Record cache identity (including files' inode/mtime before and after warm setup) and fetch attempts; network isolation alone does not prove no attempted fetch. In an isolated Git checkout on that base, run the actual post-start with parser/hook network access available as needed, then repeat with warm state. Require prerequisites, Make setup, parser and hooks to succeed in order. Do not confuse the pre-existing image seed venv with a checkout-created venv.
- [ ] On seedless Ubuntu 24.04, use the source workflow's tool prerequisites and pinned Updatecli, with its separate pre-commit environment and the workflow parser set up. Confirm the image seed and `/usr/local/share/bats-support` and `/usr/local/share/bats-assert` are absent. With an empty cache run `make setup_tests` online; verify the checked path contains all three tools and no venv. Before disconnecting, record `GOTOOLCHAIN=local go version` and run `bash tests/run-bats.sh tests/test-runner-server-support.bats` successfully. Its Go case runs `go test` with local-toolchain and no-download settings, so this proves the installed toolchain works without fetching another one. Disconnect external networking while preserving loopback and the same cache. Run both commands below, then run warm `make setup_tests` without reconnecting and repeat **both** commands. Require success, no warm fetch attempts or tool replacement, and no checkout Python test venv. A fetch recorder, if used, must survive the helper's Git-environment cleanup (use a temporary `PATH` wrapper, not `GIT_*` overrides). Record platform, tool paths and pass counts for the fresh-cache and warm-cache offline source runs.

  ```bash
  bash tests/run-bats.sh tests/test-bats-support.bats tests/test-source-runner-support.bats \
    tests/test-container-startup-support.bats
  make test_source
  ```

- [ ] Update `CONTRIBUTING.md` for BATS-only execution, cache defaults and override, explicit recovery and how the parser and image seed differ. Remove obsolete source-runner Ruff pin coordination guidance while preserving hook setup and the historical boundaries. Follow every wiki `## Source map` for changed and retired paths; check `testing.md`, `configuration.md`, `architecture.md`, `operations.md`, `repo-map.md`, `overview.md`, and `roadmap.md` against source. Update affected prose, links and Source maps only; preserve historical claims with revision-specific evidence, including RM-015's Ruff history. Set edited wiki pages' `updated:` to the edit date.
- [ ] Run the full `repo-wiki-superpowers` audit plus the `personal-repo-wiki` roadmap checks: cross-page claims, local and external links, index/orphans, frontmatter and required sections, committed and working-tree source-map drift, and roadmap IDs, enums, intent/authority, Basis, Closure, Delivery and prerequisites. Report findings by page and line before edits, fix drift and recheck. Do not mark RM-016 delivered here. Run `git diff --check` and commit only the scoped retirements and guidance: `test: retire the Python source checks`.

### Task 4: Review, integrate, verify and hand off

**Files:** `docs/wiki/roadmap.md` and any other wiki pages affected by recorded evidence.

**Interfaces:** Consume the reviewed implementation, exact red/green and host verification results, and wiki audit findings.

- [ ] Review the whole change against the approved spec using the applicable review skill; resolve findings and rerun affected verification. Use `finishing-a-development-branch` for authorized integration, preserving the owner's unstaged roadmap edits and excluding unrelated changes from commits. Reconfirm the repository's actual default integration branch; record its integrated implementation SHA. Do not infer a remote push, hosted checks, or publication from local integration.
- [ ] From a clean checkout of that SHA, rerun Task 3's published-base and seedless-host verification, including both offline source commands after fresh and warm setup. Build the integrated base with the Task 1 native build command using a new throwaway tag and run its full runtime suite offline as in Task 1. Record environment, implementation commit and image identity, commands, pass counts and any blockers; prior probes are not evidence for a changed commit.
- [ ] Only after verifying essential outcomes on the actual default branch, set RM-016 to `delivered` and add **Delivery** with the integrated commit, files, checks and results. Otherwise retain its prior status and document the exact gaps. Distinguish local source, published-base compatibility, built-image runtime, hosted CI and publication. Refresh the BATS-first summary, update dates, and rerun the full composed audit on the resulting wiki. Report findings by page and line, fixes and recheck results. Commit the record with `docs: record RM-016 delivery evidence` or `docs: record RM-016 verification gaps`, as applicable.
- [ ] Re-evaluate the current roadmap and prerequisites. If RM-017 now qualifies, explain why; if it does not, identify the next eligible BATS-first entry or the blocker. Return one copyable `Roadmap ID = RM-…` line only if a next entry qualifies. Do not start it.

## Wiki Context Used

- [Roadmap](../../wiki/roadmap.md#rm-016) defines the cutover, its prerequisites and the delivery gate.
- [Testing](../../wiki/testing.md), [Configuration](../../wiki/configuration.md) and [Operations](../../wiki/operations.md) map the current source setup, parser and hook boundaries.
- [Architecture](../../wiki/architecture.md), [Repo Map](../../wiki/repo-map.md) and [Open Questions](../../wiki/open-questions.md) distinguish the image layers, source ownership and historical publication evidence.

## Source-Grounding Notes

- **Confirmed:** `Makefile` currently invokes the old setup; `.devcontainer/post-start.sh` already delegates setup to Make. The startup BATS suite stubs the prerequisite command, while the runtime suite calls it. `tests/test_helper/common.bash` can silently use image libraries, so the runner's path contract is asserted independently of source-suite success.
- **Inferred:** The explicit source inventory need not change, and the existing runner fixtures can prove both normal and adversarial dispatch without a new suite.
- **Pending verification:** Actual setup reuse and offline runs on both host types, new runtime coverage in a built image, and integrated-commit results. Hosted CI and publication require separate evidence if performed.
