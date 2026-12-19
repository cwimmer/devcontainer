# Retire the Bash Version Updater

**Status:** Draft for owner review. This document specifies the remaining cleanup;
it does not implement it.

## Intent and decisions

Complete the Updatecli migration by removing `scripts/update-versions.sh` and
the tests, fixtures and current instructions that exist only to support it.

The owner confirmed in conversation on 2026-12-19 that the script's functions
are internal and Make was its only production caller. All eighteen individual
Make upgrade targets already invoke native Updatecli, and aggregate `make upgrade`
now iterates those targets sequentially and fails immediately on an error.
The aggregate migration was merged locally as `3d4fe67`.

Consequently, remove the entire standalone Bash interface, including `--tool`,
`--all`, `--version`, `--check-only` and backup options. There is no requirement
to replace these interfaces, preserve direct script invocation, or retain its
former discovery and backup policies.

This is one bounded cleanup, separate from the BATS-first roadmap and RM-004.
Approval of the design does not authorize live pin upgrades, image builds,
publication, pushes or unrelated cleanup.

## Approaches

1. **Direct removal — selected by the remaining-cleanup scope.** Delete the
   unused implementation and its exclusive support code. Retain the already
   migrated Make/Updatecli behavior and tests.
2. **Compatibility shim — not selected.** A script forwarding to Make would
   preserve an unused entry point, while its former options would still require
   policy decisions and maintenance.
3. **Replacement standalone CLI — not selected.** Recreating explicit-version,
   check-only or backup interfaces would add functionality the owner does not
   need. Native manifest previews already exist; no new interface is required.

## Goals and invariants

- Leave no production caller, executable implementation, fixture copy dependency
  or current usage instruction for the retired updater.
- Preserve the Makefile, all eighteen manifests, installed tools and owner pins.
- Preserve aggregate target order, sequential execution under `make -j`,
  first-failure exit, and retention of earlier successful edits.
- Preserve each native selection policy, endpoint, transformer and destination.
  Do not restore the retired Bash OpenCode v2 npm policy or other legacy behavior.
- Preserve native preview/apply/repeat, transport/source error, missing destination,
  dirty-file, whitespace, no-backup and CLI-failure regression coverage.
- Preserve installation, generated-defaults, image orchestration, runtime-verifier,
  workflow, devcontainer and remote-driver checks unrelated to the retired script.
- Use BATS/Bash and existing tools. Add no Python, wrapper, selector, report parser,
  provisioning mechanism or new dependency.

## Implementation boundary

### Remove the implementation and exclusive fixtures

Delete:

- `scripts/update-versions.sh`
- `tests/test_helper/updater.bash`
- `tests/test_helper/updater-curl.bash`

No individual function needs extraction or relocation. Remove `setup_updater`,
its snapshots/assertions and `UPDATER_*` response/request machinery along with
their callers; do not leave a hollow fixture framework behind.

### Retire only tests of the deleted interface

In `tests/test-opencode-support.bats`, remove cases whose operation under test
is direct invocation of the Bash script. This includes Bash-only release
validation, explicit versions, discovery sorting, check-only behavior, backup
creation/preservation, legacy aggregate continuation and argument diagnostics.
These cases describe a retired interface, not requirements to port to Updatecli.

The deletions are interspersed with retained tests. In particular, keep the
Updatecli/Runner.Server installation and runtime checks between updater cases,
all native Updatecli cases, the aggregate orchestration cases, and the image,
workflow and verifier cases after the old updater block. Classify cases by the
behavior exercised, not by a broad line range or words such as “discovery.”

Remove the updater helper load and suite-wide `setup_updater` call from the
OpenCode suite. Its native fixtures, HTTP lifecycle and image fixtures remain.
Update the listener-reaping test's comment that currently describes the removed
curl stub; retain its socat socket check and cleanup assertions.

In `tests/test-bats-support.bats` and `tests/test-gh-support.bats`, remove the
direct Bash check-only case plus the updater load/setup. Preserve their Make
availability, installation, pin and README checks. Existing native GitHub batch
coverage already exercises those individual upgrade routes; do not add duplicate
replacement tests solely to preserve the old scenario count.

### Decouple retained native fixtures

Remove copies of the production updater from:

- `tests/test_helper/terraform-updatecli.bash`
- `tests/test_helper/opencode-updatecli.bash`
- `tests/test_helper/opencode2-updatecli.bash`
- `tests/test_helper/github-latest-updatecli.bash`

Remove directories created solely for those copies where no retained fixture
needs them. Keep the Makefile/Dockerfile fixture copies, installed CLI resolution,
native response fixtures, HOME isolation, snapshots and assertion behavior.

The GitHub helper currently also creates a test-only script at the old path
that writes a fallback marker and exits `97`. Keep that self-contained sentinel
where it protects the real Make route from regressing to Bash. It must not copy,
source or require the retired implementation. Preserve the aggregate fixture
that consumes this helper, including exact-argument, order, overlap, failure-prefix,
partial-edit and backup assertions. No general fixture refactor is needed.

