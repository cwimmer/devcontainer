---
description: Weekly update of the Devcontainer
name: update-devcontainer
model: github-copilot/gpt-6-luna
---
# Update Devcontainer Image

## Task

- Update devcontainer image versions across `Dockerfile` (base tools),
  `Dockerfile.OpenCode` (Node.js plus OpenCode v1), and `Dockerfile.OpenCode2`
  (standalone OpenCode v2).
- Use `make upgrade`, which updates base tools and stable OpenCode 1.x and 2.x.
- Treat OpenCode v1 and v2 as independent upgrades. `make upgrade-opencode`
  updates v1 only; `make upgrade-opencode2` updates v2 only. Node.js continues
  to target v1 only. The updater uses canonical stable versions and does not
  cross OpenCode major versions.

## Expected flow

1. On this capable remote machine, run `bash scripts/update-devcontainer.sh`.
   Allow at least 60 minutes for the aggregate command (at least 20 minutes per
   image). It first runs `make pre-commit` to refresh pinned hook versions, then
   runs `make upgrade`. It stages `Dockerfile`, `Dockerfile.OpenCode`,
   `Dockerfile.OpenCode2`, and `.pre-commit-config.yaml`, inspects the checkout
   with `git status --short` and `git diff HEAD`, explicitly refreshes host test
   dependencies with `make setup_tests`, then runs `make test_all`.
2. Full validation is mandatory even when no pins or Dockerfiles changed.
   Never stop early because the updater reports "no changes".
3. `make test_all` runs all configured lint hooks and source-only tests first,
   then builds base, OpenCode v1, and OpenCode v2 for both `linux/amd64` and
   `linux/arm64` and checks each host-native image. Do not substitute source-only
   checks or native-only builds for this gate.
4. Any failed, unavailable, timed-out, or skipped required check makes validation
   failed or incomplete. Report the command output and do not claim success.
   A successful pin update alone is not successful validation.
5. Report updated tools and versions, identifying `opencode` as v1 and
   `opencode2` as v2. Record `uname -m` and report lint/source, base, v1, and v2
   build/runtime outcomes separately. "No changes" is a successful result only
   after full validation succeeds. Native checks do not establish runtime
   evidence for the other architecture.
6. The derived-image targets separately build/check the checkout's base as a
   prerequisite, but that local image does not supply the derived build's base.
   The v2 build resolves `ghcr.io/cwimmer/devcontainer:latest` from the
   published registry image. The configured v2 destination is
   `ghcr.io/cwimmer/devcontainer:opencode2`; configured destination is not
   evidence that publication succeeded.
7. Report per-image local tests/builds/runtime results, including failures and
   skipped checks. Keep local evidence separate from workflow/CI evidence and
   registry publication evidence. Report remote CI execution as unverified
   unless observed; publication requires successful main-branch workflow
   evidence and a registry manifest showing both architectures. Do not trigger
   workflows, publish, or push to obtain evidence.

## Context

- Repo: `cwimmer/devcontainer`
- `Makefile` defines `upgrade`, `upgrade-opencode`, `upgrade-opencode2`, and
  six base/v1/v2 native and multi-platform verification targets.
- `upgrade` iterates the individual Updatecli targets sequentially, including
  under parallel Make, and stops on the first failure without rolling back
  earlier successful edits.
- `make upgrade` remains pin-only and does not run tests. The remote driver and
  commit hook provide separate validation gates.
- Image tags are `latest` (base), `opencode` (v1), and `opencode2` (v2).
- Derived v2 builds resolve the published `latest` base; their base prerequisite
  independently verifies the local base image and does not supply it to that
  build.

## Notes

- Keep the final summary short and actionable.
- Set a timeout of at least 60 minutes for the aggregate remote driver; a harness
  timeout before all checks finish must be reported as incomplete.
