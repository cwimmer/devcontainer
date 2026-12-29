# RM-020 — Run all pre-commit checks alongside native image tests

**Status:** Proposed for review. Approach A selected. Source snapshot: `057bfd5`.

## Intent and scope

Developers who bypass local hooks should encounter the same source and lint
checks in CI. On pushes and pull requests targeting `main` and every manual
run, check all applicable tracked files, including unchanged files. Keep one
source suite invocation and let native image validation start independently.

## Approaches

- **A. Replace the final command in `source` (selected).** Reuse the provisioned
  runner and both existing result gates. The one-line command also appears in
  `make test_all`; the hook list stays in `.pre-commit-config.yaml`.
- **B. Extract a shared Make target.** Centralize that command at the cost of
  changing the local full-validation path and its tests.
- **C. Add a pre-commit job.** A separate status would require rewiring the
  gates and moving or splitting source setup to avoid a second source run.

## Workflow contract

Keep the `source` job and replace its direct `make test_source` step with
one clearly named, unconditional validation step:

```sh
env -u SKIP pre-commit run --all-files
```

The existing checkout, Dockerfile-pinned pre-commit virtual environment on
`GITHUB_PATH`, Updatecli, BATS and workflow parser setup stay in place.
On a clean hosted runner, allow pre-commit to fetch and install the pinned
hook environments on first use. This requires network access during setup.
Installation or validation failure must fail the job. No cache, Git hook
installation, autoupdate or new tool pin is required by the design.

Let pre-commit select hooks and files using the checked-out configuration.
Today `source-tests` invokes `make test_source` once without filenames because
the checkout contains paths outside `docs/`, even on a docs-only change.
Yamllint, ShellCheck and actionlint retain their filters and exclusions.
Future default-stage file hooks participate without a workflow edit.

Keep triggers, checkout identity, permissions and job dependencies unchanged:

- The selected read-only or trusted matrix can start alongside `source`.
  Both AMD64 and ARM64 retain base verification and both OpenCode editions.
- The always-evaluated `build` check requires successful `source` and selected
  matrix results. Only the unselected matrix may be skipped.
- Trusted main pushes and main dispatches may stage verified digests while
  checks run. Tag promotion still requires an uncancelled eligible run and
  successful `source`, `trusted` and `build` results. A failed, skipped or
  cancelled required result blocks release. PRs and other dispatches stay
  read-only. Preserve release serialization, provenance and head checks.

Leave REUSE independent. Exclude RM-021, commit trailers, versioning, release
policy changes, extra image smoke tests, tool refreshes and changes to local
hooks or the remote updater. CI calls neither `make pre-commit` nor `make test_all`.

## Failure evidence and verification

After both approvals, first demonstrate that the current source-only workflow
fails the new all-files requirement. Record the failing assertion before
changing the workflow. Use existing BATS, Bash and jq fixtures; add no Python.

- In `tests/test-native-ci-support.bats` and `tests/test_helper/native-workflow.jq`,
  check the parsed workflow. Reject source-only or named-hook runs, missing
  `--all-files`, inherited `SKIP`, duplicate source execution, conditional or
  tolerated failures, and dependencies in either direction between source and
  either matrix. Retain mutations for weakened release conditions and check
  that dropping the source result from `build` fails validation.
- Reuse the existing event and result cases against `scripts/ci/aggregate.sh`
  and the release expression. A source or lint failure has the same job result;
  verify refusal even with a successful selected matrix.
- Extend the disposable Git fixture in `tests/test-validation-hooks-support.bats`
  to exercise the validated command with inherited skips, the real local
  source hook and a second local file hook on an unchanged tracked file.
  Observe one recorded Make call and verify that either hook can fail the
  command. Use the fixture Makefile to prevent recursion. Keep remote hook
  downloads outside offline tests and never evaluate arbitrary workflow text.
  Retain `tests/test-full-validation-support.bats` as the independent Make
  regression check.

Report evidence separately:

1. **Local:** run `bash tests/run-bats.sh` separately for each of the three
   suites above, then `make test_source` and `env -u SKIP pre-commit run --all-files`.
   These are separate verification runs. Each CI run invokes the suite once.
2. **Hosted CI:** inspect run results for the exact revision, cold setup,
   hook output, matrix scheduling, aggregate outcome and event permissions
   when available. Offline tests cannot establish hosted behavior.
3. **Publication:** distinguish staging from promotion. Require release logs
   and registry readback tied to the revision before claiming publication.
   No push, dispatch or publication without explicit authorization.

## Documentation and delivery

Update `CONTRIBUTING.md` and the testing, architecture and operations wiki
pages with the implementation. Recheck Source maps before edits, update
affected descriptions, dates and confidence notes, and preserve historical
evidence. Keep RM-020 planned during design. Mark it delivered only after
confirming the actual default integration branch, inspecting the implementation
commit and files there, and recording outcome-specific checks and results.
Retain the prior status and document any missing essential evidence.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md):
  workflow, fixtures and contributor guidance.
- [Roadmap](../../wiki/roadmap.md#rm-020) and
  [source suite decision](../../wiki/roadmap.md#source-suite-rationalization):
  scope and single source gate.
- [Configuration](../../wiki/configuration.md) and [testing](../../wiki/testing.md):
  shared pins, offline fixtures and local hook selection.
- [Architecture](../../wiki/architecture.md), [operations](../../wiki/operations.md)
  and [open questions](../../wiki/open-questions.md): trust boundaries,
  publication and limits of historical evidence.

## Source-grounding notes

- **Confirmed from source:** `.github/workflows/image-build.yaml`,
  `Dockerfile`, `scripts/pre-commit-version.sh` and `scripts/ci/aggregate.sh`
  establish provisioning and result gates. `.pre-commit-config.yaml`,
  `Makefile`, `scripts/update-devcontainer.sh` and `CONTRIBUTING.md` establish
  hook selection and local and remote command boundaries. The tests above and
  `tests/run-source-tests.sh` establish fixture isolation and offline guards.
- **Inferred from source:** replacing the direct call carries lint failures
  through the same gates without a new job or changes to release scripts.
- **Still uncertain:** clean hosted hook installation, actual scheduling and
  publication for the future implementation require revision-specific evidence.
