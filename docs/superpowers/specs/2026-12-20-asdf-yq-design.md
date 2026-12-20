# asdf-managed yq design

## Intent

Make mikefarah/yq v4 available in the base image and both derived OpenCode
images through the existing asdf install, defaults, and upgrade workflows.
Keep the isolated kislyuk/yq parser and all unrelated pins unchanged.

## Approaches

- **Approved: GitHub Latest with a v4 guard.** Use tokenless public REST
  and the existing Updatecli pattern. Reject any release outside canonical
  stable v4 without editing the pin.
- **Search release history for stable v4.** This could find later v4
  maintenance releases after v5 becomes Latest, but requires additional
  release-selection logic.

## Design

Pin `YQ_VERSION=4.55.1` in `Dockerfile`, install through
`sudermanjr/asdf-yq`, and generate the `yq` entry in
`/usr/local/share/asdf-tool-versions` from the same ARG. The plugin selects
the Linux AMD64 or ARM64 release binary. Both derived images inherit it.

Add `updatecli.d/yq.yaml` and `make upgrade-yq`. The manifest accepts
canonical `v4.MINOR.PATCH` from GitHub Latest and updates only
`ARG YQ_VERSION`. Run it after `upgrade-updatecli` in the aggregate list.

Extend existing BATS suites for install wiring, pin-only upgrades, aggregate
sequence, and default version selection and a YAML query inside the built
image. Verify both platforms where available and check yq in the derived
images built from the new base. Update README, CONTRIBUTING, and wiki pages
whose Source maps cite changed files; date edited pages and fix audit drift.

## Wiki context used

[Repo map](../../wiki/repo-map.md), [architecture](../../wiki/architecture.md),
[configuration](../../wiki/configuration.md), [operations](../../wiki/operations.md),
and [testing](../../wiki/testing.md) identify the entry points and validation
boundaries.

## Source-grounding notes

- **Confirmed:** `Dockerfile` generates defaults from version ARGs,
  `Makefile` runs the explicit list sequentially, and `scripts/ci/native.sh`
  uses the verified base for both derived builds. The upstream plugin installer
  maps `x86_64` and `aarch64` to assets present in the v4.55.1 release.
- **Inferred:** No derived recipe changes are needed for inheritance.
- **Unverified at design time:** Actual image builds and runtime results.
