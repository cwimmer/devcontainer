# Automatic Container Setup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Opening or restarting the configured dev container automatically provides working source tests and installed, prepared Git hooks without manual development-tool provisioning.

**Architecture:** Retain published-base inheritance. The base image explicitly supplies prerequisites and seeds the existing dependency cache; an exact post-start entry point validates prerequisites, reuses/repairs checkout dependencies, and installs hooks with their environments. Updated-base publication remains a separately authorized delivery prerequisite, not something local Dockerfile verification proves.

**Tech Stack:** Ubuntu 24.04, Docker/Buildx, Dev Containers, Bash 4+, GNU Make/sed/coreutils, Python 3.10+ with venv, unittest, pinned BATS/helpers, pre-commit 4.7.0.

**Spec:** `docs/superpowers/specs/2026-12-09-automatic-container-setup-design.md` (approved).

## Global Constraints

- Development happens exclusively inside the configured dev container.
- Keep `Dockerfile.OpenCode2` inheriting `ghcr.io/cwimmer/devcontainer:latest`.
- Put checkout-independent provisioning in the base `Dockerfile`; remaining setup runs automatically through `postStartCommand`, never `postCreateCommand`.
- Set `waitFor: postStartCommand`; install hooks with `pre-commit install --install-hooks`.
- Never run `make pre-commit` or autoupdate during startup.
- Keep pre-commit at `4.7.0`, Python at `3.10+`, Bash at `4+`, and existing BATS/helper, requirements, and hook pins unchanged.
- Adapt `make setup_tests` / `test_environment.py`; do not introduce a competing dependency installer or maintained pin list.
- Preserve cache overrides, locking, failure visibility, recovery, lint hooks, staged isolation, CI gating, and complete image validation.
- Source checks perform no real image operations or dependency installation. Tests of setup use controlled mocks/disposable repositories.
- Preserve OpenCode mounts, migration isolation, feature lock, and extensions. No unrelated upgrades or validation-tier redesign.
- Do not push, publish, trigger CI, or discard user work. Publication requires separate authorization.
- Missing, blocked, failed, or timed-out verification is not passing evidence.
- Execute red/green steps before implementation; stage only task-owned changes for focused commits.

## Review Focus

- Changed pins with an otherwise healthy image must refresh only the affected dependency, not reuse stale tools or clone matching tools again; Task 1 covers per-component reuse.
- A broken symlink or stale helper checkout must not pass because its manifest is intact; Task 1 tests validity and repair.
- An empty cache override, a spaced checkout, or an inherited Git environment must not redirect setup into the real checkout or OpenCode data; Task 2 tests isolation.
- Existing custom hooks or an incompatible `core.hooksPath` must be preserved, with conflicts visible; Task 2 tests real disposable Git repositories.
- A locally passing base build must not conceal an old published base; Task 3 checks readiness, and Task 4 requires digest-grounded configured startup evidence.

---

## File and Interface Map

| Files | Responsibility |
| --- | --- |
| `tests/test_helper/test_environment.py` | Existing setup/check/path CLI, prerequisite checks, validated image-tool reuse |
| `tests/test_validation_environment.py` | Offline dependency reuse, invalidation, recovery, and locking regressions |
| `Dockerfile` | Explicit packages, pinned pipx pre-commit, setup-input snapshot and seeded cache |
| `.devcontainer/post-start.sh` (new) | Small fail-fast checkout setup entry point |
| `.devcontainer/devcontainer.json` | Exact lifecycle command, readiness wait, published-base pull |
| `tests/test_container_setup.py` (new) | Controlled startup behavior and image-recipe contracts |
| `tests/test_helper/data_copy_assertions.py` | Narrow lifecycle allowlist without weakening isolation |
| `tests/test_validation_contracts.py` | Independent positive/negative configuration regressions |
| `tests/runtime/test-base-runtime.bats` | Actual prerequisite and seeded-cache smoke checks, no installation |
| `tests/run-source-tests.sh` | Only its stale manual-setup comment/guidance, if needed; behavior unchanged |
| `README.md`, affected `docs/wiki/*.md` | Container-only workflow, Source maps, delivery/evidence boundaries |

**Shared interfaces selected for implementation:**

