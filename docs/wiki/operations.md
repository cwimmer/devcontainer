---
title: Operations
type: operations
updated: 2026-12-09
confidence: high
---

# Operations

## Build and verify images

Use the Make targets documented in the root [README](../../README.md):

```sh
make test
make test_opencode
make test_opencode2
make test_all
```

These build both supported platforms and runtime-check the locally loaded
host-native image. Use `make test_native`,
`make test_native_opencode`, and `make test_native_opencode2` for host-only
builds. Derived-image targets independently build/check the base as a
prerequisite but resolve their base from the published `latest` image.
`make test_all` runs every lint/source check before the multi-platform image
targets; it clears inherited pre-commit skips and never publishes.

## Upgrade pinned tools

`make upgrade` runs the updater for all supported tools. Individual targets,
including `make upgrade-opencode` and `make upgrade-opencode2`, update one
version lane. Use `bash scripts/update-versions.sh --all --check-only` to
discover changes without writing files, or replace `--all` with `--tool TOOL`
to check one tool. `--check-only` alone is invalid. Review the Dockerfile diff
and run `make test_source` before committing. Upgrade targets remain pin-only:
their success is not evidence of passing validation.

Open or rebuild the repository in Dev Containers and wait for automatic
post-start dependency and hook setup. Normal commits enforce source-only tests
without building or testing images. Base image changes reach the configured
container only after the updated base has been published.

On the capable remote machine, `/update-devcontainer` delegates to
`bash scripts/update-devcontainer.sh`. The driver updates pins, inspects the
entire checkout, refreshes source dependencies, and always runs `make test_all`,
including unchanged-pin runs. Allow at least 60 minutes and report failed,
unavailable, skipped, or timed-out required checks as failed/incomplete.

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
database migration. Stop all source-volume writers, verify the active host
Docker daemon and named source volume, choose a new destination, and run
`scripts/prepare-opencode2-data.sh SOURCE DESTINATION HELPER_IMAGE`. The
script refuses existing destinations and leaves a possibly partial destination
in place after failure; use a different new name for a retry.

Only switch the devcontainer to the v2 recipe and destination volume after the
copy is verified. Preserve the original v1 volume for rollback, and do not
mount a migrated v2 volume into v1. The full preflight, inventory, continuity,
and rollback procedure is in
[`../opencode-v2-transition.md`](../opencode-v2-transition.md).

**Runbook version drift:** The runbook and the root README's transition section
still identify `2.0.29` as the expected v2 pin, while `Dockerfile.OpenCode2`
currently pins `2.4.5`. Read the expected version from the Dockerfile rather
than copying the historical value. The runbook's migration limitations and
reported copy-spike evidence concern `2.0.29`; they do not establish equivalent
migration behavior for `2.4.5`. Revalidate version-specific commands, migration
behavior, and continuity checks before relying on that evidence for cutover.
See [open-questions](open-questions.md) for the unresolved verification work.

## Source map
- `README.md` — operator-facing commands and v2 transition summary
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
