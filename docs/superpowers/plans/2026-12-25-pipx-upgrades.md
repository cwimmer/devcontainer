# Pre-commit and REUSE pin upgrades Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make both pipx pins independently and collectively upgradeable while keeping startup and CI consistent with the Dockerfile.

**Architecture:** The Dockerfile owns both pins. A shared Bash reader supplies the exact pre-commit requirement to startup, runtime and CI. Two native Updatecli manifests consume PyPI JSON through the existing Make routes.

**Tech Stack:** Dockerfile, pipx, Bash, GitHub Actions, GNU Make, Updatecli JSON/dasel v3 and file resources, BATS, jq.

**Spec:** [Approved design](../specs/2026-12-25-pipx-upgrades-design.md) (read first, including wiki context and source-grounding notes).

## Global Constraints

- Keep `PRE_COMMIT_VERSION=4.7.0` and `REUSE_VERSION=6.3.0`; no other tool or hook changes.
- Preserve `make pre-commit`, `scripts/ci/updatecli-version.sh` and the sequential Make loop.
- Upgrades edit only their ARG; no backups, staging, commits, pushes or rollback. Development commits below are separate.
- Offline source tests use disposable checkouts and local responses. No repository-authored Python.
- Use `AGENTS.md` and `repo-wiki-superpowers` for edits; refresh affected source maps, dates and confidence notes. Preserve historical records.

## Review Focus

1. A stale image after a pin bump must fail before hook installation (Task 1).
2. A duplicate declaration alongside a valid pin must fail even if malformed (Task 1).
3. Another working directory containing a decoy Dockerfile must not change the result (Task 1).
4. Missing or string-valued `yanked` must fail like a withdrawn release (Task 2).
5. Failure on pre-commit under `make -j8 upgrade` must retain earlier changes and skip REUSE (Task 2).

---

## File map

- Task 1: `Dockerfile` installs the pins; new `scripts/pre-commit-version.sh` reads one pin for `scripts/image-prerequisites.sh` and `.github/workflows/image-build.yaml`. Startup, CI and runtime suites check those consumers. Architecture, configuration, repository map and testing pages explain them.
- Task 2: two new `updatecli.d/` manifests and `Makefile` expose upgrades. Extend existing updater fixtures and tests; document the commands and revised count in contributor and wiki guidance.

### Task 1: Make pipx installations and pre-commit checks follow the Dockerfile

**Files:** Create and modify the Task 1 paths above. Test in `tests/test-container-startup-support.bats`, `tests/test-native-ci-support.bats`, `tests/runtime/test-base-runtime.bats`. Edit `docs/wiki/{architecture,configuration,repo-map,testing}.md`.

**Interfaces:** `bash scripts/pre-commit-version.sh` takes no arguments, prints one bare `major.minor.patch` plus newline, or exits nonzero with a diagnostic on stderr. Both pins are single `ARG NAME=value` lines.

- [ ] **1. Write startup tests.** In `install_fixture_files` copy the checkout Dockerfile and reader into their corresponding locations. Set the disposable default pin from the real fixture `pre-commit --version` so a host awaiting a rebuild can still run offline source tests. Keep real hook installation. In `incompatible pre-commit blocks setup until restored`, change the fixture pin and use the existing `BAD_VERSION` override for both banners:

  ```bash
  # After changing only the fixture ARG to 91.2.3:
  run startup "$repo" BAD_VERSION='pre-commit 91.2.2'
  assert_failure
  assert_output --partial 'pre-commit 91.2.3 required'
  [[ ! -e $repo/.git/hooks/pre-commit ]]
  run startup "$repo" BAD_VERSION='pre-commit 91.2.3'
  assert_success
  ```

