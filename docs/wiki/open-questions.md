---
title: Open Questions
type: open-questions
updated: 2026-12-13
confidence: medium
---

# Open Questions

These are source-documentation drift and verification gaps. Runtime outcomes
remain unverified:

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

## Source map
- `README.md` — image variants and publication caveat
- `Dockerfile` — unconditional amd64 doctl archive installation
- `tests/test-opencode-support.bats` — doctl updater coverage and image-verification scenarios
- `tests/test-bats-support.bats` — BATS wiring and updater checks, not doctl runtime checks
- `tests/test-gh-support.bats` — GitHub CLI installation and updater checks, not doctl runtime checks
- `tests/test-file-support.bats` — file-command runtime checks, not doctl runtime checks
- `.github/workflows/image-build.yaml` — conditional main-branch publication steps
- `.opencode/commands/update-devcontainer.md` — distinguishes local, CI, and registry evidence

## Confidence / gaps
- Solid: The listed limits follow from checked-in recipes, tests, and workflow. The amd64-only doctl archive selection is directly visible in source.
- Uncertain / to verify: ARM64 doctl functionality, current registry contents, and latest workflow outcomes require runtime or external confirmation.
