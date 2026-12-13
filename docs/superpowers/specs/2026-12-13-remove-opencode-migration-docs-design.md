# Remove completed OpenCode migration instructions

Status: written spec approved by the user on 2026-12-13; implementation pending.

## Intent and scope

The user confirms the OpenCode v1-to-v2 migration is complete. Active
documentation should describe normal usage and development without requiring
readers to consider that completed migration.

This is a small, documentation-only cleanup. Preserve useful current v2
configuration, persistent-storage, startup, testing, and maintenance guidance.
Do not replace migration instructions with a new migration-status page.

## Approaches

1. **Targeted cleanup — selected by the user.** Remove the runbook and active
   migration guidance, retain a short current-configuration paragraph in the
   contributor guide, and reconcile the derived wiki. Slight duplication of
   configuration facts keeps contributor setup self-contained.
2. **Wiki-only configuration reference.** Make the same removals but leave
   configuration details only in the wiki. Slightly smaller diff, but requires
   contributors to leave their guide to find recipe and storage details.

## Documentation changes

### Primary guides

- Delete `docs/opencode-v2-transition.md`.
- Remove the entire **OpenCode migration** section from `README.md`. Preserve
  downstream usage, all three image variants, publication caveats, the tool
  table, and asdf instructions.
- Remove the transition preflight warning and the entire **This checkout's
  OpenCode transition** section from `CONTRIBUTING.md`.
- In **Development setup and Git hooks**, retain a short normal-use paragraph:
  this checkout builds `../Dockerfile.OpenCode2` with context `..` and mounts
  `devcontainer-opencode2-data` at `/root/.local/share/opencode` for persistent
  OpenCode data across container recreation with the same volume. Keep normal
  open/rebuild instructions and automatic startup setup; do not retain copy,
  cutover, rollback, or migration-verification prerequisites.
- Leave existing development, testing, validation, and tool-maintenance
  instructions otherwise unchanged.

### Derived wiki

Inspect each affected page's Source map before editing. Update only affected
claims, references, Source maps, and confidence/gap notes:

| Page | Required reconciliation |
| --- | --- |
| `docs/wiki/README.md` | Remove the operations entry's data-transition description; retain complete page coverage. |
| `docs/wiki/overview.md` | Remove the runbook from the capability summary and Source map. |
| `docs/wiki/repo-map.md` | Remove transition-specific descriptions and the deleted runbook's Source map entry; preserve the existing script inventory. |
| `docs/wiki/architecture.md` | Replace migration flow with current v2 configuration and persistent storage; remove cutover/rollback guidance, obsolete links, and unsupported migration-specific confidence claims. |
| `docs/wiki/operations.md` | Remove the data-transition section and historical migration-pin drift guidance; reconcile Source map and confidence notes while preserving build, maintenance, startup, and publication guidance. |
| `docs/wiki/open-questions.md` | Remove current-pin migration revalidation, interactive cutover, and downstream rollout questions; remove their now-unused sources and confidence claims. Retain ARM64 doctl and publication verification gaps. |

The existing `configuration.md` already documents the v2 recipe, volume, and
startup setup, and `testing.md` documents normal validation. Audit both, but
edit them only if this cleanup exposes related drift. Script inventory and
test-coverage descriptions may still identify the retained volume-copy helper;
they must not direct readers to perform a migration.

Use the actual edit date for edited content pages' `updated:` fields and the
edited index's date. Do not change dates on untouched pages or regenerate the
wiki. Keep standard relative links, required frontmatter, Source maps, and
confidence/gap sections.

## Boundaries and historical records

- Do not remove OpenCode v1 image support.
- Do not change `scripts/prepare-opencode2-data.sh`, its help text, or its tests.
- Do not change any other scripts, tests, container configuration, Dockerfiles,
  image builds, hooks, tool pins, or publication workflows.
- Do not rewrite historical Superpowers specs or implementation plans,
  including their historical references to the deleted runbook. Link/reference
  acceptance checks target active documentation, not preserved historical records.
