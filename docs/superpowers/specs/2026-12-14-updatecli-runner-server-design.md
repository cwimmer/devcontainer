# Updatecli and Runner.Server in the base image

Status: approved by the user on 2026-12-14, including the three review
revisions. Implementation has not begun.

## Intent and scope

Make Updatecli and Runner.Server available in the shared development image,
and therefore in both OpenCode variants after publication of the updated base.
Maintain their versions through the existing Make/updater workflow.

This is a contained, cross-cutting image/updater/test change, not a replacement
version-management system.

### Goals and constraints

- Support `linux/amd64` and `linux/arm64`.
- Keep Dockerfile ARGs as the authoritative pins.
- Install Updatecli through asdf and include its pin in
  `/usr/local/share/asdf-tool-versions`.
- Install an upstream Runner.Server release with its complete dependencies and
  expose the case-sensitive `Runner.Server` command on PATH.
- Retain all existing tools, image variants, updater modes, and failure behavior.
- Cover offline source contracts and real image runtime behavior separately.

### Non-goals and anti-goals

No automatic server startup, runner registration, runner configuration,
downstream changes, Updatecli manifests, replacement updater, standalone .NET
SDK/runtime installation, or unrelated tool/version upgrades.
Do not copy only the Runner.Server executable, substitute an installation
version stamp for upstream version evidence, assume a server version flag,
or claim native runtime coverage for both architectures from one host.

## Approaches

1. **Self-contained upstream Runner.Server archive (selected by the user):**
   retain the bundled .NET runtime and application layout. Larger archive, but
   no separately maintained ASP.NET Core runtime or extra version lane.
   Updatecli uses asdf as required.
2. **Framework-dependent upstream archive:** install a separate compatible
   ASP.NET Core runtime. Smaller application archive, but adds runtime
   provisioning and lifecycle management. Not selected.

The selected approach extends existing asdf/binary installation patterns
without changing image ancestry or version-management ownership.

## Image installation

### Updatecli

- Add `ARG UPDATECLI_VERSION=0.126.0` to the base `Dockerfile`.
- Add the upstream asdf plugin explicitly:
  `https://github.com/updatecli/asdf-updatecli.git`.
- Install exactly `$UPDATECLI_VERSION` using the existing asdf pattern.
- Add `updatecli $UPDATECLI_VERSION` to the generated asdf defaults.
- Leave activation opt-in through the existing `.tool-versions` mechanism;
  do not create a global selection or modify the repository's local pins.
- The plugin maps Linux x86_64 and aarch64 to the upstream x86_64 and arm64
  archives. Keep the existing target-platform asdf installation model.

### Runner.Server

- Add `ARG RUNNER_SERVER_VERSION=3.14.0`.
- Declare BuildKit's `ARG TARGETARCH` in the base build stage. Map `amd64` to
  `x64` and `arm64` to `arm64`; reject unsupported values clearly.
- Download with fail-on-HTTP-error behavior from:
  `https://github.com/ChristopherHX/runner.server/releases/download/v${RUNNER_SERVER_VERSION}/runner.server-linux-${runtime_arch}.tar.gz`.
  Use the self-contained glibc archive, not musl or `-fxdependent`.
- Extract the entire archive into `/opt/runner-server`, preserve executable
  permissions, and remove the temporary download. The inspected archives have
  `Runner.Server` directly at their root, not under `bin/`.
- Create `/usr/local/bin/Runner.Server` as a symlink to
  `/opt/runner-server/Runner.Server`. Do not relocate the apphost away from its
  DLLs, dependency manifest, native libraries, runtime configuration, appsettings,
  or web assets. Bundled companion executables remain internal; no extra public
  command aliases are required.
- Ensure the Ubuntu 24.04 self-contained .NET native prerequisites are installed:
  `ca-certificates`, `libc6`, `libgcc-s1`, `libgssapi-krb5-2`, `libicu74`,
  `libssl3t64`, `libstdc++6`, `tzdata`, and `zlib1g`. Extend the existing apt
  layer without removing existing packages. Avoid interactive tzdata setup.
- Do not run the archive's legacy dependency installer: its OpenSSL fallbacks
  do not match the current Ubuntu 24.04 dependency list.
- Do not change image CMD, ENTRYPOINT, exposed ports, startup hooks, global
  globalization settings, or server configuration.

### Release identity

Runner.Server's entry point starts the host and has no supported `--version`
branch. Use the upstream-generated .NET dependency manifest instead:

