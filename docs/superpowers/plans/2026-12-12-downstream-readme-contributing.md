# Downstream README and Contributor Guide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make README sufficient for downstream image adoption and give image developers one linked contributor guide.

**Architecture:** Separate consumer reference from contributor procedures without changing image behavior. Keep reusable migration steps in the existing runbook, move checkout-specific settings into the contributor guide, and make the wiki link to those procedural homes.

**Tech Stack:** Markdown, existing GNU Make/BATS/Python source checks, temporary Python documentation checks.

**Spec:** [Approved design](../specs/2026-12-12-downstream-readme-contributing-design.md), approved by the user on 2026-12-12.

## Global Constraints

- Documentation-only: do not change Dockerfiles, Make targets, scripts, tests, hooks, or devcontainer configuration.
- Use the exact minimal downstream image value `"ghcr.io/cwimmer/devcontainer:latest"`.
- Retain all three image recipes/tags, the installed-tool table, asdf defaults/overrides, and the `opencode2` publication caveat.
- Each procedure has one home; cross-link rather than repeat setup/build/test/update/migration recipes.
- Preserve automatic setup, hook isolation, published-base inheritance, validation tiers, and native-only runtime evidence boundaries.
- Preserve copy-before-first-v2-open, original-volume rollback, and all reusable migration safety checks.
- Read the current expected OpenCode pin from `Dockerfile.OpenCode2`; never relabel historical `2.0.29` migration evidence as current-pin verification.
- Do not publish images, perform a migration, or claim new runtime evidence.
- Update live links and affected wiki source maps/dates; leave historical design/plan narratives historical.
- Final required checks: relative links/fragments, `git diff --check`, `make test_source`, and the repo-wiki-superpowers audit.

## Review Focus

1. A downstream reader copies the JSON without cloning: Task 1 checks the exact image-only example and absence of contributor prerequisites in README.
2. A contributor expects automatic startup setup, not `make pre-commit` as a check: Task 1 reviews lifecycle ownership, recovery, and the autoupdate warning.
3. A user changes image variant: Task 1 checks all tags and Node.js distinctions without claiming `opencode2` publication.
4. An existing v1 user follows moved instructions: Task 1 checks volume/recipe pairing, copy-before-reopen, rollback, and historical evidence boundaries.
5. A reader follows an old documentation destination: Tasks 1 and 2 check moved-section references, relative paths/fragments, and wiki source-map ownership.

## File Structure and Interfaces

| File | Responsibility / change |
| --- | --- |
| `README.md` | Consumer entry point, minimal image selection, variant/tool reference, asdf usage, migration and contributor links. |
| `CONTRIBUTING.md` (new) | Canonical checkout setup/hooks, testing, builds/full validation, maintenance, and checkout-specific migration settings. |
| `docs/opencode-v2-transition.md` | Reusable migration procedure; replace checkout-specific settings with contributor links and qualify historical evidence. |
| `docs/wiki/overview.md`, `repo-map.md` | Correct the two root guides' roles and source maps. |
| `docs/wiki/configuration.md`, `testing.md`, `operations.md` | Preserve explanatory summaries; link to canonical procedures and update source maps. |
| `docs/wiki/open-questions.md` | Point migration drift to its new locations without implying resolution. |
| `docs/wiki/architecture.md` | Inspect; edit only affected claims or source-map entries. |
| `docs/wiki/README.md` | Update affected navigation descriptions and index edit date. |
| This plan | Track verified steps and final evidence; do not add permanent verification tooling. |

Stable contributor anchors for cross-links:
`#development-setup-and-git-hooks`, `#source-testing`,
`#image-builds-and-full-validation`, `#tool-version-maintenance`,
`#this-checkouts-opencode-transition`.

Use those exact section titles (with `This checkout's OpenCode transition` for
the last one). Tasks are sequential: finish the canonical guides before
rewriting wiki destinations.

---

### Task 1: Establish the canonical consumer, contributor, and migration guides

**Files:** Modify `README.md`, `docs/opencode-v2-transition.md`; create `CONTRIBUTING.md`.

**Test inputs:** Read, but do not edit, `Dockerfile`, `Dockerfile.OpenCode`,
`Dockerfile.OpenCode2`, `Makefile`, `.devcontainer/devcontainer.json`,
`.devcontainer/post-start.sh`, `.pre-commit-config.yaml`,
`scripts/update-versions.sh`, `scripts/update-devcontainer.sh`,
`tests/run-source-tests.sh`, `tests/test-{bats,gh,file}-support.bats`,
and `tests/test_validation_contracts.py`.

**Interfaces:**
- Consumes: approved spec, current README Development content, and source command/configuration contracts.
- Produces: the five stable contributor anchors above, consumer usage in README, and reusable-only migration instructions for Task 2's links.

