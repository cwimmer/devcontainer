# RM-015: Exercise source runner boundaries from BATS

## Intent and scope

Replace the Python subprocess fixtures for the focused wrapper and source
runner with BATS scenarios against the real scripts. Preserve offline
validation after setup and keep this checkout usable before the later setup
switch. Register the replacement suite in the explicit source runner and
verify its selection in the same change.

Keep Make, startup, the shared test environment, Ruff and its pin checks,
remaining Python regressions, downstream Python tools, image tooling, and CI
policy in place. Add no Python code or fixtures. Bash and existing CLI tools
suffice. This change is scoped to RM-015.

## Approaches

1. **Dedicated source runner suite (selected).** Add
   `tests/test-source-runner-support.bats` and register it in
   `tests/run-source-tests.sh`. A single fixture exercises both entry points,
   and the default selection check also covers the suite's own registration.
2. **Extend `tests/test-bats-support.bats`.** Reuse an existing registration,
   but keep a separate runner fixture inside a suite that already covers
   BATS installation and standalone provisioning. A dedicated suite keeps the
   setup and runner contracts independently runnable.

## Disposable fixture

Copy `tests/run-bats.sh`, `tests/run-source-tests.sh`, and
`tests/test_helper/deny-external.sh` into a disposable checkout. Give the
checkout and fake environment paths spaces and invoke the copied entry points
from outside the checkout. Use a clean environment and a restricted `PATH`
with only the necessary real shell utilities and fixture stubs. Keep all
fixture writes in disposable storage.

Shell stubs implement the environment check, the cached Python entry point,
and nested BATS. They record stages and BATS arguments, preserve argument
boundaries in the record, and can return injected statuses. The fixture must
never execute real Python, Ruff, unittest discovery, or nested BATS. Put
separate fail-and-record sentinels for `docker`, `curl`, and `wget` in the
restricted `PATH` behind the real runner's guard. If the guard is missing or
misorders `PATH`, the sentinels expose the bypass without contacting Docker or
the network.

For default runs, derive the expected suite inventory from the real checkout's
top-level `tests/test-*-support.bats` files. Compare the recorded absolute
arguments with that inventory as an unordered list, preserving multiplicity so
duplicates fail. Do not derive the expected list from the copied runner.
Keep the runner's explicit allowlist; this is a check of its contents.

## Scenario coverage and disposition

