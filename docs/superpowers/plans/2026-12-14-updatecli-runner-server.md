# Updatecli and Runner.Server Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Install pinned Updatecli and Runner.Server in the shared base image with existing upgrade workflows and offline/runtime validation.

**Architecture:** Add Updatecli through asdf and retain Runner.Server's complete self-contained upstream archive under `/opt/runner-server`. Extend the existing pin updater and Make targets; keep offline source checks separate from bounded native-image HTTP tests. Both OpenCode variants continue to inherit the published base without recipe changes.

**Tech Stack:** Ubuntu 24.04, Docker Buildx, Bash, asdf, jq, GNU Make, BATS, Python 3.10+ standard library/unittest, pre-commit.

**Spec:** [Approved design, including review revisions](../specs/2026-12-14-updatecli-runner-server-design.md). Read it before this plan.

## Global Constraints

- Add `ARG UPDATECLI_VERSION=0.126.0` and `ARG RUNNER_SERVER_VERSION=3.14.0`; do not rediscover initial pins.
- Support `linux/amd64` and `linux/arm64`; map Runner.Server `amd64` to `x64` and `arm64` to `arm64`.
- Install Updatecli through `https://github.com/updatecli/asdf-updatecli.git` and generate `updatecli $UPDATECLI_VERSION` in `/usr/local/share/asdf-tool-versions`.
- Preserve normal opt-in asdf selection; do not modify the checkout's `.tool-versions`.
- Preserve the complete self-contained glibc Runner.Server layout at `/opt/runner-server`; expose `/usr/local/bin/Runner.Server` as its apphost symlink.
- Ensure `ca-certificates`, `libc6`, `libgcc-s1`, `libgssapi-krb5-2`, `libicu74`, `libssl3t64`, `libstdc++6`, `tzdata`, and `zlib1g` without interactive setup.
- Preserve installed tools, upgrade modes, shared-backup replacement, non-transactional aggregate failures, and all image variants.
- No automatic server startup, runner registration/configuration, downstream changes, Updatecli manifests, replacement updater, separately installed .NET SDK/runtime, or unrelated upgrades.
- Do not assume `Runner.Server --version`; check its upstream manifest and HTTP startup independently.
- Updatecli runtime selection uses temporary HOME, the generated defaults symlink, `ASDF_DATA_DIR=/root/.asdf`, removal of `ASDF_UPDATECLI_VERSION`, and `updatecli version --disable-version-check`.
- Bound server readiness to 30 seconds, HTTP requests to at most 2 seconds, graceful shutdown to 5 seconds, and forced-kill wait to 5 seconds.
- Run `make test_source`, `pre-commit run --all-files`, and `make test`; distinguish multi-platform builds from host-native execution and publication.
- At execution time load the worktree skill before choosing an isolated workspace, TDD before code, and verification-before-completion before claims/commits. Preserve the approved but initially uncommitted spec revisions when creating that workspace.
- Use Conventional Commits, stage explicit task-owned paths, and never discard existing work or modify backup files in the real checkout as test fixtures.

## Review Focus

1. Temporary HOME must not hide installed asdf tools or let a version override bypass generated defaults — Task 3 tests exact environment/selection wiring.
2. HTTP failure, malformed JSON, or a non-string/draft/prerelease tag must never become a captured version or mutate an individual pin/backup — Task 2 failure matrix.
3. A new-tool failure in `--all` must preserve that pin while healthy tools update; the shared Dockerfile backup need not remain unchanged — Task 2 aggregate failures.
4. Wrong-version/wrong-architecture or incomplete Runner.Server packages must fail before being treated as usable — Tasks 1 and 3 manifest/layout contracts.
5. An early exit, hanging server, invalid HTTP response, or ignored termination must fail with logs and bounded child cleanup — Task 3 lifecycle mocks.

## File Map

