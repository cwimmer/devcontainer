---
title: Testing
type: testing
updated: 2026-12-08
confidence: high
---

# Testing

## BATS suite

The supported test runner is `tests/run-bats.sh`. It installs the pinned,
test-only Python dependencies from `tests/requirements.txt` into a temporary
directory, runs Ruff lint and format checks over Python helpers, then invokes
BATS. Package-index access is required for dependency installation.

Run one suite or all four from the repository root:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats
bash tests/run-bats.sh tests/test-bats-support.bats tests/test-gh-support.bats tests/test-opencode-support.bats tests/test-file-support.bats
```

The BATS tests cover installed tools, update targets, version updater behavior,
OpenCode image checks, data-copy safety, and repository devcontainer
configuration. Python helpers hold semantic assertions for Docker-call logs,
workflow configuration, and complex test fixtures. Many scenarios use mocked
Docker and curl commands; they test orchestration and error handling without
accessing a Docker daemon or remote APIs.

## Image checks

`make test`, `make test_opencode`, and `make test_opencode2` build for
`linux/amd64` and `linux/arm64`, then load and runtime-check the host-native
image. Their `test_native*` counterparts build only for the host platform.
Derived-image targets also run the base target as a prerequisite. The v2
targets call `scripts/verify-opencode2.sh`, which compares the runtime-reported
OpenCode version with the `Dockerfile.OpenCode2` pin.

These checks establish only the local build/runtime results they execute. A
multi-platform build does not runtime-test the non-native architecture; remote
workflow execution and registry publication need separate evidence.

## Source map
- `README.md` — supported test commands and verification scope
- `Makefile` — local image build and runtime-check targets
- `tests/run-bats.sh` — pinned dependencies, Ruff checks, and BATS invocation
- `tests/requirements.txt` — test-only Python dependency pins
- `tests/test-bats-support.bats` — BATS tool and asdf wiring checks
- `tests/test-gh-support.bats` — GitHub CLI installation and upgrade checks
- `tests/test-file-support.bats` — `file` command checks
- `tests/test-opencode-support.bats` — updater, image, data-copy, and devcontainer integration checks
- `tests/test_opencode_helpers.py` — Python helper regressions
- `tests/test_helper/` — fixture setup and semantic assertion helpers
- `scripts/verify-opencode2.sh` — v2 runtime pin check
- `.github/workflows/image-build.yaml` — CI test and image verification sequence

## Confidence / gaps
- Solid: The documented local commands, pinned test dependencies, and test responsibilities match repository source.
- Uncertain / to verify: No test or CI command was run while creating this wiki; current remote CI status is not available from checked-in files.
