# RM-017 Seedless Base Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the Python test seed while preserving offline image verification and checkout setup on both bases and CI hosts.

**Architecture:** Share installed-tool verification between explicit setup and a cache-independent image check. Run the same Bash prerequisite command at startup and in runtime BATS. Prove the replacements before deleting their predecessors.

**Tech Stack:** Bash, BATS, Git, asdf, Make, Docker Buildx, existing CLI tools.

**Spec:** [Approved RM-017 design](../specs/2026-12-23-rm-017-seedless-base-design.md) (`32f5b0d`). Read both documents.

## Global Constraints

- Follow `AGENTS.md`. No new Python, inline Python, Python fixtures or new Go. Keep downstream tooling, Ruff hooks, separate workflow parser, CI policy and Make entry points. Defer the final inventory.
- Require Bash 4+, Git, jq, GNU Make, GNU sed, GNU coreutils, Python 3.10+, venv, ensurepip and exact `pre-commit 4.7.0`. Read all three BATS pins from `Dockerfile`.
- Keep routine checks offline. Only explicit BATS setup may fetch missing pins. Preserve checkout isolation, diagnostics and cache safety. Extend existing suites; any new source suite must join `tests/run-source-tests.sh` and `tests/test-source-runner-support.bats` together.
- Preserve the owner's RM-013 changes unstaged. Never reset or include them in RM-017. Scope commits by path.
- Before edits, inspect `rg -n -A 150 '^## Source map' docs/wiki` for each task's paths. Use both wiki skills, including their live audit references. Date edited wiki pages on the edit date.

## Review Focus

1. A valid cache or unusable cache path must never influence image verification (Task 1).
2. Missing asdf with two good installed libraries should fetch core only (Task 1).
3. A version-correct but nonfunctional core must fail even with working BATS on PATH (Task 1).
4. Python 3.9, malformed output and failing module probes must stop startup; 3.10 must pass (Task 2).
5. Neither a healthy alternate library tree nor a healthy asdf installation may mask damage to the loaded helpers or selected runner (Task 3).

---

## Before execution (only after plan approval)

- [ ] In the original checkout record `original=$(pwd -P)` and `start=$(git rev-parse HEAD)` and save `git diff --binary -- docs/wiki/roadmap.md` outside the repo. Set `plan=docs/superpowers/plans/2026-12-23-rm-017-seedless-base.md`. Preserve the approved untracked file with `git add -- "$plan"` then `git commit -m "docs: plan RM-017 seedless base verification" -- "$plan"`. Verify `git show --name-only --format= HEAD` lists only the plan and the roadmap diff is unchanged and unstaged.
- [ ] Use `using-git-worktrees` to branch from that plan commit. In the implementation worktree verify `git cat-file -e "HEAD:$plan"` and `cmp "$original/$plan" "$plan"` against the original checkout's absolute path `$original`. Stop on mismatch. Carry `$start` and the saved diff forward. Do not link the plan from the roadmap before verifying it is tracked on the target branch.

## File and evidence map

| Task | Responsibility |
| --- | --- |
| 1 | `scripts/bats-tools.sh` and its isolated toolchain fixtures: discovery, verification and reuse |
| 2 | `scripts/image-prerequisites.sh`, post-start and startup fixtures: early failure and recovery |
| 3 | Image runner, runtime BATS and image recipe: prove installed behavior, then remove seed inputs and update guidance |
| 4 | Clean-snapshot validation, review, integration, evidence and wiki audit |

Use disposable caches outside the checkout. Before focused runs, run `make setup_tests` and separately `bash scripts/ci/workflow-parser.sh setup` where needed. Record the baseline SHA, `docker version`, `docker system df` and available space; RM-016 encountered export limits. Do not prune shared images or caches.

### Task 1: Verify installations directly and reuse them per tool

**Files:** Modify `scripts/bats-tools.sh`, `tests/test_helper/bats-tools.bash`, `tests/test-bats-support.bats`.

