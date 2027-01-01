---
title: RM-026 — Ubuntu 26.04 migration
type: operations
updated: 2027-01-01
confidence: high
---

# RM-026 — Ubuntu 26.04 migration

[Phase 6 of 6](../roadmap.md#rm-026) · After [RM-025](../roadmap.md#rm-025) is verified.
Use the [working agreement](../roadmap.md#working-agreement) and draft a
prompt for this project alone. Recheck the sources at handoff.

## Outcome

Ship Ubuntu 26.04 (U26) as release `v2.0.0` through the normal push to
`main`. Keep Ubuntu 24.04 (U24) available to consumers selecting v1.
Preserve the three existing package names, AMD64 and ARM64 and the two
different OpenCode installations. A consumer must be able to change
editions and keep the same image release.

## Decide which consumers move first

Before changing the base, inventory the known downstream references and
record what was actually checked. The following destinations assume Phase 3
and Phase 4 have shipped. Prefix every reference with `ghcr.io/cwimmer/`.

| Consumer today | Stay on U24 | Adopt U26 |
| --- | --- | --- |
| `devcontainer:latest` | `devcontainer:v1` | `devcontainer:v2` |
| `devcontainer:opencode` | `devcontainer-opencode1:v1` | `devcontainer-opencode1:v2` |
| `devcontainer:opencode2` | `devcontainer-opencode2:v1` | `devcontainer-opencode2:v2` |
| Either new OpenCode package at `:latest` | Same package at `:v1` | Same package at `:v2` |

A U24 consumer of the standalone OpenCode edition can use this setting.

```json
{
  "image": "ghcr.io/cwimmer/devcontainer-opencode2:v1"
}
```

Here `opencode2` identifies the installed OpenCode generation. The tag
`v1` selects the container family. An exact `v1.x.y` release stays fixed.
Only a new pull through a suitable moving alias receives a maintenance fix.

Every canonical `:latest` will follow `main` to U26. Move U24 consumers
to an explicit reference first, within the owner's authorized scope.
Document the treatment of the original `:opencode` and `:opencode2` tags.
Preserving their U24 targets during migration is the proposed safe default.
Do not silently repoint them to U26. List unknown or inaccessible consumers
separately. A proposed edit, a merged edit and a successful rebuild are
different evidence.

## Prepare and test the release

1. Record the last completed v1 Git tag, commit and three package digests.
   Verify that the release contains the Phase 5 maintenance capability.
   Confirm the current major is still 1. If another breaking change has
   already advanced it, reconcile the version plan before assigning a tag.
2. Confirm the actual U26 base reference and availability on both target
   platforms. Recheck apt package names, external repositories, pinned
   downloads and architecture selection. Inspect the current `libicu74`
   dependency, GitHub CLI package pin, architecture-specific Runner.Server
   and the AMD64 doctl download on ARM64. Treat these as items to test.
   Keep unrelated upgrades separate. The OS inside the image can change
   independently of the GitHub-hosted runner OS.
3. Verify the base and both children on native AMD64 and ARM64. Check
   `/etc/os-release` inside all six builds, the pinned tools, Python and
   pipx, asdf defaults, installed BATS helpers, Updatecli, yq and Runner.Server.
   Exercise Node.js and OpenCode v1 in the first child and standalone
   OpenCode v2 in the second. Check the release's exact parent for each.
4. Rehearse the contributor rebuild path as well as downstream pulls.
   The checkout builds `Dockerfile.OpenCode2`, waits for `make install-dev-tools`
   and uses a named data volume. Check startup, hook installation, Docker
   access and data persistence with disposable data. Avoid relying on an old
   local cache or the previously published U24 `latest`.
5. Validate the migration before the release push. Use the normal trailer
   rule on every commit. The OS change declares `Release-Bump: major`.
   Group the ready change into one push for the major transition. Every
   successful push to `main` releases, including preparatory changes.
   Never send an unfinished migration to `main` as a trial build.

## Evidence to close the program

Run the focused BATS suites, `make test_source` and applicable full build
checks. Record local results separately from the authorized hosted run.
Read back the Git tag, exact images, `:v2.0`, `:v2` and `:latest`. Verify
the three U26 indexes, platform manifests and ancestry. Compare v1 targets
with the pre-release record and account for any authorized emergency patch.

Rebuild representative U24 and U26 consumers, verify OS and edition in
each, and test recovery by selecting a known-good exact U24 release.
For a publication failure use Phase 4's recovery procedure. Preserve exact
release tags. Record evidence, downstream migration gaps and updated
consumer and contributor instructions. Leave emergency maintenance idle.

Close the program only when the delivery evidence covers all six entries.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `README.md` — existing consumer references and edition descriptions.
- `CONTRIBUTING.md` — contributor setup, verification and tool maintenance.
- `Dockerfile` — U24 base, apt dependencies, pinned tools and architecture selection.
- `Dockerfile.OpenCode` — v1, Node.js and parent reference.
- `Dockerfile.OpenCode2` — standalone v2 and parent reference.
- `.devcontainer/devcontainer.json` — local recipe, startup, Docker feature and named volume.
- `Makefile` — local builds, startup, smoke checks and upgrades.
- `.github/workflows/image-build.yaml` — host runners and publication conditions.
- `scripts/ci/native.sh` — builds and native runtime checks.
- `scripts/ci/identity.sh` — verified parent and layer checks.
- `scripts/ci/verify-v1.sh` — v1 version check.
- `scripts/verify-opencode2.sh` — standalone v2 metadata and runtime checks.
- `tests/runtime/test-base-runtime.bats` — downstream tools, installed prerequisites and Runner.Server.
- `tests/test-opencode-support.bats` — U24 dependency checks.
- `tests/integration/test-opencode.bats` — image call expectations.
- `tests/test-devcontainer-support.bats` — contributor configuration and lock checks.
- `tests/integration/test-container-startup.bats` — startup and hook verification.
- `docs/wiki/architecture.md` — native CI and local build differences.

## Confidence / gaps

- Solid: the base currently uses Ubuntu 24.04 and both editions derive from
  it. The owner selected U26 as the first planned major transition.
- Uncertain / to verify: U26 availability, package compatibility, consumer inventory
  and the legacy alias retirement decision. No migration or live release is claimed.