### Update current instructions and maps

- `CONTRIBUTING.md`: remove direct script examples and the standalone Bash
  discovery, input-validation and backup descriptions. Keep Make usage and native
  `updatecli pipeline diff --config ...` previews. Update the new-tool checklist
  to name the matching manifest, individual Make route, aggregate target list,
  pin/install/defaults documentation and relevant tests, not the retired script.
- `.github/prompts/update-devcontainer.prompt.md` and
  `.opencode/commands/update-devcontainer.md`: replace the stale Bash-routing
  statements with sequential, fail-fast iteration over the individual Updatecli
  targets. Keep the existing remote validation flow and evidence requirements.
- `docs/wiki/architecture.md`, `operations.md` and `repo-map.md`: remove claims
  that the standalone updater remains available and remove source-map entries for
  deleted files. Describe the retained manifest/Make upgrade flow accurately.
- `docs/wiki/testing.md`: remove descriptions of the deleted bats/gh updater
  checks and distinguish retained native manifest fixtures from retired Bash
  response fixtures. Preserve the source-runner and external-command guard rules.
- `.gitignore`: replace the comment naming the script with a legacy Dockerfile
  backup description. Keep all three `.backup` ignore patterns and do not delete,
  overwrite, stage or expose existing owner backups.

Historical requests, designs, plans and delivery records retain their descriptions
of the former implementation. References in this design and negative fallback
sentinels are also intentional. Do not use a blanket zero-text-matches rule as the
retirement criterion; distinguish historical and fail-closed test references from
live dependencies and current instructions.

## Verification and acceptance

1. Establish the execution baseline from the then-current integration branch.
   Inventory callers again so concurrent changes are not mistaken for obsolete
   work. The preceding aggregate merge passed 96 Python tests, 138 BATS scenarios
   and all six hooks; these are historical results, not cleanup verification.
2. In a disposable checkout, demonstrate the existing fixture dependency by making
   the production updater unavailable: retained native tests currently fail when
   setup tries to copy it. After cleanup those same retained behaviors must pass
   without the implementation. Do not delete or rename the owner checkout's
   script merely to perform this probe.
3. Run the focused retained suites:
   `bash tests/run-source-tests.sh --bats tests/test-bats-support.bats tests/test-gh-support.bats tests/test-opencode-support.bats`.
   Confirm no setup still needs `setup_updater`, its curl stub or its response
   variables. Keep the existing no-fallback and aggregate fail-fast checks.
4. Run `bash tests/run-source-tests.sh`, `pre-commit run --all-files` and
   `git diff --check`. Use 900000 ms command timeouts. Require successful results;
   report the actual reduced BATS count and identify removed behavior groups.
   Do not invent replacement coverage to maintain a numeric total.
5. Inspect the tracked reference inventory and current-document links. No live
   dependency or current invocation example may remain. Any old-path sentinel
   must be self-contained and any historical reference must remain historical.
6. Verify that Makefile, manifests, Dockerfiles, runtime checks, remote driver,
   runner/provisioning configuration and owner backups are unchanged. Use only
   disposable fixtures for edits, version responses and failure injection.

No live release discovery, real-pin updates, image operations or remote
CI/publication checks are needed for this source-only retirement. Such behavior
is not established by the offline gate.

## Wiki context used

Read `docs/wiki/README.md`, `repo-map.md`, `architecture.md`,
`open-questions.md`, `operations.md` and `testing.md`.
Architecture and operations correctly describe the completed Make migration but
still list the standalone updater as available; the repo map and testing page
still describe its fixtures. Those descriptions become stale when cleanup lands.
The broader test-modernization roadmap remains a separate workstream.

## Source-grounding notes

- **Confirmed from source at `3d4fe67`:** Makefile has eighteen direct individual
  routes and the approved aggregate loop; no production Make route calls Bash.
- **Confirmed from source:** the three BATS suites still load/run the updater
  fixture; four retained native helpers copy the production script. The GitHub
  helper's fallback sentinel and aggregate tests are retained protections.
- **Confirmed from source:** both update-command prompt files still describe
  Bash aggregate routing; CONTRIBUTING and the named wiki pages retain standalone
  interface descriptions or fixture references.
- **Owner-reported:** Make was the only production caller and no external
  function consumers or standalone interface requirements remain. Repository
  inspection cannot independently establish the absence of private external
  automation.
- **Design calls:** remove exclusive tests rather than recreate retired semantics;
  retain self-contained fallback sentinels, backup ignores and historical records;
  avoid unrelated fixture, Python and roadmap refactoring.
- **Unverified:** cleanup implementation, post-cleanup test results and live
  upstream/image/remote behavior. This is a design, not a delivery claim.
