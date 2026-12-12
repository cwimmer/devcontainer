# Downstream README and contributor guide

Status: approach 1 selected; spec approved by the user on 2026-12-12.

## Intent and scope

Make `README.md` the starting point for using the published images in another
project without cloning this repository. Give image developers a visible
`[Contributing](CONTRIBUTING.md)` link to a root contributor guide.

This is a small, documentation-only reorganization. Preserve image behavior,
tool pins, validation semantics, and migration safeguards. Do not change
Dockerfiles, Make targets, scripts, tests, hooks, or devcontainer configuration.
Do not publish images, perform a migration, or claim new runtime evidence.

## Approaches

1. **Audience-first split — selected by the user.** Lead with downstream use,
   move contributor procedures into `CONTRIBUTING.md`, and replace duplicated
   wiki procedures and checkout-specific runbook instructions with links.
   Requires more link cleanup but gives each procedure one home.
2. **Conservative extraction.** Preserve README ordering and move only its
   Development section. Produces a smaller diff but leaves onboarding buried
   and procedural duplication unresolved.

## README design

Use this order:

1. Brief image purpose, followed by a visible contributor link.
2. **Use in your project:** tell readers to create
   `.devcontainer/devcontainer.json` in their own project with exactly this
   minimal example, then open that project using Dev Containers:

   ```json
   {
     "image": "ghcr.io/cwimmer/devcontainer:latest"
   }
   ```

   Explain that another variant is selected by changing the image tag; no clone,
   local Dockerfile, Make command, or repository startup script is required.
3. **Image variants:** retain all three recipes and tags, the v1 Node.js/v2
   standalone distinction, and the explicit caveat that the configured
   `opencode2` publication destination is not proof of completed publication.
4. **Installed tools:** retain the existing tool-manager table, including its
   literal BATS, gh, and file rows asserted by source tests.
5. **Using default tool versions:** retain the generated
   `/usr/local/share/asdf-tool-versions` path, project and home symlink options,
   lifecycle/overwrite warnings, ad hoc Docker activation guidance, and copying
   defaults to make project-specific overrides.
6. **OpenCode migration:** link directly to the reusable
   `docs/opencode-v2-transition.md` runbook. Do not put this checkout's volumes,
   build recipe, rebuild procedure, or historical expected pin in README.

Keep this a usage guide, not a second contributor entry point with repeated
build or test commands.

## Contributor guide design

Move existing Development content into root `CONTRIBUTING.md`, reorganized into
the following canonical sections. Link back to README for image/tool reference.

| Section | Owned content |
| --- | --- |
| Development setup and Git hooks | Work from a clone of this repository in its configured Dev Container; wait for automatic dependency and hook setup. Preserve network/cache behavior, restart/rebuild recovery, published-base prerequisites, staged-change isolation, and the warning that `make pre-commit` installs and autoupdates rather than only checking. |
| Source testing | `make test_source`, `pre-commit run --all-files`, focused BATS invocation and accepted inputs, source/runtime boundaries, test-authoring guidance, Python helpers, and portable helper/cache configuration. |
| Image builds and full validation | All six existing native/multi-platform image targets, `make test_all`, the remote update driver, and their precise build/runtime/publication evidence boundaries. |
| Tool-version maintenance | Existing whole-set, per-OpenCode-lane, check-only, and explicit-version commands; stable major-version selection; Node.js's v1-only mapping; pin-only versus validation distinction; coordinated files to update when adding an asdf tool. |
| This checkout's OpenCode transition | Current v2 recipe/context and named mount, original v1 rollback volume/recipe, rebuild/reopen action, and version/persistence verification. Link to the runbook for the full safe copy, migration, continuity, and rollback procedure rather than duplicating it. |

Cross-link these sections rather than repeating commands or setup procedures.
Describe automatic setup as this checkout's configuration, not a behavior
automatically supplied to downstream projects by selecting an image.

The current configured volume is `devcontainer-opencode2-data`, mounted at
`/root/.local/share/opencode`; the original v1 volume is
`devcontainer-opencode-data`. Preserve the requirement to prepare the copy
before first v2 reopen and restore both the v1 recipe and original mount for
rollback. Do not introduce another executable copy recipe in this guide.

## Migration runbook boundary

Keep `docs/opencode-v2-transition.md` as the single reusable host-side migration
procedure, with downstream placeholders and all safety checks intact. Move its
checkout-specific volume names, recipe/context, rebuild instructions, and
rollback configuration into the contributor guide, leaving links where needed.
Keep the generic copy command in the runbook only.
Retain generic downstream rebuild and rollback instructions in the runbook.

