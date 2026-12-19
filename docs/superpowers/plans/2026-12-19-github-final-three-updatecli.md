# Final Three GitHub Upgrade Targets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate individual asdf, Updatecli and Runner.Server upgrades to direct
native Updatecli calls without changing their existing discovery policies.

**Architecture:** Three JSON/file manifests use public GitHub REST Latest.
asdf preserves the complete tag; the other two evaluate release flags and
canonical version syntax in one native source. Extend existing BATS/Bash fixtures
with explicit expected versions rather than introducing another updater framework.

**Tech Stack:** GNU Make, Updatecli 0.126.0, embedded Dasel v3, YAML, BATS/Bash,
jq and existing command-line assertions/source gates.

**Spec:** `docs/superpowers/specs/2026-12-19-github-final-three-updatecli-design.md`

**Execution status:** Implemented, verified and independently reviewed. Awaiting
owner integration choice; not merged or pushed.

## Global Constraints

- Preserve `make upgrade-asdf`, `make upgrade-updatecli` and
  `make upgrade-runner-server`, their existing repositories and exact base ARGs.
- asdf: preserve `tag_name` unchanged, including leading `v`; do not add canonical
  semver or draft/prerelease filtering.
- Updatecli/Runner.Server: require `draft == false`, `prerelease == false`, and
  canonical `vMAJOR.MINOR.PATCH`; strip `v`. Allow all majors, including zero.
- Both preview and apply must return nonzero for rejected releases, not succeed
  with a skipped target. Verify the exact combined native query with the real CLI.
- Use `--commit=false --push=false --disable-changelog --disable-version-check`.
- No wrapper, Python, report parser, new dependency, installer, SCM, action,
  experimental flag, credentials, authentication fallback or custom selector program.
- No historical search, highest-version sorting, fallback or major restriction.
- Keep `make upgrade`, the Bash updater, its explicit-version/backup/partial-success
  behavior, Go/kubectl/Node.js routes and twelve completed direct routes unchanged.
- Edit no actual owner pins, installation recipes, defaults, test provisioning,
  runtime/image validation, CI/publication or separate BATS-first cleanup.
- Direct upgrades must preserve dirty edits, ARG-prefix decoys, other pins,
  derived Dockerfiles and backup bytes, without creating backups.
- BATS/Bash tests only; delete obsolete Python tuple entries without new Python
  logic. Keep existing Bash discovery, explicit-version and aggregate tests.
- Inline implementation and one independent final branch review. No merge, push,
  image build, live owner-pin upgrade or next migration without separate approval.

## Review Focus

1. asdf must preserve prefixed, unprefixed and noncanonical tags — Step 3.
2. Each release flag independently rejects both strict tools, with nonzero
   preview/apply rather than successful skipping — Steps 3–4.
3. Mandatory `v`, zero components, leading zeroes and whitespace retain their
   existing strict behavior without imposing a major cap — Step 3.
4. Updating `UPDATECLI_VERSION` changes only the pin, never the installed
   executable, other defaults or credentials — Steps 1, 3 and 7.
5. Wrong ARGs, source/transport errors and missing destinations cannot damage
   dirty files or either backup state — Steps 3 and 7.

---

## File structure and source grounding

| Path | Responsibility / change |
| --- | --- |
| `Makefile` | Replace only the three approved Bash recipe commands. |
| `updatecli.d/asdf.yaml` | New unchanged-tag JSON/file pipeline. |
| `updatecli.d/updatecli.yaml`, `updatecli.d/runner-server.yaml` | New strict source pipelines with the spec's exact query and transformers. |
| `tests/test_helper/github-latest-updatecli.bash` | Extend shared fixtures with optional old version and explicit final-three case data. |
| `tests/test-opencode-support.bats` | Extend Make contracts; add profile-specific real-CLI cases; retire obsolete Make-only assertions. |
| `tests/test_validation_contracts.py` | Delete only the three obsolete Bash-only tuple entries if still present. |
| `CONTRIBUTING.md` | Explain fifteen direct routes, remaining Bash routes and source-profile differences. |
| This plan | Execution checkboxes and measured results. |