- `/opt/runner-server/Runner.Server.deps.json` must identify exactly the
  `Runner.Server/${RUNNER_SERVER_VERSION}` project library and matching runtime
  target (`linux-x64` or `linux-arm64`).
- Check this during installation with the already available jq, so both
  architecture builds reject a wrong release or wrong architecture.
- The image runtime tests independently compare the installed manifest with
  the pin read from the mounted checkout's `Dockerfile`, and verify PATH
  resolves to the installed apphost.
- This is upstream package identity evidence, not a claim of cryptographic
  authenticity or a version reported by the live HTTP service.

The initial pins are the latest stable releases observed on 2026-12-14.
Do not silently move them during implementation; later bumps use the updater.

## Version upgrade behavior

Extend `scripts/update-versions.sh`, rather than introducing another updater:

- Map `updatecli` to `UPDATECLI_VERSION` and `runner-server` to
  `RUNNER_SERVER_VERSION`, both in the base `Dockerfile`.
- Discover stable releases through the respective GitHub `releases/latest`
  endpoints for `updatecli/updatecli` and `ChristopherHX/runner.server`.
- For these two new discovery lanes, explicitly check transport/HTTP failure,
  JSON shape, `draft: false`, `prerelease: false`, and a canonical stable
  `vMAJOR.MINOR.PATCH` tag. Strip the leading `v` before writing.
- Explicit versions for these tools use canonical, prefix-free stable
  `MAJOR.MINOR.PATCH` values. Reject empty, malformed, prerelease, build-suffixed,
  or leading-zero versions before any write or backup creation. Explicit
  selection does not contact discovery endpoints or promise asset existence.
- Use explicit error propagation; do not rely on `set -e` inside conditional
  processing. Diagnostics go to stderr, not the captured version value.
- Reuse current single-tool processing, check-only, same-version no-op,
  backup, `--no-backup`, failure reporting, and aggregate iteration.
- Add help entries and `make upgrade-updatecli` / `make upgrade-runner-server`.
  Keep `make upgrade` routed through `--all`; registering the mappings includes
  both new tools automatically.

An individual update changes only its ARG line, not the other new pin, other
Dockerfile content, or either derived Dockerfile. For individual operations,
discovery and input-validation failures before mutation leave files and backups
unchanged, as do check-only and unchanged-version operations. These guarantees
do not extend to arbitrary failures after mutation begins; preserve the existing
backup replacement and restoration behavior without adding transactions.
Aggregate upgrades remain non-transactional: healthy tools may update and the
command returns failure if any tool fails. Because base tools share a Dockerfile,
healthy updates may rewrite its shared backup; do not add per-tool backups or
change the existing overwrite convention.

## Tests and acceptance

### Offline source coverage

- Extend `tests/test_helper/updater.bash` and `updater-curl.bash` with deterministic
  releases and exact endpoint routing for both tools.
- Extend the existing source BATS suite and aggregate assertions in
  `tests/test-opencode-support.bats`; keep the explicit source-suite allowlist.
- Add offline Make routing assertions: `make upgrade-updatecli` invokes
  `scripts/update-versions.sh --tool updatecli`, `make upgrade-runner-server`
  invokes it with `--tool runner-server`, and `make upgrade` continues to invoke
  it with `--all`.
- Extend `test_upgrade_targets_remain_pin_only` in
  `tests/test_validation_contracts.py` to include both new individual targets.
  Preserve the existing prohibition on upgrades invoking setup, verification,
  pre-commit, or image builds.
- For each new tool, cover discovery, explicit selection without HTTP requests,
  normal backups, `--no-backup`, unchanged pins, and check-only in discovery and
  explicit modes with existing/absent backup state.
- Compare complete Dockerfile contents against an expected one-line edit for
  individual updates, and preserve both derived files and the other tool's pin.
- Cover HTTP/transport errors, empty/invalid JSON, wrong JSON types, missing/null/
  malformed tags, draft/prerelease metadata, and invalid explicit versions.
  These discovery and input-validation failures before mutation must leave all
  pins and backups untouched in individual operations. Assert the same
  preservation for check-only and unchanged-version operations, not arbitrary
  post-mutation failures.
- Extend exact aggregate pin and request assertions, check-only preservation,
  and existing partial-failure expectations. Add partial-failure cases for each
  new tool: its pin stays unchanged, healthy lanes still update, and exit is
  nonzero.
