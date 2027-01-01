---
title: Open Questions
type: open-questions
updated: 2027-01-01
confidence: high
---

# Open Questions

The two previously listed questions are closed based on the evidence below.

## Recently resolved

- **ARM64 `doctl` runtime smoke check (2026-12-13):** The owner-provided
  terminal output reports `doctl version 2.14.0-release` in a container whose
  `uname -a` identifies the architecture as `aarch64`. The owner also confirms
  regular real DigitalOcean API calls with `doctl` from this image. This
  records the 2.14.0 result. See [U26 verification](testing.md#rm-026-local-verification)
  for the 2.20.0 native binary check.
- **Publication of configured image tags:** The owner confirms the images are
  published by GitHub Actions and regularly uses the published GHCR image across
  a dozen devcontainers with weekly updates. The
  [example workflow run](https://github.com/cwimmer/devcontainer/actions/runs/48426317071)
  reports success on `main` for commit `584e101078c712d94ca131a05a331cb1a6f487f2`
  on 2026-12-09. The workflow configures publication of `latest`, `opencode`,
  and `opencode2` for `linux/amd64` and `linux/arm64`. The question is closed.

## Source map
- `Dockerfile` — `doctl` uses the Linux target architecture on U26; `584e101` used the 2.14.0 amd64 archive.
- `docs/wiki/testing.md` — RM-026 runtime evidence.
- `README.md` — identifies the configured image variants and tags.
- `.github/workflows/image-build.yaml` — historical publication workflow at `584e101`.
- [GitHub Actions run 48426317071](https://github.com/cwimmer/devcontainer/actions/runs/48426317071) — successful example publication run on `main`.
- Owner-provided terminal verification in the conversation (2026-12-13) — `doctl version` output and `uname -a` architecture output from an ARM64 container.

## Confidence / gaps
- Solid: The owner confirms working `doctl` use, including real API calls, and regular use of the published GHCR images. The ARM64 terminal output, successful linked workflow run, and publication configuration corroborate the resolved items.
- Uncertain / to verify: None.