`Dockerfile.OpenCode2` currently pins `2.4.5`; README and the runbook still name
`2.0.29`. Contributor verification must refer to the Dockerfile's current
`OPENCODE_VERSION`, not perpetuate the stale expected pin. Qualify the runbook's
historical `2.0.29` commands, limitations, and copy-spike evidence as historical
and not revalidated against the current pin. Do not simply relabel historical
evidence as applying to `2.4.5`. Preserve the unresolved migration-validation
gap in the wiki.

## Links and wiki maintenance

Update live links to moved README sections, including fragment destinations.
Historical design and plan records remain historical; do not rewrite their
past descriptions merely because the current documentation has moved.

Affected wiki pages are expected to include `overview.md`, `repo-map.md`,
`testing.md`, `operations.md`, `configuration.md`, and `open-questions.md`.
Inspect `architecture.md` and change it only where the split affects its claims
or source map. Update the index if its descriptions change.

The wiki remains a source-grounded map and explanation, not another procedural
manual: replace repeated setup/build/test/update/migration command recipes with
links to their canonical guide sections while preserving useful architectural
and verification-boundary summaries. Add `CONTRIBUTING.md` to affected Source
maps, correct README's role, and update each edited page's date to the actual
edit date. Keep required frontmatter, index coverage, and confidence/gap notes.

## Acceptance and verification

- A reader can select a variant and use the base example in their own project
  without cloning this repository.
- The README contributor link leads to setup, hooks, source checks, image
  builds, full validation, and version-maintenance commands with no lost
  procedures or competing procedural homes.
- Check every added or changed relative link, including section fragments.
  Verify wiki index coverage and Source map paths.
- Run `git diff --check` and `make test_source`; retain the existing README
  tool-table assertions rather than changing tests to accommodate lost rows.
- Audit the wiki using the repo-wiki-superpowers checklist: contradictions,
  orphan/missing pages, stale claims, source/history drift, index integrity,
  and frontmatter. Report unrelated pre-existing gaps separately.
- Confirm the implementation diff contains documentation changes only.
  Image builds, publication, and live migration are not acceptance checks for
  this documentation-only change; report any unavailable required checks.

## Wiki context used

- [Index](../../wiki/README.md) — relevant page selection.
- [Repo map](../../wiki/repo-map.md) — documentation roles and source locations.
- [Architecture](../../wiki/architecture.md) — ancestry and verification flow.
- [Overview](../../wiki/overview.md) — image audiences and capabilities.
- [Configuration](../../wiki/configuration.md) — consumer defaults versus checkout setup.
- [Testing](../../wiki/testing.md) — source/full validation and hooks.
- [Operations](../../wiki/operations.md) — repeated commands and migration guidance.
- [Open questions](../../wiki/open-questions.md) — historical migration-pin drift
  and publication/runtime gaps that must remain explicit.

## Source-grounding notes

- **Confirmed-from-source:** `README.md`, all three Dockerfiles, `Makefile`,
  `.devcontainer/devcontainer.json`, `.devcontainer/post-start.sh`,
  `.pre-commit-config.yaml`, `scripts/update-versions.sh`,
  `scripts/update-devcontainer.sh`, `.github/workflows/image-build.yaml`,
  `tests/run-source-tests.sh`, `tests/test_validation_contracts.py`, the BATS
  tool-table assertions, and `docs/opencode-v2-transition.md` establish the
  examples, command boundaries, volumes, and pin drift described here.
  Recent commits through `584e101` establish automatic setup and its isolation
  fixes as the current contributor workflow.
- **Inferred-from-source:** two audience-specific entry points and linked wiki
  summaries are the smallest way to remove procedural duplication.
- **Still-uncertain:** current registry availability, live migration behavior
  for the current v2 pin, ARM64 doctl behavior, and interactive cutover results.
  This documentation change does not resolve them.

## Self-review

- [x] Every user requirement has a documented destination and acceptance check.
- [x] Examples and procedure boundaries match the inspected source.
- [x] Migration safety and historical-evidence limits are required to survive the move.
- [x] Scope remains minimal and documentation-only.
- [x] All eight rendered relative links resolve; the minimal JSON example parses;
  no material design choice remains open.

Self-review clarified that the contributor guide owns checkout-specific volume
settings, while the executable generic copy procedure stays only in the runbook.
Implementation acceptance checks remain pending implementation.

Exact prose, section titles, and minimal cross-link placement are left to the
implementer within these constraints. Implementation and planning wait for
approval of this spec.
