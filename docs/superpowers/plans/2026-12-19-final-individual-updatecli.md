# Final Individual Upgrade Targets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate Go, kubectl and Node.js individual upgrades to direct native
Updatecli, completing eighteen individual routes without migrating aggregate.

**Architecture:** Native file sources retain the Go and kubectl text endpoints;
a native JSON source reads Node's first release-index entry. Native transformers
produce the existing pin granularity, and exact-ARG file targets preserve dirty
files. Extend the current BATS suite using small Bash/socat HTTP fixtures.

**Tech Stack:** GNU Make, Updatecli 0.126.0, Dasel v3, YAML, BATS/Bash, jq, socat.

**Spec:** `docs/superpowers/specs/2026-12-19-final-individual-updatecli-design.md`

**Execution status:** Implemented and independently reviewed. The Important
whitespace compatibility finding is fixed and verified. Awaiting owner integration
choice; not merged or pushed.

## Global Constraints

- Preserve `make upgrade-golang`, `make upgrade-kubectl`, `make upgrade-nodejs`,
  their exact endpoints, destination Dockerfiles and ARGs.
- Go: first line of `https://go.dev/VERSION?m=text`; remove one initial `go`.
- kubectl: `https://dl.k8s.io/release/stable.txt`; follow redirects, remove one
  initial `v`, omit a normal terminal newline from the pin.
- Node: first entry's `version` at `https://nodejs.org/dist/index.json`; extract
  the major digits as text. No LTS filter, sort, alternate source or major cap.
- No new canonical-semver filter. Go/kubectl unprefixed values remain unprefixed.
  Node zero/leading-zero majors and prerelease suffixes remain eligible.
- Native query/extraction failure must return nonzero for preview and apply,
  without writes or successful skipping. The owner approved rejecting malformed
  Node versions instead of Bash sed's accidental nonmatching passthrough.
- Use `--commit=false --push=false --disable-changelog --disable-version-check`.
- No wrapper, Python, report parser, custom selector, new runtime dependency,
  SCM/action, credentials, automatic provisioning, validation or image build.
- Keep aggregate `make upgrade`, `scripts/update-versions.sh`, its explicit-version
  and backup/partial-success behavior, fifteen prior manifests/recipes and the
  separate BATS-first program unchanged.
- Preserve unrelated dirty edits, ARG-prefix/wrong-file decoys, other pins,
  both non-target Dockerfiles and existing backups. Create no backups.
- BATS/Bash tests only; remove obsolete Python tuple entries without new Python
  logic. Preserve actual Bash updater and aggregate tests.
- Do not edit owner pins, installers, defaults, provisioning or CI/publication.
  No live owner-pin upgrade, image build, push or merge without separate approval.
- Use isolated inline implementation with one independent final whole-branch
  review; do not reopen execution-method selection.

## Review Focus

1. Go's metadata second line must never become part of the pin, and an empty
   first line must not fall through to another line — Step 3.
2. kubectl redirects and a normal terminal newline must work through real HTTP,
   without introducing whitespace trimming beyond the spec — Steps 3–4.
3. An unsorted Node index with conflicting LTS flags must select the first entry,
   retain major digits textually and never write a full version — Step 3.
4. Node must update only `Dockerfile.OpenCode` even when all three files contain
   its ARG or prefix decoys; both backup states remain intact — Step 3.
5. Empty/malformed data, transport errors and missing mapped destinations must
   fail preview/apply without damaging dirty files — Steps 3–4.

---

## File structure and grounding

| Path | Responsibility |
| --- | --- |
| `Makefile` | Replace only three individual Bash commands; retain echoes/PHONYs. |
| `updatecli.d/golang.yaml` | First-line text source, prefix removal, base Go ARG. |
| `updatecli.d/kubectl.yaml` | Stable text source, newline/prefix removal, base kubectl ARG. |
| `updatecli.d/nodejs.yaml` | First JSON entry, major extraction, v1 `NODE_MAJOR`. |
| `tests/test_helper/final-individual-updatecli.bash` | Literal cases, native disposable setup, HTTP lifecycle, rejection assertion. |
| `tests/test_helper/release-response.bash` | One-request Bash HTTP handler for release body and redirect. |
| `tests/test-opencode-support.bats` | New Make/native cases, helper load/teardown, aggregate-only Bash Make assertion. |
| `tests/test_validation_contracts.py` | Delete only the three obsolete Bash-only target entries if still present. |
| `CONTRIBUTING.md` | Eighteen routes, exact policies, previews, aggregate boundary. |
| This plan | Execution checkboxes, measured outcomes and evidence references. |

