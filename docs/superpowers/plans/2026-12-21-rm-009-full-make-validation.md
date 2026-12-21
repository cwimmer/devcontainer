# RM-009: Verify the Full Make Build Graph in BATS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the remaining Python full-validation tests with offline BATS coverage of the real `make test_all` graph.

**Architecture:** Run the copied Makefile and v2 verifier with the RM-008 Bash Docker recorder and a recording pre-commit stub. Compare the exact shared call prefix and each variant's ordered calls separately so parallel interleaving does not affect the result.

**Tech Stack:** BATS, Bash, jq, GNU Make, and existing CLI tools.

**Spec:** [Approved RM-009 design](../specs/2026-12-21-rm-009-full-make-validation-design.md).

## Global Constraints

- Follow [AGENTS.md](../../../AGENTS.md). Use BATS and existing Bash/jq helpers. Do not add Python code, inline scripts, or fixtures.
- Keep production Make, the v2 verifier, native CI, unrelated Python tests, and downstream Python tools intact. Leave RM-019 and all other roadmap projects out of scope.
- Run real `make test_all` and `make -j4 test_all` in a disposable checkout. Prevent real Docker, pre-commit, recursive source runs, and network access in the fixture.
- Pass `SKIP=source-tests` to top-level Make after fixture isolation, and require the pre-commit stub to observe it as absent in both modes.
- Keep the existing OpenCode coverage. Prove replacement coverage before removing either full-validation Python class or its stub. Register the new suite and cover its registration together.
- Treat wiki pages as derived; use the [roadmap](../../wiki/roadmap.md#rm-009), [testing](../../wiki/testing.md), [repo map](../../wiki/repo-map.md), [architecture](../../wiki/architecture.md), and [operations](../../wiki/operations.md) as maps to checked-in source. Use `repo-wiki-superpowers` and `personal-repo-wiki` for the audit and delivery record.

## Review Focus

- The clean environment must not accidentally pre-clear `SKIP`; prove both modes reject removal of `env -u SKIP` (Task 1).
- In both Make modes, the original recipe must fail Make with zero Docker attempts after a source failure. The failure-ignore mutation must start Docker and fail both BATS cases; restoring the recipe must make both pass again with zero Docker attempts (Task 1).
- Inherited `MAKEFLAGS` and `GNUMAKEFLAGS` must not redirect images, and `MAKEFILES` must not load an inherited file (Task 1).
- Spaces in the checkout path must survive as part of one runtime bind-mount argument (Task 1).
- A valid sibling trace can interleave with a failed variant, but cannot conceal an extra call or a later call in the failing variant (Task 1).

---

## File map

| Path | Responsibility |
| --- | --- |
| `tests/test-full-validation-support.bats` | Isolated real Make fixture, source-gate recording, full-graph assertions and failure cases. |
| `tests/test_helper/image-build.bash` | Existing fixture and comparator; share expected command builders with both suites. |
| `tests/test-opencode-support.bats` | Consume shared expectations; retain existing cases. |
| `tests/test_helper/image-docker.bash` | Existing executable, reused unchanged. |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Register the new suite, assert its selection, then retire only the two replaced classes and their imports. |
| `tests/test_helper/image-docker.py` | Delete once the replacement checks pass and no live callers remain. |
| `CONTRIBUTING.md`, affected `docs/wiki/` pages | Document the new suite and evidence boundary; reconcile affected source maps and roadmap status. |

## Before Task 1

- [ ] After plan approval, record the approved design and plan by path with Conventional Commits (`docs: describe RM-009 full Make validation`, `docs: plan RM-009 full Make validation`). Use the selected execution skill and `using-git-worktrees` at execution time. Preserve local commit `05ed42c` and any unrelated work; recheck that RM-009 is still next.
- [ ] On the unchanged execution checkout, run `bash tests/run-bats.sh tests/test-opencode-support.bats` and `make test_source`. Require zero failures. Time a second warm `make test_source` with `time make test_source`; record elapsed time and suite counts for comparison on the same host with the same cache and no concurrent test runs.

### Task 1: Add and prove the offline full-graph checks

**Files:** Create `tests/test-full-validation-support.bats`. Modify
`tests/test_helper/image-build.bash`, `tests/test-opencode-support.bats`,
`tests/run-source-tests.sh`, and `tests/test_validation_contracts.py`.
Keep both full-validation Python classes and their fixture until Task 2.

**Interfaces:** Keep `setup_image_build`, `image_call ARG...`,
`expected_make_image_calls TARGET PLATFORM`, and `assert_image_trace EXPECTED`
as Bash functions; command builders emit JSONL to stdout, and assertions return
nonzero on mismatch. Share the existing expectations through
`expected_builder_calls`, `expected_base_calls [PLATFORM]`, and
`expected_variant_calls TARGET [PLATFORM]` in `image-build.bash`; use an omitted
platform for native-only base and v1 loads and pass the explicit platform for
full targets and v2 loads. Preserve the existing `TRACE_IMAGE_ID` and
`expected_v2_verifier_calls IMAGE_REF IMAGE_ID`. The new suite's
`run_full_make MODE ARCH [NAME=VALUE ...]` resets the trace and runs real Make;
`MODE` is `serial` or `parallel`. Pass `HOST_ARCH="$ARCH"` as a Make
command-line assignment. Optional `NAME=VALUE` arguments configure stub
outcomes in the isolated process environment. Recorder events are existing
Docker argv arrays plus `["pre-commit","run","--all-files"]` and `["pre-commit-ok"]`.

- [ ] Add separate BATS cases named `full Make serial waits for source and shares the base`, `full Make parallel waits for source and shares the base`, `full Make serial blocks Docker after source failure`, and `full Make parallel blocks Docker after source failure`. Success requires `assert_success` and exactly the pre-commit invocation and completion followed by the expected graph. With the original recipe, inject `SOURCE_STATUS=23` in both modes; require the one pre-commit invocation as the entire trace (zero Docker attempts), the `Error 23` diagnostic, and a failed Make result. Pass `HOST_ARCH=x86_64` on the serial Make command line and `HOST_ARCH=aarch64` on the parallel Make command line. Check the actual recorded native loads for the base and both variants use `linux/amd64` and `linux/arm64`, respectively. The direct suite still exercises the `arm64` alias.
- [ ] Add `full Make propagates build runtime and verifier failures` as a table of parallel runs. Inject `IMAGE_FAIL=base-build`, `IMAGE_BATS_STATUS=17`, `IMAGE_FAIL=v1-build`, `IMAGE_FAIL=v2-multi-build`, `IMAGE_FAIL=v2-native-build`, and `IMAGE_FAIL=version`. Require a failed Make result and the distinctive recorder diagnostic (or `Error 17` for runtime and `verify-opencode2: version check failed` for the verifier). Check the exact expected trace up to and including the failing call: for base failures neither variant can appear; for variant failures allow the other variant's valid ordered prefix but no further calls in the failing variant. Account for every event.
- [ ] Extract the existing command builders into `image-build.bash`, with shared builder, base, and variant parts as specified above. Keep the old exact-target expectations assembled from them. In the full suite compare the common prefix exactly, including `"$IMAGE_REPO:/repo"` as one string, and then match each variant by its next exact expected array. Require both lists exhausted on success. Compare literal repository and tag arguments, including the v2 inspect reference and the inspected ID used on both v2 runs.
- [ ] Implement `run_full_make` in the new suite. Use `setup_image_build` and resolve tool paths before changing into the fixture. Launch with `env -i`, a temporary home, and a restricted `PATH` containing the `pre-commit` and `docker` stubs and `make`, `bash`, `sh`, `env`, `uname`, `grep`, `cut`, `jq`, `cmp`, `sed`, `dirname`, and `awk`. This covers Make and its recipes (`env`, `uname`, `grep`, `cut`, `sh`), the Bash stubs (`bash`, `jq`, `cmp`, `sed`), and the v2 verifier (`sh`, `dirname`, `awk`); the `cat`, `ln`, `bats`, `gh`, and `opencode` tokens inside Docker arguments are recorded, not executed. Do not append the host `PATH` or expose real Docker, pre-commit, or network tools. Set `SKIP=source-tests`, recorder settings, and any stub failure-injection values in the isolated environment. Invoke `make HOST_ARCH="$ARCH" test_all` for `serial` and `make -j4 HOST_ARCH="$ARCH" test_all` for `parallel`. The command-line assignment overrides the Makefile's direct assignment; an inherited `HOST_ARCH` environment variable would not.
- [ ] Implement the recording pre-commit stub and recursive source rejection sentinel in the new suite. Log attempted pre-commit argv before checking it and `SKIP`, print a distinctive diagnostic if `SKIP` is present, and append `["pre-commit-ok"]` only before a successful return. Append one physical line per event, including when the two Docker lanes run together. Install a fixture `tests/run-source-tests.sh` rejection sentinel whose trace entry fails any graph assertion, even if Make ignores the sentinel's exit. Preserve the existing shared recorder's settings and its log-before-dispatch behavior.
- [ ] Exercise caller isolation in the parallel success case. Outside `run_full_make`, supply `MAKEFLAGS=' -- CONTAINER_NAME=poison'`, `GNUMAKEFLAGS='OPENCODE_TAG=poison'`, and `MAKEFILES` naming a disposable makefile that errors if loaded. Require the expected full graph with the actual three image references; clear the fixture only at its environment boundary.
- [ ] Add `test-full-validation-support.bats` to the explicit list in `tests/run-source-tests.sh` and `full-validation` to `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. Leave the omitted native CI selection assertion untouched. Run the focused new suite and the existing OpenCode suite with the Python classes still present; both must pass. For the focused selection regression, run from the repository root:

  ```bash
  cache=$(python3 tests/test_helper/test_environment.py check)
  (cd tests && "$cache/venv/bin/python" -m unittest -v \
    test_validation_contracts.SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites)
  ```

- [ ] Prove the `SKIP` check in a disposable source copy with the new BATS file, its helpers, the Makefile, the three Dockerfiles and the v2 verifier. Remove only `env -u SKIP` from the copy's `test_all` recipe. Set `cache` from the execution checkout as above, then run from the copy:

  ```bash
  PATH="$cache/venv/bin:$cache/bats/bin:$PATH" \
    DEVCONTAINER_BATS_LIB_PATH="$cache" \
    "$cache/bats/bin/bats" --filter 'waits for source and shares the base' \
    tests/test-full-validation-support.bats
  ```

  Both cases must fail with the stub's inherited `SKIP=source-tests` diagnostic; restore the recipe and require both pass. Record case outcomes.
- [ ] In that disposable copy, prefix only the original pre-commit recipe with Make's `-` failure-ignore prefix. Run the same focused BATS command with `--filter 'blocks Docker after source failure'`. Require Docker attempts in both traces and both BATS cases to fail because image work was attempted after the source failure. Restore the original Makefile and require both cases to pass again: Make fails with `Error 23` and neither trace contains a Docker attempt. Run the complete new suite again via `bash tests/run-bats.sh tests/test-full-validation-support.bats` in the execution checkout. Do not alter the worktree's production Makefile for either probe.
- [ ] Commit the reviewed, independently runnable BATS coverage and registration as `test: verify the full Make build graph in BATS`.

### Task 2: Retire superseded fixtures and reconcile current guides

**Files:** Modify `tests/test_validation_contracts.py`, `CONTRIBUTING.md`,
and affected `docs/wiki/` pages. Delete `tests/test_helper/image-docker.py`.

**Interfaces:** Task 1 supplies the passing focused suites and both
mutation/restore results. The remaining Python selection test still covers
the new suite.

- [ ] Check Task 1's recorded results before removing overlap. Delete `FullValidationTests`, `FullValidationFixtureIsolationTests`, their private fixture code and imports made unused by removal, and `tests/test_helper/image-docker.py`. Use `git grep` plus inspection of newly added files to confirm no live callers remain. Preserve the Ruff pin checks, `SourceRunnerTests`, and the module entry point.
- [ ] Add the new focused command and describe the offline graph in `CONTRIBUTING.md`. Grep every `## Source map` in `docs/wiki/` for changed, renamed, and removed paths. At minimum reconcile live references in `testing.md`, `repo-map.md`, `architecture.md`, `operations.md`, and `roadmap.md` as their claims require. Remove live references to the deleted stub, and ground preserved historical mentions in the actual recorded commits. Correct the source suite and selection counts without fixing RM-019. Add the spec, plan, and current test sources where relevant. Date changed wiki content pages with the edit date and leave RM-009 at its prior status pending integration.
- [ ] Run the full repository wiki audit and personal roadmap checks against the prospective change. Report page and line findings before fixes, then correct drift and recheck links, index/orphans, frontmatter, source maps and history, contradictions, and normalized roadmap authority and evidence.
- [ ] Run `bash tests/run-bats.sh tests/test-opencode-support.bats`, `bash tests/run-bats.sh tests/test-full-validation-support.bats`, the focused selection regression from Task 1, and `make test_source`. Require zero failures and no unexpected external calls. Time a second warm `make test_source` on the baseline host and cache; record both elapsed times and their difference as local measurements, not hosted CI timing.
- [ ] Commit the cleanup and current guides as `test: retire Python full-validation fixtures`.

## Review, integration, and delivery

- [ ] Complete the selected execution workflow's whole-change review, resolve material findings, and rerun affected checks. Use `finishing-a-development-branch` and get the owner's integration decision. Confirm the actual default branch from GitHub metadata or a reliable remote symbolic HEAD; local branch naming alone is insufficient.
- [ ] After approved integration, inspect the integrated commit and files on that default branch. From its clean contents rerun both focused BATS suites, the selection regression, and `make test_source`; tie those results and the mutation evidence to the integrated implementation.
- [ ] Update the roadmap only with evidence. If the delivery gate passes, mark RM-009 `delivered` and record the verified outcome, commit, paths, commands, and results. Otherwise retain the prior status and record the gap. Refresh the BATS-first summary and each changed wiki page's date, distinguish local source evidence from actual image, hosted CI, and publication evidence, and rerun the full wiki and roadmap audit. Report any findings by page and line, fix drift, and recheck. Commit the evidence by path as `docs: record RM-009 verification and roadmap status`.
- [ ] Report the next eligible project's title, why it is eligible, and a copyable `Roadmap ID = RM-…` line, or the blocker. Stop before designing, planning, or starting that project.
