# RM-004: Exercise commit protection through Git

## Intent and scope

Replace `tests/test_validation_hooks.py` with BATS scenarios that show what
happens when a developer commits: the real `source-tests` hook checks staged
content and leaves a rejected change intact. Keep the checkout usable without a
follow-up project. Leave hook policy, startup, and dependency setup alone. Add
no repository-authored Python, including inline code and fixtures.

## Approaches

- **Selected (owner approval, 2026-12-19):** Run real Git, pre-commit, and GNU
  Make in a disposable repository with a small `test_source` fixture target.
  This covers the hook handoff and staged content without recursively running
  the source suite.
- **Copy the production Makefile:** Replace its source runner in the fixture
  to avoid recursion. This would test one more handoff, at the cost of coupling
  these cases to unrelated production Make targets and overlapping the
  source-runner checks.

## Scenarios and test dispositions

| Original test | Failure it protects against | Replacement |
| --- | --- | --- |
| Registration runs once without filenames | The source hook is skipped, runs more than once, or gives Make extra arguments | Fold into the two real commit cases below. Verify Make's exact arguments rather than snapshotting the YAML fields. |
| Valid config-only commit | A legitimate config edit is blocked or goes unchecked | Require success and exactly one `make test_source` call with no filenames. |
| Deletion-only commit | The commit slips through when the required config is deleted | Require rejection for `configuration missing` and the same exact Make call. |
| Invalid staged config and unstaged repair | The hook checks the repaired working copy instead of the index, or rejection loses changes | Require `configuration invalid` and compare HEAD, index contents, and working-copy bytes before and after the rejection. |
| Missing dependencies | The hook lets a commit through when validation cannot run | Omit jq from the fixture tool path and require a tool-specific rejection. Leave installation diagnostics to setup coverage. |

Use a fresh repository under BATS temporary storage for each scenario. Copy the
local `source-tests` stanza verbatim from `.pre-commit-config.yaml`; keep remote
hooks out of the fixture. Run real `pre-commit install` and `git commit` with a
clean environment, isolated home and pre-commit cache, an empty Git template,
and an explicit tool path. Keep Git transport disabled. No fixture command may
write to the developer's repository or personal configuration. A recording
`make` executable logs every argument and forwards the unchanged argument list
to GNU Make. The fixture target checks one JSON file with jq and never calls the
real source runner. Existing CLI tools are sufficient; no Go helper is needed.

Register `tests/test-validation-hooks-support.bats` in `tests/run-source-tests.sh`
and update `tests/test_validation_contracts.py`'s suite list in the same change.
With the old suite still present, show that `pass_filenames: true` in a
disposable hook config trips the Make-argument assertion, then show that all
replacement cases pass with the real config. Only then remove the Python suite.
Run the focused suite via `bash tests/run-bats.sh` and `make test_source`.

Update the contributor guide and affected wiki pages, checking every `## Source
map` against the changed or removed paths. Preserve historical records and date
each changed wiki content page. Record delivery only after confirming the
implementation commit and passing checks on the actual default branch. Record
results or gaps, refresh the roadmap summary, audit the full wiki and roadmap,
fix drift, and recheck. Keep local verification distinct from CI and
publication. Report the next eligible project without starting it.

## Wiki context used

- [Wiki index](../../wiki/README.md) locates the source validation pages.
- [Roadmap](../../wiki/roadmap.md#rm-004) establishes eligibility and scope.
- [Testing](../../wiki/testing.md), [repo map](../../wiki/repo-map.md), and
  [architecture](../../wiki/architecture.md) describe source-suite selection,
  the commit gate, and the boundary with image checks.
- [Open questions](../../wiki/open-questions.md) provides the boundary for
  historical runtime and publication evidence.

## Source-grounding notes

- **Confirmed:** [The local hook](../../../.pre-commit-config.yaml) uses
  `make test_source`, `always_run: true`, and `pass_filenames: false`.
  The existing Python suite logs from a recipe's checker rather than at the Make
  executable boundary. The [source runner](../../../tests/run-source-tests.sh)
  and its [selection tests](../../../tests/test_validation_contracts.py)
  enumerate the source suites. The [BATS-first test review](2026-12-18-bats-first-design.md#test_validation_hookspy-5)
  records original dispositions as guidance.
- **Inferred:** A narrow fixture can check the real commit, hook, and Make
  handoff without testing source runner internals again.
- **Still to verify:** The regression demonstration, focused and full source
  checks, and their results on the integrated commit. Neither `wiki-context`
  nor `llm-wiki` was available during design.
