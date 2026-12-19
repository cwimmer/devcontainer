# Nine GitHub Latest Targets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate nine individual Make upgrade targets to direct native Updatecli,
preserving their existing GitHub Latest discovery and exact ARG destinations.

**Architecture:** Nine independent JSON/file manifests follow the existing
Terraform pattern. One test-only Bash helper supplies a fixed mapping table and
disposable fixtures; BATS exercises Make routing and the real installed CLI.
Aggregate and unmigrated individual upgrades remain on Bash.

**Tech Stack:** GNU Make, Updatecli 0.126.0, YAML, BATS/Bash, GNU coreutils and sed;
existing source/lint gates.

**Spec:** `docs/superpowers/specs/2026-12-18-github-latest-batch-updatecli-design.md`

## Global Constraints

- Preserve `make upgrade-<tool>` names, GitHub's Latest designation,
  leading-`v` removal, and each application's exact Dockerfile ARG.
- No wrapper, custom selector, report parser, Python implementation,
  provisioning framework, new dependency, or standalone Go program.
- No semver filter, major cap, historical search, fallback, GraphQL, credential
  requirement, SCM, actions, experimental flags, staging, committing, or pushing
  in the upgrade operations.
- Use `--commit=false --push=false --disable-changelog --disable-version-check`.
- Leave `scripts/update-versions.sh`, owner pins, installation recipes, defaults,
  test provisioning, image validation, CI/publication, and downstream tooling intact.
- Preserve Terraform/v1/v2 routes; keep `upgrade` and `upgrade-{golang,kubectl,updatecli,runner-server,asdf,nodejs}`
  on Bash. Do not create or modify backups through the nine direct routes.
- Preserve unrelated dirty edits, similarly named ARGs, other pins, derived
  Dockerfiles, and existing backup bytes.
- Add tests only in BATS/Bash. Remove obsolete legacy Python tuple entries only;
  do not add Python logic or carry out the separate BATS-first cleanup.
- Inline implementation; one independent final branch review. No merge, push,
  live owner-pin upgrade, image build, or additional migration without approval.

## Review Focus

1. Missing Updatecli must fail, not silently fall back to Bash — Step 2.
2. A checkout path containing spaces must retain argument boundaries — Steps 2–3.
3. Existing/absent backups and dirty ARG-prefix decoys must survive — Step 3.
4. Latest crossing majors, including Helm, must remain eligible — Step 3.
5. A broken source or missing destination must fail without writes — Step 3.

---

## File structure and source map

| Path | Responsibility / change |
| --- | --- |
| `Makefile` | Replace only the nine Bash recipe commands. |
| `updatecli.d/{tflint,trivy,terraform-docs,doctl,gh,bats,helm,kind,kubectx}.yaml` | Create one native JSON/file manifest per approved mapping. |
| `tests/test_helper/github-latest-updatecli.bash` | Create focused, test-only fixture orchestration and independent mapping table. |
| `tests/test-opencode-support.bats` | Load the helper, add consolidated matrix scenarios, narrow the remaining-Bash loop. |
| `tests/test_validation_contracts.py` | If still present, delete only nine obsolete names from the Bash-only tuple. |
| `CONTRIBUTING.md` | Document twelve direct targets, six remaining Bash targets, preview and backup behavior. |
| This plan | Check off execution steps and record final review/evidence. |

The existing `tests/run-bats.sh` and `tests/run-source-tests.sh` already select
`tests/test-opencode-support.bats`; no new suite registration or runner is needed.
Read `tests/test_helper/terraform-updatecli.bash` and
`tests/test_helper/opencode2-updatecli.bash` for real-CLI and snapshot patterns.
The suite's `setup_updater` stubs curl: native Updatecli performs its own requests.

### Task 1: Deliver the nine-target migration and its acceptance coverage

**Files:** All implementation paths in the table above.

**Interfaces:** New functions in `tests/test_helper/github-latest-updatecli.bash`
return shell status 0 on success and nonzero on failure unless specified:

