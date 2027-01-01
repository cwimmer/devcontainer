---
title: Testing
type: testing
updated: 2027-01-01
confidence: high
---

# Testing

## Source and commit gate

The base image provides GNU Make, Bash 4+, Go, Python 3.10+ with venv and
ensurepip, Git, jq, GNU sed/coreutils, and the Dockerfile's exact pre-commit
version. CI tests exercise provisioning with a changed pin. Startup tests
verify that a wrong pre-commit version stops setup and that restoring it
allows hook installation.
Post-start checks image prerequisites and provisions the separate source BATS
cache through `make setup_tests`. It sets up the host-only YAML parser before
installing the Git hooks and their environments. Run `bash scripts/ci/workflow-parser.sh
check` for an offline check and replace `check` with `setup` to repair it.

`make test_source` verifies the BATS cache and runs the source suites listed in
[`tests/run-source-tests.sh`](../../tests/run-source-tests.sh) without using a
Python test venv. These tests check Dockerfile declarations, devcontainer
configuration and feature locks, workflow policy, package metadata, message
validation and test selection. They use direct checks and isolated inputs.
The source and integration runners both reject unmocked Docker, curl and
wget calls, even when a test swallows the command failure.

## Offline integration tests

`make test_integration` passes `--integration` to the same runner. For a
focused run, append registered integration paths or basenames, for example
`bash tests/run-source-tests.sh --integration test-updatecli.bats`.
Use the integration target for cases that combine tools or scripts:

- BATS provisioning and repair, container startup and the remote update driver.
- Native Updatecli runs and Make upgrade routes against local fixtures.
- Version previews against disposable Git histories with `svu`.
- Runner.Server Go probes using loopback HTTP and child processes.
- OpenCode image commands and serial and parallel `test_all` runs using
  recording Docker stubs. These check platform selection, image identity,
  command order and failure propagation without building images.
- [Native CI](../../tests/integration/test-native-ci.bats): OCI identity,
  simulated native builds, registry staging and readback.
- [Validation hooks](../../tests/integration/test-validation-hooks.bats):
  installed Git hooks, staged changes and historical push ranges.
- [Release](../../tests/integration/test-release.bats): main and retained v1
  publication, rejection and interrupted retries using a registry fixture
  and a disposable Git remote.

`make test_source` and local pre-commit retain the workflow, tooling,
edition and direct commit-message validator checks. Neither runs these
integration suites. The installed `commit-msg` hook still validates each
commit, including documentation changes.

`make test_all` runs pre-commit, then integration tests, then image builds.
A failed integration test stops local builds even under parallel Make.
Hosted CI runs `make test_integration` in `source` after file and applicable
push checks. Native jobs can still start independently; publication requires
the `source` job to succeed.

Register new integration suites in the runner's `--integration` selection.
The runner tests compare each selection with its directory's BATS files.

## Suite details

The Updatecli suite records all 23 Make routes and exercises native updates
for 22 pins against local fixtures. Actions uses manifest discovery only.
Tests compare entire fixture trees, including unrelated edits and backups.
Pre-commit represents preview and repeat behavior. Go exercises refused
transport, kubectl follows a local redirect and npm uses a loopback registry.
The OpenCode image command suite runs independently. Both run in `make test_integration`.
Before changing `HOME`, `native_updatecli_binary` resolves Updatecli through
asdf using an explicit `ASDF_UPDATECLI_VERSION` or the installed image's
generated defaults when available. Without asdf it uses `updatecli` on `PATH`.

The source runner suite exercises the real runner with recording shell stubs.
It compares default selection with the source files on disk, including native
CI, and checks invalid selections, stage failures, inherited Make controls and
swallowed external denials. The fixture also verifies that the runner invokes the
checked executable and replaces inherited helper paths with the checked cache.
The existing BATS support suite separately requests
the runner suite through the real focused wrapper, checking argument order and
status propagation. Its check still runs if default selection omits the runner
suite. Both use a restricted tool path to prevent recursion and real external
calls in the disposable checkout.

Routine checks do not install dependencies. Run `make setup_tests` or restart
the container to repair the BATS cache. The cache parent defaults to
`${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats` and is overridable with
`DEVCONTAINER_BATS_CACHE`. The runner sets `BATS_LIB_PATH` and
`DEVCONTAINER_BATS_LIB_PATH`; built-image tests use `/usr/local/share`.

