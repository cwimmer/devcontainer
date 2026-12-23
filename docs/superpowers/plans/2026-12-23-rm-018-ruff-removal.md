# RM-018 — Remove Ruff hooks and verify the program outcome Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Retire both Ruff hooks and `ruff.toml`, then establish whether RM-018 and RM-001 meet their delivery gates.

**Architecture:** Delete only Ruff configuration and document the surviving hooks. Use disposable negative controls and existing BATS suites, then verify the real Make graph and record integrated evidence in the wiki.

**Tech Stack:** Git, pre-commit, Bash, BATS, jq, Go through BATS, Make, Docker Buildx.

**Spec:** [RM-018 design](../specs/2026-12-23-rm-018-ruff-removal-design.md)

## Global Constraints

- Work only on RM-018. Use an isolated worktree for execution; preserve the owner's unstaged roadmap changes outside all commits.
- Follow [AGENTS.md](../../../AGENTS.md). Keep BATS the only framework; no new Python, parallel runner or permanent retirement checks.
- Preserve downstream Python and installers, offline testing, startup, hook refresh, Make, CI and publication behavior. Leave historical records and external submodules alone.
- Use Conventional Commits. Search every wiki Source map for each changed path, update affected claims in the same change and date edited pages on the edit date.
- No skipped gates, native-only substitutions or publication. Record missing evidence even when a failure predates RM-018.

## Review Focus

1. A good working copy must not conceal invalid staged content or lose the repair.
2. A linter filtered out by filename must not count as a passing control.
3. Shell fixtures named `python3` must be classified by body, not filename.
4. An inherited `SKIP` must not bypass full validation.
5. A flattened `.tool-versions` symlink must not contaminate baseline comparisons.

---

### Task 1: Remove Ruff and verify the surviving hooks

**Files:** Modify `.pre-commit-config.yaml`, `CONTRIBUTING.md`, `docs/wiki/testing.md`; delete `ruff.toml`. Test with `tests/test-validation-hooks-support.bats`, `tests/test-source-runner-support.bats`, `tests/test-full-validation-support.bats`.

**Interfaces:** Consumes the approved spec and unchanged control `e4d79d9`. Produces the candidate commit and hook results for Task 2.

- [ ] **1. Establish the control.** Confirm `git ls-remote --symref origin HEAD` names `main`. Record `git status --short`, `git rev-parse HEAD` and the original roadmap diff outside the checkout. Verify the spec and plan are the only changes since `e4d79d9` on the execution branch.
- [ ] **2. Review test dispositions.** Compare each affected case with its current hook, runner or Make failure and the [original review](../specs/2026-12-18-bats-first-design.md). Confirm RM-016 retired the obsolete Ruff checks. Retain distinct behavioral cases; remove overlap only after a disposable mutation proves the survivor catches the failure.
- [ ] **3. Establish baseline controls.** Use a disposable Git checkout of `e4d79d9` with the repository's configuration intact. Run `env -u SKIP pre-commit run "$id" --files "$path" --verbose` for each pair below. Require nonzero with the named diagnostic, then exit zero with `Passed`, never `Skipped`. Keep fixtures outside the candidate commit.

| Hook and path | Bad input → expected failure | Repaired input |
| --- | --- | --- |
| `yamllint`, `probe.yaml` | `---` then `key: [` → syntax error | `---` then `key: true` |
| `shellcheck`, `probe.sh` | Bash shebang then `echo $1` → SC2086 | same shebang then `echo "$1"` |

For actionlint, keep `.github/actionlint.yaml` unchanged: its `concurrency.queue` exception applies only to `.github/workflows/image-build.yaml`. In the disposable checkout set `path=.github/workflows/image-build.yaml` and use `env -u SKIP pre-commit run actionlint --files "$path" --verbose` for all three runs:

1. Run against the unmodified workflow. Require exit zero and `Passed`, never `Skipped`.
2. Change only the first `runs-on:` key to `runs-onn:` in place. Rerun and require a nonzero exit with `unexpected key "runs-onn"`.
3. Restore with `git restore --source=HEAD --worktree -- "$path"`. Require `git diff --exit-code HEAD -- "$path"` to show no difference. Rerun and require exit zero and `Passed`, never `Skipped`.

- [ ] **4. Remove configuration.** Delete the `astral-sh/ruff-pre-commit` repository block through EOF and `git rm -- ruff.toml`. Confirm `git diff HEAD -- .pre-commit-config.yaml ruff.toml` shows only the two expected deletions (block and file).
- [ ] **5. Update guidance.** In `CONTRIBUTING.md` and `docs/wiki/testing.md` distinguish one complete source invocation for matching paths from file-filtered yamllint, ShellCheck and actionlint. Keep deletion, docs-only, staging and autoupdate guidance. Recheck citations in architecture, configuration, operations, overview, repo-map and roadmap; edit only affected claims.
- [ ] **6. Verify the candidate.** Run `pre-commit validate-config` (exit zero). In a fresh disposable checkout of `e4d79d9`, replace only `.pre-commit-config.yaml` with the candidate version. Repeat every Step 3 control, including all three actionlint runs. Remove disposable probes before full validation.
- [ ] **7. Run focused tests.** Expect all cases to pass, including rejection of staged invalid config with HEAD, index and repair intact, correct suite selection, cleared `SKIP` and no Docker after gate failure.