- `github_latest_cases` writes the following literal `tool|repository|ARG` records.
  It must not derive expectations from production manifests or the Bash updater.

  ```text
  tflint|terraform-linters/tflint|TFLINT_VERSION
  trivy|aquasecurity/trivy|TRIVY_VERSION
  terraform-docs|terraform-docs/terraform-docs|TERRAFORM_DOCS_VERSION
  doctl|digitalocean/doctl|DOCTL_VERSION
  gh|cli/cli|GH_VERSION
  bats|bats-core/bats-core|BATS_VERSION
  helm|helm/helm|HELM_VERSION
  kind|kubernetes-sigs/kind|KIND_VERSION
  kubectx|ahmetb/kubectx|KUBECTX_VERSION
  ```

- `setup_github_latest_make TOOL` creates a fresh directory beneath
  `$BATS_TEST_TMPDIR` with spaces in its name, copies Makefile, the three
  Dockerfiles and updater, and exports `GITHUB_LATEST_REPO`,
  `GITHUB_LATEST_TOOL`, `GITHUB_LATEST_ARGS`, and `GITHUB_LATEST_MAKE_BINARY`.
  Logs stay outside the compared checkout. Use unique directories per call.
- `stub_github_latest_updatecli` installs a fixture-local CLI that records one
  argv entry per line to `$GITHUB_LATEST_ARGS` and exits
  `${GITHUB_LATEST_UPDATECLI_STATUS:-0}`. Replace the copied Bash updater with a
  logging failure sentinel so unexpected fallback cannot pass unnoticed.
- `setup_native_github_latest TOOL REPOSITORY ARG BACKUPS` consumes a table row
  and `BACKUPS=present|absent`; calls the Make setup and exports
  `GITHUB_LATEST_ARG`, `GITHUB_LATEST_MANIFEST`, `GITHUB_LATEST_RESPONSE`.
  Resolve the real CLI before isolating HOME, using
  `ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli` when asdf is available.
  Preserve its absolute executable path across repeated setup calls in a test.
  Copy the corresponding manifest, require its exact expected production URL,
  and replace only that URL with `file://$GITHUB_LATEST_RESPONSE`.
  Default response is `{"tag_name":"v9.8.7"}`; change only the fixture's mapped
  current ARG to `1.2.3`. Add dirty lines, `ARG <ARG>_EXTRA=keep-me`, edits to
  derived Dockerfiles and, when requested, distinct backups for all three files.
  Isolate HOME/XDG paths outside the compared checkout; unset `GITHUB_TOKEN`,
  `GH_TOKEN`, `UPDATECLI_GITHUB_TOKEN`; set `OTEL_TRACES_EXPORTER=none`.
- `snapshot_github_latest_fixture` exports `GITHUB_LATEST_BEFORE`, a fresh
  complete checkout copy outside the checkout.
- `assert_github_latest_fixture_unchanged` recursively compares that snapshot.
- `assert_native_github_latest_failure` snapshots, invokes
  `make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"`,
  asserts nonzero status, and asserts complete unchanged bytes.

- [x] **Step 1: Establish an isolated, verified baseline.**
  Invoke `using-git-worktrees` at execution time. Start from reviewed current
  `main`, not an older migration branch; read the approved spec, this plan and
  current `AGENTS.md`. Record branch/HEAD, index, Git config, three owner
  Dockerfiles, existing backup identities and completed manifests under ignored
  execution evidence. Run `make test_source`; require exit 0 before editing.
  The planning baseline is `d06d05b`: testing policy/roadmap are committed, but
  the separate cleanup is not implemented. If that changes, inspect delivered
  test interfaces without implementing any roadmap project here.