- Preserve `dependency_pins(repo: Path) -> dict[str, str]`, `environment_path(repo: Path, cache_root: Path) -> Path`, and `check_environment(repo: Path, cache_root: Path) -> Path`.
- Extend `setup_environment(repo: Path, cache_root: Path, image_root: Path | None = IMAGE_SETUP_ROOT) -> Path` compatibly. `None` disables image reuse in independent fixtures/CI fallback tests.
- Add `IMAGE_SETUP_ROOT = Path("/usr/local/share/devcontainer-test-setup")`.
- Add `check_prerequisites() -> None` and CLI action `prerequisites`; success is exit 0, errors are stderr/nonzero. Existing `setup|check|path` CLI behavior remains compatible.
- Add `_image_tools(repo: Path, image_root: Path) -> dict[str, Path]`: return only valid, individually matching `bats`, `bats-support`, and `bats-assert` installations. No writes/downloads.
- Add `_check_tools(location: Path, pins: dict[str, str]) -> None`: verify required files, BATS version, and helper Git HEAD/tag consistency using local commands only.
- Image snapshot layout: `<IMAGE_SETUP_ROOT>/Dockerfile`, `tests/requirements.txt`, `tests/test_helper/test_environment.py`, and `tools/{bats,bats-support,bats-assert}` links to existing image installations. All pins come from copied authoritative inputs.
- Preserve cache parent `${DEVCONTAINER_TEST_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-tests}` and layout `<fingerprint>/{venv,bats,bats-support,bats-assert,manifest.json}`. Keep caches out of the checkout/OpenCode volume.
- Exact command: `"postStartCommand": ["bash", ".devcontainer/post-start.sh"]`; exact readiness: `"waitFor": "postStartCommand"`; `build.options` includes `"--pull"`.
- Startup order: anchored prerequisite check; `make setup_tests`; `pre-commit install --install-hooks`; completion message. No tests/autoupdate/image operations in this script.
- Existing Make, hook configuration, CI, remote driver, and image-runner entry points remain unchanged unless an identified regression requires a narrowly scoped adjustment.

## Task 1: Reuse Valid Image Dependencies Through the Existing Provisioner

**Files:** Modify `tests/test_helper/test_environment.py`, `tests/test_validation_environment.py`.

**Interfaces:** Produce prerequisite/reuse interfaces above; preserve cache identity's dependency/interpreter/platform inputs and existing CLI callers.

- [ ] **Step 1: Add failing isolated dependency tests.**

  Extend existing fixed-pin fixtures, never reading expected versions from the checkout's changing pins. Mock subprocess/network activity and create temporary image roots. Add these assertions:

  ```python
  # test_matching_image_tools_are_linked_without_cloning
  self.assertEqual(set(image_tools), {"bats", "bats-support", "bats-assert"})
  self.assertEqual(clone_calls, [])
  # test_changed_helper_pin_downloads_only_that_helper
  self.assertEqual(cloned_projects, ["bats-assert"])
  # test_broken_or_stale_helper_is_rejected_and_repaired
  with self.assertRaisesRegex(ValueError, "test dependencies unavailable"):
      check_environment(repo, cache)
  self.assertFalse((failed_location / "manifest.json").exists())
  ```

  Also cover missing image metadata, duplicate/malformed pins, wrong BATS version, helper HEAD not matching its pinned tag, broken links, requirements changes, cache/interpreter changes, and an empty overridden cache. A warm setup/check must issue no clone/pip-install. Failed setup must remain retryable. Verify lock serialization with two controlled setup processes and no real downloads; only one provisions a shared fingerprint.

  Add `test_prerequisites_reject_unsupported_or_missing_tools`: subtests for Bash 3, Python 3.9, non-GNU Make/sed/coreutils, missing Git/jq/pre-commit, pre-commit other than `4.7.0`, and unavailable `venv`/`ensurepip` must raise `ValueError` naming the prerequisite. A valid fixture must pass without any clone, pip, apt, or Docker call.

- [ ] **Step 2: Verify red.**

  Run `python3 -m unittest discover -s tests -p test_validation_environment.py -v`.
  Expected: failures for missing reuse APIs/new behavior, not missing external tools/network.

