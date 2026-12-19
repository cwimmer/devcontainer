# RM-003: Retire the OpenCode Volume Copy Command Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Retire the one-time volume copy command while preserving independent OpenCode v2 storage and offline source checks.

**Architecture:** Keep the dedicated devcontainer BATS/jq contract and the existing source-runner guard. Delete the command and its copy-only setup and checks in one cleanup commit with the affected documentation. Record delivery separately after verifying that commit on the default branch.

**Tech Stack:** BATS, Bash, jq, Git, Make, Markdown.

**Spec:** [Approved RM-003 design](../specs/2026-12-19-rm-003-retire-opencode-copy-design.md)

## Global Constraints

- Leave the storage and startup configuration in place.
- Do not add a replacement migration command, Python code, or any operations on real Docker volumes. Never inspect, mount, copy, modify or delete them.
- Keep this to RM-003. Do not start another project or convert unrelated tests.
- Keep one cleanup commit. Record the roadmap delivery only after verification on the default branch. Distinguish local integration from remote state.
- Follow `AGENTS.md`: BATS, Bash and existing CLI tools; Conventional Commits; preserve historical evidence.

## Review Focus

- A wrong named volume or mount target must fail for `mounts` even with the copy suite gone (Tasks 1 and 2).
- An unmocked Docker call in an unrelated OpenCode test must fail the outer runner even when the child error is swallowed (Task 2).
- Inherited Docker overrides must not interfere with the remaining image stubs, updater fixtures, or loopback tests (Task 2).
- Removed paths referenced by wiki source maps and historical delivery evidence must resolve to live sources or explicitly historical links, as appropriate (Tasks 2 and 3).
- A passing branch check alone must not advance roadmap status; the cleanup commit and its results must be verified on `main` (Task 3).

## File map

| Paths | Responsibility |
| --- | --- |
| `scripts/prepare-opencode2-data.sh`, `tests/test_helper/data-copy.bash`, `tests/test_helper/data-copy-docker.py`, `tests/test_helper/data_copy_assertions.py` | Delete the command and dedicated test helpers. |
| `tests/test-opencode-support.bats` | Remove the helper load, `setup_data_copy` call, and 11 cases; keep unrelated setup, teardown, and tests. |
| `tests/test-devcontainer-support.bats`, `tests/test_helper/devcontainer-contract.jq`, `.devcontainer/devcontainer.json`, `.devcontainer/devcontainer-lock.json` | Verification inputs; no edits. |
| `tests/run-bats.sh`, `tests/run-source-tests.sh`, `tests/test_helper/deny-external.sh` | Existing guarded test entry points; no edits. |
| `docs/wiki/architecture.md`, `docs/wiki/repo-map.md`, `docs/wiki/testing.md`, `docs/wiki/roadmap.md` | Remove live copy claims and source entries and repair the historical RM-002 citation. Refresh RM-003 delivery and summary only after verification. |
| `CONTRIBUTING.md`, `README.md` | Check current guidance; edit only if it offers the retired command or describes the removed tests. |
| `docs/wiki/README.md` and other wiki pages | Check during the full audit; change where there is verified drift. |

---

### Task 1: Prove the existing storage check before cleanup

**Files:** Read-only inputs from the file map; disposable configuration fixtures only.

**Interfaces:** `bash tests/run-bats.sh tests/test-devcontainer-support.bats` invokes `check_devcontainer(config, lock)` and the existing jq contract. Record the baseline results for Task 3.

- [ ] **Confirm the starting point.** Use the worktree workflow for execution, preserve the current checkout's changes, and confirm RM-002 commit `8e6b7e11d8211f162d6769bc5863ab683cb5e5f7` is an ancestor of local `main`. Verify the pinned environment with `python3 tests/test_helper/test_environment.py check`.
- [ ] **Run the storage suite before editing.** Run `bash tests/run-bats.sh tests/test-devcontainer-support.bats`. Expect all seven cases to pass, including `checked-in devcontainer configuration passes` and `devcontainer rejects wrong build and mounts`. The latter runs one fixture with `devcontainer-opencode-data` at `/root/.local/share/opencode` and one with `config` at `/root/.config/opencode`; both require nonzero status and a `mounts` diagnostic. Record the checkout commit and outcomes. Stop before deleting coverage if the baseline fails.

### Task 2: Remove the copy command, prove isolation, and review the cleanup

**Files:** The four deletions, `tests/test-opencode-support.bats`, and affected live docs in the file map. The isolation fixture lives under `/tmp/opencode` only.

**Interfaces:** Consume the storage baseline from Task 1. Produce one reviewed cleanup commit and results for the guarded probe and the three acceptance checks.

