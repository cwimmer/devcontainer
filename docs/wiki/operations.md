---
title: Operations
type: operations
updated: 2026-12-30
confidence: high
---

# Operations

## Build and verify images

The [contributor build guide](../../CONTRIBUTING.md#image-builds-and-full-validation)
owns the Make commands for multi-platform, host-native, and complete validation.
Multi-platform targets build both supported platforms but runtime-check only the
locally loaded host-native image. Derived-image targets independently build/check
the base as a prerequisite but resolve their base from the published `latest`
image. Make tags the loaded images with the three primary references.
Full validation clears inherited pre-commit skips and never publishes.
The focused OpenCode source suite checks the six targets and the standalone
v2 verifier with a Bash recorder, including the last attempted Docker call
after an injected failure. The full-validation suite reuses the recorder to
check that serial and parallel `test_all` gate Docker work on source success
and share the base checks between the variants.

## Upgrade pinned tools

Run `bash tests/run-bats.sh tests/test-updatecli-support.bats` for offline
upgrade checks, including aggregate order and retained edits on failure.

The [contributor maintenance guide](../../CONTRIBUTING.md#tool-version-maintenance)
owns version update and check-only commands. Upgrade targets remain pin-only:
they do not refresh hooks, stage files, set up tests, run tests, or build images.
All individual targets use Updatecli manifests. `make upgrade-svu` updates
`SVU_VERSION` from the latest `caarlos0/svu` release. `make upgrade` iterates
the explicit individual-target list sequentially, even under `make -j`, and
inherits their selection policies, including GitHub Latest stable 2.x for
OpenCode v2 and GitHub Latest stable v4 for mikefarah/yq. `make upgrade-yq`
edits only `YQ_VERSION` and rejects a newer major without searching release
history. The aggregate stops at the first failed target without attempting later
targets or rolling back earlier edits. No Make upgrade route creates or
modifies backups. Make targets and native manifest previews are the supported
upgrade interfaces; there is no separate Bash updater.

`make upgrade-pre-commit` and `make upgrade-reuse` select the current
non-yanked numeric `major.minor.patch` release from PyPI. Each updates
one pipx pin. `make pre-commit` remains the separate hook maintenance command.
See the [preview commands](../../CONTRIBUTING.md#tool-version-maintenance).

The [contributor setup guide](../../CONTRIBUTING.md#development-setup-and-git-hooks)
explains how `make install-dev-tools` provisions dependencies and installs
`pre-commit` and `commit-msg` on each container start. Follow the
[commit rules](../../CONTRIBUTING.md#commit-messages) even for empty or
docs-only commits. The [source hook](testing.md#source-and-commit-gate)
runs once for matching staged paths without building or testing images. Base image changes reach
the configured container only after the updated base has been published.
Restarting repairs the source BATS cache and the separate workflow
parser. Manual recovery is `make setup_tests` followed by
`bash scripts/ci/workflow-parser.sh setup`.

To check or provision the BATS tools directly, follow the
[standalone setup and check guide](../../CONTRIBUTING.md#standalone-bats-setup-and-check).
Its offline `check` diagnoses a missing or damaged cache. Explicit `setup`
reuses matching installed tools offline and fetches only unresolved pins.
Run `bash scripts/bats-tools.sh check-installed` to diagnose the image
independently of the cache. Rebuild with a corrected base if the installation
itself needs repair.

The remote driver first refreshes pinned pre-commit hooks, then updates image
pins. It stages the three Dockerfiles and `.pre-commit-config.yaml`, inspects
the complete staged and unstaged diff, refreshes source dependencies, and runs
full validation even when pins are unchanged. Any failed stage stops the driver
before it runs later commands.

## CI and publication

The image workflow runs on pushes and pull requests targeting `main`,
and supports manual dispatch. The `source` job runs
`env -u SKIP pre-commit run --all-files` independently of native builds.
This checks files only. After successful checkout, non-cancelled pushes
also run the [push driver](../../scripts/ci/validate-push.sh) even after
setup or file failures. Use the [two-SHA preflight and recovery guide](../../CONTRIBUTING.md#push-preflight-and-recovery).
Rerunning a failed push rechecks its original range. Preserve public history
and push a compliant follow-up documenting the problem and any fix. Its new
range excludes the rejected ancestor, whose changes can still be published.

For `main` pushes and reruns, inspect **Preview image version** in `source`.
The [adapter](../../scripts/ci/preview-push.sh) reports `validation_failed`
without querying tags after rejection. For discovery or history errors,
check remote availability, the original push tips and full local tags;
repeat the [offline calculation](../../CONTRIBUTING.md#image-version-preview).
Only this summary step tolerates failure. Host provisioning (including
the `svu` 3.4.4 checksum and version checks) and file tests remain required.
A proposal assumes successful checks and builds; it cannot activate U24
versioning or change a release decision. Dispatches and PRs omit previews.

PRs and dispatches skip message checks. Only trusted `cwimmer/devcontainer`
main pushes and main dispatches can write. A dispatch on current `main`
overrides message checks even for a rejected SHA, while retaining the other
publication gates. Manual runs bypass cache imports by default; set
`fresh=false` for a warm run. Each trusted native runner stages verified
graphs by digest separately in each destination before emitting its artifact.
Staging can happen while file checks run. A failed, skipped or cancelled
`source` job prevents aggregate success and blocks tag promotion.

The `native-image-release` queue serializes promotion. The release checks
the six records and input graphs and inspects all five references before any
write. A newer main SHA or a newer run for this SHA on any reference
supersedes the release. The five tag updates are not atomic. Use the summary
to identify changed, unchanged, pending and uncertain references, and use
**Re-run failed jobs** for a release-only failure with retained artifacts.
Require a new authorized verified build if the artifacts or verified inputs
are gone.

Before first publication, check the package inventory and legacy anonymous
pulls. A new package may start private; confirm linkage, grants and consumer
pulls separately. The [rollout checklist](../../CONTRIBUTING.md#image-repository-rollout-checklist)
gives the gates for announcing the new references and
[Testing](testing.md#rm-023-local-verification--2026-12-30) records local evidence.

The [REUSE workflow](../../.github/workflows/reuse.yaml) runs `fsfe/reuse-action@v6`
on pushes and pull requests without a branch filter. Check its result separately:
the image workflow does not require it for publication. From the checkout
root in the development container, run `reuse --version` and `reuse lint`.
Use the Dockerfile-pinned CLI: older installations such as REUSE 2.1.0
can miss the repository-wide annotations in `REUSE.toml`.

## Source map
- `CONTRIBUTING.md` — build, upgrade, and development setup guidance
- `Makefile` — startup, image build/check and upgrade commands
- `Dockerfile` — installed REUSE CLI
- `REUSE.toml` — repository license annotations
- `Dockerfile.OpenCode2` — v2 version pin used for runtime verification
- `updatecli.d/` — direct tool pin upgrade manifests
- `updatecli.d/svu.yaml` — GitHub Latest source and Dockerfile pin for svu
- `updatecli.d/yq.yaml` — yq stable-v4 selection and Dockerfile target
- `updatecli.d/pre-commit.yaml` — PyPI pre-commit release and CLI pin
- `updatecli.d/reuse.yaml` — PyPI REUSE release and CLI pin
- `tests/test-opencode-support.bats` — image command traces on success and failure
- `tests/test-updatecli-support.bats` — direct and aggregate upgrade routing
- `tests/test-full-validation-support.bats` — offline serial and parallel `test_all` checks
- `tests/test_helper/image-docker.bash` — offline recorder for OpenCode and full-validation checks
- `tests/test_helper/aggregate-updatecli.bash` — offline aggregate fixtures
- `scripts/update-devcontainer.sh` — remote update and mandatory full validation
- `tests/test-remote-update-support.bats` — offline remote sequence and failure propagation
- `tests/run-source-tests.sh` — shared source gate
- `.pre-commit-config.yaml` — file and message stages
- `scripts/ci/validate-push.sh` — ordinary push preflight and event range
- `scripts/ci/preview-push.sh` — conditional summary and warnings
- `scripts/ci/version-preview.sh` — offline reproduction and refusals
- `scripts/ci/aggregate.sh` — aggregate validation result
- `scripts/verify-opencode2.sh` — v2 image runtime verification
- `.github/workflows/image-build.yaml` — CI triggers and conditional publication
- `.github/workflows/reuse.yaml` — compliance action and triggers
- `scripts/ci/select-cache.sh` — trust and freshness decisions
- `.github/actions/native-image/action.yml` — native staging and artifact upload
- `scripts/ci/editions.sh` — fixed destination and promotion order
- `scripts/ci/registry.sh` — digest staging and readback
- `scripts/ci/release.sh` — serialized promotion, retry and verification
- `scripts/ci/release.jq` — run binding and index assembly
- `.devcontainer/devcontainer.json` — current v2 recipe and startup lifecycle
- `scripts/ci/workflow-parser.sh` — host-only parser recovery
- `scripts/bats-tools.sh` — standalone BATS dependency setup and recovery
- `scripts/image-prerequisites.sh` — startup prerequisite gate
- `.opencode/commands/update-devcontainer.md` — remote upgrade, validation and evidence-reporting guidance

## Confidence / gaps
- Solid: Local commands, workflow triggers, pre-commit and release conditions,
  and automatic development setup are verified in source.
- Verified locally: REUSE 6.3.0 passed `reuse lint` in the base image on 2026-12-25.
- Uncertain / to verify: [RM-023 hosted and consumer evidence](roadmap.md#rm-023)
  is outstanding.