- [ ] **2. Write reader and CI tests.** In the native CI suite add `pre-commit pin follows the script checkout` using a copied reader, a decoy Dockerfile in the working directory and a sibling checkout Dockerfile. Ignore comments and `PRE_COMMIT_VERSION_EXTRA`. Check absent, unassigned, duplicate, valid plus malformed, `v1.2.3`, `01.2.3`, and `1.2.3rc1` cases separately.

  ```bash
  run bash "$checkout/scripts/pre-commit-version.sh"
  assert_success
  assert_output '91.2.3'
  # For each invalid fixture:
  run bash "$checkout/scripts/pre-commit-version.sh"
  assert_failure
  assert_output --partial 'PRE_COMMIT_VERSION'
  ```

  Add `CI provisions the checked-out pre-commit pin`: extract `.jobs.source.steps[1].run` with `$workflow_yq -r`, run via `bash -e` in a fresh checkout with both readers, `ARG PRE_COMMIT_VERSION=91.2.3`, a valid `UPDATECLI_VERSION`, temporary `RUNNER_TEMP`, `GITHUB_PATH`, `GITHUB_OUTPUT`, and Bash stubs for Python, socat and sudo. Stub venv creation to record the venv Python arguments; forbid sudo and real installs. Repeat with an invalid pin after clearing the log.

  ```bash
  assert_success
  [[ $(cat "$log") == '-m pip install pre-commit==91.2.3' ]]
  # Invalid pin:
  assert_failure
  [[ ! -s $log ]]
  ```

- [ ] **3. Extend `downstream Python and development commands work offline`.** Retain the prerequisite check for pre-commit. Verify REUSE against the checkout via pipx's installed package metadata:

  ```bash
  expected=$(sed -n 's/^ARG REUSE_VERSION=//p' "$REPO_ROOT/Dockerfile")
  [[ -n $expected ]]
  run pipx runpip reuse show reuse
  assert_success
  assert_line "Version: $expected"
  reuse --version
  ```

- [ ] **4. Verify red.** Run `bash tests/run-bats.sh tests/test-container-startup-support.bats tests/test-native-ci-support.bats`. Expect missing reader and fixed CI requirement failures. Resolve cache prerequisites separately if needed.
- [ ] **5. Implement pins and reader.** Insert both specified ARGs before `RUNNER_SERVER_VERSION`. Use `RUN pipx install "pre-commit==${PRE_COMMIT_VERSION}"` and `RUN pipx install "reuse==${REUSE_VERSION}"`. Resolve `../Dockerfile` from `${BASH_SOURCE[0]}`. Follow the declaration counting and canonical triple checks in `scripts/ci/updatecli-version.sh`, specialized to pre-commit with bare output. Expose `awk` in the startup fixture's restricted PATH if used.
- [ ] **6. Connect consumers.** In prerequisites call the sibling reader, propagate failure, compare the entire banner to `pre-commit $pin` and report that exact requirement. In CI assign `pin=$(bash scripts/pre-commit-version.sh)` as a separate failing command before `-m pip install "pre-commit==$pin"`. Preserve PATH and Updatecli provisioning.
- [ ] **7. Verify green.** Repeat step 4; expect zero failures. Run `make test_native` with Docker/Buildx and build network access; expect both runtime checks to pass. Record any unavailable image validation separately from source results.
- [ ] **8. Document and commit.** Correct the stale apt description, document pipx ownership, shared reader, exact startup/CI requirements and runtime checks. Stage only Task 1 files and run `git diff --cached --check` (clean), then `git commit -m "build: derive pipx installs and pre-commit checks from Dockerfile pins"`.

### Task 2: Add PyPI discovery and both upgrade routes

**Files:** Create `updatecli.d/pre-commit.yaml`, `updatecli.d/reuse.yaml`. Modify `Makefile`, `tests/test_helper/{github-latest-updatecli,aggregate-updatecli}.bash`, `tests/test-opencode-support.bats`, `CONTRIBUTING.md`, `docs/wiki/{architecture,operations,testing}.md`.

**Interfaces:** Consume Task 1's literal ARGs. Produce `make upgrade-pre-commit`, `make upgrade-reuse` and `updatecli pipeline diff --config updatecli.d/<tool>.yaml --disable-changelog --disable-version-check`.