- [ ] **Remove the copy-only code.** Delete the four files in the file map. In `tests/test-opencode-support.bats`, remove `load 'test_helper/data-copy.bash'`, the `setup_data_copy` call, and the block from `data preparation help and malformed arguments are handled before Docker` through `data preparation has matching sh and dash argument behavior`, inclusive. Retain `setup_updater`, `stop_npm_fixture` teardown, and the image fixtures.
- [ ] **Verify cleanup scope and refresh current documentation.** Search tracked paths and content for `prepare-opencode2-data`, `setup_data_copy`, `DATA_COPY_`, `assert_data_copy_calls`, `reset_data_copy_fixture`, `data-copy` and `data_copy_assertions`. Grep every wiki `## Source map` against the changed or removed paths. Correct current descriptions in architecture, repo map, testing, and roadmap; set each edited content page's `updated:` to the edit date. In RM-002's historical Delivery, cite the deleted helper at local commit `8e6b7e1` and link to [the historical implementation plan](2026-12-19-rm-002-devcontainer-contract.md#task-2-remove-the-overlap-and-verify-the-source-boundary). Preserve historical specs, plans, counts and outcomes. Keep RM-003 pending verification.
- [ ] **Prove the offline guard still applies after the real suite setup.** Make a disposable directory with `mktemp -d /tmp/opencode/rm-003-probe.XXXXXX`; copy `Dockerfile`, `Dockerfile.OpenCode`, `Dockerfile.OpenCode2`, `scripts/`, and `tests/` to it. In its `tests/test-opencode-support.bats`, keep the preamble through setup and teardown (before the first `@test`) and replace the cases with:

  ```bash
  @test "unexpected Docker is denied with inherited overrides" {
      assert_equal "$DOCKER_HOST" 'tcp://docker-guard.invalid:2375'
      assert_equal "$DOCKER_CONTEXT" 'rm-003-guard'
      local guard="${DEVCONTAINER_TEST_DENY_LOG%/*}/docker"
      [[ "$(command -v docker)" == "$guard" ]] || return 1
      [[ "$guard" -ef "$REPO_ROOT/tests/test_helper/deny-external.sh" ]] || return 1
      docker --version || :
  }
  ```

  Run `DOCKER_HOST=tcp://docker-guard.invalid:2375 DOCKER_CONTEXT=rm-003-guard bash "$probe/tests/run-bats.sh" tests/test-opencode-support.bats`. Require the individual probe to pass and the outer invocation to exit `97` with `unmocked external command: docker`. Remove only the disposable fixture. Never invoke Docker if either guard-path assertion fails.
- [ ] **Run the three acceptance commands on the intact checkout.** Expect all to exit zero. The first must again pass both the checked-in config and the wrong-mount rejection group; the second must exclude exactly the 11 copy cases. Run the OpenCode focused command with the same overrides as the probe:

  ```sh
  bash tests/run-bats.sh tests/test-devcontainer-support.bats
  DOCKER_HOST=tcp://docker-guard.invalid:2375 DOCKER_CONTEXT=rm-003-guard \
      bash tests/run-bats.sh tests/test-opencode-support.bats
  make test_source
  ```

- [ ] **Review and commit.** Use the normal code-review workflow. Review the diff for exactly the intended removals, independent mock/guard behavior, historical link repair, and no storage or startup diff. Run `git diff --check`. Include the approved spec and plan if still uncommitted. Commit the reviewed cleanup as `fix: retire the OpenCode volume copy command`.

### Task 3: Verify default-branch integration, record delivery, and audit

**Files:** `docs/wiki/roadmap.md` and any other wiki pages with substantiated audit findings.

**Interfaces:** Consume the cleanup commit and evidence from Tasks 1 and 2. Produce a verified Delivery record or a documented gap, an audited wiki and roadmap, and a next-project eligibility result.

- [ ] **Integrate and verify.** Use the branch-finishing workflow. Confirm `main` is the remote-designated default and integrate into local `main` without discarding existing commits. Confirm the cleanup commit is reachable, review the actual committed files and caller search on that checkout, and rerun the three acceptance commands there. Capture exit status and counts. Keep local verification distinct from any remote push or CI evidence.
- [ ] **Record the result and refresh the summary.** Only if integration and required checks pass, update RM-003 at its existing heading to `delivered`, preserve the Basis and intent, remove its completed `TODO:`, and add **Delivery** with the actual commit, changed files, baseline and post-cleanup storage evidence, isolation probe, and the three results on `main`. Otherwise leave the prior status and document what evidence is missing. Update the program summary and migration row accordingly.
- [ ] **Audit, fix and recheck.** Apply the full `repo-wiki-superpowers` audit to every wiki page and the `personal-repo-wiki` extension to the roadmap. Check contradictions and stale claims against current source, links/anchors and index, page metadata and sections, source-map Git history and working-tree drift, then entry fields, IDs/enums, authority, Basis, Delivery and Closure. Report specific findings with page and line references before fixes. Fix substantiated drift, update dates, recheck, and commit the delivery/audit evidence separately from the cleanup.
- [ ] **Report delivery and the next eligible project.** Report all three checks, the before/after storage evidence, the offline probe, commit and branch status, and audit results. If RM-003 is verified as delivered, inspect the next entry's actual status and prerequisites: RM-004, **Exercise commit protection through Git**, is currently planned and listed as independent. Name the next eligible ID and title and why it qualifies, or report the blocker if none qualifies. Do not start that project.
