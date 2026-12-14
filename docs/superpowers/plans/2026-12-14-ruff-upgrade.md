# Coordinated Ruff Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade both Ruff installations to 0.17.7, fix every repository-owned Python file, and prevent undetected version drift.

**Architecture:** Retain the dedicated Ruff hooks and requirements-managed source linting. Add a pin-alignment contract to the existing source-contract tests, share an explicit Python 3.10 Ruff target, and migrate code with focused behavioral regressions before final source/pre-commit validation.

**Tech Stack:** Python 3.10+, unittest, PyYAML, Ruff 0.17.7, pre-commit, Bash/BATS, GNU Make.

**Spec:** [Approved design](../specs/2026-12-14-ruff-upgrade-design.md).

## Global Constraints

- Pin `.pre-commit-config.yaml` and `tests/requirements.txt` to Ruff 0.17.7.
- Set the shared Ruff target to `py310`; preserve Python 3.10+ support and runtime rejection checks.
- Fix all 11 existing repository-owned Python files under `tests/`, including helpers.
- No blanket rule ignores, weakened tests, blanket unsafe fixes, unrelated hook upgrades, image builds, or external-submodule edits.
- Preserve `make pre-commit` semantics; this plan does not automate synchronization.
- Setup may install dependencies explicitly; routine checks remain offline.
- Preserve independent mocked dependency fixtures, including their old version strings.
- Use Conventional Commits and stage only task-owned paths. Never discard unrelated work.
- At execution time, use the worktree skill before choosing an isolated workspace. Load TDD before implementation and verification-before-completion before success claims.

## Review Focus

1. Missing/duplicate pins must fail clearly, including duplicate declarations that happen to have equal versions — Task 1.
2. A later coordinated version bump must pass without editing a hard-coded expected version — Task 1.
3. Invalid YAML/JSON root types must still yield contextual CLI diagnostics, not uncaught `TypeError` tracebacks — Task 2.
4. Python 3.9 rejection must happen before dependency installation; the runtime guard must not disappear during lint cleanup — Task 2.
5. Expected subprocess failures and delayed mock callbacks must retain their original negative-test behavior — Task 2.

## File Map

| Path | Responsibility/change |
| --- | --- |
| `tests/test_validation_contracts.py` | Pin validator and mutation-based regression tests; subprocess/shebang cleanup |
| `CONTRIBUTING.md` | Coordinated Ruff update, setup, and verification instructions |
| `.pre-commit-config.yaml` | Ruff hook revision only |
| `tests/requirements.txt` | Exact Ruff dependency version only |
| `ruff.toml` (new) | Shared `target-version = "py310"`; no rule-selection overrides |
| `tests/test_helper/test_environment.py` | Retain Python-floor rejection, lint-compliant subprocess source string |
| `tests/test_helper/workflow_assertions.py` | Type-validation exceptions and CLI handling |
| `tests/test_helper/data_copy_assertions.py` | Mapping type exception and CLI handling |
| `tests/test_helper/data-copy-docker.py` | Equivalent combined branches; shebang cleanup |
| `tests/test_helper/image-docker.py` | Import/shebang cleanup |
| `tests/test_helper/image_assertions.py` | Shebang cleanup |
| `tests/test_container_setup.py` | Explicit subprocess failure policy; shebang cleanup |
| `tests/test_opencode_helpers.py` | Invalid-type/CLI regressions; context-manager/subprocess/shebang cleanup |
| `tests/test_validation_environment.py` | Python-floor/callback regressions; imports/contexts/strings/subprocess/shebang cleanup |
| `tests/test_validation_hooks.py` | Preserve wrapper assertions with `check=False`; shebang cleanup |

All Python helpers are interpreter-invoked by the observed wrappers. Before
removing a shebang, confirm its tracked mode and repository call sites; retain a
shebang and executable mode if a direct-execution contract is found.

## Execution Commands

Run commands from the execution worktree root. Select the current provisioned
interpreter before changing requirements:

```bash
TEST_PYTHON="$(python3 tests/test_helper/test_environment.py check)/venv/bin/python"
```

The variable is local shell state: reselect it in a new shell. After changing
requirements, run explicit setup and reselect it; do not reuse the old cache path.
If baseline setup is unavailable, run `make setup_tests` explicitly before
baseline tests. Do not run `make pre-commit`, which updates unrelated hooks.

---

### Task 1: Detect Ruff Pin Drift and Document Coordinated Upgrades