**Interfaces:** Consume `read_pins FILE`, `verify_tool NAME DIRECTORY PIN`, `prepare_probe`, `stage_tool INDEX`. Add `installed_path INDEX` (one absolute directory on stdout or nonzero) and `verified_install INDEX` (same output only after verification). `bash scripts/bats-tools.sh check-installed` returns 0 silently or fails with tool and pin on stderr. `setup` and `check` still print one cache path.

- [ ] **Build an independent installation fixture.** In `bats_tools_fixture`, put real library clones under `$fixture/share/{bats-support,bats-assert}`. Set `DEVCONTAINER_BATS_INSTALL_SHARE` there via `bats_tools`; never inherit the outer BATS library path for discovery. Fake `asdf` accepts exactly `where bats "$bats_pin"` and prints the spaced `$fixture/installed bats` path. Use `$fixture/pins` as the original pin text for logical-declaration tests. For cold scenarios remove the fixture asdf and point the share at an absent directory. Keep local tagged origins, fetch recorder and `DENY_CLONE`.
- [ ] **Add the read-only test and extend the incomplete-tools table.** Keep the old seed-mismatch case and fixture in the starting snapshot as a runnable baseline until replacement failures are proven. In each table row first prime a good cache, then damage only the install. Cover wrong version, missing `bats-exec-test` with a working decoy on PATH, missing support, stale assert HEAD and modified tracked loader. Set `tool` and `pin` to the damaged component. Use these assertions:

  ```bash
  @test "installed verification needs neither cache nor lock" {
      bats_tools_fixture
      rm -- "$fixture/bin/flock"
      run bats_tools check-installed DEVCONTAINER_BATS_CACHE=/ DENY_CLONE=all
      assert_success
      assert_output ''
      [[ ! -e $cache && ! -s $trace ]]
  }
  # In the table, snapshot the damaged install and valid cache before the call.
  run bats_tools check-installed DENY_CLONE=all
  assert_failure
  assert_output --partial "$tool"
  assert_output --partial "$pin"
  [[ ! -s $trace && $(fixture_snapshot "$cache" "$fixture/share" "$runtime") == "$before" ]]
  ```

- [ ] **Test partial discovery.** In `@test "missing asdf fetches only core"` run `bats_tools_fixture`, remove `"$fixture/bin/asdf"`, then `run --separate-stderr bats_tools setup; assert_success; [[ $(cat "$trace") == bats-core ]]`. Run `run run_nested_bats "$output"; assert_success`. Keep the existing no-fetch test with all three installs.
- [ ] **Red:** `bash tests/run-bats.sh tests/test-bats-support.bats` must expose unsupported `check-installed` and unwanted fetches without seed metadata. Distinguish fixture errors from those failures.
- [ ] **Implement discovery.** Resolve core via `asdf where bats "${pins[0]}"`, helpers via `${DEVCONTAINER_BATS_INSTALL_SHARE:-/usr/local/share}/$tool`. The override is for isolated fixtures; Task 3 clears it at the image entry point before BATS starts. Reject failed/empty lookups before accessing files. Reuse existing Git isolation, safe trees, version and execution probes. Dispatch `check-installed` after pin parsing but before cache validation, `flock` requirements or locks. Initialize cleanup variables and use scratch space only; guard the cache-specific `prepare_probe` comparison when no cache is in use.
- [ ] **Implement reuse.** Replace `image_pins` and seed alias reads in `stage_tool` with `verified_install` after the valid cache candidate and before tagged fetch. Treat unavailable installs as misses only in setup. Preserve staged validation, locks, warm early return and cache-only `check`.
- [ ] **Green:** For each damaged case use a distinct empty setup cache and require exactly the affected fetch and successful nested execution. Restore each install, clear the trace and require `run bats_tools check-installed DENY_CLONE=all; assert_success`. Run the focused command above. Verify replacement cases before retiring the old seed-mismatch case and remaining seed wiring. Rerun the suite; require all cases passing, including index, Git isolation, unsafe links and concurrency.
- [ ] **Commit:** `git add -- scripts/bats-tools.sh tests/test_helper/bats-tools.bash tests/test-bats-support.bats` then `git commit -m "refactor: verify and reuse installed BATS tools directly"`.

