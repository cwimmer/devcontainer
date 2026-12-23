---
title: Configuration
type: configuration
updated: 2026-12-23
confidence: high
---

# Configuration

## Image and tool versions

The Dockerfile `ARG` declarations are the build-time version pins. The base
recipe installs asdf-managed tools and emits their matching versions to
`/usr/local/share/asdf-tool-versions`; the repository's `.tool-versions` file
also pins tools for local development. The README describes how consumers can
select an image and symlink the generated file into a project or their home
directory.
Updatecli and mikefarah/yq v4 use those generated defaults. The yq plugin
selects the Linux binary for the image architecture. Runner.Server instead uses a
self-contained upstream release under `/opt/runner-server`; its Dockerfile ARG
pins the release. The recipe links `Runner.Server` and `Runner.Client` into
`/usr/local/bin`.

Image tags and recipes:

| Variant | Recipe | Tag |
| ------- | ------ | --- |
| Base | `Dockerfile` | `ghcr.io/cwimmer/devcontainer:latest` |
| OpenCode v1 | `Dockerfile.OpenCode` | `ghcr.io/cwimmer/devcontainer:opencode` |
| OpenCode v2 | `Dockerfile.OpenCode2` | `ghcr.io/cwimmer/devcontainer:opencode2` |

The v1 recipe includes Node.js; the v2 recipe is standalone and does not.
The OpenCode version pins are independent.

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

The base image seeds test dependencies using `make setup_tests`'s helper, the
Dockerfile's BATS/helper pins, and `tests/requirements.txt`. At each start the
checkout automatically validates or repairs the cache and installs Git hooks
and their environments. Dependencies live outside the checkout under
`${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-tests`;
`DEVCONTAINER_TEST_CACHE` overrides the cache parent. Python interpreter/platform
identity and dependency contents select the cache environment.

Startup provisions the CI workflow parser, kislyuk/yq 3.4.3, separately from
the image's developer-facing yq in the host cache under
`devcontainer-workflow-parser`. The parser is not an image seed dependency.

`DEVCONTAINER_BATS_LIB_PATH` selects helper libraries when invoking BATS
directly. The source runner sets it from the verified shared environment.
The built-image fallback remains `/usr/local/share`. Standalone BATS
setup uses a separate cache under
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
- `.tool-versions` — repository-local asdf tool versions
- `README.md` — image tags and consumer use of generated asdf defaults
- `CONTRIBUTING.md` — checkout setup and test cache guidance
- `.devcontainer/devcontainer.json` — selected recipe, feature, extensions, and data mount
- `.devcontainer/post-start.sh` — automatic checkout setup and hook installation
- `scripts/ci/workflow-parser.sh` — host-only YAML parser setup and offline check
- `Makefile` — shared setup entry point
- `.devcontainer/devcontainer-lock.json` — locked feature version and digest
- `opencode.json` — plugin and skill sources
- `AGENTS.md` — repository instructions and wiki workflow references
- https://opencode.ai/docs/instructions — OpenCode v2 instruction discovery
- `.gitmodules` — Superpowers submodule source
- `tests/test_helper/test_environment.py` — dependency cache configuration
- `scripts/bats-tools.sh` — standalone BATS pin and cache configuration
- `tests/test_helper/common.bash` — helper-library path configuration
- `tests/run-source-tests.sh` — selects the verified environment's BATS libraries
- `tests/test_helper/runner-server-go.bash` — offline Go environment for BATS
- `tests/runtime/test-base-runtime.bats` — system Go selection for the image probe
- `tests/requirements.txt` — Python test pins
- `.pre-commit-config.yaml` — source/lint hook configuration

## Confidence / gaps
- Solid: Checked-in pins, configured image selection, mounts, and plugin sources are directly verified.
- Uncertain / to verify: A configured image tag or plugin URL does not establish availability or successful publication at runtime.
- Uncertain / to verify: Root instruction loading has not been runtime-tested, and skill availability outside the current environment is not established.