**Files:** Modify `tests/test_validation_contracts.py` and `CONTRIBUTING.md`.

**Interfaces:**
- Consumes: raw `.pre-commit-config.yaml` and `tests/requirements.txt` text; existing PyYAML dependency.
- Produces: `require_matching_ruff_pins(config_text: str, requirements_text: str) -> None` in `tests/test_validation_contracts.py`; raises `ValueError` with file names and repair guidance on invalid declarations or mismatch.
- Produces: `RuffPinContractTests`, discovered by the existing unittest source runner; no production-runner changes.

- [ ] **Step 1: Establish baseline.**
  Run `make test_source`. Expected: Ruff 0.14.0, Python tests, and source BATS
  pass. Record any pre-existing failures before continuing.

- [ ] **Step 2: Write fixture-based failing tests in `RuffPinContractTests`.**
  Use a minimal YAML fixture containing the exact repo URL
  `https://github.com/astral-sh/ruff-pre-commit`, both hook IDs, and a
  `rev`; use independent requirements text containing `ruff==...`.
  Add these tests with the following assertions:
  - `test_matching_pins_and_coordinated_bumps_pass`: call the validator for
    `v0.14.0`/`0.14.0`, `v0.17.7`/`0.17.7`, and `v99.1.2`/`99.1.2`;
    assert each returns `None`.
  - `test_mismatched_pins_report_both_files_and_versions`: with
    `v0.17.7`/`0.14.0`, assert `ValueError`; assert its text contains both
    file names, both versions, and `make setup_tests`.
  - `test_missing_or_duplicate_declarations_are_rejected`: remove/duplicate
    the Ruff repo or requirements pin, including identical duplicates;
    assert `ValueError` identifies the affected file in every subtest.
  - `test_comments_and_unrelated_dependencies_do_not_count_as_pins`: include
    comments, blank lines, PyYAML, and unrelated hook repos; assert valid
    alignment still returns `None`.
  - `test_malformed_ruff_pins_are_rejected`: use `ruff>=0.17.7`, `ruff==`,
    and a hook revision of `main`; assert `ValueError` identifies the affected
    file and requests an exact version.
  - `test_repository_ruff_pins_match`: validate the real two files from `ROOT`.

- [ ] **Step 3: Demonstrate RED.**
  Run `PYTHONPATH=tests "$TEST_PYTHON" -m unittest test_validation_contracts.RuffPinContractTests -v`.
  Expected: failure because `require_matching_ruff_pins` does not exist.

- [ ] **Step 4: Implement the validator.**
  Parse YAML with `yaml.safe_load`; select the exact Ruff repo URL and require
  exactly one declaration. Parse uncommented requirements lines and require
  exactly one exact numeric Ruff `==` pin; reject malformed Ruff pins.
  Require a numeric `v`-prefixed hook revision, remove that single prefix, and
  compare versions. Count declarations before converting to any dictionary so
  duplicates cannot disappear. Include actionable coordinated-update/setup
  guidance in errors. Do not compare against a fixed release number.

- [ ] **Step 5: Demonstrate GREEN.**
  Repeat the focused command from Step 3, then `make test_source`.
  Expected: focused cases and the full existing source suite pass with 0.14.0.

- [ ] **Step 6: Document the manual upgrade sequence.**
  In `CONTRIBUTING.md`, explain that autoupdate changes only the hook pin, while
  source tests use `tests/requirements.txt`. Document updating both to the same
  release, running `make setup_tests`, fixing Python lint/format issues, and
  running `make test_source` and `pre-commit run --all-files`. State that a drift
  failure requires coordination, not skipping the source-tests hook.

- [ ] **Step 7: Review and commit only Task 1 paths.**
  Run `git diff --check` and inspect the diff; expected: no whitespace errors,
  no unrelated edits. Stage the two listed files explicitly.
  Commit message: `test: guard against Ruff version drift`.

### Task 2: Upgrade Ruff and Migrate All Python Code Without Regressions

**Files:** Create `ruff.toml`; modify both version pins and all 11 Python paths
in the File Map. Task 1's contract tests remain in place.

**Interfaces:**
- Consumes: Task 1's `require_matching_ruff_pins` contract and unchanged source/pre-commit entry points.
- Produces: matching Ruff 0.17.7 pins, shared `py310` configuration, and compliant Python.
- Produces: `require_supported_python(version: tuple[int, ...]) -> None` in `tests/test_helper/test_environment.py`; both setup/prerequisite entry points call it first with `tuple(sys.version_info)`.
- Invalid-type helper inputs raise `TypeError`; invalid values/syntax continue to raise `ValueError`. Public CLI validation failures remain nonzero, contextual, and traceback-free.