- [ ] **1. Prepare local fixtures.** Add `pypi_cases()` yielding `pre-commit|pre-commit|PRE_COMMIT_VERSION` and `reuse|reuse|REUSE_VERSION` (tool, package, ARG). Extract the URL-independent setup from `setup_native_github_latest` into `setup_native_json(tool, url, arg, backups, old_version)` retaining existing fixture variables and GitHub wrapper behavior. Verify the literal URL before replacing it with the local file URI; never run against an unmodified URL. Set the old fixture pin to `1.2.3`.
- [ ] **2. Write `PyPI preview and repeated upgrades edit only the selected pin`.** Loop over both cases with backups present and absent. Use `{"info":{"version":"9.8.7","yanked":false}}`, snapshot the checkout, and copy that snapshot to `$expected` changing only the selected ARG to `9.8.7`.

  ```bash
  run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check
  assert_success
  assert_output --partial "-ARG ${arg}=1.2.3"
  assert_output --partial "+ARG ${arg}=9.8.7"
  assert_github_latest_fixture_unchanged
  for attempt in 1 2; do
      run make --no-print-directory -s "upgrade-$tool"
      assert_success
      diff -r "$expected" "$GITHUB_LATEST_REPO"
  done
  ```

- [ ] **3. Write `PyPI rejects unusable releases without edits`.** For each tool vary one field at a time: `yanked` true, absent or `"false"`; `version` absent, `9.8.7rc1`, `v9.8.7`, `09.8.7`, `9.8`, `9.8.7+local`; also malformed JSON and unreachable `http://127.0.0.1:0/latest.json`. Use fresh fixtures for transport and target failures.

  ```bash
  assert_native_github_latest_rejected_release  # diff and Make fail; snapshots unchanged
  # Separately with valid JSON, once per missing ARG or missing Dockerfile:
  assert_native_github_latest_failure
  ```

- [ ] **4. Extend routing tests.** Add `pypi_cases` to the Make-only case list; keep GitHub source tests separate. Rename the two batch routing tests to cover both registries. Create same-named target files to exercise `.PHONY`. Append `pre-commit`, `reuse` to `aggregate_upgrade_tools` and include both in the failed-tool loop. Keep dry-run, serial, parallel, backup and guard assertions.

  ```bash
  cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"
  # Aggregate injected failure under -j8:
  assert_failure
  assert_output --partial 'Error 29'
  assert_aggregate_upgrade_result "$failed_tool"
  test ! -s "$UPGRADE_FORBIDDEN_LOG"
  ```

- [ ] **5. Verify red.** Run `bash tests/run-bats.sh tests/test-opencode-support.bats`. Expect missing manifests, missing routes and aggregate order failures; existing GitHub fixtures must still pass.
- [ ] **6. Implement manifests.** Follow `updatecli.d/updatecli.yaml` with `kind: json`, `engine: dasel/v3`, `https://pypi.org/pypi/<package>/json`, selecting `info.version` only for boolean false `info.yanked`. Require `^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`; use the fail-on-empty transformer pattern from `nodejs.yaml`. Use a single `kind: file` target matching `(?m)^ARG <ARG>=.*$` in `Dockerfile`, replacing that line with `ARG <ARG>={{ source "version" }}`.
- [ ] **7. Wire Make.** Append both targets after `upgrade-opencode2` in the specified order. Each phony recipe calls `updatecli pipeline apply --config updatecli.d/<tool>.yaml --commit=false --push=false --disable-changelog --disable-version-check`. Keep hook and loop recipes intact.
- [ ] **8. Verify green.** Repeat step 5, then `make test_source`; expect zero failures. Check `git diff -- Dockerfile .pre-commit-config.yaml` is empty relative to Task 1. Never run live apply in the working checkout.
- [ ] **9. Document and commit.** Update both contributor counts and wiki counts from nineteen to 21, explain PyPI selection, hook distinction, pin-only behavior and both preview commands. Document offline tests. Check `git grep -n nineteen -- CONTRIBUTING.md docs/wiki/{architecture,operations}.md` has no matches. Stage only Task 2 files, run `git diff --cached --check` (clean), then `git commit -m "feat: add pre-commit and REUSE upgrades through Updatecli"`.
