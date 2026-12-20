# Native parallel image CI

## Intent and decisions

Minimize elapsed time on GitHub Actions, accepting extra runner work when
source tests fail. Start source tests and both native builds concurrently.
Require all checks to pass before changing any of `latest`, `opencode`, or
`opencode2`. Keep the existing push, pull request and manual triggers.

## Approaches

- **Chosen: one runner per architecture.** Build and verify the base once,
  then run both variants concurrently against that local base. This avoids
  moving the base between runners, at the cost of sharing CPU and disk.
- Separate runners for every variant give each build more CPU but require
  transferring the base and complicate fork pull requests.
- Overlapping just the variants in the existing emulated build leaves the
  longest step largely intact. In successful runs 49444437015, 49431932325
  and 49196873034, the multi-platform base step alone took 11–17 minutes.

## Execution and image identity

1. A read-only source job retains host prerequisites (including socat and
   pinned Updatecli), `make setup_tests` and `make test_source` in order.
2. Two independent native jobs start alongside it: Linux AMD64 on
   `ubuntu-24.04` and ARM64 on `ubuntu-24.04-arm`. No QEMU. Each builds
   the checkout's base, loads it locally, and runs `tests/run-image-tests.sh`
   with the existing mounts and environment and pulling disabled.
3. After local base success, launch both variant builds on that runner.
   Override their base in CI with the exact tested local image. Preserve
   published `latest` as the local development default. Never fall back to
   pulling `latest` in CI. Retain v1's installation/version smoke check
   and run `scripts/verify-opencode2.sh` on the loaded v2 image. Preserve
   bounded verification timeouts. Collect both statuses; either failure
   fails the job. No cross-architecture wait before starting variants.
4. Use persistent BuildKit caches scoped by architecture and image, with
   trusted cache writes isolated from PRs. Cache misses must work. Avoid
   rebuilding for release. One feasible handoff is a local OCI layout per
   image, supplied as a named BuildKit context to both variant builds.
   Check loaded image IDs against OCI config digests. Preserve manifest
   digests when copying to GHCR; fail on identity or platform mismatch.

Always refresh the upstream Ubuntu image reference. Reuse cached layers on
pushes and PRs; default manual dispatch to a fresh build of all three images
so maintainers can refresh mutable package sources without editing pins.
Keep a lightweight aggregate check named `build` for branch protection.
It must report failure on any failed or skipped validation job and must not
require a release on PRs.

## Release barrier

Only trusted pushes or manual runs on `refs/heads/main` may stage images
in GHCR by digest, without release tags, after local checks. Digest-only
uploads can be visible before other jobs pass. PRs (including forks) and
other refs run all checks locally without registry writes or write tokens.
Keep source tests read-only; scope package writes to trusted jobs.

One release job requires successful source and both architecture jobs.
Exchange per-architecture digest records via distinct run-scoped artifacts.
Validate all six records against the run, commit, expected image, platform
and registry content before promoting anything. Serialize promotions and
skip superseded commits by checking the current main head inside that lock.
For the same SHA, reject promotion by an older workflow run number once a
newer run has promoted any tag. Record run identity on the release indexes
and check it under the lock. A retry retains its original run number.
Prepare all three dual-platform indexes before updating the three tags.
Verify each published index references exactly the intended platform
manifests. A failed, skipped or cancelled prerequisite blocks every tag.

GHCR does not provide a three-tag transaction. If promotion partially fails,
report which tags changed and fail the run. Retry promotion from the same
validated digests while the commit is current; never rebuild just to retag.

## Verification and scope

Replace single-job workflow assumptions with BATS checks for job dependencies,
native platform mapping, source setup, local ancestry, both variant failures,
PR isolation, release conditions and digest validation. Retire incompatible
assertions without losing their coverage. Follow repository policy on new
test code. Update CI documentation; leave local Make targets unchanged.

Check workflow syntax and source tests locally. Exercise cold and warm runs
on GitHub, including a PR without package writes, failure paths and a trusted
release with registry inspection. Measure elapsed time, queue delay, cache
hits, transfer time and peak disk use. Compare to the historical 17–25 minute
runs; under 10 minutes cold and 5 warm are goals, not acceptance gates.
Builder chooses orchestration, cache provider and OCI tools subject to these
constraints. No new runner infrastructure or changes to image contents.

## Wiki context used

[Repository map](../../wiki/repo-map.md), [architecture](../../wiki/architecture.md),
[testing](../../wiki/testing.md), [operations](../../wiki/operations.md) and
[open questions](../../wiki/open-questions.md) identify image ancestry,
validation boundaries and historical ARM64 evidence.

## Source-grounding notes

- **Confirmed:** `.github/workflows/image-build.yaml` is sequential.
  `Dockerfile.OpenCode` and `Dockerfile.OpenCode2` use registry `latest`.
  `tests/test_helper/workflow_assertions.py` assumes `jobs.build`.
  `tests/runtime/test-base-runtime.bats` contains both architecture mappings.
- **Inferred:** Native ARM64 and local base reuse should reduce elapsed time.
- **Still uncertain:** Hosted runner capacity, disk headroom, cold and warm
  timings, and end-to-end OCI handoff require hosted validation.
  [Run 50564687192](https://github.com/cwimmer/devcontainer/actions/runs/50564687192)
  failed during host prerequisite provisioning. Resolve that failure before
  benchmarking; the public annotation provides only exit code 2.
