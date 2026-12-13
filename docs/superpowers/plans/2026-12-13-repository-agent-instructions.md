# Repository Agent Instructions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Automatically provide the approved repository conventions to OpenCode v2, separate wiki planning from inline TODOs, and remove stale Copilot instructions.

**Architecture:** Root `AGENTS.md` supplies automatically discovered guidance alongside existing Superpowers skills. The wiki describes the setup without becoming a second instruction source; roadmap entries, open questions, inline TODOs, and detailed specs/plans retain distinct roles.

**Tech Stack:** Markdown, OpenCode v2 instruction discovery, existing pre-commit/source checks.

**Spec:** [Repository-wide OpenCode instructions](../specs/2026-12-13-repository-agent-instructions-design.md). The user approved the spec and plan on 2026-12-13 and chose `executing-plans` in an isolated worktree.

## Global Constraints

- Copy the proposed `AGENTS.md` exactly from the approved spec.
- Retain exact `TODO:` markers for code, test, and documentation work.
- Require Conventional Commits v1.0.0 for suggested and authored messages.
- Reference `repo-wiki-superpowers` and `personal-repo-wiki`; do not reproduce or modify their workflows.
- Leave `opencode.json`, Superpowers, unrelated configuration, and user changes untouched.
- Delete only `.github/copilot-instructions.md`; migrate no other legacy rules.
- Do not create a roadmap, populate a backlog, or migrate existing records.
- Do not add hooks, enforcement tests, CI rules, or Todo Tree configuration.
- Do not rewrite existing TODOs, historical commits, or historical design/plan records.
- Do not use `make pre-commit` as a check: it autoupdates hook pins.
- Do not run image builds or claim runtime instruction loading was tested.

## Review Focus

These are document-review cases, not new automated enforcement tests:

1. A tentative idea remains tentative; wiki guidance must not authorize unsolicited capture or imply commitment.
2. An unresolved question or roadmap entry need not have `TODO:`; local code, test, and documentation reminders still use that exact marker.
3. Wiki retention must not replace Superpowers specs/plans or mandate duplicate task lists.
4. Automatic instruction discovery must not be confused with automatic skill installation or runtime-tested loading.
5. Removing legacy instructions must not migrate excluded rules, rewrite historical references, or disturb unrelated settings.

---

## File Map

| Action | Path | Responsibility |
| ------ | ---- | -------------- |
| Create | `AGENTS.md` | Exact approved repository-wide guidance |
| Delete | `.github/copilot-instructions.md` | Remove stale legacy instructions |
| Modify | `docs/wiki/configuration.md` | Describe discovery, wiki workflow references, and verification limits |
| Modify | `docs/wiki/repo-map.md` | List and source-map the new root instruction file |
| Conditional | `docs/wiki/README.md` | Refresh index date only if the index itself changes |
| Modify | `docs/superpowers/specs/2026-12-13-repository-agent-instructions-design.md` | Record approval without changing the approved design |
| Maintain | `docs/superpowers/plans/2026-12-13-repository-agent-instructions.md` | Track execution and verification |

## Task 1: Install the Repository Instructions and Align Documentation

**Files:** All paths in the file map. No production code or test files change.

**Interfaces:**
- Consumes: the exact fenced `AGENTS.md` content in the approved spec, current wiki pages, and existing OpenCode plugin/skill configuration.
- Produces: automatically discoverable root guidance, removal of the legacy file, and consistent wiki descriptions. No new software API.

- [x] **Step 1: Recheck instructions, execution workspace, and baseline.**

  Follow the chosen execution skill and `using-git-worktrees` where required.
  Inspect `git status --short` and the diff before edits. The planning baseline
  contains an untracked spec and this new plan, but no implementation changes.
  If executing in a worktree, ensure both documents are available there without
  discarding or overwriting files in the original checkout.
  Read applicable instructions, the spec, `docs/wiki/README.md`, relevant wiki
  pages, `opencode.json`, and `.github/copilot-instructions.md`.
  Before wiki edits, read the loaded public wiki skill's schema and page templates.
  If a required skill is unavailable, stop the affected work and disclose it;
  do not install skills or silently substitute a workflow.

- [x] **Step 2: Record approval in the design record.**

  Change its opening status to `Approved by the user on 2026-12-13; implementation pending.`
  Replace its closing review-gate paragraph with a statement that design approval
  is recorded and implementation awaits plan review and execution-method selection.
  Preserve all approved requirements and historical records.

