# Terraform Direct Updatecli Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Preserve `make upgrade-terraform`, replacing only its implementation with native Updatecli.

**Architecture:** One Make recipe calls one declarative manifest directly.
Use real Updatecli in disposable local fixtures; no custom update framework.

**Tech Stack:** GNU Make, Updatecli 0.126.0 as currently installed, YAML, BATS, Bash.

**Spec:** `docs/superpowers/specs/2026-12-18-terraform-updatecli-design.md`

## Global Constraints

- No Python implementation or new Python test logic; no wrapper/report parser.
- No `--experimental` or `--disable-udash-report`.
- Preserve `make upgrade`, all other targets, and `scripts/update-versions.sh`.
- Preserve GitHub Latest selection and the exact Dockerfile destination.
- No real pin edits, provisioning, commits/pushes by Updatecli, or Git configuration changes.
- Stop on native false-success behavior; show the owner evidence rather than
  inventing a workaround. Passing unrelated tests does not waive this gate.
- Work only on `feat/updatecli-terraform`; do not merge without owner approval.

## Review Focus

1. Native source failure returning zero must block acceptance.
2. Missing target ARG must not count as an unchanged successful update.
3. Similarly named ARGs and unrelated dirty lines must remain byte-identical.
4. A repeated successful apply must not modify files, backups, or index.
5. Fixture isolation must prevent live upstream lookups or owner pin changes.

---

### Task 1: Prove the direct Terraform Make target

**Files:**
- Modify: `Makefile` — only the `upgrade-terraform` recipe.
- Create: `updatecli.d/terraform.yaml` — exact approved manifest.
- Modify: `tests/test-opencode-support.bats` — Terraform Make/native scenarios.
- Create if needed: `tests/test_helper/terraform-updatecli.bash` — fixture-only setup.
- Modify: `tests/test_validation_contracts.py` — remove only `"upgrade-terraform"`
  from the legacy Bash-specific target tuple; add no Python logic.
- Modify after successful acceptance: `CONTRIBUTING.md` — short Terraform usage
  note and native preview command; leave other maintenance guidance intact.

**Interfaces:**
- `make upgrade-terraform` calls the exact approved Updatecli recipe.
- Fixture helpers copy the production Makefile, manifest, and three Dockerfiles;
  redirect only the manifest's source URL to a test-owned JSON file.
- Real CLI preview uses `updatecli pipeline diff --config updatecli.d/terraform.yaml
  --disable-changelog --disable-version-check`.
- Use the existing BATS source suite; do not introduce another test runner.

- [ ] **Step 1: Establish the baseline.** Run `make test_source`; record status,
  pin/index/backup identities, installed CLI version, and clean Git state.
  Expected: baseline source suite passes, or stop and report its actual failure.
- [ ] **Step 2: Add failing BATS coverage.** Prove Make invokes Updatecli directly,
  receives the approved config/flags, omits Udash/experimental flags, and forwards
  a CLI failure. Assert other targets still resolve unchanged.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`.
  Expected: RED because Terraform still calls the old script.
- [ ] **Step 3: Implement only the approved recipe and manifest.** Transfer the
  old Terraform Make contract from the Python tuple to BATS; no new Python logic.
- [ ] **Step 4: Exercise real CLI behavior.** Add/run fixtures for unchanged
  preview bytes; exact single-ARG apply; repeat idempotence; dirty/similar-ARG
  sentinels; missing ARG/file; missing or malformed JSON/field; loopback transport
  failure. Run the focused BATS suite. Expected: healthy runs succeed with exact
  expected bytes; failed source/target runs fail without changing the pin.
  If native CLI returns zero on a failed resource, stop here and report the
  command, exit code, output, and file comparison. Do not proceed to documentation,
  commit, review, merge, or another application as though migration succeeded.
- [ ] **Step 5: Document and verify only after GREEN.** Add the short contributor
  note. Run `make test_source` and `env -u SKIP pre-commit run --all-files`.
  Expected: complete source/lint pass; no owner pins, index, backups, Git config,
  aggregate recipe, or unrelated target changes.
- [ ] **Step 6: Commit the accepted implementation.**
  Stage only reviewed paths above and use
  `feat(maintenance): update Terraform directly with Updatecli`.
  Expected: normal commit hooks pass; working tree is clean.

## Closing review and handoff

- [ ] If Task 1 is GREEN, obtain one independent review of this small branch
  against the approved spec. Fix important findings with failing-then-passing
  tests and rerun the source/lint gate.
- [ ] Show the owner the Make recipe, manifest, actual CLI results, remaining
  limitations, and diff. Stop for their evaluation before expanding scope.
- [ ] Do not merge, remove the worktree, or migrate OpenCode without approval.

## Self-review

One production task covers all approved scope; all five review concerns have
explicit fixture cases. No replacement runtime, installer, or framework is
introduced. Existing aggregate behavior intentionally remains unchanged.
