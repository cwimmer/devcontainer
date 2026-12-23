# RM-016: Switch source validation to the BATS tool cache

## Intent and scope

Make the source suite BATS-only without waiting for a new base image.
Developers on the previous published base and CI hosts without an image seed
keep the same Make entry points. Setup may provision tools; routine checks
must fail with recovery instructions rather than installing or repairing them.

Keep the Dockerfile seed, its Python helper and requirements, the Ruff
pre-commit hooks, downstream Python tooling, the separate workflow parser,
CI's pre-commit environment, and CI policy. Add no Python, including inline
scripts and fixtures. This project retires the checkout's Python **test**
environment; it does not remove Python from the image or startup checks.

## Approaches

1. **Direct cutover, retaining the startup prerequisite gate (selected).**
   Use the existing shell setup and check commands for source validation.
   Post-start provisions through Make while retaining the current published-base
   readiness check. This preserves its failure behavior without implementing a
   second image prerequisite checker just before RM-017.
2. **Move the startup prerequisite gate to Bash in the same cutover.**
   This removes the startup dependency on the legacy helper, but preserving
   the gate requires equivalent host-tool and baked-image checks before setup.
   That adds scope and overlaps RM-017's image work.

## Entry points and failure behavior

- `make setup_tests` runs `bash scripts/bats-tools.sh setup`. Use its existing
  per-tool reuse and pin rules: a matching published seed can populate an empty
  cache offline; a host without a seed can fetch missing pinned tools on
  explicit setup. Warm setup reuses the valid cache offline. The default is
  `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats`, overridable by an
  absolute `DEVCONTAINER_BATS_CACHE` outside the checkout. The checkout does
  not migrate or delete the old cache.
- `.devcontainer/post-start.sh` keeps its prerequisite and checkout-root
  checks, then calls `make setup_tests`, provisions the workflow parser, and
  installs the Git hooks and their environments, in that order. The first
  failed stage stops subsequent work. Preserve inherited Git-state isolation
  and idempotence, including existing hooks and conflicting `core.hooksPath`.
  The prerequisite command uses system Python to inspect the host and baked
  seed; it does not provision a test venv. The replacement of the test
  dependency stage is through Make, so it needs no second setup path.
- `tests/run-source-tests.sh` validates selection first, then obtains the
  verified cache path from `bash scripts/bats-tools.sh check`. Invoke the
  checked `bats/bin/bats` by absolute path, prepend its directory to `PATH`,
  and set both `BATS_LIB_PATH` and `DEVCONTAINER_BATS_LIB_PATH` to the checked
  cache directory. Source suites must load the verified helpers even if
  libraries are also installed under `/usr/local/share`.
  An absent or stale cache fails before running suites and points to explicit
  setup; the contributor guide gives `make setup_tests` as the repository
  recovery command. Keep the cache check free of Git fetches and cache writes;
  its disposable verification probe can still use temporary scratch space.
  The separate workflow parser retains its own offline check and recovery
  command.
- Remove the Ruff check and format subprocesses, unittest discovery, and the
  special dispatch that only existed to skip unittest for a focused run.
  Keep the explicit default source list and focused allowlist, the accepted
  basename, `tests/`-relative and absolute spellings, argument order, and
  rejection of runtime suites, unknown options and partial selections before
  any child runs. Keep setup-check and BATS failure statuses, Make environment
  isolation, and the `docker`/`curl`/`wget` guard's exit `97` on a recorded
  denial even if a test swallowed it.

## Test disposition and proof