| Path | Responsibility |
| --- | --- |
| `Dockerfile` | Two pins, asdf installation/defaults, native libraries, architecture-selected release extraction and manifest assertion |
| `scripts/update-versions.sh` | Two tool mappings, stable GitHub discovery/validation, dispatch and help |
| `Makefile` | Two pin-only individual upgrade targets; existing aggregate route unchanged |
| `tests/test_helper/updater.bash` | Deterministic new release metadata |
| `tests/test_helper/updater-curl.bash` | Exact new GitHub endpoint routing |
| `tests/test-opencode-support.bats` | Existing installation/source, updater, Make routing, and aggregate test home |
| `tests/test_validation_contracts.py` | Include both new targets in the pin-only contract |
| `tests/test_helper/runner_server_runtime.py` (new) | Manifest/layout verification and bounded server lifecycle/HTTP check |
| `tests/test_runner_server_runtime.py` (new) | Offline unittest fixtures/mocks for that helper |
| `tests/runtime/test-base-runtime.bats` | Actual Updatecli defaults/version and Runner.Server image checks |
| `README.md`, `CONTRIBUTING.md` | Tool availability, upgrade use, activation, verification boundaries |
| `docs/wiki/{architecture,configuration,testing,operations,repo-map}.md` | Affected source-grounded wiki documentation |
| `docs/wiki/README.md` | Refresh index only if descriptions change |

Keep existing source-suite allowlists and `tests/run-image-tests.sh` unchanged:
the chosen BATS file and `tests/test_*.py` discovery already include these tests.
Do not change either derived Dockerfile or image build orchestration.

## Execution Setup

- [ ] Read `AGENTS.md`, the approved spec, and this plan in the execution workspace.
- [ ] Inspect `git status --short`; preserve existing design-document changes.
- [ ] Run baseline `make test_source`; record any pre-existing failure.
  If the cache is missing/stale, use explicit `make setup_tests`, then retry;
  routine source tests must not install dependencies or access version APIs.