### Task 2: Preserve the real startup gate

**Files:** Create `scripts/image-prerequisites.sh`; modify `.devcontainer/post-start.sh`, `tests/test-container-startup-support.bats`.

**Interfaces:** `bash scripts/image-prerequisites.sh` takes no arguments, exits 0 on success, 1 with a tool-specific diagnostic on incompatibility. `run_stage` retains child status. No setup, cache or Git writes in this command.

- [ ] **Prepare red without the new file.** Keep `install_fixture_files`, the old `python3` stage recorder and `assert_stages` unchanged. The recorder logs the legacy helper invocation and exits 0. Add only the `pre-commit --version` override below, before logging installation; delegate installation to real pre-commit. Keep restricted PATH, local hook, spaced checkout and `env -i`.
- [ ] **Add the recovery scenario.** Make the fixture pre-commit wrapper return the supplied `BAD_VERSION` only for `--version`; otherwise delegate. Run both attempts in the same repository:

  ```bash
  @test "incompatible pre-commit blocks setup until restored" {
      run startup "$repo" BAD_VERSION='pre-commit 4.7.1'
      assert_stage_failure 1 'image prerequisites; rebuild with the updated published base'
      assert_output --partial 'pre-commit 4.7.0 required'
      assert_stages "$repo" 1
      [[ ! -e $repo/.git/hooks/pre-commit ]]
      rm -- "$fixture/stages"
      run startup "$repo"
      assert_success
      assert_stages "$repo" 4
      [[ -x $repo/.git/hooks/pre-commit ]]
  }
  ```

- [ ] **Red:** Run `bash tests/run-bats.sh tests/test-container-startup-support.bats`. Before the first `assert_stage_failure`, temporarily print `tr '\0' '\n' < "$fixture/stages"` to the test log. Require failure because startup returned **0** despite `BAD_VERSION`, with legacy Python, Make, parser and hook installation recorded. Remove the trace print. Missing files, command errors or fixture setup failures do not count. This proves the old recorder bypasses the new probe, not that the real Python helper accepted bad versions.
- [ ] **Switch the fixture after red.** In `install_fixture_files` write a Bash launcher at `scripts/image-prerequisites.sh` that logs `prerequisites` with zero arguments, honors `FAIL_COMMAND=prerequisites`/41 and otherwise executes the real script copied beside it as `real-prerequisites.sh`. Add that unconditional copy only once the script exists in the implementation step. Update `assert_stages` and the failure injection. Expose real GNU tools and jq, replace the old Python recorder with a Bash CLI double, and delegate `make --version` and normal `pre-commit --version` before logging or injecting setup/install failures. Keep the real hook installation.
- [ ] **Test boundaries.** In `@test "Python and jq prerequisites fail before setup"` use Bash shims for `python3 --version` (`Python 3.9.24`, `Python unknown`), failed `-m venv --help` and `-m ensurepip --version`, then hide fixture jq. For each isolated fault assert `assert_stage_failure 1 'image prerequisites; rebuild with the updated published base'`, `assert_stages "$repo" 1` and `assert_output --partial "$diagnostic"` for `Python 3.10+ required`, `Python venv and ensurepip are required` or `jq required in the development container`. Reset log and fault between attempts. With `Python 3.10.0` require `assert_success` and `assert_stages "$repo" 4`.
- [ ] **Implement the command and call it through the existing prerequisite stage.** Check command availability, Bash major, GNU version banners, numeric Python major/minor, both module probes and exact pre-commit output. Fail closed on unsuccessful probes. Preserve the old tool messages and rebuild hint. Keep Git-variable cleanup, checkout check, Make, parser and hooks in order.
- [ ] **Green:** Rerun the startup suite; require recovery, stage status propagation, repeated hooks, conflicts, foreign Git state and nested checkout scenarios to pass. In a disposable copy bypass just the version comparison; require recovery's first assertion to fail, restore and require success before retiring runtime overlap.
- [ ] **Commit:** `git add -- scripts/image-prerequisites.sh .devcontainer/post-start.sh tests/test-container-startup-support.bats` then `git commit -m "refactor: check image prerequisites with Bash before startup"`.

