---
title: RM-021 — Commit standards and enforcement
type: operations
updated: 2027-01-01
confidence: high
---

# RM-021 — Commit standards and enforcement

[Phase 1 of 6](../roadmap.md#rm-021) · First project in this program.
Use the [working agreement](../roadmap.md#working-agreement) and draft a
prompt for this project alone. Recheck the sources at handoff.

## Outcome

Every new commit carries its author's explicit assessment of how the change
affects consumers of the three images. Coding agents write the messages.
Give them a precise rule in `AGENTS.md`, working examples in `CONTRIBUTING.md`
and an error they can correct without guessing. Apply the same rule in Git
and CI. This phase produces a validated set of declarations for Phase 2.

## Commit policy

Retain Conventional Commits. Require exactly one `Release-Bump` trailer in
the final trailer block, separated from the body by a blank line. The key
has the spelling shown below. Values are lowercase. There is no default,
including for documentation, tests, metadata and merge commits.

| Trailer | Meaning for consumers | Example |
| --- | --- | --- |
| `Release-Bump: patch` | Compatible fix or maintenance | Fix a tool install path, update a compatible pin, edit documentation |
| `Release-Bump: minor` | New backward-compatible capability | Add Ansible to the base |
| `Release-Bump: major` | Incompatible change | Change Ubuntu generation or remove a supported tool |

```text
docs: clarify image selection

Release-Bump: patch
```

```text
feat(image): add Ansible to the base image

Release-Bump: minor
```

```text
build(base)!: move the base image to Ubuntu 26.04

Release-Bump: major
```

The trailer controls release impact. A `feat` in internal tooling can be a
patch for image consumers. Reject a Conventional Commits breaking indicator
paired with a lower bump. Never infer a missing value from the subject,
filenames, a PR label or another commit. Unrelated trailers such as
`Signed-off-by` may coexist.

## Work to cover in the prompt

1. Give the local hook and CI one message validator. Parse trailer structure
   and check cardinality before interpreting the value. A sentence in the
   body or a quoted example must not satisfy the requirement. Preserve the
   proposed message. Return a failure with the reason, offending commit
   identifier when available and a valid correction.
2. Install `commit-msg` alongside the existing `pre-commit` hook through
   normal startup and the documented install paths. Keep the source suite
   and file linters on their original stages. The existing `docs/` exclusion
   belongs to source tests. It must never exempt a message from validation.
   Repeated startup must preserve existing hooks and the checkout protections.
3. In CI inspect every real commit introduced by the push, including an
   invalid middle commit and any real merge commit. Ensure enough history
   is available. A bypassed local hook must still block publication.
   A check after a direct push cannot undo the push. Report a correction
   path. Preserve the existing read-only treatment of other CI events.
4. Coordinate with [RM-020](../roadmap.md#rm-020). Its all-files lint run
   serves another purpose. A commit-message check needs actual messages.
   Reuse the existing CI and source-test structure where practical.

## Start enforcement without rewriting history

At intake, local `main` at `8164c53` had 25 commits beyond GitHub's
`9a52d29`. None carried this trailer. Recheck both tips before rollout.
Name an explicit first enforced commit or equivalent boundary and show
what happens when old and new commits arrive together. Keep pre-policy
history valid, cover all later commits and fail if the required history
cannot be read. Do not rewrite the existing commits.

## Verification and handoff

- Use disposable Git repositories and the installed hooks. Accept all three
  values, a docs-only commit and a valid message with another trailer.
  Verify each rejection leaves the branch tip unchanged.
- Reject missing, empty, unknown, incorrectly cased and duplicate declarations
  (including identical duplicates), misplaced examples and contradictory
  breaking-change messages. Exercise `!`, `BREAKING CHANGE:` and
  `BREAKING-CHANGE:` alongside trailers. Check Git's actual parsing of spaces
  in footer keys on the supported toolchain.
- Prove the CI validator rejects a push containing a locally bypassed invalid
  commit even when its tip is valid. Test a valid multi-commit push, the
  historical boundary, repeat installation and the existing staged-file checks.
  The current hook fixture extracts only `source-tests`. Exercise the real
  message hook as well.
- Run focused BATS and `make test_source`. Record the integration SHA,
  effective boundary, local results and evidence of CI enforcement. Update
  contributor, agent and wiki guidance. Keep version arithmetic, Git tagging
  and changes to the registry out of this phase.

After verification, name [RM-022](../roadmap.md#rm-022) as next and stop.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `AGENTS.md` — Conventional Commits, source policy and BATS requirements.
- `CONTRIBUTING.md` — installation and local validation instructions.
- `.pre-commit-config.yaml` — existing local source hook and path filters.
- `Makefile` — hook installation, startup and full validation commands.
- `.github/workflows/image-build.yaml` — current checkout and publication conditions.
- `tests/test-validation-hooks-support.bats` — direct message validation.
- `tests/integration/test-validation-hooks.bats` — isolated Git commits and installed hooks.
- `tests/integration/test-container-startup.bats` — repeated startup, hooks and checkout isolation.
- `tests/test_helper/native-workflow.jq` — assertions on CI steps and job dependencies.
- `tests/test-native-ci-support.bats` — release eligibility and failure scenarios.
- `docs/wiki/testing.md` — local file checks and CI boundaries.
- [Git trailers](https://git-scm.com/docs/git-interpret-trailers) and [pre-commit message hooks](https://pre-commit.com/#commit-msg) — parser and hook interfaces.
- [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) — subject and breaking-change syntax.

## Confidence / gaps

- Solid: the existing hook configuration filters staged files. The owner requires
  an explicit release classification for every new commit.
- Uncertain / to verify: the live rollout boundary and recovery after a rejected
  direct push need a design decision. The recorded SHAs are an intake snapshot.
