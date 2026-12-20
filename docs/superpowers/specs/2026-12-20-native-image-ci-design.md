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

## Host prerequisites

The failure in [run 50564687192](https://github.com/cwimmer/devcontainer/actions/runs/50564687192)
occurred before source tests. The checkout's `.tool-versions` is a symlink
to `/usr/local/share/asdf-tool-versions`, generated **inside the image**.
Host provisioning must neither read it nor require that target to exist.

Read the checkout's `Dockerfile` as data. Count all active `ARG` declarations
of the exact name `UPDATECLI_VERSION` before validating the value. Ignore
comments and similarly named arguments. Require exactly one declaration with
a literal, unprefixed `major.minor.patch` default (three decimal components,
no leading zeros except zero). Reject missing, bare, empty, malformed or
duplicate declarations, even if only one duplicate has a valid value.
Fail with a diagnostic naming the pin before emitting any version or invoking
the installer. Never fall back to the installer's default.

On success, write one `updatecli=v<version>` line to `$GITHUB_OUTPUT` and
pass `steps.host_prerequisites.outputs.updatecli` to the `version` input of
`updatecli/updatecli-action`. For example, `ARG UPDATECLI_VERSION=0.126.0`
selects `v0.126.0`. The Dockerfile remains the sole source of this pin.

## Concurrent execution

1. A read-only source job retains host prerequisites (including socat and
   pinned Updatecli), `make setup_tests` and `make test_source` in order.
2. Two independent native jobs start alongside it: Linux AMD64 on
   `ubuntu-24.04` and ARM64 on `ubuntu-24.04-arm`. No QEMU. Each builds
   the checkout's base, loads it locally, and runs `tests/run-image-tests.sh`
   with the existing mounts and environment and pulling disabled.
3. After local base success, launch both variant builds on that runner.
   Override their base in CI with the exact tested local image. Preserve
   published `latest` as the local development default. Never fall back to
   pulling `latest` in CI. On **each** architecture, after loading v1, run
   `docker run --rm --pull=never "$verified_v1_id" opencode --version`
   on every run, including full cache hits. Require exit zero and a nonempty
   version matching the unique `OPENCODE_VERSION` in `Dockerfile.OpenCode`
   after stripping an optional leading `v`. The Dockerfile installation
   check cannot substitute for this runtime check. Run
   `scripts/verify-opencode2.sh` against the verified local v2 ID. Preserve
   bounded verification timeouts. Collect both statuses; either failure
   fails the job. No cross-architecture wait before starting variants.

## Image identity and provenance

For each of the six builds, keep the original BuildKit OCI output, including
provenance, separate from Docker's runtime store. Never reconstruct release
artifacts from a Docker export or rebuild them after testing.

1. **Select the runnable manifest.** Traverse the build output by descriptor,
   verifying sizes and digests against the referenced bytes. Require one
   runnable manifest `M` for the job's Linux architecture. Verify its config
   blob `C`, platform and ordered layer descriptors. Require agreement between
   platform metadata and the config OS and architecture. Record the build
   root, `M`, `C` and associated provenance digests with the run, commit,
   image and platform.
2. **Bind the runtime to `M`.** Load that selection from the verified output.
   Resolve Docker's immutable local ID and native platform before testing.
   A config ID must match `C`; a manifest ID must match `M`; an index ID
   must identify a verified index whose unique native selection is `M`.
   For a store-created index, verify its own bytes and descriptor chain.
   In every case verify the selected config and ordered rootfs diff IDs
   against `C` (uncompressed diff IDs are not compressed layer digests).
   Reject unknown IDs, ambiguity or unverifiable mappings. Run all checks
   by that immutable local ID with pulling disabled, never by mutable tag.
3. **Bind both children to the tested base.** Supply the selected base `M`
   from the local OCI layout as a digest-pinned build context. Verify both
   builds consumed that selection and that the base's ordered filesystem
   layers are the prefix of each child. Do not infer ancestry from a tag.
4. **Verify registry identity.** On eligible main runs, copy the original
   manifests, blobs and attestations by digest. Fetch GHCR content by digest,
   verify the manifest bytes hash to the recorded `M` and the referenced
   config hashes to `C`, and match layers and provenance to the build record.
   Fail closed on missing content, conversion or substitution.

Preserve BuildKit provenance for every runnable manifest. Validate attestation
descriptors and their in-toto subject digests against the corresponding `M`;
`unknown/unknown` alone does not identify an attestation. Each release index
must contain exactly one runnable `linux/amd64` and one runnable `linux/arm64`
manifest, **plus** their verified attestations. Reject duplicate, missing or
extra runnable platforms, unrecognized descriptors, and missing or unrelated
provenance. Apply the same checks before tagging and on registry readback.

## Caching and compatibility

Use persistent BuildKit caches scoped by architecture and image, with trusted
cache writes isolated from PRs. Cache misses must work. Keep the centralized
Dockerfile `ARG` declarations in their existing positions. The owner accepts
the resulting cache invalidation for maintainability. Dockerfile restructuring
for cache optimization is out of scope.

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
Verify each published index against the prepared index digest, both runnable
manifests and their attestations. A failed, skipped or cancelled prerequisite
blocks every tag.

GHCR does not provide a three-tag transaction. If promotion partially fails,
report which tags changed and fail the run. Retry promotion from the same
validated digests while the commit is current; never rebuild just to retag.

## BATS verification requirements

Replace single-job workflow assumptions with BATS checks for job dependencies,
native platform mapping, source setup, local ancestry, both variant failures,
PR isolation, release conditions and digest validation. Retire incompatible
assertions without losing their coverage. Use BATS, existing CLI tools and
Bash helpers; use focused Go checks invoked by BATS only where needed for
reliability. No new repository-authored Python, including inline fixtures.
Keep source tests offline and Docker-free. Exercise production helpers with
temporary fixtures and command recorders; reserve real images for hosted CI.

- Run the host pin extraction with a dangling `.tool-versions` link and with
  a conflicting target. Verify one exact installer input from the Dockerfile.
  Cover commented and lookalike pins, missing, bare, empty, prefixed, partial,
  nonnumeric and duplicate pins (identical, conflicting and valid plus invalid).
  Every invalid case must fail before version output or installer execution.
- Use small OCI fixtures with computed digests. Accept config, manifest and
  index IDs resolving to the same tested image. Reject mismatched IDs,
  ambiguous indexes, wrong architecture, altered config or layers, wrong
  base selection, and registry substitution even with an unchanged config.
  Accept two runnable platforms with their provenance; reject missing,
  duplicate or extra platforms, stripped attestations, wrong subjects and
  arbitrary `unknown/unknown` entries. Verify failures prevent tagging.
- Exercise both native jobs with cached and uncached builds. Assert the v1
  runtime command follows loading, uses the verified ID and `--pull=never`,
  and runs even on a cache hit. A missing image, nonzero exit, empty output
  or wrong version must fail validation and block all three tags. Retain
  base BATS and v2 runtime failure coverage on both architectures.

## Acceptance criteria

- Workflow lint and `make test_source` pass. A clean hosted checkout without
  the image-generated file installs the Dockerfile-pinned Updatecli and runs
  source tests concurrently with both native jobs.
- Cold and warm runs show six verified images, both children built from each
  tested base, and explicit v1 and v2 runtime results on both architectures.
  A fork PR completes validation without package writes or write credentials.
- A failed prerequisite leaves all release tags unchanged. A successful
  trusted run publishes all three indexes; GHCR readback proves the identity
  chain and provenance for all six tested platform manifests.
- Record cold and warm measurements on the same revision with cache use
  confirmed from build logs. Measure elapsed time, queue delay, cache hits,
  transfer time and peak disk use. Compare to the historical 17–25 minute
  runs; under 10 minutes cold and 5 warm are goals, not acceptance gates.

Update CI documentation; leave local Make targets unchanged.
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