- [x] **Step 1: Establish a clean baseline and confirm documentation gaps.**

  Read the spec and repository instructions; inspect `git status --short` before
  touching files. Preserve unrelated work. Capture `make test_source`'s exit
  status/output as the pre-change baseline. Identify the missing image-only
  README example and missing contributor guide as the expected documentation
  failures; do not manufacture a failing source test for a prose move.

- [x] **Step 2: Create `CONTRIBUTING.md` from the current Development section.**

  Use the five section titles/anchors in File Structure. Move every existing
  setup, hook, test-authoring, cache, focused BATS, six-target build,
  full-validation, remote-driver, and version-maintenance instruction into its
  owned section. Include clone/open-this-checkout orientation and a README
  reference link. Preserve the `make pre-commit` autoupdate warning, network and
  restart/rebuild recovery guidance, and source/full/runtime evidence limits.
  Keep each command recipe in one section, with links from related sections.

- [x] **Step 3: Rewrite README as the downstream starting point.**

  Follow the spec's exact ordering: purpose plus visible
  `[Contributing](CONTRIBUTING.md)`, image-only quick start, variants, installed
  tools, asdf usage, reusable migration link. The JSON is exactly:

  ```json
  {
    "image": "ghcr.io/cwimmer/devcontainer:latest"
  }
  ```

  State that readers create this in their own project and open it with Dev
  Containers; changing the tag selects a variant. Preserve all existing table
  rows and asdf activation/override warnings. Explicitly retain that configured
  `opencode2` publication is not evidence of completed publication. Remove the
  contributor procedures rather than leaving summaries containing their commands.

- [x] **Step 4: Reconcile migration ownership without weakening safeguards.**

  In the contributor transition section, document `../Dockerfile.OpenCode2`,
  context `..`, `devcontainer-opencode2-data` mounted at
  `/root/.local/share/opencode`, and rollback to `../Dockerfile.OpenCode`
  with `devcontainer-opencode-data`. Own this checkout's rebuild/reopen action
  there; link to the runbook before that action for safe copy and inventory.
  Verify against the Dockerfile's current `OPENCODE_VERSION`, then check
  persistence after recreation.

  Replace the runbook's checkout-specific volume, recipe/context, and rollback
  blocks with relative links to this contributor section. Keep its generic copy,
  downstream cutover/rebuild, and rollback procedures. Qualify historical
  `2.0.29` commands/limitations/evidence instead of asserting that the current
  pin is migration-verified. Preserve host-daemon selection, stopped writers,
  new destination, failed-copy retention, inventory/continuity/auth checks, and
  the prohibition on mounting migrated v2 data in v1.

- [x] **Step 5: Verify the three guides against source and acceptance assertions.**

  Run `make test_source`; expect exit 0, including unchanged README tool-table
  assertions. Review the rendered Markdown and check these named documentation
  cases (record their results in this plan):

  | Case | Assertions |
  | --- | --- |
  | `downstream_without_clone` | Parse the README JSON block with Python `json.loads`; equals `{"image": "ghcr.io/cwimmer/devcontainer:latest"}` with no extra properties. README usage requires no repository clone, Make target, local Dockerfile, or startup script. |
  | `variant_and_defaults_preserved` | All three image tags and all original tool rows remain; v1 adds Node.js, v2 does not; publication caveat, project/home symlinks, overwrite/ephemeral warnings, and copied overrides remain. |
  | `contributor_commands_complete` | Compare old README Development content via Git with the guide: no lost procedures; commands match Makefile/updater; automatic setup is checkout-specific; `make pre-commit` is explicitly not check-only. |
  | `migration_safe_and_single_home` | Checkout settings occur in the contributor guide, generic copy recipe only in runbook; pre-copy, rebuild, rollback pairing, historical limits, and unresolved current-pin verification remain explicit. |

  Create a temporary checker at
  `/tmp/opencode/check-devcontainer-doc-links.py` accepting Markdown paths as
  positional arguments. Exclude fenced and inline code; extract actual relative
  Markdown link destinations, resolve each from its containing file, and assert
  the path exists. For a `#fragment`, assert it matches a GitHub-style heading
  anchor in the destination, including apostrophe removal in `checkout's`.
  Ignore external URLs. Do not add the checker to the repository.

  Run `python3 /tmp/opencode/check-devcontainer-doc-links.py README.md CONTRIBUTING.md docs/opencode-v2-transition.md`;
  expect no missing paths/fragments and exit 0. Run `git diff --check`; expect
  no diagnostics.

- [x] **Step 6: Commit only the canonical guide changes.**

  Review `git diff -- README.md CONTRIBUTING.md docs/opencode-v2-transition.md`.
  Stage those exact paths and commit with
  `docs: separate downstream usage from image contribution`.
  Do not bypass the configured source-test hook or stage unrelated files.

### Task 2: Reconcile wiki navigation and verify the complete documentation change

**Files:** Modify the affected `docs/wiki/*.md` paths listed in File Structure
and update this plan's verification record.