Read `AGENTS.md`, the approved spec, current Make/manifests, and these test files
before editing. RM-002 landed during design: `tests/run-source-tests.sh` now also
registers `tests/test-devcontainer-support.bats`, and unrelated Python contracts
were retired. Do not replay those edits or assume an old suite count. Add cases
to the already registered OpenCode suite; no new suite/runner/provisioning change.

### Task 1: Deliver the final three individual routes

**Files:** All implementation paths above.

**Interfaces — consumed unchanged:**

- From `github-latest-updatecli.bash`: `setup_github_latest_make TOOL`,
  `stub_github_latest_updatecli`, `snapshot_github_latest_fixture`,
  `assert_github_latest_fixture_unchanged`, and their `GITHUB_LATEST_*` exports.
  These Make/whole-tree operations do not require a GitHub native source.
- Keep `github_latest_cases`, `github_final_three_cases`,
  `github_latest_make_cases` and all existing native setup/expectations unchanged.
- Model HTTP startup/cleanup on `start_npm_fixture` / `stop_npm_fixture` and
  `npm-registry-response.bash`; do not change that fixture's behavior.

**Interfaces — produced in the new Bash helper:**

- `final_individual_cases`: literal rows

  ```text
  golang|https://go.dev/VERSION?m=text|Dockerfile|GOLANG_VERSION|1.2.3|9.8.7
  kubectl|https://dl.k8s.io/release/stable.txt|Dockerfile|KUBECTL_VERSION|1.2.3|9.8.7
  nodejs|https://nodejs.org/dist/index.json|Dockerfile.OpenCode|NODE_MAJOR|1|9
  ```

- `setup_native_final_individual TOOL BACKUPS`, where BACKUPS is `present` or
  `absent`: resolve/cache `FINAL_NATIVE_BINARY` before HOME isolation, then call
  the existing Make setup and link the executable in its `bin/`. Export
  `FINAL_MANIFEST`, `FINAL_FILE`, `FINAL_ARG`, `FINAL_RESPONSE`, `FINAL_REQUESTS`,
  `FINAL_URL`, `FINAL_PID`; keep `GITHUB_LATEST_REPO` for shared tree assertions.
  Read mapping/old values from the literal table, never from production YAML.
  Copy manifests, verify the selected exact production `file:` URL with
  `grep -Fx`, and replace only that copied URL with `FINAL_URL`.
  Set the mapped fixture pin to its old value. Add dirty comments and
  `ARG <ARG>_EXTRA=keep-me` to all three Dockerfiles and
  `ARG <ARG>=wrong-file-keep` to each non-target file (without duplicate ARGs).
  Create distinct backups for all three only in `present` mode.
  Isolate HOME/XDG, unset GitHub tokens, disable telemetry as earlier fixtures do,
  and `cd` into the disposable checkout. No edits to production files.
- Default response bytes: Go `go9.8.7\ntime 2026-12-01T00:00:00Z\n`;
  kubectl `v9.8.7\n`; Node the spec's two-entry `9`/`99` non-LTS/LTS example.
- `start_final_release_fixture` / `stop_final_release_fixture`: serve
  `FINAL_RESPONSE` at `/release` on kernel-assigned IPv4 loopback, export
  `FINAL_URL=http://127.0.0.1:<port>/release`, record GET request lines in
  `FINAL_REQUESTS`. `/redirect` returns 302 with `Location: /release` and an
  empty body; unknown routes return 404. The handler reads request headers with
  five-second read timeouts and sends accurate Content-Length/Connection: close.
  Use the existing socat `TCP4-LISTEN:0,...,fork` pattern, five-second inactivity
  timeout, closed FD 3, and at most 100 readiness checks at 0.05 seconds. Check
  process liveness; fail with logs on startup failure. Cleanup kills/waits for
  the listener; stop any previous instance before starting another in a loop.
  Store body, request/startup logs outside the compared checkout, under the
  BATS temporary directory. Keep the listener alive for all native HTTP reads;
  file resources may probe a URL before reading it.