Focused source command used below:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats
```

For focused Python runs select the provisioned interpreter in the same shell:

```sh
TEST_PYTHON="$(python3 tests/test_helper/test_environment.py check)/venv/bin/python"
"$TEST_PYTHON" -m unittest discover -s tests -p test_runner_server_runtime.py -v
```

Do not use `make pre-commit` as validation: it autoupdates unrelated hooks.

---

### Task 1: Install Both Tools in the Base Image

**Files:** Modify `Dockerfile` and `tests/test-opencode-support.bats`.

**Interfaces:**
- Consumes: existing root-owned asdf setup, jq, apt layer, generated defaults.
- Produces: the two ARG pins and installed Updatecli default; `/opt/runner-server/Runner.Server`, its complete archive contents, and `/usr/local/bin/Runner.Server`.
- Produces: build-time jq validation against `$RUNNER_SERVER_VERSION` and the mapped runtime architecture; no new production helper script.

- [ ] **Step 1: Add failing source contracts to the existing BATS file.**
  Add named tests with these assertions:
  - `"Updatecli installation and generated defaults share the ARG pin"`:
    exact `ARG UPDATECLI_VERSION=0.126.0`, explicit upstream plugin,
    `asdf install updatecli $UPDATECLI_VERSION`, generated
    `"updatecli $UPDATECLI_VERSION"`, README-independent at this stage.
  - `"Runner.Server keeps a target-architecture self-contained release"`:
    exact `ARG RUNNER_SERVER_VERSION=3.14.0`, stage `ARG TARGETARCH`,
    `amd64 -> x64`, `arm64 -> arm64`, unsupported-architecture failure,
    pinned upstream URL, complete extraction into `/opt/runner-server`,
    executable preservation, temporary download cleanup, and apphost symlink.
  - `"Runner.Server installation validates upstream release identity"`:
    jq assertion reads `Runner.Server.deps.json`, checks the expected project
    entry and runtime target using the build arguments, and fails the RUN on
    mismatch; no self-authored version stamp or server `--version`.
  - `"Runner.Server native prerequisites preserve existing image variants"`:
    require every Global Constraints apt package, scoped noninteractive apt
    setup, and unchanged published-base FROM in both derived Dockerfiles.
  Follow existing source contract conventions; inspect relevant RUN commands,
  not unrelated token occurrences. Do not contact upstream from source tests.
  Use the existing helper style for exact pinned source assertions:

  ```bash
  @test "Updatecli installation and generated defaults share the ARG pin" {
      grep -Fx 'ARG UPDATECLI_VERSION=0.126.0' "$REPO_ROOT/Dockerfile"
      grep -F 'asdf install updatecli $UPDATECLI_VERSION' "$REPO_ROOT/Dockerfile"
      grep -F '"updatecli $UPDATECLI_VERSION"' "$REPO_ROOT/Dockerfile"
  }
  ```

  Complete that test with the upstream-plugin assertion described above.

- [ ] **Step 2: Run the focused source command.**
  Expected: new installation contracts fail because the pins/installations
  are missing; existing scenarios pass.

- [ ] **Step 3: Implement the base Dockerfile additions.**
  Extend the existing apt command, using `DEBIAN_FRONTEND=noninteractive` only
  for installation as needed. Add Updatecli beside existing asdf plugins.
  Download Runner.Server with `curl -fsSL`, map `TARGETARCH` with an explicit
  error branch, and extract all archive members directly into the install
  directory (no strip-components: release files are at archive root).
  Use `&&`/explicit exits so mapping, download, extraction, or jq failures fail
  the build. Require a single matching `Runner.Server/<pin>` project library
  and runtime-target name ending `/linux-<mapped arch>`, then expose the symlink.
  Do not run the legacy dependency installer or start the service.

- [ ] **Step 4: Run focused source tests, then `make test_source`.**
  Expected: both pass; no network/image calls occur. Actual archive execution
  remains unverified until Task 4's image gate.

- [ ] **Step 5: Commit only these task paths.**
  Run `git diff --check`, inspect the diff, stage both named files, and commit:
  `feat(image): install pinned Updatecli and Runner.Server`.

### Task 2: Add Independent Upgrade Lanes and Make Integration

**Files:** Modify `scripts/update-versions.sh`, `Makefile`,
`tests/test_helper/updater.bash`, `tests/test_helper/updater-curl.bash`,
`tests/test-opencode-support.bats`, and `tests/test_validation_contracts.py`.

**Interfaces:**
- Consumes: Task 1's `UPDATECLI_VERSION` and `RUNNER_SERVER_VERSION`.
- Produces: CLI tool keys `updatecli` and `runner-server`, their individual Make
  targets, and automatic `--all` participation with existing modes/exit behavior.
- Internal Bash functions: `get_latest_stable_github_version(tool, repository)`
  prints one normalized stable version or returns nonzero with stderr diagnostics;
  `validate_release_tool_version(tool, version)` validates only these two keys
  and returns success unchanged for other tool keys.
- Dispatcher calls the discovery helper with `updatecli/updatecli` or
  `ChristopherHX/runner.server`; no changes to other discovery algorithms.

- [ ] **Step 1: Add deterministic fixtures and failing single-tool tests.**
  Route both exact `https://api.github.com/repos/<repository>/releases/latest`
  URLs in `updater-curl.bash`; default each response to
  `{"tag_name":"v9.9.9","draft":false,"prerelease":false}`.
  Use existing setup/snapshot helpers and parameterize both new tool keys:
  - `"new base tools discover stable releases independently"`: assert success,
    pin `9.9.9`, exactly the selected URL, and complete files equal a one-line
    substitution in the base Dockerfile.
  - `"new base tools preserve explicit and backup modes"`: use explicit
    `8.7.6`, assert no requests, exact one-line edit, original base backup,
    untouched derived files, other pins, and unrelated backup sentinels.
    With `--no-backup`, assert existing backups unchanged and absent ones absent.
  - `"new base tools keep non-mutating operations unchanged"`: exercise
    check-only discovery/explicit and same-version selection with backups absent
    and present; assert every file/backup byte-identical and correct request set.
  - `"new base tool failures before mutation preserve files and backups"`:
    for each tool and normal/check-only modes, test transport failure, empty
    response, invalid JSON, `null`, `[]`, `{}`, absent/null/numeric/array/object
    tag, `draft:true`, `prerelease:true`, missing/wrong-type flags, and tags
    `v1.2`, `v01.2.3`, `v1.2.3-rc.1`, `v1.2.3+build`.
    Assert nonzero, tool-specific diagnostic, and snapshot preservation with
    backup absent/present. Test explicit `v1.2.3`, `1.2`, `01.2.3`, `1.02.3`,
    `1.2.03`, whitespace, prerelease/build suffix, empty and missing values;
    assert failure before writes/backups, without discovery requests.

