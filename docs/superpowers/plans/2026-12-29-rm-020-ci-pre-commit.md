# RM-020 — All-files pre-commit in CI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Require every applicable pre-commit file check for CI success and release while running the source suite once alongside native builds.

**Architecture:** Replace the final command in the existing read-only `source` job. Its result already feeds `build` and `release`. Check the parsed workflow and exercise the same command in a disposable offline repository.

**Tech Stack:** GitHub Actions, pre-commit, Git, GNU Make, BATS, Bash, jq and the existing workflow parser.

**Spec:** [Approved RM-020 design](../specs/2026-12-29-rm-020-ci-pre-commit-design.md) (local commit `eb458d8`). Read both documents before execution. Await separate plan approval.

## Global Constraints

- Preserve `main` push and PR filters, manual runs, checkout identity, permissions, job graph, aggregate `build`, release protections and independent REUSE workflow.
- Preserve native AMD64 and ARM64 base verification, both OpenCode editions and trusted staging.
- Reuse the Dockerfile pin and host setup. No added cache, dependencies, hook installation, autoupdate, pin changes, `make pre-commit` or `make test_all` in CI.
- Keep hook configuration, Makefile, updater, image checks and release policy unchanged. Exclude RM-021, trailers and versioning.
- Use BATS first; keep source fixtures offline and nonrecursive. No repository-authored Python.
- No push, workflow dispatch or publication without explicit authorization.

## Review Focus

1. A docs-only diff still checks unchanged tracked files and runs the source suite once.
2. An inherited `SKIP` naming every fixture hook suppresses none.
3. A newly configured file hook can fail CI without any workflow change.
4. Either native matrix can start without waiting for source validation and vice versa.
5. Successful images cannot override a missing, failed, skipped or cancelled source result.

---

## File responsibilities

One task keeps the workflow, its contract, the offline demonstration and the
documentation in one reviewable change. The existing workflow assertion would
reject the new command in isolation.

### Task 1: Require the configured all-files gate in `source`

**Files:**

- Modify `.github/workflows/image-build.yaml` — final source step only.
- Modify `tests/test_helper/native-workflow.jq` — source command and ordering contract.
- Test `tests/test-native-ci-support.bats` — mutate parsed workflow and exercise result gates.
- Test `tests/test-validation-hooks-support.bats` — demonstrate real hook selection and failure.
- Run unchanged `tests/test-full-validation-support.bats` — independent Make regression coverage.
- Modify `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/architecture.md`, `docs/wiki/operations.md` — contributor commands, validation and publication.
- Review `docs/wiki/roadmap.md` and other Source map matches; edit only affected current claims, preserving historical evidence.

**Interfaces:**

- Consumes `workflow_check FILE`, `action_fixture workflow_check JQ_FILTER`, `in_fixture COMMAND [ARG...]` and `assert_one_source_call` (Bash exit status). Keep existing helper signatures.
- Produces the same `needs.source.result` Actions result. Exit zero requires successful setup and all applicable hooks. No new outputs or jobs.

- [ ] **Step 1: Check the baseline and documentation scope.** Run `git status --short --branch` and inspect `AGENTS.md`, the approved spec and the current workflow. Before editing, use `awk '/^## / {map=($0=="## Source map")} map && /image-build.yaml|native-workflow.jq|test-native-ci-support|test-validation-hooks-support|CONTRIBUTING.md/ {print FILENAME, $0}' docs/wiki/*.md docs/wiki/briefs/*.md`. Inspect matched claims and confidence notes. Preserve unrelated work.

- [ ] **Step 2: Specify the missing gate.** In `native-workflow.jq` retain the source setup checks, split the existing `.steps[3:]` comparison into setup and final validation, and give the latter a distinct diagnostic:

```jq
check([.jobs.source.steps[5:][] | .run] == ["env -u SKIP pre-commit run --all-files"];
  "source: expected one all-files pre-commit run with SKIP unset") |
```

Keep `.steps[3:5]` equal to the existing two setup commands. Use parsed values, independent of YAML quoting and step labels. Never execute YAML as shell input.

- [ ] **Step 3: Record red before editing the workflow.** Run `bash tests/run-bats.sh tests/test-native-ci-support.bats`. Require a nonzero result from `source and both native lanes start independently; publication requires every validation` with the new diagnostic against `make test_source`. Record the observed failure. Missing dependencies or parser errors do not count.

- [ ] **Step 4: Extend the same test's mutation loop.** Add these filters as separate edits using the existing `run action_fixture workflow_check "$edit"`, `assert_failure 5` and `assert_output --partial 'jq: error'`. Retain the existing source-to-native and release guard mutations.

