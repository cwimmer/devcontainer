---
title: Overview
type: overview
updated: 2026-12-12
confidence: high
---

# Overview

This repository builds a reusable Ubuntu-based development container with
common CLI and infrastructure tools. Tool versions are pinned in Dockerfile
build arguments; asdf-managed tools are also exposed through a generated
`.tool-versions`-compatible file for consumers.

Three image recipes serve different environments:

- The base image provides the shared tools.
- The OpenCode v1 image adds Node.js and OpenCode v1.
- The OpenCode v2 image adds standalone OpenCode v2 without Node.js.

The repository also contains Make targets for image builds and upgrades,
automated tests for the recipes and scripts, and the v1-to-v2 persistent-data
transition runbook. See [architecture](architecture.md) for how these parts
connect and [operations](operations.md) for common workflows.
The root [README](../../README.md) starts downstream usage; the
[contributor guide](../../CONTRIBUTING.md) covers developing the images.

## Source map
- `README.md` — downstream image selection, variants, and available tools
- `CONTRIBUTING.md` — image development and validation procedures
- `Dockerfile` — base image recipe and shared tool installation
- `Dockerfile.OpenCode` — OpenCode v1 image recipe
- `Dockerfile.OpenCode2` — OpenCode v2 image recipe
- `Makefile` — image verification and upgrade targets
- `docs/opencode-v2-transition.md` — v1-to-v2 data transition procedures

## Confidence / gaps
- Solid: The image recipes, tool-manager roles, and documented workflows are verified against repository source.
- Uncertain / to verify: Actual published image contents and registry state require external build and registry evidence.
