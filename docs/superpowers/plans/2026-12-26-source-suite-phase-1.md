# Source Suite Phase 1: Baseline and Vestigial Test Retirement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Establish a reproducible warm baseline and remove obsolete source checks while proving that current failures remain detectable.

**Architecture:** Keep the explicit offline BATS runner and single source gate. Use temporary profiling outside the measured runs, exercise real Make routes in existing isolated fixtures, and move the `gh` pin check to the built base only after verifying it.

**Tech Stack:** GNU Make, Bash, cache-selected BATS with bats-support and bats-assert, Git, Updatecli, existing CLI tools and built-base runtime BATS.

**Spec:** [Approved source suite design, Phase 1 and shared delivery requirements](../specs/2026-12-26-source-suite-rationalization-design.md). Read it and `AGENTS.md` before execution.

## Global Constraints

- Target a warm median of **60 seconds or less** on the owner's normal development machine across all phases. No CI timeout or count quota.
- Measure before editing tests. Keep runs serial, offline and guarded; never install dependencies, invoke live discovery or perform image work from source checks.
- Preserve installation, upgrades, backups, image variants, publication protections and developer entry points. Keep Actions tag policy, target-count corrections and remote staging separate.
- Use existing tools only. No repository-authored Python, permanent profiling infrastructure, sleeps, new framework or source-text substitutes for behavior.
- Keep integration matrices, fixture performance changes beyond orphan cleanup, parallelism and gate design out of Phase 1.
- Use disposable checkouts for deliberate faults. Restore each fault and confirm green before the next. Commit only intended paths using Conventional Commits with normal hooks.

## Review Focus

1. A manifest routed to the wrong tool must fail the argument comparison even if the CLI exits zero (Task 2).
2. An upgrade attempting a forbidden Git operation must fail even if Make ignores its status (Task 2).
3. An omitted live suite must fail inventory validation even when all selected suites pass (Task 3).
4. A retired filename mixed with a valid selection must stop before cache checks or BATS invocation (Task 3).
5. A runnable `gh` at the wrong package version must fail the built-base pin check (Task 4).

---

## File map