### Task 3: Exercise the real image and retire the seed

**Files:** Modify `tests/run-image-tests.sh`, `tests/runtime/test-base-runtime.bats`, `Dockerfile`, `scripts/ci/workflow-parser.sh` (comment only), `CONTRIBUTING.md`, `docs/wiki/{architecture,configuration,operations,repo-map,testing}.md`. Delete `tests/test_helper/test_environment.py`, `tests/requirements.txt`.

**Interfaces:** Consume Tasks 1–2's commands through existing `bash /repo/tests/run-image-tests.sh`. Use the runner's `BATS_ROOT` and `/usr/local/share` libraries, never a checkout cache.

- [ ] **Trace callers before deletion.** Run `git grep -nE 'test_environment\.py|tests/requirements\.txt|devcontainer-test-setup|DEVCONTAINER_BATS_IMAGE_ROOT|image-seeded' -- ':!docs/superpowers'`. Reconcile every live match, including tests and comments, against the design's failure table.
- [ ] **Add the replacement runtime cases beside the originals.** Use BATS assertions after every `run`; `python3 -m venv` must create a clean temporary environment.

  ```bash
  @test "installed BATS and helper trees match the checkout pins" {
      run bash "$REPO_ROOT/scripts/bats-tools.sh" check-installed
      assert_success
  }
  @test "the selected runner reports the checkout pin" {
      expected="$(sed -n 's/^ARG BATS_VERSION=//p' "$REPO_ROOT/Dockerfile")"
      run "$BATS_ROOT/bin/bats" --version
      assert_success
      assert_output "Bats $expected"
  }
  @test "downstream Python and development commands work offline" {
      run bash "$REPO_ROOT/scripts/image-prerequisites.sh"
      assert_success
      git --version
      jq --version
      python3 -m pip --version
      python3 -m venv "$BATS_TEST_TMPDIR/venv"
      "$BATS_TEST_TMPDIR/venv/bin/python" -m pip --version
      pipx --version
      cz version
  }
  ```

- [ ] **Prove helper isolation before removing overlap.** In a disposable native seeded container with the extended suite, copy both healthy libraries including `.git` to `/tmp/healthy`. Append a harmless tracked comment to `/usr/local/share/bats-support/load.bash` so loading still works. Run `DEVCONTAINER_BATS_INSTALL_SHARE=/tmp/healthy DEVCONTAINER_BATS_LIB_PATH=/tmp/healthy bash /repo/tests/run-image-tests.sh`. Before the fix the new installed-tree case incorrectly passes; inspect that case independently of old seed checks. In `tests/run-image-tests.sh` unset `DEVCONTAINER_BATS_INSTALL_SHARE` before launching BATS and retain the forced `DEVCONTAINER_BATS_LIB_PATH=/usr/local/share`. Repeat unchanged: require failure in the installed-tree case naming `bats-support` and its expected pin. Restore the real file from the healthy copy, keep the overrides and require success.
- [ ] **Prove runner isolation separately.** In a fresh disposable container copy the pinned core runtime and put its `bin` first on PATH. Change only the copy's `--version` response to `Bats 0.0.0`; execute tests from that copy so `BATS_ROOT` identifies it. Leave `asdf where` and helper trees intact. Run `bash /repo/tests/run-image-tests.sh` offline and retain TAP showing the installed-tree case **passes** and the selected-runner case **fails** with actual `Bats 0.0.0`. Restore PATH and require both to pass. Confirm Task 1 and 2 negative/recovery evidence before deleting overlap.
- [ ] **Remove obsolete products.** Delete the two old runtime prerequisite/seed tests and `prerequisites_without_seed_alias`, not the unrelated runtime cases. Remove the Dockerfile block from `# Seed the shared test cache` through the Python setup invocation and both seed inputs. Fix the parser comment only. Repeat the caller search; require no live dependency. Leave historical design and plan records intact.
- [ ] **Run the verification matrix below** on a clean candidate snapshot (stage the Task 3 code and deletions by path, then export with `git checkout-index --all --prefix="$snapshot/"` into a fresh absolute directory). Apply the same essential checks and baseline rule as Task 4 before proceeding.
- [ ] **Refresh guides and mapped pages** with direct verification, offline reuse, explicit recovery and separate parser setup. Replace deleted Source map entries with actual paths. Check `git diff --cached --check` after staging and `shellcheck -x` on changed shell/BATS files. Commit only the listed changes with `refactor: remove the Python image test seed`.

