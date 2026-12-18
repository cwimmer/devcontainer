# OpenCode v2 Tokenless Updatecli Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate `make upgrade-opencode2` to direct, tokenless GitHub REST discovery.

**Architecture:** One manifest uses native JSON and file resources, matching
Terraform's approach. Native transformers accept a stable 2.x latest tag and
remove `v`; no match must fail, not write an empty pin. Installation stays on npm.

**Tech Stack:** GNU Make, Updatecli 0.126.0, YAML, BATS/Bash; existing source gate.

**Spec:** `docs/superpowers/specs/2026-12-18-opencode-v2-updatecli-design.md`

## Global Constraints

- Use the spec's exact endpoint, manifest, transformer ordering, and Make flags.
- No GitHub token requirement, GraphQL, npm discovery fallback, custom selector,
  wrapper, Python implementation, report parser, provisioning, or new dependencies.
- Preserve aggregate/Bash discovery, Terraform, v1, Node.js and other Make targets.
- Only the v2 ARG may change on apply; leave the installer and owner pins untouched.
- GitHub latest outside stable 2.x must fail unchanged, not search older releases.
- Keep inline execution and one independent final branch review. No merge, push,
  live owner-pin upgrade, image build, or additional migration without approval.

## Review Focus

1. Regex mismatch must fail nonzero, never allow an empty ARG or partial match.
2. GitHub credentials must not be necessary or read through a new wrapper.
3. Latest moving to v3 must fail unchanged rather than upgrade this lane to v3.
4. V1's identical ARG, Node's ARG, dirty edits and backup states must survive.
5. Missing/unreachable release data and target failures must propagate to Make.

---

### Task 1: Migrate and prove the OpenCode v2 Make target

**Files:**
- Modify: `Makefile` — only `upgrade-opencode2`.
- Create: `updatecli.d/opencode2.yaml` — exact spec manifest.
- Create: `tests/test_helper/opencode2-updatecli.bash` — disposable fixtures only.
- Modify: `tests/test-opencode-support.bats` — Make and real native v2 scenarios.
- Modify: `tests/test_validation_contracts.py` — remove only `"upgrade-opencode2"`
  from the legacy Bash-specific target tuple; add no Python test logic.
- Modify after GREEN: `CONTRIBUTING.md` — tokenless v2 usage/preview and the
  temporary difference from aggregate npm discovery.

**Interfaces:**
- `setup_opencode2_make` copies Makefile, three Dockerfiles and Bash updater to a
  test-owned checkout with spaces in its path; a PATH-local CLI stub records args
  and exits `${OPENCODE2_UPDATECLI_STATUS:-0}`.
- `setup_native_opencode2` selects the real installed CLI as Terraform's helper
  does, copies the manifest and redirects only its expected GitHub endpoint to
  `file://$OPENCODE2_RESPONSE`; default JSON is `{"tag_name":"v2.6.4"}`.
  Set the fixture's initial v2 pin to `2.0.0`, add dirty/similar-ARG sentinels,
  and give all three Dockerfiles existing backup sentinels by default.
  Use a test-owned HOME; unset `GITHUB_TOKEN`, `GH_TOKEN` and
  `UPDATECLI_GITHUB_TOKEN` after resolving asdf's real binary.
- `snapshot_opencode2_fixture` copies all fixture files; full recursive diff
  asserts no unexpected writes. `assert_native_opencode2_failure` snapshots,
  invokes Make, requires failure, and compares all files unchanged.
- Reuse Terraform's file-response strategy; no new HTTP server or runner.

- [x] **Step 1: Baseline.** Capture branch/HEAD, index, Git config, owner pins,
  backups and main identities; read spec. Run `make test_source`.
  Expected: 99 Python tests and 99 BATS scenarios pass; main remains untouched.
- [x] **Step 2: RED Make contracts.** Add tests named `OpenCode v2 Make invokes
  Updatecli directly` and `OpenCode v2 Make propagates CLI failure`.
  Assert the exact argv (`pipeline apply --config updatecli.d/opencode2.yaml
  --commit=false --push=false --disable-changelog --disable-version-check`);
  stub exit 29 must fail Make with `Error 29`. Update v2 dry-run routing and remove
  only `opencode2` from the unmigrated-target loop; retain aggregate/v1 assertions.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`.
  Expected: new contracts fail because the old route never invokes the CLI.
- [x] **Step 3: GREEN production change.** Add the exact spec manifest, replace
  only the v2 recipe and remove the obsolete Python tuple entry.
  Run the focused BATS command above. Expected: Make contracts pass.
- [x] **Step 4: Native scenarios.** Add/run real-CLI tests with credentials unset:
  preview leaves files unchanged; apply yields exactly `ARG OPENCODE_VERSION=2.6.4`
  only in `Dockerfile.OpenCode2`; repeat is unchanged; no backups are created when
  initially absent. Preserve dirty edits, similar ARGs, v1/Node pins and backups.
  Rejected tags: `v1.99.0`, `v3.0.0`, `v2.99.0-beta.1`, `v2.99.0+build`,
  `v2.06.4`, and a partial-match trap `prefix-v2.6.4`. Each must fail unchanged.
  Also accept unprefixed `2.6.4`, normalizing neither valid tag to an empty string.
  Test malformed JSON, missing `tag_name`, missing source file, loopback port-zero
  transport failure, missing target ARG and missing target file.
  Run the focused suite. Expected: all pass, with no live discovery.
  If installed Updatecli cannot enforce the guard, stop and report the actual
  incompatibility; do not silently write empty pins or add a wrapper.
- [x] **Step 5: Documentation and full gate.** Document GitHub REST latest,
  no required token, stable-2.x rejection behavior, unchanged npm installation,
  `make upgrade-opencode2` and its native `pipeline diff` preview. Correct the
  migrated-target summary; explicitly note aggregate still uses npm discovery.
  Run `make test_source` and `env -u SKIP pre-commit run --all-files`, including
  explicit `--files` checks for new untracked helper/manifest paths if needed.
  Expected: all source/lint checks pass. Compare protected identities and inspect
  the complete diff before staging only approved paths.
- [x] **Step 6: Commit.** Use
  `feat(maintenance): update OpenCode v2 directly with Updatecli`.
  Expected: normal commit hooks pass; working tree is clean.

## Closing review and handoff

- [ ] Obtain one independent whole-branch review against the spec and five
  review concerns. Address consequential findings proportionately and test-first;
  record verification limits and any deferred minor findings.
- [ ] Present exact Makefile/manifest with absolute-path `code` commands and the
  measured test results. The owner subsequently authorized merging into `main`
  after completion/review. Verify the merged checkout, preserve evidence for
  owner testing, and stop before a live upgrade, push, or another migration.

## Self-review

One task covers the approved refinement. The transformer failure behavior is an
explicit integration gate, not an assumption. No installation or aggregate-source
change is smuggled into this migration. No new server, Python logic, credentials
or dependency setup is introduced.