Read `AGENTS.md`, the approved spec and current files before editing.
`tests/run-bats.sh` already includes the suite; no new suite/runner registration.
The source runner still uses existing Python tooling, which this batch neither
expands nor replaces. Wiki context comes from the spec's index, repo map,
architecture and open questions, plus `docs/wiki/roadmap.md`; its BATS-first
program is separate planned work, not delivered replacement interfaces.

### Task 1: Deliver the final three GitHub migrations

**Files:** All implementation paths listed above.

**Interfaces:** Reuse the current helper exports and functions; do not rename
them or change the existing nine-tool table:

- Add `github_final_three_cases`, emitting these literal independent expectations:

  ```text
  asdf|asdf-vm/asdf|ASDF_VERSION|v1.2.3|v9.8.7
  updatecli|updatecli/updatecli|UPDATECLI_VERSION|1.2.3|9.8.7
  runner-server|ChristopherHX/runner.server|RUNNER_SERVER_VERSION|1.2.3|9.8.7
  ```

- Add `github_latest_make_cases`, emitting existing `github_latest_cases` plus
  the first three fields of `github_final_three_cases`. Only the two existing
  Make argv/failure loops consume this combined table; the old native matrix
  continues consuming the unchanged nine-tool table.
- Extend `setup_native_github_latest TOOL REPOSITORY ARG BACKUPS [OLD_VERSION]`
  with optional fifth argument defaulting to `1.2.3`. Substitute that value only
  into the fixture's current mapped ARG; existing four-argument callers retain
  all existing behavior and default response.
- Add `setup_native_github_final_three TOOL REPOSITORY ARG BACKUPS OLD_VERSION`:
  call the shared setup with all five arguments, then write
  `{"tag_name":"v9.8.7","draft":false,"prerelease":false}` to its existing
  `GITHUB_LATEST_RESPONSE`. Do not change global response defaults for prior tests.
- Add `assert_native_github_latest_rejected_release`: snapshot; run native
  `pipeline diff` with the existing manifest and preview flags; assert failure
  and unchanged tree; then invoke the existing apply-failure assertion. This
  helper must run from the fixture directory established by native setup.
- Reuse `setup_github_latest_make`, `stub_github_latest_updatecli`,
  `snapshot_github_latest_fixture`, `assert_github_latest_fixture_unchanged` and
  `assert_native_github_latest_failure`. Their paths already include spaces,
  stub logs are outside compared trees and native fixtures isolate HOME/XDG,
  unset GitHub tokens, verify/redirect copied URLs and preserve the real CLI path.
  Do not introduce a parallel fixture framework or HTTP server.

- [x] **Step 1: Baseline in an isolated worktree.**
  Invoke `using-git-worktrees` at execution time; branch from current reviewed
  main, not a retained earlier feature branch. Read the spec and this task brief.
  Record HEAD/index/local Git config, owner Dockerfiles/backups, completed
  manifests, updater/defaults/provisioning configuration, and the installed CLI's
  resolved path and executable checksum in this plan's ignored evidence directory.
  Resolve via `ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli` when available,
  before isolating HOME; do not modify `core.symlinks` or `.tool-versions`.
  Run `make test_source`; require exit 0. Planning baseline `6055b6b` has
  99 Python tests and 120 BATS scenarios; adapt only to actually delivered
  interfaces if separate work has landed, without performing that work here.

