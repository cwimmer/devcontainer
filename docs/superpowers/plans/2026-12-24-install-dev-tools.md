# Install Dev Tools Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run the same developer setup automatically and on demand.

**Architecture:** The devcontainer waits for a phony Make target. A single
recipe keeps Git overrides cleared and runs each stage in order.

**Tech Stack:** GNU Make, shell, jq, BATS.

**Spec:** [Development tool installation](../specs/2026-12-24-install-dev-tools-design.md)

## Global Constraints

Keep `waitFor: postStartCommand`, existing stage order and diagnostics.
Leave the default Make goal and standalone `setup_tests` unchanged.

## Review Focus

Exercise spaced checkout paths, repeated installation, inherited Git state,
nested workspaces and early failures through the existing startup suite.

---

### Task 1: Replace the startup script with the Make target

**Interface:** `make install-dev-tools` from the checkout root.

- [ ] In `tests/test_helper/devcontainer-contract.jq` require
  `["make", "install-dev-tools"]`. In `tests/test-container-startup-support.bats`
  copy `Makefile`, include `uname` in the fixture, launch `real-make -C`
  with the target, and retain the recorder for the inner `make setup_tests`.
  Assert `assert_failure 2` and the original stage status in the diagnostic.
- [ ] Run `bash tests/run-bats.sh tests/test-{devcontainer,container-startup}-support.bats`;
  expect the old command and missing target to fail.
- [ ] Move the setup sequence into `Makefile` next to `setup_tests`, change
  `.devcontainer/devcontainer.json` and delete `.devcontainer/post-start.sh`.
- [ ] Document manual reruns in `CONTRIBUTING.md`.
- [ ] Repeat the focused tests, then run `make test_source` and
  `git diff --check`. Expect all to pass.
- [ ] Review the diff for `refactor: run devcontainer setup through make`.