- [ ] **Step 1: Capture the lint failure before fixes.**
  Use the existing cached Ruff 0.17.7 binary if available; otherwise install the
  exact version into a disposable environment under `/tmp/opencode`, not global
  Python. Confirm `--version`, then run `ruff check --no-cache tests` and
  `ruff format --check --no-cache tests`. The observed baseline is 47 lint
  violations and 11 files already formatted; record actual output rather than
  requiring the same count after Task 1's additions.

- [ ] **Step 2: Add failing invalid-type regressions.**
  In `tests/test_opencode_helpers.py`, add `ValidationTypeTests`:
  - `test_type_validators_reject_wrong_types`: assert `TypeError` with contextual
    field text for `data_copy_assertions.require_mapping([], "fixture")`,
    `workflow_assertions._mapping([], "fixture")`,
    `_sequence({}, "fixture")`, `_split_values([], "fixture")`,
    `_check_condition([], "fixture")`, and `verifier_argv([], "fixture")`.
  - `test_workflow_loader_rejects_non_mapping_root`: write YAML `[]` to a
    temporary path and assert `load_workflow(path)` raises contextual `TypeError`.
  - `test_cli_type_errors_are_contextual_without_tracebacks`: use subprocesses
    with `check=False` to run workflow assertions on YAML `[]`, data-copy
    assertions `config` on a fixture whose `.devcontainer/devcontainer.json`
    contains `[]`, and the workflow `v2` contract on an otherwise valid
    fixture with `verify_opencode2.run` replaced by `[]`. For each, assert
    nonzero status, relevant path/field text in stderr, and no `Traceback`.
  Keep CLI tests even where the old CLI already passes: they protect the
  upcoming exception-type change.

- [ ] **Step 3: Add failing compatibility/callback regressions.**
  In `tests/test_validation_environment.py`, add:
  - `test_python_floor_accepts_310_and_rejects_39`: call
    `require_supported_python((3, 10, 0))`, expecting `None`; assert
    `ValueError` matching `Python 3.10` for `(3, 9, 0)`.
  - `test_old_python_rejected_before_setup_side_effects`: patch
    `sys.version_info` to `(3, 9, 0)`; call both `check_prerequisites` and
    `setup_environment`, asserting `ValueError` and that mocked
    `subprocess.run` was never called and no cache directory was created.
  - `test_mock_callbacks_capture_each_iteration`: extract the existing
    prerequisite-test callback factories as described in Step 6, retain
    callbacks from at least two distinct iterations, invoke them after the
    loop, and assert each uses its original `outputs` or missing `command`.

- [ ] **Step 4: Run the new regression tests to establish RED.**
  Run `PYTHONPATH=tests "$TEST_PYTHON" -m unittest test_opencode_helpers.ValidationTypeTests test_validation_environment.EnvironmentTests -v`.
  Expected: wrong-type tests fail with existing `ValueError`, and the new
  Python-floor helper/callback factories are missing. Verify failures are
  attributable to the intended changes, not imports or missing dependencies.

- [ ] **Step 5: Upgrade both pins and configure the Python target.**
  Change only Ruff's `rev` to `v0.17.7` and requirements to `ruff==0.17.7`.
  Create `ruff.toml` with `target-version = "py310"`; do not add lint
  selection/ignore overrides. Run `make setup_tests`, reselect `TEST_PYTHON`,
  and confirm `"$TEST_PYTHON" -m ruff --version` reports 0.17.7.
  Run `pre-commit install-hooks` explicitly to provision the pinned hook
  environments before the offline validation runs; this must not autoupdate
  any pins. Discover the installed Ruff hook binary rather than copying a cache
  path from this session.

- [ ] **Step 6: Implement the semantic fixes.**
  Implement `require_supported_python` using the supplied version tuple,
  preserving the Python-floor diagnostic and calling it first in both entry
  points. Change the wrong-type raises exercised in Step 2 to `TypeError`;
  add `TypeError` to the relevant CLI exception handlers, and update callers'
  assertions only for deliberately changed invalid-type cases. Preserve
  `ValueError` expectations for invalid syntax/values; do not broaden every
  assertion to accept either exception.
  In `EnvironmentTests`, extract test-local static factories
  `make_version_runner(outputs: dict[str, str])` and
  `make_command_lookup(command: str)` returning the existing callbacks; their
  parameters bind each iteration independently and support Step 3's delayed
  invocation test.

