# RM-025: Retain v1 for Ubuntu 24.04

## Approaches

The owner chose an explicit workflow edit at the rare Ubuntu transition.
Creating `maintenance/vN` on demand would require recognizing arbitrary
series and configuring them at push time. We only need `v1` and `main`.

## Release rules

Ship and rehearse the shared publisher on U24. At migration, retain `v1`
at the final verified U24 release. Change its workflow to publish v1 patches.
On `main`, the U26 major bump starts v2 and keeps all current aliases.
Leave `v1` idle until the owner chooses a compatible fix. No scheduled
builds, automatic backports, support window or additional pipeline.

1. Allow only the configured repository, workflow and exact push ref.
   Before staging v1, verify a newer main major exists, the latest completed
   v1 is the base and every intervening commit declares `Release-Bump: patch`.
   Reject invalid history. Deletion, unchanged creation and covered reruns
   cannot release. No main change is required for a backport.
2. Use completed Git tags, native Actions queues and retry checks per series.
   One push after `v1.8.3` yields `v1.8.4`. Keep operator-assisted recovery.
3. Publish the three immutable exact indexes first, then `v1.8` and `v1`
   for each package. Read back before tagging Git. Only main moves `latest`,
   `:opencode` and `:opencode2`. Keep older minors and all v2 tags intact.

Both children use the verified checkout Base per platform in Make and CI.
Keep native AMD64/ARM64 verification, provenance and artifact handoff.

## Wiki context used

[Roadmap](../../wiki/roadmap.md#rm-025) and [brief](../../wiki/briefs/rm-025-emergency-maintenance.md):
scope and rehearsal. [Architecture](../../wiki/architecture.md) and
[operations](../../wiki/operations.md): parent resolution and recovery.
[Testing](../../wiki/testing.md): prior hosted evidence.

## Source-grounding notes

- **Confirmed:** `.github/workflows/image-build.yaml` trusts main;
  `scripts/ci/release.sh` selects globally and `scripts/ci/editions.sh`
  includes all aliases. `scripts/ci/native.sh` overrides the parent;
  `Makefile` currently leaves it to the registry.
- **Inferred:** The existing tag, build and promotion paths can serve both branches.
- **Still uncertain:** Local fixtures cannot prove hosted workflow selection
  or delivery. Verify a completed U24 release containing RM-025 before RM-026.