- `assert_final_individual_rejected`: snapshot; run `pipeline diff` with
  `FINAL_MANIFEST`, `--disable-changelog --disable-version-check`, assert
  failure and unchanged tree; run the fixture Make target, assert failure and
  unchanged tree again. Use the selected tool from `GITHUB_LATEST_TOOL`.

- [x] **Step 1: Establish isolation and baseline.**
  Use `using-git-worktrees` at execution time, branching from current reviewed
  main. Record HEAD/index/local Git config, owner pins/backups, all fifteen
  existing manifests, updater, `.tool-versions`, installer/provisioning and hook
  configuration, plus the actual installed CLI path/checksum in ignored execution
  evidence. Resolve with `ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli`
  before isolating HOME when asdf exists. Do not change Git config or defaults
  to repair shim resolution; new worktrees may materialize `.tool-versions`.
  Run `make test_source`, require exit 0 and record actual counts.

- [x] **Step 2: Write and observe RED Make contracts.**
  Add the literal cases helper and load it after the existing GitHub helper.
  Add three named tests iterating all three literal rows:
  `final individual Make uses exact direct CLI arguments` (exact argv from the
  spec, no Bash sentinel and no hidden test/setup/build calls in dry-run output);
  `final individual Make propagates CLI failures` (stub exit 29 gives Make failure
  with `Error 29`, no fallback); `final individual missing CLI has no Bash fallback`
  (remove stub, use the existing restricted-PATH/make-binary pattern, require
  failure mentioning Updatecli, no fallback or changed fixture bytes).
  Reuse the existing Make stub's `GITHUB_LATEST_ARGS`, `GITHUB_LATEST_FALLBACK`
  and `GITHUB_LATEST_UPDATECLI_STATUS`, not a second stub protocol.
  Replace the old mixed remaining-Bash routing loop with an aggregate-only
  `make -sn upgrade` assertion for `scripts/update-versions.sh --all`, without
  Updatecli. Retain actual Bash script tests.
  Run `bash tests/run-bats.sh tests/test-opencode-support.bats`; record expected
  failures at the old three Bash routes before adding production changes.

- [x] **Step 3: Write and observe RED real-CLI profile tests.**
  Implement the native fixture/handler interfaces above and add
  `stop_final_release_fixture` to the suite teardown alongside `stop_npm_fixture`.
  Add these tests, printing tool/case/backup diagnostics:
  - `final individuals preview apply and repeat preserve exact trees`: all three
    tools, both backup modes. Snapshot; preview succeeds, shows the literal old
    ARG, changes no bytes. Build the expected full tree from that snapshot,
    replacing only the literal mapped old ARG with the table's expected value.
    Apply via Make twice, each exit 0 and exactly matching the expected tree.
    Assert a GET `/release` occurred; do not require an exact request count.
  - `Go uses only its first line without canonical filtering`: separate bodies
    `9.8.7\nignored\n` -> `9.8.7`, `go9.8rc1\nignored\n` -> `9.8rc1`;
    default fixture already covers timestamp exclusion. Compare complete trees.
    `\ngo9.8.7\n` must fail preview/apply unchanged, never use its second line.
  - `kubectl preserves designation with or without prefix and newline`: four
    combinations of `v9.8.7`/`9.8.7` and terminal LF present/absent all write
    exactly `9.8.7`. Add `v9.8rc1\n` -> `9.8rc1` to catch added semver filtering.
  - `kubectl follows HTTP redirects natively`: change only the fixture manifest's
    local `/release` URL to `/redirect`, clear request log, run preview and Make
    apply; require success, unchanged preview, exact expected applied tree,
    and both GET `/redirect` and GET `/release` in the log.
  - `Node takes first entry major without LTS sorting or integer normalization`:
    default unsorted/conflicting-LTS fixture must write `9`; further first versions
    `v0.1.0`, `v09.8.7`, `v9.8.7-rc.1` must write `0`, `09`, `9`.
    Keep later `v99.0.0` LTS entry; use jq to encode fixture bodies. Compare trees,
    including wrong-file `NODE_MAJOR` and prefix decoys.
  - `final individual source failures preserve dirty files`: Go and kubectl empty
    bodies; Node `{broken`, `[]`, `[{}]`, `[{"version":""}]`, and
    `[{"version":"not-a-version"}]`. Each uses the rejection assertion.
    For all three tools also redirect copied URL to refused
    `http://127.0.0.1:0/release`, requiring nonzero preview/apply unchanged.
    Run these failures in both backup modes, keeping diagnostics explicit.
  - `final individual missing destinations fail unchanged`: all tools and both
    backup modes, separate fixtures removing the mapped ARG or mapped file.
    Require preview/apply failure and unchanged remaining fixture bytes.
  Run the focused command again. Record RED due to missing manifests; pre-existing
  native cases must retain their existing coverage. Never mask a failed assertion
  with a later successful loop iteration.

