# RM-009: Verify the full Make build graph in BATS

## Intent and scope

Prove offline that `make test_all` waits for source validation, checks the
shared base once, and builds and verifies both OpenCode variants. Exercise the
real Make graph and v2 verifier without invoking real pre-commit checks,
Docker, or network tools. Leave source validation usable on its own after
removing the superseded Python tests.

Keep production commands, native CI, unrelated Python checks, and downstream
Python tools intact. Do not add Python code or fixtures. Leave other roadmap
items, including the [RM-019 selection gap](../../wiki/roadmap.md#rm-019), out
of scope.

## Approaches

1. **Dedicated `tests/test-full-validation-support.bats` (selected).** Reuse
   the OpenCode fixture and expected Docker calls while giving the full graph
   its own focused command. This adds a source-runner registration and a matching
   selection assertion.
2. **Extend `tests/test-opencode-support.bats`.** Avoid a new registration and
   moving shared expectations into the helper, at the cost of mixing full-graph
   setup and parallel dependency assertions with the suite's updater,
   individual-target, and standalone verifier cases.

## Fixture and assertions

- Run real GNU Make from a disposable checkout containing the checked-in
  `Makefile`, three Dockerfiles, and `scripts/verify-opencode2.sh`. Reuse
  `tests/test_helper/image-build.bash` and the RM-008
  `tests/test_helper/image-docker.bash` recorder. Keep the checkout path with
  spaces, so the actual runtime bind-mount argument is tested.
- Give the fixture an isolated environment and a restricted tool path with
  only the commands needed by Make, its recipes, and the stubs. Resolve tool
  paths before changing directories. Put a recording pre-commit stub and the
  Bash Docker recorder on that path. Reject and record unexpected source
  runner invocations so a swallowed error cannot hide an attempted recursive
  source run. No real Docker, pre-commit, or network client is needed by the
  fixture.
- After constructing the isolated environment, explicitly pass
  `SKIP=source-tests` to the top-level Make process in both `make test_all`
  and `make -j4 test_all` runs. The pre-commit stub records arguments, requires
  `SKIP` to be absent (an empty value fails), and can return a distinctive
  source failure. Record successful completion separately from invocation in
  the ordered event trace. In both modes, require exactly one
  `pre-commit run --all-files` completed before the first Docker call. Inject
  source failure in both modes and require a failing Make result, the expected
  source failure, and zero Docker attempts, including builder setup.
- Share expected command sequences with the OpenCode suite instead of
  duplicating its command tables. On success, match the exact common prefix:
  builder setup once, base multi-platform build, native load, and the metadata,
  BATS version, gh version, and base runtime suite calls. Then match the exact
  ordered v1 and v2 sequences separately and account for every remaining
  record. Expect both variants' multi-platform builds and native loads, v1
  metadata and version checks, and v2 tag inspection followed by metadata and
  version checks using the returned image ID with `--pull=never`. Reject
  duplicate, missing, or unexpected calls. Allow valid parallel interleaving
  between variants; neither can begin before the common prefix completes.
- Inject poisoned Make settings from the fixture's caller, including an
  inherited image-name override. Verify successful operation and the literal
  image references `ghcr.io/cwimmer/devcontainer:latest`,
  `ghcr.io/cwimmer/devcontainer:opencode`, and
  `ghcr.io/cwimmer/devcontainer:opencode2` in the actual commands. This checks
  fixture isolation while preserving intentional Make overrides in production.
  Preserve the existing
  tests for detected host architecture and explicit `x86_64`, `arm64`, and
  `aarch64` selection; the full-graph checks can exercise the two resulting
  platform values without repeating each alias.

## Test dispositions

| Existing coverage | Current failure it prevents and disposition |
| --- | --- |
| `FullValidationTests.test_full_gate_runs_source_before_all_lanes_and_shares_base` | Source validation could be skipped, crossed early, or repeated; the base could run twice; a variant could use the wrong image or miss its build or checks. Replace with full serial and parallel graph comparisons. Retain architecture alias coverage in the individual-target tests. |
| `FullValidationTests.test_lint_or_source_failure_prevents_any_image_calls` | A rejected source gate could still start a builder. Replace with failure and zero Docker attempts in both Make modes. |
| `FullValidationTests.test_build_and_runtime_failures_propagate` | A failed base build, base runtime suite, v1 build, v2 multi-platform build, v2 native load, or v2 verifier could produce a successful `test_all` or allow dependent work to run. Exercise all six failure points through `make -j4 test_all` in BATS. Require a nonzero Make result, the diagnostic for the injected failure, and an exact attempted prefix through the failing call. Both variants must be absent after a base failure. After a variant failure, block later calls in that variant; a sibling may proceed according to Make's scheduling. |
| `FullValidationFixtureIsolationTests.test_parent_make_overrides_do_not_redirect_fixture_images` | Inherited Make settings could send fixture commands to the wrong tag or repository. Fold the poisoned invocation into the success coverage and check actual recorded references rather than Make status alone. |
| OpenCode image trace tests for six targets, host detection, and failures | Direct entry points, including the native-only targets, could regress even if `test_all` still works. Keep their command and error assertions; share only fixture and expected-call code. |
| OpenCode standalone verifier, recorder, comparator, builder fallback, and cleanup tests | Preserve separate checks for pin and ID validation, malformed arguments and log failures, builder recovery, and cleanup after removal errors. The full graph does not exercise those standalone or alternate paths. |
| `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites` | A new suite could pass when run alone but be omitted from routine validation. Register the BATS file and extend this existing assertion in the same change. Leave the other source-runner checks intact. |

## Verification and delivery

1. Before retiring coverage, run the new suite and the OpenCode suite with
   the existing Python tests still present. Check two separate mutations in a
   disposable Makefile:
   - Remove `env -u SKIP` and show the serial and parallel success checks fail
     because the stub observes `SKIP=source-tests`. Restore the recipe and
     show both checks pass.
   - Ignore the pre-commit recipe's failure and show both source-failure cases
     reject the Docker activity that follows. Restore the recipe and show both
     cases pass with zero Docker attempts.

   Confirm the success trace and downstream failure assertions also pass on
   the restored graph.
2. Retire both Python full-validation classes, their fixtures and unused
   imports, and `tests/test_helper/image-docker.py` after verifying the
   replacement and checking there are no live callers left.
3. Run `bash tests/run-bats.sh tests/test-opencode-support.bats`,
   `bash tests/run-bats.sh tests/test-full-validation-support.bats`,
   the affected source selection regression, and `make test_source`.
   Compare warm `make test_source` timings before and after in the same local
   environment. The source checks run alongside native builds in CI, so a
   local timing comparison is evidence about the source workload, not hosted
   wall time.
4. Update the contributor guide and grep every wiki `## Source map` against
   changed, renamed, and removed paths. Update affected pages in the same
   change, preserve historical evidence, and set each changed wiki content
   page's `updated:` to its edit date. Run the full repository wiki audit
   with the personal roadmap checks; report findings by page and line, fix
   drift, and recheck.
5. After integration approval, verify the implementation commit on the
   repository's actual default branch. Mark RM-009 delivered only once that
   verification passes and record the outcome, commit, files, commands, and
   results. Otherwise retain the prior status and record the gap. Refresh the
   roadmap summary and distinguish local evidence from real image, hosted CI,
   and publication evidence. Report the next eligible project's title,
   rationale, and copyable roadmap ID (or its blocker), then stop before
   starting that project.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) —
  locate the entry points, helpers, and source maps affected by the retirement.
