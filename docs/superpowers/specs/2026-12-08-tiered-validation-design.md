# Source-only commit validation and complete remote validation

Status: Approved by the user on 2026-12-08.

## Intent

Catch repository and updater regressions before commit without requiring a
developer laptop to build or run container images. Require the remote
`/update-devcontainer` workflow to perform complete validation before reporting
success. Keep `make upgrade` a pin updater, not a validation command.

The motivating regression is reproducible with:

```sh
python3 tests/test_helper/data_copy_assertions.py config .
```

The current helper expects Docker-in-Docker v2 and its historical options,
extensions, lock version, and digest, while the checked-in configuration uses
v4 with changed options, extensions, and lock metadata. Detecting this mismatch
requires neither Docker nor an image.

## Decisions and constraints

- The user selected option B: validation at commit time and in the remote
  command, not automatically inside `make upgrade`.
- Laptop validation must not build, pull, or run images or require a Docker
  daemon. Mocked Docker orchestration tests remain eligible.
- The remote command must run source validation, build all three image variants
  for linux/amd64 and linux/arm64, and runtime-check the host-native images.
- Runtime checks of the other architecture under emulation are out of scope.
- Unchanged Dockerfile pins are not a reason to skip remote validation.
- Validation must fail on inconsistent expectations, not regenerate expectations
  from the same configuration and thereby conceal regressions.
- Missing prerequisites or skipped required checks are not a passing result.

## Approaches

### A: Validate within the updater as well

Make `make upgrade` run source tests in addition to the commit and remote gates.
This provides immediate feedback to direct updater callers but changes the
updater's contract and adds coupling to test dependencies. Not selected.

### B: Shared checks, separate updater — selected by the user

Keep the updater focused on editing pins. Reuse a source-only test entry point
from pre-commit, remote validation, and CI. Require complete image validation
only on the remote machine and in existing image CI paths.

Tradeoff: successful `make upgrade` means only that pin updates completed;
validation is a separate required step before a successful commit or remote
completion.

## Design

### 1. Explicitly separate source and image-runtime suites

Create an explicit source-only suite and a separate built-image runtime suite.
Use structural separation or explicit maintained suite lists, not a blacklist
of test names. Every existing test must have an intentional home.

The source suite includes configuration assertions, Dockerfile/README contracts,
workflow semantics, updater behavior with mocked discovery, Python helper
regressions, volume-copy orchestration with mocked Docker, and Make/verifier
orchestration with mocked Docker.

The image suite includes checks that rely on the installed contents of an
image, including `file` smoke tests and existing BATS/gh/OpenCode smoke checks.
Do not count running a laptop's `file` binary as image-runtime evidence.

Existing BATS and gh updater check-only tests currently contact real version
APIs. Convert those source-tier scenarios to deterministic fixtures, reusing
the updater fixtures where possible. Real discovery still happens during the
actual upgrade operation; tests do not need live APIs.

Retain negative and failure-propagation tests. In particular, mock-based tests
that invoke Make image targets must never escape to real Docker or recursively
launch the complete validation suite.

### 2. One laptop-safe source-test entry point

Add `make test_source` as the documented source-only test entry point. It runs
all source-tier BATS scenarios and Python regressions, with the existing Python
lint/format checks retained. It does not invoke pre-commit, preventing recursion
when called by a pre-commit hook.

Make BATS helper resolution portable rather than requiring writes to
`/usr/local/share`. Provision pinned BATS and helper dependencies explicitly
using the repository's existing version pins; provision Python requirements
from `tests/requirements.txt` in an isolated environment. Document a one-time
host setup path that requires no container build or system-Python modification.

Routine source-test execution must not download dependencies on every commit.
Use a reusable environment/cache keyed by relevant dependency pins, or require
explicit setup when it is stale. Report actionable setup errors rather than
silently skipping tests. Cache files are not tracked repository changes.

These host setup and caching details are design proposals, not additional
requirements attributed to the user.

### 3. Pre-commit enforcement

Keep the existing yamllint, ShellCheck, actionlint, and Ruff hooks. Add a local
hook that runs the complete source suite once, without passing changed
filenames. Run it on every normal commit, including configuration-only commits,
rather than filtering only shell or Python changes.

Let pre-commit provide its normal staged-change isolation; do not implement
custom stashing or staging logic. Document installation and direct manual
execution. A failing source test must produce a nonzero hook exit and block a
normal commit. Git hooks remain locally bypassable; CI is the authoritative
backstop.

Do not make the test hook call `make pre-commit`, which currently installs and
updates hooks. Validation must not autoupdate hook revisions.

### 4. Complete remote validation

Add a single full-validation entry point, `make test_all`, which runs the
existing configured lint hooks against all files, source validation, and the
multi-platform image checks for base, OpenCode v1, and OpenCode v2. Source
validation must finish before expensive builds begin.

