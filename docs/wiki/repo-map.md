---
title: Repo Map
type: repo-map
updated: 2026-12-19
confidence: high
---

# Repo Map

| Path | Purpose |
| ---- | ------- |
| `Dockerfile` | Base Ubuntu image and shared development tools |
| `Dockerfile.OpenCode` | Derived image with Node.js and OpenCode v1 |
| `Dockerfile.OpenCode2` | Derived image with standalone OpenCode v2 |
| `Makefile` | Image build/check targets and per-tool version upgrades |
| `README.md` | Downstream image selection, tool list, and asdf defaults |
| `CONTRIBUTING.md` | Image development setup, validation, and maintenance |
| `.devcontainer/` | Devcontainer build, automatic startup setup, extensions, mounts, and feature lock |
| `.github/workflows/` | GitHub Actions image build, verification, and publication workflow |
| `.opencode/` | OpenCode command configuration |
| `scripts/` | Version updater, v2 volume-copy preparation, and v2 image verifier |
| `tests/` | BATS integration tests and Python/Bash test helpers |
| `docs/` | Design records, requests, plans, and the repository wiki |
| `superpowers` | Git submodule pointing to `obra/superpowers`; its files are maintained in that separate repository |
| `opencode.json` | OpenCode plugin and skill source configuration |
| `AGENTS.md` | Repository-wide OpenCode conventions and wiki workflow guidance |
| `.tool-versions` | asdf versions used when working in the repository |
| `.pre-commit-config.yaml` | Pinned lint hooks and always-run source test gate |

The image and version-management relationships are summarized in
[architecture](architecture.md). Test entry points are listed in
[testing](testing.md).

## Source map
- `Dockerfile` — base image recipe
- `Dockerfile.OpenCode` — v1 image recipe
- `Dockerfile.OpenCode2` — v2 image recipe
- `Makefile` — build and upgrade entry points
- `README.md` — downstream image and tool guide
- `CONTRIBUTING.md` — contributor setup, validation, and maintenance procedures
- `.devcontainer/devcontainer.json` — devcontainer build context, selected image, feature, extensions, and volume
- `.devcontainer/post-start.sh` — startup prerequisite, dependency, and hook setup
- `.devcontainer/devcontainer-lock.json` — locked devcontainer feature resolution
- `.github/workflows/image-build.yaml` — automated image build and publication workflow
- `.opencode/commands/update-devcontainer.md` — OpenCode version-update workflow instructions
- `scripts/update-versions.sh` — tool-version discovery and pin updates
- `scripts/prepare-opencode2-data.sh` — standalone volume-copy preparation
- `scripts/verify-opencode2.sh` — local v2 image verification
- `tests/run-bats.sh` — focused source-test wrapper
- `tests/run-source-tests.sh` — offline host source/unit/mock gate
- `tests/run-image-tests.sh` — built-base-image runtime BATS entry point
- `tests/runtime/test-base-runtime.bats` — actual file-command runtime checks
- `tests/test_helper/runner_server_runtime.py` — Runner.Server release identity and bounded startup checks
- `tests/test_runner_server_runtime.py` — runtime-helper offline regressions
- `tests/test_helper/test_environment.py` — pinned test setup and reusable cache
- `tests/test_container_setup.py` — startup and image setup regressions
- `tests/test_validation_contracts.py` — source/full/remote/configuration contracts
- `tests/test_validation_environment.py` — dependency setup/cache regressions
- `tests/test_validation_hooks.py` — staged-change/commit-gate regressions
- `scripts/update-devcontainer.sh` — deterministic remote update-and-test driver
- `tests/test-bats-support.bats` — BATS wiring checks
- `tests/test-gh-support.bats` — GitHub CLI installation checks
- `tests/test-file-support.bats` — file-command README contract
- `tests/test-opencode-support.bats` — updater, image, volume-copy, and configuration integration checks
- `tests/test-devcontainer-support.bats` — dedicated devcontainer configuration and lock suite
- `tests/test_helper/devcontainer-contract.jq` — v2 configuration and lock contract
- `tests/test_opencode_helpers.py` — Python helper regressions
- `tests/test_helper/common.bash` — shared repository-root setup
- `tests/test_helper/updater.bash` — version-updater fixture setup
- `tests/test_helper/updater-curl.bash` — mocked version-discovery responses
- `tests/test_helper/image-build.bash` — image-build fixture setup and assertion entry points
- `tests/test_helper/image-docker.py` — image-check Docker mock
- `tests/test_helper/image_assertions.py` — image-check semantic assertions
- `tests/test_helper/workflow_assertions.py` — CI workflow semantic assertions
- `tests/test_helper/data-copy.bash` — volume-copy fixture setup
- `tests/test_helper/data-copy-docker.py` — volume-copy Docker mock
- `tests/test_helper/data_copy_assertions.py` — volume-copy and configuration assertions
- `docs/requests/additional-tools.md` — example project request record
- `docs/superpowers/specs/2026-10-15-opencode-v2-devcontainer-design.md` — v2 devcontainer design record
- `docs/superpowers/plans/2026-10-15-opencode-v2-devcontainer.md` — corresponding implementation plan
- `.gitmodules` — external Superpowers submodule URL and path
- `superpowers` — submodule checkout; source content belongs to the external repository
- `opencode.json` — OpenCode plugin and curated skill configuration
- `AGENTS.md` — repository instructions and wiki workflow references
- `.tool-versions` — repository-local asdf version pins
- `.pre-commit-config.yaml` — contributor quality-gate configuration

## Confidence / gaps
- Solid: Directory roles and the submodule relationship are grounded in tracked repository paths and configuration.
- Uncertain / to verify: The contents checked out under `superpowers` depend on the submodule commit and are not maintained as ordinary files in this repository.
