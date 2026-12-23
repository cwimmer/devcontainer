# RM-018 — Remove Ruff hooks and verify the program outcome

Remove the last hooks aimed at retired Python tests. Establish whether
[RM-001](../../wiki/roadmap.md#rm-001) is complete from the integrated result.
[RM-017](../../wiki/roadmap.md#rm-017) is delivered, making
[RM-018](../../wiki/roadmap.md#rm-018) the next eligible project.

## Approaches

The owner selected **A** on 2026-12-23: make the minimal change, inventory
once, and compare failures with an unchanged baseline. **B** would run full
validation twice even on success, at the cost of another image build cycle.
**C** would make the inventory repeatable with a maintained checker for a
one-time retirement. Neither extra cost is justified.

## Change and test decisions

Delete the entire `astral-sh/ruff-pre-commit` block, including its revision,
`ruff-check`, `ruff-format` and file filters. Delete the root `ruff.toml`
and its sole setting, `target-version = "py310"`. Preserve the source hook and
yamllint, ShellCheck and actionlint definitions exactly. Name the remaining
linters in [CONTRIBUTING.md](../../../CONTRIBUTING.md) and distinguish
file matching from the full source run. Keep setup, autoupdate, offline
testing, downstream Python tools and installation, CI and publication intact.

Use the [original review](2026-12-18-bats-first-design.md) as guidance.
RM-016 already retired the Ruff pin and loader checks. The current hook
suite protects staged content, selection and failure handling; the full
validation suite checks Make ordering and failure propagation with stubs.
Neither proves that the external linters run. Review affected cases against
their actual failures; consolidate only after demonstrating surviving
coverage. No new suite, permanent absence test or replacement runner is
expected. Follow the [testing policy](../../../AGENTS.md#testing-philosophy).

## Evidence required

1. Inventory tracked paths and contents, including extensionless scripts,
   shebangs, inline commands, heredocs and fixture generators. Inspect
   ambiguous generated bodies, including shell doubles named `python3`.
   Report first-party Python separately from historical examples, external
   submodules, tool installation and CLI invocations. Trace Make, hooks,
   CI and wrappers to the source and runtime suites; reconcile suite selection
   with disk and verify that focused Go checks run through BATS only.
2. Validate the config. In disposable checkouts demonstrate rejection of
   bad staged content and invalid YAML, shell and workflow inputs by the
   intended hooks, then verify repaired controls. Run the hook, source-runner
   and full-validation BATS suites through `bash tests/run-bats.sh`.
3. Run unfiltered `make test_source` and real `make test_all`. Record the
   revision, environment, results and stages reached: all-file hooks,
   AMD64 and ARM64 builds of base and both variants, host-native base
   smoke and runtime BATS (including Python, pip, venv, pipx and Commitizen),
   v1 version and v2 verification. Derived recipes use the published base.
   Report mocks, local builds, native execution, hosted CI and registry
   publication separately. No push or publication is required.
4. Reproduce failures at pre-change `e4d79d9` with matching tools, inputs
   and environment, preserving symlinks. Compare failing cases, diagnostics
   and stages; investigate discrepancies. RM-017's Updatecli failures are
   a lead, not proof. A matching baseline explains a failure but does not
   satisfy a failed gate. Record blocked stages and unresolved differences.

## Integration and reporting

Preserve unrelated edits, including the owner's RM-013 closure, separately
from RM-018 commits. Check all wiki source maps for changed paths, update
affected pages in the same change and date edited content pages. Perform
the full wiki and roadmap audit, report findings before fixes and recheck.

Tie delivery evidence to the exact implementation on default branch `main`.
Require the inventory, hook checks, focused tests and both real Make gates
to pass before recording RM-018 delivery. For RM-001 also reconcile each
active child outcome, including migration retirement, current storage
coverage and working downstream tools. Count RM-012 and RM-013 as owner-
superseded, never delivered. Keep unverified outcomes open and identify
missing evidence. Update the program summary and name the next eligible
project without starting it. RM-019 is an idea; RM-020 is separate planned work.

## Wiki context used

- [Roadmap](../../wiki/roadmap.md) and [testing](../../wiki/testing.md):
  sequencing, prior evidence, hook behavior and validation boundaries.
- [Repo map](../../wiki/repo-map.md), [architecture](../../wiki/architecture.md)
  and [open questions](../../wiki/open-questions.md): ownership, image
  ancestry and limits of historical publication evidence.
- [Overview](../../wiki/overview.md), [configuration](../../wiki/configuration.md)
  and [operations](../../wiki/operations.md): contributor and hook references.

## Source-grounding notes

- **Confirmed from source:** `.pre-commit-config.yaml` limits Ruff to Python
  test paths. `tests/test-validation-hooks-support.bats` extracts the local
  hook only. `tests/run-source-tests.sh` selects twelve suites. `Makefile`
  clears `SKIP` before all-file validation and gates image work on success.
- **Inferred:** removing the Ruff block should require no runner changes.
- **Still uncertain:** final inventory, real gate results and integrated
  delivery. Earlier image or hosted results cannot establish these.
