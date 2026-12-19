---
title: Architecture
type: architecture
updated: 2026-12-19
confidence: high
---

# Architecture

## Image layers

`Dockerfile` is the base image. It installs common system packages, several
standalone tools, Python CLI applications through pipx, and tools managed by
asdf. It writes the pinned asdf tool versions to
`/usr/local/share/asdf-tool-versions`.
Updatecli is asdf-managed; Runner.Server uses a complete self-contained
architecture-specific upstream release, exposed on PATH without automatic
startup.

`Dockerfile.OpenCode` and `Dockerfile.OpenCode2` both use the published
`ghcr.io/cwimmer/devcontainer:latest` image as their base. The v1 recipe adds
Node.js and OpenCode v1; the v2 recipe installs standalone OpenCode v2 and does
not add Node.js. The Make targets build/check the base first as a prerequisite,
but that local base image is not passed to the derived-image build.
The configured dev container pulls the published base during rebuild; delivery
of base changes therefore requires publication before a rebuild can use them.
The base image seeds test dependencies, and post-start setup validates or repairs
the checkout's environment and installs Git hooks.

## Version flow

Version pins live in Dockerfile `ARG` values. `make upgrade` uses
`scripts/update-versions.sh` for aggregate discovery. The script also accepts
explicit versions and updates only the mapped Dockerfile. Individual Make
targets use the Bash updater or a direct manifest under `updatecli.d/`, as
listed in the [contributor guide](../../CONTRIBUTING.md#tool-version-maintenance).
OpenCode v1 and v2 have separate update routes. The base image's asdf version
file is generated from the same build arguments.

## Persistent data

The checked-in `.devcontainer/devcontainer.json` selects the v2 recipe and
mounts `devcontainer-opencode2-data` at `/root/.local/share/opencode`.
OpenCode data persists across container recreation when the same named volume
is used. See the [contributor setup guide](../../CONTRIBUTING.md#development-setup-and-git-hooks)
for normal container startup and automatic development setup.

## Verification and publication

The BATS suite checks tooling, version-update behavior, image build orchestration,
devcontainer configuration, and safe data-copy behavior. The dedicated
devcontainer suite checks the config and feature lock with jq. Docker operations
and network responses are mocked for source-level scenarios. `make test_source`
runs these source contracts and Python regressions without real image operations
or live discovery. Actual runtime BATS checks are separated under `tests/runtime`.
Pre-commit and an early CI step share the source gate; `make upgrade` remains a
pin editor. The remote driver always runs `make test_all`, including unchanged
updates, adding both-architecture builds and host-native runtime checks.

The GitHub Actions workflow gates image builds on the host source suite, then
builds and tests the base image, builds derived variants, and verifies
the v2 image's runtime version before its multi-platform publication step.

## Source map
- `Dockerfile` — base-image layer and asdf version-file generation
- `Dockerfile.OpenCode` — v1-derived image
- `Dockerfile.OpenCode2` — v2-derived image
- `Makefile` — image targets and routing for aggregate and individual upgrades
- `scripts/update-versions.sh` — mapping and update logic for pinned versions
- `updatecli.d/` — direct individual upgrade manifests
- `scripts/prepare-opencode2-data.sh` — copy-only volume preparation and verification
- `scripts/verify-opencode2.sh` — local v2 metadata and runtime-version check
- `.devcontainer/devcontainer.json` — v2 recipe and persistent volume selection
- `.devcontainer/post-start.sh` — automatic dependency and hook setup
- `tests/test_helper/test_environment.py` — shared seeded and checkout cache provisioning
- `tests/requirements.txt` — Python test dependency pins
- `.github/workflows/image-build.yaml` — CI build, test, verify, and conditional push stages
- `tests/test-opencode-support.bats` — updater, data-copy, and image-build checks
- `tests/test-devcontainer-support.bats` — devcontainer and lock checks independent of volume copy
- `tests/run-source-tests.sh` — source-only gate
- `tests/run-image-tests.sh` — built-image BATS gate
- `tests/test_helper/runner_server_runtime.py` — release identity and bounded HTTP startup verification
- `scripts/update-devcontainer.sh` — complete remote update/validation sequence
- `.pre-commit-config.yaml` — commit-time source/lint gate
- `CONTRIBUTING.md` — current checkout storage and startup guidance

## Confidence / gaps
- Solid: Image ancestry, configured mount, updater mapping, and workflow stages are verified in source.
- Uncertain / to verify: Repository configuration cannot establish whether a particular CI run or registry publication succeeded.