- [ ] **Step 2: Extend aggregate and Make acceptance tests.**
  Add both ARG names to each existing aggregate `base_args` array and both URLs
  to the exact aggregate request list; retain expectations for all older tools.
  Add `"aggregate new-tool discovery failures preserve only the failed pin"`:
  independently fail each new discovery with `--all`, derive expected complete
  Dockerfiles from the snapshot, leave that ARG unchanged, update healthy pins,
  require all expected requests and nonzero summary naming the failed tool.
  Do not assert that a healthy base update preserves the shared backup.
  Add `"Make routes new upgrades independently and preserves all-tools route"`:
  `make -s -n` must succeed and emit exactly the updater invocation for
  `upgrade-updatecli -> --tool updatecli`,
  `upgrade-runner-server -> --tool runner-server`, and `upgrade -> --all`;
  reject the other individual tool selector in each individual output.
  Add both new targets to `test_upgrade_targets_remain_pin_only`; keep every
  existing forbidden verification/setup/build assertion.
  Use these routing assertions in the named Make test:

  ```bash
  run make -s -n -C "$REPO_ROOT" upgrade-updatecli
  assert_success
  assert_output --partial 'scripts/update-versions.sh --tool updatecli'
  refute_output --partial '--tool runner-server'
  run make -s -n -C "$REPO_ROOT" upgrade-runner-server
  assert_success
  assert_output --partial 'scripts/update-versions.sh --tool runner-server'
  refute_output --partial '--tool updatecli'
  run make -s -n -C "$REPO_ROOT" upgrade
  assert_success
  assert_output --partial 'scripts/update-versions.sh --all'
  ```

- [ ] **Step 3: Run focused BATS and `make test_source`.**
  Expected: new tool/Make scenarios fail because mappings/functions/targets
  are absent, not due to unexpected fixture URLs or broken old fixtures.

- [ ] **Step 4: Implement discovery, validation, mappings, help, and Make targets.**
  Fetch with `curl -fsSL` and explicitly check its exit status. Validate exactly
  one JSON release object with false draft/prerelease flags and a stable
  v-prefixed tag, then strip `v`. Accept canonical prefix-free explicit versions
  with each component matching `(0|[1-9][0-9]*)`.
  Reject failures explicitly even when invoked inside conditional aggregate
  processing; only version data goes to stdout. Call the new explicit validator
  before update/check-only decisions alongside the existing OpenCode validator.
  Register both keys in both mapping arrays and discovery dispatch/help.
  Add phony individual Make recipes following existing echo/updater conventions;
  retain `upgrade: ... --all` and the existing shared mutation/backup functions.

- [ ] **Step 5: Run focused BATS, then `make test_source`.**
  Expected: all existing/new scenarios pass, including exact aggregate results
  and the expanded pin-only Python contract, without live discovery.

- [ ] **Step 6: Commit the six task paths after `git diff --check`.**
  Commit message: `feat(upgrades): maintain Updatecli and Runner.Server pins`.

