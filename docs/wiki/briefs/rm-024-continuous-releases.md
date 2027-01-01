---
title: RM-024 — Continuous release automation
type: operations
updated: 2027-01-01
confidence: high
---

# RM-024 — Continuous release automation

[Phase 4 of 6](../roadmap.md#rm-024) · After [RM-023](../roadmap.md#rm-023) is verified.
The [original design](../../superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md)
is historical. The [runbook](../../../CONTRIBUTING.md#release-activation-and-recovery)
describes current operations. The owner revised the starting version on
2027-01-01: preserve the [manual Git milestone](../testing.md#rm-024-hosted-verification)
and publish `v1.0.1` through Actions.

## Outcome

Turn the Phase 2 preview into publication for the three Phase 3 packages.
Starting with `v1.0.1` on Ubuntu 24.04, every successful push to `main`
publishes one shared version. This includes a documentation-only push or
a change affecting only one OpenCode edition. The workflow runs without
a manual release decision for each push. There is no PR or merge prerequisite.

## Contract for consumers

Publish `ghcr.io/cwimmer/devcontainer`, `ghcr.io/cwimmer/devcontainer-opencode1`
and `ghcr.io/cwimmer/devcontainer-opencode2` together. For an illustrative
`v1.4.2` release, each package has the following references.

| Reference | Expected behavior on a later pull |
| --- | --- |
| `:v1.4.2` | Keeps the verified multi-platform index for that exact release |
| `:v1.4` | Tracks subsequent patch releases in 1.4 |
| `:v1` | Tracks subsequent compatible releases in major 1 |
| `:latest` | Tracks the current stable release from `main` |

Create one full Git release tag `v1.4.2` at the pushed commit. Summarize
consumer changes for all three editions together. Keep the short aliases
in GHCR. Within a package the four names initially select
the same index. The three packages have separate digests. Keep the legacy
U24 OpenCode references working through the migration. Explain how to
select an exact release or digest and how to return to it after a problem.

## Release sequence

The owner chose native Actions concurrency and manual intervention for
partial writes on 2027-01-01. Pushes are infrequent. The queue serializes
trusted runs without independently reconstructing push order.

1. Run source checks and both native builds in parallel. Stage verified
   content by digest. Each native runner uploads one record file.
2. After successful validation, compute the highest accepted `Release-Bump`
   since the latest full Git tag. Apply it once with `svu`.
3. Assemble all three indexes from this run's six records. Check Base
   ancestry and reject existing exact tags with conflicting contents.
4. Publish and verify exacts, then aliases. Push the annotated Git tag
   last. Only the publisher needs `contents: write`. PRs and dispatches
   stay read-only.

## Acceptance examples

| Starting point and event | Expected evidence |
| --- | --- |
| First eligible U24 release | `v1.0.1` once, all three packages and one matching Git tag |
| `v1.4.2`, one push with patch and minor | `v1.5.0`, with `:v1.4` unchanged |
| Minor push A, then patch push B in normal queue order | A and B both published, ending at `v1.5.1` from `v1.4.2` |
| Missing ARM64 record, incorrect parent or failed validation | No consumer tags move |
| Failure after some exact tags, an alias or a Git write | Inspect remote state and retry with original records; stop on conflict |
| Old run repeated after a newer release | No regression, new tags or changed exact digests |

Keep source checks separate from the existing offline publication smoke
test. Record the hosted run, Git
target, all three index digests, platform evidence and alias readback.
Show a subsequent automatic release and an unchanged older exact tag.
Label any behavior demonstrated only in simulation. Update the consumer
guide and recovery instructions. Leave old-major publication to Phase 5.

After verification, name [RM-025](../roadmap.md#rm-025) as next and stop.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `.github/workflows/image-build.yaml` — triggers, permissions, release job and concurrency group.
- `.github/actions/native-image/action.yml` — native builds and trusted staging.
- `docs/superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md` — approved design.
- `CONTRIBUTING.md` — activation and recovery.
- `scripts/ci/aggregate.sh` — required native and source results.
- `scripts/ci/native.sh` — verified inputs to each native record.
- `scripts/ci/registry.sh` — digest upload, content verification and trusted-run check.
- `scripts/ci/release.jq` — six-record validation, index assembly and run annotations.
- `scripts/ci/release.sh` — version selection, ordered writes and verification.
- `tests/test-native-ci-support.bats` — workflow gates and content failures.
- `tests/integration/test-release.bats` — successful publication smoke test.
- `tests/test_helper/native-oras.bash` — simulated registry failures.
- `tests/test_helper/native-workflow.jq` — job permissions, dependencies, checkout and queue assertions.
- `docs/wiki/operations.md` — publication and recovery guidance at intake.
- [GitHub Actions concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) — queue ordering and limits.

## Confidence / gaps

- Solid: the existing flow verifies native builds and promotes tags in
  separate operations. The owner wants one shared release per successful push.
- Limits: Actions queue order can differ from push order. Partial writes
  may require manual intervention. See [hosted evidence](../testing.md#rm-024-hosted-verification).