Reuse existing image targets and their failure behavior. Avoid unnecessary
duplicate source-suite executions and base builds where practical, without
weakening prerequisites. The full entry point must not call the updater or
install/autoupdate hooks. Pre-commit's source hook must not create a dependency
cycle; share the underlying source runner rather than dispatching full
validation from the hook.

Update `/update-devcontainer` to:

1. Run `make upgrade` and stop/report failure if updating fails.
2. Inspect the entire checkout diff, not only the three Dockerfiles.
3. Run `make test_all` even when no pins changed.
4. Treat any required failed, unavailable, timed-out, or skipped check as
   incomplete/failed validation, never successful completion.
5. Report source/lint, per-image architecture builds, and native runtime
   outcomes, including host architecture. Keep CI and publication claims
   separate from locally observed evidence.

Use at least the command's existing 20-minute per-image allowance. Full
validation does not publish, push, or trigger remote workflows.

Both derived recipes currently resolve the published base image. Preserve
that behavior and state the evidence boundary; changing image ancestry is
outside this work.

### 5. CI and regression repair

Run the shared source-only gate before any image build in the GitHub Actions
workflow. Provision host test prerequisites explicitly. Preserve the existing
image verification and publication failure gates; source-only success is not
a substitute for image checks.

Repair the stale devcontainer assertions to reflect the intentionally checked-in
v4 configuration, its lock metadata, and extension list. Preserve independent
assertions for OpenCode v2 selection, isolated persistence, and forbidden
migration/config mounts. Add negative coverage so missing/incorrect feature
configuration and mismatched lock metadata remain detectable.

## Acceptance evidence

- Reproduce the motivating failure in the source tier before repairing it.
- Run the complete source suite with real Docker unavailable; it passes after
  the assertion repair and cannot build/run/pull images.
- Show that source-only tests perform no live version-discovery requests.
- Show a configuration-only regression fails the commit hook; check normal
  staged-change behavior without modifying the developer's own staged work.
- Show missing/stale dependencies fail with setup guidance.
- Test remote command contracts and full-target orchestration with mocks:
  unchanged pins still validate, source failures prevent builds, image failures
  propagate, and both architectures plus native checks are required.
- Verify `make upgrade` and individual upgrade targets remain pin-only.
- On a capable machine, run the full entry point and report actual results.
  Where unavailable during implementation, explicitly report that limit.
- Update the README and affected wiki testing/operations/configuration maps
  to document both tiers, setup, evidence limits, and updater-only semantics.

## Non-goals

Automatic edits to make failed tests pass; building images on laptops; enforced
non-native runtime coverage; migration validation; repairing the separately
documented doctl architecture issue; publication changes; preventing deliberate
Git-hook bypass; or altering the updater's supported version lanes.

## Wiki context used

- [Index](../../wiki/README.md) — selected task-relevant pages.
- [Repo map](../../wiki/repo-map.md) — located command, updater, tests, and hooks.
- [Architecture](../../wiki/architecture.md) — image ancestry and mocked checks.
- [Open questions](../../wiki/open-questions.md) — kept unrelated runtime gaps
  outside the scope and avoided overstating evidence.
- [Testing](../../wiki/testing.md) — runner dependencies, lint hooks, and image
  verification boundaries.
- [Operations](../../wiki/operations.md) — upgrade, image, and publication paths.

## Source-grounding notes

**Confirmed from source:**

- `Makefile`: upgrade is pin-only; existing test targets build images; derived
  targets depend on base verification; `make pre-commit` autoupdates hooks.
- `.pre-commit-config.yaml`: existing hooks lint/format but do not execute tests.
- `.opencode/commands/update-devcontainer.md`: currently requests native tests
  but allows an early unchanged-Dockerfiles exit.
- `tests/run-bats.sh`: installs Python dependencies into a new temporary
  directory for each run and then runs Ruff and BATS.
- `tests/test-bats-support.bats` and `tests/test-gh-support.bats`: mix source
  contracts with live updater check-only requests and absolute helper loads.
- `tests/test-file-support.bats`: mixes a README check with runtime checks.
- `tests/test_helper/updater.bash` and
  `tests/test_helper/image-build.bash`: already provide useful isolated mocks.
- `tests/test_helper/data_copy_assertions.py` and `.devcontainer/`: contain the
  reproduced configuration expectation mismatch.
- `.github/workflows/image-build.yaml`: currently builds the base before
  executing its BATS gate.
- `Dockerfile`: pins BATS plus bats-support and bats-assert.

**Inferred from source:** much of the suite can run cheaply on a host after
dependency setup, but the mixed suites and absolute helper paths must be
separated before claiming portable laptop validation.

**Still uncertain:** source-suite wall-clock time on the actual laptop and
current remote image results. No numeric laptop time target or unobserved
runtime/publication success is promised.

## Builder discretion

Choose file layout, dependency-cache implementation, supported host setup
commands, and fixture organization consistent with repository conventions.
Do not introduce a container dependency in the source tier, silently omit
existing tests, or alter the selected updater-only contract.