### Task 3: Verify Installed Versions and Bounded Server Startup

**Files:** Create `tests/test_helper/runner_server_runtime.py` and
`tests/test_runner_server_runtime.py`; modify
`tests/runtime/test-base-runtime.bats` and `tests/test-opencode-support.bats`.

**Interfaces:**
- Consumes: Task 1 layout and `/repo/Dockerfile` pins inside the image.
- Python helper `verify_release(install_dir: Path, version: str, runtime_arch: str) -> None`:
  validates apphost/dependency/runtime files and a single matching project
  library plus runtime-target suffix; raises `ValueError` for invalid packages.
- Python helper `smoke_server(executable: str) -> None`: starts the actual PATH
  command with fixed bounds, checks HTTP readiness, cleans up, and raises
  `RuntimeError` with captured logs on startup/readiness/cleanup failure.
- CLI `python3 tests/test_helper/runner_server_runtime.py VERSION RUNTIME_ARCH`:
  requires `x64` or `arm64`, verifies `/opt/runner-server`, requires PATH command
  resolution to its apphost, and runs the smoke check. Returns zero only on
  verified readiness and cleanup; expected errors produce concise stderr/nonzero.
  BATS maps `dpkg --print-architecture` to that runtime architecture.

- [ ] **Step 1: Write failing offline Python helper tests.**
  Add fixture/mocked tests with these exact names and assertions:
  - `test_manifest_accepts_both_architectures_and_changed_pins`: temporary
    apphost (executable), DLL, deps/runtimeconfig files; accept `3.14.0` and
    `9.8.7` for both suffixes without hard-coded helper versions.
  - `test_manifest_rejects_wrong_version_architecture_and_incomplete_layout`:
    reject wrong/duplicate project library, non-project type, wrong runtime
    target, malformed JSON/shapes, missing apphost/DLL/deps/runtimeconfig, and
    nonexecutable apphost; no Popen call on failed CLI verification.
  - `test_cli_requires_path_to_installed_apphost`: reject a missing PATH command,
    wrong resolved path, and unsupported architecture before starting anything.
  - `test_smoke_requires_expected_connection_data`: mock listening log on
    `http://127.0.0.1:54321`; only HTTP 200 JSON with `instanceId` and
    `locationServiceData.serviceDefinitions` satisfies readiness. Assert the
    request is `/_apis/ConnectionData`, timeout at most 2, and child argv is
    `[executable, "--urls", "http://127.0.0.1:0"]`.
  - `test_smoke_isolates_writable_state_and_reaps_on_success`: assert temporary
    cwd/HOME/XDG_DATA_HOME/XDG_CACHE_HOME/TMPDIR, child termination/wait, and
    temporary directory removal; retain shipped defaults, no credentials.
  - `test_smoke_bounds_early_exit_timeout_bad_response_and_forced_cleanup`:
    simulate child exit, absent/invalid listening log, HTTP errors/non-200/
    malformed JSON/missing fields, hung readiness, and ignored terminate.
    Patch monotonic time/process/HTTP boundaries (no real sleeps or sockets);
    require failure logs, total readiness deadline 30, terminate wait 5,
    kill fallback/wait 5, reaped child, and removed temporary state.
  Import the helper through the existing test-helper sys.path pattern.
  A minimal incomplete-layout case needs no real process fixture:

  ```python
  def test_manifest_rejects_missing_apphost(self):
      with tempfile.TemporaryDirectory() as directory:
          with self.assertRaises(ValueError):
              verify_release(Path(directory), "3.14.0", "x64")
  ```

