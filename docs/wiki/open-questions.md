---
title: Open Questions
type: open-questions
updated: 2026-12-08
confidence: medium
---

# Open Questions

These are source-documentation drift and verification gaps. Runtime outcomes
remain unverified:

- **Has migration guidance been revalidated for the current v2 pin?** The
  transition runbook and the root README's transition section still identify
  `2.0.29` as the expected version, but `Dockerfile.OpenCode2` pins `2.4.5`.
  The runbook also scopes migration limitations and copy-spike evidence to
  `2.0.29`. Its version-specific commands and migration behavior need validation
  against the current pin; updating a version string alone would not supply
  that evidence.
- **Does doctl work natively in the ARM64 image?** `Dockerfile` unconditionally
  installs the Linux amd64 doctl archive. The tests cover doctl version updates
  but contain no doctl runtime check. Verify the installed binary architecture
  and `doctl --version` on ARM64; multi-platform build success alone does not
  resolve this risk.
- **What is the current publication state of each image tag?** The workflow
  configures conditional publication on `main`, but checked-in files do not
  establish whether the latest run succeeded or which architectures are
  currently present in the registry. Consult a successful workflow run and the
  registry manifest before making publication claims.
- **Has the v2 cutover been verified interactively for the intended workspace?**
  The transition runbook calls out human GUI verification, session continuity,
  and provider access checks. Repository configuration alone cannot establish
  the current state for an individual Docker host or workspace.
- **Have downstream repositories completed their own v2 transitions?** The
  runbook describes downstream work as a separate manual change; this
  repository does not track downstream image and volume state.

## Source map
- `README.md` — publication caveat and historical v2 transition pin
- `Dockerfile.OpenCode2` — current v2 version pin
- `Dockerfile` — unconditional amd64 doctl archive installation
- `tests/test-opencode-support.bats` — doctl updater coverage and image-verification scenarios
- `tests/test-bats-support.bats` — BATS wiring and updater checks, not doctl runtime checks
- `tests/test-gh-support.bats` — GitHub CLI installation and updater checks, not doctl runtime checks
- `tests/test-file-support.bats` — file-command runtime checks, not doctl runtime checks
- `.github/workflows/image-build.yaml` — conditional main-branch publication steps
- `.opencode/commands/update-devcontainer.md` — distinguishes local, CI, and registry evidence
- `docs/opencode-v2-transition.md` — historical migration pin and evidence, downstream responsibility, and human GUI verification notes
- `.devcontainer/devcontainer.json` — v2 configuration for this repository only

## Confidence / gaps
- Solid: The listed limits follow from checked-in recipes, tests, workflow, and operator documentation. The migration-pin mismatch and amd64-only doctl archive selection are directly visible in source.
- Uncertain / to verify: Current-pin migration behavior, ARM64 doctl functionality, current registry contents, latest workflow outcomes, workspace migration status, and downstream rollout status require runtime, external, or human confirmation.
