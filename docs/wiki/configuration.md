---
title: Configuration
type: configuration
updated: 2026-12-08
confidence: high
---

# Configuration

## Image and tool versions

The Dockerfile `ARG` declarations are the build-time version pins. The base
recipe installs asdf-managed tools and emits their matching versions to
`/usr/local/share/asdf-tool-versions`; the repository's `.tool-versions` file
also pins tools for local development. The README describes how consumers can
symlink the generated file into a project or their home directory.

Image tags and recipes:

| Variant | Recipe | Tag |
| ------- | ------ | --- |
| Base | `Dockerfile` | `ghcr.io/cwimmer/devcontainer:latest` |
| OpenCode v1 | `Dockerfile.OpenCode` | `ghcr.io/cwimmer/devcontainer:opencode` |
| OpenCode v2 | `Dockerfile.OpenCode2` | `ghcr.io/cwimmer/devcontainer:opencode2` |

The v1 recipe includes Node.js; the v2 recipe is standalone and does not.
The OpenCode version pins are independent.

## Devcontainer and OpenCode

`.devcontainer/devcontainer.json` builds from `Dockerfile.OpenCode2`, adds the
Docker-in-Docker feature, configures VS Code extensions, and mounts
`devcontainer-opencode2-data` at `/root/.local/share/opencode`. The matching
feature lock file records its resolved version and digest.

`opencode.json` configures the Superpowers plugin and a curated skill source.
`superpowers` is also recorded as a Git submodule in `.gitmodules`; it is an
external repository checkout, not source maintained in this project.

## Source map
- `Dockerfile` — base tool version pins and asdf installation
- `Dockerfile.OpenCode` — Node.js and OpenCode v1 pins
- `Dockerfile.OpenCode2` — OpenCode v2 pin
- `.tool-versions` — repository-local asdf tool versions
- `README.md` — image tags and consumer use of generated asdf defaults
- `.devcontainer/devcontainer.json` — selected recipe, feature, extensions, and data mount
- `.devcontainer/devcontainer-lock.json` — locked feature version and digest
- `opencode.json` — plugin and skill sources
- `.gitmodules` — Superpowers submodule source

## Confidence / gaps
- Solid: Checked-in pins, configured image selection, mounts, and plugin sources are directly verified.
- Uncertain / to verify: A configured image tag or plugin URL does not establish availability or successful publication at runtime.
