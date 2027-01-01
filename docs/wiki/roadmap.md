---
title: Roadmap
type: operations
updated: 2027-01-01
confidence: high
---

# Roadmap

Jump to the [six release projects](#versioned-devcontainer-releases)
or the [full project list](#entries).

## BATS-first refactoring program

**Complete (2026-12-23).** [RM-001](#rm-001) is delivered. All 15 active
child projects passed their delivery gates, ending with [RM-018](#rm-018).

**Outside this program: [RM-020 — Run all pre-commit checks in CI alongside image tests](#rm-020).**
[RM-019](#rm-019) remains an idea whose coverage shipped with RM-015.

[RM-017](#rm-017) removed the image seed after RM-016's source cutover. The owner closed
[RM-012](#rm-012) and [RM-013](#rm-013) as superseded by native CI.
The image runtime
workstream is delivered: [RM-010](#rm-010) verifies package identity and
[RM-011](#rm-011) verifies real readiness and shutdown.
The image-build workstream is also delivered:
[RM-009](#rm-009) now checks the complete Make graph in BATS using the
[RM-008](#rm-008) recorder.
[RM-004](#rm-004)–[RM-006](#rm-006) delivered the developer workflow checks.
The migration workstream is complete:
[RM-002](#rm-002) separated the devcontainer checks, and [RM-003](#rm-003)
retired the copy command and its fixtures.

| Workstream | Projects | Outcome |
| --- | --- | --- |
| Retire migration | [Storage](#rm-002) → [Remove copy command](#rm-003) | Both delivered |
| Developer workflow | [Hooks](#rm-004), [Startup](#rm-005), [Remote updates](#rm-006) | All delivered |
| Image builds | [Command assertions](#rm-007) → [Docker stub](#rm-008) → [Full validation](#rm-009) | All delivered |
| Image runtime | [Package identity](#rm-010) → [Server readiness](#rm-011) | Both delivered |
| Setup | [BATS setup](#rm-014), [Runner behavior](#rm-015) | Both delivered |
| CI policy | [Source gate](#rm-012), [Publication](#rm-013) | Both closed as superseded |
| Cutover | [Switch runner](#rm-016) → [Remove image seed](#rm-017) → [Remove Ruff](#rm-018) | All delivered |

**Original working agreement:** one project per reviewable change. Plan just that
project when selected. Each must leave the checkout usable without the next
one. Register new suites in the explicit source runner and adjust its selection
tests in the same change (see the [native CI selection check](#rm-019)).
Demonstrate a relevant failure, run the focused suite
and `make test_source`, and update affected guides and wiki references. Verify
runtime changes in the built image. Keep remaining Python checks active until
their replacements work or their purpose disappears. Do not add Python glue.

The [test review](../superpowers/specs/2026-12-18-bats-first-design.md) is a
baseline inventory, not a second backlog. The entries below record how the
owner's 2026-12-18 decisions were implemented or superseded.

## Source suite rationalization

**Complete (2026-12-27).** The owner accepted Phase 3 and chose to retain
`make test_source` as the single source gate. The owner’s
[five local runs](testing.md#source-suite-acceptance) had a median of
54.330 seconds, meeting the 60-second objective. Under the
[approved design](../superpowers/specs/2026-12-26-source-suite-rationalization-design.md),
this resolves the Phase 4 decision. No Phase 4 implementation is needed.

On local `main`, Phase 1 (`cba2dbd`) retired obsolete checks. Phase 2
(`5aea946`) consolidated [Updatecli scenarios](../../tests/integration/test-updatecli.bats).
Phase 3 (`d408c75`) reduced repeated fixture setup and workflow parsing in
[native CI tests](../../tests/test-native-ci-support.bats) and separated
[Runner.Server retry checks](../../tests/test_helper/runner-server-probe_test.go)
from the final request’s timing. The [source runner](../../tests/run-source-tests.sh)
selected all 11 suites at that revision. [RM-022](#rm-022) adds a twelfth.

## Versioned devcontainer releases

**Closed 2027-01-01:** All six phases have delivery evidence. See the
[U26 release and independent readback](testing.md#rm-026-hosted-verification--2027-01-01).

On 2026-12-28 the owner requested six separate projects. The first five
establish the release process on Ubuntu 24.04 (U24). The sixth uses it to
ship Ubuntu 26.04 (U26). Start this program with [RM-021](#rm-021).
[RM-020](#rm-020) remains a separate project. Coordinate its file
checks with Phase 1 without making either project responsible for both.

| Phase | Roadmap | Brief for the prompt author | Evidence to collect |
| --- | --- | --- | --- |
| 1 | [RM-021](#rm-021) | [Commit standards and enforcement](briefs/rm-021-commit-standards.md) | Matching local and CI decisions |
| 2 | [RM-022](#rm-022) | [Automated semantic versioning](briefs/rm-022-version-calculation.md) | Correct version previews without tag writes |
| 3 | [RM-023](#rm-023) | [Container repository restructuring](briefs/rm-023-image-repositories.md) | Verified U24 packages and existing pull paths |
| 4 | [RM-024](#rm-024) | [Continuous release automation](briefs/rm-024-continuous-releases.md) | One shared release per successful push |
| 5 | [RM-025](#rm-025) | [Emergency maintenance releases](briefs/rm-025-emergency-maintenance.md) | Isolated patch rehearsal for an older major |
| 6 | [RM-026](#rm-026) | [Ubuntu 26.04 migration](briefs/rm-026-ubuntu-26-04.md) | U26 on v2 and U24 still available on v1 |

### Release decisions to preserve

- The owner develops directly on `main`. A push can contain many commits.
  Validate each one and take the highest `Release-Bump` once for that push.
  All commits must say `patch`, `minor` or `major`. There is no implicit patch.
- One Git repository publishes three image repositories. The base and both
  OpenCode editions share one version. Each child uses the verified base
  from that release for its architecture. An OpenCode generation identifies
  an edition and is independent of the image version.
- Only `main` advances `latest`. A full version stays fixed. Moving aliases
  let consumers choose an update range. An Ubuntu upgrade is a major change.
- Maintenance is exceptional. The owner decides when an old release needs
  an urgent patch. A qualifying push then runs the automated process.

### Working agreement

Use the [BATS program](#bats-first-refactoring-program) approach. Each
project must leave the checkout usable before its successor starts.

1. **Write one prompt.** Check the entry, predecessor evidence, brief and
   current files. Pass on the owner's decisions, examples, exclusions and
   acceptance checks. Identify choices still open to the designer. Keep
   later projects out of the implementation scope.
2. **Review before implementation.** Obtain owner approval of the reviewed
   design, then of the reviewed plan. The briefs do not authorize pushes,
   publication, branch creation or edits in downstream repositories.
3. **Test the behavior.** Follow the [repository instructions](../../AGENTS.md).
   Demonstrate the failure first, use BATS, avoid repository-authored
   Python and run the focused checks and `make test_source`. Register any
   new source suite in the [runner](../../tests/run-source-tests.sh) and
   its [selection tests](../../tests/test-source-runner-support.bats).
4. **Verify delivery.** Record the integrated commit, checks and gaps.
   Distinguish local results, hosted CI and independent registry checks.
   Update the affected guides and wiki pages. Mark a project delivered
   only with evidence for its finish criteria. Identify the next project
   without starting it.

## Entries

### RM-001

**Title:** Simplify testing around BATS and retire the completed OpenCode migration

**Kind:** feature

**Status:** delivered

**Intent:** Retire the one-time copy utility and its fixtures, keep current
storage checks, and remove repository-authored Python while retaining the
image's Python runtime and downstream tooling. Use Go through BATS only where
shell checks are impractical.

**Basis:** Owner decisions in conversation on 2026-12-18. See the
[testing philosophy](../../AGENTS.md#testing-philosophy) and
[test review](../superpowers/specs/2026-12-18-bats-first-design.md).

**Finish:** All child outcomes verified, no first-party Python code or parallel
test runner, downstream Python tools working, and full image validation observed.

**Delivery:** Verified on `main` at `1e98ce477f548bc47b69bb3f1040c0663a56acb4`
on 2026-12-23. RM-002–003 retired the migration and retained
the live v2 storage checks. RM-004–006 cover developer workflows, RM-007–009
the simulated build graph, RM-010–011 package and server behavior, and
RM-014–017 setup, runner selection and seed removal. Their delivery records
are on `main`. The owner closed [RM-012](#rm-012) and [RM-013](#rm-013)
as superseded by native CI; neither counts as delivered.

The [source](../../tests/run-source-tests.sh) and [image](../../tests/run-image-tests.sh)
runners use BATS as the sole test framework. The [RM-018 inventory and
verification](#rm-018) found no active first-party Python and confirmed
downstream Python tooling in both native base images. The owner accepted
hosted verification for the blocked local image gate.

### RM-002

**Title:** Separate live devcontainer checks from migration code

**Kind:** feature

**Status:** delivered

**Intent:** Move the current v2 configuration contract to BATS and jq.
Remove only its Python branches and callers, including mixed type-error cases.

**Basis:** [RM-001](#rm-001), owner decision 2026-12-18. One helper served both
the live configuration and migration checks at the time of the decision.

**Finish:** Real config passes; wrong image, mounts, lifecycle, feature options,
lock digest or extensions fail. At RM-002 delivery, the copy suite still had to
run independently; [RM-003](#rm-003) subsequently retired it.

**Delivery:** Verified on local `main` on 2026-12-19 at merge commit `8e6b7e1`
(implementation commits `9469fe3`, `e1464d6`, and `2128460`). The standalone
[BATS suite](../../tests/test-devcontainer-support.bats) and
[jq contract](../../tests/test_helper/devcontainer-contract.jq) validate the real
files and reject the specified regressions, malformed JSON, and invalid UTF-8.
At that revision, the source runner and its
[selection tests](https://github.com/cwimmer/devcontainer/blob/8e6b7e11d8211f162d6769bc5863ab683cb5e5f7/tests/test_validation_contracts.py) included the suite.
Config-only checks were removed from the [OpenCode suite](../../tests/test-opencode-support.bats),
[Python contracts](https://github.com/cwimmer/devcontainer/blob/8e6b7e11d8211f162d6769bc5863ab683cb5e5f7/tests/test_validation_contracts.py), and
[mixed helper tests](https://github.com/cwimmer/devcontainer/blob/8e6b7e11d8211f162d6769bc5863ab683cb5e5f7/tests/test_opencode_helpers.py). At `8e6b7e1`,
`tests/test_helper/data_copy_assertions.py` checked only copy calls (see the
[historical implementation step](../superpowers/plans/2026-12-19-rm-002-devcontainer-contract.md#task-2-remove-the-overlap-and-verify-the-source-boundary)).
See the [contributor guide](../../CONTRIBUTING.md#source-testing),
[implementation plan](../superpowers/plans/2026-12-19-rm-002-devcontainer-contract.md),
and the updated [testing](testing.md), [architecture](architecture.md), and
[repo map](repo-map.md) pages.

Before removing overlap, the new suite passed with the real contract and
failed all five rejection groups with a permissive filter. On `main`, the
focused suites passed (7 devcontainer and 116 OpenCode cases, including all 11
mocked copy scenarios), and `make test_source` passed (97 Python tests and
135 BATS cases). No remaining RM-002 verification gap; built-image checks did
not apply to this source-only change.

### RM-003

**Title:** Retire the one-time OpenCode volume copy command

**Kind:** fix

**Status:** delivered

**Intent:** After [RM-002](#rm-002), remove `scripts/prepare-opencode2-data.sh`,
its two Python helpers, Bash fixture, suite setup and 11 copy scenarios.

**Basis:** Owner confirmed on 2026-12-18 that the script was missed during
migration cleanup. Its presence conflicts with the intended retirement.

**Finish:** No live callers or current documentation describe the command as
available. Storage checks pass. No operations on actual Docker volumes.

**Delivery:** Verified on local `main` on 2026-12-19 at `ba93120`. The cleanup
removed the command, three copy-only helpers, and 11 cases plus their setup from
the [OpenCode suite](../../tests/test-opencode-support.bats). No live callers or
current usage instructions remain. See the [design](../superpowers/specs/2026-12-19-rm-003-retire-opencode-copy-design.md)
and [plan](../superpowers/plans/2026-12-19-rm-003-retire-opencode-copy.md).

Before cleanup at `4b922ad` and again on `main` at `ba93120`, the
[storage suite](../../tests/test-devcontainer-support.bats) passed all seven
cases: the checked-in config passed and disposable wrong-mount fixtures were
rejected with a `mounts` diagnostic. On `main`, the focused OpenCode suite
passed all 105 cases and `make test_source` passed Ruff, 97 Python tests, and
124 BATS cases. The cleanup branch also passed all 105 OpenCode cases with
fake Docker overrides. The disposable isolation probe failed before cleanup
because suite setup cleared the overrides; afterward the BATS case passed
and the outer source runner reported the unmocked Docker call and exited `97`
even though the case swallowed the command failure. No real Docker volumes
were accessed. This is local source verification; remote CI and publication
were not part of delivery.

### RM-004

**Title:** Exercise commit protection through Git

**Kind:** feature

**Status:** delivered

**Intent:** Replace the hook suite with disposable Git repositories in BATS.

**Basis:** [RM-001](#rm-001), 2026-12-18. The observable result is a commit or rejection.

**Finish:** The real local hook runs once without filenames on config and deletion
commits. A bad index survives an unstaged repair and failed commit intact;
missing tools block the commit. No write reaches the developer's repository.

**Later policy:** The [docs-only hook decision](../superpowers/specs/2026-12-21-docs-only-source-hook-design.md)
superseded the deletion-only requirement. Pre-commit filters deletions before
matching. The [current integration suite](../../tests/integration/test-validation-hooks.bats)
checks the skip and retains staged-content protection for matching paths.

**Delivery:** Verified on local `main` on 2026-12-19 at `45c7995`, including
implementation commit `1c68ef4`. The [BATS suite](https://github.com/cwimmer/devcontainer/blob/45c7995814289b241f78922f008d82fe05e889ea/tests/test-validation-hooks-support.bats)
replaces `tests/test_validation_hooks.py`. The [source runner](../../tests/run-source-tests.sh)
and [selection tests](https://github.com/cwimmer/devcontainer/blob/45c7995814289b241f78922f008d82fe05e889ea/tests/test_validation_contracts.py) included the new
suite at that revision. See the [contributor guide](../../CONTRIBUTING.md#source-testing),
[testing](testing.md), [repo map](repo-map.md), and [architecture](architecture.md).

Before removing the Python suite, all four replacement scenarios passed with the
real hook, and a disposable `pass_filenames: true` change made the configuration
commit case fail on Make's extra `config.json` argument. A disposable
`always_run: false` change also failed the deletion case when the hook skipped
it. The inherited Git, Make, and pre-commit probe left its sentinels unchanged.
Review found a relative `PATH` entry could break tool discovery; all four cases
passed after the fix, including a run with `pre-commit` and Make on a relative
path. On `main`, `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`
passed all four cases, and `make test_source` passed Ruff, 91 Python tests, and
142 BATS cases. This is local source verification; no CI run or image
publication was verified for this change.

### RM-005

**Title:** Test container startup from the shell

**Kind:** feature

**Status:** delivered

**Intent:** Replace startup subprocess tests with BATS fixtures for the
post-start command. Check installed prerequisites in the image.

**Basis:** [RM-001](#rm-001), 2026-12-18. Protect workspace and hook ownership.

**Finish:** Repeated startup preserves existing hooks, stops on failure and
cannot install into parent or inherited repositories.

**Delivery:** Verified on local `main` on 2026-12-19 at merge commit `b3d6828`
(implementation commits `ca0c9a2`, `91dc70b`, and `2457219`). The
[startup BATS suite](../../tests/integration/test-container-startup.bats) replaced
`tests/test_container_setup.py`. The [source runner](../../tests/run-source-tests.sh)
and [selection test](https://github.com/cwimmer/devcontainer/blob/b3d68289a17f4c6d5696666d2c172a61fbf14686/tests/test_validation_contracts.py) registered it at that revision. The
[base runtime suite](../../tests/runtime/test-base-runtime.bats) now runs the
existing startup prerequisites command. See the [contributor guide](../../CONTRIBUTING.md#source-testing),
[design](../superpowers/specs/2026-12-19-rm-005-container-startup-design.md), and
[plan](../superpowers/plans/2026-12-19-rm-005-container-startup.md).

Before removing overlap, all seven startup cases passed. In a disposable copy,
bypassing the checkout-root guard made only the nested-workspace case fail and
showed that dependency setup and hook installation ran. Removing a baked setup
input in a disposable container failed the runtime prerequisite case. The
review fix anchored the fixture's `env` lookup: the probe with `env` and
pre-commit available only on a relative `PATH` entry went from 0/7 to 7/7.

On the integrated commit, `bash tests/run-bats.sh tests/test-container-startup-support.bats`
passed 7/7, `make test_source` passed Ruff, 84 Python tests and 124 BATS cases,
and all seven base runtime cases passed with networking disabled. The fresh
ARM64 build (image `sha256:f076262ad447d9fb58edc3c9cc1daed7e17b793176df98bb2a9666cda82d02d6`)
used the official `gh` 2.107.0 `.deb` directly in a temporary build recipe
because the apt index no longer listed that version. The package pin was
unchanged, and the baked Dockerfile, requirements, and setup helper matched the
checkout byte for byte. The stock apt build remains blocked by that index; CI
and publication were not verified.

### RM-006

**Title:** Protect the remote update sequence

**Kind:** feature

**Status:** delivered

**Intent:** Exercise the remote driver with logged command stubs in BATS.
Fold pin-only expectations into the existing Make routing tests.

**Basis:** [RM-001](#rm-001), 2026-12-18. Editing pins and validating them are separate operations.
The owner approved the [design](../superpowers/specs/2026-12-19-rm-006-remote-update-design.md)
and [plan](../superpowers/plans/2026-12-19-rm-006-remote-update.md) on 2026-12-19.

**Finish:** Direct upgrades only edit pins; the remote driver refreshes hooks,
stages the intended files and validates unchanged pins. Failures stop later work.

**Delivery:** Verified on local `main` on 2026-12-19 at `cc777e0`, including
Make routing commit `42c4801`. The [OpenCode suite](../../tests/test-opencode-support.bats)
guards aggregate and all eighteen individual upgrade routes on success and
failure; native Updatecli checks still verify pin edits. The
[remote-update BATS suite](../../tests/integration/test-remote-update.bats) replaced
`RemoteUpdateTests` in `tests/test_validation_contracts.py`.
The new suite checks the unchanged path and all seven failure points, including
the exact arguments, checkout root, and propagated exit status. At `cc777e0`,
the [source runner](https://github.com/cwimmer/devcontainer/blob/cc777e0e56e638e09ccdd1da59026e0913572281/tests/run-source-tests.sh) and
[Python selection check](https://github.com/cwimmer/devcontainer/blob/cc777e0e56e638e09ccdd1da59026e0913572281/tests/test_validation_contracts.py)
included it. See the [contributor guide](../../CONTRIBUTING.md#source-testing),
[testing](testing.md), [repo map](repo-map.md), [architecture](architecture.md),
and [operations](operations.md) for the updated source coverage.

Before removing overlap, disposable Makefile changes triggered the guards for
staging after failed upgrades and for forbidden calls in both individual routing
groups. The replacement rejected disposable drivers that skipped `test_all` on
an empty diff, collapsed staging arguments, or ran from the wrong directory.
The original driver passed with poisoned host Make/Git commands and an unchanged
foreign index sentinel. Independent review reproduced the probes.

From a clean archive of the integrated commit, both focused suites passed via
`bash tests/run-bats.sh` (98 cases), and `make test_source` passed Ruff, 83 Python
tests, and 126 BATS cases. The stubbed `test_all` proves invocation only. No live
update, image build, remote CI run, or publication was verified for this change.

### RM-007

**Title:** Simplify image command assertions

**Kind:** feature

**Status:** delivered

**Intent:** Keep the existing Docker stub and replace its Python log analyzer
with BATS and jq checks on recorded argument arrays. Fold duplicate Make greps into behavior checks.

**Basis:** [RM-001](#rm-001), 2026-12-18. Protect image identity and order, not parser internals.
The owner approved the [design](../superpowers/specs/2026-12-20-rm-007-image-command-assertions-design.md)
and [plan](../superpowers/plans/2026-12-20-rm-007-image-command-assertions.md) on 2026-12-20.

**Finish:** Wrong platform, tag, premature verification and forbidden calls after
failure are detected. Builder fallback and cleanup still work; spaced arguments survive.

**Delivery:** Verified on local `main` on 2026-12-20 at merge commit `eaac5ac`
(migration `c430ddb`, review fix `a2eedeb`). The
[OpenCode suite](../../tests/test-opencode-support.bats) and
[Bash/jq comparator](../../tests/test_helper/image-build.bash) compare complete
Docker argument traces for the six Make targets and standalone verifier. The
Python analyzer was removed, and its replaced cases were retired from the
[Python helper tests](https://github.com/cwimmer/devcontainer/blob/eaac5acab5828f7863f157a23e81dbcca932fa04/tests/test_opencode_helpers.py). The
[Python Docker stub](https://github.com/cwimmer/devcontainer/blob/eaac5acab5828f7863f157a23e81dbcca932fa04/tests/test_helper/image-docker.py)
and its full-validation consumers were unchanged by RM-007.
See the [contributor guide](../../CONTRIBUTING.md#source-testing) and
[testing wiki](testing.md).

Before removing overlap, disposable Makefile probes rejected wrong Dockerfiles,
tags, platforms, missing load/pull flags, premature v2 verification, missing
v1 version and cleanup calls, and a Docker call after a failed runtime suite.
The wrong default `HOST_ARCH` failed with no Make override while the 18 explicit
target/architecture runs passed. The review fix for inherited `GNUMAKEFLAGS`
went from a failing host-detection check to a passing one. The restored checks
passed with no unmocked Docker, curl, or wget calls.

A clean archive of `eaac5ac` passed
`bash tests/run-bats.sh tests/test-opencode-support.bats` (92 cases) and
`make test_source` (Ruff, 69 Python tests, 122 BATS cases). This is local source
verification; no real image, CI, or publication was verified for this change.

### RM-008

**Title:** Replace the image Docker stub

**Kind:** feature

**Status:** delivered

**Intent:** After [RM-007](#rm-007), use a recording Bash executable for
image scenarios. Keep the old stub only for any remaining full-validation caller.

**Basis:** [RM-001](#rm-001), 2026-12-18. A simulated Docker command must never run real Docker.
The owner approved the [design](../superpowers/specs/2026-12-20-rm-008-image-docker-recorder-design.md)
and [plan](../superpowers/plans/2026-12-20-rm-008-image-docker-recorder.md) on 2026-12-20.

**Finish:** Only recognized argument vectors succeed, injected failures propagate,
and a failed runtime suite prevents subsequent image work.

**Delivery:** Verified on local `main` on 2026-12-20 at integrated commit
`6e7245846fc07dca6a5f2188a93ff51f499a85bb` (recorder implementation `faed416`,
review fix `6e72458`). GitHub reports `main` as the default branch. The
[Bash recorder](../../tests/test_helper/image-docker.bash),
[fixture](../../tests/test_helper/image-build.bash), and
[OpenCode suite](../../tests/test-opencode-support.bats) cover the six Make
targets and standalone v2 verifier. At RM-008 delivery, the
[Python stub](https://github.com/cwimmer/devcontainer/blob/6e7245846fc07dca6a5f2188a93ff51f499a85bb/tests/test_helper/image-docker.py)
was still used by the Python full-validation tests.
See the [contributor guide](../../CONTRIBUTING.md#source-testing) and
[testing wiki](testing.md).

The isolated incomplete-inspect check failed because Python returned success,
then passed with Bash. The logging-failure test detected a disposable mutation
that emitted the configured image ID before the failed append. Review also
reproduced silent UTF-8 substitution; its regression passed after the recorder
started rejecting lossy argument records before dispatch.

On the integrated commit, `bash tests/run-bats.sh tests/test-opencode-support.bats`
passed 92/92, including all six `Error 17` failure traces. `make test_source`
passed Ruff, 52 Python tests (including all four full-validation and fixture
isolation methods), and 144 BATS cases. This is local source evidence; no real
Docker image operation, hosted CI run, or publication was verified for RM-008.

### RM-009

**Title:** Verify the full Make build graph in BATS

**Kind:** feature

**Status:** delivered

**Intent:** Reuse [RM-008](#rm-008) in isolated Make fixtures; retire the
last Python Docker stub consumer and the stub.

**Basis:** [RM-001](#rm-001), 2026-12-18. Source failure must prevent expensive builds.
The owner approved the [design](../superpowers/specs/2026-12-21-rm-009-full-make-validation-design.md)
and [plan](../superpowers/plans/2026-12-21-rm-009-full-make-validation.md) on 2026-12-21.

**Finish:** Serial and parallel Make build the shared base once, run both
variants, and start zero Docker work after failed source checks. The fixture
isolates inherited Make overrides and checks the actual image references.

**Delivery:** Verified on local `main`, GitHub's default branch, on
2026-12-21 at merge commit `1519d7b7df04ed4b7bf4d1e8220757e767dc10da` (coverage
`305c1ae`, fixture retirement `bb77fb6`). The
[full-validation suite](../../tests/integration/test-full-validation.bats) uses
real Make with [shared expectations and fixture setup](../../tests/test_helper/image-build.bash)
and the [Bash Docker recorder](../../tests/test_helper/image-docker.bash).
The [OpenCode suite](../../tests/test-opencode-support.bats) retains standalone
coverage. The [source runner](../../tests/run-source-tests.sh) and its
[selection regression](https://github.com/cwimmer/devcontainer/blob/1519d7b7df04ed4b7bf4d1e8220757e767dc10da/tests/test_validation_contracts.py) included the
new suite. The same Python test file lost the two replaced full-validation
classes, and the old Python Docker stub was deleted.

Before retirement, removing `env -u SKIP` made both success cases fail on
inherited `SKIP=source-tests`. Ignoring pre-commit failure made both source
failure cases detect Docker attempts. Restoring the recipes made both pairs
pass, with zero Docker attempts after a failed source check. An additional
probe caught v2 starting before the shared base checks when its prerequisite
was removed. The restored suite verified the shared base once, both variants,
and six downstream failure points.

On the merge commit, `bash tests/run-bats.sh tests/test-opencode-support.bats`
passed 95/95, `bash tests/run-bats.sh tests/test-full-validation-support.bats`
passed 5/5, the focused source selection regression passed, and `make test_source`
passed Ruff, 48 Python tests, and 152 BATS cases. One warm local source run
at `05ed42c` took 191.5 s; the feature run at `bb77fb6` took 195.3 s on the
same host and cache (+3.8 s). These results establish offline source behavior
only; they do not establish real image behavior, hosted CI timing, or publication.

### RM-010

**Title:** Check Runner.Server package identity with jq

**Kind:** feature

**Status:** delivered

**Intent:** Move release and installed-file checks to one BATS helper shared
by fixture and image suites. Leave startup verification working during the transition.

**Basis:** [RM-001](#rm-001), 2026-12-18. The package can be inspected without
starting a server. The owner approved the
[design](../superpowers/specs/2026-12-21-rm-010-runner-server-package-design.md)
and [implementation plan](../superpowers/plans/2026-12-21-rm-010-runner-server-package.md)
on 2026-12-21.

**Finish:** x64 and arm64 fixtures pass; wrong version, duplicate project,
wrong executable and missing runtime files fail before startup.

**Delivery:** Verified from a clean archive of local `main`, GitHub's default
branch, on 2026-12-21 at merge commit `a900d1c3e1fea1ba8fef65d408ae0b19da269537`
(coverage `5dae5e7`, runtime wiring `f5336c9`, docs `4df2a03`, review fixes
`3da674f`). The [shared Bash/jq gate](../../tests/test_helper/runner-server-package.bash)
is used by the [source fixture suite](../../tests/test-runner-server-support.bats)
and the [base runtime suite](../../tests/runtime/test-base-runtime.bats).
The [source runner](../../tests/run-source-tests.sh) and
[selection regression](https://github.com/cwimmer/devcontainer/blob/a900d1c3e1fea1ba8fef65d408ae0b19da269537/tests/test_validation_contracts.py) registered it at that revision.
At that revision, the [Python probe](https://github.com/cwimmer/devcontainer/blob/a900d1c3e1fea1ba8fef65d408ae0b19da269537/tests/test_helper/runner_server_runtime.py)
and its [eight regressions](https://github.com/cwimmer/devcontainer/blob/a900d1c3e1fea1ba8fef65d408ae0b19da269537/tests/test_runner_server_runtime.py)
kept startup verification active. See the [contributor guide](../../CONTRIBUTING.md#source-testing)
and [testing wiki](testing.md).

Before retiring overlapping tests, disposable mutations caused the duplicate
project, malformed UTF-8, four non-JSON number, and suite-selection regressions
to fail. Restoring the checks passed all of them. Review reproduced stale Bash
command lookup and newline-terminated symlink target errors; both regressions
passed after the fix, along with nonregular manifest and wrong-type checks.
On the integrated revision, focused Runner.Server and OpenCode BATS suites
passed 13/13 and 94/94. The eight startup regressions and the selection
regression passed; `make test_source` passed Ruff, 42 Python tests, and
164 BATS cases, including both fixture architectures.

The native `linux/arm64` build produced image
`sha256:9af973721f34fe8bbbb8799c880c6e90da8d4f4c00bd96331ffcd3d55ab1a8a7`.
With external networking disabled, `bash /repo/tests/run-image-tests.sh`
exited 1 for each wrong pin, duplicate project, wrong `PATH` apphost, and
missing `libhostpolicy.so` probe; no startup sentinel ran. With a valid
package, the apphost sentinel recorded invocation and exited 23; the BATS
case reported startup failure and the image runner exited 1. The unmodified
image passed 8/8, including real loopback readiness and bounded shutdown.
The x64 fixture was checked offline; no native x64 image run, hosted CI run,
or publication was verified for this change.

### RM-011

**Title:** Bound Runner.Server startup and shutdown in Go

**Kind:** feature

**Status:** delivered

**Intent:** After [RM-010](#rm-010), replace the process probe with a
standard-library Go helper invoked by BATS. Build offline for the executing platform.

**Basis:** [RM-001](#rm-001), 2026-12-18. Readiness, timeouts and child cleanup
are coupled. The owner approved the
[design](../superpowers/specs/2026-12-21-rm-011-runner-server-runtime-design.md)
and [plan](../superpowers/plans/2026-12-21-rm-011-runner-server-runtime.md) on
2026-12-21.

**Finish:** Real connection data passes. Malformed or redirected responses,
timeouts and abnormal exits fail with logs and no leaked process. BATS runs the
focused Go regressions; no Python runtime verifier remains.

**Delivery:** Verified from a clean archive of local `main`, GitHub's default
branch, at `4498a0997a4f7179563bd5526f88ecf3e561d9ab` on 2026-12-21.
The [source BATS suite](../../tests/test-runner-server-support.bats) uses the
[offline Go wrapper](../../tests/test_helper/runner-server-go.bash) to run
[wire](../../tests/test_helper/runner-server-http_test.go) and
[lifecycle](../../tests/test_helper/runner-server-probe_test.go) regressions.
The [base runtime suite](../../tests/runtime/test-base-runtime.bats) checks
the package first, then builds the [HTTP check](../../tests/test_helper/runner-server-http.go)
and [apphost supervisor](../../tests/test_helper/runner-server-probe.go)
using the installed compiler. The Python probe and its eight tests were
retired after the replacement was proven.

Before retirement, accepting direct `SIGTERM` death in a disposable copy
made the shutdown regression fail; restoring the zero-only rule passed.
The review fix reproduced and corrected compiler-environment contamination
and rejection of valid HTTP header octets. On the integrated revision, focused
Runner.Server and OpenCode BATS passed 14/14 and 94/94. `make test_source`
passed Ruff, 34 Python regressions, and 165 BATS cases.

The fresh native `linux/arm64` build produced image
`sha256:9a39e0847237eabf56fe89eff3a409c14d3e4ae8f8d5b117a5edf8080cd5a117`.
With `--network none`, `bash /repo/tests/run-image-tests.sh` passed 8/8
with the pinned Runner.Server 3.14.0, including valid connection data and
normal zero exit after requested shutdown. The same runner exited 1 for an
invalid package without launching it, and exited 1 with captured logs after
a valid package's sentinel apphost exited 23. This is local source and ARM64
image evidence. Native AMD64 execution, hosted CI and publication were not
verified for RM-011.

### RM-012

**Title:** Verify CI source checks precede builds

**Kind:** feature

**Status:** rejected

**Intent:** Parse workflow YAML once with a focused Go checker called by
BATS. Provision pinned dependencies during setup, including CI. Move only the source gate first.

**Basis:** [RM-001](#rm-001), 2026-12-18. Generic linting cannot enforce repository step ordering.

**Finish:** Missing, bypassed or reordered checkout, setup or source checks fail.
Formatting changes pass. Warm validation requires no network or toolchain downloads.

**Closure:** On 2026-12-22, the owner canceled this planned project as
superseded by the [native CI design](../superpowers/specs/2026-12-20-native-image-ci-design.md).
Source validation and image builds start independently; release requires
source success. The [workflow](../../.github/workflows/image-build.yaml) and
[native CI suite](../../tests/test-native-ci-support.bats) enforce those gates.

### RM-013

**Title:** Verify publication policy for all three images

**Kind:** feature

**Status:** rejected

**Intent:** Check image tags, platforms, verification and publication.
The original plan was to extend [RM-012](#rm-012) and remove the Python
workflow checker and redundant parser tests.

**Basis:** [RM-001](#rm-001), 2026-12-18. Protect publication decisions independently of YAML spelling.

**Original finish criteria:** Mutations allowing non-main pushes, skipping required verification,
using the wrong image or omitting an architecture fail. Valid additional triggers pass.

**Closure:** On 2026-12-22, the owner canceled this planned project as
superseded by native CI. Commit `54a4c9c` removed the Python workflow checker.
The [jq workflow checks](../../tests/test_helper/native-workflow.jq) and
[native CI suite](../../tests/test-native-ci-support.bats) now exercise release
gates. The owner chose to keep the exact trigger list (`push`, `pull_request`,
`workflow_dispatch`). Adding a trigger requires an explicit policy review
rather than passing validation automatically.

### RM-014

**Title:** Provision pinned BATS dependencies independently

**Kind:** feature

**Status:** delivered

**Intent:** Provide a standalone shell setup and check command for BATS and its
two libraries before switching startup to it.

**Basis:** [RM-001](#rm-001), 2026-12-18. Reproducible setup does not require a Python virtual environment.
The owner approved the [design](../superpowers/specs/2026-12-22-rm-014-bats-tools-design.md)
and [implementation plan](../superpowers/plans/2026-12-22-rm-014-bats-tools.md).

**Finish:** Matching image tools are reused. Changed pins, incomplete setup,
spaced paths, unsafe links and concurrent setup have safe outcomes; warm checks never install.

**Delivery:** Verified on 2026-12-23 from a clean archive of local `main`,
GitHub's default branch, at `db94d2759bb956f4385cfb34bd882859b06a01f3`.
`scripts/bats-tools.sh` provisions the three Dockerfile pins without a Python
venv. `tests/test-bats-support.bats` and `tests/test_helper/bats-tools.bash`
cover the standalone command through the existing suite. `CONTRIBUTING.md`
and the affected wiki pages document usage, recovery, and source ownership.

- **Source:** With external networking disabled,
  `bash tests/run-bats.sh tests/test-bats-support.bats` passed 23 cases.
  `make test_source` passed 189 BATS cases, 34 Python regressions, and Ruff.
  Deliberate version-only, ambient-PATH, and Git-isolation mutations failed
  the intended assertions before integration.
- **Installed image seed:** On ARM64, standalone `setup`, `check`, and warm
  `setup` passed with Git fetching blocked and no Python on `PATH`. A nested
  suite loaded both helpers and passed using Bats `1.14.0`, bats-support
  `v0.3.0`, and bats-assert `v2.1.0`.
- **Fresh image:** No new image build was exercised.
- **Hosted CI:** No hosted run was performed for this local commit.
- **Publication:** The local merge was not pushed and no image was published.

### RM-015

**Title:** Exercise source runner boundaries from BATS

**Kind:** feature

**Status:** delivered

**Intent:** Replace the Python wrapper and runner fixtures with shell stubs
in a disposable checkout. Keep the real runner and prevent recursive test execution.

**Basis:** [RM-001](#rm-001), 2026-12-18. Guard the offline boundary before
switching runners. The owner approved the
[design](../superpowers/specs/2026-12-23-rm-015-source-runner-design.md) and
[implementation plan](../superpowers/plans/2026-12-23-rm-015-source-runner.md)
on 2026-12-23.

**Finish:** Focused selection preserves arguments and status, rejects runtime suites,
isolates Make overrides and detects unmocked Docker, curl or wget even when errors are swallowed.

**Delivery:** Verified on 2026-12-23 from a clean archive of local `main`,
GitHub's default branch, at `3d8c4e0601433979aa897b13699b1bf3f92a7319`
(coverage `ed9dd06`, retirement `18a6a09`). At that revision,
`tests/run-source-tests.sh` registered `tests/test-source-runner-support.bats`.
`tests/test-bats-support.bats` independently exercised focused selection through
`tests/run-bats.sh`; both suites used `tests/test_helper/source-runner.bash`.
`tests/test_opencode_helpers.py` and `SourceRunnerTests` were retired after
proving the replacement. `tests/test_validation_contracts.py` and shared setup
were still active. Inspect these historical files with local Git; for example,
`git show 3d8c4e0601433979aa897b13699b1bf3f92a7319:tests/test_validation_contracts.py`.

Before retirement, removing only the native CI registration failed the default
inventory case. Removing only the new runner suite failed ordinary
`make test_source` in the existing focused wrapper case. Restoring each entry
returned its check to passing. Other probes detected inherited Make overrides,
a bypassed deny guard, and narrowed unittest discovery. A relative `dirname`
stub remained usable after the fixture changed directories.

On the integrated commit, the affected suites passed 29/29 through
`bash tests/run-bats.sh`; `make test_source` passed Ruff, 28 Python tests and
195 BATS cases with external networking disabled. ShellCheck passed for the
changed shell files. No image validation, hosted CI run, or publication was
performed for this local change.

### RM-016

**Title:** Switch the source runner and startup to shell setup

**Kind:** feature

**Status:** delivered

**Intent:** After RM-002–RM-011, RM-014 and RM-015, switch Make, post-start and the source
runner to the tested shell setup. Retire unittest discovery, the Ruff pin tests
and the remaining Python environment tests. Leave the existing image seed intact.

**Basis:** [RM-001](#rm-001), 2026-12-18. CI and development share Make entry points.
The owner approved the [design](../superpowers/specs/2026-12-23-rm-016-bats-source-cutover-design.md)
and [implementation plan](../superpowers/plans/2026-12-23-rm-016-bats-source-cutover.md)
before implementation.

**Finish:** Fresh and warm setup work against the previous published base and
on CI hosts. All source scenarios run through BATS, without a Python test venv.

**Delivery:** Verified on 2026-12-23 from a clean archive of local `main`,
the repository's default branch, at `e0a606e351d6eb9d96d8f5455881746d22e2f087`.
`Makefile` now invokes shell setup, and `tests/run-source-tests.sh` checks
and dispatches BATS without a checkout test venv. The existing post-start
entry point picks up the shell setup through Make. The change updated
`tests/test_helper/source-runner.bash`, `tests/test-source-runner-support.bats`,
`tests/test-bats-support.bats`, `tests/runtime/test-base-runtime.bats`,
`CONTRIBUTING.md` and the affected wiki pages, and retired the two Python
source test files.

- **Local source and host compatibility:** On seedless Ubuntu 24.04 ARM64
  with Go 1.22.2, Updatecli 0.127.0, workflow parser 3.4.3 and pre-commit
  4.7.0, both fresh and warm setup were followed by offline focused
  runs (37/37 each) and `make test_source` (195/195 each). Warm setup did not
  fetch or replace files. The old runner failed the new fixture, isolated
  mutations exposed a provisioning request and the missing helper export,
  and the restored runner passed. A damaged BATS cache failed before dispatch
  without writes or fetches; explicit setup repaired it. ShellCheck passed.
- **Previous published base:** ARM64 from GHCR index
  `sha256:30cd7a28829dc0ab82ed9765396b372fa856e64f274ff55a5010301dd8860790`
  passed fresh and warm `make setup_tests` offline without fetching or
  replacing valid tools. Real post-start installed hooks and warmed offline.
  The focused source run passed 37/37. The existing updater fixtures look for
  Updatecli `0.126.0` on asdf hosts; the published base ships `0.127.0`.
  The same fixture failure reproduces before the BATS cutover.
- **Built image:** The native base build from the integrated archive ran
  `tests/run-image-tests.sh` in a temporary offline verification step after
  the unchanged recipe, passing 8/8. This verified the built filesystem;
  the requested tagged export could not complete within the Docker storage
  available locally. The cases
  rejected a wrong pre-commit version and a missing seed alias; the intact
  prerequisite gate passed. Separate startup probes rejected missing `jq`
  and Python 3.9.24 before later stages.
- **Hosted CI and publication:** No hosted run or new image publication was
  performed for this local integration.

### RM-017

**Title:** Remove the image's obsolete test environment seed

**Kind:** feature

**Status:** delivered

**Intent:** After [RM-016](#rm-016), remove the image's Python test cache
build, setup helper and test requirements. Change runtime verification to check
the installed tools directly without inline Python.

**Basis:** [RM-001](#rm-001), 2026-12-18. The checkout must work before the new image is published.
The owner approved the [design](../superpowers/specs/2026-12-23-rm-017-seedless-base-design.md)
and [implementation plan](../superpowers/plans/2026-12-23-rm-017-seedless-base.md)
on 2026-12-23.

**Finish:** A newly built image supplies pinned BATS and helpers, Python, venv,
pip, pipx, pre-commit and Commitizen. Offline runtime checks pass without the seed.

**Delivery:** Verified on 2026-12-23 from a clean archive of local `main`,
the default branch, at `efe7945e11ebe26a5b2fca7690d8793561a3140c`.
`Dockerfile` no longer seeds a test environment. The change removed
`tests/test_helper/test_environment.py` and `tests/requirements.txt`.
`scripts/bats-tools.sh` verifies installed tools independently of the cache
and reuses them individually during setup. `.devcontainer/post-start.sh`
and `tests/runtime/test-base-runtime.bats` share `scripts/image-prerequisites.sh`.
`tests/run-image-tests.sh` fixes the library location. The BATS and startup
fixtures, contributor guide and wiki now cover this flow.

- **Native image:** `docker buildx build --network host --platform linux/arm64 --load -t rm017:integrated "$p/integrated"`
  built `sha256:5ee2bab47c32c0eac668d22cb2198a88da8ba06c7e921827febc7aefe0dcd77f`
  from the archive. Before setup, `bash /repo/tests/run-image-tests.sh`
  passed 9/9 with `--network none`, no seed and no cache before or after.
  Damaged loaded support despite healthy overrides and a selected runner
  reporting 0.0.0 despite healthy asdf each failed only its own case
  (8/9, exit 1); each restoration passed 9/9.
- **Previous base:** GHCR `ghcr.io/cwimmer/devcontainer:latest` index
  `sha256:30cd7a28829dc0ab82ed9765396b372fa856e64f274ff55a5010301dd8860790`,
  ARM64 manifest `sha256:be2f3347667c3f58dacf24b887e11062f0e53578d69be2898342d135da7859fa`,
  image `sha256:24207329a9d4168c332226a71e9a98fbdbdeca57d1c6b7dd7a700f82e6728380`.
  Both bases passed fresh and warm `make setup_tests` and
  `bash scripts/bats-tools.sh check` offline without fetch or clone.
  In isolated checkouts, pre-commit 4.7.1 stopped real startup before setup
  and hook installation (exit 1, version and rebuild diagnostics). Restoring
  4.7.0 installed the hook on each. Bypassing the comparison failed the
  startup suite (9/10); restoring it passed 10/10.
- **CI-like host:** Seedless Ubuntu 24.04 ARM64
  `sha256:32e54f90a8e77becbc37a497221a7de077f823a3a93b8bf9ae566866dc45d25e`
  fetched only core 1.14.0, support 0.3.0 and assert 2.1.0 on cold setup.
  Offline unfiltered `make test_source` passed 198/198 after each setup.
  Across all three environments, warm setup preserved cache paths, inodes
  and timestamps without fetching. After each setup, offline
  `bash tests/run-bats.sh tests/test-bats-support.bats tests/test-container-startup-support.bats tests/test-source-runner-support.bats`
  passed 40/40, including damaged installations, partial reuse and startup recovery.
- **Both bases, fresh and warm `make test_source`: failed, reproduced pre-existing Updatecli issue, nonblocking for RM-017**.
  Each run passed 144/198 (54 failed, exit 2). Separate offline controls at
  `32f5b0d938f7d5bf1424a6e85600be4ec2406ff8` on each identical image passed
  37/37 focused and 141/195 full (54 failed, exit 2). Failure names and
  diagnostics matched: fixtures run `ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli`
  (exit 1, no versions set); both images install 0.127.0.
- **Rejected runs:** The first candidate export flattened `.tool-versions`,
  adding a Go selection failure (143/198 twice per base). `git archive`
  preserved the symlink and restored the matched 144/198 results. The first
  integrated new-image baseline control passed 140/195 (55 failed, exit 2):
  the mock parser can exit before reading input, causing SIGPIPE (141).
  A delayed writer reproduced it. A fresh unmodified control matched the
  earlier same-image control and both integrated runs by failure name and
  diagnostic. No hosted CI run or new publication was verified.

### RM-018

**Title:** Remove Ruff hooks and verify the program outcome

**Kind:** feature

**Status:** delivered

**Intent:** After [RM-017](#rm-017), remove the unused Ruff hooks,
check the contributor instructions and reconcile the final inventory.

**Basis:** [RM-001](#rm-001), 2026-12-18. The boundary is first-party code, not downstream tools.

**Finish:** No first-party Python in tracked files, generated fixtures or inline scripts.
Record `make test_all` evidence separately from actual CI and publication.

**Delivery:** Verified on `main` at `1e98ce477f548bc47b69bb3f1040c0663a56acb4`
on 2026-12-23. Implementation `4605c25` removed both Ruff hooks from the
[hook configuration](../../.pre-commit-config.yaml), deleted `ruff.toml` and updated the
[contributor guide](../../CONTRIBUTING.md) and [testing guide](testing.md).
See the [design](../superpowers/specs/2026-12-23-rm-018-ruff-removal-design.md)
and [plan](../superpowers/plans/2026-12-23-rm-018-ruff-removal.md).

- **Inventory:** Reviewed 196 tracked entries (194 regular files, one symlink,
  one external gitlink), including shebangs, inline commands and generated
  bodies. Zero active first-party Python files, inline scripts or generated
  Python fixtures. Historical plans retain examples. The startup and native
  CI `python3` doubles are Bash. Python, pip, venv, pipx, Commitizen, pre-commit
  and the workflow parser retain their installation and invocation paths.
  Make, hooks, CI and wrappers route to BATS: all 12 source suites match disk
  and one separate runtime suite has nine cases. The four Runner.Server Go
  files implement probes and tests invoked by BATS, not a second gate.
- **Hooks:** `pre-commit validate-config` passed. With both baseline and
  candidate configurations, yamllint rejected malformed YAML, ShellCheck
  reported SC2086 and actionlint rejected `runs-onn` at the original workflow
  path. All repairs passed. Hook, source-runner and full-validation BATS
  passed 20/20, including staged isolation and simulated Docker failures.
- **Real checks:** Linux ARM64, pre-commit 4.7.0, BATS 1.14.0, Updatecli
  0.126.0, Docker 29.10.2-1. `make test_source` passed 198/198.
  `make test_all` passed all four hooks but exited 2 at `Makefile:12`:
  BuildKit DNS timed out resolving `registry-1.docker.io` for
  `docker/dockerfile:1`. The unchanged `e4d79d9` solo run matched.
  Both comparison runs used the tracked `.tool-versions` symlink after
  correcting flattened checkouts. A concurrent baseline attempt stopped
  earlier in `TestRunnerServerRetry` (write timeout instead of 503); the
  solo baseline passed that case. The candidate passed it throughout.
- An isolated host-network builder resolved the registry but had only
  272 MiB free. Neither base platform completed; variant builds, native smoke
  and runtime checks (including downstream Python) and v1/v2 verification
  were not reached locally.

**Owner decision (2026-12-23):** Merge locally and use the
[hosted workflow](../../.github/workflows/image-build.yaml) after the owner's
push for remaining image verification. This replaces the local image gate
for this assessment; it does not make `make test_all` a pass. CI runs
`make test_source` and [native image checks](../../scripts/ci/native.sh)
on AMD64 and ARM64 using each job's verified base. Local lint results and
Make-only smoke checks are distinct from CI.

**Hosted verification:** [Run 91](https://github.com/cwimmer/devcontainer/actions/runs/51355035911)
passed source, both trusted native jobs and the aggregate `build` check.
Each architecture built and verified the base, OpenCode v1 and OpenCode v2.
The [base runtime suite](../../tests/runtime/test-base-runtime.bats) exercises
Python, system and venv pip, pipx, Commitizen and the shared prerequisites.
The untrusted `native` job was skipped as expected on a push to `main`.

**Publication:** The `release` job passed `Promote verified indexes`.
Independent GHCR readback found both Linux architectures and the exact
commit and run ID `51355035911` on each index:

| `ghcr.io/cwimmer/devcontainer` tag | Index digest observed 2026-12-23 |
| --- | --- |
| `latest` | `sha256:d6fd44211666b04b5f6d3fcc046e5fe91ced6ce3039f713e99b6755238f7716f` |
| `opencode` | `sha256:33e8dcc0cda13f49408f9464e5587486169cb1d8e3231303aae02728161092a3` |
| `opencode2` | `sha256:1e60e5c22cfb9e1e1f66444b872cadc63001ee941805bfb368dcc62de5224f99` |

### RM-019

**Title:** Detect omission of native CI from the default source run

**Kind:** fix

**Status:** idea

**Intent:** Cover native CI in the source-suite selection regression.
Coordinate with [RM-015](#rm-015) so the BATS replacement retains this check.

**Basis:** Agent-proposed during the 2026-12-20 wiki audit, recorded at the
owner's request for follow-up items. The [working agreement](#bats-first-refactoring-program)
requires selection coverage for each registered suite. The
[source runner](https://github.com/cwimmer/devcontainer/blob/2019ffe587f98ecddd2caeaaa6df8544fd974c7b/tests/run-source-tests.sh)
included the [native CI suite](../../tests/test-native-ci-support.bats)
among eleven suites, but the
[Python selection regression](https://github.com/cwimmer/devcontainer/blob/2019ffe587f98ecddd2caeaaa6df8544fd974c7b/tests/test_validation_contracts.py)
asserted only the other ten. See [RM-015](#rm-015) for the replacement coverage.

**Finish:** Removing only the native CI suite from a disposable runner fails
the selection regression. Restoring it passes the regression and `make test_source`.

**Coverage:** Verified under [RM-015](#rm-015) before Python retirement. This
entry retains the original follow-up idea; no separate project was started.

### RM-020

**Title:** Run all pre-commit checks in CI alongside image tests

**Kind:** feature

**Status:** delivered

**Intent:** Run `pre-commit run --all-files` in CI in parallel with image
testing, bringing CI closer to the `/update-devcontainer` validation gate.
Require the pre-commit result for the overall CI and release gates.

**Basis:** Owner request in conversation on 2026-12-21. At intake the
[workflow](../../.github/workflows/image-build.yaml) ran the source suite and
image tests independently, omitting the lint hooks in the
[pre-commit configuration](../../.pre-commit-config.yaml).
The [remote update command](../../.opencode/commands/update-devcontainer.md)
runs full validation, including all pre-commit checks.

**Progress (2026-12-29):** The owner approved the
[design](../superpowers/specs/2026-12-29-rm-020-ci-pre-commit-design.md)
and [plan](../superpowers/plans/2026-12-29-rm-020-ci-pre-commit.md).
The local workflow passed the focused suites and all four file hooks.

**Scope decision:** The owner is willing to omit separate smoke checks from CI.
This does not assert that every Codespace smoke command runs in the runtime
suite: the [Make targets](../../Makefile) include separate `gh --version` and
asdf-default Bats checks that are not in the [base runtime suite](../../tests/runtime/test-base-runtime.bats).

**Finish:** All configured pre-commit checks run against all files without
inherited skips, alongside image tests; a failed check fails CI and prevents
release. Preserve the existing source and native-image validation gates.

**Delivery (2026-12-29):** Verified the default branch `main` at
[`bc17db7`](https://github.com/cwimmer/devcontainer/commit/bc17db7a2b6750ba7560abe6a0ad97a2ad67cc47).
The [image workflow](../../.github/workflows/image-build.yaml) runs
`env -u SKIP pre-commit run --all-files` in `source`. The
[configured hooks](../../.pre-commit-config.yaml) invoke the source suite
once and run yamllint, ShellCheck and actionlint. The
[aggregate check](../../scripts/ci/aggregate.sh) and release guard require
source success. Local verification passed all 160 source tests, including
the [hook](../../tests/integration/test-validation-hooks.bats) and
[workflow](../../tests/test-native-ci-support.bats) failure cases.

[Run 96](https://github.com/cwimmer/devcontainer/actions/runs/52514324080)
passed on the push to `main`. The all-files step overlapped both trusted
native builds. Both architectures, `build` and `release` passed. See the
[timings and independent GHCR readback](testing.md#rm-020-verification--2026-12-29).

### RM-021

**Title:** Commit standards and enforcement

**Kind:** feature

**Status:** delivered

**Intent:** Require exactly one explicit `Release-Bump` trailer on every
new commit, including patches. Teach coding agents the rule and share one
validator between the local `commit-msg` hook and CI.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 1 brief](briefs/rm-021-commit-standards.md).
On 2026-12-29 the owner approved the [design](../superpowers/specs/2026-12-29-rm-021-commit-standards-design.md)
at `06522ed` and the [implementation plan](../superpowers/plans/2026-12-29-rm-021-commit-standards.md)
at `49290af`. On 2026-12-29 the owner simplified the message policy:
use Git's trailer parser with a literal `BREAKING CHANGE:` exception.
The [current guidance](../../CONTRIBUTING.md#commit-messages) supersedes
the design's custom block checks and support for `Refs #123`.

**Local implementation SHA:** `a4e20d8520252ebaad322f6cfc00f8e326486548`
includes the owner-approved simplification of the validator.
The [hooks](../../.pre-commit-config.yaml) and [push driver](../../scripts/ci/validate-push.sh)
share the [validator](../../scripts/validate-commit-message.sh). The
[workflow](../../.github/workflows/image-build.yaml) retains RM-020 and
checks messages independently on pushes after successful checkout.

**Integration SHA:** `3601a81d23612b4b3c082a9b810dc8569e3df511` on local `main`.

**Effective boundary:** `8decb626a8cf06bd7b9b1b84159ac0bc262ae687` and its
ancestors are exempt. Include every governed commit from design onward in
the first enforcing push. Later pushes check only newly reachable commits.

**Local checks:** [Merged checkout verification](testing.md#rm-021-local-verification--2026-12-29)
passed 181 source tests and all three linters. The merge range passed message
validation. The full pending push from `bc17db7` failed on `9214693`, an
intervening local `main` commit without a `Release-Bump` declaration.

**Hosted evidence (2026-12-29):** Default `main` at `294e1b9` contains
`3601a81`. [Push run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630)
passed checkout, file checks and both trusted builds. Message validation,
`source` and aggregate `build` failed; `release` skipped. This demonstrates
enforcement. The offending SHA comes from local preflight.

**Delivery (2027-01-01):** Default `main` at `6b8e605` contains `3601a81`.
The [push range reader](../../scripts/ci/push-range.sh) and local hook use
the shared validator. The [v2 release run](testing.md#rm-026-hosted-verification--2027-01-01)
passed commit validation and promotion, completing the hosted evidence.

**Gaps:** A compliant follow-up can publish changes from a rejected ancestor
without repairing its message. RM-024 keeps dispatches read-only.
See [recovery](../../CONTRIBUTING.md#push-preflight-and-recovery).

**Sequence:** Start here for this program. Coordinate with [RM-020](#rm-020) on
the CI job and tests. Running file checks alone cannot validate commit messages.

**Finish:** After a documented starting point, valid commits pass and a missing,
duplicate, invalid or contradictory declaration fails locally and blocks
publication in CI. Old history stays intact.

### RM-022

**Title:** Automated semantic versioning

**Kind:** feature

**Status:** delivered

**Intent:** Calculate one proposed version for the three images from every
successful push to `main`. Use the highest declared impact in the push and Git
release tags as history.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 2 brief](briefs/rm-022-version-calculation.md).
The [design](../superpowers/specs/2026-12-29-rm-022-version-calculation-design.md)
and [plan](../superpowers/plans/2026-12-29-rm-022-version-calculation.md)
guide the local implementation inspected on 2026-12-29.

**Delivery:** GitHub's advertised default branch `main` at
`b9035c1696406fe87cc30bf4147c0ded15e1bcd3` contains the
[calculator](../../scripts/ci/version-preview.sh), [release history](../../scripts/ci/release-history.sh),
historical advisory adapter and its
[workflow integration](../../.github/workflows/image-build.yaml).

- **Local, 2026-12-29:** [223 source tests](testing.md#rm-022-local-verification--2026-12-29)
  passed without skips at integrated ancestor `98659b26d571e4fd4b2f1bc56d292a10cf7c6867`.
- **Hosted, 2026-12-30:** The GitHub API confirmed mandatory checks, preview,
  both trusted native jobs, aggregate and release for
  [main push 52720218539](https://github.com/cwimmer/devcontainer/actions/runs/52720218539).
- **Owner summary:** The owner supplied the rendered `preview`: prior none,
  winner `minor` at `3010fcbaaaf54eab450616e6a7ed47ea3cb8d50d`, proposal
  `v1.0.0`, no refusal or pending endpoint. Git confirmed the winner and
  ancestry; the public tag list was empty.
- **Registry:** [Independent anonymous GHCR reads](testing.md#rm-022-hosted-verification--2026-12-30)
  confirmed both platforms and that run and SHA on all three existing indexes.
  These predecessor results apply to RM-022.

**Sequence:** After [RM-021](#rm-021). Run in preview mode on Ubuntu 24.04. Keep
current publication unchanged.

**Finish:** Show the initial `v1.0.0` proposal, numeric increments, overlapping
pushes, failures and repeat attempts with reproducible tests and a CI preview.
Create no release tags in this phase.

### RM-023

**Title:** Container repository restructuring

**Kind:** feature

**Status:** delivered

**Intent:** Publish Base, OpenCode v1 and OpenCode v2 as three GHCR
packages from this Git repository. Keep their shared base and support both Linux
architectures.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 3 brief](briefs/rm-023-image-repositories.md). The owner approved
implementation on 2026-12-30 using the
[design](../superpowers/specs/2026-12-30-rm-023-image-repositories-design.md)
and [plan](../superpowers/plans/2026-12-30-rm-023-image-repositories.md).

**Delivery:** Default `main` at `27afab0ab3fbe3934f4621b8f434e1b7c02e8715`
implemented the [three-package mapping](../../scripts/ci/editions.sh) and
both legacy aliases. The [image workflow](../../.github/workflows/image-build.yaml)
passed source, both native builds, aggregate and publication in
[run 52785257983](https://github.com/cwimmer/devcontainer/actions/runs/52785257983).
All three packages were public and linked. Independent checks verified both
platform graphs on all five references, identical legacy indexes, anonymous
ARM64 pulls and runtime checks, and a disposable v2 devcontainer. The owner
accepted ARM64 consumer execution for this phase only. See the
[digests and exceptions](../superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md)
and [earlier local results](testing.md#rm-023-local-verification--2026-12-30).

**Sequence:** After [RM-022](#rm-022). Retain the existing U24 pull references
during migration. Leave versioned publication to [RM-024](#rm-024).

**Owner decision (2026-12-31):** The owner reaffirmed that RM-023 is complete.
The historical results above support delivery. Some pre-rollout approvals,
policy checks and pulls lack separate records.

### RM-024

**Title:** Continuous release automation

**Kind:** feature

**Status:** delivered

**Intent:** Release all three packages together for every validated push
to `main`. Start at `v1.0.1` on U24. Publish the matching Git tag, write-once
full image tags and moving aliases.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 4 brief](briefs/rm-024-continuous-releases.md). On 2027-01-01 the
owner chose to preserve the Git-only milestone and start image releases
at `v1.0.1` without a supplemental evidence tag.

**Decision (2027-01-01):** Keep one release per successful push. The owner
accepts native Actions concurrency for infrequent pushes and manual
intervention after partial writes. The [publisher](../../scripts/ci/release.sh)
uses Git tags and native artifacts. This supersedes the original requirements
for independent push ordering and automated recovery.

**Delivery:** The [workflow](../../.github/workflows/image-build.yaml)
published `v1.0.1` at `5e5f432f2042fe380d9d61caef0a8a94619188d3` on
2027-01-01. [Independent readback](testing.md#rm-024-hosted-verification)
confirmed both architectures, all 14 references and the annotated Git tag.

The documentation-only push at `3e854fbe8c196a1ec40b808b57ac902093be289a`
automatically published [v1.0.2](https://github.com/cwimmer/devcontainer/actions/runs/53154490204).
All moving aliases advanced. All three `v1.0.1` indexes kept their original
digests.

### RM-025

**Title:** Emergency maintenance releases

**Kind:** feature

**Status:** delivered

**Intent:** Allow an urgent fix to ship on a previous major at the owner's
discretion. Use the same workflow, restrict maintenance pushes to patches and
keep current releases untouched.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 5 brief](briefs/rm-025-emergency-maintenance.md).

**Sequence:** After [RM-024](#rm-024), before the U26 upgrade. No routine
backports, recurring builds or promised support period.

**Decision (2027-01-01):** The owner superseded on-demand branch creation.
At migration, retain `v1` for U24 and use `main` for U26. Configure each
branch's workflow explicitly. Leave `v1` dormant between urgent fixes.

**Local progress (2027-01-01):** [Rehearsal](testing.md#rm-025-local-rehearsal)
on `rm-025-v1-maintenance` covers the [publisher](../../scripts/ci/release.sh)
at `fc1eb5a` and [local builder](../../scripts/local-image.sh) at `1ab2b0a`.

**Delivery (2027-01-01):** [Actions run 53179165723](https://github.com/cwimmer/devcontainer/actions/runs/53179165723)
published Ubuntu 24.04 `v1.1.0` from default `main` at
`57336647a362f185cba4f8376adaaf40ecccb084`. The [workflow](../../.github/workflows/image-build.yaml),
[v1 guard](../../scripts/ci/registry.sh) and [publisher](../../scripts/ci/release.sh)
are present in the tagged checkout. Source, integration, both native builds
and publication passed. [Independent readback](testing.md#rm-025-hosted-verification)
confirmed the annotated tag and 20 GHCR references. The maintenance push
was rehearsed in isolation. [RM-026](#rm-026) is next.

**Finish:** An isolated rehearsal advances only the intended older series for
all three images. Prove that current tags, `latest` and legacy aliases stay
unchanged. Verify the capability in a completed U24 release before RM-026.
No live maintenance branch or emergency release is needed for rehearsal.

### RM-026

**Title:** Ubuntu 26.04 migration

**Kind:** feature

**Status:** delivered

**Intent:** Move the base and both derived images to Ubuntu 26.04. Give
U24 consumers an explicit v1 selection before the normal release process
publishes `v2.0.0`.

**Basis:** Owner request on 2026-12-28 to plan six separate projects in the
[versioned release program](#versioned-devcontainer-releases). See the
[Phase 6 brief](briefs/rm-026-ubuntu-26-04.md).

**Sequence:** After [RM-025](#rm-025). Keep the three package names and
distinguish the Ubuntu transition from the two OpenCode editions.

**Local progress (2027-01-01):** The owner approved the [design](../superpowers/specs/2027-01-01-rm-026-ubuntu-26-04-design.md)
and [plan](../superpowers/plans/2027-01-01-rm-026-ubuntu-26-04.md).
Local `345ac2b` targets U26 and `0d823ff` stops legacy promotion.
See [preflight](testing.md#rm-026-preflight--2027-01-01). The owner
subsequently set aside downstream consumer work, including rebuilds and rollback.

**Delivery (2027-01-01):** Remote `v1` at `c5697ab` retains Ubuntu 24.04.
Default `main` at `6b8e605` published the [Base](../../Dockerfile) and
both [OpenCode 1](../../Dockerfile.OpenCode) and [OpenCode 2](../../Dockerfile.OpenCode2)
as `v2.0.0`. The [publisher's reference list](../../scripts/ci/editions.sh)
leaves legacy tags frozen. [Hosted and independent checks](testing.md#rm-026-hosted-verification--2027-01-01)
verified both architectures, all canonical and retained references, ancestry
and contributor startup. No downstream changes are claimed.

**Finish:** Verify the published v2 family on both architectures, a working U26
consumer and a working U24 consumer on v1. Record the last v1 release, old
reference behavior and the recovery procedure.

### RM-027

**Title:** Upgrade the OpenSSH client for post-quantum key exchange and signatures

**Kind:** feature

**Status:** planned

**Intent:** TODO: Upgrade the base image’s OpenSSH client to support
`mlkem768x25519-sha256` for key exchange and `ssh-mldsa44-ed25519` for
hybrid signatures. Choose the version by algorithm support.

**Basis:** On 2026-12-29 the owner requested this upgrade and specified
the [SSH runtime tests](../../tests/runtime/test-ssh-pqc.bats) as the
acceptance criteria. Both checks failed against the cached base image
before they were skipped.

**Finish:** Remove the skip and verify that both checks pass in the rebuilt
base image. `ssh -Q kex` and `ssh -Q key` must list the respective names
exactly.

### RM-028

**Title:** Move doctl installation into asdf

**Kind:** feature

**Status:** idea

**Intent:** Move the base image's `doctl` installation into asdf.

**Basis:** Owner request in conversation on 2026-12-30. The
[Dockerfile](../../Dockerfile) currently installs a pinned Linux AMD64 archive
directly, while other tools use asdf. The
[contributor guide](../../CONTRIBUTING.md#tool-version-maintenance) identifies
the related defaults, upgrade configuration, documentation and tests to review
when adding an asdf-managed tool. The asdf plugin and migration details remain
to be determined.

### RM-029

**Title:** Change OpenCode v1 to Node.js 26

**Kind:** feature

**Status:** idea

**Intent:** Change the Node.js major version used by the OpenCode v1 image to 26.

**Basis:** Owner request in conversation on 2026-12-30. The
[OpenCode v1 Dockerfile](../../Dockerfile.OpenCode) currently selects Node.js 27.
The [Node.js update manifest](../../updatecli.d/nodejs.yaml) selects the latest
major, so its behavior needs consideration when making this change.

### RM-030

**Title:** Replace Runner.Server with Gitea Runner

**Kind:** feature

**Status:** idea

**Intent:** Replace Runner.Server in the image with Gitea Runner.

**Basis:** Owner request in conversation on 2026-12-30. The
[base Dockerfile](../../Dockerfile) installs Runner.Server and Runner.Client;
the [runtime suite](../../tests/runtime/test-base-runtime.bats) checks the
Runner.Server package and startup. The replacement and its verification details
remain to be determined.

## Source map
- `docs/superpowers/specs/2027-01-01-rm-026-ubuntu-26-04-design.md` — approved migration design
- `docs/superpowers/plans/2027-01-01-rm-026-ubuntu-26-04.md` — implementation and verification plan
- `scripts/local-image.sh` — local parent verification for RM-025
- [Run 53179165723](https://github.com/cwimmer/devcontainer/actions/runs/53179165723) — RM-025 hosted U24 release
- Owner request in conversation on 2026-12-30 — Gitea Runner replacement idea
- `updatecli.d/runner-server.yaml` — existing Runner.Server pin update
- Owner request in conversation on 2026-12-30 — OpenCode v1 Node.js 26 roadmap idea
- `Dockerfile.OpenCode` — OpenCode v1 Node.js installation and major pin
- `updatecli.d/nodejs.yaml` — Node.js major version discovery and pin update
- Owner request in conversation on 2026-12-30 — doctl asdf roadmap idea
- `updatecli.d/doctl.yaml` — existing doctl pin update
- `docs/superpowers/specs/2026-12-29-rm-020-ci-pre-commit-design.md` — approved CI scope
- `docs/superpowers/plans/2026-12-29-rm-020-ci-pre-commit.md` — approved validation plan

- `docs/wiki/briefs/rm-021-commit-standards.md` — RM-021 scope and verification
- `docs/superpowers/specs/2026-12-29-rm-021-commit-standards-design.md` — approved enforcement decisions
- `docs/superpowers/plans/2026-12-29-rm-021-commit-standards.md` — approved implementation and verification plan
- `scripts/validate-commit-message.sh` — shared message policy
- `scripts/ci/validate-push.sh` — exemption and introduced history
- `docs/wiki/briefs/rm-022-version-calculation.md` — RM-022 scope and verification
- [Run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630) — RM-021 enforcement at `294e1b9`
- `docs/superpowers/specs/2026-12-29-rm-022-version-calculation-design.md` — preview decisions
- `docs/superpowers/plans/2026-12-29-rm-022-version-calculation.md` — implementation and verification sequence
- `scripts/ci/push-range.sh` — shared range validation
- `scripts/ci/version-preview.sh` — offline calculation
- `scripts/ci/release-history.sh` — verified tag history
- `docs/superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md` — RM-023 evidence and RM-024 gates
- `tests/integration/test-version-preview.bats` — version preview and Git history scenarios
- [Run 52720218539](https://github.com/cwimmer/devcontainer/actions/runs/52720218539) — trusted RM-022 run at `b9035c1`
- `docs/wiki/briefs/rm-023-image-repositories.md` — RM-023 scope and verification
- `docs/superpowers/specs/2026-12-30-rm-023-image-repositories-design.md` — RM-022 prerequisite and RM-023 design
- `docs/superpowers/plans/2026-12-30-rm-023-image-repositories.md` — approved implementation and rollout gates
- `scripts/ci/editions.sh` — edition and destination routing
- `scripts/ci/registry.sh` — per-package staging and verification
- `scripts/ci/release.sh` — versioned promotion and Git tag
- `docs/wiki/briefs/rm-024-continuous-releases.md` — RM-024 scope and verification
- `docs/wiki/operations.md` — implications of the manual Git tag
- Owner direction on 2027-01-01 — complete the rollout after the manual Git tag
- `docs/wiki/briefs/rm-025-emergency-maintenance.md` — RM-025 scope and verification
- `docs/wiki/briefs/rm-026-ubuntu-26-04.md` — RM-026 scope and verification
- Owner decisions in the 2026-12-28 design discussion — release policy, project sequence and request for six briefs

- `AGENTS.md` — testing policy
- `docs/superpowers/specs/2026-12-26-source-suite-rationalization-design.md` — performance objective and Phase 4 decision criteria
- `docs/wiki/testing.md` — owner acceptance measurements and separate agent verification
- `tests/integration/test-updatecli.bats` — consolidated upgrade and transport checks
- `docs/superpowers/specs/2026-12-18-bats-first-design.md` — scope and test decisions
- `docs/superpowers/specs/2026-12-21-docs-only-source-hook-design.md` — later deletion-only behavior
- `docs/superpowers/specs/2026-12-23-rm-018-ruff-removal-design.md` — inventory and acceptance boundaries
- `docs/superpowers/plans/2026-12-23-rm-018-ruff-removal.md` — controls and verification procedure
- `docs/superpowers/specs/2026-12-20-native-image-ci-design.md` — parallel validation and release requirements
- `docs/superpowers/plans/2026-12-19-rm-002-devcontainer-contract.md` — approved RM-002 implementation and verification steps
- `docs/superpowers/specs/2026-12-19-rm-003-retire-opencode-copy-design.md` — approved retirement scope and test dispositions
- `docs/superpowers/plans/2026-12-19-rm-003-retire-opencode-copy.md` — cleanup and verification steps
- `docs/superpowers/specs/2026-12-19-rm-004-commit-protection-design.md` — approved commit protection scope and test dispositions
- `docs/superpowers/plans/2026-12-19-rm-004-commit-protection.md` — commit scenarios and verification steps
- `docs/superpowers/specs/2026-12-19-rm-005-container-startup-design.md` — approved startup coverage and dispositions
- `docs/superpowers/plans/2026-12-19-rm-005-container-startup.md` — startup scenarios, image checks, and delivery gate
- `docs/superpowers/specs/2026-12-19-rm-006-remote-update-design.md` — approved remote update scope and test dispositions
- `docs/superpowers/plans/2026-12-19-rm-006-remote-update.md` — offline probes, suite migration, and delivery gate
- `docs/superpowers/specs/2026-12-20-rm-007-image-command-assertions-design.md` — approved image trace scope and test dispositions
- `docs/superpowers/plans/2026-12-20-rm-007-image-command-assertions.md` — migration, disposable probes, and delivery gate
- `docs/superpowers/specs/2026-12-20-rm-008-image-docker-recorder-design.md` — approved recorder scope and retained coverage
- `docs/superpowers/plans/2026-12-20-rm-008-image-docker-recorder.md` — offline probes, implementation, and delivery gate
- `docs/superpowers/specs/2026-12-21-rm-009-full-make-validation-design.md` — approved full-graph coverage and retirement scope
- `docs/superpowers/plans/2026-12-21-rm-009-full-make-validation.md` — replacement checks, mutation probes, and delivery gate
- `docs/superpowers/specs/2026-12-21-rm-010-runner-server-package-design.md` — approved Runner.Server package gate and startup boundary
- `docs/superpowers/plans/2026-12-21-rm-010-runner-server-package.md` — fixture, built-image, and integration verification
- `docs/superpowers/specs/2026-12-21-rm-011-runner-server-runtime-design.md` — approved startup, retry and shutdown scope
- `docs/superpowers/plans/2026-12-21-rm-011-runner-server-runtime.md` — source, image and integration verification
- `docs/superpowers/specs/2026-12-22-rm-014-bats-tools-design.md` — approved standalone BATS setup contract
- `docs/superpowers/plans/2026-12-22-rm-014-bats-tools.md` — standalone BATS implementation and verification
- `docs/superpowers/specs/2026-12-23-rm-015-source-runner-design.md` — approved runner regression scope
- `docs/superpowers/plans/2026-12-23-rm-015-source-runner.md` — fixture migration and verification steps
- `scripts/bats-tools.sh` — installed verification, per-tool reuse and checkout cache checks
- `tests/test-bats-support.bats` — independent focused runner selection
- `tests/integration/test-bats.bats` — standalone setup and cache checks
- `tests/test_helper/bats-tools.bash` — disposable toolchain and Git fixtures
- `CONTRIBUTING.md` — focused validation command
- `tests/run-source-tests.sh` — current source selection and guards
- `tests/run-bats.sh` — focused source runner entry point
- `docs/superpowers/specs/2026-12-23-rm-016-bats-source-cutover-design.md` — approved source cutover and test dispositions
- `docs/superpowers/plans/2026-12-23-rm-016-bats-source-cutover.md` — cutover verification and delivery plan
- `docs/superpowers/specs/2026-12-23-rm-017-seedless-base-design.md` — installed-tool and startup contracts
- `docs/superpowers/plans/2026-12-23-rm-017-seedless-base.md` — verification matrix and matched-control rule
- `scripts/image-prerequisites.sh` — shared startup and runtime checks
- `tests/run-image-tests.sh` — installed helper selection
- `scripts/ci/workflow-parser.sh` — separate parser setup and probe
- `tests/test_helper/final-individual-updatecli.bash` — individual updater asdf lookup
- `tests/test_helper/github-latest-updatecli.bash` — GitHub and PyPI fixtures using the shared Updatecli lookup
- `tests/test_helper/opencode-updatecli.bash` — OpenCode asdf lookup
- `tests/test_helper/opencode2-updatecli.bash` — OpenCode2 asdf lookup
- `tests/test-devcontainer-support.bats` — live configuration and lock scenarios
- `tests/test_helper/devcontainer-contract.jq` — live configuration and lock expectations
- `tests/integration/test-validation-hooks.bats` — disposable-repository commit protection
- `tests/integration/test-container-startup.bats` — startup stages and isolated checkout scenarios
- `tests/runtime/test-base-runtime.bats` — built-base prerequisite, tool, and Runner.Server checks
- `tests/runtime/test-ssh-pqc.bats` — RM-027 algorithm checks and current skip
- `tests/test-runner-server-support.bats` — offline Runner.Server package checks
- `tests/integration/test-runner-server.bats` — Runner.Server probe fixtures
- `tests/test_helper/runner-server-package.bash` — shared Runner.Server package gate
- `tests/test_helper/runner-server-go.bash` — offline native Go commands for BATS
- `tests/test_helper/runner-server-http.go` — bounded connection-data response validation
- `tests/test_helper/runner-server-http_test.go` — offline wire response and deadline regressions
- `tests/test_helper/runner-server-probe.go` — isolated apphost lifecycle
- `tests/test_helper/runner-server-probe_test.go` — offline retries, early exits and shutdown regressions
- `tests/test-opencode-support.bats` — Dockerfile declarations
- `tests/integration/test-opencode.bats` — Make and ordered image verifier contracts
- `tests/integration/test-full-validation.bats` — full Make graph and source failure contract
- `tests/test_helper/image-build.bash` — Docker fixture and jq comparison of complete argument traces
- `tests/test_helper/image-docker.bash` — recording Docker executable for OpenCode and full-validation BATS
- `tests/integration/test-remote-update.bats` — exact remote sequence and failure propagation
- `scripts/update-devcontainer.sh` — remote update orchestration under test
- `.opencode/commands/update-devcontainer.md` — remote update and validation instructions
- `.pre-commit-config.yaml` — configured source, lint and message hooks
- `Makefile` — current startup target, full validation and image smoke commands
- `.tool-versions` — tracked symlink used during historical verification
- `tests/test-source-runner-support.bats` — source inventory and runner boundary scenarios
- `tests/test_helper/source-runner.bash` — shared runner fixture
- `Dockerfile` — base tools, including developer-facing asdf yq, and image setup
- `.devcontainer/devcontainer.json` — current `make install-dev-tools` startup command
- [Historical startup script at RM-017 delivery](https://github.com/cwimmer/devcontainer/blob/efe7945e11ebe26a5b2fca7690d8793561a3140c/.devcontainer/post-start.sh) — superseded by the Make target in `7fc40e6`
- `.github/workflows/image-build.yaml` — validation and publication order
- `scripts/ci/aggregate.sh` — required source and matrix results
- [Run 96](https://github.com/cwimmer/devcontainer/actions/runs/52514324080) — RM-020 hosted validation and promotion at `bc17db7`
- `scripts/ci/native.sh` — native base and variant verification on each architecture
- [Run 91](https://github.com/cwimmer/devcontainer/actions/runs/51355035911) — source, trusted builds, aggregate and release for `1e98ce4`
- [GHCR manifests](https://ghcr.io/v2/cwimmer/devcontainer/manifests/latest) — direct registry reads of `latest`, `opencode` and `opencode2` on 2026-12-23
- `tests/test-native-ci-support.bats` — independent native lanes and release gate checks
- `tests/test_helper/native-workflow.jq` — current workflow policy assertions

## Confidence / gaps

- RM-027: The skipped checks establish the required algorithm names. A client
  release that supports both remains to be verified.

- Verified: RM-020 passed on a trusted push to `main`. Failure, cancellation
  and untrusted event handling were exercised in local fixtures.

- Solid: the owner selected the six release projects on 2026-12-28.
  RM-021 blocked a hosted push. RM-022 delivered advisory previews.
  RM-023 delivered three packages. [RM-024](#rm-024) delivered automatic
  releases `v1.0.1` and `v1.0.2`. [RM-025](#rm-025) shipped in `v1.1.0`.
  [RM-026](#rm-026) shipped `v2.0.0`. Downstream work was set aside by the owner.

- The owner supplied the acceptance timings and single-gate decision on
  2026-12-27. The agent’s separate runs did not reproduce that median.

- Solid: the owner selected this direction on 2026-12-18.
- Owner decisions: RM-012 and RM-013 closed as superseded on 2026-12-22, without delivery claims.
- Verified: RM-001 through RM-011 and RM-014 through RM-018 are delivered
  on `main`; see their Delivery records.
- [RM-018](#rm-018) used owner-approved hosted image verification.
  Local `make test_all` remained blocked by BuildKit DNS.
