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

## Contributor quality gates

`.pre-commit-config.yaml` configures strict yamllint, ShellCheck (including
shell scripts and BATS files), actionlint, and Ruff lint/format hooks for the
Python test helpers. With pre-commit installed, run the configured hooks without
intentionally updating their pinned versions:

```sh
pre-commit run --all-files
```

`make pre-commit` is a setup-and-refresh workflow: it runs `pre-commit install`,
`pre-commit autoupdate`, and then `pre-commit run --all-files`. Unlike a check-only
invocation, it can update hook revisions in `.pre-commit-config.yaml` and installs
Git hooks. Review those changes before committing. These hooks cover more
linters than `tests/run-bats.sh`, whose lint gates are Ruff checks only.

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

**Known ARM64 verification gap:** `Dockerfile` downloads and installs a
`doctl-…-linux-amd64.tar.gz` archive unconditionally, including for ARM64 builds.
The checked-in suites exercise doctl version updating but do not run
`doctl --version`. Consequently, a successful ARM64 build does not establish
that its doctl binary is native or usable. Inspect the installed binary and
runtime-check doctl on ARM64 before claiming tool parity; see
[open-questions](open-questions.md).

## Source map
- `README.md` — supported test commands and verification scope
- `Makefile` — local image build and runtime-check targets
- `.pre-commit-config.yaml` — configured lint hooks and their pinned revisions
- `Dockerfile` — architecture-specific doctl archive selection
- `tests/run-bats.sh` — pinned dependencies, Ruff checks, and BATS invocation
- `tests/requirements.txt` — test-only Python dependency pins
- `tests/test-bats-support.bats` — BATS tool and asdf wiring checks
- `tests/test-gh-support.bats` — GitHub CLI installation and upgrade checks
- `tests/test-file-support.bats` — `file` command checks
- `tests/test-opencode-support.bats` — updater, image, data-copy, and devcontainer integration checks
- `tests/test_opencode_helpers.py` — Python helper regressions
- `tests/test_helper/common.bash` — repository-root resolution for BATS suites
- `tests/test_helper/updater.bash` — isolated version-updater fixtures
- `tests/test_helper/updater-curl.bash` — mocked version-discovery responses
- `tests/test_helper/image-build.bash` — image-build fixtures and assertion entry points
- `tests/test_helper/image-docker.py` — mocked Docker behavior for image checks
- `tests/test_helper/image_assertions.py` — semantic image-build and verifier call assertions
- `tests/test_helper/workflow_assertions.py` — semantic CI workflow assertions
- `tests/test_helper/data-copy.bash` — isolated volume-copy fixtures
- `tests/test_helper/data-copy-docker.py` — mocked Docker behavior for volume-copy checks
- `tests/test_helper/data_copy_assertions.py` — data-copy and devcontainer configuration assertions
- `scripts/verify-opencode2.sh` — v2 runtime pin check
- `.github/workflows/image-build.yaml` — CI test and image verification sequence

## Confidence / gaps
- Solid: The documented local commands, pinned test dependencies, hook configuration, and test responsibilities match repository source. The doctl archive is explicitly amd64-specific, and the checked-in tests contain no doctl runtime check.
- Uncertain / to verify: No test suite, lint hook, or image build was run for this documentation correction; current remote CI status is not available from checked-in files. ARM64 doctl functionality remains unverified.
