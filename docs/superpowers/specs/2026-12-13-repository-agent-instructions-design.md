# Repository-wide OpenCode instructions

Status: Approved by the user on 2026-12-13, including the authorization
qualification approved during implementation.

## Intent and scope

Preserve two selected conventions from `.github/copilot-instructions.md` as
persistent repository-wide OpenCode v2 guidance: literal `TODO:` markers for
outstanding code, test, and documentation work, and Conventional Commits v1.0.0
for every commit message the agent suggests or authors.

The user selected a root `AGENTS.md` and additionally requested deletion of the
stale Copilot instruction file. On further review, the user selected separate
roles for retained wiki planning records and inline `TODO:` markers, with
references to the applicable wiki skills.

## Approaches

- **Selected: root `AGENTS.md`.** OpenCode v2 automatically discovers this
  repository-wide instruction file without changing existing configuration.
- **Alternative: a dedicated Markdown file configured through `instructions`
  in `opencode.json`.** Supported, but adds unnecessary configuration wiring.
- Loading the entire Copilot file would import excluded rules and stale
  Superpowers guidance, so it does not satisfy the requested scope.

For retained work and TODOs:

- **Selected: separate roles.** Keep ideas and planned work in the wiki roadmap,
  unresolved questions in the wiki open-questions page, and concrete local work
  as inline `TODO:` markers. Link related records rather than duplicating task
  lists. Keep Superpowers specs and plans as detailed design/execution records.
- **Alternative: TODO-tagged wiki backlog.** Also mark actionable wiki entries
  with `TODO:`. This exposes more work in Todo Tree but mixes local reminders
  with repository planning and adds synchronization overhead.

## Changes

Create root `AGENTS.md` containing exactly:

```markdown
# Repository instructions

- Use `repo-wiki-superpowers` for wiki maintenance and wiki context
  during brainstorming, planning, and design. Use `personal-repo-wiki`
  for retained ideas and planned work.
- When authorized to retain planned work or unresolved questions, use
  `docs/wiki/roadmap.md` or `docs/wiki/open-questions.md`, respectively;
  distinguish intent from verified delivery.
- Use the exact marker `TODO:` for concrete outstanding code, test,
  or documentation work near the relevant material so VS Code Todo Tree
  can identify it. Link related wiki records rather than maintaining
  duplicate task lists.
- All commit messages you suggest or author must comply with
  [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).
```

The skill references invoke their existing workflows rather than reproducing
them. They do not authorize unsolicited wiki edits, automatic backlog capture,
or treating tentative ideas as commitments. An unresolved question does not
automatically require a `TODO:` marker; neither does every roadmap entry.
The TODO rule still covers all three categories: code, tests, and documentation.

Use these record boundaries:

| Record | Role |
| ------ | ---- |
| `docs/wiki/roadmap.md` | Retained ideas and planned work, with intent/status under `personal-repo-wiki` |
| `docs/wiki/open-questions.md` | Unresolved questions and verification gaps |
| Inline `TODO:` | Concrete unfinished work near the relevant code, test, or documentation |
| Superpowers specs and plans | Detailed design and execution records, linked from wiki records when relevant |

Do not move or replace Superpowers specs/plans. When authorized to capture
roadmap material in future work, use the personal skill's roadmap convention
and link relevant specs/plans instead of copying their task lists. The roadmap
does not currently exist; this change defines its role without creating an empty
page or capturing new entries.

Delete `.github/copilot-instructions.md`. Migrate no other rules, including its
separate commit-message banned-word rule.

Update `docs/wiki/configuration.md` to document automatic root instruction
loading alongside Superpowers and references to the wiki workflows.
Update `docs/wiki/repo-map.md` to list `AGENTS.md`.
Update their source maps and date metadata; refresh index metadata if needed.
Keep the wiki descriptive rather than duplicating the rules as another
instruction source.

## Constraints and non-goals

