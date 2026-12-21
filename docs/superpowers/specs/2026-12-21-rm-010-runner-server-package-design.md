# RM-010: Check Runner.Server package identity with jq

## Intent and scope

Use one Bash/jq helper from the offline package fixtures and the built-base
BATS suite. Confirm that the installed Runner.Server is the pinned upstream
release for the expected architecture, is executable on `PATH`, and has its
self-contained runtime files. Reject a bad package before starting it. The
base suite must still verify a real loopback connection-data response and
bounded shutdown through the existing startup probe.

Keep the Dockerfile's installation checks, release pin, package layout, updater,
image entry points, and CI policy. Keep the Python runtime and downstream
tools. Add no Python code or fixtures; remove only the Python package checks
and their tests. Changes to process management and HTTP behavior belong to
[RM-011](../../wiki/roadmap.md#rm-011). Leave the existing native-CI selection
gap ([RM-019](../../wiki/roadmap.md#rm-019)) outside this change.

## Approaches

1. **Share a helper between source and image BATS (selected).** Move the
   runtime verifier's package checks to Bash and jq. Reuse that helper on
   disposable packages and against the image installation. This gives the
   migrated checks behavioral coverage without changing image construction.
2. **Also share the helper with the Dockerfile.** This could consolidate
   overlapping installation checks, but the recipe validates more files and
   asset manifests than the runtime verifier. Moving that boundary would widen
   the build context and acceptance scope with no need for RM-010.

## Package gate and startup

- The helper accepts the install directory, expected version, and expected
  release architecture (`x64` or `arm64`). Require a nonempty version and
  reject unsupported architectures. Require a readable upstream
  `Runner.Server.deps.json` containing one JSON document, exactly one
  `Runner.Server/` library entry, the matching version and `project` type, and
  a `.NETCoreApp,Version=…/linux-<arch>` runtime target. Other library entries
  are allowed. Report the failed check and return nonzero on invalid input.
- Require the same regular files as the existing Python verifier: the
  `Runner.Server` apphost, `Runner.Server.dll`, `Runner.Server.runtimeconfig.json`,
  `System.Private.CoreLib.dll`, `libcoreclr.so`, `libhostfxr.so`, and
  `libhostpolicy.so`. The apphost must be executable. Resolve `Runner.Server`
  on `PATH` and compare its canonical path with the installed apphost. A
  symlink to the apphost is valid; a different executable or no command fails.
  The helper inspects the package without executing it.
- Keep one ordered Runner.Server case in `tests/runtime/test-base-runtime.bats`.
  Read the expected pin from the mounted checkout's `Dockerfile` and keep the
  `dpkg` architecture mapping. Run the shared gate against `/opt/runner-server`
  and assert success before invoking the existing Python smoke test with the
  checked apphost. Assert the smoke test succeeds separately: if the package
  passes but startup fails, the BATS case must fail and
  `tests/run-image-tests.sh` must exit nonzero. Narrow the Python entry point
  to receive that executable; leave its process, HTTP, and cleanup logic in place.
- The existing Dockerfile checks remain the build-time gate, including
  manifest-declared native, managed, resource, and web assets. Package
  architecture here means the manifest target matching the requested
  architecture; native execution is separate evidence.

## Test dispositions

| Existing coverage | Failure it prevents today and disposition |
| --- | --- |
| `ReleaseTests.test_manifest_accepts_both_architectures_and_changed_pins` | A hard-coded pin or architecture breaks valid releases. Replace with source BATS accepting x64 and arm64 at two pins, using a fixture directory with spaces and the expected `PATH` symlink. |
| `ReleaseTests.test_manifest_rejects_wrong_version_architecture_and_incomplete_layout` | A stale/wrong release, wrong architecture, invalid metadata, or absent server DLL passes validation. Replace with individual fixture mutations, including malformed JSON and missing DLL; assert the diagnostic for the affected check. |
| `ReleaseTests.test_manifest_rejects_missing_apphost` | A package with no apphost passes. Replace with a fixture whose otherwise valid package has only the apphost removed. |
| `ReleaseTests.test_manifest_rejects_missing_self_contained_runtime` | A partial self-contained package passes. Extend the missing-file checks to each required file, one removal at a time, and name the missing file in the failure. |
| `ReleaseTests.test_manifest_rejects_duplicate_nonproject_and_nonexecutable` | An ambiguous project, wrong library type, or nonexecutable apphost passes. Replace with isolated mutations of each condition. |
| `ReleaseTests.test_cli_requires_path_to_installed_apphost` | The wrong command can be launched. Put a distinct executable ahead of the real fixture symlink on `PATH` and require rejection without executing it; also cover absent lookup. In the built image, prove that failed validation does not invoke startup. |
| Eight Python `StartupTests` | Preserve coverage for early exit, isolated successful startup, timeout/reaping, malformed or redirected/slow HTTP, forced kill, premature exit after readiness, and nonzero shutdown. Keep the existing tests and fixtures discoverable. |
| OpenCode BATS recipe checks: target-architecture archive, release identity, essential files, Dockerfile jq continuation, native prerequisites and image ancestry | Wrong asset choice, lost build-time validation, broken recipe continuation, or missing prerequisites can break an image build. Keep them: the new helper fixtures do not execute or replace that recipe. Keep the README installation and opt-in startup contract as well. |
| OpenCode BATS runtime wiring grep and base-image Runner.Server case | A wrong checkout pin or failed startup must fail actual image validation. Keep and update the real image case; retire the grep after the built-image probes show that a wrong pin blocks startup, a startup failure fails image validation after a matching package passes, and the real smoke check succeeds after restoring the apphost. |
| `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites` | A focused suite can pass while missing from `make test_source`. In the same change, register `tests/test-runner-server-support.bats` in `tests/run-source-tests.sh` and add it to the existing selection assertion. |

## Verification and delivery

1. Add the focused offline BATS suite and demonstrate a relevant failure in
   isolation. For example, make the gate accept an additional `Runner.Server/`
   project in a disposable copy; the duplicate-project regression must fail.
   Restore the gate and confirm the regression passes. Prove all replacement
   package fixtures while the six Python package cases are still present.
2. Build the native base image from the RM-010 revision under a disposable
   local tag. Run the base runtime suite with external networking disabled.
   Run these probes before retiring the runtime wiring grep:
   - Use disposable container state and a checkout fixture to reject a wrong
     pin and other Finish-criteria inputs (duplicate project, wrong executable,
     missing runtime files). Use a recording shell sentinel to show that
     startup is not reached.
   - In separate disposable container state, keep the package valid and replace
     only `/opt/runner-server/Runner.Server` with an executable shell sentinel
     that records invocation and exits nonzero. Keep the real `PATH` symlink
     pointing to that location. Confirm the shared package gate passes, then
     run `tests/run-image-tests.sh` and require the invocation record, a failing
     Runner.Server BATS case with a startup-failure diagnostic, and a nonzero
     image runner exit. This establishes that validation failed at startup
     after package validation succeeded.
   - Restore the real executable by running a clean container from the same
     image with the unmodified checkout. Require `tests/run-image-tests.sh` to
     pass, including package validation, real startup, successful loopback
     connection-data readiness, and clean bounded shutdown.

   Do not count x64 and arm64 source fixtures as native image execution on both
   platforms.
3. After retiring the superseded coverage, run the focused Runner.Server and
   OpenCode source suites, the retained Python startup suite, the focused
   selection regression, `make test_source`, and the base runtime suite.
   Keep source checks offline after setup. A blocked image build or test is
   a verification gap.
4. Update `CONTRIBUTING.md` and grep every wiki `## Source map` for changed,
   renamed, or removed paths. Update affected claims, maps, and dates in the
   same change. Audit the whole wiki with both checklists, report findings by
   page and line before fixes, then recheck. Preserve evidence scoped to
   historical commits and avoid unrelated test or roadmap changes.
5. Verify the integrated outcome on the actual default branch before marking
   RM-010 delivered. Preserve unrelated local edits and use a clean checkout of
   the integrated commit for verification. Record the commit, relevant files,
   checks, and results; distinguish source, built-image, hosted CI, and
   publication evidence. If an essential check cannot be substantiated, keep
   the prior status and document the gap. Refresh the roadmap summary, report
   the next eligible title and copyable ID (or blocker), then stop.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) locate
  the source and base-image test entry points and their Python callers.
- [Roadmap](../../wiki/roadmap.md#rm-010) defines the Finish criteria and
  the boundary with the startup conversion. The
  [BATS-first design](2026-12-18-bats-first-design.md#test_runner_server_runtimepy-14)
  supplies the original test dispositions.
- [Testing](../../wiki/testing.md) and [operations](../../wiki/operations.md)
  separate offline validation, native runtime checks, and publication.
- [Architecture](../../wiki/architecture.md) and
  [configuration](../../wiki/configuration.md) identify the base-image
  installation, upstream layout, and GitHub Actions validation boundary.
  [Open questions](../../wiki/open-questions.md) records historical runtime
  and publication evidence that does not establish this change's outcome.

## Source-grounding notes

- **Confirmed from source:** `Dockerfile` chooses the target-platform archive,
  checks metadata and shipped files, and exposes `Runner.Server` through a
  symlink. `tests/test_helper/runner_server_runtime.py` validates the installed
  package and then starts it. `tests/test_runner_server_runtime.py` contains the
  six package and eight startup regressions. `tests/runtime/test-base-runtime.bats`
  takes its version from `/repo/Dockerfile`; `Makefile` and `scripts/ci/native.sh`
  both invoke `tests/run-image-tests.sh` with the checkout mounted. The source
  runner explicitly selects suites and denies real Docker/curl/wget calls.
- **Inferred from source:** Bash and jq are already available in the relevant
  environments and suffice for the package gate. The current Python startup
  probe can accept the checked executable without any change to readiness or
  shutdown behavior.
- **Still uncertain:** ARM64 Docker is available locally, but a fresh build,
  integrated image results, and any hosted CI or publication evidence remain
  to be obtained. GitHub's default branch and the remote HEAD were confirmed
  as `main` at `83644f5` during design; recheck at integration.