### Task 4: Verify integration and record evidence

**Files:** `docs/wiki/roadmap.md`, other `docs/wiki/` pages only for verified audit findings. Verification uses temporary files outside the repository.

**Interfaces:** Input is a clean candidate or integrated SHA and the verification matrix below. Output is the roadmap decision with exact evidence, remaining gaps and next eligible ID.

- [ ] **Review and integrate.** Run the chosen workflow's whole-branch review, resolve findings and rerun affected checks. Recheck `git ls-remote --symref origin HEAD`, `git status -sb` and the roadmap prerequisite. Use `finishing-a-development-branch` for the agreed integration. Keep roadmap edits out of the integration diff until the evidence step. If not integrated, skip integrated verification, keep `planned` and report the gap.
- [ ] **Verify the integrated tree.** Record `git rev-parse HEAD` on the confirmed default branch and `git diff --name-status "$start" HEAD`. Export `git archive HEAD | tar -x -C "$snapshot"` into a new empty directory. Repeat the matrix from that snapshot, with separate disposable Git checkouts for hook exercises. Preserve exit statuses and TAP totals.
- [ ] **Record the outcome.** On the default branch verify `git cat-file -e "HEAD:$plan"` before linking the spec and plan in Basis and Source map. Record the integrated SHA, files, commands, identities, pass counts and every failure. Apply the delivery rule below; otherwise retain `planned` with gaps. Distinguish local source, native image, hosted CI and publication. Stage only RM-017 roadmap changes (`git add -p`, edit mixed hunks); inspect the staged diff and commit the index, never the whole roadmap by path. Verify the owner's RM-013 changes remain unstaged against the saved patch, allowing for shifted context.
- [ ] **Refresh summary and audit.** Recheck all BATS-first prerequisites and closures. Report the next eligible ID and reason with a copyable `Roadmap ID = RM-…` only if eligible. Run the full public checklist plus personal roadmap checks across all pages (including history and dirty drift). Report findings by page and line before fixes, fix verified drift, recheck links, maps, dates, evidence and all affected checks. Commit scoped documentation as `docs: record RM-017 verification evidence`. Stop before any next project.

#### Verification matrix (Tasks 3 and 4)

**Delivery rule:** Require all RM-017-specific checks: Tasks 1–3 failure/recovery proofs, the entire new native runtime suite offline before setup, fresh and warm setup/reuse, startup isolation and recovery on both bases, and passing focused runs after each setup on both bases and the CI-like host. Require successful cold provisioning and warm reuse on the CI-like host and **complete, unfiltered, successful offline `make test_source` there after both setups**. Run the full suite on both bases too. Only the independently matched asdf failure below may be nonblocking there. Any missing evidence, new failure or unexplained difference blocks delivery. Task 4 needs integrated-commit results; repeat mutation proofs in disposable copies against that SHA, using the seedless suite for the post-fix checks.

