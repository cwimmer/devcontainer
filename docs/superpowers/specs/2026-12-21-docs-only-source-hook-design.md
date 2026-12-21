# Docs-only source hook exception

## Intent

Avoid running the local source test suite for commits whose existing staged
files are all under `docs/`, while leaving the other pre-commit hooks and CI
unchanged.

## Approaches

- **Selected:** Use pre-commit's filename exclusion, removing `always_run` and
  setting `exclude: ^docs/` on `source-tests`. This is simple but pre-commit
  does not pass deleted files to hooks, so a deletion-only commit outside
  `docs/` can skip the source suite too. The user accepted this tradeoff.
- Keep the hook always enabled and add a staged-change-aware selector. This
  preserves deletion protection but adds implementation complexity; the user
  explicitly chose the filename exclusion instead.

## Behavior and constraints

- Existing staged paths outside `docs/`, including root `README.md`, symlinks,
  and submodules, trigger the source suite; mixed commits trigger it when an
  existing non-doc path matches.
- A docs-only commit skips `source-tests`. Other hooks keep their configuration.
- Deleted paths do not trigger this hook; in particular, deletion-only source
  commits may skip it. A rename to `docs/` can have the same limitation.
- `make test_source`, normal `pre-commit run --all-files` in this repository,
  `make test_all`, and CI continue to run source validation.
- Update the real-Git hook regression tests and contributor documentation.
  Use BATS and do not add repository-authored Python.

## Wiki context used

- `docs/wiki/README.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`,
  `docs/wiki/open-questions.md`, `docs/wiki/testing.md`, and
  `docs/wiki/roadmap.md` describe the repository and current source gate.

## Source-grounding notes

- Confirmed: `.pre-commit-config.yaml` currently uses `always_run: true`;
  `tests/test-validation-hooks-support.bats` checks deletion-only protection;
  `Makefile` and `.github/workflows/image-build.yaml` define full and CI gates.
- Inferred: filtering docs reduces local commit latency without changing CI.
- Uncertain until tested: the exact pre-commit behavior on rename and deletion
  cases in the isolated fixture.