- [x] **Step 2: Write the failing Make contracts and helper.**
  Load the new helper in the existing suite. Add these BATS cases:
  - `GitHub Latest batch Make uses exact direct CLI arguments`: loop over all
    table rows, install the stub, invoke each target and compare the recorded
    file with exactly `pipeline`, `apply`, `--config`,
    `updatecli.d/<tool>.yaml`, `--commit=false`, `--push=false`,
    `--disable-changelog`, `--disable-version-check`, one per line.
    Require no fallback sentinel call. Check `make -sn` for each target excludes
    `test_source`, `test_all`, `setup_tests`, `pre-commit`, and Docker commands.
  - `GitHub Latest batch Make propagates CLI failures`: for every row, stub
    status 29 must make Make fail with `Error 29`, after recording the exact argv.
  - `GitHub Latest batch missing executable fails without Bash fallback`: for
    tflint, invoke the saved absolute Make with a child PATH containing no
    Updatecli; require failure, unchanged fixture bytes, and no fallback call.
    Create the empty PATH directory outside the fixture before its snapshot.
  Remove only these nine tools from the existing remaining-Bash loop. Its list
  becomes `all golang kubectl updatecli runner-server asdf nodejs`; preserve its
  assertions and all legacy Bash discovery/explicit-version scenarios.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`.
  Expected RED: the new direct-invocation cases fail on current Bash recipes.
  Record the actual failing assertions, not just a test-command failure.

- [x] **Step 3: Write the failing native acceptance cases.**
  Implement the native fixture/snapshot interfaces above, then add:
  - `GitHub Latest batch native preview apply and repeat preserve other bytes`:
    for every table row and both backup modes, preview with
    `updatecli pipeline diff --config "$GITHUB_LATEST_MANIFEST" --disable-changelog --disable-version-check`;
    require exit 0 and an unchanged complete tree. Independently copy the
    snapshot to an expected tree and change only its known `ARG <ARG>=1.2.3`
    to `ARG <ARG>=9.8.7` with sed. Invoke the corresponding Make target twice,
    requiring exit 0 and full expected-tree equality after each invocation.
    The apply assertion has this shape (`expected` is outside the checkout):

    ```bash
    cp -a "$GITHUB_LATEST_BEFORE/." "$expected/"
    sed -i "s/^ARG ${GITHUB_LATEST_ARG}=1.2.3$/ARG ${GITHUB_LATEST_ARG}=9.8.7/" "$expected/Dockerfile"
    run make --no-print-directory -s -C "$GITHUB_LATEST_REPO" "upgrade-$GITHUB_LATEST_TOOL"
    assert_success
    diff -r "$expected" "$GITHUB_LATEST_REPO"
    ```

  - `GitHub Latest batch native accepts an unprefixed tag`: representative
    tflint with `{"tag_name":"9.8.7"}` must yield exactly the same expected edit.
  - `GitHub Latest batch native source failures leave all files unchanged`:
    fresh representative tflint fixtures for malformed JSON (`{broken`),
    missing `tag_name` (`{}`), missing response file, and manifest URL replaced
    by `http://127.0.0.1:0/latest.json`; use the unchanged-failure assertion.
  - `GitHub Latest batch native missing ARG fails unchanged`: for every row,
    remove only its destination ARG, then use the unchanged-failure assertion.
  - `GitHub Latest batch native missing Dockerfile fails unchanged`:
    representative tflint fixture, delete its `Dockerfile`, assert failure.
  All loops must stop/report on a failed assertion, with the tool and backup
  mode identified; a later iteration must never mask an earlier failure.
  Run the focused command from Step 2. Expected RED: the new native fixtures
  fail because the production manifests do not yet exist.

- [x] **Step 4: Implement only the approved production changes.**
  Create the nine YAML files with the spec's exact Terraform-shaped template:
  `kind: json`, `key: tag_name`, `engine: dasel/v3`, `trimprefix: v`;
  `kind: file`, `sourceid: version`, `file: Dockerfile`,
  `matchpattern: '(?m)^ARG <ARG>=.*$'`,
  `replacepattern: 'ARG <ARG>={{ source "version" }}'`.
  Use the literal approved repositories, matching target IDs, and display names
  `Upgrade <tool>`. Replace only the nine Make command lines with direct apply
  recipes and exact flags from Global Constraints, retaining echoes and PHONYs.
  Delete the same nine entries from the legacy Bash-only Python tuple if it
  remains; otherwise update its existing BATS successor and do not restore it.
  Do not add stricter tag validation or modify Bash discovery.

- [x] **Step 5: Verify GREEN and the tests' sensitivity.**
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`; require exit 0,
  all new matrices passing and existing migrated/legacy behavior still passing.
  Against disposable copies only, demonstrate that a wrong upstream URL, wrong
  destination ARG, and a Helm major cap are caught by the corresponding tests.
  Record the failures and restore those test-owned mutations. If real CLI
  behavior violates acceptance, investigate before expanding scope; do not add
  a wrapper, parser, credentials, or new framework as a workaround.

- [x] **Step 6: Update the maintenance guide.**
  In `CONTRIBUTING.md`, name the nine new direct targets alongside Terraform/v1/v2,
  list the six remaining Bash targets and aggregate route, and show the spec's
  exact tflint `pipeline diff` example. Explain GitHub Latest, tokenless access
  and rate limits, no historical/major filtering, exact-ARG edits, unchanged
  existing backups/no new backups, and pin-only success rather than validation.
  Retain the aggregate-vs-individual v2 source distinction and Bash explicit
  version guidance. Read the changed section against the actual recipes.

- [x] **Step 7: Run full gates and inspect protected identities.**
  Run `make test_source`, then
  `env -u SKIP pre-commit run --all-files`; require exit 0 for both. Ensure new
  untracked manifests/helper receive their applicable lint checks explicitly via
  `pre-commit run --files <the-nine-YAML-paths> tests/test_helper/github-latest-updatecli.bash tests/test-opencode-support.bats`.
  Compare protected owner pins, backups, Bash updater, completed manifests and
  configuration with Step 1. Inspect the complete staged/unstaged diff. Only
  approved implementation, guide, and plan-progress paths may differ.

- [x] **Step 8: Commit the verified migration.**
  Stage only the paths listed under this task that actually changed, including
  new files, never `git add .`. Run `git diff --cached --check`, inspect staged
  diff, and commit with normal hooks:
  `feat(maintenance): migrate nine GitHub Latest upgrades to Updatecli`.
  Require hooks to pass and distinguish any unrelated owner changes from work
  authored here. No merge or push follows this commit.

## Independent final review and handoff

- [x] Obtain exactly one independent whole-branch review against the approved
  spec, complete branch diff and Review Focus. The reviewer must inspect tests
  and source rather than rely only on reported GREEN results. Address material
  findings inline with failing regression evidence, then rerun affected and
  full gates; do not create per-task agent review loops.
- [x] Record actual baseline, RED/GREEN, full-gate, protected-identity and review
  evidence in the worktree's ignored execution directory. Mark this plan's
  completed checkboxes; state any unavailable checks and verification limits.
- Hand the owner the branch/commit and measured results, plus absolute-path
  `code ...` commands using the actual worktree paths for Makefile, manifests and
  guide. The owner subsequently authorized integration into `main` after
  completion/review. Fast-forward the clean main checkout and verify its source
  and lint gates and protected identities before handing it back for owner
  testing. Do not run a live upgrade, image build, publish, push, or begin another
  migration.

### Branch verification and review outcome

Implementation commit: `d4d5ebb399517b9606c45de059f54f96512ef483`.
All 99 Python tests and 120 BATS scenarios passed, as did all configured hooks.
The one independent final reviewer reported no Critical, Important or Minor
findings and no declined judgments; independently reran the full source suite
successfully. Owner pins, backup bytes, Bash discovery and previous manifests
remain unchanged. No live upgrade, image build, remote CI, or publication was
performed. Main integration and merged-checkout verification follow under the
owner's authorization; their exact evidence is retained in the execution ledger.

## Plan self-review and wiki grounding

One task is appropriate: routing, manifests, fixtures and guide form one
independently testable deliverable; no application needs a new subsystem.
The approved mapping, flags, native semantics, dirty/backup preservation,
negative cases, remaining routes, documentation and review each map to an
explicit step. The helper interfaces above are the only new test interfaces.

Wiki context is the approved spec's index/repo-map/architecture/operations/testing
and open-questions grounding plus current `docs/wiki/roadmap.md` (RM-001 through
RM-018). That roadmap is planned cleanup, not this migration. Source verification
confirms the four-file BATS runner and legacy Python tuple still exist at planning
time; neither is an excuse to add Python or implement unrelated cleanup.
