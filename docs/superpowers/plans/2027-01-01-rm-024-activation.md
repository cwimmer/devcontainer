# RM-024: start image publication at v1.0.1

Owner decision: preserve the annotated Git-only `v1.0.0` milestone. GitHub
Actions publishes the first images and matching annotated tag at `v1.0.1`.

- [x] Trace the push, Git inventory and five RM-023 image references.
- [x] In `scripts/ci/release-history.sh` and `version-preview.sh`, recognize
  the exact milestone, anchor the next push and replay its original version.
- [x] In `release-inventory.sh`, `release-prepare.sh` and `release-reconcile.jq`,
  keep checking the direct ref and reject competing registry versions.
- [x] In `release-evidence.sh`, verify the original RM-023 migration run.
- [x] Update the runbook and wiki. Run only `make test_source` locally (187 passed).
- [ ] TODO: Check hosted publication, aliases and subsequent version advancement
  against the [roadmap](../../wiki/roadmap.md#rm-024).
