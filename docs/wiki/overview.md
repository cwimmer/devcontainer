---
title: Overview
type: overview
updated: 2027-01-01
confidence: high
---

# Overview

This repository builds a reusable Ubuntu-based development container with
common CLI and infrastructure tools. Dockerfile build arguments pin selected
tool versions. The image also provides a generated `.tool-versions`-compatible
file for asdf-managed tools.

Main targets Ubuntu 26.04 (`:v2`); `:v1` keeps Ubuntu 24.04. The release
series applies to all three recipes independently of the OpenCode version:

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

The repository uses the [MIT license](../../LICENSE). [REUSE.toml](../../REUSE.toml)
provides repository-wide copyright and license annotations. File-specific
SPDX notices can take precedence. A separate [REUSE check](../../.github/workflows/reuse.yaml)
runs on pushes and pull requests.

## Source map
- `LICENSE` — repository license
- `REUSE.toml` — copyright, license and annotation precedence
- `.github/workflows/reuse.yaml` — standalone compliance check and file-specific SPDX notice
- `README.md` — downstream image selection, variants, and available tools
- `CONTRIBUTING.md` — image development, validation and BATS setup
- `Dockerfile` — base image recipe and shared tool installation
- `Dockerfile.OpenCode` — OpenCode v1 image recipe
- `Dockerfile.OpenCode2` — OpenCode v2 image recipe
- `Makefile` — source and image verification and upgrade targets
- `tests/run-source-tests.sh` — offline source gate
- `tests/integration/test-full-validation.bats` — offline Make build graph checks

## Confidence / gaps
- Solid: The image recipes, tool-manager roles, license metadata and workflow triggers are verified against repository source.
- Uncertain / to verify: Actual published image contents and registry state require external build and registry evidence.
