---
title: Architecture
type: architecture
updated: 2027-01-01
confidence: high
---

# Architecture

## Image layers

`Dockerfile` builds the base image. It installs `file` and `ripgrep` through
apt and pins pre-commit and REUSE through pipx. Startup, runtime tests and
host CI read the same pre-commit ARG through `scripts/pre-commit-version.sh`.
The recipe also installs standalone tools and writes the pinned asdf tool versions to
`/usr/local/share/asdf-tool-versions`.
Both OpenCode variants inherit the asdf-managed tools from the base,
including svu, Updatecli and mikefarah/yq v4. Runner.Server uses a self-contained,
architecture-specific upstream release; the recipe adds `Runner.Server`
and `Runner.Client` symlinks to `/usr/local/bin` and does not start the server.

`Dockerfile.OpenCode` and `Dockerfile.OpenCode2` both declare
`ghcr.io/cwimmer/devcontainer:v2` as their parent on main. The v1 recipe adds
Node.js and OpenCode v1; the v2 recipe installs standalone OpenCode v2 and does
not add Node.js. Make builds and checks the checkout Base first and uses the
[primary references](configuration.md#image-and-tool-versions) as local tags.
The [local builder](../../scripts/local-image.sh) exports one OCI layout per
edition and architecture. Both children override that `FROM` key with the
matching verified checkout Base digest. The CI ancestry and load checks
also verify the local builds before native runtime testing.
The contributor rebuild normally pulls the published major. For the first
v2 rehearsal, Dev Containers needs a temporary local `:v2` for parent
resolution before Buildx applies the matching OCI override.
Runtime tests verify the installed asdf BATS core, the selected runner and
the helper trees under `/usr/local/share` without a checkout cache. They
share a Bash prerequisite check with `make install-dev-tools`, the configured
post-start command. After verifying the checkout root, that target runs
`make setup_tests`, which reuses verified cache entries or
installed tools offline and fetches only unresolved pins. It then provisions
the workflow parser separately and installs Git hooks.

## Version flow

Version pins live in Dockerfile `ARG` values. `make upgrade` iterates the explicit
list of individual targets sequentially, including under parallel Make,
and stops at the first failure without rolling back earlier edits. Each individual
target invokes its manifest under `updatecli.d/`, as listed in the
[contributor guide](../../CONTRIBUTING.md#tool-version-maintenance); aggregate
discovery uses those same selection policies. No Make upgrade route creates or
modifies backups. Make targets and their native manifests own version upgrades;
there is no separate Bash updater interface.
OpenCode v1 and v2 have separate update routes. The base image's asdf version
file is generated from the same build arguments.

## Persistent data

The checked-in `.devcontainer/devcontainer.json` selects the v2 recipe and
mounts `devcontainer-opencode2-data` at `/root/.local/share/opencode`.
OpenCode data persists across container recreation when the same named volume
is used. See the [contributor setup guide](../../CONTRIBUTING.md#development-setup-and-git-hooks)
for normal container startup and automatic development setup.

## Verification and publication

The BATS suites check tooling, version-update behavior, image build orchestration,
devcontainer configuration, startup, and commit protection. The devcontainer
suite checks the v2 storage mount and feature lock with jq. The commit suite
exercises both local hook stages in disposable Git repositories with a small
Make target that prevents recursive source runs. The startup suite checks
failure handling and workspace ownership with isolated Git and pre-commit state.
Integration scenarios simulate Docker operations and upstream responses.
The OpenCode suite checks the Make targets' Docker argument order, including
that v2 verification runs after its builds and uses the inspected local image ID.
The full-validation suite runs the serial and parallel `test_all` graph with
recording stubs, checking the source and integration gates, shared base, both variants, and
failure propagation.
`make test_source` checks the BATS cache and runs the source BATS suites
without real image operations or live discovery. `make test_integration`
uses the same offline runner for tool provisioning, startup, upgrade routes,
Git histories, installed hooks, service probes, simulated builds and release
publication. Direct file, validator and test selection checks stay in `test_source`.
`test_all` runs integration tests after pre-commit and before starting image builds.
Runtime BATS checks live under `tests/runtime`.
Runner.Server's source fixtures and built-base BATS case share a Bash/jq package
gate. The image case checks the installed package before building and running
the Go probe, so a bad installation is rejected without launching the apphost.
The probe supervises the checked apphost on loopback, with bounded retries for
readiness and bounded shutdown.
Local commits and CI share the `source-tests` pre-commit hook. The Make routing tests
guard aggregate and individual upgrades against side effects beyond pin editing.
The remote driver stops on failure and runs `make test_all` even for unchanged
updates when earlier stages succeed. The driver suite checks that handoff
offline; real `test_all` adds both-architecture builds and host-native runtime
checks.

In the image workflow, the read-only `source` job and native AMD64 and ARM64
builds start independently. `source` clears `SKIP` and runs pre-commit on all
tracked files. The configured hooks run the source suite once and lint
matching files. The job runs `make test_integration` separately after the
push validation step, which is skipped for non-push events.

The [message validator](../../scripts/validate-commit-message.sh) relies on
Git to identify and normalize trailers. It maps `BREAKING CHANGE:` to
`BREAKING-CHANGE:` for parsing without editing the input.
`commit-msg` passes Git's message file regardless of staged paths. On pushes
the [workflow](../../.github/workflows/image-build.yaml) checks out full
history and passes `before`, `after` and `created` to the
[push driver](../../scripts/ci/validate-push.sh). It walks all parents of
`after`, subtracting the fixed exempt history and everything reachable from
`before` (omit the latter only on creation with zero `before`). Each stored
message goes to the same validator with its SHA. Missing inputs, incomplete
history and read failures fail the check.

After successful checkout, the push step runs even if setup or file checks
failed, unless cancelled. Either failure fails `source`. PRs and dispatches
skip the step and stay [read-only](operations.md#ci-and-publication).

On `main` the [publisher](../../scripts/ci/release.sh) shares the
[range reader](../../scripts/ci/push-range.sh) with mandatory validation.
It selects the highest accepted impact since the latest full Git tag
and asks `svu` for one increment. A run already covered by a newer tag
exits before publication. The [offline calculator](../../scripts/ci/version-preview.sh)
remains available for hypothetical scenarios.

At migration, the retained `v1` workflow switches its push filter to `v1`.
Its [guard](../../scripts/ci/registry.sh) replaces the ordinary push range
with the latest annotated v1 release through HEAD, including on creation.
Source, staging and publication check the same patch-only range. A newer
completed major must exist on main. Actions queues each branch separately.

Each native runner selects BATS from the checkout's `BATS_VERSION` and tests
Base first. CI supplies the verified platform manifest as an OCI-layout
override for the exact `FROM` key in both parallel child builds. It checks
the provenance parent digest and the ordered Base layer and diff-ID prefixes.
Each image must pass its runtime check.

The edition mapping fixes the recipe and primary/legacy destinations for
`base`, `opencode1` and `opencode2`. Trusted main jobs stage and read back
Base in one package and each child in two packages. The aggregate `build`
check requires source and the selected matrix. The serialized release
revalidates all ten destination graphs from the six records, prepares three
indexes and verifies 12 canonical references before creating the annotated
Git tag. Neither branch updates the two legacy U24 tags. On v1, the publisher writes only the nine
primary exact, minor and major references. See [operations](operations.md#ci-and-publication)
for the promotion and recovery rules.
The separate REUSE compliance workflow has no job dependency in the image
build or release gates.

## Source map
- `scripts/local-image.sh` — local per-platform parent selection and verification
- `Dockerfile` — base-image layer and asdf version-file generation
- `Dockerfile.OpenCode` — v1-derived image
- `Dockerfile.OpenCode2` — v2-derived image
- `Makefile` — startup, image targets and routing for aggregate and individual upgrades
- `updatecli.d/` — direct individual upgrade manifests
- `updatecli.d/yq.yaml` — stable v4 gate and base-image pin update
- `scripts/verify-opencode2.sh` — local v2 metadata and runtime-version check
- `.devcontainer/devcontainer.json` — v2 recipe, post-start command and persistent volume selection
- `scripts/image-prerequisites.sh` — shared startup and runtime checks
- `scripts/pre-commit-version.sh` — exact Dockerfile requirement for startup and CI
- `scripts/bats-tools.sh` — installed verification and source cache setup and check
- `scripts/ci/workflow-parser.sh` — separate parser environment
- `.github/workflows/image-build.yaml` — CI build, test, verify, and conditional push stages
- `.github/workflows/reuse.yaml` — independent REUSE check
- `.github/actions/native-image/action.yml` — native setup, validation and staging
- `scripts/ci/editions.sh` — recipe, edition identity and destination mapping
- `scripts/ci/native.sh` — per-architecture builds and parallel checks
- `scripts/ci/identity.sh` — local image identity and base ancestry
- `scripts/ci/oci.sh` — descriptor and layer verification
- `scripts/ci/oci.jq` — platform and provenance selection
- `scripts/ci/registry.sh` — per-package staging and graph verification
- `scripts/ci/release.jq` — run record validation and index assembly
- `scripts/ci/release.sh` — increment, promotion, readback and Git tag
- `tests/test-opencode-support.bats` — image recipe checks
- `tests/integration/test-opencode.bats` — ordered image-build and v2 verifier checks
- `tests/integration/test-runner-server.bats` — offline lifecycle probes
- `tests/integration/test-updatecli.bats` — upgrade routing and native manifest behavior
- `tests/integration/test-full-validation.bats` — offline source gate and shared Make image graph
- `tests/test_helper/aggregate-updatecli.bash` — offline aggregate upgrade fixtures
- `tests/test-devcontainer-support.bats` — devcontainer configuration, storage mount, and feature lock checks
- `tests/test-validation-hooks-support.bats` — direct validator checks
- `tests/integration/test-validation-hooks.bats` — installed hooks and push ranges
- `tests/integration/test-release.bats` — successful offline release
- `tests/integration/test-container-startup.bats` — startup stages and checkout ownership checks
- `tests/run-source-tests.sh` — offline source and integration selections
- `tests/integration/test-native-ci.bats` — simulated build and registry operations
- `tests/run-image-tests.sh` — built-image BATS gate
- `tests/runtime/test-base-runtime.bats` — prerequisites, installed tools and Runner.Server checks
- `tests/test-runner-server-support.bats` — offline fixtures for the shared package gate
- `tests/test_helper/runner-server-package.bash` — installed manifest, runtime files, and apphost lookup
- `tests/test_helper/runner-server-go.bash` — offline native Go build and test invocation
- `tests/test_helper/runner-server-http.go` — bounded loopback HTTP readiness attempts
- `tests/test_helper/runner-server-probe.go` — isolated apphost lifecycle and bounded shutdown
- `scripts/update-devcontainer.sh` — complete remote update/validation sequence
- `tests/integration/test-remote-update.bats` — remote driver command order and stop-on-failure checks
- `.pre-commit-config.yaml` — file and message stages
- `scripts/validate-commit-message.sh` — subject, breaking indicators and Git trailer parsing
- `scripts/ci/validate-push.sh` — mandatory event checks
- `scripts/ci/push-range.sh` — graph subtraction and stored messages
- `scripts/ci/version-preview.sh` — ordering, ranking and explicit svu increments
- `scripts/ci/release-history.sh` — tag and lineage checks
- `scripts/ci/aggregate.sh` — required results for `build`
- `CONTRIBUTING.md` — current checkout storage and startup guidance

## Confidence / gaps
- Solid: Image ancestry, configured mount, updater mapping and independent
  job dependencies are verified in source. Actual overlap depends on runner availability.
- Verified locally: `make test_native` checked both pipx pins in the native base image.
- [RM-024 publication](testing.md#rm-024-hosted-verification) verified for `v1.0.1`.