The [BATS tools command](../../CONTRIBUTING.md#standalone-bats-setup-and-check)
provisions just the three BATS tools without a venv. The BATS integration
suite uses disposable offline fixtures to check per-tool reuse, rejection of
damaged installations even with a good cache, pinned local clones, nested
helper loading, cache repair, Git isolation and concurrent setup.

The Runner.Server retry fixture records each request and its intended
response. Persistent unavailability must produce multiple attempts, a
bounded readiness timeout with a cause, captured logs and child cleanup.
The HTTP test checks the 503 diagnostic for a complete response. A final
request interrupted by the deadline can instead report a transport error.

The pre-commit `source-tests` hook runs the complete source suite once, without
passing filenames, when a staged existing path outside `docs/` matches,
including symlinks and submodules. It skips docs-only commits. Pre-commit
filters deleted files, so deletion-only commits outside `docs/` and renames
into `docs/` can skip the hook too.
The yamllint, ShellCheck and actionlint hooks each check matching staged
files independently of the source hook. Only yamllint excludes
`.github/workflows/reuse.yaml`. That workflow runs the standalone REUSE
compliance check on pushes and pull requests. Pre-commit
supplies staged/unstaged isolation. The hook integration suite uses real Git,
pre-commit, and Make in offline, disposable repositories. It checks config,
docs, mixed commits, symlinks, gitlinks, all-files runs and Make's argument
list. It leaves deleted-file filtering to pre-commit, rejects missing tools, and
verifies that an unstaged repair cannot hide a staged regression or be lost
when the commit is rejected.

The startup suite invokes `make -C "$workspace" install-dev-tools` from
outside a checkout with spaces in its path. It checks stage failures,
rejects attempts to use a parent
checkout, and verifies that inherited Git selectors cannot redirect hook
installation. After two starts a real commit exercises both installed stages
and each legacy hook once. A conflicting `core.hooksPath` stays unchanged.

The focused wrapper accepts only explicit source BATS filenames. The
[contributor source-testing guide](../../CONTRIBUTING.md#source-testing)
owns the commands; its [setup and hooks section](../../CONTRIBUTING.md#development-setup-and-git-hooks)
explains hook installation and the autoupdate warning. Hooks can be bypassed
locally. The image workflow's `source` job runs
`env -u SKIP pre-commit run --all-files` alongside native builds. This clears
inherited skips and applies each file hook's filters to all tracked files. Even
for a docs-only diff, `source-tests` sees paths outside `docs/` and calls
`make test_source` once. A clean runner downloads the pinned hook environments
on first use. The source suite itself stays offline.

The disposable hook test adds a local file check on an unchanged tracked
file, supplies `SKIP` for both hooks and verifies that either can fail the
run. Its small Makefile prevents recursive source runs.

The [source checks](../../tests/test-validation-hooks-support.bats) call the
[validator](../../scripts/validate-commit-message.sh) directly and check
trailer configuration isolation. The hook integration suite runs the same
messages through the installed `commit-msg` hook and
[push driver](../../scripts/ci/validate-push.sh). It checks byte preservation,
unchanged HEAD on rejection, merge parents, bypassed bad commits, follow-up
ranges and history failures. All-files runs exclude `commit-message`.

The suite also exposes a file failure and an invalid middle SHA together
and checks aggregate failure despite successful trusted builds. The
[native CI suite](../../tests/test-native-ci-support.bats) mutates the
[workflow contract](../../tests/test_helper/native-workflow.jq) inputs to
check checkout depth, event bindings, step order, cancellation, checkout
and push guards, and release dependencies. These are offline checks.

The [preview suite](../../tests/integration/test-version-preview.bats) needs
locally provisioned `svu` 3.4.4. See the [offline example](../../CONTRIBUTING.md#image-version-preview).
Disposable histories exercise real increments, merge ancestry, incomplete
inventories, recovery and replay. The suite compares repository and home
snapshots and checks for prohibited commands. The release integration suite uses
local Git repositories, simulated GitHub and registry responses, and
fixture credentials. It needs no live GitHub token.

## Image and complete remote checks

In the built base image, [the image runner](../../tests/run-image-tests.sh)
runs every `tests/runtime/*.bats` file without host Python dependency setup.
Add new runtime suites directly to that directory. The source suite runs separately.

`tests/runtime/test-base-runtime.bats` checks the installed `gh` package
status and version against `GH_VERSION` with `dpkg-query`. It runs `check-installed`
against the pinned asdf core and tagged helper trees without consulting the
cache. It separately checks the version of the runner under `BATS_ROOT`.
An offline native CI test changes `BATS_VERSION` in a disposable Dockerfile
and checks that Docker receives the matching `ASDF_BATS_VERSION`.
It runs the shared startup gate, Git, jq, system pip, pip in a fresh venv,
pipx and cz offline. It compares the installed REUSE package version with
`REUSE_VERSION` and runs `reuse --version`. It exercises `file`, verifies the default asdf versions of
svu, Updatecli and yq, and runs a basic YAML query. The Runner.Server case loads the
same Bash/jq package gate used by the offline fixtures and applies it to the
installed manifest, runtime files, and `PATH` apphost. BATS then builds the Go
probe offline and runs the exact apphost on an ephemeral loopback port.
Readiness requires a valid HTTP 200 connection-data response; shutdown
requires normal exit zero after requested SIGTERM. Failure of either check
fails the case and the image test runner.

The [OpenSSH suite](../../tests/runtime/test-ssh-pqc.bats) checks for exact
matches in the client's algorithm lists: `mlkem768x25519-sha256` in `ssh -Q kex`
and `ssh-mldsa44-ed25519` in `ssh -Q key`. Its `setup()` skips both tests
pending [RM-027](roadmap.md#rm-027). Remove the skip when validating the upgrade.

Make retains base metadata/BATS/gh smoke checks,
v1 `opencode --version`, and the v2 pin/runtime verifier.

The full validation target first runs all file checks with inherited
`SKIP` cleared, then invokes both derived multi-platform Make targets in one graph.
Their common base prerequisite runs once. Source/lint failure prevents any
image build, including under parallel Make. The offline full-validation suite
checks both modes in a disposable checkout. It verifies the shared base's
builds and runtime calls, each variant's build and verification order, image
references despite inherited Make settings, and where work stops on failure.

The multi-platform targets export separate AMD64 and ARM64 OCI layouts.
Both children consume the matching checkout Base. Make verifies ancestry
and loads the native manifests for runtime checks.
See the [contributor build guide](../../CONTRIBUTING.md#image-builds-and-full-validation)
for commands.

`/update-devcontainer` calls the remote driver, which refreshes pre-commit hook
pins before image pins, stages the three Dockerfiles and `.pre-commit-config.yaml`,
inspects staged and unstaged changes, explicitly refreshes setup, and runs full
validation even for unchanged pins. The remote-update BATS suite records exact
Make and Git arguments and working directories, verifying that each failed stage
stops later work. Its recorded `test_all` call establishes invocation only.
CI requires file checks, push message validation on pushes, and both
architectures before tagging. The
Native CI source suite parses the workflow and composite once and validates
mutations in private JSON files. The integration suite checks the image graph,
cache choices, staging and readback offline. Registry
fixtures isolate object and tag visibility per package. The publication
smoke test uses a disposable Git remote and both native record files. Hosted runner
timings, queue behavior and GHCR publication need separate evidence.

## Source suite acceptance

**Owner measurements, reported 2026-12-27.** Five consecutive
`make test_source` runs in the owner’s normal development environment took
53.630, 53.177, 54.330, 54.369 and 54.371 seconds, in order. The median was
**54.330 seconds**. All five runs finished under 60 seconds. The owner
accepted Phase 3 and [retained the single source gate](roadmap.md#source-suite-rationalization).

**Agent verification, 2026-12-26.** The separate Phase 3 runs at `cd98fde`
had medians of 136.164 seconds in the mounted workspace and 75.654 seconds
in the isolated worktree. All 160 cases passed in the mounted series.
After a documentation correction, all four pre-commit checks passed on
local `main` at `d408c75`, including the full source suite.

During one earlier focused timing profile under high load, Runner.Server
fixtures missed startup and shutdown deadlines. The persistent-retry check
passed. Subsequent checks passed with unchanged time limits.

## Native CI verification — 2026-12-20

At `673bb51`, a fresh local ARM64 container from `localhost/rm-005-base:verify`
completed post-start setup with no global yq. With external networking
disconnected, all 52 unit tests and 138 BATS cases passed. Removing the host
parser caused the offline check to reject it. Restarting online repaired it;
a second offline startup and source run passed. The older local December 9
OpenCode image lacked Updatecli and failed 52 existing native updater cases.

The separate `gh` 2.108.0 update on main passed the previous multi-architecture
build in [run 50573287703](https://github.com/cwimmer/devcontainer/actions/runs/50573287703).
That run predates native CI.

The native workflow subsequently passed on `main` at `6666e0e`
([run 50584381463](https://github.com/cwimmer/devcontainer/actions/runs/50584381463))
and `06f4517` ([run 50639520551](https://github.com/cwimmer/devcontainer/actions/runs/50639520551)).
Both runs passed source validation, the trusted AMD64 and ARM64 jobs, the
aggregate `build` check, and the `Promote verified indexes` release step.
These results do not establish which tags changed or the current GHCR contents.

Fork isolation, hosted queue overlap, partial release retry, and same-SHA
cold/warm timings remain unverified. Compare dispatch modes using native
build times. Dispatches no longer stage or publish. Use separately authorized
pushes for publication timing.

## RM-020 verification — 2026-12-29

[Run 96](https://github.com/cwimmer/devcontainer/actions/runs/52514324080)
passed on the first attempt for the push of `bc17db7` to `main`.
`Run all pre-commit checks` ran from 11:50:14 to 11:52:15 UTC, entirely
within both trusted native image steps (AMD64 11:49:57–11:53:08 and ARM64
11:49:56–11:53:53). The read-only `native` matrix was skipped as expected.
The aggregate `build` and `release` jobs passed, including `Promote verified indexes`.

Independent GHCR reads found Linux AMD64 and ARM64 descriptors, revision
`bc17db7a2b6750ba7560abe6a0ad97a2ad67cc47` and run ID `52514324080` on
all three indexes. Each downloaded index matched its registry digest.

| `ghcr.io/cwimmer/devcontainer` tag | Index digest observed 2026-12-29 |
| --- | --- |
| `latest` | `sha256:87d18136a23dde226e3c2ec2135d46351e5f6742238f620caebd33d7ae33c7ea` |
| `opencode` | `sha256:e326e307d5a5bb3ae0afc57cd7b974f21bad46eba2bfdd585a727d346961002e` |
| `opencode2` | `sha256:24a6fdccbe4822074e1583d8d40cb1aa3d1185e1a7176519b93d990554de2549` |

## RM-021 local verification — 2026-12-29

At `bb533282d9320aff140ac3db47970dea4df11cc2` with only the two author
guides and six wiki pages under edit, the hook, startup and native CI suites
passed 68/68 via `bash tests/run-bats.sh`. `make test_source` passed 182/182.
`env -u SKIP pre-commit run --all-files` passed all four file checks without
running `commit-message` or changing files. The validator accepted all five
[message examples](../../CONTRIBUTING.md#commit-messages).

After the owner approved the simplified Git-based validator at `a4e20d8`,
local `main` merged it at `3601a81d23612b4b3c082a9b810dc8569e3df511`.
`env -u SKIP pre-commit run --all-files --verbose` passed all 181 source
tests, yamllint, ShellCheck and actionlint on that merge. The push driver
accepted the commits introduced since the merge's first parent, `9214693`.
Checking from GitHub `main` at `bc17db7` also included that parent and
rejected only `92146934bff37d2bccc9c62cc0b30b43378b0b52` for a missing
`Release-Bump`. Its history is unchanged.

[Run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630)
on default `main` at `294e1b9301b0653b51aa98806fb679b964749ab8` includes
that merge. Checkout, file checks and both trusted architectures passed.
Message validation failed, so `source` and `build` failed and `release`
skipped. The untrusted `native` job skipped as expected. Local preflight
identifies `9214693`; the hosted step results alone establish rejection.
Simultaneous file and message failures remain fixture evidence.

## RM-022 local verification — 2026-12-29

Detached implementation `690a38127b73a55bce806057892f1ca6f7dbf318`
passed push preflight from the advertised `main` at `294e1b9`.
The contributor example was absent before this documentation change.
In a disposable full checkout, an independently queried empty inventory
yielded `preview` and `v1.0.0`; removing `tags` produced `refused` with
`invalid_inventory` (exit 2). Refs were unchanged.

Earlier local task reports recorded failing tests before implementation:
the validator rejected `--print-bump`, suite selection missed the new
file, active histories refused increments, predecessor and retry cases
failed, and the workflow lacked the adapter. Regression tests also caught
lost output for 4,096 invalid IDs and missing coverage evidence for a
previously invalid push.

With `ASDF_SVU_VERSION=3.4.4`, `bash tests/run-bats.sh` passed 103/103
across validation hooks, version preview, native CI and source runner.
The first focused run recorded three mock parser installs instead of two;
the unchanged rerun passed. `make test_source` passed 222/222 including
the new suite. Neither passing run skipped tests. An all-files run detected
concurrent documentation edits; with edits paused, `env -u SKIP pre-commit
run --all-files` passed source tests, yamllint, ShellCheck and actionlint.

Final review reproduced a double-counting risk when a tagged main push
was reachable through a merge's second parent but omitted from the supplied
main history. `98659b26d571e4fd4b2f1bc56d292a10cf7c6867` rejects that
contradiction. All 37 preview tests and all four file checks passed.
After fast-forwarding local `main` to that commit, `make test_source`
passed 223/223 without skips. The parser fixture failure did not recur.

## RM-022 hosted verification — 2026-12-30

**Hosted run.** The GitHub API confirmed that [main push
52720218539](https://github.com/cwimmer/devcontainer/actions/runs/52720218539)
at `b9035c1696406fe87cc30bf4147c0ded15e1bcd3` passed mandatory checks,
preview, trusted AMD64 and ARM64, aggregate and release.

**Owner-provided summary.** The rendered conditional preview reported
`preview`, prior none, winner `minor` at
`3010fcbaaaf54eab450616e6a7ed47ea3cb8d50d`, proposal `v1.0.0`, and no
refusal or pending endpoint. Git corroborated the winner's declaration and
ancestry; the public Git tag inventory was empty. The advisory step's
conclusion alone cannot establish the proposal.

**Independent registry readback.** Anonymous GHCR reads of the existing
`ghcr.io/cwimmer/devcontainer` indexes found Linux AMD64 and ARM64, revision
`b9035c1696406fe87cc30bf4147c0ded15e1bcd3`, and run ID `52720218539` on
all three. The [prerequisite record](../superpowers/specs/2026-12-30-rm-023-image-repositories-design.md#prerequisite-evidence)
records the SHA-256 of the response bytes:

| Existing tag | Index digest |
| --- | --- |
| `latest` | `sha256:fb1bdc7f3464f6d9523dae85f79006ab162e8f4a418d9ee87896251734e1c42b` |
| `opencode` | `sha256:ca6efbd50781195246ba8e01c79ab0ec0fd5d468afbdd7c87f3d89b30e0a3135` |
| `opencode2` | `sha256:3fc0303594f7db226a011dc7b4e6e392ace9ed0654b0c52cbe680904ce6d6311` |

## RM-023 local verification — 2026-12-30

RM-023 checkout: `fd5f434` with guide and wiki edits. Tests use
`ASDF_SVU_VERSION=3.4.4`.

| Source check | Result |
| --- | --- |
| Focused OpenCode, full validation, native CI, devcontainer, version preview and source-runner BATS suites | 125 passed, 0 skipped |
| `make test_source` | 243 passed, 0 skipped |

The Docker host is Linux `aarch64` (native `linux/arm64`) with Buildx
0.39.1 and Docker Engine 29.10.2-3. The Make builder advertises both
`linux/amd64` and `linux/arm64`. Both `make test_all` and `make -j3 test_all`
exited 0: each passed all four file hooks, built Base and both OpenCode
editions for both platforms, and loaded and checked the ARM64 images. In
each run, Base BATS passed 11 checks and skipped the two known
[RM-027](roadmap.md#rm-027) OpenSSH cases. OpenCode v1 reported `1.19.6`;
the v2 verifier passed at `2.6.7`. The AMD64 builds were not runtime-tested
on this ARM64 host. Make's child builds used the published Base; the CI
parent override is covered by source fixtures and still awaits hosted
verification.

Hosted execution, publisher and independent registry readback, and normal
consumer pull/runtime checks have their own [rollout gates](roadmap.md#rm-023).
RM-022's existing-package evidence applies to its predecessor run.

## RM-024 local verification

At `c6cc3d6c02e249fd57368e92a1dafdd78775390a`, plain `make test_source`
passed all 187 checks with no skips or parallelism overrides. This run
covered version calculation, workflow permissions, queueing and publication
guards. It excluded the separate integration suite, including the smoke
test for 14 registry tags and the final Git tag in disposable fixtures.

The earlier interruption and recovery cases are no longer in the release
suite. After the fixture ordering fix at `a2f6f98`, `make test_source`
again passed all 187 checks. The hosted push ran integration separately.

## RM-024 hosted verification

On 2027-01-01 [run 53152857733](https://github.com/cwimmer/devcontainer/actions/runs/53152857733)
passed source, offline integration, trusted AMD64 and ARM64 builds, aggregate
and release. The annotated `v1.0.1` tag object `1b5280a882de0b55924e1d92ebdb4d24c69317b8`
points to `5e5f432f2042fe380d9d61caef0a8a94619188d3`. The `v1.0.0` object
remained unchanged.

Anonymous GHCR reads of `v1.0.1`, `v1.0`, `v1` and `latest` in all three
packages, plus both legacy aliases, matched the Git annotation. Each index
reported the same commit and run, with Linux AMD64 and ARM64 manifests.

| Package under `ghcr.io/cwimmer/` | Legacy alias | `v1.0.1` index SHA-256 |
| --- | --- | --- |
| `devcontainer` | — | `120eb147b74c401455463b35e4615ea013b9df6a69038c24ae42ce454894f607` |
| `devcontainer-opencode1` | `devcontainer:opencode` | `bbd65e1a3abb7b8add62e8b64f4aba7a54fdee454a5beda55bc5e0b08b62d5e4` |
| `devcontainer-opencode2` | `devcontainer:opencode2` | `64650d906ccf3079eae30fa86b70d76c8362ff40f9c00ae449501fc404733b50` |

### Automatic patch increment

The documentation-only [run 53154490204](https://github.com/cwimmer/devcontainer/actions/runs/53154490204)
passed the same checks and published `v1.0.2`. Annotated tag object
`ee455abe7e5a3f3506f57e6577bfd9d6007d8e01` points to
`3e854fbe8c196a1ec40b808b57ac902093be289a`. Anonymous reads confirmed
the new revision, run and both Linux platforms on all 14 release references.
All three `v1.0.1` indexes still matched the table above.

| Package | `v1.0.2` index SHA-256 |
| --- | --- |
| `devcontainer` | `4da064bb64fb015f537a38ef158a6353a995de265bdd3a1bb64f40d332c451c8` |
| `devcontainer-opencode1` | `9dd946cc246eefa914cc9544df0d0b4f9ee41c4fdc130b5b9cec5fd24b21be1f` |
| `devcontainer-opencode2` | `47a7aec44b970030d2b8cfa48e4b879404d432e100adc6b050e4b5357d1441cd` |

### Earlier attempts and pre-release snapshot

[Push `3d5a686`](https://github.com/cwimmer/devcontainer/actions/runs/53149620127)
passed source and staged both architectures. Both jobs failed preparing
native records; readiness and publication were skipped. The simplified
workflow uploads the records directly and passed all 187 local source checks.

The `v1.0.1` activation change passed all 187 checks in `make test_source`.
The following hosted evidence predates that change.

On 2027-01-01, remote `main` and the peeled annotated Git tag
[`v1.0.0`](https://github.com/cwimmer/devcontainer/releases/tag/v1.0.0)
both resolved to `a2f6f9892d18af8447c94c0803226c21dfde823a`. The tag object
`f12b459514c8fb2cfd7832a652f749465effff8b` contains the message `v1.0.0`
without a publisher run ID or image digests.

| Actions event | Observed result |
| --- | --- |
| [Push at `e52e8a4`](https://github.com/cwimmer/devcontainer/actions/runs/53057177793) | Integration case 42 read `inventory.json` before creation. Publication skipped. |
| Push at `a2f6f98`, [attempt 1](https://github.com/cwimmer/devcontainer/actions/runs/53058354838/attempts/1) and [attempt 2](https://github.com/cwimmer/devcontainer/actions/runs/53058354838/attempts/2) | Source, both trusted native jobs and aggregate build passed. `Check publication readiness` failed; `release` skipped both times. |
| [Manual dispatch at `a2f6f98`](https://github.com/cwimmer/devcontainer/actions/runs/53063429277) | Source, AMD64, ARM64 and aggregate build passed. Trusted staging, readiness and release skipped as designed. |

Anonymous GHCR tag listings showed no `v1.0.0` or series tags on any
package. The SHA-256 hashes of the five index responses matched RM-023:

| Primary under `ghcr.io/cwimmer/` | Identical legacy reference | Index SHA-256 |
| --- | --- | --- |
| `devcontainer:latest` | — | `d96996c2b2f85f019632e0957a5d120fd1f71204f7befe6864cb4d17220577c6` |
| `devcontainer-opencode1:latest` | `devcontainer:opencode` | `bc505bcd507140a942fe2b9aa9152cc1666bda08f794938dc744520e1fe33fc3` |
| `devcontainer-opencode2:latest` | `devcontainer:opencode2` | `546c36e2563e8ee94683444442a0cbbfb798d1a3b37ab842c6880b3253ec2bd0` |

These earlier observations establish the Git milestone and historical pull paths.

## RM-025 local rehearsal

2027-01-01, branch `rm-025-v1-maintenance`. `make test_source` passed
54 tests in both the normal checkout and a disposable copy with the v1
push filter. The focused workflow suite passed 16; the release, native CI,
OpenCode and full-validation suites passed 48 after review. The disposable Git and ORAS
fixtures exercised the publisher at `fc1eb5a`. The main push filter stays
`[main]`; the rehearsed copy accepts `[v1]`. The first `v2.0.0` major
and subsequent main releases wrote 14 tags each. With main at `v2.1.1`,
the v1 push wrote three new exact tags first, then six aliases. The recorder
checked attempted and successful tag writes including order and duplicates.

Index SHA-256 values from one run (prefixes; generated commits vary):

| Package | `v1.8.3`, `v1.8`, `v1` before | New `v1.8.4`, `v1.8`, `v1` after | `v2.1.1`, `v2.1`, `v2`, `latest` both |
| --- | --- | --- | --- |
| Base | `e15e3030bd2e8003` | `f58e786efa1e7491` | `43fbef804c8f6f31` |
| OpenCode 1 | `8a42ec1f889e189d` | `6add16e22708420a` | `438aed8ba2534f7b` |
| OpenCode 2 | `f3f6d395dbc75de6` | `f83d3b0972fa8beb` | `282fbcbaec2a3b78` |

Full checksum comparisons preserved earlier exacts, seeded `v1.7` and
both legacy aliases. Annotated Git tags peeled to the fixes. A lost reply
after the first `v1.8.5` exact write left main free to publish `v2.1.2`.
A conflicting retry stopped; the original records completed the eight
remaining writes. The tests simulate interleaving, reuse staged fixture
graphs and check workflow conditions locally. They cannot establish hosted
queue timing, `[skip ci]` handling, real U26 contents or GHCR publication.

The first real Buildx check rejected `--load` with a provenance index.
The revised [builder](../../scripts/local-image.sh) uses the existing
verified manifest loader. With disposable scratch recipes on BuildKit
0.30.0, both child records matched the AMD64 Base `dc3599e7846ae248` and
ARM64 Base `ee15761085bfdcbf` respectively, including provenance, layers
and diff IDs. Only local output tags were redirected for this check.
The loader removed all three temporary import names after tagging.

**Full local checks:** `make test_integration` passed all 180 tests with
the installed `svu` binary on PATH. `make test_opencode test_opencode2`
completed the six real U24 builds. A separate `identity.sh ancestry`
check against the exported records confirmed both children used each
platform's Base manifest:

| Platform | Checkout Base SHA-256 used by both children |
| --- | --- |
| linux/amd64 | `5ceada0c5d175c786ca3f8fd8784acfcc36736444bc093c1d77d7d438347996e` |
| linux/arm64 | `2696a9bc7a5497f79246d9fbfde72e7983393ffded93e8a45ae374063dfa7e69` |

Runtime checks ran on ARM64 only. Base had 11 passes and the two existing
OpenSSH skips; both OpenCode checks passed. The full run began before the
temporary-tag cleanup fix at `d5cca5e`; the focused Buildx check exercised
that fix separately. The layouts under `.local-images/` are local and ignored.

## RM-025 hosted verification

On 2027-01-01, [run 53179165723](https://github.com/cwimmer/devcontainer/actions/runs/53179165723)
succeeded on the first attempt. Source checks, offline integration tests,
trusted AMD64 and ARM64 builds, aggregate and release jobs passed.
Remote default `main` and annotated `v1.1.0` (tag object
`0c101d9a55c871209cfbf744777453e4a37b6320`) resolved to
`57336647a362f185cba4f8376adaaf40ecccb084`. The tagged Dockerfile uses
Ubuntu 24.04 and the workflow and scripts include the v1 patch path.

Independent anonymous GHCR reads matched the tag annotation:

| Package | `v1.1.0` index SHA-256 |
| --- | --- |
| `devcontainer` | `bbb596d46829070554de308227da0bc8a73acff91855ef33679ecd17e892341e` |
| `devcontainer-opencode1` | `cf1f915f4cf72a5033e28b54aa20caa5f002e06c016a8d33a662413572ee3639` |
| `devcontainer-opencode2` | `7f20326bcc72839399ab2a700fd57f280f435da85ffe955cbb8edcca188eaef5` |

For each package `v1.1`, `v1` and `latest` matched its new index; `v1.0`
and `v1.0.2` retained the prior release digest. Base's `:opencode` and
`:opencode2` matched their respective children. All 20 reads showed the
expected revision and both Linux platforms. This was a main release.
The retained branch and its one-time setup belong to RM-026.

## RM-026 preflight — 2027-01-01

Remote `main`, the annotated `v1.1.0` tag and the successful RM-025 run
still agree at `5733664`. The tagged U24 workflow and maintenance guard
are present. No remote `v1` branch or higher release was listed.
Anonymous GHCR reads of 23 indexes matched the RM-024 and RM-025 hashes
above: per package `v1.0.1`, `v1.0.2`, `v1.0` (= `v1.0.2`), `v1.1.0`,
`v1.1`, `v1` and `latest` (last three = `v1.1.0`), plus both legacy tags
at their respective final child digests. The manual Git tag `v1.0.0`
had no corresponding image tag in these listings.

### Consumer inventory

Checked the default branches of 45 other public repositories under
[cwimmer](https://github.com/cwimmer?tab=repositories) for `.devcontainer.json`,
`.devcontainer/devcontainer.json` and root or `.devcontainer` Dockerfiles.
These references were in `.devcontainer/devcontainer.json` on `main`.
All images use `ghcr.io/cwimmer/`.

| Repository | Observed | Cutover |
| --- | --- | --- |
| `2020-corner-shelf-support` | `devcontainer-opencode2:v1` | Already selects U24 |
| `image-alpine` | `devcontainer:opencode` | Freeze on U24; propose `devcontainer-opencode1:v1` |
| `opencode-repo-wiki-superpowers` | `devcontainer:opencode2` | Freeze on U24; propose `devcontainer-opencode2:v1` |
| `CAD-template`, `project-cart`, `sheet-goods-cart`, `sv08-filament-runout-sensor-bracket` | `devcontainer:latest` | Will follow U26; intent unconfirmed. Propose `devcontainer:v1` if staying on U24 |

No downstream edits applied or rebuilds verified. The owner set aside
further consumer work on 2027-01-01. The contributor checkout targets U26
on main.

### RM-026 local verification

On 2027-01-01 the U26 index at `ubuntu.azurecr.io/ubuntu:26.04_stable`
was `sha256:7087815535cf58d44cf9cfd89b7d24d51ed4b0e267216bae24cccef765598e96`.
ARM64 and emulated AMD64 apt checks found `libicu78` and rejected `libicu74`.
The U24 ARM64 Base contained an x86-64 doctl binary despite a successful
version check. The U26 ARM64 Base passed the native ELF and version checks
for doctl 2.20.0 and installed `gh` 2.108.0. Ubuntu 26.04 links `/usr/bin/ls`
to the coreutils executable; `7c8c27d` follows that link for the ELF test.
The ARM64 Base passed 13 runtime checks including Runner.Server, Python,
pipx, BATS helpers, Updatecli and yq. The two RM-027 tests remained skipped.

The main candidate passed 54 source and 180 offline integration tests.
The release fixture rejected the old two extra legacy writes before the
change and passed the 12-reference transition, nine-reference maintenance
and frozen-alias recovery checks afterward. The active preview proposed
`v2.0.0`. Local `v1` setup `c5697ab` starts at `5733664`, leaves the U24
Base unchanged and passed 54 source and 42 focused integration checks.

`scripts/ci/native.sh arm64 … fresh-local` built the `a78dc7e` recipes.
Only the Dockerfile frontend and U26 upstream image were cached. The
`7c8c27d` test correction ran against this Base. All three containers
reported Ubuntu 26.04. Both children passed the provenance, layer and
diff-ID checks against the same ARM64 Base. NodeSource supplied
`v27.0.0-alpha.0.6.0` for the existing Node 27 selection alongside
OpenCode 1.19.6. Standalone OpenCode 2.6.7 ran without Node.

| Local ARM64 image | Platform manifest SHA-256 |
| --- | --- |
| Base | `bd3816493f58724f16d59efe021bfd3d9d8640d4b5bf22a700e8943de9b304ec` |
| OpenCode 1 | `b69667e8d0e282f5fa73975bd16bc3e73ef8e817ff96663552788f1ef46439a0` |
| OpenCode 2 | `8834fb560339c775b25580a145e591d5b761ea4cab01eb2b8665eea46c9b3bae` |

`make test_all` passed pre-commit and all 180 integration tests, then
stopped in the emulated AMD64 build at Trivy extraction. A standalone
U26 GNU tar test with a nested path also returned `Function not implemented`
under Rosetta and passed on native ARM64. The owner selected native GitHub
Actions for AMD64 validation. No emulation workaround was added.

`make test_native_opencode test_native_opencode2` passed on ARM64 at
`7c8c27d`. In a disposable checkout, the temporary `:v2` tag matched the
verified Base loader ID. Dev Containers used the matching OCI manifest
override without `--pull`, and the resulting image retained the Base layer
prefix. Both starts completed `make install-dev-tools` and Docker reported
server `29.10.2-4`. The configuration tests correctly rejected staging the
temporary build options. Restoring the tracked configuration for the hook
check gave 54 passing source tests; both Git hooks ran successfully.
Recreating with the rehearsal options preserved the named-volume sentinel.
The temporary local tag was removed and its absence verified.

## RM-026 hosted verification — 2027-01-01

The authorized setup push created `v1` at `c5697ab` directly from
`v1.1.0`. GitHub reported zero runs for that SHA. Remote main, all release
tags and all 23 GHCR references matched the pre-push snapshot.

The single main push from `5733664` to `6b8e605ec431c6a9a5bea578ba69770edc98acdf`
passed [run 53206472762](https://github.com/cwimmer/devcontainer/actions/runs/53206472762)
in 24:23. Source (4:48), trusted AMD64 (17:09) and ARM64 (18:04) ran in
parallel. Aggregate and publication (6:04) passed. Both **Validate pushed
commit messages** and **Publish images and tag the commit** succeeded,
complementing [RM-021's rejected push](#rm-021-local-verification--2026-12-29).
[REUSE](https://github.com/cwimmer/devcontainer/actions/runs/53206472860) also passed.

### Independent Git and registry verification

Annotated `v2.0.0` object `0d81b170a92c7f976182e40071864b421832d477`
peeled to the pushed main SHA. Anonymous GHCR reads of `v2.0.0`, `v2.0`,
`v2` and `latest` were byte-identical within each package and matched
the annotation, revision and run ID.

| Package | Published index SHA-256 |
| --- | --- |
| `devcontainer` | `3043b9b431fcf9b9d9c79ba2e97933fa8d91af3c648695ff859ee917ce267ee9` |
| `devcontainer-opencode1` | `8b691ba63d6555314705bd5bc35618e14ed92e48a3820aae06ac3bbdb1805138` |
| `devcontainer-opencode2` | `bb7496739533e5160826c0e16974ebdee5e1b5a11323ea7669fe8eac0fa05c86` |

Fetched and hashed all six Linux platform manifests, configs, attestation
manifests and provenance statements. Verified platform, edition and subjects.
All four child records passed `scripts/ci/identity.sh ancestry` against
their matching Base manifest, ordered layer digests and diff IDs. The
18 v1 image references and two legacy aliases retained their previous
digests. No emergency patch or prior Git tag change occurred.

An unmodified checkout of `v2.0.0` rebuilt the contributor container
without build cache on ARM64. The published Base diff IDs matched its
layer prefix. Startup completed with Ubuntu 26.04, OpenCode 2.6.7, Docker
server `29.10.2-4` and both installed Git hooks. Disposable resources were removed.

## Source map
- [Run 53206472762](https://github.com/cwimmer/devcontainer/actions/runs/53206472762) — native U26 verification and release.
- [Release tag](https://github.com/cwimmer/devcontainer/releases/tag/v2.0.0) — annotated SHA and index digests.
- [Public repository inventory](https://api.github.com/users/cwimmer/repos?per_page=100) — default branches checked for RM-026.
- [Run 53179165723](https://github.com/cwimmer/devcontainer/actions/runs/53179165723) — `v1.1.0` hosted jobs
- Git remote refs, `v1.1.0` annotation and anonymous GHCR manifest reads on 2027-01-01 — RM-025 release verification
- `scripts/local-image.sh` — local build and ancestry checks
- [Automatic patch](https://github.com/cwimmer/devcontainer/actions/runs/53154490204) — `v1.0.2` annotation, alias changes and unchanged `v1.0.1` digests
- [First image release](https://github.com/cwimmer/devcontainer/actions/runs/53152857733) — successful jobs, annotated Git tag and anonymous GHCR readback
- [Push history](https://github.com/cwimmer/devcontainer/actions/runs/53058354838) — job and step conclusions for both attempts
- [Manual run](https://github.com/cwimmer/devcontainer/actions/runs/53063429277) — read-only validation at the tagged commit
- Owner-supplied log for [job 164293163053](https://github.com/cwimmer/devcontainer/actions/runs/53057177793/job/164293163053) — integration failure
- Git remote refs and anonymous GHCR tag lists and index responses on 2027-01-01 — registry snapshot above
- [Run 52613582630](https://github.com/cwimmer/devcontainer/actions/runs/52613582630) — RM-021 push job and step outcomes
- [Run 52720218539](https://github.com/cwimmer/devcontainer/actions/runs/52720218539) — RM-022 hosted job outcomes at `b9035c1`
- `docs/superpowers/specs/2026-12-30-rm-023-image-repositories-design.md` — predecessor API, owner-summary and anonymous index evidence, and RM-023 acceptance gates
- Local RM-022 task reports 1–5, 2026-12-29 — failure-first observations
- `scripts/ci/push-range.sh` — shared validation
- `scripts/ci/version-preview.sh` — offline command
- `scripts/ci/release-history.sh` — inventory and baseline
- `tests/integration/test-release.bats` — offline release and recovery rehearsal
- `tests/integration/test-version-preview.bats` — version, retry and write checks
- `tests/test_helper/version-preview.bash` — disposable histories and command guards
- `docs/wiki/roadmap.md` — source suite closeout, single-gate decision and RM-027 acceptance criteria
- Owner’s 2026-12-27 acceptance report and agent’s 2026-12-26 Phase 3 logs — separate local measurements
- `CONTRIBUTING.md` — setup, commands, dependency and evidence boundaries
- `Makefile` — post-start setup, hook installation, source/full and native/multi-platform image targets
- `.pre-commit-config.yaml` — file and message stages
- `scripts/validate-commit-message.sh` — shared policy and diagnostics
- `scripts/ci/validate-push.sh` — push history checks
- `tests/test_helper/commit-hooks.bash` — offline hook extraction, isolated environment and shared message cases
- `tests/run-source-tests.sh` — source and integration selection, offline BATS cache check and external guards
- `tests/run-bats.sh` — focused source wrapper
- `tests/run-image-tests.sh` — image-only BATS runner
- `tests/runtime/test-base-runtime.bats` — installed tools, selected runner and downstream CLI checks
- `tests/runtime/test-ssh-pqc.bats` — OpenSSH algorithm checks and skip condition
- `tests/test-runner-server-support.bats` — offline package checks
- `tests/integration/test-runner-server.bats` — Go probe scenarios
- `tests/test_helper/runner-server-package.bash` — shared Runner.Server package gate
- `tests/test_helper/runner-server-go.bash` — offline build and Go test setup for BATS
- `tests/test_helper/runner-server-http.go` — strict bounded connection-data response check
- `tests/test_helper/runner-server-http_test.go` — offline HTTP wire and deadline checks
- `tests/test_helper/runner-server-probe.go` — apphost startup, readiness retries, and shutdown
- `tests/test_helper/runner-server-probe_test.go` — offline process and retry scenarios
- `scripts/image-prerequisites.sh` — shared startup and runtime gate
- `scripts/pre-commit-version.sh` — exact version shared with host CI
- `scripts/ci/workflow-parser.sh` — parser setup and offline check
- `.devcontainer/devcontainer.json` — startup lifecycle and image pull
- `tests/integration/test-container-startup.bats` — startup failure, checkout isolation, and hook preservation scenarios
- `tests/test_helper/common.bash` — portable helper resolution
- `tests/test_helper/deny-external.sh` — fail-closed external command guard
- `scripts/bats-tools.sh` — standalone BATS setup and offline verification
- `tests/test-bats-support.bats` — independent focused runner selection
- `tests/integration/test-bats.bats` — BATS provisioning and cache repair
- `tests/test_helper/bats-tools.bash` — isolated local Git, installed tool and nested BATS fixtures
- `tests/test-opencode-support.bats` — Dockerfile declarations
- `tests/integration/test-opencode.bats` — ordered image and verifier traces
- `tests/integration/test-updatecli.bats` — native Updatecli and Make routing
- `tests/integration/test-full-validation.bats` — offline serial and parallel Make graph, source gate, image identity, and failure propagation
- `tests/test_helper/image-build.bash` — Docker fixture and UTF-8 JSONL argument-array comparison
- `tests/test_helper/image-docker.bash` — strict Bash Docker recorder for OpenCode and full-validation scenarios
- `tests/test_helper/github-latest-updatecli.bash` — GitHub and PyPI JSON fixtures and Updatecli argument recorder
- `updatecli.d/pre-commit.yaml` — offline preview, apply, repeat and invalid PyPI release checks
- `updatecli.d/reuse.yaml` — REUSE pin update and invalid PyPI release checks
- `tests/test_helper/aggregate-updatecli.bash` — sequential aggregate fixtures and retained-edit assertions
- `updatecli.d/yq.yaml` — manifest exercised with local release fixtures for v4 selection and pin-only updates
- `updatecli.d/svu.yaml` — svu release fixture and pin-only update coverage
- `tests/test-devcontainer-support.bats` — standalone configuration and lock scenarios
- `tests/test_helper/devcontainer-contract.jq` — configuration and lock expectations
- `tests/test-source-runner-support.bats` — offline source selection, failure, Make and external guard scenarios
- `tests/test_helper/source-runner.bash` — disposable runner checkout and recording shell stubs
- `tests/test-validation-hooks-support.bats` — direct commit-message validation
- `tests/integration/test-validation-hooks.bats` — installed hooks, Make arguments and push histories
- `tests/test-native-ci-support.bats` — workflow, tooling and edition checks
- `tests/integration/test-native-ci.bats` — native build, identity and registry simulations
- `tests/test_helper/native-workflow.jq` — source and publication gates
- `tests/test_helper/native-ci.bash` — OCI and workflow fixtures
- `tests/test_helper/native-docker.bash` — offline native command recorder
- `tests/test_helper/native-oras.bash` — offline per-package registry fixture
- `scripts/update-devcontainer.sh` — remote update-and-validation driver
- `tests/integration/test-remote-update.bats` — offline remote sequence and failure propagation
- `scripts/verify-opencode2.sh` — actual v2 pin/runtime verification
- `.github/workflows/image-build.yaml` — file and push checks, image tests and publication
- `scripts/ci/aggregate.sh` — required source and selected matrix results
- `.github/workflows/reuse.yaml` — separate compliance check
- `scripts/ci/native.sh` — BATS selection for base image verification
- `scripts/ci/editions.sh` — edition and destination mapping
- `scripts/ci/registry.sh` — per-package digest and readback validation
- `scripts/ci/release.sh` — ordered promotion and registry readback
- [Run 50573287703](https://github.com/cwimmer/devcontainer/actions/runs/50573287703) — previous workflow at `08b1231`
- [Run 50584381463](https://github.com/cwimmer/devcontainer/actions/runs/50584381463) — native CI job and release results at `6666e0e`
- [Run 50639520551](https://github.com/cwimmer/devcontainer/actions/runs/50639520551) — native CI job and release results at `06f4517`
- [Run 52514324080](https://github.com/cwimmer/devcontainer/actions/runs/52514324080) — job results and step timings at `bc17db7`
- [GHCR manifests](https://ghcr.io/v2/cwimmer/devcontainer/manifests/latest) — direct reads of `latest`, `opencode` and `opencode2` on 2026-12-29
- `Dockerfile` — dependency pins and target-specific doctl archive (amd64-only on U24)

## Confidence / gaps
- RM-026: AMD64 passed on the hosted native runner. Local Rosetta cross-build
  limitations remain. Downstream repository rebuilds and rollback were
  set aside by the owner; no downstream verification is claimed.
- RM-026: no authenticated private repository access or other downstream
  checkouts in `/workspaces`. Nonstandard paths and indirect references
  may be missing. The historical report of a dozen consumers remains
  only partially reconciled.
- RM-024: Job outcomes are public. The detailed readiness error was unavailable.
  The registry hashes describe the January 1 snapshot; moving aliases may change.

- The integration split has local BATS coverage for suite selection, workflow
  order and Make failure handling. The 2026-12-27 timings predate the split.
  Neither the offline tests nor those timings establish current hosted results.
- RM-022: GitHub job results, the owner-supplied rendered summary, and
  independent anonymous index reads establish distinct outcomes for the
  cited push. Registry tags can move.
- RM-023: Offline fixtures and local Docker attempts do not establish
  hosted outcomes, live registry contents, or consumer readiness.

- The cached base image reported ten passes and two skips. A passing run with
  the skip in place leaves OpenSSH algorithm support unverified.

The owner’s measurements establish acceptance in their development
environment. The difference from the agent’s timings remains unexplained.
Neither series measures hosted CI performance.

Offline fixtures verify selection and edits. They cannot verify live release
availability. Preview, retry and backup scenarios use representative cases.
- Solid: source and mock suites and lint hooks have run successfully; per-change
  verification is recorded in the [roadmap](roadmap.md#entries).
- Verified: [RM-009](roadmap.md#rm-009) records warm local source timings for two
  specific revisions; they do not establish hosted CI timing.
- Solid: the linked hosted results apply to the cited commits only. Offline
  workflow tests cannot establish cold hook installation on GitHub runners.
- RM-020: GitHub exposed step results and timings. Detailed job logs were
  unavailable (HTTP 403), so individual hook output and cold installation
  were not independently observed. Registry reads establish tag contents
  at verification time only.
- Verified: [RM-018](roadmap.md#rm-018) records hosted results and independent
  GHCR index reads for all three tags at `1e98ce4` on 2026-12-23. Tags can move.
  See [resolved questions](open-questions.md#recently-resolved)
  for the historical ARM64 `doctl` smoke check; it does not verify a new image.
