# Remove Completed OpenCode Migration Instructions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove completed OpenCode migration instructions without losing current usage or development guidance.

**Architecture:** Delete the obsolete runbook and guide sections, retain current v2 configuration in contributor setup, and reconcile the derived wiki against source. Keep primary-guide and wiki edits in one task so its deliverable has no dangling references.

**Tech Stack:** Markdown, Git, existing Make/Python/BATS source validation; no new tooling.

**Spec:** [Approved design](../specs/2026-12-13-remove-opencode-migration-docs-design.md).

## Global Constraints

- Documentation changes only; preserve normal usage, setup, testing, and maintenance.
- Do not remove OpenCode v1 image support.
- Do not change `scripts/prepare-opencode2-data.sh`, its help text, or its tests.
- Do not change any other scripts, tests, container configuration, Dockerfiles, image builds, hooks, tool pins, or publication workflows.
- Do not rewrite historical Superpowers specs or implementation plans, including their historical references to the deleted runbook.
- Do not add replacement tooling, tests, or unrelated documentation cleanup.
- Preserve `../Dockerfile.OpenCode2`, build context `..`, and the `devcontainer-opencode2-data` mount at `/root/.local/share/opencode` in contributor setup prose.
- Treat `docs/wiki/` as derived: inspect Source maps before edits, retain required metadata/sections, and use the actual edit date only on edited pages and index.
- Keep ARM64 doctl and publication verification gaps; migration completion is user-supplied context, not newly observed runtime evidence.
- Planning artifacts are not implementation changes. Do not begin implementation until the user reviews this plan and chooses an execution method.

## Review Focus

1. Obsolete paths/anchors in active docs: Step 6 searches all repository Markdown except historical Superpowers records and the external submodule.
2. Useful facts embedded in deleted guidance: Step 6 checks recipe/context, persistent storage, normal startup, and preserved contributor commands against source.
3. Over-broad cleanup: Step 8 checks the diff allowlist and preservation of v1 support, helper inventory, tests, and historical records.
4. Broken derived navigation/metadata: Step 7 checks relative links/fragments, Source map paths, index coverage, frontmatter, and edit dates.
5. False closure of unrelated gaps: Step 7 checks that ARM64 doctl and publication questions remain without new runtime-success claims.

---

## File structure

| Action / path | Responsibility |
| --- | --- |
| Delete `docs/opencode-v2-transition.md` | Retire the completed migration procedure. |
| Modify `README.md` | Remove only its migration section. |
| Modify `CONTRIBUTING.md` | Remove migration prerequisites/section; retain current v2 setup facts. |
| Modify `docs/wiki/README.md` | Update operations description and index date. |
| Modify `docs/wiki/overview.md` | Remove migration capability and runbook source. |
| Modify `docs/wiki/repo-map.md` | Correct guide/directory roles and remove runbook source; keep helper inventory. |
| Modify `docs/wiki/architecture.md` | Replace migration flow with current persistent storage. |
| Modify `docs/wiki/operations.md` | Remove migration procedure and version-drift work. |
| Modify `docs/wiki/open-questions.md` | Remove migration questions and their unused sources/confidence claims. |
| Audit `docs/wiki/configuration.md`, `docs/wiki/testing.md` | Edit only if the cleanup exposes related drift. |

### Task 1: Retire migration documentation and reconcile its derived wiki

**Files:** The exact documentation paths in the table above.
**Validation:** Existing `make test_source`, Git whitespace checks, and transient documentation inspection; no new test files.

**Interfaces:**
- Consumes: the approved spec; current `.devcontainer/devcontainer.json`, `.devcontainer/post-start.sh`, Dockerfiles, `Makefile`, scripts/tests, and wiki Source maps.
- Produces: active documentation with no migration prerequisites, deleted-runbook references, or removed-section references; unchanged normal contributor anchors and all three image variants.

- [ ] **Step 1: Establish the execution baseline.**

  Read applicable repository instructions, the approved spec, this plan, and
  `git status --short`. Preserve all pre-existing changes, including these new
  planning artifacts. Use `using-git-worktrees` before implementation when
  required by the selected execution skill; never lose an untracked spec/plan
  when moving workspaces. Record the baseline for the final diff comparison.

- [ ] **Step 2: Audit the current wiki before editing.**

  Load `repo-wiki-superpowers`; read its audit checklist, index, all content
  pages, and affected Source maps. Follow relevant sources and compare their
  recent history (`git log -1 --format='%cs %h %s' -- <source-path>`) against
  page dates and claims. Report findings in chat with page/line references
  before fixes: obsolete runbook/anchor links, migration questions, stale
  descriptions, and any related drift. Do not reopen the approved design.