Use the [original inventory](2026-12-18-bats-first-design.md#test-decisions)
as guidance. The method names below describe the baseline at `4b9c6a7`.
Exercise the surviving checks against the listed failures before deleting
the overlapping Python files. Prefer BATS and existing shell fixtures; no
new suite or Go helper is expected.

| Current `test_validation_environment.py` cases | Failure prevented and disposition |
| --- | --- |
| `test_python_floor_accepts_310_and_rejects_39`, `test_old_python_rejected_before_setup_side_effects`, `test_interpreter_and_platform_identity_affect_fingerprint` | The old test setup accepted an unsupported interpreter, did work before rejecting it, or reused another interpreter's environment. Source provisioning no longer selects or runs a Python interpreter. Check the retained startup Python floor with a one-time compatibility probe; retain the normal built-image success path and the BATS orchestration case that stops on prerequisite failure. |
| `test_mock_callbacks_capture_each_iteration` | The Python test mocks could report another iteration's command output. The mocks are being retired; no replacement. |
| `test_fingerprint_changes_for_each_dependency_but_not_unrelated_pins`, `test_invalid_missing_and_duplicate_pins_fail` | Pin drift could reuse stale BATS tools, invalid declarations could be accepted, or unrelated pins could invalidate a good cache. Use the existing BATS pin cases. Changes to Python requirements no longer select checkout source tools. |
| `test_empty_cache_overrides_fall_back_outside_checkout` | Empty overrides could put dependencies inside the checkout. Use the existing BATS default, XDG, and unsafe-override case. |
| `test_incomplete_or_mismatched_cache_fails_with_setup_guidance`, `test_setup_failure_never_marks_environment_complete`, `test_valid_cache_checks_and_repeated_setup_do_not_install`, `test_setup_reuses_matching_tools_and_repairs_incomplete_cache` | A check could accept an incomplete runtime or provision tools, a failed setup could publish incomplete state, or a warm setup could reinstall. Exercise existing failed-cold and damaged-runtime BATS cases plus the real Make entry point; retire the old manifest and venv assertions. |
| `test_helper_loading_supports_nested_tests_and_spaced_library_path` | A nested suite could resolve the wrong root or fail to load helpers from a spaced path. Run the existing nested BATS case with the real loader and both libraries. |
| `test_matching_image_tools_are_reused_and_stale_helper_is_excluded` | A good image could fetch unnecessarily, or a stale/missing tool could be reused. Exercise the existing seed mismatch, incomplete seed, and library content cases. |
| `test_git_fixture_never_targets_inherited_repository` | Setup or its fixtures could inspect or modify an unrelated Git checkout. Exercise the existing BATS decoy and inherited Git-selector cases, and startup's separate hook-isolation case. |
| `test_prerequisites_reject_missing_and_wrong_versions`, `test_prerequisites_require_valid_published_image_setup` | Startup could begin setup despite missing or incompatible tools or an invalid baked seed. Keep persistent negative coverage against the real gate for one representative wrong tool version and one invalid seed, alongside the built-image success case. Keep the startup suite's independent stop-on-failure checks. Use one-time probes for the remaining host compatibility edges rather than translating the Python mock matrix. |
| `test_cache_detects_broken_link_even_with_valid_manifest`, `test_fingerprint_symlink_is_rejected_before_running_its_tools`, `test_setup_repairs_file_or_symlink_at_cache_location_without_touching_target` | An invalid cache entry could be accepted, or check/setup could follow unsafe links, run their targets, or damage them during repair. Exercise the existing BATS safety case and include a non-directory entry if needed for the current cache contract. |
| `test_setup_waits_for_shared_cache_lock` | Overlapping setup calls could publish partial state or provision twice. Run the existing concurrent BATS setup case and check the resulting usable cache and provisioning count, without depending on a particular lock implementation. |

`test_validation_contracts.py` now contains only `RuffPinContractTests`. Its
eight methods check matching pins and coordinated bumps, mismatch diagnostics,
missing or duplicate declarations, duplicate YAML keys, unsafe YAML tags,
comments and unrelated dependencies, malformed pins, and live repository pin
agreement. They prevent mistakes in a comparison whose purpose was keeping
source-runner Ruff and hook Ruff aligned. The source runner will no longer run
Ruff; retire those tests and their private loader, without replacing the
comparison or changing the hook and seed pins.

Update `tests/test_helper/source-runner.bash` and its two callers to record the
exact `bats-tools.sh check` invocation followed by BATS, with no Python or Ruff
on the fixture path. Have the BATS recorder verify its invocation path, the
result of `command -v bats`, and the exact values of both library variables
against the path returned by the check. Use a distinguishable ambient BATS
sentinel and conflicting inherited library values. These assertions must fail
if the runner leaves the old values in place or relies on the loader's global
fallback. Retain the independent default inventory and focused registration
check, invalid selections, failure injection, Make isolation and external
sentinels. If a source suite does become necessary, register it in the same
change and verify selection independently.

Extend the existing prerequisite case in `tests/runtime/test-base-runtime.bats`
with two persistent negative checks. Run the real `prerequisites` command
first with a temporary `PATH` shim reporting a wrong pre-commit version.
Assert exit `1` and the expected-version diagnostic. Then run with normal
tools but temporarily hide one required alias in the disposable container's
baked seed. Restore the alias in the same scoped operation, even on failure,
before reporting assertions; leave the target untouched. Assert exit `1`
and the published-base rebuild diagnostic. Keep a successful real gate check
with normal tools and the intact seed. No Dockerfile, seed interface, or
Python change is needed. `test-container-startup-support.bats` still checks
that a failed prerequisite stops setup, parser provisioning and hook
installation and retains its checkout and hook scenarios.

One-time compatibility probes during the cutover exercise a missing tool and
an unsupported Python interpreter through the real startup gate, checking
diagnostics and that later stages do not run. These supplement the persistent
BATS cases; they do not become a second prerequisite test matrix.

## Verification and integration

1. Show a relevant failure and its fix. In a disposable checkout, break a
   cached BATS execution component while leaving `--version` intact. Verify
   `make test_source` rejects the stale cache with explicit setup guidance
   without fetching, mutating the cache or dispatching the suites. Repair via
   `make setup_tests`, then rerun successfully. Also use a disposable runner
   mutation asking the helper to `setup` instead of `check`, and a separate
   mutation omitting `DEVCONTAINER_BATS_LIB_PATH`. Require the focused runner
   fixture to reject each mutation and pass after restoration. The second
   failure must identify the library path mismatch even if image helpers are
   present. Run the surviving failure cases in the table before deleting the
   Python files. In particular, exercise the persistent BATS prerequisite
   case on a disposable built base: both invalid inputs must be rejected
   with their expected diagnostics and the intact gate must pass. Run the
   existing startup stop-on-failure case and the one-time compatibility probes.
2. After the cutover, run the affected source suites through
   `bash tests/run-bats.sh tests/test-bats-support.bats tests/test-source-runner-support.bats tests/test-container-startup-support.bats`,
   then run unfiltered `make test_source` with
   external networking disabled and no checkout Python test venv. Verify exact
   default membership and focused dispatch. Keep the parser and pre-commit
   environments available where their own scenarios require them.
3. Test fresh `make setup_tests` on a digest-pinned previous published base
   with no checkout cache, using its existing image tools. Test fresh setup
   on a seedless Ubuntu 24.04 CI-equivalent host with the source workflow's
   prerequisites, including the separate workflow parser and pre-commit
   environments. On that host, ensure the fallback helpers under
   `/usr/local/share` are absent. After fresh setup, disconnect external
   networking and require both the focused wrapper and unfiltered
   `make test_source` to pass. Repeat `make setup_tests` offline in both
   environments and verify it reuses the same tools with no fetch or
   replacement. Rerun both source commands offline after the warm setup on
   the seedless host. Record environment, digest where applicable, commands
   and results. Run the real lifecycle on the published base, with isolated
   checkout and hook state. Build the base from the integrated revision and
   run the runtime suite with networking disabled to verify the retained seed
   and tools.
   Report local CI-host reproduction separately from a hosted job.
4. Update the contributor guide and the affected wiki pages and links.
   Search every `## Source map` for changed and retired paths. Preserve
   historical evidence with revision-pinned links and keep the owner's
   existing roadmap changes. Set `updated:` to the edit date on each edited
   wiki page. Run the full repository wiki audit and personal roadmap checks;
   report findings with page and line references before fixing drift, then
   recheck. Refresh the roadmap summary.
5. Reconfirm the actual default branch and verify the integrated commit there
   before marking RM-016 delivered. Record the commit, files, checks and
   results. Keep local source, published-base compatibility, built-image,
   hosted CI, and publication evidence distinct. Retain the prior status and
   document gaps if essential verification is missing. Recheck prerequisites,
   explain the next eligible BATS-first project and provide one copyable
   `Roadmap ID = RM-…` line, or explain why none qualifies. Stop there.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) locate
  the entry points, setup helper and affected suites.
