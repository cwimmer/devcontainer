# devcontainer Wiki

This checkout retains Ubuntu 24.04 on `v1`. Use the
[emergency procedure](../../CONTRIBUTING.md#retained-ubuntu-24-branch)
for authorized patches. The release program below records historical context.

LLM-maintained documentation for this repository. The source of truth is the
code; each page's **Source map** links back to it.

## Pages

- [overview](overview.md) — project purpose, audiences, and main capabilities
- [repo-map](repo-map.md) — directory, guide, and module map
- [architecture](architecture.md) — image variants, version flow, and data flow
- [configuration](configuration.md) — image pins, devcontainer settings, and OpenCode setup
- [testing](testing.md) — source, offline integration, local image, hosted run and registry evidence
- [operations](operations.md) — build, upgrade, startup, push recovery and image migration
- [open-questions](open-questions.md) — verification boundaries, source drift, and unresolved status
- [roadmap](roadmap.md) — planned changes and owner decisions

## Versioned devcontainer releases

**2027-01-01:** [RM-024 delivered](roadmap.md#rm-024). Actions published `v1.0.1` and `v1.0.2` for all
three packages. See [verified digests](testing.md#rm-024-hosted-verification)
and [release selection](../../README.md#selecting-a-release).

Use the [program sequence and working agreement](roadmap.md#versioned-devcontainer-releases)
to select one project. The briefs give prompt authors the decisions, scope
and evidence for each phase.

1. [RM-021 — Commit standards and enforcement](briefs/rm-021-commit-standards.md)
2. [RM-022 — Automated semantic versioning](briefs/rm-022-version-calculation.md)
3. [RM-023 — Container repository restructuring](briefs/rm-023-image-repositories.md)
4. [RM-024 — Continuous release automation](briefs/rm-024-continuous-releases.md) · [Recovery](../../CONTRIBUTING.md#release-activation-and-recovery)
5. [RM-025 — Emergency maintenance releases](briefs/rm-025-emergency-maintenance.md)
6. [RM-026 — Ubuntu 26.04 migration](briefs/rm-026-ubuntu-26-04.md)

_Updated: 2027-01-01_