Leave `opencode.json`, Superpowers, unrelated configuration, and user changes
untouched. Do not add hooks, CI enforcement, Todo Tree configuration, or new
enforcement tests. Do not rewrite existing TODOs, historical commits, or
historical design/plan records, including their references to the legacy file.
Perform no other legacy-file removal or cleanup.
Do not create a roadmap, populate a backlog, migrate existing work records, or
change the reusable skills. Do not install or reconfigure skills as part of
this change.

## Discovery and acceptance

The current OpenCode v2 documentation was consulted on 2026-12-13:

- <https://opencode.ai/docs/instructions>
- <https://opencode.ai/docs/config>

It documents automatic repository-root `AGENTS.md` discovery when project
instruction discovery is enabled, including from repository subdirectories.
Instructions combine with existing skill guidance; no configuration change is
required. Disabling project discovery or opening a workspace outside the
project is outside this guarantee.

Acceptance requires the exact instruction file above, deletion of the Copilot
file, consistent affected wiki pages, and no unrelated changes. The instructions
must distinguish wiki planning records from inline TODOs, reference the wiki
skills, and retain both the three-category TODO rule and the suggested/authored
commit-message rule. Discovery
support is verified against current v2 documentation; runtime loading has not
been exercised and must not be reported as runtime-tested.

Automatic loading applies to the `AGENTS.md` guidance. Referenced skills are
loaded through the normal skill workflow, not by embedding their full contents.
Both skills are available in the current session; this change does not guarantee
their installation in other environments. If a required skill is unavailable,
disclose that gap rather than silently substituting another workflow.

## Validation

- Review the complete diff and run `git diff --check`.
- Check exact instruction wording, the deletion, affected wiki links, source
  maps, and metadata.
- Check that wiki planning, open questions, inline TODOs, and detailed
  specs/plans retain their distinct roles without duplicate task-list mandates.
- Confirm no empty roadmap, new backlog entries, or skill/configuration changes
  were introduced.
- Run existing `pre-commit run --all-files`, whose always-run source hook
  invokes `make test_source`.
- Do not use `make pre-commit` as a check: it autoupdates hook pins.
- No image build is needed for this instruction/documentation-only change.

These repository checks do not themselves prove OpenCode instruction discovery.
Report unavailable or failing checks rather than claiming success.

## Wiki context used

- `docs/wiki/README.md` — index used to select relevant pages.
- `docs/wiki/repo-map.md` — repository paths and affected instruction-file listing.
- `docs/wiki/architecture.md` — boundaries between repository and image behavior.
- `docs/wiki/open-questions.md` — existing runtime verification limits.
- `docs/wiki/configuration.md` — current OpenCode plugin and skill setup.
- `docs/wiki/testing.md` — existing source and commit gates.

The loaded `repo-wiki-superpowers` skill and its wiki schema establish the
public context/maintenance workflow and the open-questions page's role.
The loaded `personal-repo-wiki` skill, OpenCode binding, and roadmap convention
establish roadmap intent/status, delivery evidence, authorization boundaries,
and composition with the public skill. These are installed skill sources,
not files maintained in this repository.

## Source-grounding notes

- **Confirmed-from-source:** `.github/copilot-instructions.md` contains the two
  selected conventions and excluded rules. `opencode.json` loads Superpowers
  and curated skills without configured instructions. Root `AGENTS.md` and
  `CLAUDE.md` are absent. `Makefile`, `.pre-commit-config.yaml`, and
  `CONTRIBUTING.md` establish the existing validation commands. Recent commits
  use Conventional Commit formatting.
- **Inferred-from-source:** no image rebuild or new enforcement mechanism is
  needed for this instruction/documentation-only change.
- **Confirmed from wiki and loaded skills:** the wiki has an open-questions
  page but no roadmap. The public skill does not prescribe a roadmap; the
  personal extension supplies that convention. Both retain source grounding
  and distinguish authorized wiki operations from implementation.
- **Still-uncertain:** runtime instruction discovery has not been exercised;
  support is established by current v2 documentation. Skill availability outside
  the current environment is not established by this repository change.

## Review gate

The user approved this design and its implementation plan, selected
`executing-plans` in an isolated worktree, and approved the explicit
authorization qualification after review.