- [ ] **Step 2: Add failing runtime-wiring source contracts in BATS.**
  Add `"Updatecli runtime check preserves installed asdf data and normal defaults"`:
  inspect the runtime test for temporary HOME/cwd and generated symlink,
  literal `ASDF_DATA_DIR=/root/.asdf`, `env -u ASDF_UPDATECLI_VERSION`, and
  `updatecli version --disable-version-check`; expected version comes from the
  Dockerfile and generated defaults, not an asdf version override.
  Add `"Runner.Server runtime check compares the checkout pin and bounds startup"`:
  require BATS invocation of the new helper with the Dockerfile pin and mapped
  architecture, and no server `--version` or success-on-timeout shortcut.

- [ ] **Step 3: Run focused Python tests and focused source BATS.**
  Expected: helper import/new wiring tests fail because implementation is absent.

- [ ] **Step 4: Implement the Python helper interfaces.**
  Use only the standard library. Resolve/verify the installed apphost; parse JSON
  metadata instead of a custom version stamp. For smoke use Popen output to a
  temporary log file, a monotonic deadline, loopback port parsed from the
  listening log, and `urllib.request` with proxy-free loopback access.
  Retry readiness only within the deadline and cap per-request timeout at the
  remaining budget. Check process exit each iteration. In `finally`, terminate
  and wait, kill/wait if necessary, and always remove temporary state after log
  capture. Any unsuccessful cleanup is failure, never a passing readiness test.
  Use no server settings file, global environment edits, third-party modules,
  version endpoint, production wrapper, or startup hook.

- [ ] **Step 5: Add the two actual image runtime tests to the existing BATS suite.**
  `"Updatecli reports its Dockerfile pin through generated asdf defaults"`:
  read pin, create temporary cwd/HOME and home defaults symlink, run with
  `ASDF_DATA_DIR=/root/.asdf` and `env -u ASDF_UPDATECLI_VERSION`, require zero
  status and parsed `Application:` equality; separately require matching
  `updatecli <pin>` in generated defaults. Clean temporary state on failure too.
  `"Runner.Server matches its release pin and serves connection data"`:
  read pin, map architecture with rejection of unsupported values, call the
  helper through `python3`, and require success. Existing runtime tests remain.

- [ ] **Step 6: Run focused Python tests, focused BATS, and `make test_source`.**
  Expected: all pass offline with no real server/image execution in source tests.
  Actual runtime acceptance runs in Task 4; do not substitute host-installed tools.

- [ ] **Step 7: Commit the four task paths after `git diff --check`.**
  Commit message: `test(image): verify Updatecli and Runner.Server runtime`.

### Task 4: Document and Verify the Complete Change

**Files:** Modify `README.md`, `CONTRIBUTING.md`, affected wiki content pages
from the File Map, and the wiki index only if needed.

**Interfaces:**
- Consumes: Tasks 1–3's installed commands, Make selectors, helper CLI, and tests.
- Produces: accurate user/contributor/wiki guidance and separately recorded
  source, multi-platform build, native-runtime, and publication evidence.

- [ ] **Step 1: Add failing README source contracts to the existing BATS file.**
  Add `"README identifies Updatecli and Runner.Server installation and startup"`:
  assert `| updatecli | asdf |`, a Runner.Server row identifying upstream release
  installation, and the exact sentence `Runner.Server is installed but is not
  started automatically.` (as one line in the README).

  ```bash
  grep -Fx '| updatecli | asdf |' "$REPO_ROOT/README.md"
  grep -Fx '| Runner.Server | upstream release |' "$REPO_ROOT/README.md"
  grep -Fx 'Runner.Server is installed but is not started automatically.' "$REPO_ROOT/README.md"
  ```

- [ ] **Step 2: Run focused BATS.**
  Expected: only the new README contract fails.

- [ ] **Step 3: Update README and contributor instructions.**
  Preserve asdf activation instructions and variant descriptions. Document the
  two upgrade targets, GitHub stable discovery, normalized explicit versions,
  existing check-only/backup options, pre-mutation failure guarantees and shared
  aggregate-backup caveat. Include upstream manifest identity plus bounded HTTP
  startup verification, never a server version flag. Explain that bundled .NET
  8.0.23 follows upstream Runner.Server updates and that upgrades edit pins only.