- [ ] **Step 3: Implement minimal validated reuse in the existing helper.**

  Implement the declared functions. Check Python floor, Bash major, GNU Make/sed/coreutils, Git/jq, pre-commit `4.7.0`, and importable `venv`/`ensurepip`. Use argument arrays and local version commands. Prerequisite errors should explain that development requires the rebuilt container and an updated published base, while preserving `make setup_tests` diagnostics for CI/automation callers.

  Compare image-snapshot pins per component, not the whole Dockerfile. For image candidates validate executable BATS version and helper entry files plus local pinned Git tag/HEAD. Link valid tools into the fingerprint directory; clone only absent/stale components using existing URLs/tags. Python requirements remain installed by the existing venv/pip path. Keep validation shared between setup and check; a manifest alone is insufficient.

  Keep the cache lock, current-fingerprint-only replacement, and manifest-last success protocol. Never recursively remove a symlink target when repairing a cache link. Reject invalid image candidates and fall back to existing setup; never repair immutable/shared image tools by modifying them. Do not seed or install from `check` or `prerequisites`.

- [ ] **Step 4: Verify green.**

  Run the Task 1 unittest command; expect all cases passing with no live downloads. Run the existing hook/runner contract tests with already-provisioned dependencies; confirm no source runner calls setup.

- [ ] **Step 5: Commit the focused deliverable.**

  Commit only the two task files as `feat(tests): reuse validated image test dependencies`.

## Task 2: Wire Fail-Fast Automatic Startup Without Weakening Isolation

**Files:** Create `.devcontainer/post-start.sh`, `tests/test_container_setup.py`; modify `.devcontainer/devcontainer.json`, `tests/test_helper/data_copy_assertions.py`, `tests/test_validation_contracts.py`.

**Interfaces:** Consume Task 1's `prerequisites` CLI and existing Make setup target. Produce the exact startup/readiness/build options defined above.

- [ ] **Step 1: Add failing startup and independent configuration tests.**

  In `StartupTests` in the new test file, copy the startup entry point into a temporary spaced checkout and use logging `python3`, `make`, and `pre-commit` stand-ins. Assert:

  ```python
  self.assertEqual(events, [
      ["prerequisites"], ["make", "setup_tests"],
      ["pre-commit", "install", "--install-hooks"],
  ])
  self.assertEqual(second_start_events, events)
  self.assertNotIn("autoupdate", flattened_calls)
  self.assertNotIn("apt-get", flattened_calls)
  self.assertNotIn("docker", flattened_calls)
  ```

  Test invocation from an unrelated cwd; anchored repository paths; exact cache overrides passed unchanged; no writes to tracked files or OpenCode paths. Each stage failure must stop later stages, retain its failure status, identify the failed stage, and omit completion.

  Extend `DevcontainerContractTests` with literal expected lifecycle argv, readiness, and pull behavior. Reject missing/wrong commands, string/object payloads, appended shell commands, each other lifecycle field, missing/wrong readiness, and removed pull option. Retain all existing feature/lock/extension/mount mutation cases; do not derive expectations from assertion-helper constants.

- [ ] **Step 2: Verify red.**

  Run `python3 -m unittest discover -s tests -p test_container_setup.py -v` and the existing `test_validation_contracts.py` discovery command. Expected: missing startup file/new configuration failures.

- [ ] **Step 3: Implement the startup entry point and narrow contracts.**

  Use Bash strict mode, anchor to the script's parent checkout, validate prerequisites, and execute the exact declared order. Add stage-specific failure diagnostics and completion only on success. Do not override cache variables, hooksPath, or environment pins. Use default pre-commit migration behavior to preserve custom hooks, never `--overwrite`.

  Add the exact array-form lifecycle/waitFor and `build.options: ["--pull"]`. Require those in `check_devcontainer(root: Path) -> None`; permit no other lifecycle field. Leave the selected recipe/context, OpenCode mounts, extensions, feature, and lock unchanged.

