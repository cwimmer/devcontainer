---
title: Configuration
type: configuration
updated: 2027-01-01
confidence: high
---

# Configuration

## Image and tool versions

The Dockerfile `ARG` declarations are the build-time version pins. The base
recipe installs asdf-managed tools and emits their matching versions to
`/usr/local/share/asdf-tool-versions`. The tracked `.tool-versions` symlink
points to that absolute path. It reflects the installed image's defaults
until the image is rebuilt. Outside the container the target may be absent;
exports must preserve the symlink. The README describes how consumers can
select an image and symlink the generated file into a project or their home
directory.
Updatecli and mikefarah/yq v4 use those generated defaults. The yq plugin
selects the Linux binary for the image architecture. Runner.Server instead uses a
self-contained upstream release under `/opt/runner-server`; its Dockerfile ARG
pins the release. The recipe links `Runner.Server` and `Runner.Client` into
`/usr/local/bin`.

The pipx requirements come from `PRE_COMMIT_VERSION` and `REUSE_VERSION`.
CI installs the checkout's exact pre-commit version in its test environment.
Startup rejects a different installed version. After a pin change, rebuild
with the matching published base before running setup.

Ubuntu 24.04 migration targets for Linux AMD64 and ARM64:

| Edition ID | Recipe | Primary reference | Retained compatibility reference |
| ---------- | ------ | ----------------- | -------------------------------- |
| `base` | `Dockerfile` | `ghcr.io/cwimmer/devcontainer:latest` | — |
| `opencode1` | `Dockerfile.OpenCode` | `ghcr.io/cwimmer/devcontainer-opencode1:latest` | `ghcr.io/cwimmer/devcontainer:opencode` |
| `opencode2` | `Dockerfile.OpenCode2` | `ghcr.io/cwimmer/devcontainer-opencode2:latest` | `ghcr.io/cwimmer/devcontainer:opencode2` |