- [x] **Step 3: Create `AGENTS.md` with the spec's exact fenced content.**

  Copy only the proposed file body, not its surrounding explanation or fences.
  Expected result: four bullets covering wiki skills, retention locations,
  concrete inline TODOs, and suggested/authored Conventional Commit messages.
  Do not add an `instructions` setting to `opencode.json`.

- [x] **Step 4: Delete `.github/copilot-instructions.md`.**

  Delete only this file. Preserve references in historical specs/plans; do not
  transfer the banned-word rule or legacy Superpowers protocol.

- [x] **Step 5: Update `docs/wiki/configuration.md`.**

  Extend the existing “Devcontainer and OpenCode” section to describe root
  `AGENTS.md` discovery alongside unchanged plugin/skill configuration.
  Link to `../../AGENTS.md` and the current v2 instructions documentation:
  `https://opencode.ai/docs/instructions`.
  Describe the skill references and separate record roles without duplicating
  the four rules. State that the roadmap does not yet exist and is not created
  by this change; do not link to a nonexistent roadmap.
  Note that skill availability elsewhere and runtime loading are unverified.
  Add `AGENTS.md` to `## Source map`, cite the external documentation URL, and
  put verification limits in `## Confidence / gaps`.
  Set `updated:` to the actual edit date.

- [x] **Step 6: Update `docs/wiki/repo-map.md`.**

  Add an `AGENTS.md` row describing repository-wide OpenCode conventions and wiki
  workflow guidance, plus a corresponding `## Source map` entry.
  Set `updated:` to the actual edit date. Keep existing index links unchanged:
  no wiki page is added or removed. If the index itself needs editing, refresh
  its date; otherwise leave it untouched.

- [x] **Step 7: Review the documents against all five Review Focus cases.**

  Inspect actual file contents and assert each case has the expected outcome.
  Compare `AGENTS.md` byte-for-byte with the spec's fenced proposal.
  Confirm the legacy file is absent, historical references are untouched,
  the roadmap remains absent, and all added relative links resolve.
  Confirm only the file-map paths changed and `opencode.json` is unchanged.
  Do not introduce automated tests for these prose-only changes.

- [x] **Step 8: Run existing validation.**

  Run `git diff --check` and `pre-commit run --all-files`.
  Expected: no whitespace errors and exit status zero for pre-commit, including
  the always-run `source-tests` hook (`make test_source`).
  New files must be tracked for all-files hooks to include them: stage only
  the intended paths after reviewing the diff, preserving unrelated staging.
  If hooks change files, review those changes and rerun checks.
  Do not autoupdate hooks or provision new dependencies as a check workaround.
  If setup is unavailable, report the exact blocker and do not claim passing.

- [ ] **Step 9: Review and record the final result.**

  Inspect both staged and unstaged diffs and `git status --short`.
  Record the actual check outcomes in the execution handoff; distinguish
  documentation-backed discovery from untested runtime loading.
  Finish the chosen execution workflow's required review before committing.
  Commit only the reviewed file-map paths with a Conventional Commit message,
  for example `docs: establish repository-wide OpenCode instructions`.
  Do not include unrelated staged changes, push, or publish.

## Plan Self-Review

- Spec coverage: exact guidance, selected approach, legacy deletion, wiki updates,
  limits, and validation all map to Task 1.
- Scope: one independently reviewable instruction/documentation change; splitting
  it would separate the guidance from the wiki that describes it.
- Interfaces: file-based only; no application signatures or new dependencies.
- Review Focus: each of the five document cases is checked in Step 7.
- Validation: existing repository checks only; no invented behavioral or discovery tests.

## Execution Handoff

The user selected **Native**, using `executing-plans` in an isolated worktree.
Baseline `make test_source` passed: 69 Python tests and 59 BATS checks.
The temporary content check failed before implementation and passed afterward.
After review, the user approved an explicit authorization qualifier; its
temporary content check failed before the edit and passed afterward.
`git diff --cached --check` and `pre-commit run --all-files` passed; the latter
ran source tests, yamllint, shellcheck, actionlint, Ruff check, and Ruff format.
OpenCode v2 discovery was verified against documentation; no formal runtime
discovery test was performed.