- Do not claim newly verified runtime, registry, provider, or migration outcomes.
  Migration completion is user-supplied context, not evidence from source tests.
- Do not add replacement tooling, tests, or unrelated documentation cleanup.

## Acceptance and verification

- No active documentation directs readers to perform the completed migration
  or lists its verification as outstanding work.
- No active link, section reference, or wiki Source map entry points to the
  deleted runbook or removed contributor section.
- Current v2 recipe/context, persistent storage, and normal container startup
  remain documented; existing usage, development, testing, and maintenance
  instructions remain accurate and accessible.
- Run the repo-wiki-superpowers audit checklist: contradictions, orphan and
  missing pages, stale claims, source/history drift, index integrity, and
  frontmatter. Report findings with page/line references before fixes, correct
  documentation drift caused by this cleanup, and recheck affected pages.
  Preserve unrelated verification gaps rather than claiming to resolve them.
- Check active relative links and section fragments, wiki index coverage, and
  Source map paths. Search active documentation for obsolete runbook paths,
  removed anchors, and migration guidance; review matches rather than banning
  all mentions of v1 or the retained helper.
- Run `make test_source` and `git diff --check`; both must pass. Confirm the
  implementation diff contains documentation changes only. Image builds,
  publication, and live migration are outside this change's acceptance scope.

## Wiki context used

- [Index](../../wiki/README.md) — page coverage and operations description.
- [Overview](../../wiki/overview.md) — capabilities and documentation entry points.
- [Repo map](../../wiki/repo-map.md) — file roles and runbook Source map entry.
- [Architecture](../../wiki/architecture.md) — migration flow versus current storage.
- [Configuration](../../wiki/configuration.md) — existing v2 and startup facts.
- [Testing](../../wiki/testing.md) — normal validation and evidence boundaries.
- [Operations](../../wiki/operations.md) — obsolete migration procedure and pin drift.
- [Open questions](../../wiki/open-questions.md) — obsolete migration questions
  versus unrelated runtime/publication gaps.

## Source-grounding notes

- **Confirmed-from-source:** `README.md`, `CONTRIBUTING.md`, and the runbook
  contain the active migration instructions. `.devcontainer/devcontainer.json`
  establishes the v2 recipe/context and named-volume mount;
  `.devcontainer/post-start.sh` establishes automatic setup.
  `Dockerfile.OpenCode2`, `Makefile`, `tests/run-source-tests.sh`,
  `tests/test_container_setup.py`, `tests/test-opencode-support.bats`, and
  `tests/test_helper/data_copy_assertions.py` establish the current v2 pin,
  validation entry point, startup checks, and retained helper/configuration
  coverage. Recent commits `627f0a6` and `bdc27e8` explain the preflight warning
  and current maintenance workflow; prior designs are historical context.
- **Inferred-from-source:** a small contributor paragraph and targeted wiki
  reconciliation preserve accessibility without a new documentation structure.
  No behavior or test changes are needed.
- **Still-uncertain:** no blocking design questions. ARM64 doctl functionality
  and current CI/registry outcomes remain unrelated verification gaps.

## Self-review

- [x] Every requested removal has a destination and an acceptance check.
- [x] Current recipe, build context, data mount, and startup facts match source.
- [x] All non-goals are explicit; no behavior, script, or test changes are planned.
- [x] Affected wiki Source maps were inspected; index, date, audit, and
  confidence/gap maintenance are specified.
- [x] Historical references are explicitly exempt from active-document cleanup;
  retained helper inventory is not confused with migration instructions.
- [x] All eight rendered relative links resolve.
- [x] Existing tracked files remain unchanged; only this new spec was added.

Self-review found no blocking questions. It made the active-document versus
historical-reference boundary explicit so link checks do not expand scope.
Implementation acceptance checks, including `make test_source` and the final
wiki audit, remain pending implementation. The user subsequently approved this
written spec and requested an implementation plan.