The v1 recipe includes Node.js; the v2 recipe is standalone and does not.
The OpenCode version pins and the three primary `latest` tags are independent.
Make uses the primary references as local tags. CI defines all five
destinations in the [edition mapping](../../scripts/ci/editions.sh).
See the [consumer guide](../../README.md#image-variants) for existing pull
references and the migration status.

## Release configuration

The workflow needs no Actions repository variables. The first push supplies
its endpoints starting at the manual `v1.0.0` Git milestone; later pushes
recover them from the verified `v1.0.1` release.
Readiness and publication inspect live rulesets. The separate
[local recovery procedure](../../CONTRIBUTING.md#exclusive-local-recovery)
uses an owner-reviewed configuration. Offline tests use fixture credentials.

## Devcontainer and OpenCode

`.devcontainer/devcontainer.json` builds from `Dockerfile.OpenCode2` with a
published-base pull, waits for post-start setup, adds the Docker-in-Docker
feature, configures VS Code extensions, and mounts
`devcontainer-opencode2-data` at `/root/.local/share/opencode`. The matching
feature lock file records its resolved version and digest.

`opencode.json` configures the Superpowers plugin and a curated skill source.
`superpowers` is also recorded as a Git submodule in `.gitmodules`; it is an
external repository checkout, not source maintained in this project.

The root [AGENTS.md](../../AGENTS.md) provides repository-wide instructions.
[OpenCode v2 instruction discovery](https://opencode.ai/docs/instructions)
loads it when project discovery is enabled. It references the public and
personal repository-wiki skills alongside the existing Superpowers setup.
The [roadmap](roadmap.md) tracks planned work and verified delivery. Open
questions record unresolved findings, inline `TODO:` markers identify concrete
work, and Superpowers specs and plans record designs and implementation steps.

The post-start command `make install-dev-tools` checks image prerequisites
and verifies that the workspace itself is the Git checkout root. It runs
`make setup_tests` to provision the source BATS cache, then sets up the
parser and installs Git hooks and their environments. Setup reuses verified
cached or installed tools offline and fetches only unresolved Dockerfile pins.

Startup provisions the CI workflow parser, kislyuk/yq 3.4.3, separately from
the image's developer-facing yq in the host cache under
`devcontainer-workflow-parser`.

`DEVCONTAINER_BATS_LIB_PATH` selects helper libraries when invoking BATS
directly. The source runner sets it and `BATS_LIB_PATH` from the verified BATS
cache. Local Make targets and native CI pass the checkout's `BATS_VERSION`
as `ASDF_BATS_VERSION` to the base image runtime tests. The image runner
forces `DEVCONTAINER_BATS_LIB_PATH=/usr/local/share`
and clears the fixture override `DEVCONTAINER_BATS_INSTALL_SHARE` so
`check-installed` verifies the same helper trees the suite loads. Source BATS
setup uses the cache under
`${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats`; a nonempty
`DEVCONTAINER_BATS_CACHE` must be an absolute path outside the checkout. Only
the three BATS pins select the cache entry. See the
[standalone guide](../../CONTRIBUTING.md#standalone-bats-setup-and-check).

Pre-commit adds a filename-filtered source test hook alongside its existing lint hooks; see
[testing](testing.md#source-and-commit-gate) for the `docs/` exception and
deletion limitation.
The Runner.Server source checks use an installed Go toolchain; the built-base
case uses `/usr/bin/go`. Neither downloads a toolchain or modules.
See the [contributor setup guide](../../CONTRIBUTING.md#development-setup-and-git-hooks)
for the checkout workflow.

## Source map
- `Dockerfile` — base tool version pins and asdf installation
- https://github.com/sudermanjr/asdf-yq/blob/master/bin/install — yq release binary selection by architecture
- `Dockerfile.OpenCode` — Node.js and OpenCode v1 pins
- `Dockerfile.OpenCode2` — OpenCode v2 pin
- `.tool-versions` — tracked symlink to the image-generated defaults
- `README.md` — image tags and consumer use of generated asdf defaults
- `CONTRIBUTING.md` — checkout setup and test cache guidance
- `.devcontainer/devcontainer.json` — selected recipe, feature, extensions, and data mount
- `scripts/ci/native.sh` — native CI runner selection from the Dockerfile
- `scripts/ci/editions.sh` — checked-in edition and publication mapping
- `scripts/ci/workflow-parser.sh` — host-only YAML parser setup and offline check
- `Makefile` — startup, hook installation and local image runner selection
- `.devcontainer/devcontainer-lock.json` — locked feature version and digest
- `opencode.json` — plugin and skill sources
- `AGENTS.md` — repository instructions and wiki workflow references
- https://opencode.ai/docs/instructions — OpenCode v2 instruction discovery
- `.gitmodules` — Superpowers submodule source
- `scripts/image-prerequisites.sh` — image prerequisite checks
- `scripts/pre-commit-version.sh` — shared pre-commit pin reader
- `.github/workflows/image-build.yaml` — provisioning and release variables
- `scripts/ci/release-history.sh` — first push and completed release identity
- `scripts/ci/release-evidence.sh` — push evidence and live policy
- `tests/test_helper/release.bash` — offline service credentials
- `CONTRIBUTING.md` — recovery configuration
- `scripts/bats-tools.sh` — source BATS pin and cache configuration
- `tests/test_helper/common.bash` — helper-library path configuration
- `tests/run-source-tests.sh` — selects the verified environment's BATS libraries
- `tests/test_helper/runner-server-go.bash` — offline Go environment for BATS
- `tests/runtime/test-base-runtime.bats` — system Go selection for the image probe
- `tests/run-image-tests.sh` — installed helper selection
- `.pre-commit-config.yaml` — source/lint hook configuration

## Confidence / gaps
- Solid: Checked-in pins, configured image selection, mounts, and plugin sources are directly verified.
- Uncertain / to verify: A configured image tag or plugin URL does not establish availability or successful publication at runtime.
- Uncertain / to verify: Root instruction loading has not been runtime-tested, and skill availability outside the current environment is not established.