- [ ] **Step 4: Add real disposable-hook integration tests and verify.**

  In `StartupHookTests`, use real Git/pre-commit with a tiny local-only hook configuration, isolated caches, and a fixture Makefile/environment helper. Clear inherited `GIT_*`, `SKIP`, and `PRE_COMMIT` variables as existing `HookIsolationTests` do.

  Assert that startup twice installs an executable hook and reuses the prepared local hook environment; a subsequent commit runs it. Preserve a pre-existing custom hook through pre-commit's migration behavior. With incompatible `core.hooksPath`, assert nonzero status, no completion, and unchanged hooks/config. Never stage/install hooks in the real checkout from regression tests.

  Run both Task 2 test commands and `python3 -m unittest discover -s tests -p test_validation_hooks.py -v`; expect all passing and the original staged/unstaged protection intact.

- [ ] **Step 5: Commit the focused deliverable.**

  Commit only task-owned files as `feat(devcontainer): prepare dependencies and hooks on every start`.

## Task 3: Provision and Check the Base Image at Build Time

**Files:** Modify `Dockerfile`, `tests/test_container_setup.py`, `tests/runtime/test-base-runtime.bats`.

**Interfaces:** Consume Tasks 1–2. Produce the declared image snapshot/tool links and an image-seeded default cache; preserve published ancestry and existing Make/CI smoke entry points.

- [ ] **Step 1: Add failing image recipe/source contracts.**

  Add `ImageSetupContractTests` requiring explicit apt packages `make bash python3 python3-venv git jq sed coreutils`, pipx installation of `pre-commit==4.7.0`, copied authoritative setup inputs, links to existing BATS/helpers, and invocation of the same setup helper after those tools are installed. Assert pre-commit is installed once, no new literal BATS/helper pins, no second Python dependency installer, and no Dockerfile hooks installation.

  Add runtime BATS cases for GNU tool capabilities, Bash/Python floors, pre-commit version, actual creation of a temporary venv with pip, image provenance files/tool links, and a successful source-helper `check` against the image-seeded cache. Runtime checks must never run `setup` or install dependencies. Retain existing `file` smoke tests.

- [ ] **Step 2: Verify red source contracts.**

  Run the new `test_container_setup.py` unittest discovery command; expect the image-recipe cases to fail against the old Dockerfile. Runtime cases are verified only in a real built image, not counted as source proof.

- [ ] **Step 3: Update the base Dockerfile.**

  Add explicit required packages to its existing apt install and pin the existing pipx pre-commit installation to `4.7.0`. Preserve other tool versions and asdf BATS/helper installation paths.

  After existing tools/helpers are installed, copy `Dockerfile`, `tests/requirements.txt`, and the helper into the declared snapshot layout. Create `tools/bats` using `asdf where bats "$BATS_VERSION"` and helper links to `/usr/local/share/bats-{support,assert}`. Run the copied helper's `setup` action with the default cache lookup and the same system Python used at startup. Do not set a new cache override or relocate an already-created venv.

- [ ] **Step 4: Verify source, native image, and existing full gate.**

  Run `make test_source` and `pre-commit run --all-files`; expect all tests and unchanged lint hooks passing. Provision the execution environment explicitly only if it lacks dependencies; do not add provisioning to checks or fake a pass.

  Run `make test_native` to build the changed base and exercise runtime BATS. Then run `make test_all` on a capable Docker/Buildx machine with at least 60 minutes allowed, recording both-platform builds and native runtime checks. A timeout/resource/publication dependency is incomplete evidence, not permission to weaken checks or change ancestry.

  Confirm CI still runs setup/source before images using existing workflow semantic regressions; confirm unchanged full-gate failure propagation, staged isolation, and pin-only upgrade tests. Do not push or trigger CI. Derived builds still use published latest: record that limit even when they pass.

- [ ] **Step 5: Commit the focused deliverable.**

  Commit only task-owned files as `feat(image): provision the container development test environment`.

## Task 4: Verify Published-Base Startup and Reconcile Derived Documentation

**Files:** Modify `README.md`, `docs/wiki/README.md`, `docs/wiki/configuration.md`, `docs/wiki/testing.md`, `docs/wiki/operations.md`, `docs/wiki/architecture.md`, `docs/wiki/repo-map.md`; update `tests/run-source-tests.sh` only for stale wording. Record evidence in `docs/superpowers/plans/2026-12-09-automatic-container-setup.md`.