- [ ] **Step 4: Refresh only affected wiki sections using repo-wiki-superpowers.**
  Record actual installed tooling/defaults in architecture/configuration,
  mappings and new helper/test paths in repo-map source maps, runtime/offline
  boundaries in testing, and upgrades/publication dependency in operations.
  Use current edit dates, correct relative links, complete source maps and
  confidence/gaps; refresh index if edited. Do not create a duplicate roadmap
  task list or mark unexecuted verification/publishing as delivered.

- [ ] **Step 5: Run required source and lint gates.**
  Run `make test_source`, then `pre-commit run --all-files`.
  Expected: zero status with all required checks passing. If hooks change files,
  inspect changes and rerun both until clean. Never autoupdate or skip hooks.

- [ ] **Step 6: Run required image validation with sufficient execution time.**
  Run `make test`. Expected: successful amd64+arm64 base builds, successful native
  load and existing smoke commands, and all real runtime BATS tests passing.
  Inspect the image logs/results; record the actual native platform. A missing
  daemon, unavailable downloads, timeout, or failed check is an explicit blocker,
  not a pass. Fix only task-related issues test-first and rerun the relevant
  gates; obtain direction rather than broadening scope for unrelated failures.

- [ ] **Step 7: Final diff and evidence review.**
  Run `git diff --check` and inspect the full change against the approved spec.
  Confirm no derived recipe, real backup, local tool pin, updater transaction
  behavior, hook pin, or external submodule change. Validate local documentation
  links. Report source/lint results, both build platforms, native runtime
  platform/results, and unavailable evidence separately. Do not claim derived
  inheritance before publication or publish/push as part of this plan.

- [ ] **Step 8: Commit explicit documentation/test paths after checks pass.**
  Include `tests/test-opencode-support.bats` from Step 1 and changed
  README/contributor/wiki paths only. Commit message:
  `docs: document Updatecli and Runner.Server maintenance`.
  Leave a clean task-owned diff and report any unrelated existing changes.

## Plan Self-Review

- Spec coverage: Task 1 owns installation/pins/platform dependencies; Task 2
  owns every updater mode, Make routing and pin-only behavior; Task 3 owns
  isolated asdf selection, upstream identity, lifecycle/error tests; Task 4
  owns documentation, wiki, and all required real verification.
- All three approved review findings have explicit acceptance steps.
- Interfaces agree: Task 1 layout/ARG names feed Tasks 2–3, and Task 3's CLI
  takes a prefix-free pin plus `x64|arm64`, not Docker's `amd64` value.
- Review Focus cases each map to named tests; fixture tests do not promise
  unchanged shared backups during aggregate healthy updates.
- No dependencies, product code, or image builds are installed/run by writing
  this plan. Execution requires a separate user choice and plan review.

## Wiki Context Used

The wiki [index](../../wiki/README.md), [repo map](../../wiki/repo-map.md),
[architecture](../../wiki/architecture.md), and
[open questions](../../wiki/open-questions.md) confirm the existing entry
points, published-base dependency, and no blocking retained question.
The approved spec supplies the previously grounded configuration/testing/
operations context; read those pages before editing them in Task 4.

## Source-Grounding Notes

- **Confirmed-from-source:** current `Dockerfile`, updater mapping arrays and
  processing functions, Make targets, updater fixtures, aggregate BATS
  `base_args`/URL assertions, Python pin-only contract, runtime BATS entry point,
  and test environment discovery match this plan's file boundaries.
- **Inferred-from-source:** reusing the explicitly allowed source BATS file and
  Python filename discovery avoids runner/allowlist changes.
- **Still-uncertain:** image builds, real startup timing, native-library
  resolution, and publication/derived inheritance need execution evidence.
  The base snapshot still uses a published base for derived builds; no plan
  step changes that limitation.
