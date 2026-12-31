---
title: Repo Map
type: repo-map
updated: 2026-12-31
confidence: high
---

# Repo Map

| Path | Purpose |
| ---- | ------- |
| `Dockerfile` | Base Ubuntu image and shared development tools |
| `Dockerfile.OpenCode` | Derived image with Node.js and OpenCode v1 |
| `Dockerfile.OpenCode2` | Derived image with standalone OpenCode v2 |
| `Makefile` | Startup (`make install-dev-tools`), image builds, validation and upgrades |
| `README.md` | Downstream image selection, tool list, and asdf defaults |
| `CONTRIBUTING.md` | Image development setup, validation, and maintenance |
| `.devcontainer/` | Devcontainer build, automatic startup setup, extensions, mounts, and feature lock |
| `.github/workflows/` | Image validation and publication, plus a separate REUSE compliance check |
| `LICENSE`, `LICENSES/`, `REUSE.toml` | MIT license, SPDX license texts and repository-wide annotations |
| `.github/actions/native-image/` | Composite action for one architecture: build, verify, and stage trusted results |
| `.opencode/` | OpenCode command configuration |
| `scripts/` | Remote update-and-test driver, v2 verification, image prerequisites, BATS and workflow parser setup |
| `scripts/ci/` | Native image builds, OCI identity checks, registry staging, and release promotion |
| [Edition mapping](../../scripts/ci/editions.sh) | Edition IDs, recipes, primary and legacy destinations, and promotion order |
| `updatecli.d/` | Native tool-version discovery and pin-update manifests |
| `tests/` | BATS source, offline integration and image runtime tests with Bash and Go helpers |
| `tests/integration/` | Native CI, installed hooks, push histories and release publication via `make test_integration` |
| `tests/runtime/` | Base image checks and the [OpenSSH algorithm tests](../../tests/runtime/test-ssh-pqc.bats) skipped pending [RM-027](roadmap.md#rm-027) |
| `docs/` | Design records, requests, plans, and the repository wiki |
| `superpowers` | Git submodule pointing to `obra/superpowers`; its files are maintained in that separate repository |
| `opencode.json` | OpenCode plugin and skill source configuration |
| `AGENTS.md` | Repository-wide OpenCode conventions and wiki workflow guidance |
| `.tool-versions` | Tracked symlink to the image's `/usr/local/share/asdf-tool-versions` |
| [Hook configuration](../../.pre-commit-config.yaml) | Source and lint checks at `pre-commit`; message validation at `commit-msg` |
| [Message validator](../../scripts/validate-commit-message.sh) | Shared subject and release declaration rules |
| [Push driver](../../scripts/ci/validate-push.sh) | Validates stored messages through the shared [range reader](../../scripts/ci/push-range.sh) |
| [Readiness](../../scripts/ci/release-prepare.sh) | Reconciles push history, verified artifacts and registry state |
| [Publisher](../../scripts/ci/release-publish.sh) | Verifies registry updates before Git completion |
| [Recovery](../../scripts/ci/recover-release.sh) | Inspects, archives, resumes and replays an original run |
| [Version calculator](../../scripts/ci/version-preview.sh) | Reads JSON offline and checks [release history](../../scripts/ci/release-history.sh) |
| [Preview suite](../../tests/test-version-preview-support.bats) | Exercises disposable histories and real `svu` increments |

The image and version-management relationships are summarized in
[architecture](architecture.md). Test entry points are listed in
[testing](testing.md).

## Source map
- `docs/wiki/roadmap.md` — RM-027 OpenSSH upgrade criteria
- `Dockerfile` — base image recipe
- `Dockerfile.OpenCode` — v1 image recipe
- `Dockerfile.OpenCode2` — v2 image recipe
- `Makefile` — startup, build and upgrade entry points
- `LICENSE` — MIT license
- `LICENSES/MIT.txt` — MIT license text for REUSE
- `LICENSES/CC0-1.0.txt` — license text for the REUSE workflow
- `REUSE.toml` — repository-wide SPDX annotations
- `README.md` — downstream image and tool guide
- `CONTRIBUTING.md` — contributor setup, validation, and maintenance procedures
- `.devcontainer/devcontainer.json` — build context, selected image, startup command, feature, extensions and volume
- `.devcontainer/devcontainer-lock.json` — locked devcontainer feature resolution
- `.github/workflows/image-build.yaml` — automated image build and publication workflow
- `.github/workflows/reuse.yaml` — standalone compliance check
- `.github/actions/native-image/action.yml` — per-architecture validation and trusted staging
- `scripts/ci/native.sh` — verifies the base before building both variants in parallel
- `scripts/ci/identity.sh` — local image identity and base ancestry checks
- `scripts/ci/editions.sh` — fixed edition mapping shared by native staging and release
- `scripts/ci/registry.sh` — per-package digest staging and graph readback
- `scripts/ci/release-publish.sh` — promotion, verification and reporting
- `scripts/ci/recover-release.sh` — exclusive owner recovery
- `scripts/ci/release.jq` — six-record contract and deterministic index assembly
- `.opencode/commands/update-devcontainer.md` — OpenCode version-update workflow instructions
- `updatecli.d/` — native tool-version discovery and pin updates through Make, including `yq.yaml` for stable v4
- `scripts/verify-opencode2.sh` — local v2 image verification
- `scripts/bats-tools.sh` — BATS setup and independent cache and installation checks
- `scripts/ci/workflow-parser.sh` — separate workflow parser setup and check
- `tests/run-bats.sh` — focused source-test wrapper
- `tests/run-source-tests.sh` — separate offline source and integration selections
- `tests/run-image-tests.sh` — discovers `tests/runtime/*.bats` in the built base image
- `tests/runtime/test-base-runtime.bats` — prerequisites, BATS and helpers, gh package pin, file identification, Python tools, Updatecli, yq and Runner.Server
- `tests/runtime/test-ssh-pqc.bats` — OpenSSH key exchange and signature algorithm checks
- `tests/test-runner-server-support.bats` — Runner.Server package and probe fixtures
- `tests/test_helper/runner-server-package.bash` — shared Runner.Server package verification
- `tests/test_helper/runner-server-go.bash` — offline native Go commands for Runner.Server
- `tests/test_helper/runner-server-http.go` — one bounded connection-data request
- `tests/test_helper/runner-server-http_test.go` — loopback response and deadline fixtures
- `tests/test_helper/runner-server-probe.go` — Runner.Server command, startup retries, and cleanup
- `tests/test_helper/runner-server-probe_test.go` — offline lifecycle scenarios with real subprocesses
- `scripts/image-prerequisites.sh` — shared startup and runtime prerequisite gate
- `scripts/pre-commit-version.sh` — Dockerfile pin reader for startup and CI
- `tests/test-container-startup-support.bats` — disposable-checkout startup scenarios
- `tests/test-validation-hooks-support.bats` — direct validator and parser checks
- `tests/integration/test-validation-hooks.bats` — staged changes, installed hooks and push histories
- `tests/integration/test-release.bats` — publication smoke test
- `scripts/update-devcontainer.sh` — deterministic remote update-and-test driver
- `tests/test-remote-update-support.bats` — offline remote sequence and failure propagation
- `tests/test-bats-support.bats` — BATS wiring, standalone setup and independent focused runner selection
- `tests/test_helper/bats-tools.bash` — isolated BATS provisioning fixtures
- `tests/test-opencode-support.bats` — image recipes and ordered image and verifier call traces
- `tests/test-updatecli-support.bats` — Updatecli executable selection, upgrade routes and native policies
- `tests/test-full-validation-support.bats` — full Make dependency and failure checks in an isolated checkout
- `tests/test-devcontainer-support.bats` — dedicated devcontainer configuration and lock suite
- `tests/test_helper/devcontainer-contract.jq` — v2 configuration and lock contract
- `tests/test-source-runner-support.bats` — source selection, stage failures, and offline runner boundaries
- `tests/test_helper/source-runner.bash` — shared disposable runner fixture
- `tests/test_helper/common.bash` — shared repository-root setup
- `tests/test_helper/github-latest-updatecli.bash` — GitHub and PyPI JSON fixtures and Updatecli argument recorder
- `tests/test_helper/aggregate-updatecli.bash` — sequential aggregate upgrade fixtures
- `tests/test_helper/image-build.bash` — shared image fixture, expected calls, and jq trace comparison
- `tests/test_helper/image-docker.bash` — Docker recorder for OpenCode and full-validation BATS
- `tests/test_helper/native-workflow.jq` — CI workflow semantic assertions
- `tests/test-native-ci-support.bats` — workflow, tooling and edition contracts
- `tests/integration/test-native-ci.bats` — OCI identity, native build and registry simulations
- `docs/requests/additional-tools.md` — example project request record
- `docs/superpowers/specs/2026-10-15-opencode-v2-devcontainer-design.md` — v2 devcontainer design record
- `docs/superpowers/plans/2026-10-15-opencode-v2-devcontainer.md` — corresponding implementation plan
- `.gitmodules` — external Superpowers submodule URL and path
- `superpowers` — submodule checkout; source content belongs to the external repository
- `opencode.json` — OpenCode plugin and curated skill configuration
- `AGENTS.md` — repository instructions and wiki workflow references
- `.tool-versions` — symlink to the generated asdf defaults
- `.pre-commit-config.yaml` — hook installation and stages
- `scripts/validate-commit-message.sh` — message policy
- `scripts/ci/validate-push.sh` — push history and validation
- `scripts/ci/push-range.sh` — shared all-parent walk
- `scripts/ci/release-prepare.sh` — readiness and admission
- `scripts/ci/release-artifacts.sh` — immutable archive verification
- `scripts/ci/release-inventory.sh` — Git and registry inventory
- `scripts/ci/release-evidence.sh` — push order and authority
- `scripts/ci/version-preview.sh` — offline CLI
- `scripts/ci/release-history.sh` — tag inventory, lineage and completion
- `tests/test-version-preview-support.bats` — preview contract
- `tests/test_helper/version-preview.bash` — disposable preview fixtures

## Confidence / gaps
- Solid: Directory roles and the submodule relationship are grounded in tracked repository paths and configuration.
- Uncertain / to verify: The contents checked out under `superpowers` depend on the submodule commit and are not maintained as ordinary files in this repository.
