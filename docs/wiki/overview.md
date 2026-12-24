---
title: Overview
type: overview
updated: 2026-12-24
confidence: high
---

# Overview

This repository builds a reusable Ubuntu-based development container with
common CLI and infrastructure tools. Dockerfile build arguments pin selected
tool versions. The image also provides a generated `.tool-versions`-compatible
file for asdf-managed tools.

Three image recipes serve different environments:

- The base recipe installs shared tools, including `reuse` for checking license
  and copyright information and asdf-managed mikefarah/yq v4.
- The OpenCode v1 image adds Node.js and OpenCode v1.
- The OpenCode v2 image adds standalone OpenCode v2 without Node.js.

The repository also contains Make targets for image builds and upgrades. The
[test workflow](testing.md) checks the full Make graph offline and runs runtime
checks separately against built images. See [architecture](architecture.md) for
how these parts connect and [operations](operations.md) for common workflows.
The root [README](../../README.md) starts downstream usage; the
[contributor guide](../../CONTRIBUTING.md) covers developing the images and
[BATS setup and recovery](../../CONTRIBUTING.md#standalone-bats-setup-and-check).

## Source map
- `README.md` — downstream image selection, variants, and available tools
- `CONTRIBUTING.md` — image development, validation and BATS setup
- `Dockerfile` — base image recipe and shared tool installation
- `Dockerfile.OpenCode` — OpenCode v1 image recipe
- `Dockerfile.OpenCode2` — OpenCode v2 image recipe
- `Makefile` — source and image verification and upgrade targets
- `tests/run-source-tests.sh` — offline source gate
- `tests/test-full-validation-support.bats` — offline Make build graph checks

## Confidence / gaps
- Solid: The image recipes, tool-manager roles, and documented workflows are verified against repository source.
- Uncertain / to verify: Actual published image contents and registry state require external build and registry evidence.