The [BATS-first inventory](2026-12-18-bats-first-design.md#test-decisions)
guides these dispositions. Each current test protects a failure worth
covering, although some assertions belong in a different scenario.

| Existing test | Failure it prevents and BATS replacement |
| --- | --- |
| `RunnerTests.test_wrapper_delegates_spaced_arguments_and_preserves_status` | The wrapper can split arguments, forward the wrong selection, or hide a failing child. Invoke the real wrapper with valid suite names in deliberately chosen order, exercising a basename, a `tests/`-relative path, and a spaced absolute path. Compare the complete BATS argument vector, and require both success and propagation of a distinctive child failure. Test rejection of `--filter` separately; the real runner does not accept it. |
| `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites` | A default run can skip checks, omit a source suite, or include a runtime suite. Verify the environment check, Ruff check and format, unittest discovery, and BATS run in order. Compare the exact suite membership against the independent inventory, including native CI and the new suite. Verify focused runs keep both Ruff stages and omit unittest discovery. |
| `SourceRunnerTests.test_each_stage_failure_propagates_and_stops_later_stages` | A stage failure can become success, have its status replaced, or allow later work. Inject failure at the environment check, both Ruff stages, unittest discovery, and BATS. Require the injected status and the stage trace ending at the failing stage. |
| `SourceRunnerTests.test_unmocked_external_commands_fail_even_when_swallowed` | A source check can attempt an external command yet report success. For each of `docker`, `curl`, and `wget`, have the BATS stub suppress the command's diagnostic and swallow its failure. Require the outer runner to report `unmocked external command: <command>` and exit `97`, with no fallback sentinel invoked. |
| `SourceRunnerTests.test_source_runner_does_not_pass_outer_make_overrides_to_tests` | Inherited Make controls can alter child fixtures. Start the real runner with conflicting values and verify they do not reach its child tools. Preserve cleanup of `MAKEFLAGS`, `MFLAGS`, `MAKELEVEL`, and `MAKEOVERRIDES`; extend it to `GNUMAKEFLAGS` and `MAKEFILES`, which the current runner leaves inherited. |
| `SourceRunnerTests.test_focused_mode_rejects_empty_unknown_and_runtime_suites` | Invalid input could run the default set, a runtime suite, or an otherwise valid prefix of a rejected selection. Require exit `2` before any child stage for an empty selection, unknown suite, runtime file, and unsupported options. Include a valid suite followed by an invalid selection to prove validation precedes execution. |

## Verification, wiki, and delivery

1. Keep the Python coverage until the registered BATS replacement passes
   through `bash tests/run-bats.sh tests/test-source-runner-support.bats`.
   In a disposable checkout, remove only `tests/test-native-ci-support.bats`
   from the runner's default list. Require the default-selection scenario to
   fail on that omission, then restore the line and show it passes. Verify the
   inherited-Make regression against the old cleanup and the fixed runner.
   In a separate disposable copy, bypass the deny guard and verify that only
   the fallback sentinel can be reached and the denial scenario fails.
2. After the replacement is proven, delete
   `tests/test_opencode_helpers.py`, which contains only `RunnerTests`, and
   remove `SourceRunnerTests` and its unused imports from
   `tests/test_validation_contracts.py`. Keep the Ruff tests. Rerun the affected
   BATS suite through the focused wrapper and run `make test_source` offline
   after setup.
3. Update `CONTRIBUTING.md` and affected wiki claims, links, and Source maps in
   the same change. Search every `## Source map` for affected paths, including
   retired names. Ground links about historical results in the relevant
   revision instead of repointing them to current tests. Set each edited wiki
   page's `updated:` to the edit date. Preserve the existing roadmap edits.
4. Verify the integrated commit on the repository's actual default branch
   before marking RM-015 delivered. Record its commit, files, checks, and
   results. If verification is incomplete, retain the prior status and record
   the gap. Keep local source evidence distinct from built-image results,
   hosted CI, and publication. Record the native CI omission check as part of
   RM-015 and cross-reference it from RM-019.
5. Refresh the roadmap summary and run the full wiki audit with personal
   roadmap checks. Report findings by page and line, fix drift, and recheck.
   Recheck prerequisites and identify the next eligible BATS-first project
   without designing, planning, or starting it.

## Wiki context used

- [Wiki index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md):
  entry points and source ownership.
- [Testing](../../wiki/testing.md) and [architecture](../../wiki/architecture.md):
  source and runtime boundaries, existing setup, and the native CI selection gap.
- [Operations](../../wiki/operations.md) and
  [open questions](../../wiki/open-questions.md): setup recovery and the limits
  of image and publication evidence.
- [Roadmap](../../wiki/roadmap.md#rm-015): RM-015 is planned and next eligible;
  RM-014 is integrated on local `main`. The working tree includes the owner's
  closure of RM-013. [RM-019](../../wiki/roadmap.md#rm-019) describes the native
  CI omission the replacement must catch.

## Source-grounding notes

- **Confirmed from source:** `tests/run-bats.sh` delegates to
  `tests/run-source-tests.sh --bats` with quoted arguments. The source runner
  accepts only registered source paths and uses the shared environment's
  offline check before dispatching Ruff, unittest, and BATS. Its EXIT trap uses
  the log from `tests/test_helper/deny-external.sh` to turn a swallowed denial
  into exit `97`. `tests/test_validation_contracts.py` checks ten suites while
  the runner registers eleven, including native CI.
- **Inferred from source:** The filename convention documented in
  `CONTRIBUTING.md` provides an independent inventory. A nested BATS recorder
  lets the runner select the new suite without recursively executing it.
- **Still uncertain:** Warm offline results and the deliberate failure probes
  need execution. This design does not establish image, hosted CI, or
  publication results.
