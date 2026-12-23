---
title: Open Questions
type: open-questions
updated: 2026-12-23
confidence: high
---

# Open Questions

The two previously listed questions are closed based on the evidence below.

## Recently resolved

- **ARM64 `doctl` runtime smoke check (2026-12-13):** The owner-provided
  terminal output reports `doctl version 2.14.0-release` in a container whose
  `uname -a` identifies the architecture as `aarch64`. The owner also confirms
  regular real DigitalOcean API calls with `doctl` from this image. This
  records the 2.14.0 result; the current 2.20.0 pin was not exercised in that check.
- **Publication of configured image tags:** The owner confirms the images are
  published by GitHub Actions and regularly uses the published GHCR image across
  a dozen devcontainers with weekly updates. The
  [example workflow run](https://github.com/cwimmer/devcontainer/actions/runs/48426317071)
  reports success on `main` for commit `584e101078c712d94ca131a05a331cb1a6f487f2`
  on 2026-12-09. The workflow configures publication of `latest`, `opencode`,
  and `opencode2` for `linux/amd64` and `linux/arm64`. The question is closed.

## Source map
- `Dockerfile` — `doctl` remains pinned separately from the asdf tools and uses the Linux amd64 archive; local Git history at `584e101` shows the 2.14.0 pin.
- `README.md` — identifies the configured image variants and tags.
- `.github/workflows/image-build.yaml` — configures multi-architecture publication of all three image tags on `main`.
- [GitHub Actions run 48426317071](https://github.com/cwimmer/devcontainer/actions/runs/48426317071) — successful example publication run on `main`.
- Owner-provided terminal verification in the conversation (2026-12-13) — `doctl version` output and `uname -a` architecture output from an ARM64 container.

## Confidence / gaps
- Solid: The owner confirms working `doctl` use, including real API calls, and regular use of the published GHCR images. The ARM64 terminal output, successful linked workflow run, and publication configuration corroborate the resolved items.
- Uncertain / to verify: None.
