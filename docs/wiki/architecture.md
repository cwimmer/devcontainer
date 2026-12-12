---
title: Architecture
type: architecture
updated: 2026-12-12
confidence: high
---

# Architecture

## Image layers

`Dockerfile` is the base image. It installs common system packages, several
standalone tools, Python CLI applications through pipx, and tools managed by
asdf. It writes the pinned asdf tool versions to
`/usr/local/share/asdf-tool-versions`.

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

Version pins live in Dockerfile `ARG` values. `scripts/update-versions.sh`
maps tool names to the relevant argument and Dockerfile, discovers versions or
accepts an explicit version, and updates only the mapped file. OpenCode v1 and
v2 are separate update lanes. `Makefile` exposes whole-set and individual
upgrade targets. The base image's asdf version file is generated from those
same build arguments.

## Data and migration flow

The checked-in `.devcontainer/devcontainer.json` selects the v2 recipe and
mounts `devcontainer-opencode2-data` at
`/root/.local/share/opencode`. The standalone
`scripts/prepare-opencode2-data.sh` copies a stopped source volume into a new,
unused destination volume and verifies the copy. It does not start OpenCode or
migrate the database; the pinned v2 application performs its own migration
when it first starts with that copied destination. The original v1 volume is
retained as the rollback source. Detailed operator steps and caveats are in
[`../opencode-v2-transition.md`](../opencode-v2-transition.md); checkout-specific
settings are in the [contributor guide](../../CONTRIBUTING.md#this-checkouts-opencode-transition).

## Verification and publication

The BATS suite checks tooling, version-update behavior, image build orchestration,
devcontainer configuration, and safe data-copy behavior. Docker operations and
network responses are mocked for source-level scenarios. `make test_source`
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
- `Makefile` — image target dependency and build behavior
- `scripts/update-versions.sh` — mapping and update logic for pinned versions
- `scripts/prepare-opencode2-data.sh` — copy-only volume preparation and verification
- `scripts/verify-opencode2.sh` — local v2 metadata and runtime-version check
- `.devcontainer/devcontainer.json` — v2 recipe and persistent volume selection
- `.devcontainer/post-start.sh` — automatic dependency and hook setup
- `tests/test_helper/test_environment.py` — shared seeded and checkout cache provisioning
- `tests/requirements.txt` — Python test dependency pins
- `.github/workflows/image-build.yaml` — CI build, test, verify, and conditional push stages
- `tests/test-opencode-support.bats` — updater, data-copy, image-build, and devcontainer checks
- `tests/run-source-tests.sh` — source-only gate
- `tests/run-image-tests.sh` — built-image BATS gate
- `scripts/update-devcontainer.sh` — complete remote update/validation sequence
- `.pre-commit-config.yaml` — commit-time source/lint gate
- `docs/opencode-v2-transition.md` — operator-level migration and rollback flow
- `CONTRIBUTING.md` — checkout-specific transition settings

## Confidence / gaps
- Solid: Image ancestry, configured mount, updater mapping, copy/migrate separation, and workflow stages are verified in source.
- Uncertain / to verify: Repository configuration cannot establish whether a particular CI run or registry publication succeeded.