- [Roadmap](../../wiki/roadmap.md#bats-first-refactoring-program) — confirms
  RM-009 is eligible after RM-008 and establishes the cutover and verification
  rules.
- [Testing](../../wiki/testing.md) and [operations](../../wiki/operations.md) —
  distinguish direct image commands, full validation, offline fixtures, and
  the source runner's external-command guard.
- [Architecture](../../wiki/architecture.md) and
  [open questions](../../wiki/open-questions.md) — distinguish the local
  prerequisite check from the published base used by the variants and bound
  claims about hosted verification.

## Source-grounding notes

- **Confirmed from source:** `Makefile` clears `SKIP` before pre-commit and
  submits both variants to one recursive Make invocation. Both depend on
  `test`; `scripts/verify-opencode2.sh` reads the v2 pin and uses the
  inspected local image ID. `tests/test-opencode-support.bats` and the RM-008
  Bash helpers already cover direct image commands and failure traces.
  `tests/test_validation_contracts.py` contains the remaining full-graph
  Python tests and the source-selection assertion.
  `.github/workflows/image-build.yaml` invokes `make test_source` in the
  source job, independently of native image builds.
- **Inferred from source:** Matching the shared prefix and each variant's
  exact sequence lets the assertions detect missing, extra, and out-of-order
  calls without imposing a particular sibling schedule. Bash and jq suffice;
  a Go helper is unnecessary.
- **Still uncertain:** Regression detection, integrated results, and any
  runtime difference need measurement. This offline design cannot establish
  real image behavior, hosted CI timing, or publication at the resulting
  commit.
