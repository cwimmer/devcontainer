# OpenCode v1 Direct Updatecli Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Preserve `make upgrade-opencode` while selecting stable 1.x releases through native Updatecli.

**Architecture:** One Make recipe calls one manifest with a native npm source,
native version filters, and a native file target. BATS exercises real Updatecli
against a loopback registry fixture; no custom runtime selector.

**Tech Stack:** GNU Make, installed Updatecli 0.126.0, YAML, BATS/Bash, existing
`socat` for test-only HTTP serving. No npm, Node.js, or Python server is required.

**Spec:** `docs/superpowers/specs/2026-12-18-opencode-v1-updatecli-design.md`

## Global Constraints

- No Python implementation, new Python test logic, wrapper, selector, installer,
  report parser, `--experimental`, or `--disable-udash-report`.
- Preserve `make upgrade`, v2, Node.js, Terraform, all other targets, and the
  existing Bash updater. Legacy discovery remains needed by aggregate upgrades.
- Only update `Dockerfile.OpenCode:ARG OPENCODE_VERSION`; never run a live
  upgrade on owner files as a test.
- Use exactly the approved manifest, including `allowdeprecatedversion: true`,
  `kind: regex/semver`, `regex: '^([0-9]+\.[0-9]+\.[0-9]+)$'`,
  `pattern: '>=1.0.0 <2.0.0'`, and `strict: true`.
- Test documented npm metadata and realistic failures. Speculative violations
  of the registry's contract are not migration blockers.
- No provisioning during tests or Git configuration changes. The current image
  already installs socat (`Dockerfile`); a host lacking it must fail with a clear
  prerequisite message, not silently skip tests. Remote CI remains unverified.
- Work on `feat/updatecli-opencode-v1`, based on `33b2a95`; no merge, push,
  worktree removal, or next-target migration without owner approval.

## Review Focus

1. A newer major or misleading `latest` tag must not displace eligible 1.x.
2. Numeric ordering and deprecated versions must retain the existing policy.
3. Prerelease/build-suffixed entries must not become stable pins.
4. V2's identical ARG name, Node's ARG, backups, and unrelated edits must not change.
5. Failed/no-match lookups and fixture-server lifetime must not create false success
   or leave a listener running.

---

### Task 1: Prove and migrate the OpenCode v1 Make target

**Files:**
- Modify: `Makefile` — only `upgrade-opencode`.
- Create: `updatecli.d/opencode.yaml` — exact approved production manifest.
- Modify: `tests/test-opencode-support.bats` — v1 Make and native-source scenarios.
- Create: `tests/test_helper/opencode-updatecli.bash` — disposable fixture setup,
  snapshots, socat lifecycle, and assertion entry points.
- Create: `tests/test_helper/npm-registry-response.bash` — test-only HTTP response
  handler; no version selection or production behavior.
- Modify: `tests/test_validation_contracts.py` — remove only `"upgrade-opencode"`
  from the old Bash-specific Make tuple; add no Python logic.
- Modify after GREEN: `CONTRIBUTING.md` — short v1 usage/preview note.

**Interfaces:**
- `make upgrade-opencode` calls the spec's exact command and forwards CLI failures.
- `setup_opencode_make` copies the production Makefile and three Dockerfiles.
- `setup_native_opencode` additionally copies the manifest, selects the installed
  real binary as Terraform's tests do, and changes only `spec.url` to loopback.
  Give the child a test-owned HOME to avoid inherited `.npmrc` settings.
- `start_npm_fixture` uses socat bound to `127.0.0.1` on an ephemeral port, reports
  readiness with a bounded timeout, and exports its URL/PID. The response handler
  serves the current test-owned metadata/status files and logs requests for
  `/opencode-ai`; unexpected paths return 404.
- `stop_npm_fixture` terminates/reaps the listener; BATS teardown calls it even
  after assertion failures. Close BATS descriptor 3 in background processes.
- Copy-based snapshots compare all fixture files. Keep server logs/control files
  outside the copied checkout so they cannot mask writes or pollute comparisons.

- [x] **Step 1: Record baseline.** Read the approved spec, capture current source,
  pin/backup/index/Git-config identities, and run `make test_source`.
  Expected: existing 99 Python tests and 88 BATS scenarios pass; no changes to main.
- [x] **Step 2: Add RED Make contracts.** Assert exact direct invocation and
  approved flags for v1; a stub CLI exit 29 must fail Make. Keep aggregate/v2
  routing assertions. Update only v1's obsolete routing expectations, including
  removing `opencode` from the existing unmigrated-target BATS loop.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`.
  Expected: new v1 direct-call/failure contracts fail against the old recipe.
- [x] **Step 3: Apply the approved production change.** Add the exact npm/file
  manifest and replace only the v1 Make command. Remove the obsolete Python tuple
  entry. Rerun the focused BATS suite. Expected: Make contracts GREEN.
- [x] **Step 4: Verify real native behavior.** Use documented npm version objects,
  each with matching `name`/`version`; no contradictory key/value fixtures.
  Set `latest` to `2.5.0`; candidates `1.9.9`, `1.20.9`, `1.20.10` (deprecated),
  `1.99.0-beta.1`, `1.99.0+build`, and `2.5.0`. Expect exactly `1.20.10`.
  Test `native OpenCode v1 preview is unchanged`, `native v1 apply changes only
  its ARG`, `native v1 repeat is unchanged`, `native v1 no eligible release fails`,
  `native v1 registry 404 fails`, `native v1 connection failure fails`, and missing
  file/ARG failures. Check exit status, exact file bytes, and loopback request log.
  Include similarly named ARGs, dirty edits, and existing/absent backup states.
  Verify teardown stops the server, including an intentionally failing child
  operation handled by the test. Run the focused suite; expected: GREEN.
  If documented behavior is incompatible, stop and report the actual consequence;
  do not add a wrapper or weaken version selection silently.
- [x] **Step 5: Document and verify.** Add the short contributor note with
  `make upgrade-opencode` and the equivalent native preview command. Run
  `make test_source` and `env -u SKIP pre-commit run --all-files`.
  Expected: all source/lint checks pass without live discovery or provisioning.
  Compare baseline identities before staging; inspect the complete diff for
  unintended target, pin, backup, Terraform, or Git-configuration changes.
- [x] **Step 6: Commit.** Stage only reviewed design/plan and task paths.
  Use `feat(maintenance): update OpenCode v1 directly with Updatecli`.
  Expected: normal commit hooks pass; working tree is clean.

## Closing review and handoff

- [ ] Obtain one independent whole-branch review against the approved design.
  Judge findings by impact on documented behavior; verify important fixes
  RED→GREEN and rerun the source/lint gate. Record nonblocking limitations.
- [ ] Show the owner the exact recipe, manifest, and measured selection/failure
  results with absolute-path VS Code commands. Stop before merge or v2 work.

## Self-review

One task covers the approved scope. The five review concerns have explicit
native fixture cases. The only Python edit removes an obsolete tuple entry.
The new HTTP handler is test-only, uses existing socat/Bash, and adds no runtime
dependency or selector. CI/image/publication results are not claimed.