- [ ] **Native image first.** From `$snapshot`, choose a unique local `$tag` and native `$platform` (`linux/arm64` or `linux/amd64`). Build and record image ID and architecture. Use a fresh container and empty external cache; confirm no seed or cache before or after the suite.

  ```bash
  docker buildx build --platform "$platform" --load -t "$tag" .
  docker image inspect "$tag" --format '{{.Id}} {{.Architecture}}'
  docker run --rm --pull=never --network none \
    -e ASDF_BATS_VERSION="$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)" \
    -e DEVCONTAINER_BATS_CACHE=/tmp/rm017-empty \
    -v "$snapshot:/repo:ro" -w /repo/tests "$tag" bash -ec '
      test ! -e /usr/local/share/devcontainer-test-setup
      test ! -e "$DEVCONTAINER_BATS_CACHE"
      bash /repo/tests/run-image-tests.sh
      test ! -e "$DEVCONTAINER_BATS_CACHE"'
  ```

- [ ] **Both bases.** Resolve and record the previous GHCR `latest` index and native manifest via `docker buildx imagetools inspect ghcr.io/cwimmer/devcontainer:latest`; use the verified digest, not a local tag alone. For each base prepare separate parser/hook state online if needed. With `--network none`, empty external BATS cache and a PATH Git recorder logging `fetch`/`clone` then delegating to real Git, run `make setup_tests` and `bash scripts/bats-tools.sh check`. Require no provisioning attempts. Save `find "$cache" -printf '%P %i %T@\n' | sort` before and after warm setup; require identical files, path and no fetch. Run the source pair below after each setup. Exercise real post-start in an isolated Git checkout with warmed parser/hooks; inject wrong pre-commit, verify both errors and no setup/install, restore and require successful hook installation.
- [ ] **CI-like host.** Use seedless Ubuntu 24.04 with Git, GNU utilities, Go, jq, socat, workflow-pinned Updatecli, separate pre-commit 4.7.0 venv and parser per `.github/workflows/image-build.yaml`. Without asdf or installed helpers, allow cold `make setup_tests` to fetch the three tags. Disconnect external networking, keep loopback and cache, run the source pair, repeat warm setup with the same no-fetch and identity checks, then repeat the pair.
- [ ] **Offline source pair.** Run both commands separately after each setup, preserving exit codes, complete TAP and stderr even on failure. Expect zero exits and no failed cases. Never filter the full run, skip cases, change pins or override the updater selection.

  ```bash
  bash tests/run-bats.sh tests/test-bats-support.bats \
    tests/test-container-startup-support.bats tests/test-source-runner-support.bats
  make test_source
  ```

- [ ] **Classify a failing base run only with a matched control.** RM-016 records that asdf fixtures request Updatecli `0.126.0` while the image installs `0.127.0`. On each affected image run clean `$start` and candidate (then integrated) snapshots separately at `/repo` on the **same immutable image ID**, architecture, PATH, asdf versions, Go, pre-commit, parser state and network settings. Use separate external caches with identical BATS pins. For this comparison only, provision each with its own `make setup_tests` before disconnecting (the old setup may need to fetch on the seedless base). Verify each checkout's `bash scripts/bats-tools.sh check` and focused suite offline before running unfiltered `make test_source` offline. This control cannot replace the candidate's cold offline setup proof.
- [ ] **Compare by failing test name and cause, not count.** Require matching failed cases and diagnostics attributable solely to `ASDF_UPDATECLI_VERSION=0.126.0 asdf which updatecli` failing on both sides; record that probe, installed versions, both SHAs or snapshot identities and both full results. Only then report the base runs as **failed, reproduced pre-existing Updatecli issue, nonblocking for RM-017**. An unusable control cache, incomplete run, extra failure or failed CI-like run never qualifies. Preserve all failures in the report even after successful reruns.
