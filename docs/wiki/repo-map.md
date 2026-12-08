---
title: Repo Map
type: repo-map
updated: 2026-12-08
confidence: high
---

# Repo Map

| Path | Purpose |
| ---- | ------- |
| `Dockerfile` | Base Ubuntu image and shared development tools |
| `Dockerfile.OpenCode` | Derived image with Node.js and OpenCode v1 |
| `Dockerfile.OpenCode2` | Derived image with standalone OpenCode v2 |
| `Makefile` | Image build/check targets and per-tool version upgrades |
| `README.md` | User-facing tool list, image variants, and development instructions |
| `.devcontainer/` | This repository's devcontainer build, extensions, mounts, and feature lock |
| `.github/workflows/` | GitHub Actions image build, verification, and publication workflow |
| `.opencode/` | OpenCode command configuration |
| `scripts/` | Version updater, v2 volume-copy preparation, and v2 image verifier |
| `tests/` | BATS integration tests and Python/Bash test helpers |
| `docs/` | Design records, requests, plans, and the OpenCode v2 transition runbook |
| `superpowers` | Git submodule pointing to `obra/superpowers`; its files are maintained in that separate repository |
| `opencode.json` | OpenCode plugin and skill source configuration |
| `.tool-versions` | asdf versions used when working in the repository |

The image and version-management relationships are summarized in
[architecture](architecture.md). Test entry points are listed in
[testing](testing.md).

## Source map
- `Dockerfile` — base image recipe
- `Dockerfile.OpenCode` — v1 image recipe
- `Dockerfile.OpenCode2` — v2 image recipe
- `Makefile` — build and upgrade entry points
- `README.md` — project-level user and developer guide
- `.devcontainer/devcontainer.json` — devcontainer build context, selected image, feature, extensions, and volume
- `.devcontainer/devcontainer-lock.json` — locked devcontainer feature resolution
- `.github/workflows/image-build.yaml` — automated image build and publication workflow
- `.opencode/commands/update-devcontainer.md` — OpenCode version-update workflow instructions
- `scripts/` — version, data-copy, and verification scripts
- `tests/` — test suites and support helpers
- `docs/` — project design, request, plan, and transition documentation
- `.gitmodules` — external Superpowers submodule URL and path
- `superpowers` — submodule checkout; source content belongs to the external repository
- `opencode.json` — OpenCode plugin and curated skill configuration
- `.tool-versions` — repository-local asdf version pins

## Confidence / gaps
- Solid: Directory roles and the submodule relationship are grounded in tracked repository paths and configuration.
- Uncertain / to verify: The contents checked out under `superpowers` depend on the submodule commit and are not maintained as ordinary files in this repository.
