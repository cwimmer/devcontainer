# Tiered Validation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Block ordinary commits on source-only regressions and require complete remote image validation, while preserving `make upgrade` as a pin-only updater.

**Architecture:** Split source contracts/mocked orchestration from actual image-runtime tests. A portable, explicitly provisioned host test environment powers a shared source runner; pre-commit and CI use it, while the remote command uses a full Make target that adds multi-platform builds and native runtime checks.

**Tech Stack:** GNU Make, Bash 4+, Python 3.10+ with venv, unittest, BATS, bats-support, bats-assert, PyYAML, Ruff, pre-commit, Docker Buildx, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-08-tiered-validation-design.md` (approved).

## Global Constraints

- Keep `make upgrade` a pin updater, not a validation command.
- Laptop validation must not build, pull, or run images or require a Docker daemon. Mocked Docker orchestration tests remain eligible.
- The remote command must run source validation, build all three image variants for linux/amd64 and linux/arm64, and runtime-check the host-native images.
- Runtime checks of the other architecture under emulation are out of scope.
- Unchanged Dockerfile pins are not a reason to skip remote validation.
- Validation must fail on inconsistent expectations, not regenerate expectations from the same configuration and thereby conceal regressions.
- Missing prerequisites or skipped required checks are not a passing result.
- Routine source-test execution must not download dependencies on every commit.
- Preserve existing image ancestry, version lanes, failure gates, and conditional publication behavior.
- Do not push, publish, trigger CI, or touch the developer's staging area to manufacture evidence.
- Each task uses red/green tests before implementation and ends with a focused commit; stage only its files.

## Review Focus

- A staged broken configuration with an unstaged repair must still fail the hook; Task 4 tests pre-commit isolation in a disposable repository.
- Cached dependencies from another pin set, Python interpreter, or incomplete setup must fail closed; Task 2 tests stale/incomplete environments and failed setup.
- Source tests must not accidentally escape mocks, even if the resulting command failure is swallowed; Task 3 tests deny-command logs and offline warm runs.
- `make -j test_all`, an inherited `SKIP`, or a failed source hook must not start image builds early; Task 5 tests ordering, skip sanitization, and failure propagation.
- CI source steps with `continue-on-error`, conditional bypasses, or placement after a build must be rejected; Task 6 adds negative semantic workflow fixtures.

---

## File and Interface Map

| Files | Responsibility |
| --- | --- |
| `tests/test_helper/data_copy_assertions.py` | Independent assertions for the current intentional v4 configuration |
| `tests/test_validation_contracts.py` (new) | unittest contracts for configuration, runners, Make/command orchestration |
| `tests/test_helper/test_environment.py` (new) | Standard-library-only pinned environment provision/check CLI |
| `tests/test_validation_environment.py` (new) | Environment fingerprint, setup, and failure tests; no real downloads |
| `tests/test_validation_hooks.py` (new) | Real pre-commit isolation tests in disposable repositories |
| `tests/test_helper/common.bash` | Portable BATS helper resolution |
| `tests/test-*-support.bats` | Explicit source-only BATS suite after runtime extraction |
| `tests/runtime/test-base-runtime.bats` (new) | Existing `file` image-runtime tests |
| `tests/run-source-tests.sh` (new) | Offline source runner, Python regressions, and lint gates |
| `tests/run-image-tests.sh` (new) | Built-base-image BATS runner without host setup/downloads |
| `tests/test_helper/deny-external.sh` (new) | Reject and log unmocked Docker/curl/wget execution |
| `tests/run-bats.sh` | Compatibility wrapper for explicit source BATS selections |
| `tests/test_helper/image-{build.bash,docker.py,assertions.py}` | Updated mocked image-suite invocation and full-target fixtures |
| `Makefile` | `setup_tests`, `test_source`, `test_all`; existing image targets retained |
| `.pre-commit-config.yaml` | Existing linters plus always-run source hook |
| `.github/workflows/image-build.yaml` | Provision and run source tests before image builds |
| `tests/test_helper/workflow_assertions.py`, `tests/test_opencode_helpers.py` | CI gate semantics and mutation regressions |
| `.opencode/commands/update-devcontainer.md` | Mandatory remote full validation and reporting contract |
| `README.md`, affected `docs/wiki/*.md` | Setup, source/image boundary, command semantics, evidence limits |

**Shared interfaces chosen for this plan:**

- `make setup_tests`: explicit network-enabled setup of test dependencies.
- `python3 tests/test_helper/test_environment.py setup|check|path`: `setup` provisions then prints the environment directory; `check` verifies it and exits 0/1; `path` prints the expected directory without provisioning. Errors go to stderr with `make setup_tests` guidance.
- `DEVCONTAINER_TEST_CACHE`: optional cache-parent override; default `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-tests`. No root writes or tracked artifacts.
- Environment layout: `<cache>/<fingerprint>/{venv,bats,bats-support,bats-assert,manifest.json}`. Python packages live only in `venv`; BATS repositories use exact `v<version>` tags from Dockerfile pins.
- `make test_source` / `bash tests/run-source-tests.sh`: run the entire source tier, never setup or pre-commit.
- `bash tests/run-source-tests.sh --bats FILE...`: same environment/lint/guard checks, selected source BATS files only; reject empty, unknown, and runtime selections.
- `bash tests/run-image-tests.sh`: run only `tests/runtime/test-base-runtime.bats` against the current built base image. Existing Make BATS/gh smoke commands and OpenCode checks remain.
- `make test_all`: `env -u SKIP pre-commit run --all-files`, then one recursive Make invocation for `test_opencode test_opencode2`. Their shared `test` prerequisite builds/checks base once. The source hook runs source validation once.
- Source hook ID: `source-tests`; entry: `make test_source`; language: `system`; `always_run: true`; `pass_filenames: false`.

Host support initially means Linux and macOS with GNU Make, Bash 4+, Python 3.10+ including venv, Git, jq, and an installed pre-commit. Document the newer Bash requirement on macOS; use the selected Bash on PATH. Package-manager commands are setup documentation, not actions executed by hooks. Pre-commit itself remains an explicitly installed host prerequisite; use `pre-commit==4.7.0` for reproducible setup and CI (the current workspace reports that version). Existing hook revisions stay unchanged.

## Task 1: Repair the Reproduced Configuration Contract Without Weakening It

**Files:** Modify `tests/test_helper/data_copy_assertions.py`; create `tests/test_validation_contracts.py`.

**Interfaces:** Consume `check_devcontainer(repo_root: Path) -> None`; preserve it. Produce `DevcontainerContractTests`, runnable with `python3 -m unittest discover -s tests -p test_validation_contracts.py -v`.

- [ ] **Step 1: Record the existing red source check.**

  Run `python3 tests/test_helper/data_copy_assertions.py config .`.
  Expected: exit 1 with the missing `docker-in-docker:2` object diagnostic. No Docker invocation.

- [ ] **Step 2: Add failing unittest coverage using temporary copies of both JSON files.**

  Add `test_current_v4_configuration_passes`, calling `check_devcontainer` on the current fixture. Add independent mutation subtests for a missing feature, wrong major, nonempty options, changed lock version/digest/resolution, missing todo-tree, wrong Dockerfile, original/config mounts, and lifecycle hooks. A passing fixture must not derive its expected values from the helper's constants.

  ```python
  check_devcontainer(fixture_root)  # current committed configuration
  # For each malformed fixture:
  with self.assertRaises((ValueError, AssertionError)):
      check_devcontainer(mutated_root)
  ```

- [ ] **Step 3: Run the new tests and confirm the current-config positive case fails.**

  Run `python3 -m unittest discover -s tests -p test_validation_contracts.py -v`.
  Expected: failure referring to feature v2, not a fixture/import error.

- [ ] **Step 4: Update independent expectations in `data_copy_assertions.py`.**

  Require feature `ghcr.io/devcontainers/features/docker-in-docker:4` with `{}`, lock version `4.1.3`, digest `sha256:fae40f3c8be5a7c3b0db344c1d30341bc2c91ba38d1d5b14cd2ad72e6d65d084`, matching resolved reference, and `Gruntfuggly.todo-tree` before `sst-dev.opencode`. Remove the obsolete three v2 option assertions. Leave v2 image selection, volume isolation, and lifecycle protections intact. Do not edit `.devcontainer/` to fit old tests.

- [ ] **Step 5: Verify green and commit.**

  Run both commands above; expect exit 0 and all mutation cases passing.
  Commit these two files as `fix(tests): align devcontainer contract with intentional v4 configuration`.

## Task 2: Provide a Portable, Explicitly Provisioned Test Environment

**Files:** Create `tests/test_helper/test_environment.py`, `tests/test_validation_environment.py`; modify `tests/test_helper/common.bash`, `Makefile`, and the helper-load lines in the four existing BATS suites.

**Interfaces:** Produce `dependency_pins(repo: Path) -> dict[str, str]`, `environment_path(repo: Path, cache_root: Path) -> Path`, `check_environment(repo: Path, cache_root: Path) -> Path`, `setup_environment(repo: Path, cache_root: Path) -> Path`, and the setup/check/path CLI above. Produce Bash `load_bats_helpers`, which uses exported `BATS_LIB_PATH` in the source environment and existing `/usr/local/share` libraries in built images.

- [ ] **Step 1: Write red `EnvironmentTests` in `test_validation_environment.py`.**

  Cover extraction of exactly one nonempty `BATS_VERSION`, `BATS_SUPPORT_VERSION`, and `BATS_ASSERT_VERSION`; fingerprint changes for each pin, requirements bytes, interpreter identity/version, and platform; spaces in paths; missing manifest/files; failure midway through setup; and a warm check that never spawns an installer.

  ```python
  self.assertNotEqual(old_path, changed_pin_path)
  self.assertNotEqual(old_path, changed_requirements_path)
  self.assertEqual(installer_mock.call_count, 0)  # warm check
  with self.assertRaisesRegex(ValueError, "make setup_tests"):
      check_environment(repo, incomplete_cache)
  ```

  Mock network/install subprocesses; these tests must never clone or pip-install. Verify a failed setup does not leave a valid completion manifest, and repeated explicit setup of an already-valid cache performs no downloads. Invalid/missing/duplicate pins must fail, not guess.

- [ ] **Step 2: Verify red.**

  Run `python3 -m unittest discover -s tests -p test_validation_environment.py -v`.
  Expected: missing environment module/API.

- [ ] **Step 3: Implement the environment module and Make setup target.**

  Read pins from `Dockerfile` and bytes from `tests/requirements.txt`; hash only relevant inputs plus underlying Python executable/version/platform, not the entire changing Dockerfile. Resolve Python identity through `sys._base_executable` (falling back to `sys.executable`) so activating this cache's venv does not change its own fingerprint; test host-Python and its venv select the same cache. Use `venv` and pinned requirements, and clone BATS core/support/assert at exact version tags. Validate executable/library/package availability before writing the matching manifest last. Explicit setup may recreate an incomplete fingerprint directory, but must not delete broader cache paths. `check` performs no network/install work and rejects mismatched/corrupt state. Use checked subprocess argument arrays, not shell-concatenated paths.

  `setup_tests` calls the CLI's `setup` action, returning the valid existing cache unchanged when available. It does not install hooks or update pins. Check host prerequisites with actionable guidance; reject Bash <4 and Python <3.10.

- [ ] **Step 4: Replace absolute BATS loads with `load_bats_helpers`.**

  In source runs, load from the provisioned `BATS_LIB_PATH`; in existing container runs/direct provisioned BATS usage, retain `/usr/local/share` fallback. Fail clearly when libraries are absent. Derive `REPO_ROOT` from the common helper's own location, not the BATS test directory, so the new nested runtime suite also resolves the repository correctly. Add fixture regressions for helper paths containing spaces and nested test directories.

- [ ] **Step 5: Verify and commit.**

  Run the environment unittest command; expect all tests passing with mocked setup. On the execution host, run `make setup_tests` once and `python3 tests/test_helper/test_environment.py check`; expect a complete cache and exit 0. Record any unavailable host prerequisites rather than installing system packages without authorization. Commit as `feat(tests): provision reusable portable source test dependencies`.

## Task 3: Split Source Tests From Runtime Tests and Enforce the Boundary

**Files:** Create `tests/run-source-tests.sh`, `tests/run-image-tests.sh`, `tests/runtime/test-base-runtime.bats`, `tests/test_helper/deny-external.sh`; modify `tests/run-bats.sh`, the four existing BATS suites, `tests/test_helper/image-docker.py`, `tests/test_helper/image_assertions.py`, `tests/test_opencode_helpers.py`, `tests/test_validation_contracts.py`, `Makefile`, `.pre-commit-config.yaml`, `.github/workflows/image-build.yaml`.

**Interfaces:** Consume Task 2's checked cache and helper loader. Produce the runner CLIs from the interface map. Source manifest is the four existing `tests/test-{bats,gh,opencode,file}-support.bats`; Python discovery is `test_*.py` under `tests/`. Neither manifest includes runtime BATS.

- [ ] **Step 1: Add red `SourceRunnerTests` with subprocess fixtures.**

  Use temporary fake checked environments and fake BATS/Python executables where appropriate to test runner control flow without recursively executing the suite. Assert complete explicit BATS selection, unittest discovery, failure propagation, unknown/empty/runtime selection rejection, missing dependency guidance, and paths with spaces. Assert no setup, pre-commit, or image invocation.

  Add an escape case where fake BATS calls an unmocked `docker`, `curl`, or `wget` and swallows its failure; the overall source runner must still fail:

  ```python
  self.assertNotEqual(result.returncode, 0)
  self.assertIn("unmocked external command", result.stderr)
  self.assertEqual(real_docker_calls, [])
  ```

- [ ] **Step 2: Verify red.**

  Run `python3 -m unittest discover -s tests -p test_validation_contracts.py -v`.
  Expected: missing source runner/incorrect suite contracts, with Task 1 cases still passing.

- [ ] **Step 3: Extract runtime tests and eliminate live updater requests.**

  Move the three `file` runtime cases unchanged to `tests/runtime/test-base-runtime.bats`; retain its README case in the source file. Add updater fixture setup to bats/gh suites and point their check-only commands to `$UPDATER_REPO`, as the nodejs tests already do. Keep all Make/verifier mock-based scenarios in the source tier.

  Remove the BATS wrapper test `OpenCode Python helper regressions pass` only because whole-source unittest discovery now executes `tests/test_opencode_helpers.py` directly. Record this relocation in the test inventory; do not lose those cases.

- [ ] **Step 4: Implement source and runtime runners and connect Make.**

  Source runner checks Task 2's environment, prepends its tools, exports its Python interpreter environment and `BATS_LIB_PATH`, and runs Ruff, unittest discovery, and the explicit BATS suite. Expand Ruff hook/runner selection to `tests/test_*.py` and all helper Python files.

  Before tests, prepend a temporary guard directory for `docker`, `curl`, and `wget`; each guard logs to `DEVCONTAINER_TEST_DENY_LOG`, emits `unmocked external command`, and exits 97. Allocate a private log for every source-runner invocation, overriding any inherited log path, so deliberate negative tests of a nested runner cannot poison the parent run. Existing fixture-specific mocks prepend their own PATH and therefore take precedence. Fail the runner if its own guard log is nonempty even if a scenario ignored an exit status. Preserve cleanup and real test failures. No guard invokes a real external executable.

  `run-bats.sh FILE...` delegates to the source runner's `--bats` mode rather than pip-installing on every invocation. That mode retains Ruff and guards but skips whole unittest discovery for focused runs. Document this narrowed source-only compatibility contract.

  `run-image-tests.sh` resolves the repository, loads the image's installed BATS helpers, and runs only the runtime BATS file without installing Python dependencies. Change both base Make targets and the workflow's locally-built-base suite command to `bash /repo/tests/run-image-tests.sh`; retain existing metadata/BATS/gh smoke commands. Updating the workflow here avoids an intermediate commit that calls the new host-only wrapper inside an unprovisioned image.

  Update the Docker stub's exact argv, related semantic assertions, and `tests/test_opencode_helpers.py`'s exact-vector/suite-failure regressions to recognize only the new runtime runner, preserving `IMAGE_BATS_STATUS` failure tests. Replace that Python file's obsolete per-invocation pip-install/temporary-cleanup runner tests with assertions for delegation, warm-cache behavior, argument handling, and exit-status propagation. Keep its path-with-spaces and negative-command cases rather than deleting coverage that no longer matches the old implementation.

- [ ] **Step 5: Verify green, inventory, and offline behavior.**

  Run `make test_source`; expect all source/unit/mock tests passing. Run the focused wrapper on each of the four source files. Check `bats --count` using the provisioned BATS: original BATS cases minus the relocated Python wrapper must equal source plus runtime case counts, with no missing test names. Confirm metadata/BATS/gh/v1/v2 runtime commands remain in Make/verifier paths.

  With setup complete, run the source suite using failing curl/wget/Docker sentinels outside the fixture-specific mocks and pip-index access disabled; expect success and no escape log. Re-run without setup/cache in a disposable fixture; expect actionable failure, not skipped tests.

- [ ] **Step 6: Commit.**

  Commit this task's listed files as `refactor(tests): separate offline source contracts from image runtime checks`.

## Task 4: Make Source Validation a Normal Commit Gate

**Files:** Modify `.pre-commit-config.yaml`; create `tests/test_validation_hooks.py`; extend `tests/test_validation_contracts.py`.

**Interfaces:** Consume `make test_source`. Produce the exact local `source-tests` hook specified above; existing linter revisions and behavior remain unchanged.

- [ ] **Step 1: Add red hook configuration and behavior tests.**

  Semantic assertions require `language: system`, `entry: make test_source`, `pass_filenames: false`, `always_run: true`, and no filename/type restriction that excludes configuration-only or deletion-only commits.

  In `HookIsolationTests`, use disposable Git repositories, local identity, isolated pre-commit cache, and only the actual local source-hook entry copied from project configuration. Clear inherited Git repository/index/worktree environment variables for fixture subprocesses so running these tests from a real commit cannot redirect operations back to the developer's index. Provide a tiny fixture Makefile/source assertion, so no external lint repos need downloading. Install the hook in that fixture only.

  Test normal valid commits, staged broken JSON with unstaged valid repair, deletion-only changes, and missing dependency failure. For the staged/unstaged case:

  ```python
  self.assertNotEqual(commit_result.returncode, 0)
  self.assertEqual(worktree_json.read_text(), unstaged_repair)
  self.assertEqual(staged_json, staged_broken)
  self.assertEqual(head_after, head_before)
  ```

  Run `source-tests` via `pre-commit run source-tests --all-files` inside the fixture to prove no filename arguments and exactly one source invocation. Never install hooks or stage fixture changes in the developer's real repository.

- [ ] **Step 2: Verify red.**

  Run `python3 -m unittest discover -s tests -p test_validation_hooks.py -v` after setup. Expected: missing local source hook. If pre-commit itself is unavailable, fail with setup guidance instead of skipping cases.

- [ ] **Step 3: Add the local hook.**

  Use `repo: local` and the exact Task 4 interface. The source runner must never dispatch the project's own pre-commit configuration. The isolated hook integration tests may invoke pre-commit only with their disposable configuration and tiny fixture Makefile, not another full source-suite invocation. No installation, autoupdate, or custom stash logic is added to validation.

- [ ] **Step 4: Verify and commit.**

  Run hook tests and `make test_source`, expecting green. Run `pre-commit run --all-files` without `autoupdate`, expecting existing linters plus one source-suite execution. Use a disposable real-project copy to mutate only the devcontainer feature key and invoke the source hook; expect the original class of failure without Docker. Commit as `feat(hooks): enforce source-only validation before commits`.

## Task 5: Require Complete Remote Validation Through One Make Entry Point

**Files:** Modify `Makefile`, `.opencode/commands/update-devcontainer.md`, `tests/test_helper/image-build.bash`, `tests/test_helper/image-docker.py`, `tests/test_validation_contracts.py`; add a `full-validation` assertion mode to `tests/test_helper/image_assertions.py` if needed for shared call-log checks.

**Interfaces:** Consume the real `source-tests` hook and existing `test_opencode` / `test_opencode2` targets. Produce `make test_all` with lint/source-before-images ordering and existing pin-only upgrade targets unchanged.

- [ ] **Step 1: Add red full-target orchestration tests.**

  Extend image fixtures with a `pre-commit` stub that logs its argv, simulates the source-hook outcome, and rejects `install`/`autoupdate`; continue using the existing Docker mock. Test `make test_all` and `make -j4 test_all` with `HOST_ARCH=x86_64`, `arm64`, and `aarch64`.

  ```python
  self.assertEqual(precommit_calls, [["run", "--all-files"]])
  self.assertEqual(base_multiplatform_build_count, 1)
  self.assertEqual(base_native_load_count, 1)
  self.assertEqual(build_platforms, {"linux/amd64,linux/arm64", native_platform})
  self.assertEqual(required_lanes, {"base", "v1", "v2"})
  self.assertLess(source_finished_index, first_image_command_index)
  ```

  Also test source/lint failure gives zero Docker calls, image build/runtime failure returns nonzero, inherited `SKIP=source-tests` is cleared, no upgrade/push/publish command appears, and dry runs of all upgrade targets remain pin-only. Keep existing stale-image and base prerequisite failure tests.

- [ ] **Step 2: Add red remote-command contract tests.**

  Parse frontmatter/body using existing PyYAML provisioning and assert the body requires `make upgrade`, entire-checkout inspection, explicit `make setup_tests` after successful updating, unconditional `make test_all`, failure/incomplete reporting, architecture evidence, and separate CI/publication evidence. Reject the existing unchanged-Dockerfiles early stop.

  These tests protect the prompt contract, not claims that a model always obeys it. Shell orchestration belongs to `test_all`; do not claim prompt prose is an unbypassable execution engine.

- [ ] **Step 3: Verify red.**

  Run the provisioned Python's unittest discovery for `test_validation_contracts.py`.
  Expected: missing `test_all` and obsolete command early-exit contract.

- [ ] **Step 4: Implement the full target and update the command.**

  Use sequential recipe lines: `env -u SKIP pre-commit run --all-files`, then `$(MAKE) test_opencode test_opencode2`. A single recursive Make graph shares the base prerequisite. Do not invoke separate native targets: multi-platform targets already load/check native images. Do not add source/image prerequisites alongside each other that could race under `-j`.

  Replace the command's old expected flow with the approved sequence: upgrade or fail; inspect `git status --short` and whole-checkout `git diff`; explicitly run `make setup_tests` to refresh dependencies if a test-tool pin changed; always `make test_all`; report host, lint/source, each image's build/native outcomes, failures/timeouts/skips, and unverified CI/publication separately. Setup failure blocks validation and is reported as failure. This explicit remote setup step is not added to commit hooks or `test_all`. An unchanged result can be reported only after successful validation.

  Preserve the command's model choice and publication restrictions. Require at least 20 minutes per image; since one aggregate tool call performs all three, request at least 60 minutes for `make test_all`, reporting any harness-imposed shorter timeout as incomplete.

- [ ] **Step 5: Verify and commit.**

  Run `make test_source`, then the new orchestration tests for both ordinary and parallel Make. Expect no real Docker usage. Inspect `make -n test_all` and upgrade dry runs. Commit as `feat(validation): require complete remote checks without changing upgrades`.

## Task 6: Fail CI on Source Regressions Before Building Images

**Files:** Modify `.github/workflows/image-build.yaml`, `tests/test_helper/workflow_assertions.py`, `tests/test_opencode_helpers.py`.

**Interfaces:** Consume `make setup_tests`, `make test_source`, and `bash /repo/tests/run-image-tests.sh`. Produce `check_source_gate(workflow: dict) -> None` plus CLI selection `source`, alongside existing `v2` and `existing` modes.

- [ ] **Step 1: Add red workflow mutation tests.**

  In `SourceGateTests`, require uniquely identified `setup_source_tests` and `test_source` steps in `jobs.build.steps`, running `make setup_tests` and `make test_source`, after checkout and before the first Docker build action. Setup/test failures must block later steps.

  ```python
  check_source_gate(valid_workflow)
  # For deleted, reordered, conditional, duplicate-ID, or continue-on-error gates:
  with self.assertRaises(ValueError):
      check_source_gate(mutated_workflow)
  ```

  Test `if: always()`, `continue-on-error: true` on the job or relevant steps, and skip expressions on source steps. Ensure existing base/v1/v2 semantic contracts still pass with the new source steps.

- [ ] **Step 2: Verify red.**

  Run the cached environment's Python on `tests/test_opencode_helpers.py -v`.
  Expected: absent source gate checker/steps.

- [ ] **Step 3: Add provisioning and source gate to CI, and update the runtime step.**

  Ubuntu runner supplies Bash/Git/Make/Python; explicitly verify prerequisites and install jq/venv support if absent using noninteractive host setup, never a container build. The source suite's hook isolation tests require pre-commit: create `$RUNNER_TEMP/devcontainer-precommit`, install `pre-commit==4.7.0` into that venv, and append its `bin` directory to `$GITHUB_PATH`. Keep application dependencies and system Python packages untouched.

  Insert prerequisite provisioning followed by setup/source steps after checkout and before buildx/QEMU/image build steps. Use the shared cache/setup interfaces; caching is optional and must not let stale manifests pass. Retain Task 3's runtime-only base runner. Preserve image tags, v2 verifier, architectures, triggers, permissions, and main-only publication conditions.

  Implement `check_source_gate` and wire it into source-tier regression execution. Reuse existing workflow failure-gate parsing rather than text grep.

- [ ] **Step 4: Verify and commit.**

  Run `make test_source`, `pre-commit run --all-files`, and `python tests/test_helper/workflow_assertions.py .github/workflows/image-build.yaml source` using the cached interpreter. Expect green semantic/lint checks. Do not trigger a remote workflow. Commit as `ci: gate image builds on source-only validation`.

## Task 7: Document and Verify the Complete Contract

**Files:** Modify `README.md`, `docs/wiki/README.md`, `docs/wiki/testing.md`, `docs/wiki/operations.md`, `docs/wiki/configuration.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`; update `docs/wiki/open-questions.md` only if new verified limits need recording.

**Interfaces:** Consume all previous task entry points; no new runtime APIs.

- [ ] **Step 1: Document host setup and everyday use.**

  Cover Linux/macOS prerequisites, Bash 4+ selection, Python venv, pre-commit installation, `make setup_tests`, `pre-commit install`, `make test_source`, focused source tests, and normal commit behavior. Explain cache invalidation after test-tool pin changes and that setup needs network while warm source checks do not.

  State `make upgrade` success means pins updated only; `make test_all` is the capable-host/full-validation command. Keep `make pre-commit`'s setup/autoupdate behavior documented and explicitly exclude it from validation instructions.

- [ ] **Step 2: Update wiki coverage and source maps.**

  Document source/runtime suite ownership, shared CI gate, command behavior, architecture/evidence limits, and published-base ancestry. Update dates and index; list each affected real source path in source maps. Do not claim actual image or publication success from mocked tests.

- [ ] **Step 3: Perform clean-setup, warm-run, and staged-state acceptance checks.**

  In disposable locations with an isolated cache, perform one explicit setup and two source runs; measure/report the warm duration without inventing a laptop performance guarantee. Prove no network setup is repeated and no real Docker is invoked. Run pre-commit isolation tests, the configuration mutation check, Ruff/ShellCheck/actionlint/yamllint, and all source tests.

  Verify that tracked files and the real staging area were not changed by tests. Expect only intended implementation/documentation changes.

- [ ] **Step 4: Run full validation on a capable host if available.**

  Run `make test_all` with at least 60 minutes allowed and Docker Buildx available. Record source/lint outcome, linux/amd64+linux/arm64 builds for each lane, host architecture, and native runtime results. Do not push/publish/trigger CI. If capacity or Docker access is unavailable, state that full runtime acceptance remains unverified; mocked orchestration is not a substitute.

- [ ] **Step 5: Commit documentation and hand off observed evidence.**

  Run `git diff --check` and `pre-commit run --all-files`; expect green. Commit only the listed documentation as `docs: explain source-only commit gates and full remote validation`. Report actual tests and remaining limits, requesting whole-branch review before integration.

## Wiki Context Used

- `docs/wiki/README.md`, `repo-map.md`, `architecture.md`, `open-questions.md`: source locations, image ancestry, and out-of-scope runtime gaps.
- `docs/wiki/testing.md`: existing mixed suites, lint coverage, and dependency runner.
- `docs/wiki/configuration.md`: pin authorities and host configuration.
- The approved spec also incorporates `docs/wiki/operations.md`; upgrade/publication scope remains unchanged.

## Source-Grounding Notes

- **Confirmed:** existing source tests mix live bats/gh discovery with mocks; `file` runtime cases are in a mixed file; BATS helper loads are absolute; `run-bats.sh` installs requirements every run.
- **Confirmed:** one Make invocation of `test_opencode test_opencode2` can share `test`; image fixtures require exact argv updates when extracting runtime tests.
- **Confirmed:** the remote command has a Dockerfile-only early exit; pre-commit has no test hook; CI currently builds before BATS.
- **Inferred:** the new warm source suite will be suitable for laptops; measure rather than promising an untested duration.
- **Still uncertain:** actual laptop timing, future live-discovery availability, current remote build results, and registry state.

## Plan Self-Review

- Spec coverage: source/runtime separation (Task 3), portable setup (2), commit gate (4), full remote validation (5), CI and assertion repair (6 and 1), documentation/evidence (7).
- Every new entry point has a defined caller, failure contract, and red/green verification.
- All five review-focus risks have named tests in their owning tasks.
- No task changes `make upgrade` into a validator or automatically rewrites expectations.
- No implementation or image build is performed by writing this plan; execution method is selected separately.