| Responsibility | Paths |
| --- | --- |
| Measurement evidence | Temporary logs outside checkout; no tracked benchmark or report generator |
| Upgrade and recipe checks | `tests/test-opencode-support.bats`, `tests/test-bats-support.bats` |
| Native command fixtures | `tests/test_helper/github-latest-updatecli.bash`, `tests/test_helper/aggregate-updatecli.bash` |
| Suite retirement and selection | `tests/test-file-support.bats`, `tests/test-gh-support.bats`, `tests/run-source-tests.sh`; verify with `tests/test-source-runner-support.bats` and `tests/test_helper/source-runner.bash` |
| Installed package identity | `tests/runtime/test-base-runtime.bats`, executed by unchanged `tests/run-image-tests.sh` |
| Contributor guidance and source maps | `CONTRIBUTING.md`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md` |

### Task 1: Capture the untouched baseline

**Files:** Read `Makefile`, `tests/run-source-tests.sh`, `tests/test-*-support.bats`; temporary diagnostics only.

**Interfaces:** Consumes the clean starting revision. Produces `$evidence/before/` and the measurement procedure reused in Task 5. Keep the absolute `$evidence` path for the session.

- [ ] **1. Record the environment.** From the checkout root, create `evidence=$(mktemp -d /tmp/opencode/source-phase1.XXXXXX)` and `mkdir "$evidence/before"`. Record `git rev-parse HEAD`, `git status --short`, `uname -a`, `/etc/os-release`, `nproc`, available cgroup CPU limits, filesystem, container/host, target-machine status, cache locations, relevant Make/asdf/Go overrides and concurrent load. Omit credentials.
- [ ] **2. Verify offline prerequisites and versions.** Run `cache=$(bash scripts/bats-tools.sh check)` and `parser=$(bash scripts/ci/workflow-parser.sh check)`; both must succeed. Record cache pin tuple, `"$cache/bats/bin/bats" --version`, `"$parser" --version`, `bash --version`, `make --version`, `git --version`, `updatecli version --disable-version-check`, `jq --version`, `go version`, `pre-commit --version`. Stop on missing prerequisites; report the blocker.
- [ ] **3. Reconcile inventory.** Run `printf '%s\n' tests/test-*-support.bats` and `"$cache/bats/bin/bats" --count tests/test-*-support.bats`. Expect 12 suites and 211 cases at the design revision. Explain drift before proceeding. `--count` is for enumeration only.
- [ ] **4. Measure wall time.** Set `out="$evidence/before"`. Run in Bash, preserving the same redirection and cache state for both series:

```bash
(
  set -e
  export LC_NUMERIC=C
  TIMEFORMAT='%R'
  make test_source >"$out/warmup.log" 2>&1
  for i in 1 2 3; do
    { time make test_source >"$out/$i.log" 2>&1; } 2>"$out/$i.seconds"
  done
  sort -n "$out"/*.seconds
)
```

Expect exit 0 and three elapsed seconds; the middle sorted value is the median. Verify TAP counts, failures and skips against the inventory. Preserve failed or interrupted attempts in a separate directory, diagnose and restart the series. No test edits before a valid baseline.

- [ ] **5. Profile separately.** Use the following temporary sibling so the runner still resolves the checkout, checks the cache and traps external calls. Run in a quiet checkout after the measured series.

```bash
(
  set -e
  probe=$(mktemp tests/phase1-profile.XXXXXX)
  trap 'rm -f -- "$probe"' EXIT
  sed '/^"\$environment\/bats\/bin\/bats" /s/ / --timing /' tests/run-source-tests.sh >"$probe"
  diff -u tests/run-source-tests.sh "$probe" || test "$?" -eq 1
  bash "$probe" >"$out/timing.tap" 2>"$out/timing.err"
)
```

Expect exactly one changed invocation and timed TAP cases matching the normal run. Group by suite in runner order using per-file `--count` totals and verify names at boundaries. Rank by elapsed milliseconds. Where attribution is unclear, time `bash tests/run-bats.sh tests/test-<name>-support.bats` for the specific suite; record that focused times include startup.

- [ ] **6. Record the cost drivers.** For the slowest cases, count loop iterations, fixture creation, copies, subprocesses and waits from the helpers. Separate measured time from suspected causes. Record suite sums, overhead and top cases in `$out`; verify `git status --short` is unchanged. No commit for temporary evidence.

### Task 2: Remove the retired updater and redundant contract checks

**Files:** Modify the two upgrade fixture helpers, OpenCode and BATS suites, and both wiki pages in the file map. Read `Dockerfile`, `scripts/bats-tools.sh`, `tests/runtime/test-base-runtime.bats` and `Makefile`.

**Interfaces:** Consumes Task 1's baseline. Preserve `setup_github_latest_make TOOL`, `stub_github_latest_updatecli`, `setup_aggregate_upgrade BACKUPS`, `assert_aggregate_upgrade_result [FAILED_TOOL]` and `install_upgrade_guards CHECKOUT`; remove only the obsolete fallback signal.

- [ ] **1. Prove routing coverage before deletion.** Define `probe_route` below in Bash at the checkout root and run `probe_route before route` as a standalone command. Require exit 0, with the single named test passing, failing at the argument `cmp` for `bats`, then passing again. Inspect the TAP logs in `$evidence`. Stop on any unexpected result.
- [ ] **2. Prove side-effect protection.** Run `probe_route before git` separately. Require the same pass/fail/pass sequence, this time failing at the forbidden-log assertion despite a successful recipe. Check the equivalent recorded invocations for `gh`, Node.js and both OpenCode lanes against the original sources.

**Temporary procedure for Steps 1, 2 and 7 only.** Each invocation copies the current working files, including uncommitted cleanup, into a fresh disposable checkout. Replace only the final BATS invocation in a sibling runner, retaining the cache check, helper paths, Make isolation and denial trap. The exact filter selects the stubbed direct-routing case. Inject only into its private `bats` Makefile after verifying both stubs. Neither checkout's Makefile changes: Updatecli's internal HTTP client can bypass the shell command guards.

```bash
probe_route() (
  set -euo pipefail
  local stage=$1 fault=$2 tmp suite runner name log rc state
  tmp=$(mktemp -d /tmp/opencode/route.XXXXXX)
  trap 'rm -rf -- "$tmp"' EXIT
  cp -a Makefile Dockerfile{,.OpenCode,.OpenCode2} scripts tests "$tmp/"
  cd "$tmp"
  suite=tests/test-opencode-support.bats
  runner=tests/route-probe.sh
  name='GitHub and PyPI Make targets use exact direct CLI arguments'
  test "$(tail -n 1 tests/run-source-tests.sh)" = '"$environment/bats/bin/bats" "${files[@]}"'
  sed '$d' tests/run-source-tests.sh >"$runner"
  printf '"$environment/bats/bin/bats" --formatter tap --filter "^%s$" "${files[@]}"\n' "$name" >>"$runner"
  cp "$suite" original.bats
  cat >inject <<'INJECT'
        if [[ $tool == bats ]]; then
            test "$(command -v updatecli)" = "$GITHUB_LATEST_REPO/bin/updatecli"
            test "$(command -v git)" = "$GITHUB_LATEST_REPO/bin/git"
            case "$ROUTE_FAULT" in
                route) sed -i '/^upgrade-bats:$/,/^$/s|updatecli.d/bats.yaml|updatecli.d/gh.yaml|' "$GITHUB_LATEST_REPO/Makefile" ;;
                git) sed -i '/^upgrade-bats:$/s/$/\n\t@git status || :/' "$GITHUB_LATEST_REPO/Makefile" ;;
            esac
        fi
INJECT
  for state in clean fault restored; do
    if [[ $state == fault ]]; then
      sed "/^@test \"$name\" {$/,/^}$/ {
        /^        install_upgrade_guards /r inject
      }" original.bats >"$suite"
    else
      cp original.bats "$suite"
    fi
    log="$evidence/$stage-$fault-$state.tap"
    rc=0
    ROUTE_FAULT="$fault" bash "$runner" --bats "$suite" >"$log" 2>&1 || rc=$?
    cat "$log"
    grep -Fxq '1..1' "$log"
    grep -Fq '# direct route: bats' "$log"
    if [[ $state == fault ]]; then
      test "$rc" -eq 1
      grep -Fxq "not ok 1 $name" "$log"
      case "$fault" in
        route) grep -Fq 'cmp "$BATS_TEST_TMPDIR/expected-arguments" "$GITHUB_LATEST_ARGS"' "$log" ;;
        git) grep -Fq 'test ! -s "$UPGRADE_FORBIDDEN_LOG"' "$log" ;;
      esac
    else
      test "$rc" -eq 0
      grep -Fxq "ok 1 $name" "$log"
    fi
  done
)
```

Each BATS invocation creates fresh fixtures. The restored run uses the original suite and a fresh copy of the unchanged recipe. Do not run the complete suite in the probe checkout. Do not commit the probe or expose filtering in the production runner.

- [ ] **3. Remove the synthetic fallback.** In `github-latest-updatecli.bash`, delete `GITHUB_LATEST_FALLBACK`, creation of the unused `scripts` directory and the `update-versions.sh` heredoc. Retain the recording CLI. In `aggregate-updatecli.bash`, add `chmod +x "$GITHUB_LATEST_REPO/bin/updatecli" || return` immediately after the aggregate recorder heredoc, before the snapshot. It currently inherits its executable bit from the individual stub. Then remove the redundant `stub_github_latest_updatecli` call and fallback assertion. Keep exact calls, tree comparison and overlap detection.
- [ ] **4. Remove only fallback-specific expectations in the OpenCode suite.** Drop all `GITHUB_LATEST_FALLBACK` assertions and only the `scripts/update-versions.sh` alternative in the aggregate dry-run exclusion. Rename both missing-executable cases to describe native failure without edits. Keep restricted PATH, CLI diagnostic, nonzero status, tree snapshots, error 29, forbidden logs and Docker builder fallback. Defer repeated missing-CLI scenarios to Phase 2.
- [ ] **5. Retire redundant checks.** Delete the `make upgrade-{bats,nodejs,opencode} target is available` cases, the dry-run `individual Make upgrade targets route to the intended OpenCode lane`, both README cases in these suites and `Updatecli runtime check preserves installed asdf data and normal defaults`. Keep the actual runtime test.
- [ ] **6. Review recipe assertions by observable failure.** Remove the three standalone BATS Dockerfile greps when cache pin parsing, installed verification and the default `bats --version` smoke check cover their purpose. Remove yq and Updatecli plugin/install/default spelling checks covered by runtime default, version and query checks. Retain any unique checked-in pin restrictions, including yq v4, until equivalent validation is identified. Record the receiving test or reason to retain each. For Runner.Server, distinguish build-time release rejection, architecture, prerequisites and child ancestry from runtime readiness. Retain unique protections; remove only proven duplicates or obsolete syntax checks. Leave unresolved requirements intact and report them.
- [ ] **7. Verify cleanup.** `rg 'GITHUB_LATEST_FALLBACK|update-versions\.sh' tests` should have no matches. Run `probe_route after route` and `probe_route after git` separately against the cleaned working files. Require the same single-case failures and restored passes as Steps 1–2. Only after both disposable checkouts are gone and `git diff --exit-code HEAD -- Makefile tests/run-source-tests.sh` confirms unchanged production recipes and runner, run `bash tests/run-bats.sh tests/test-bats-support.bats tests/test-opencode-support.bats` from the original checkout. Expect all cases green.
- [ ] **8. Update helper descriptions in both wiki source maps** to describe current recording fixtures. Follow `repo-wiki-superpowers` for edited dates, links and evidence limits. Run `git diff --check` and commit only this task's files as `test(source): retire legacy updater and redundant contract checks`.

### Task 3: Retire the file suite and narrow gh coverage

**Files:** Delete `tests/test-file-support.bats`; modify `tests/test-gh-support.bats`, `tests/run-source-tests.sh`, `docs/wiki/testing.md`, `docs/wiki/repo-map.md` and `CONTRIBUTING.md`. Exercise `tests/test-source-runner-support.bats` unchanged.

**Interfaces:** Consumes the real routing checks from Task 2. Produces a guarded inventory with `file` removed and the existing `Dockerfile installs pinned gh version` case still active.

- [ ] **1. Confirm replacement coverage.** Identify the runtime `file --version`, text and ELF cases and Make `gh --version` smoke check. The latter proves availability only. Remove the `gh` availability dry run, keyring URL and README cases; preserve its existing apt pin assertion.
- [ ] **2. Exercise the inventory mismatch.** Delete the README-only `file` suite with its runner entry still present. Run `bash tests/run-bats.sh tests/test-source-runner-support.bats`. Expect `default source run selects exactly the source suite inventory` to fail on the stale path.
- [ ] **3. Remove the file entry from `files` in `tests/run-source-tests.sh`.** Run `bash tests/run-bats.sh tests/test-source-runner-support.bats tests/test-bats-support.bats tests/test-gh-support.bats`. Expect success including order, invalid selection and guard tests. Preserve the independent disk glob and existing generic invalid-selection assertions.
- [ ] **4. Prove omissions are detected.** In a disposable copy remove only the live `test-devcontainer-support.bats` runner entry. Run the focused source-runner suite; expect the default inventory case to fail. Restore and rerun green.
- [ ] **5. Check retired selections without retaining historical names in tests.** In a disposable copy substitute `test-file-support.bats` for `unknown.bats` throughout the existing `invalid source selections stop before child tools run` test. Run the focused source-runner suite; expect `assert_failure 2`, the unknown-suite diagnostic and empty event and BATS argument logs for single and mixed selections. Discard this temporary edit.
- [ ] **6. Document the boundary.** Remove the `file` suite from both wiki maps, narrow the `gh` description, and replace “twelve” with a reference to the explicit runner inventory. In the contributor guide explain source routing versus runtime file detection. Verify `git diff --check`; commit as `test(source): retire file documentation checks and narrow gh coverage`.

### Task 4: Verify gh package identity before retiring its suite

**Files:** Modify `tests/runtime/test-base-runtime.bats`; conditionally delete `tests/test-gh-support.bats` and update `tests/run-source-tests.sh`, `CONTRIBUTING.md` and both wiki pages.

**Interfaces:** Consumes Task 3's narrow source check. Produces either verified built-base package coverage with no standalone `gh` suite, or the unchanged Task 3 state.

- [ ] **1. Establish runtime access.** Use a capable host with a matching built base, outside source testing. If unavailable, defer this entire task, leave the source assertion in place and report the exact blocker. Continue to Task 5.
- [ ] **2. Add this case alongside the existing installed-tool checks in a disposable checkout:**

```bash
@test "installed gh package matches the checkout pin" {
    local expected
    expected=$(sed -n 's/^ARG GH_VERSION=//p' "$REPO_ROOT/Dockerfile")
    [[ -n $expected ]]
    run dpkg-query -W -f='${Status} ${Version}' gh
    assert_success
    assert_output "install ok installed $expected"
}
```

- [ ] **3. Show red against a wrong pin.** With the image fixed, change only the disposable mounted checkout's `GH_VERSION` to `0.0.0`. Set `image` to the verified local base image ID and run from that checkout:

```bash
docker run --rm --pull=never --network=none \
  -e ASDF_BATS_VERSION="$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)" \
  -v "$PWD:/repo:ro" -w /repo/tests "$image" \
  bats --filter 'installed gh package' /repo/tests/runtime/test-base-runtime.bats
```

Expect the named case to fail on the package version while `gh --version` still succeeds. Do not rebuild from the altered pin. Restore the pin and repeat; expect one pass.

- [ ] **4. Verify the whole runtime suite** with the same Docker invocation replacing the final `bats ...` command with `bash /repo/tests/run-image-tests.sh`. Expect all cases green. If unverified, keep Task 3 intact and report why.
- [ ] **5. Apply the verified case and retire the `gh` source suite and runner entry together.** Repeat Task 3's retired-selection probe for `test-gh-support.bats`. Run `bash tests/run-bats.sh tests/test-source-runner-support.bats tests/test-opencode-support.bats`; expect green including native `gh` routing. Keep both Make smoke checks.
- [ ] **6. Update contributor and wiki coverage descriptions and remove obsolete source-map entries.** Run `git diff --check`; commit as `test(runtime): verify installed gh against the checkout pin`.

### Task 5: Verify, remeasure and stop for review

**Files:** Read all changed paths; write `$evidence/after/` and the Phase 1 review report outside tracked source.

**Interfaces:** Consumes the Task 1 series and the last verified inventory. Produces the comparison required for the next approval checkpoint.

- [ ] **1. Check scope and guards.** Review `git diff --stat <starting-revision> HEAD` using the recorded hash. Check for dangling fixture references and stale suite paths in active documentation. Run `pre-commit run --all-files` with provisioned offline hooks and `SKIP` unset. Expect source and applicable lint checks green. Record any unrelated failures separately.
- [ ] **2. Repeat Task 1** with `mkdir "$evidence/after"` and `out="$evidence/after"`; use the same machine, tools, warm-up, output handling, profile and measurement conditions. Expect 10 suites if `gh` retirement was verified, otherwise 11. Reconcile actual case deltas against deletions, separately recording any runtime addition.
- [ ] **3. Report** both revisions, environment, all samples, ranges, medians, seconds saved and `100 × (before − after) / before`, suite and case counts, slowest remaining cases, helper costs and evidence limits. List each removal group and rationale, receiving assertions and when they run, guarded faults and recovery, verification outcomes, doc changes, blockers and remaining uncertainties. Identify provisional measurements explicitly.
- [ ] **4. Stop for review.** Confirm `git status --short` has no execution artifacts. Present the report and recommendation. Await approval before planning Phase 2.