**Interfaces:** Consume the unchanged Make/CI entry points and the configured container's real lifecycle. No new production API or acceptance framework.

- [ ] **Step 1: Check delivery and verification tooling prerequisites.**

  Verify availability of a Dev Container client/CLI and record its version. If absent, report the required isolated test-tool installation/download and obtain authorization if needed; do not modify project dependencies to add it.

  Inspect published `latest` and record its digest plus the setup snapshot/readiness it supplies. If it does not contain this implementation, report configured-container acceptance blocked pending separately authorized base publication. Do not substitute the local base, publish automatically, or claim local image tests prove delivery.

- [ ] **Step 2: Exercise the actual configured cold-start path when delivery is available.**

  Create a disposable Git checkout containing the complete implementation, with independent Git metadata; use a private temporary directory under `/tmp/opencode`. Copy the production devcontainer configuration and change only the OpenCode data-volume source to a unique disposable name. Leave build/context/lifecycle/features unchanged; never copy/mount the real OpenCode data.

  Run the client/CLI's `up` with that workspace/config and remote environment overrides for fresh `DEVCONTAINER_TEST_CACHE` and `PRE_COMMIT_HOME` paths outside the checkout/OpenCode volume. Consult that CLI's `--help` for supported flags rather than guessing. Capture lifecycle logs and the BuildKit-resolved published-base digest; correlate it with setup snapshot contents in the running image. A registry manifest lookup alone does not prove which base was used.

  Through the same client/CLI's `exec`, run `make test_source` and `pre-commit run --all-files` with the same cache overrides. Assert an executable installed Git hook, matching pins, and clean tracked checkout. Do not manually invoke setup, install hooks, or run `make pre-commit` to make acceptance pass.

- [ ] **Step 3: Exercise repeated startup, recovery, and visible failure.**

  Stop only the disposable container and reopen/start through the client so `postStartCommand` actually runs again; merely attaching or executing the script manually is not repeated-lifecycle evidence. Confirm identical dependency fingerprint and no repeated downloads/hook-environment installation.

  Remove one dependency artifact inside the disposable cache, repeat the lifecycle, and require automatic recovery followed by passing source/hook checks. Introduce an incompatible local `core.hooksPath` in that disposable checkout and repeat startup; require visible lifecycle failure, no success message, and unchanged conflicting configuration. Restore that fixture configuration and require the next start to succeed.

  Record actual commands, exit statuses, lifecycle diagnostics, host architecture, cache reuse, and base digest. Remove only specifically identified disposable containers/volumes with non-broad commands; never prune Docker or delete user data.

- [ ] **Step 4: Replace host-development/manual-setup documentation.**

  README's replacement section says to open/rebuild in Dev Containers, wait for automatic setup, then run `make test_source`, focused source BATS if useful, and `pre-commit run --all-files`. No host package/pipx instructions, manual `make setup_tests`, or `pre-commit install` as developer prerequisites.

  Explain restart/rebuild recovery, network requirements for cold/changed setup, warm check-only behavior, and cache overrides concisely. Keep `make setup_tests` available for CI and remote maintenance automation, and keep the warning that `make pre-commit` autoupdates. Reconcile related laptop/host wording and the optional default-tool-version example's lifecycle suggestion without unrelated README/migration cleanup.

  State accurately that rebuilding pulls published latest and updated-base publication is required; do not claim a changed local base feeds OpenCode2. Preserve capable-machine full-validation and native-only runtime evidence boundaries.

- [ ] **Step 5: Update and audit affected derived wiki pages.**

  Before edits, reread affected pages' `## Source map` sections and trace each affected claim to the implementation. Update container setup/cache/startup/publication descriptions and add new source paths. Set edited content `updated:` and the index date to the actual modification date, not the plan date by default.

  Run the requested `llm-wiki` audit if available at execution time. Otherwise explicitly disclose its absence and use `repo-wiki-superpowers/references/audit-checklist.md`: contradictions, orphan/missing pages, stale claims, source drift, index integrity, frontmatter. Report findings with page/line references, fix related drift, and recheck. Leave unrelated historical migration gaps recorded, not silently "fixed."

