# Repository instructions

- Prefer native defaults. Introduce explicit constraints only when they
  address a demonstrated failure mode or a stated requirement.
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

## Commit messages

Every suggested or authored commit, including docs, tests, metadata, empty
commits and merges, must follow [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/).
Use `type(scope)!: description` with a nonempty type and nonblank description.
Scope and `!` are optional; a supplied scope must be nonblank. Leave a blank
line after the subject and before the final trailer block. Include exactly
one single-line, column-one `Release-Bump: patch`, `Release-Bump: minor` or
`Release-Bump: major` there, spelled exactly as shown.

Assess consumers of the base and both OpenCode images together: `patch` for
compatible fixes or maintenance, `minor` for backward-compatible capabilities,
`major` for incompatibilities. Never infer impact from type, files, PR metadata
or other commits. A subject `!` immediately before `:` or a line starting
with `BREAKING CHANGE:` or `BREAKING-CHANGE:` requires `major`. Indent
examples. Use Git-recognized trailers such as `Refs: #123`.
See [examples and recovery](CONTRIBUTING.md#commit-messages).

## Testing philosophy

- Start with the failure a test protects against. Test observable behavior,
  consolidate duplicate coverage, and retire tests when the need disappears.
- Use BATS as the repository's test framework. Prefer existing command-line
  tools for assertions and Bash helpers for reusable orchestration.
- When a check would be difficult to express clearly and reliably in Bash,
  have BATS invoke a focused Go program or Go test.
- Do not add repository-authored Python, including inline scripts and test
  fixtures. Keep the Python runtime and Python-based tools provided to
  downstream image users.