- Add source contracts for installation mechanisms, ARG-to-defaults wiring,
  both architecture mappings, native prerequisites, complete archive extraction,
  PATH exposure, release identity validation, README entries, and unchanged
  derived-image ancestry.

### Image runtime coverage

Extend `tests/runtime/test-base-runtime.bats`, already invoked by
`tests/run-image-tests.sh` through Make and CI:

1. Read the expected versions from `/repo/Dockerfile`, not hard-coded tests.
2. Run Updatecli from a temporary directory with temporary HOME and a home
   `.tool-versions` symlink to `/usr/local/share/asdf-tool-versions`.
   Set `ASDF_DATA_DIR=/root/.asdf` to retain access to the image's installed
   tools despite the temporary HOME. Clear an inherited `ASDF_UPDATECLI_VERSION`
   override; select the version normally through asdf and the generated
   `.tool-versions`, not a version override. Require
   `updatecli version --disable-version-check` to exit successfully without
   external version discovery and its `Application:` value to equal the
   Dockerfile pin. Also check the generated default entry matches the pin.
3. Verify Runner.Server is executable on PATH and the upstream dependency
   manifest identifies the expected project version and architecture.
4. Start `Runner.Server --urls http://127.0.0.1:0` from a temporary directory.
   Give the child temporary HOME, XDG data/cache locations, and TMPDIR; use the
   shipped defaults and in-memory database, with no credentials or runners.
   Parse the assigned loopback port from the ASP.NET listening log.
5. Require an HTTP 200 JSON response from the anonymous
   `/_apis/ConnectionData` route with its expected connection-data fields;
   merely surviving a timeout or opening a socket is not sufficient.
6. Bound startup/readiness to 30 seconds, each HTTP request to at most 2 seconds,
   graceful shutdown to 5 seconds, and forced-kill wait to 5 seconds. Always
   reap the child and remove temporary files, including on failure; include
   startup logs in failure output. No external network access is needed.

A small standard-library Python test helper may own subprocess lifecycle,
deadline, log parsing, and HTTP checks; BATS remains the readable test entry
point. Cover helper success, early exit, readiness failure/timeout, malformed
version metadata, and cleanup using offline fixtures or mocks in the existing
Python discovery paths. Do not add runtime dependencies or a production
service-management wrapper.

### Required verification and evidence boundaries

After implementation run, without skipping failing checks:

```sh
make test_source
pre-commit run --all-files
make test
```

Report each command's observed result. `make test` builds both architectures,
then loads and runtime-tests the host-native image only. Build-time manifest
checks cover both downloaded release identities; HTTP/runtime execution covers
only the platform actually run. Missing Docker, unavailable network/upstream
assets, timeout, or skipped checks are blockers or limits, never passing results.

Both derived recipes already inherit `ghcr.io/cwimmer/devcontainer:latest`.
Preserve that relationship and document that publication of the new base is
required before derived builds can inherit the tools. Existing derived targets
resolve the published base, not the independently built local image. Do not
alter build orchestration or claim those targets proved inheritance of an
unpublished base. Actual post-publication derived runtime evidence, if obtained,
must name the tested image and platform separately.

## Documentation

- `README.md`: add Updatecli as asdf-managed and Runner.Server as an upstream
  release installation; explain that the server is installed but not started.
  Retain current default-asdf activation guidance.
- `CONTRIBUTING.md`: document the two individual upgrade targets, normalized
  explicit versions, discovery sources/failure semantics, metadata identity
  check, bounded HTTP smoke test, and build/native-runtime distinction.
- During implementation, update only affected wiki material in
  `architecture.md`, `configuration.md`, `testing.md`, `operations.md`, and
  `repo-map.md`, plus the index if its descriptions change. Keep source maps,
  dates, confidence/gaps, relative links, and intent-versus-delivery accurate.
  Add new helper/test paths to the relevant source maps if created.
- No wiki delivery claims or roadmap commitments are made by this draft.
  Existing unrelated documentation discrepancies are not part of this change.

## Risks and builder discretion

- The inspected stable Runner.Server release bundles .NET and ASP.NET Core
  8.0.23. Its bundled runtime lifecycle/security updates depend on upstream
  releases; this design does not replace or independently upgrade that runtime.
- asdf plugin and Ubuntu package resolution retain the repository's current
  reproducibility limits. No additional checksum/signature framework is added.
- Future upstream packaging, framework, or metadata changes should fail
  installation/tests visibly rather than select another asset or bypass checks.