```bash
bash tests/run-bats.sh tests/test-validation-hooks-support.bats \
  tests/test-source-runner-support.bats tests/test-full-validation-support.bats
```

- [ ] **8. Commit the reviewed change.** Inspect `git diff --cached --check` and `git diff --cached` after staging the named changes only. Commit `chore: retire Ruff hooks and configuration`. Apply Task 2's failure comparison to any failed check; never bypass hooks.

### Task 2: Verify the program and reconcile the integrated result

**Files:** Inspect tracked sources, especially `Makefile`, `.github/workflows/image-build.yaml`, `tests/run-{bats,source-tests,image-tests}.sh`, `tests/runtime/test-base-runtime.bats`, `tests/test_helper/runner-server-go.bash`. Update `docs/wiki/roadmap.md` and any wiki pages with demonstrated drift.

**Interfaces:** Consumes Task 1's commit and results. Produces a revision-specific inventory, validation results, audit findings and delivery decision.

- [ ] **1. Classify the inventory.** Run the searches below against the candidate. Review extensionless files, heredocs, generated executables and ambiguous bodies, including `tests/test-container-startup-support.bats` and `tests/test-native-ci-support.bats`. Record counts and exceptions by ownership: active code, historical text, external gitlinks, shell doubles, downstream tooling and installation. Require zero first-party Python files, inline scripts and generated Python fixtures.

```bash
git ls-files --stage
git grep -nI -Ei 'python|\.py(w|i)?\b|^#!|<<-?|chmod .*x|unittest|pytest|go test|run-(source-tests|image-tests|bats)'
git ls-files 'tests/*.bats' '*.go'
```

- [ ] **2. Reconcile runners.** Trace hooks, startup, remote driver, Make and CI through wrappers. Compare every tracked suite with the explicit source list and image runner (currently twelve source suites and one runtime suite). Confirm Go tests and probes are reached through BATS only. Recheck migration retirement and the live v2 storage contract against `tests/test-devcontainer-support.bats` and `.devcontainer/devcontainer.json`.
- [ ] **3. Verify source.** After documented dependency setup, run `make test_source` unfiltered. Record SHA, architecture, tool versions, exit status, totals and failures. Require all source cases to pass without live discovery or image work.
- [ ] **4. Verify real images.** Run `make test_all` without stubs or overrides. Require exit zero. Log all four hooks, shared base and both variant builds for `linux/amd64` and `linux/arm64`, native loads, base smoke checks and runtime BATS (including Python, pip, venv, pipx and cz), v1 version and v2 verification. Identify published-base reuse. Mark any unreached stages explicitly; separate mocked orchestration, hosted CI and registry evidence.
- [ ] **5. Investigate every failure.** Use `git worktree add --detach "$control" e4d79d9` at a fresh temporary path. Require `test -L .tool-versions` in both checkouts. Repeat the failing command with matching environment, dependencies and builder. Compare stage, case names, diagnostics and exit codes. Investigate differences, fix only RM-018 regressions and rerun affected gates. A matching failure still blocks delivery.
- [ ] **6. Review and integrate.** Record `candidate=$(git rev-parse HEAD)` in the tested worktree. Use the chosen review workflow and standard integration checkpoint. On `main`, record `integrated=$(git rev-parse HEAD)` and compare trees using `git diff --exit-code "$candidate" "$integrated" --`. Tie evidence to identical contents; rerun affected checks on any difference. If unmerged or blocked, report the gap and withhold delivery.
- [ ] **7. Audit before editing.** Use `repo-wiki-superpowers` and `personal-repo-wiki` on the entire wiki, including the owner's pending decisions. Report page and line findings for contradictions, stale claims, source history and uncommitted drift, external limits, links, orphans, index, metadata, required sections, roadmap IDs, fields, authority, Basis, Closure and Delivery.
- [ ] **8. Record the outcome.** Fix verified drift. Link the spec, plan and evidence sources in the roadmap. Record SHA, commands, results, inventory and gaps. Require all spec gates for RM-018. For RM-001 verify RM-002–011 and RM-014–018 individually; treat RM-012/013 as superseded, never delivered. If evidence is insufficient retain prior statuses and record the blocker. Reconcile summary, table and confidence notes. Keep the owner's edits unstaged; use selective staging and inspect both diffs.
- [ ] **9. Recheck and commit.** Recheck affected pages against the full audit criteria, verify dates, links and `git diff --cached --check`, then commit only reviewed wiki hunks as `docs: record RM-018 verification and program status`. If overlapping owner edits prevent a consistent staged record, leave dependent hunks unstaged and report the dependency. Confirm the original edits remain. Report program status and next eligible ID/title; distinguish RM-019 (idea) from RM-020 — Run all pre-commit checks in CI alongside image tests (separate planned work). Stop.
