---
title: RM-024 — Continuous release automation
type: operations
updated: 2027-01-01
confidence: high
---

# RM-024 — Continuous release automation

[Phase 4 of 6](../roadmap.md#rm-024) · After [RM-023](../roadmap.md#rm-023) is verified.
The [design](../../superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md)
and [runbook](../../../CONTRIBUTING.md#release-activation-and-recovery)
describe the implementation. The owner revised the starting version on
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

## Release sequence to design and verify

1. **Activate once.** Establish the approved first U24 push. Recheck
   existing Git tags and registry state. A lost checkout history, missing
   tag fetch or partial earlier attempt cannot restart numbering. Carry
   forward the approved Phase 2 decisions on failed pushes and retries.
2. **Order pushes.** Keep parallel builds and source validation. Serialize
   publication in push order, even when the later build finishes first.
   The publisher consults original push evidence even after `main` advances.
   The workflow queue alone does not
   establish push order. Show how a failed predecessor is resolved, how a
   pending push survives interruption and how an old rerun avoids regression.
3. **Validate the complete set.** Require successful message, source and
   build checks and the correct trusted event. Bind all six image records to
   the same push, run, platforms and verified base ancestry. Check remote
   content by digest. A failed prerequisite blocks all release tags.
   Tag pushes, PR checks, manual validation and retries must never cause
   recursive releases or another version for the same push.
4. **Publish recoverably.** Design an explicit sequence for Git and GHCR
   writes. Preflight existing targets. Persist enough information to resume
   the same version, SHA and digests after interruption. Never overwrite an
   exact tag with different content. An existing identical write is safe
   to verify again. Define when a release is complete so partially written
   tags cannot become the next version's baseline.
5. **Advance aliases and verify.** Prepare all three exact images before
   moving consumer aliases. Update only eligible aliases, then read back
   Git and each registry destination. Report completed, pending and uncertain
   writes. If recovery is needed, finish the same publication from verified
   records. Do not rebuild merely to move a tag. Explain what to do if
   records have expired or disagree with remote state.

The current release job has package write access and read-only repository
contents. Account for Git tag creation and repository rules explicitly.
Keep write authority confined to trusted jobs. Preserve read-only checks,
the two native runners and the existing aggregate result.

## Acceptance examples

| Starting point and event | Expected evidence |
| --- | --- |
| First eligible U24 release | `v1.0.1` once, all three packages and one matching Git tag |
| `v1.4.2`, one push with patch and minor | `v1.5.0`, with `:v1.4` unchanged |
| Minor push A, then patch push B, B builds first | A and B both published in order, ending at `v1.5.1` from `v1.4.2` |
| Missing ARM64 record, incorrect parent or failed validation | No consumer tags move |
| Failure after some exact tags, an alias or a Git write | Visible incomplete state, safe retry and no extra bump |
| Old run repeated after a newer release | No regression, new tags or changed exact digests |

Use BATS with isolated Git and registry fixtures for fault injection.
Verify permissions, mixed runs, tag conflicts and repeat attempts.
Run the source suite and real image checks. Record the hosted run, Git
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
- `scripts/ci/release-publish.sh` — ordered writes and verification.
- `scripts/ci/release-evidence.sh` — original push and attempt evidence.
- `tests/test-native-ci-support.bats` — workflow gates and content failures.
- `tests/integration/test-release.bats` — successful publication smoke test.
- `tests/test_helper/release.bash` — simulated workflow and services.
- `tests/test_helper/native-oras.bash` — simulated registry failures.
- `tests/test_helper/native-workflow.jq` — job permissions, dependencies, checkout and queue assertions.
- `docs/wiki/operations.md` — publication and recovery guidance at intake.
- [GitHub Actions concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) — queue ordering and limits.

## Confidence / gaps

- Solid: the existing flow verifies native builds and promotes tags in
  separate operations. The owner wants one shared release per successful push.
- Uncertain / to verify: durable ordering, completion records, Git tag permissions
  and recovery after partial publication need verification before activation.