- [Testing](../../wiki/testing.md), [operations](../../wiki/operations.md)
  and [configuration](../../wiki/configuration.md) describe setup and recovery,
  parser and hook boundaries, and source versus runtime test execution.
- [Architecture](../../wiki/architecture.md) explains the published-base
  dependency; [open questions](../../wiki/open-questions.md) records historical
  publication evidence, which does not establish compatibility with this change.
- [Roadmap](../../wiki/roadmap.md#rm-016) records RM-016 as next, its delivered
  prerequisites, the owner's RM-012 and RM-013 closures, and the separation
  from seed and hook retirement.

## Source-grounding notes

- **Confirmed from source:** [Make](../../../Makefile),
  [post-start](../../../.devcontainer/post-start.sh), and the
  [source runner](../../../tests/run-source-tests.sh) currently use the Python
  helper directly or through Make. [BATS tools](../../../scripts/bats-tools.sh)
  already has separate `setup` and `check` commands. The
  [workflow](../../../.github/workflows/image-build.yaml) calls Make and
  separately provisions pre-commit and the parser. The
  [runtime suite](../../../tests/runtime/test-base-runtime.bats) checks the
  existing image prerequisites and seed separately. The
  [startup fixture](../../../tests/test-container-startup-support.bats) stubs the
  prerequisite executable. The [common loader](../../../tests/test_helper/common.bash)
  falls back to `/usr/local/share` when `DEVCONTAINER_BATS_LIB_PATH` is unset
  or empty. The [BATS setup suite](../../../tests/test-bats-support.bats)
  and [source-runner suite](../../../tests/test-source-runner-support.bats)
  cover the tool and runner contracts independently.
- **Inferred from source:** The cutover can use the existing cache interface
  and suites as-is structurally, with targeted fixture updates. The image
  prerequisite gate need not be reimplemented to switch the checkout's setup.
- **Still to verify:** Git remote metadata reported default branch `main` at
  `2019ffe`; the inspected local prerequisite records were at `4b9c6a7`.
  A registry inspection resolved `ghcr.io/cwimmer/devcontainer:latest` to
  index `sha256:30cd7a28829dc0ab82ed9765396b372fa856e64f274ff55a5010301dd8860790`;
  compatibility, runtime, hosted CI, and publication results are pending.
