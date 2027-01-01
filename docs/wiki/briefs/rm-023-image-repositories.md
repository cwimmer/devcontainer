---
title: RM-023 — Container repository restructuring
type: operations
updated: 2027-01-01
confidence: high
---

# RM-023 — Container repository restructuring

[Phase 3 of 6](../roadmap.md#rm-023) · After [RM-022](../roadmap.md#rm-022) is verified.
Use the [working agreement](../roadmap.md#working-agreement) and draft a
prompt for this project alone. Recheck the sources at handoff.

## Outcome

Keep one Git repository, `cwimmer/devcontainer`, and publish three image
repositories in GitHub Container Registry (GHCR). Make the edition clear
from the image name. Keep Ubuntu 24.04 and the current toolsets through
this move. Phase 4 will use each package's tags for version selection.

## Pull references during the transition

All names in the table have the prefix `ghcr.io/cwimmer/`.

| Edition | Recipe | Existing reference to preserve | Destination in this phase |
| --- | --- | --- | --- |
| Base | `Dockerfile` | `devcontainer:latest` | `devcontainer:latest` |
| OpenCode v1 with Node.js | `Dockerfile.OpenCode` | `devcontainer:opencode` | `devcontainer-opencode1:latest` |
| Standalone OpenCode v2 | `Dockerfile.OpenCode2` | `devcontainer:opencode2` | `devcontainer-opencode2:latest` |

There are two new packages. Reuse the existing Base package. Each old
OpenCode reference must keep pulling its matching verified U24 image through
migration. Keep the image versions independent of the bundled OpenCode
version pins. The owner chose one package per edition across Ubuntu releases.

## Where the work reaches

1. **Build identity.** Separate the edition, destination and tag. Today
   `latest` doubles as the internal name for Base. Trace Make build, load,
   smoke, cleanup and verification calls through both Docker recorders.
   Keep the normal local development path usable before the first new
   package exists. Preserve the contributor container and its data volume.
2. **Verified parent.** On each native architecture the workflow verifies
   Base first, then supplies its exact local OCI manifest to both children
   in parallel. Preserve this through changes to `FROM` or the build context
   key. Check the commit, run, architecture, parent manifest, provenance,
   ordered layers and uncompressed layer identities. A matching tag alone
   cannot establish parentage. Local recipes currently reference the
   published `:latest`. Explain how local checks select the correct parent.
3. **Registry destinations.** The current scripts use one repository and
   reuse previously encountered digests. Ensure every destination can fetch
   its own complete graph of manifests, layers, configs and attestations.
   Scope existence checks, reuse and readback to the repository. A blob seen
   under Base can be absent under the new child package. Give the registry
   double independent package namespaces so it can reveal this failure.
4. **Publication.** Keep untrusted runs read-only. Stage verified content
   by digest, validate all three editions on Linux AMD64 and ARM64, and
   prepare three indexes before promoting consumer tags. Reuse verified
   content for old references. Report partial writes with the repository
   and tag, then recover from the same records. Keep Phase 2 in preview.
5. **Consumer access.** Check existing names and ownership first. Verify
   linkage to the source repository, workflow write access and the intended
   pull access for each package. A push with the publisher's token alone
   cannot prove a downstream devcontainer can pull. Record any access change
   requiring owner action. Update pull examples and contributor guidance.

## Verification and handoff

- Use BATS to prove routing, missing blobs in only one package, equal tag
  names in separate packages, wrong-parent rejection, platform mismatches,
  failed children, partial promotion and retry. Exercise the serial and
  parallel Make graph. Keep the current build and provenance checks.
- Collect an authorized U24 workflow run, its commit and the three index
  digests. Read back each package independently. Check both platform
  manifests, provenance, expected OpenCode generations and runtime checks.
  Show that each old child reference resolves to the corresponding verified
  content. Where index metadata differs, compare the platform payloads.
- Test consumer pulls and a fresh devcontainer using a new reference.
  Give Phase 4 the mapping, legacy behavior and verification results.
  Preserve working old paths on failure. No SemVer cutover, U26 upgrade,
  mass downstream edits or removal of old tags belongs in this project.

After verification, name [RM-024](../roadmap.md#rm-024) as next and stop.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `README.md` — consumer selection and current image table.
- `Makefile` — shared package name, build targets, local smoke checks and cleanup.
- `Dockerfile` — U24 base and shared tools.
- `Dockerfile.OpenCode` — v1 parent reference and Node.js.
- `Dockerfile.OpenCode2` — v2 parent reference and standalone installation.
- `.devcontainer/devcontainer.json` — local recipe, startup and persistent data.
- `.github/actions/native-image/action.yml` — native build, staging and record transfer.
- `scripts/ci/native.sh` — base context, image verification and child scheduling.
- `scripts/ci/identity.sh` — ancestry, layer and local image identity checks.
- `scripts/ci/oci.sh` — descriptor traversal and build records.
- `scripts/ci/registry.sh` — repository selection, digest reuse, uploads and readback.
- `scripts/ci/release.jq` — required record set and multi-platform indexes.
- `scripts/ci/release.sh` — ordered writes and verification.
- `docs/superpowers/specs/2026-12-31-rm-024-continuous-releases-design.md` — rollout evidence.
- `tests/test_helper/image-docker.bash` — local Docker command recorder.
- `tests/test_helper/native-docker.bash` — CI base-context assertions.
- `tests/test_helper/native-oras.bash` — registry double with shared names at intake.
- `tests/test-opencode-support.bats` — recipe checks.
- `tests/integration/test-opencode.bats` — local image references.
- `tests/integration/test-full-validation.bats` — serial and parallel Make behavior.
- `tests/test-native-ci-support.bats` — registry and promotion failure tests.
- [GitHub Container Registry](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry) — package linkage and permissions.

## Confidence / gaps

- Verified: three public packages, both native builds and graph checks,
  and anonymous ARM64 consumer execution. The owner accepted that scope.
- [Delivery accepted](../roadmap.md#rm-023). AMD64 consumer execution
  remains unverified under the owner-approved exception.
