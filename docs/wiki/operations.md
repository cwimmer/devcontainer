---
title: Operations
type: operations
updated: 2026-12-19
confidence: high
---

# Operations

## Build and verify images

The [contributor build guide](../../CONTRIBUTING.md#image-builds-and-full-validation)
owns the Make commands for multi-platform, host-native, and complete validation.
Multi-platform targets build both supported platforms but runtime-check only the
locally loaded host-native image. Derived-image targets independently build/check
the base as a prerequisite but resolve their base from the published `latest`
image. Full validation clears inherited pre-commit skips and never publishes.

## Upgrade pinned tools

The [contributor maintenance guide](../../CONTRIBUTING.md#tool-version-maintenance)
owns version update and check-only commands. Upgrade targets remain pin-only:
their success is not evidence of passing validation.
`make upgrade-updatecli`, `make upgrade-runner-server`, and `make upgrade-asdf`
use Updatecli manifests to update their respective base-image pins. Aggregate
upgrades use the Bash updater and preserve the existing
non-transactional and shared-backup behavior.

The [contributor setup guide](../../CONTRIBUTING.md#development-setup-and-git-hooks)
explains automatic post-start dependency and hook setup. Normal commits enforce
source-only tests without building or testing images. Base image changes reach
the configured container only after the updated base has been published.

The remote driver first refreshes pinned pre-commit hooks, then updates image
pins. It stages the three Dockerfiles and `.pre-commit-config.yaml`, inspects
the complete staged and unstaged diff, refreshes source dependencies, and always
runs full validation, including unchanged-pin runs.

## CI and publication

The GitHub Actions workflow runs on pushes and pull requests targeting `main`,
and supports manual dispatch. It provisions and runs host source tests before
any image build, then builds/tests the base image, builds derived
images, verifies v2 natively against the Dockerfile pin, and conditionally
pushes the multi-platform images on `main`. A configured push destination is
not proof of a completed publication; inspect the workflow run and registry
manifest for that evidence.

## Source map
- `CONTRIBUTING.md` — build, upgrade, and development setup guidance
- `Makefile` — image build/check and upgrade commands
- `Dockerfile.OpenCode2` — v2 version pin used for runtime verification
- `scripts/update-versions.sh` — version discovery and pin updates
- `updatecli.d/updatecli.yaml` — direct Updatecli pin upgrade
- `updatecli.d/runner-server.yaml` — direct Runner.Server pin upgrade
- `updatecli.d/asdf.yaml` — direct asdf pin upgrade
- `scripts/update-devcontainer.sh` — remote update and mandatory full validation
- `tests/run-source-tests.sh` — shared source gate
- `.pre-commit-config.yaml` — normal commit validation gate
- `scripts/verify-opencode2.sh` — v2 image runtime verification
- `.github/workflows/image-build.yaml` — CI triggers and conditional publication
- `.devcontainer/devcontainer.json` — current v2 recipe and startup lifecycle
- `.devcontainer/post-start.sh` — automatic development setup
- `tests/test_helper/test_environment.py` — dependency cache and setup
- `.opencode/commands/update-devcontainer.md` — local upgrade and evidence-reporting guidance

## Confidence / gaps
- Solid: Local commands, workflow trigger conditions, and automatic development setup are verified in source.
- Uncertain / to verify: This page does not assert any current remote CI result or registry manifest.