```jq
.jobs.source.steps[5].run="make test_source"
.jobs.source.steps[5].run="env -u SKIP pre-commit run source-tests --all-files"
.jobs.source.steps[5].run="env -u SKIP pre-commit run"
.jobs.source.steps[5].run="pre-commit run --all-files"
.jobs.source.steps += [{run:"make test_source"}]
.jobs.source.steps[5].if="false"
.jobs.source.steps[5]["continue-on-error"]=true
.jobs.source.needs="trusted"
.jobs.native.needs="source"
.jobs.trusted.needs="source"
.jobs.build.needs=["native","trusted"]
.jobs.build.steps[1].env.SOURCE="success"
```

Reuse `only selected matrix may satisfy build; actual cancellation-aware release guard` for the event/result matrix. Confirm it still rejects `failure`, `skipped` and `cancelled` with the selected matrix successful and refuses release on cancellation.

- [ ] **Step 5: Extend the existing all-files hook case.** Replace the named-hook invocation in `test-validation-hooks-support.bats` with `@test "all files ignores inherited skips and runs source once plus an unchanged file hook"`. Append a local `language: system` hook to the fixture config only: `id: file-check`, `name: file-check`, `entry: bash ../file-check.bash`, `files: ^config[.]json$`. Its script requires exactly `config.json`, writes the filename to `../seen`, and fails when `../reject` exists. Commit the fixture config before staging only `docs/note.md`; leave the baseline `config.json` unchanged. Clear observations before each invocation.

Use the resolved absolute `env` executable inside `in_fixture` because it resets the environment and restricts PATH. Define `run_all_files` as a test-local Bash helper using the fixed command below. The jq assertion binds the workflow to this command without `eval`.

```bash
local env_bin
env_bin=$(fixture_tool_path env)
run in_fixture "$env_bin" SKIP=source-tests,file-check "$env_bin" -u SKIP pre-commit run --all-files
```

Call the helper directly so BATS `run` sets the caller's status. Cover these outcomes in the same fixture:

```bash
run_all_files
assert_success
assert_one_source_call
assert_equal "$(<"$fixture/seen")" config.json

touch "$fixture/reject"
run_all_files
assert_failure 1
assert_output --partial 'hook id: file-check'
assert_one_source_call

rm "$fixture/reject"
printf '%s\n' '{"valid":false}' > config.json
run_all_files
assert_failure 1
assert_output --partial 'configuration invalid'
assert_one_source_call
```

Reset `"$fixture/make-calls"` and `"$fixture/seen"` with `rm -f` inside the helper before `run`. Keep `copy_source_hook`, the fixture Makefile and network restrictions. Run `bash tests/run-bats.sh tests/test-validation-hooks-support.bats`; expect all cases to pass with real pre-commit and no remote repositories.

- [ ] **Step 6: Change the workflow.** Replace `Run source-only tests` and its unused `id: test_source` with the following step. Keep the preceding provisioning and both matrices intact.

```yaml
      - name: Run all pre-commit checks
        run: env -u SKIP pre-commit run --all-files
```

- [ ] **Step 7: Verify green.** Run each separately. Expect zero failures, including the previously red assertion, rejection of each mutated workflow, one source invocation per fixture run and unchanged Make ordering.

```bash
bash tests/run-bats.sh tests/test-native-ci-support.bats
bash tests/run-bats.sh tests/test-validation-hooks-support.bats
bash tests/run-bats.sh tests/test-full-validation-support.bats
```

- [ ] **Step 8: Update contributor and wiki guidance.** Show the exact CI command in `CONTRIBUTING.md`. Distinguish staged local selection from all tracked files in CI and explain first-use downloads versus offline source tests in `testing.md`. Describe independent starts and the required source result in `architecture.md`; distinguish trusted staging, gated promotion and read-only events in `operations.md`. Refresh affected Source maps, edit dates and confidence notes. Keep the roadmap's original Basis dated as historical context where needed. Follow the personal roadmap convention; no delivery claim from this change alone.

- [ ] **Step 9: Verify the complete local change.** Run `make test_source`, then `env -u SKIP pre-commit run --all-files` as separate checks. Require exit zero for both and inspect every applicable hook result, including the single source hook. Run `git diff --check` and review `git diff` for unrelated changes, broken documentation links or altered gates.

- [ ] **Step 10: Commit the reviewed change locally.** Collect the reviewed paths from this task in a Bash array `paths`. Stage with `git add -- "${paths[@]}"`. Check `git diff --cached --check` and `git diff --cached --stat`, then use `git commit -m "ci: require all pre-commit checks alongside native image tests" -- "${paths[@]}"`. Record `git rev-parse HEAD` and `git status --short`.

- [ ] **Step 11: Report three evidence categories.** Record local red and green results. Separately inspect any existing hosted run for that SHA for cold hook setup, hook results, scheduling, trust and aggregate outcomes. Report publication only with corresponding promotion logs and registry readback. Label unavailable evidence unverified. Before any later `delivered` change, verify the actual default integration branch, implementation commit and files there, record specific outcome checks in RM-020 and retain the prior status if essential evidence is missing.