- [x] **Step 4: Implement native sources, targets and direct recipes.**
  Create the three manifests with `name: Upgrade <tool>`, source ID `version`:
  - Go `kind: file`, exact URL, `line: 1`, transformer `trimprefix: go`.
  - kubectl `kind: file`, exact URL, sequential transformers
    `trimsuffix: "\n"` then `trimprefix: v`. This removes a normal terminal LF
    without broad TrimSpace or a first-line selector that hides extra content.
  - Node `kind: json`, exact URL, `engine: dasel/v3`, `key: '$this[0].version'`;
    transformer `findsubmatch: {pattern: '^v([0-9]+)\.', captureindex: 1}`,
    then `trimprefix: v`. That last transformer is an intentional empty-result
    guard (no-op on major digits), following existing find/guard practice.
  Use the spec's exact file-target regex and destination. For Go/kubectl, pass
  source bytes through a target `addprefix: ARG <ARG>=` transformer and omit
  `replacepattern`: runtime YAML interpolation otherwise strips trailing
  whitespace, as demonstrated and fixed during final review. Node retains the
  spec's replacement template because its extracted major has only digits.
  Keep a natural source-referencing target name (`Set <ARG> to {{ source "version" }}`)
  for Go/kubectl: the installed CLI otherwise reports source failures as successful
  skips after removing the replacement-template reference. Regression cases must
  retain nonzero preview/apply on failures.
  Replace only the three Make Bash commands with
  the direct invocation; preserve echoes/PHONYs.
  Delete only `upgrade-golang`, `upgrade-kubectl`, `upgrade-nodejs` from the legacy
  Python tuple; aggregate stays. If separate cleanup has replaced it, adjust its
  delivered successor, not the roadmap's proposed future interface.
  Run focused BATS; require GREEN for real HTTP/newline/redirect/query behavior,
  empty-result rejection and file safety. Pinned source supports these native
  mechanisms but is not real-CLI evidence. If the proposed selector or transformer
  syntax is incompatible, use only the equivalent documented native spelling,
  record it, and rerun all profile cases. If the behavior itself is unsupported,
  stop and report; no wrapper or relaxed acceptance.

- [x] **Step 5: Prove tests catch policy and targeting mistakes.**
  In disposable copies only, independently mutate Go to `line: 2`, Node's selector
  to `$this[1].version` (the higher/LTS entry), remove Node's major transformer chain,
  change Node's target file to `Dockerfile` containing its decoy, change a target
  match to its `_EXTRA` ARG, and remove kubectl's newline transformer. Each must
  fail the corresponding named profile/tree test. Restore each copy, retain
  failure logs, and rerun unmodified focused BATS GREEN. No owner pin changes.

  Measured adjustment: the initial YAML-interpolated target made suffix removal
  an equivalent mutation, but also incorrectly lost trailing spaces. After the
  review fix passes source bytes directly, removing kubectl's suffix transformer
  fails the whole-tree newline test as originally intended. Both observations
  are retained; no internal-text assertion or compatibility waiver was needed.

- [x] **Step 6: Update contributor maintenance guidance.**
  Explain eighteen direct individual routes and aggregate as the sole Bash Make
  upgrade route. Document the exact three discovery/output rules, Node current
  versus LTS and major-only behavior, Go metadata exclusion, tokenless sources,
  native source errors, pin-only/no-backup scope and preview commands such as
  `updatecli pipeline diff --config updatecli.d/nodejs.yaml --disable-changelog --disable-version-check`.
  Preserve Bash explicit-version instructions and aggregate/individual OpenCode
  v2 policy difference. Do not describe Bash retirement as delivered.