- Exact shell function names, test-helper filenames, fixture organization,
  and apt-layer formatting are builder choices within these contracts.
- No product implementation or implementation plan begins before approval.

## Builder review

A fresh software-engineering reviewer read the preceding draft and reported
"nothing important left": no material unanswered question blocking an
implementation plan. The current revision addresses the user's subsequent
findings about asdf runtime isolation, Make routing/pin-only coverage, and
pre-mutation preservation guarantees. The user approved the revised spec;
the earlier review does not establish build/runtime results.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md):
  installation, updater, test, and documentation entry points.
- [Architecture](../../wiki/architecture.md): shared image ancestry, pin flow,
  and local-versus-published base boundary.
- [Configuration](../../wiki/configuration.md): asdf defaults and variant pins.
- [Testing](../../wiki/testing.md): offline fixture gate and native runtime suite.
- [Operations](../../wiki/operations.md): upgrade/build/publication separation.
- [Open questions](../../wiki/open-questions.md): existing resolved issues do not
  block this addition.

## Source-grounding notes

- **Confirmed-from-source:** `Dockerfile`, `Dockerfile.OpenCode`,
  `Dockerfile.OpenCode2`, `Makefile`, `scripts/update-versions.sh`,
  `tests/test_helper/updater.bash`, `tests/test_helper/updater-curl.bash`,
  `tests/test-opencode-support.bats`, `tests/test-bats-support.bats`,
  `tests/test-gh-support.bats`, `tests/run-source-tests.sh`,
  `tests/run-image-tests.sh`, `tests/runtime/test-base-runtime.bats`,
  `.github/workflows/image-build.yaml`, `README.md`, and `CONTRIBUTING.md`
  establish the existing installation, update, fixture, and verification model.
  Recent commits retain the separation of offline source and real image checks.
- **Confirmed-from-source (revision):**
  `tests/test_validation_contracts.py::test_upgrade_targets_remain_pin_only`
  dry-runs upgrade targets and rejects setup, verification, pre-commit, and
  image-build commands; both new targets must join that coverage.
  `scripts/update-versions.sh` resolves discovery and validates input before
  calling `update_version`, which replaces backups before editing. Its existing
  behavior does not guarantee unchanged backups for arbitrary mutation failures.
- **Confirmed-from-upstream:** [Updatecli installation](https://www.updatecli.io/docs/prologue/installation/),
  [asdf plugin](https://github.com/updatecli/asdf-updatecli),
  [Updatecli stable release](https://github.com/updatecli/updatecli/releases/tag/v0.126.0),
  [Runner.Server stable release](https://github.com/ChristopherHX/runner.server/releases/tag/v3.14.0),
  its [server entry point](https://github.com/ChristopherHX/runner.server/blob/v3.14.0/src/Runner.Server/Program.cs),
  [connection-data endpoint](https://github.com/ChristopherHX/runner.server/blob/v3.14.0/src/Runner.Server/Controllers/ConnectionDataController.cs),
  and [Ubuntu native dependencies](https://learn.microsoft.com/en-us/dotnet/core/install/linux-ubuntu-install?pivots=os-linux-ubuntu-2404)
  ground the installation and smoke-test choices.
- **Confirmed-from-upstream (revision):**
  [asdf configuration](https://github.com/asdf-vm/asdf/blob/v0.20.2/internal/config/config.go)
  defaults its data directory to `~/.asdf`, expanded against HOME, unless
  `ASDF_DATA_DIR` is set.
  [Updatecli command setup](https://github.com/updatecli/updatecli/blob/v0.126.0/cmd/root.go)
  supports `--disable-version-check` and otherwise performs a post-command
  version check, including for the version command. The revised runtime test
  preserves the installed data directory and disables external discovery.
- **Confirmed-by-archive-inspection:** both v3.14.0 Linux x64 and arm64 archives
  contain `Runner.Server.deps.json` with a `Runner.Server/3.14.0` project entry,
  the corresponding architecture runtime target, and bundled 8.0.23 frameworks.
  The x64 archive also directly confirmed the root-level executable layout,
  executable mode, native runtime files, and default appsettings.
- **Inferred-from-source:** base-only installation is sufficient for inheritance
  after publication; no derived Dockerfile changes are required.
- **Still-uncertain:** real build/runtime outcomes, exact startup behavior in the
  resulting image, and publication/derived inheritance require later execution.
  No implementation checks, image builds, or server startup were run for this
  design.
