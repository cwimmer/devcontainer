# Simplify RM-024

Use the approved four-step flow. GitHub queues main pushes. Exceptional
partial writes require operator review. No extra tags or repository settings.

- [x] Keep native builds and source checks, transfer records with Actions artifacts.
- [x] Calculate one version from the last Git tag and accepted release trailers.
- [x] Publish exact indexes before aliases, verify them and tag Git last.
- [x] Retire the collector, recovery protocol and their fixtures. Adapt existing
  workflow checks and smoke test. Run only `make test_source` locally.
- [x] Update the runbook and [roadmap](../../wiki/roadmap.md#rm-024) with evidence.
