# RM-005: Test container startup from the shell

## Intent and scope

Replace `tests/test_container_setup.py` with BATS coverage that proves repeated
`.devcontainer/post-start.sh` runs prepare only the intended checkout. Keep the
source gate usable without a follow-up project. Leave startup, dependency setup,
and hook policy unchanged. Add no repository-authored Python, including inline
code and fixtures; preserve Python and Python-based tools in the image.

## Approaches

- **Selected (owner endorsed the approach on 2026-12-19):** Use one BATS suite
  with command stubs for stage failures and real Git and pre-commit for hook
  behavior. This makes failures deterministic and verifies the actual commit
  handoff.
- **Use real tools throughout:** Exercises more setup, but makes stage failures
  depend on the image and cache and risks online provisioning in source tests.
- **Stub every command:** Simplifies fixtures, but a recorded install call can't
  show that Git executes both hooks after repeated starts.

## Scenarios and test dispositions

Judge each check by the failure it prevents; use the original inventory as
guidance. Consolidate the mocked and real success paths where the same observable
assertions can cover both.

| Failure to prevent | Observable check |
| --- | --- |
| Startup uses the launch directory or breaks on spaces. | Invoke the actual script by absolute path from outside a disposable checkout with spaces in its path. Record that prerequisites, `make setup_tests`, and `pre-commit install --install-hooks` run in that checkout, in order, and require the completion message. |
| A failed stage is swallowed, mislabeled, or followed by more work. | Inject distinct nonzero statuses for prerequisites, test dependencies, and hook installation. Require each status, the named stage and status in the diagnostic, the expected call prefix only, and no completion message. The nested-workspace case covers failure of the checkout-root stage. |
| A repeated start loses or duplicates the existing hook, or fails to enable the installed check. | Start twice successfully, then make one real commit. Require exactly one execution marker from each of the pre-existing hook and the local pre-commit check. Assert behavior at commit time rather than inspecting the installed wrapper's contents. |
| Startup overwrites or bypasses a conflicting hook path. | Set `core.hooksPath` to a fixture directory with a sentinel hook. Require failure at the Git hooks stage, a conflict diagnostic, no completion message or default hook installation, and an unchanged setting and sentinel. |
| Inherited Git state redirects hook installation. | Point `GIT_DIR`, `GIT_WORK_TREE`, and `GIT_INDEX_FILE` at a second disposable repository. Require successful installation in the intended checkout, an unchanged foreign hook and index, and no foreign legacy hook. |
| A workspace without a checkout uses its parent's repository. | Put the script under a nested workspace with no Git metadata and a disposable parent checkout. Require status `1`, the checkout-root stage and workspace diagnostic, no calls to setup or hook installation, no completion message, and unchanged parent hook state. |

Use the shared BATS loader and fresh fixture directories. Start fixture commands
with a clean environment and isolated `HOME`, Git configuration, and
`PRE_COMMIT_HOME`; disable Git transports and initialize repositories with an
empty Git template. Add inherited Git overrides only for the redirect scenario.
Use a local `language: system` pre-commit check that records execution without
invoking the source gate or fetching dependencies. Stub the prerequisite and
setup commands in source fixtures. Use Bash and existing CLI tools; no Go
helper is needed. No fixture installs hooks in the working checkout.

## Registration and verification

Register `tests/test-container-startup-support.bats` in `tests/run-source-tests.sh`
and add it to the explicit suite list in `tests/test_validation_contracts.py` in
the same change. Keep RM-004's commit-protection suite and the setup helper's
separate inherited-Git test: they cover staged-content and dependency checks,
respectively.

With the Python suite still present, pass the new suite through
`bash tests/run-bats.sh tests/test-container-startup-support.bats`. In a
disposable copy, bypass the checkout-root guard and show that the nested case
fails on the resulting continuation or parent-state change. Run the unmodified
script again. Keep the mutation out of the committed tree.

Replace the Dockerfile text checks with image behavior. Reuse the existing
`tests/runtime/test-base-runtime.bats` checks for the installed tools, the
pre-commit pin, Python venv/pip, and the seeded cache. Add the existing
`test_environment.py prerequisites` CLI check to cover the image-shipped inputs
startup expects. The negative Dockerfile text check for hook installation is
retired: hook ownership is exercised by startup scenarios, and the recipe seeds
dependencies without invoking checkout hook installation. Build and verify the
base image with `make test_native` or equivalent; run the runtime suite against
that built image with networking disabled to prove seeded dependencies work
offline. The build itself may fetch dependencies.

Remove the Python suite after the surviving coverage is demonstrated. Run the
focused suite and `make test_source` with the real script. Update
`CONTRIBUTING.md` and affected wiki pages in the same change: search every wiki
`## Source map` for changed and deleted paths, preserve historical records, and
set `updated:` to the edit date on each changed wiki page.

After integration, inspect the implementation commit on the actual default
branch and verify focused, full source, and built-image results against it.
Record the commit, files, checks and results; separate local evidence from CI
and publication. Mark RM-005 delivered only when verified; otherwise retain
its prior status and document gaps. Refresh the roadmap summary. Run the full
repo-wiki-superpowers audit with personal-repo-wiki roadmap checks and llm-wiki
if available, report findings, fix drift, and recheck. Report the next eligible
project's title, rationale, and `Roadmap ID = RM-…`, or report the blocker. Leave
that project for the next session.

## Wiki context used

- [Index](../../wiki/README.md) locates the source validation pages;
  [roadmap](../../wiki/roadmap.md#rm-005) establishes scope and eligibility.
- [Testing](../../wiki/testing.md), [repo map](../../wiki/repo-map.md),
  [architecture](../../wiki/architecture.md), and [operations](../../wiki/operations.md)
  describe the startup, source, and image boundaries.
- [Open questions](../../wiki/open-questions.md) distinguishes historical runtime
  and publication evidence from results for this change.

## Source-grounding notes

- **Confirmed:** The [startup script](../../../.devcontainer/post-start.sh)
  anchors to the workspace, clears inherited Git selectors, and checks four
  stages in order. At baseline commit `ee2b94b`, `tests/test_container_setup.py`
  observes the installed check after repeated startup but doesn't observe the
  legacy hook running. The [base recipe](../../../Dockerfile) seeds the source
  cache, the [runtime suite](../../../tests/runtime/test-base-runtime.bats)
  checks the cache and installed tools, and the [Makefile](../../../Makefile)
  runs the runtime suite in the native build. The
  [BATS-first design](2026-12-18-bats-first-design.md) is the original inventory.
- **Inferred:** Command stubs and a local-only hook cover startup without
  duplicating RM-004 or provisioning test dependencies in the fixture.
- **Still to verify:** The regression demonstration, focused and full source
  checks, and native-image checks. Docker and Buildx were reachable during
  design. The optional `wiki-context` and `llm-wiki` skills were unavailable.