- [ ] **Step 3: Capture the obsolete-reference baseline.**

  Run:

  ```sh
  git grep --untracked -n -i -E 'opencode-v2-transition|this-checkouts-opencode-transition|migration|cutover|rollback|transition' -- '*.md' ':!docs/superpowers/**' ':!superpowers/**'
  ```

  Expect matches in the runbook, README, contributor guide, and wiki.
  This demonstrates the documentation defect; do not add a permanent test
  that merely mirrors prose. Review any other active-document matches for
  relevant references rather than assuming the named files are exhaustive.

- [ ] **Step 4: Update the primary guides and delete the runbook.**

  Delete `docs/opencode-v2-transition.md`. Remove README's **OpenCode migration**
  section and contributor setup's preflight warning. Remove **This checkout's
  OpenCode transition** entirely. Add one short paragraph under **Development
  setup and Git hooks** describing the exact recipe/context and mount from
  Global Constraints, with persistence across recreation using the same volume.
  Preserve the existing open/rebuild/startup instructions and all other
  contributor commands. Do not introduce copy, cutover, rollback, or migration
  verification instructions elsewhere.

- [ ] **Step 5: Reconcile the affected wiki pages.**

  Apply the file-structure table and approved spec's page-by-page requirements.
  Rename architecture's **Data and migration flow** to **Persistent data** and
  describe the current mount without a migration workflow. Remove operations'
  entire transition section; keep build, upgrade, startup, and publication
  guidance. Remove the three migration questions, leaving doctl/publication
  questions. Remove all deleted-runbook Source map entries and prune other
  entries used only by removed claims. Preserve useful helper inventory and
  source-test coverage descriptions, not operational migration instructions.
  Correct related confidence notes, index wording, and edited-page dates.
  Audit configuration/testing but do not edit them without related drift.

- [ ] **Step 6: Check active references and retained user guidance.**

  Repeat Step 3's search. Expected: no deleted-runbook path, removed anchor,
  completed-migration guidance, or migration-verification question in active
  docs. Inspect any remaining matches for unrelated legitimate content.
  Check that the runbook is absent. Compare README and contributor diffs to
  verify all image variants, tool-table rows, asdf usage, normal startup,
  testing/build commands, and maintenance instructions remain. Verify the new
  paragraph's recipe/context/mount against `.devcontainer/devcontainer.json`;
  startup prose must still match `.devcontainer/post-start.sh`.

- [ ] **Step 7: Re-run the complete wiki audit and correct related drift.**

  Check contradictions, orphan/missing pages, stale claims, source/history
  drift, index integrity, and frontmatter. Resolve active relative links and
  heading fragments; verify every Source map path exists and every wiki page
  appears in the index. Check edited dates against the execution date and
  leave untouched pages' dates alone. Explicitly verify doctl/publication
  gaps remain and that no runtime/migration success was invented. Report
  findings with page/line references before any further fixes, then recheck.
  Exclude preserved historical specs/plans from live-link requirements.

- [ ] **Step 8: Run the acceptance gate and inspect the complete diff.**

  Run `make test_source` and `git diff --check`; expect exit 0 from both.
  Inspect `git diff --stat`, `git diff --name-status`, and the full diff,
  including new/untracked files separately. Apart from the new spec/plan,
  changes must be limited to documentation paths listed above (or an active
  documentation reference identified in Step 3). Confirm no historical record,
  script, test, image, workflow, or container configuration changed.
  Re-run affected checks after fixes. Do not run image builds or publication.
  Report failures/unavailable checks as such, not as success.

- [ ] **Step 9: Hand off the verified documentation diff.**

  Summarize removals, retained normal-use facts, wiki audit outcome, and exact
  check results. Commit only if authorized, using explicit reviewed paths and
  a documentation-only message such as
  `docs: remove completed OpenCode migration instructions`; never include
  unrelated staged work.

## Plan self-review

- Spec coverage: every removal, preservation rule, wiki-maintenance requirement,
  and acceptance check maps to Steps 2–8; no gaps found.
- Step scan: one coherent documentation deliverable, with a failing-reference
  baseline and final passing checks; no new implementation or permanent tests.
- Interface consistency: recipe/context/mount and preserved guide anchors match
  the spec and inspected source; no code interfaces are introduced.
- Review focus: all five risks have explicit inspections in Steps 6–8.
- Proportion: one task; no unrelated refactor, replacement tooling, or migration
  framework. Implementation remains pending plan review and execution choice.