**Interfaces:**
- Consumes: Task 1's canonical guides and stable contributor anchors.
- Produces: source-grounded wiki summaries and a verified documentation-only diff with explicit unresolved gaps.

- [x] **Step 1: Audit before editing and report stale destinations.**

  Load repo-wiki-superpowers and read its audit checklist. Read the wiki index
  and affected pages, then compare their Source maps with actual files and
  recent history. Report findings with page/line references before fixing them.
  In particular, inspect operations' README command pointer, testing's README
  source-map entry, repo-map's mixed audience description, and open-questions'
  reference to the removed README transition pin. Separate unrelated existing
  gaps (including ARM64 doctl and runtime/publication uncertainty).

- [x] **Step 2: Update affected wiki summaries, source maps, and dates.**

  Apply the per-file responsibilities in File Structure. Remove repeated
  procedural command blocks in favor of links to the matching contributor
  anchors or reusable runbook sections; retain explanatory architecture,
  configuration, and evidence-boundary summaries. Add `CONTRIBUTING.md` to
  affected Source maps, keep one repository path per entry, and correct README's
  role. Preserve unresolved historical migration evidence gaps. Set each edited
  page's `updated:` and the edited index's `_Updated:` to the actual edit date.
  Do not mechanically edit unaffected pages or old specs/plans.

- [x] **Step 3: Check repository references and all affected relative links.**

  Run `git grep -n -E 'README\\.md(#|.*(Development|transition|setup|commands))' -- '*.md'`.
  Inspect every live result for a moved-section dependency; historical narrative
  is not itself a stale link. Run
  `python3 /tmp/opencode/check-devcontainer-doc-links.py README.md CONTRIBUTING.md docs/opencode-v2-transition.md docs/wiki/*.md`;
  expect exit 0. Confirm every wiki content page is in the index, each Source
  map path exists, and all content pages retain required frontmatter and
  Confidence / gaps sections. Report pre-existing failures separately rather
  than expanding scope silently.

- [x] **Step 4: Run final source and whitespace checks.**

  Run `make test_source` and `git diff --check`; expect exit 0 for both.
  Repeat the Task 1 documentation cases after wiki edits. Run the full seven-part
  wiki audit again, reporting contradictions, orphan/missing pages, stale claims,
  source/history drift, index integrity, and frontmatter results. New or affected
  stale references must be resolved; external/runtime gaps remain disclosed.

- [x] **Step 5: Record evidence and commit the wiki reconciliation.**

  Record command exit statuses, link checks, documentation-case outcomes, wiki
  findings, and any unavailable checks under Verification Record below. Compare
  the entire implementation diff to the execution starting commit: only the
  approved guides, affected wiki pages, and this plan may change. Stage exact
  affected wiki paths and this plan; commit with
  `docs: align wiki with consumer and contributor guides`.

## Plan Self-Review

- [x] Spec coverage: Task 1 covers all three canonical guides, content preservation,
  and migration boundaries; Task 2 covers live references, wiki metadata, and final acceptance.
- [x] Step scan: actions have named files, exact anchors/values, and checkable outcomes.
- [x] Interface consistency: all cross-links use the five Task 1 contributor anchors.
- [x] Review focus: all five reader failure modes have named checks in their owning tasks.
- [x] Proportion: two sequential documentation tasks; no permanent tooling,
  source-test changes, image operations, or implementation work added.

## Verification Record

Execution started at `6d8904b` on isolated branch
`docs/downstream-readme-contributing`. The approved, previously uncommitted plan
and spec approval status were copied into the worktree; the original checkout's
copies were left untouched.

- Baseline and post-change `make test_source`: exit 0; the source BATS suite
  reported 59 passing tests. The documentation commit's pre-commit source gate
  also passed.
- `downstream_without_clone`, `variant_and_defaults_preserved`,
  `contributor_commands_complete`, and `migration_safe_and_single_home`:
  exit 0 after the guide and wiki changes. The initial missing-example and
  missing-guide checks failed as expected before implementation.
- Temporary relative-link/fragment checker: 32 links, zero errors.
  `git diff --check`: exit 0.
- Wiki audit: seven indexed content pages, no missing targets, source-map paths,
  required frontmatter, or required sections. Reviewed contradictions, orphan
  pages, stale claims, source-history drift, and index integrity; affected stale
  references were corrected. An architecture/runbook history-drift warning was
  resolved by updating its source map and transition link.
- The runbook's `2.0.29` migration evidence remains unverified for the current
  pin; ARM64 doctl runtime behavior, registry publication, CI results, and
  interactive migration remain separate pre-existing uncertainties. No image
  builds, publication, or migration were performed.
- Independent review found that checkout setup preceded the v1 migration
  warning. A temporary ordering assertion failed before the correction and
  passed afterward; the source suite and link/wiki checks passed again.
