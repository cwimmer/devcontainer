# RM-002: Separate Live Devcontainer Checks Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Validate the live v2 devcontainer independently of the volume-copy code.

**Architecture:** A dedicated source BATS suite runs one jq filter against the checked-in files and disposable fixtures. Once it proves the contract, remove overlapping config-only Python checks and keep the existing copy and workflow checks.

**Tech Stack:** BATS, Bash, jq, existing Make and source runner.

**Spec:** [2026-12-19-rm-002-devcontainer-contract-design.md](../specs/2026-12-19-rm-002-devcontainer-contract-design.md)

## Global Constraints

- Follow [AGENTS.md](../../../AGENTS.md#testing-philosophy) and the [program working agreement](../../wiki/roadmap.md#bats-first-refactoring-program). Prove the replacement before deleting overlapping tests.
- Each `.devcontainer` file must contain one valid JSON object; preserve the exact approved values from the spec and allow unrelated keys. Report the offending file or field.
- Keep all 11 copy scenarios, unrelated Python checks, and downstream Python and Python-based tools. Add no repository-authored Python (including generated fixtures and inline code) or dependencies. The existing suite-selection expectation needs only one additional suite name.
- Preserve the offline source gate and the separate runtime gate. No image, startup, configuration, or Docker volume changes. Do not start RM-003.
- Review before integration. Mark RM-002 delivered only after verifying the implementation commit on the actual integration branch. Run the combined wiki and personal roadmap audit, report findings before edits, fix drift, and recheck.

## Review Focus

- An empty file fails with its filename; jq must not treat a zero-document input as a pass.
- Two JSON objects in the same file fail even if the first is valid.
- A non-object lock root fails at the lock file, rather than producing a misleading config error.
- Unrelated config or lock keys do not invalidate an otherwise approved config.
- A forbidden lifecycle key present with `null` still fails; key absence is the contract.

---

## File map

| Files | Responsibility |
| --- | --- |
| `tests/test-devcontainer-support.bats`, `tests/test_helper/devcontainer-contract.jq` | Real files, isolated mutations, one config/lock check and its diagnostics |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Explicit allowlist and default selection expectation; retire the duplicate config class after replacement |
| `tests/test-opencode-support.bats`, `tests/test_opencode_helpers.py`, `tests/test_helper/data_copy_assertions.py` | Retire config-only callers and branches; preserve copy and workflow behavior |
| `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md`, `docs/wiki/architecture.md`, `docs/wiki/roadmap.md` | Document the suite and update affected Source maps and delivery evidence; inspect the remaining wiki pages for citation and audit drift |

### Task 1: Prove the independent contract

**Files:** Create `tests/test-devcontainer-support.bats`, `tests/test_helper/devcontainer-contract.jq`. Modify `tests/run-source-tests.sh`, `tests/test_validation_contracts.py`, `CONTRIBUTING.md`, and affected wiki content.

**Interfaces:** In the new suite, `check_devcontainer CONFIG_PATH LOCK_PATH` returns 0 for approved files or a nonzero jq status with a file/field diagnostic. Both paths are explicit. Call the filter with `jq -ne --slurpfile config "$1" --slurpfile lock "$2" -f "$REPO_ROOT/tests/test_helper/devcontainer-contract.jq"`. Use existing `common.bash` and BATS assertions.

- [ ] **Set up execution.** Use the git-worktree workflow at execution time. Check that the isolated checkout includes the approved spec and latest intended `main`, that RM-002 is still eligible, and that the source dependency check works. If provisioning is needed, use the existing `make setup_tests` entry point before validation.
- [ ] **Pin default selection.** Add `devcontainer` to the existing tuple in `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. With `env_dir="$(python3 tests/test_helper/test_environment.py check)"`, run `PYTHONPATH=tests "$env_dir/venv/bin/python" -m unittest test_validation_contracts.SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. Expect the missing `test-devcontainer-support.bats` to fail the assertion.
- [ ] **Register the source suite.** Append `"$repo/tests/test-devcontainer-support.bats"` to the runner's `files` array. Rerun the same selection test; it must pass. Focused selection will be exercised through the real wrapper below.
- [ ] **Write the BATS cases.** The real-files case uses `run check_devcontainer "$REPO_ROOT/.devcontainer/devcontainer.json" "$REPO_ROOT/.devcontainer/devcontainer-lock.json"` and `assert_success`. Every negative case uses fresh copies in a directory under `$BATS_TEST_TMPDIR` with a space in its name. For JSON rewrites assert the mutation command succeeds; run the check with the mutated pair, then `assert_failure` and `assert_output --partial` with the expected field or filename. Print the mutation label for any grouped cases. Use these cases:

  | BATS case | Inputs and expected outcome |
  | --- | --- |
  | `checked-in devcontainer configuration passes` | Real config and lock pass. |
  | `devcontainer accepts unrelated keys` | Add `remoteUser: "root"` to config and `unrelated: true` to lock; pass. |
  | `devcontainer rejects wrong build and mounts` | Change `build.dockerfile` to `../Dockerfile.OpenCode`, `build.context` to `.` or `build.options` to `[]` one at a time; each names its field. Replace mounts with the old `devcontainer-opencode-data` name, replace with a `/root/.config/opencode` volume, append an extra volume, or use `[{}]`; each names `mounts`. |
  | `devcontainer rejects wrong lifecycle` | Set `postStartCommand` to `"migrate"`, then to `["bash", ".devcontainer/post-start.sh", "extra"]`; change `waitFor` to `"postCreateCommand"`. Test each forbidden name from the spec separately, setting its value to `null`; each failure names the changed field. |
  | `devcontainer rejects wrong feature and lock` | Delete the required feature, rename it to `:2`, or set its options to `{"moby":false}`. Change lock `version` to `"4.0.0"`, `integrity` to `"sha256:wrong"`, or `resolved` to a different repository with the correct digest; each names the targeted feature or lock field. |
  | `devcontainer rejects missing extension` | Remove `Gruntfuggly.todo-tree`; require `customizations.vscode.extensions` in the failure. |
  | `devcontainer rejects invalid input` | Truncate config to `{`, replace config or lock with `[]` in separate cases, empty config, or append `{}` to the valid config. Expect the affected filename. Set `build` to `[]` in valid config; expect `build` in the output. |

- [ ] **Observe behavioral red.** Temporarily start the new jq filter with `true` so loaded inputs are accepted. Run `bash tests/run-bats.sh tests/test-devcontainer-support.bats`; expect semantic negative cases to fail their `assert_failure`, while the real-files and unrelated-keys cases pass. Do not commit the permissive filter.
- [ ] **Implement the jq filter.** Unpack each slurped array only after requiring exactly one object, identifying `devcontainer.json` or `devcontainer-lock.json`. Check the spec's pinned fields in order with field-labeled errors, guarding nested object access. Check forbidden keys by presence (`has`), mounts and extensions by exact array equality, and each lock attribute independently. Emit `true` only after all checks pass. Use the spec's literals; derive no expectation from the checked-in input.
- [ ] **Observe green before cleanup.** Rerun `bash tests/run-bats.sh tests/test-devcontainer-support.bats`; require all seven cases to pass and only this suite to run. Retain the red and green results for review. The old config tests are still present at this point.
- [ ] **Document and commit the independent suite.** Add the focused command to `CONTRIBUTING.md` and align source testing guidance with `AGENTS.md`. Search all wiki Source maps for the files changed in this task, add the suite and filter citations where the page draws on them, and describe the old checks accurately while both exist. Set `updated:` on edited pages to the actual edit date. Commit only this task as `test: add an independent devcontainer contract suite`.

### Task 2: Remove the overlap and verify the source boundary

**Files:** Modify `tests/test-opencode-support.bats`, `tests/test_validation_contracts.py`, `tests/test_opencode_helpers.py`, `tests/test_helper/data_copy_assertions.py`, and affected wiki content.

**Interfaces:** Task 1 supplies the passing focused config suite. The copy suite still calls `data_copy_assertions.py calls LOG SCENARIO` through `assert_data_copy_calls`; usage and calls behavior remain, with the retired `config` form removed from usage text.

- [ ] **Retire config-only checks.** Remove `repository devcontainer selects v2 and isolated persistence` from the OpenCode BATS suite. Remove `DevcontainerContractTests` and its config-only imports and path setup. `json` still reads full-validation mock logs; retain it.
- [ ] **Trim the mixed type checks.** Remove only the `data_copy_assertions.require_mapping` row and the invalid-config CLI case and fixture from `ValidationTypeTests`. Keep the workflow assertions, their fixtures, and their diagnostics.
- [ ] **Remove the config implementation.** Delete `check_devcontainer`, its config-only constants and helpers, and the `config` dispatch. Check tracked callers with `git grep -n -E 'check_devcontainer|data_copy_assertions' -- tests`. Expect the new BATS function, the copy-only Python helper, and its copy caller; no Python config caller.
- [ ] **Run the focused checks.** Run `bash tests/run-bats.sh tests/test-devcontainer-support.bats` and `bash tests/run-bats.sh tests/test-opencode-support.bats`. Require exit 0 from both and all 11 `data preparation` cases passing in the OpenCode output. Record the results.
- [ ] **Run the full source gate.** Run `make test_source`; require exit 0 with the remaining Python suite and all registered source BATS suites passing, with no denied external calls. Built-image validation does not apply.
- [ ] **Reconcile docs and commit.** Search wiki Source maps for every changed path, including the runner, contributor guide, legacy helper, and old callers. Refresh claims and citations that depend on the moved coverage; date each edited wiki content page. The roadmap can describe branch evidence but must not claim delivery here. Commit as `test: retire duplicate Python devcontainer checks` and request whole-change review before integration.

### Task 3: Verify integration and record delivery

**Files:** `docs/wiki/roadmap.md` and wiki pages with substantiated audit findings.

**Interfaces:** Consume the reviewed implementation commit at the end of Task 2, the red/green evidence, and the focused/full verification results.

- [ ] **Integrate after the applicable approval.** Use the branch-finishing workflow. Verify the default target from Git metadata before integration; the inspected local branch is `main` tracking `origin/main`. Preserve existing commits and do not assume authorization to publish or push.
- [ ] **Verify on the integration branch.** Confirm a clean checkout and record the actual commit and changed paths present there. Rerun both focused commands and `make test_source` against that checkout. If an essential check fails or cannot run, leave the prior roadmap status and document the gap.
- [ ] **Run the combined audit.** Apply the repository wiki checklist across the whole wiki, then the personal roadmap convention: contradictions, links and index, frontmatter and sections, source/history and working-tree drift, then entry fields, IDs/enums, authority, Basis, and Delivery/Closure. Report findings with page and line references before fixing them. Fix substantiated drift and recheck affected pages and changed links.
- [ ] **Record verified delivery.** After the gate passes, update RM-002 at the existing ID, preserve its original Basis, remove the completed `TODO:` marker, record the implementation commit, affected files, checks and results, and remaining gaps under **Delivery**. Update the roadmap's entry-point guidance and dates to reflect the verified state; recheck the roadmap and its citations. Commit the wiki evidence as `docs: record verified RM-002 delivery`.
- [ ] **Hand off.** Summarize changed behavior, retained/consolidated/replaced/retired tests and their reasons, observed verification and integration status, and wiki updates. If RM-002 is delivered, identify RM-003 — Retire the one-time OpenCode volume copy command — as next eligible. Stop there.
