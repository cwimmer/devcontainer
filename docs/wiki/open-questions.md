---
title: Open Questions
type: open-questions
updated: 2026-12-08
confidence: medium
---

# Open Questions

These are evidence gaps rather than inferred implementation defects:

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
- `README.md` — notes that the configured v2 destination does not prove registry publication
- `.github/workflows/image-build.yaml` — conditional main-branch publication steps
- `.opencode/commands/update-devcontainer.md` — distinguishes local, CI, and registry evidence
- `docs/opencode-v2-transition.md` — downstream responsibility and human GUI verification notes
- `.devcontainer/devcontainer.json` — v2 configuration for this repository only

## Confidence / gaps
- Solid: The listed limits follow from the checked-in workflow and operator documentation.
- Uncertain / to verify: Current registry contents, latest workflow outcomes, workspace migration status, and downstream rollout status require external or human confirmation.