- [x] **Step 2: RED Make routing contracts.**
  Add the case-table and shared-fixture interfaces above. Change only the existing
  `GitHub Latest batch Make uses exact direct CLI arguments` and
  `GitHub Latest batch Make propagates CLI failures` loops to the combined table.
  They already assert the exact config/flags, no Bash sentinel, absence of hidden
  validation/build calls, and Make failure for CLI exit 29. Preserve the existing
  missing-executable scenario; do not duplicate it for each manifest.
  Narrow the remaining-Bash loop to `all golang kubectl nodejs`.
  Remove the obsolete `Make routes new upgrades independently and preserves all-tools route`
  test, whose old Bash Make expectations are superseded by these contracts and
  the surviving aggregate routing loop; retain actual Bash-script tests.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`.
  Expected RED: the combined routing cases fail when reaching asdf/Updatecli
  because current recipes still call the Bash sentinel.

- [x] **Step 3: RED native profile coverage.**
  In the existing BATS suite, add these named tests with explicit assertions:
  - `final GitHub tools preview apply and repeat preserve exact pins and backups`:
    iterate the five-field table and both backup modes. Snapshot, run preview,
    require exit 0, the fixture's literal old ARG in its diff, and unchanged tree.
    Build the expected tree independently from the snapshot, replacing only
    `ARG <ARG>=<OLD_VERSION>` with `ARG <ARG>=<EXPECTED_VERSION>`. Apply through
    Make twice; both must exit 0 and match the full expected tree.
    Include the helper's dirty base/derived edits, prefix decoys and backups.
  - `asdf preserves unprefixed and noncanonical release tags`: separate fixtures
    with `9.8.7` and `v9.8.7+build`, flags false, must write those exact complete
    tags. Full-tree comparisons must reject accidental prefix removal/filtering.
  - `asdf does not adopt strict release flag filtering`: fixture
    `{"tag_name":"v9.8.7","draft":true,"prerelease":true}` must still write
    exactly `v9.8.7` with no other changed bytes. This pins the existing asdf
    policy, not an expectation that GitHub Latest returns such a release.
  - `strict GitHub tools reject draft and prerelease flags`: for each strict tool,
    separately write `draft:true,prerelease:false` and
    `draft:false,prerelease:true` with otherwise valid `v9.8.7`. Require the
    rejection helper's nonzero preview/apply and unchanged tree.
  - `strict GitHub tools reject noncanonical tags`: for both strict tools, flags
    false, reject `9.8.7`, `v09.8.7`, `v9.08.7`, `v9.8.07`, `v9.8`,
    `v9.8.7-rc.1`, `v9.8.7+build`, `prefix-v9.8.7`, ` v9.8.7`, and
    `v9.8.7 `. Encode tag fixtures with `jq -n --arg tag "$tag"` and literal
    boolean false fields; require the rejection helper for each.
  - `strict GitHub tools accept zero version`: for both strict tools, `v0.0.0`
    with flags false must apply exactly `0.0.0`, without collateral writes.
  - `strict GitHub tools reject missing release flags`: for both strict tools,
    omit draft and prerelease independently from an otherwise valid response;
    require nonzero preview/apply and unchanged tree.
  - `final GitHub source failures preserve all files`: representative Updatecli
    fixtures with `{broken`, missing response file, missing tag with both flags
    false, and refused `http://127.0.0.1:0/latest.json`; require rejection helper.
    Do not duplicate the existing broad Bash malformed-type matrix.
  - `final GitHub tools missing ARG fails unchanged`: remove each tool's exact
    ARG in a fresh fixture; require existing native apply-failure assertion.
  - `final GitHub tools missing Dockerfile fails unchanged`: representative
    Updatecli fixture with its Dockerfile removed; require apply failure unchanged.
  Print tool/case/backup mode in loop diagnostics and stop on any failed
  assertion, never masking an earlier failure with a later successful iteration.

  The rejection helper's assertions have this shape:

  ```bash
  snapshot_github_latest_fixture
  run updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" \
      --disable-changelog --disable-version-check
  assert_failure
  assert_github_latest_fixture_unchanged
  assert_native_github_latest_failure
  ```

  Run the focused command from Step 2. Expected RED: new native scenarios fail
  on missing production manifests; existing native nine-tool behavior remains
  covered. Record actual RED evidence before adding any production manifest.

- [x] **Step 4: Implement exact native pipelines and prove GREEN.**
  Create three manifests from the approved spec: `name: Upgrade <tool>`,
  matching target IDs, literal repository URLs, native JSON `dasel/v3` and
  exact-ARG file targets. asdf has `key: tag_name` and no transformers.
  The strict pair uses exactly:

  ```yaml
  key: >-
    if (draft == false && prerelease == false)
    { tag_name } else { "" }
  ```

  followed by `find: '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'`
  then `trimprefix: v`. Targets use
  `matchpattern: '(?m)^ARG <ARG>=.*$'` and
  `replacepattern: 'ARG <ARG>={{ source "version" }}'`.
  Replace only the three Make command lines, retaining echoes and PHONYs.
  Delete only `upgrade-asdf`, `upgrade-updatecli`, `upgrade-runner-server` from
  the existing legacy Python Bash-only tuple (or adjust its delivered BATS
  successor if already migrated). Add no Python logic.
  Run the focused suite; require all cases GREEN, including both strict
  preview/apply rejection. If the exact native query cannot satisfy the gate,
  report the incompatibility; do not weaken policy or add a wrapper.

- [x] **Step 5: Prove sensitivity to profile mistakes.**
  In disposable copies only, demonstrate that dropping one strict release-flag
  check, permitting optional `v` for a strict tool, and adding `trimprefix: v`
  to asdf fail the corresponding tests. Restore each mutation, retain its failure
  evidence, and rerun the focused suite GREEN. No live API or owner-pin tests.

- [x] **Step 6: Update maintenance documentation.**
  Update `CONTRIBUTING.md` to identify fifteen direct routes and remaining
  `upgrade-golang`, `upgrade-kubectl`, `upgrade-nodejs` plus aggregate Bash route.
  Explain exact asdf tags, the strict pair's stable-release checks and mandatory
  upstream `v`, tokenless/rate-limited Latest, no major cap/history fallback,
  no staging/committing/pushing/backups, and pin-only success. Include the spec's
  Updatecli `pipeline diff` preview. Keep installation instructions, Bash
  explicit-version guidance and aggregate/individual OpenCode v2 difference.

- [x] **Step 7: Full verification and protected identities.**
  Run `make test_source` and `env -u SKIP pre-commit run --all-files`; require
  exit 0, retaining logs and actual counts. Use 900000ms shell timeouts:
  background runs with a 120000ms deadline were terminated in the prior batch.
  Ensure new files receive their applicable checks, including
  `pre-commit run yamllint --files updatecli.d/asdf.yaml updatecli.d/updatecli.yaml updatecli.d/runner-server.yaml`
  and `pre-commit run shellcheck --files tests/test_helper/github-latest-updatecli.bash tests/test-opencode-support.bats`.
  Compare protected identities from Step 1, including the actual installed CLI
  checksum. Inspect complete staged/unstaged diffs; only approved paths may differ.
  Do not change lint configuration to bypass findings.

- [x] **Step 8: Commit the verified batch.**
  Stage only the approved paths that actually changed, never `git add .`.
  Run `git diff --cached --check`; inspect staged diff, then commit with normal
  hooks and Conventional Commit:
  `feat(maintenance): migrate final GitHub upgrades to Updatecli`.
  Require hooks to pass; distinguish any owner edits from authored work.
  Close the task with its whole-suite verification and execution-ledger evidence.

## Independent review and handoff

- [x] Obtain the one independent final whole-branch review against spec, plan,
  complete branch diff and Review Focus. Address material findings inline with
  RED-to-GREEN evidence and rerun affected/full gates; no per-task review agents.
- [x] Record actual verification, protected identities, review findings and limits
  in this plan's ignored execution ledger; update its completed checkboxes.
- Hand the owner the branch/commit, measured results and absolute-path
  `code ...` commands using the actual worktree paths. Await separate integration
  authorization; preserve worktree/evidence and stop before merge, push, live
  upgrade, image build or another migration.

### Verification and review outcome

Implementation commit: `a879d57ec865064562813171c1330b3607d20354`.
Focused suite: 117 BATS scenarios passed. Full suite: 99 Python tests and
129 BATS scenarios passed; all configured hooks passed. The independent final
reviewer found no Critical, Important or Minor issues and independently passed
the full source suite plus additional both-backup-state failures and
large-component strict-version checks.

Protected pins, backups, prior manifests, defaults, Bash updater, provisioning,
Git configuration and installed Updatecli checksum match baseline. Broader API
schema validation, separate BATS-first cleanup and live discovery/image runtime
verification remain outside this change; their limits are recorded in the
execution ledger. No merge, push, live upgrade or image build was performed.

## Self-review

One task delivers the approved three-tool batch; the two source profiles are
explicit rather than hidden behind a policy framework. Every spec acceptance
maps to a named test or verification step. Four-argument fixture callers keep
their old defaults, the new five-field table carries independent expected output,
and only Make contracts combine the old/new tables. Native conditional execution
remains a measured acceptance gate, not an assumption based on documentation.