- [ ] **Step 7: Apply behavior-preserving lint fixes across all Python paths.**
  Remove non-executable shebangs after verifying interpreter-based call sites.
  Add explicit `check=False` where callers inspect return codes or assert
  failures, preserving existing `check=True` calls. Bind any other loop
  closures explicitly, combine equivalent Docker-stub branches and nested
  contexts, parenthesize intentional string concatenation, sort imports, and
  remove obsolete `noqa` directives. Review any safe automatic fixes; never
  run `--unsafe-fixes`. Leave independent pinned-version fixtures unchanged.

- [ ] **Step 8: Verify focused regressions and all-file compliance.**
  Repeat Step 4's command; expected: all tests pass. Run
  `"$TEST_PYTHON" -m ruff check --no-cache tests` and
  `"$TEST_PYTHON" -m ruff format --check --no-cache tests`.
  If formatting needs changes, apply the formatter, review the diff, and
  repeat both checks. Expected: no lint violations and all Python files
  already formatted. Confirm no repository-owned Python paths were omitted.

- [ ] **Step 9: Verify shared configuration and complete source gates.**
  Run Ruff `check --show-settings tests/test_helper/test_environment.py` with
  both the source-environment binary and the 0.17.7 hook-environment binary;
  confirm both resolve the repository `ruff.toml` and Python 3.10 target.
  Run `make test_source` and `env -u SKIP pre-commit run --all-files`;
  expected: Python tests, source BATS, and every hook pass. Include new
  `ruff.toml` in the task-owned staged files so pre-commit's all-files
  discovery includes it; preserve any unrelated staged content.

- [ ] **Step 10: Verify repeatability and review compatibility.**
  Record `git diff --binary HEAD` before and after a second
  `env -u SKIP pre-commit run --all-files`; require identical tracked-file
  diffs and a passing run. Review changed syntax/APIs for Python 3.10 support.
  If Python 3.10 is available with provisioned dependencies, run unittest
  discovery under it; otherwise explicitly report that only the available
  interpreter was exercised. Do not claim static Ruff targeting proves
  runtime compatibility.

- [ ] **Step 11: Review and commit the migration.**
  Run `git diff --check` and review the exact task-owned diff. Confirm no
  unrelated hook pins, Dockerfiles, rule suppressions, or fixture version
  strings changed. Stage only Task 2's named paths.
  Commit message: `chore: upgrade Ruff to 0.17.7 and fix Python checks`.
  Report verification evidence and any interpreter limitation.

## Wiki Context Used

The approved spec records the wiki context: repository map, architecture,
testing, operations, and open questions. Source validation and environment setup
remain authoritative; no wiki maintenance is required by this plan.

## Source-Grounding Notes

- Confirmed: `tests/run-source-tests.sh` discovers `test_*.py` and lints all
  Python helpers; existing contracts use unittest and disposable fixtures.
- Confirmed: CLI handlers currently catch `ValueError`; several wrong-type
  raises are flagged by Ruff 0.17.7, so handlers need coordinated changes.
- Confirmed: the current dependency environment is available via
  `python3 tests/test_helper/test_environment.py check`; requirements content
  participates in its cache identity.
- Inferred: two cohesive implementation tasks are sufficient; parallel
  implementation would overlap Python test files.
- Uncertain until execution: remaining diagnostics after the explicit target
  and new tests, Python 3.10 interpreter availability, and final gate results.

## Plan Self-Review

- Spec coverage: matching pins, all Python fixes, shared target, runtime guards,
  CLI errors, drift mutations, explicit setup, documentation, and repeatable
  full-source/pre-commit gates each have an owning task.
- Step scan: tests have names/assertions, code interfaces have paths/signatures,
  and verification steps specify commands and pass conditions.
- Review fixes: added malformed-pin cases for the validator's exact-pin
  requirement and explicit hook provisioning before offline validation.
- Interface consistency: the pin validator is test-local; the Python-floor
  helper lives in the setup module; callback factories remain test-local.
- Review focus: all five listed failure modes have explicit tests in Tasks 1–2.
- Scope/proportion: retain the existing runner and two lint owners; no new
  synchronization system, dependencies, or unrelated refactoring. No known
  spec gap remains. Implementation has not started.