- [x] **Step 7: Verify full gates and protected identities.**
  Run `make test_source` and `env -u SKIP pre-commit run --all-files`; require exit
  0 and record measured counts/logs. Use 900000ms shell timeouts. Explicitly check
  new untracked files before staging with
  `pre-commit run yamllint --files updatecli.d/golang.yaml updatecli.d/kubectl.yaml updatecli.d/nodejs.yaml`
  and `pre-commit run shellcheck --files tests/test_helper/final-individual-updatecli.bash tests/test_helper/release-response.bash tests/test-opencode-support.bats`.
  Compare baseline protected identities, including actual installed Updatecli and
  owner backups. Compare symlink blobs/modes rather than dereferenced bytes when
  checking `.tool-versions` across differently materialized checkouts. Inspect
  complete staged/unstaged diffs; no owner edits or out-of-scope paths included.

- [x] **Step 8: Commit the verified batch.**
  Stage only authored approved paths, never `git add .`. Run
  `git diff --cached --check`, inspect the staged diff, and commit with normal
  hooks: `feat(maintenance): migrate final individual upgrades to Updatecli`.
  Require successful hooks and close the task with whole-suite evidence.

## Independent review and handoff

- [x] Obtain one independent final whole-branch review against the approved spec,
  this plan, complete diff and all five Review Focus items. Address material
  findings inline with RED/GREEN evidence and rerun affected/full gates.
- [x] Record actual results, native spelling adjustments, review findings and
  limits in this plan's ignored execution ledger; mark completed checkboxes.
- Hand the owner the branch/commit, measured gates and absolute-path `code ...`
  review commands. Preserve evidence and worktree pending integration choice.
  Do not merge, push, perform live owner upgrades, build images, convert aggregate
  or retire Bash without separate authorization.

### Verification and review outcome

Initial implementation: `55208628e21427057e3152f57d16f22ca806752f`.
Independent review passed 97 Python tests and 145 BATS scenarios and identified
one Important compatibility issue: runtime replacement-template rendering dropped
Go/kubectl trailing whitespace. Two new regressions reproduced it before a fix.
Native target transformers now preserve source bytes, including trailing spaces
and tabs, while source-referencing names preserve nonzero source-error exits.

Post-fix verification: 97 Python tests, 147 BATS scenarios and 128 focused BATS
scenarios pass. Explicit newline-transformer removal now fails the exact-tree
test; the earlier equivalent-mutation observation is superseded. All other
selection/targeting mutations were caught. No compatibility waiver is required.
Protected pins/backups, fifteen prior manifests, updater/defaults/provisioning and
the installed executable remain unchanged.

No Critical or Minor findings were reported. Review was independent; its fix was
verified inline by RED→GREEN and complete gates, without another review dispatch.
Broader schema defense, aggregate/Bash retirement, separate test cleanup and live
availability/image/runtime/CI/publication verification remain outside this batch.

## Wiki context used

The approved spec's wiki index, repo map, architecture and open questions establish
the pin/Make/image boundaries; `docs/wiki/roadmap.md` keeps BATS-first cleanup
separate. The wiki's all-Bash description is stale; current source is authoritative.

## Source-grounding notes

- **Confirmed:** current Make mappings and Bash discovery match the approved spec.
  RM-002 source/runner interfaces have landed; use them without replaying cleanup.
  Existing Bash/socat npm fixture demonstrates bounded port discovery and teardown.
- **Confirmed upstream:** Updatecli v0.126.0 `pkg/core/text/main.go` preserves full
  HTTP response bytes and provides first-line reads; its transformer implementation
  uses `findsubmatch.pattern`/`captureindex`, returning empty on no match. A following
  transformer rejects empty input. These justify explicit LF removal and Node's
  guard, not a claim that the combined manifests have run.
- **Unverified until execution:** installed-CLI root-array selector, native HTTP
  redirect/newline behavior and all complete-tree assertions. No live discovery,
  artifact/runtime/build, remote CI or publication claim is made.

## Self-review

One task delivers the approved bounded batch, including its own fixtures, tests
and documentation. Every acceptance maps to a named test or measured gate; all
five Review Focus items are exercised in Step 3. Helper exports are shared only
through the declared interfaces. The HTTP server is test-only Bash/socat, reusing
installed tools rather than adding Python/Go provisioning. All prior GitHub
tables remain independent. Failure-policy differences stay within the approved
Node boundary; aggregate and retirement remain separate.
