# Coordinated Ruff upgrade and Python compliance

Status: self-reviewed and approved by the user. Implementation has not begun.

## Intent

Upgrade Ruff without weakening lint checks or breaking the source tests.
The user selected coordinated pins with a drift guard and explicitly requires
fixing all Python code to comply with the new version.

## Approaches

1. **Coordinated pins and a drift guard (selected):** retain dedicated Ruff
   hooks and source-suite linting, upgrade both pins together, and test that they
   match. Minimal workflow change, with two pins still requiring coordination.
2. **Source suite as sole Ruff owner:** remove dedicated hooks and maintain one
   requirements pin. Avoids duplicate linting but changes the existing workflow.
3. **Automated synchronization:** extend the refresh workflow to coordinate pins
   and dependency setup. Reduces manual maintenance but adds updater complexity.

## Design

- Pin `.pre-commit-config.yaml` and `tests/requirements.txt` to Ruff 0.17.7,
  the newest upstream tag observed during investigation.
- Fix all lint violations in all 11 repository-owned Python files under
  `tests/`, including helpers. Review safe fixes and make semantic changes
  deliberately; do not run blanket unsafe fixes.
- Preserve Python 3.10+ support and intentional prerequisite rejection checks.
  Set Ruff's Python target explicitly to `py310`, shared by both lint entry
  points. Preserve the runtime rejection checks even if they require a small,
  tested refactoring to express their intent to Ruff.
- Make subprocess failure handling explicit without converting intentional
  negative-test results into unexpected exceptions.
- Resolve shebang/executable mismatches according to how each file is invoked.
  Preserve helper execution and test discovery.
- Review exception-type changes together with callers and regression tests so
  malformed-input validation continues to fail closed. If invalid-type checks
  raise `TypeError`, update their callers and command-line exception handlers,
  and test that malformed input still produces a concise diagnostic and a
  nonzero exit rather than an uncaught traceback.
- Add a regression contract that compares the hook revision, without its `v`
  prefix, with the exact requirements version. Exercise both matching and
  mismatching fixtures so this is not merely a hard-coded version assertion.
  The contract belongs in the existing Python source-contract suite and must
  reject missing or duplicate Ruff declarations with an actionable diagnostic.
- Keep independent mocked dependency fixtures independent; do not mechanically
  update every old version string in tests.
- Refresh the test dependency environment explicitly with `make setup_tests`.
  Routine validation remains offline and does not install dependencies.
- Document coordinated Ruff upgrades and the expected response to pin drift.

## Boundaries

No blanket rule ignores, weakened tests, unrelated hook upgrades, image builds,
changes to `make pre-commit` semantics, or edits to the external submodule.
Future autoupdates may still require a coordinated requirements update; the
guard exposes this rather than silently synchronizing dependencies.

## Acceptance

- All repository-owned Python files pass Ruff 0.17.7 lint and format checks.
- The drift regression rejects mismatches and accepts coordinated version bumps.
- Missing or duplicate Ruff declarations fail clearly rather than silently
  selecting an arbitrary pin.
- `make test_source` and `pre-commit run --all-files` both pass with matching pins.
- A second pre-commit run produces no additional tracked-file changes.
- Existing negative-test and prerequisite-validation coverage remains effective.
- Invalid-type validation paths retain useful diagnostics and nonzero CLI exits.
- Python 3.10 compatibility is checked through the explicit Ruff target and
  review of syntax/API changes. Claim execution on Python 3.10 only if that
  interpreter is available and the tests actually run under it.

## Self-review

- **Exception handling:** `workflow_assertions.py` and
  `data_copy_assertions.py` currently catch `ValueError`, but Ruff flags several
  type-validation raises. Clarified that exception changes include CLI handlers,
  callers, and regression coverage; changing only the raises is insufficient.
- **Python compatibility:** Ruff 0.17.7's observed default target is Python 3.11,
  while this repository promises Python 3.10+. Made `py310` explicit and
  distinguished static compatibility checks from actual interpreter execution.
- **Drift guard completeness:** equality alone could overlook ambiguous
  declarations. Added missing/duplicate-pin rejection and kept valid version
  changes independent of hard-coded test fixture versions.
- **Scope and execution:** the selected approach and Python compliance work are
  covered without updater automation, unrelated tool updates, or image builds.
  No remaining design blocker was found. Implementation results are unverified.

## Wiki context used

- `docs/wiki/README.md` and `repo-map.md`: relevant source and test entry points.
- `docs/wiki/architecture.md`: shared source gate and dependency setup.
- `docs/wiki/testing.md`: lint ownership and offline validation boundaries.
- `docs/wiki/operations.md`: upgrade and validation separation.
- `docs/wiki/open-questions.md`: no unresolved question blocking this upgrade.

## Source-grounding notes

- **Confirmed-from-source:** `Makefile:89-93` autoupdates before checking;
  `.pre-commit-config.yaml` and `tests/requirements.txt` independently pin Ruff
  0.14.0; `tests/run-source-tests.sh` runs requirements-managed Ruff.
  `tests/test_helper/workflow_assertions.py` and
  `tests/test_helper/data_copy_assertions.py` handle validation exceptions at
  their CLI boundaries; Bash fixture wrappers invoke Python helpers via
  `python3`, not by executing their source paths directly.
- **Confirmed-by-execution:** cached Ruff 0.14.0 passes lint and formatting for
  `tests/`; cached Ruff 0.17.7 reports 47 lint violations and passes formatting
  for the same 11 files. No Python fixes have been applied.
- **Inferred-from-source:** preserving the two lint entry points and testing pin
  equality is the smallest change consistent with the selected approach.
- **Still-uncertain:** final code-change size and regression outcomes require
  implementation and verification. Passing image validation is not claimed.
