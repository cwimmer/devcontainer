---
title: Operations
type: operations
updated: 2026-12-12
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

## OpenCode v1-to-v2 data transition

The transition is a host-side copy followed by v2's application-managed
database migration. The [runbook](../opencode-v2-transition.md) owns preflight,
copy, inventory, continuity, and rollback; the [contributor guide](../../CONTRIBUTING.md#this-checkouts-opencode-transition)
owns this checkout's settings. The original v1 volume is retained for rollback;
a migrated v2 volume must not be mounted in v1.

**Runbook version drift:** `Dockerfile.OpenCode2` currently pins `2.4.5`.
Read the expected version from the Dockerfile rather than copying a historical
value. The runbook's migration limitations and
reported copy-spike evidence concern `2.0.29`; they do not establish equivalent
migration behavior for `2.4.5`. Revalidate version-specific commands, migration
behavior, and continuity checks before relying on that evidence for cutover.
See [open-questions](open-questions.md) for the unresolved verification work.

## Source map
- `CONTRIBUTING.md` — build, upgrade, and checkout transition guidance
- `Makefile` — image build/check and upgrade commands
- `Dockerfile.OpenCode2` — current v2 version pin for comparison with transition documentation
- `scripts/update-versions.sh` — version discovery and pin updates
- `scripts/update-devcontainer.sh` — remote update and mandatory full validation
- `tests/run-source-tests.sh` — shared source gate
- `.pre-commit-config.yaml` — normal commit validation gate
- `scripts/prepare-opencode2-data.sh` — safe volume-copy preparation
- `scripts/verify-opencode2.sh` — v2 image runtime verification
- `.github/workflows/image-build.yaml` — CI triggers and conditional publication
- `.devcontainer/devcontainer.json` — current v2 recipe and destination volume
- `.devcontainer/post-start.sh` — automatic development setup
- `tests/test_helper/test_environment.py` — dependency cache and setup
- `docs/opencode-v2-transition.md` — detailed migration, validation, and rollback runbook
- `.opencode/commands/update-devcontainer.md` — local upgrade and evidence-reporting guidance

## Confidence / gaps
- Solid: Local commands, workflow trigger conditions, copy semantics, and configured v2 mount are verified in source.
- Uncertain / to verify: This page does not assert any current remote CI result, registry manifest, or completed human GUI verification. Transition documentation retains the historical `2.0.29` pin; its version-specific migration evidence has not been revalidated here for the current `2.4.5` pin.