- [ ] **Step 6: Run final checks, commit docs, and report distinct evidence.**

  Run `git diff --check`, `make test_source`, `pre-commit run --all-files`, and the wiki audit. Re-run affected image checks if their inputs changed after Task 3. Expect success; list failures/unavailable checks explicitly. Verify no unintended pin, staged-isolation, CI, migration, or user-file changes.

  Commit task-owned docs/wording as `docs: describe automatic container development setup`. Report source/lint results, local image results by architecture, configured startup results, actual base digest, and CI/publication state separately. If publication or tooling is unavailable, leave acceptance marked blocked/incomplete rather than completed.

## Wiki Context Used

- `docs/wiki/README.md`, `repo-map.md`, `architecture.md`, `configuration.md`, `testing.md`, `operations.md`: source maps, published ancestry, cache/hooks, and validation boundaries.
- `docs/wiki/open-questions.md`, `overview.md`: existing project scope and unrelated migration/runtime gaps.
- Requested `wiki-context` and `llm-wiki` skills are unavailable in this session; `repo-wiki-superpowers` context/audit workflow is the disclosed substitute.

## Source-Grounding Notes

- **Confirmed:** the approved spec and current Dockerfile/helper/config/tests support the interfaces and task boundaries above; pre-commit is presently unpinned in the image and lifecycle commands are currently forbidden.
- **Confirmed:** Dev Containers' upstream base schema permits `build.options: string[]` and `waitFor: "postStartCommand"`; schema inspected during planning at `https://raw.githubusercontent.com/devcontainers/spec/main/schemas/devContainer.base.schema.json`.
- **Confirmed:** existing source regressions cover CI ordering, external-command denial, full Make orchestration, and staged/unstaged isolation; retain these rather than build parallel gates.
- **Inferred:** per-component image links plus existing cache validation are sufficient; no general provisioning framework or new validation tier is needed.
- **Still uncertain:** current published image capabilities, updated-base publication, actual configured lifecycle outcomes, complete image outcomes, and verification CLI availability at execution.

## Plan Self-Review

- Spec coverage: dependency reuse/prerequisites/recovery (1); lifecycle/hooks/isolation/pull (2); image-time seeding/runtime/CI/full gate (3); actual published startup, documentation, wiki audit, evidence limits (4).
- Every new interface has one named owner and compatible callers; existing Make and CI interfaces remain stable.
- All five Review Focus risks have specified owning tests; setup tests use fixtures, not live installers inside source validation.
- Source red/green cycles and real image/lifecycle checks are separate. Blocked publication never becomes manufactured success.
- No implementation, dependency installation, image operation, publication, or real hook installation was performed while writing this plan.

## Execution Evidence (2026-12-09)

- `make test_source` and `pre-commit run --all-files` passed on the final
  implementation: 69 Python regressions, 59 source BATS cases, and all lint
  hooks. Independent review findings were fixed with regression tests.
- `make test_all CONTAINER_NAME=localhost/automatic-container-setup-final`
  passed: base, v1, and v2 builds for `linux/amd64` and `linux/arm64`; arm64
  native base runtime checks and derived-image verification. Temporary tags
  avoided overwriting the developer's existing image tags. Nothing was pushed.
- A disposable standalone base-image test with empty caches passed startup,
  source and pre-commit checks, repeated startup without installation, missing
  helper repair, and visible conflicting-hooksPath failure. This did not
  exercise the Dev Container client's lifecycle.
- The derived build resolved published base index
  `sha256:23ead8f3ef733181eb066e98629b7afd751857385e4658001b51238cd4c3f6ef`.
  Published amd64 `sha256:2abe510fd4e50894580a1dc3decf654dcae4b69e1326230efbb89de26125edd9`
  and arm64 `sha256:76993817b3ea51a29df39beee9f374d65819a27fe7d81e648475c5227619e23c`
  both reject startup because the new image setup is absent.
- Actual configured-container acceptance is **blocked** until the updated base
  is published and startup is tested with a Dev Container client. The client
  was unavailable here. CI and publication were not triggered.
- `llm-wiki` was unavailable; the `repo-wiki-superpowers` audit checklist was
  used instead. Existing migration-version drift remains documented separately.
