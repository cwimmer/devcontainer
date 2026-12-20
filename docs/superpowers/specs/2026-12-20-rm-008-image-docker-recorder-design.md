# RM-008: Replace the image Docker stub

## Scope

Keep all six Make image targets and the standalone OpenCode v2 verifier
testable offline. Replace the Python-backed `docker` wrapper installed by
`tests/test_helper/image-build.bash` with a recording Bash executable for
`tests/test-opencode-support.bats`. The checkout must work independently of RM-009.

Keep `tests/test_helper/image-docker.py` for `FullValidationTests`, including
its use through `FullValidationFixtureIsolationTests`. Leave production Make
recipes, `scripts/verify-opencode2.sh`, the native CI recorder, and downstream
Python and Python-based tools unchanged. Add no Python code, inline scripts, or
fixtures. Use BATS, Bash, jq, and existing CLI tools.

## Approaches

- **Selected by the owner:** Allowlist complete argument vectors in Bash.
  Match Docker options in the order the fixtures exercise, validate variable
  operands in their positions, and reject everything else. Deliberate recipe
  changes may require updating both the allowlist and the independent trace.
- **Parse Docker options, then validate operations:** This would allow
  equivalent flag orders, at the cost of parsing more Docker syntax and testing
  more edge cases. The exact trace already checks the recipe's chosen order.

## Recorder contract

- Install `tests/test_helper/image-docker.bash` as `docker` in the disposable
  fixture's bin directory before running Make or the verifier. Fail setup if
  installation fails. Keep the source runner's denial guard behind the fixture
  on `PATH`. The recorder never invokes another Docker, runs a container
  command, or evaluates the shell smoke command.
- Append one compact JSONL argument array to `IMAGE_LOG` before dispatching
  each call. Preserve empty arguments, whitespace, quoting characters, and
  spaced paths. If recording fails, return failure. Reject unsupported vectors
  with a diagnostic and nonzero status after recording them. Match on Bash
  arguments and counts, never on a reconstructed command string.
- Recognize the exact builder inspect/create/use/bootstrap/remove and image
  removal forms used by Make. Recognize the base, v1 and v2 build forms with
  their matching tag, Dockerfile, flags, and context; accept the native
  platforms and the two-platform build where the recipe uses them. Keep the
  fixture's builder and cleanup failures and its base, v1, v2 multi-platform,
  and v2 native build failure controls.
- Recognize the exact metadata, BATS version, gh version, and v1 version smoke
  calls. Match the base runtime suite's complete option and command vector,
  including the fixture's mount as one argument, the BATS pin, and the exact
  `bash /repo/tests/run-image-tests.sh` suffix. Only this call uses
  `IMAGE_BATS_STATUS`; return `17` unchanged when it is set to `17`.
- Inspect accepts exactly `image inspect --format '{{.Id}}' IMAGE_REFERENCE`
  with a nonempty reference. A standalone caller can supply its own reference.
  The recorder returns the configured `IMAGE_ID` (including an explicitly
  empty value) or its default ID. Recognize the two exact `--pull=never`
  checks on that ID. Keep injected inspect, missing-image, metadata, and
  version failures and the version status/output overrides. Without an
  override, simulate the current fixture checkout's v2 pin. A failed version
  command can still emit the configured matching output.
- Keep the expected trace builders in BATS independent of the recorder.
  The recorder neither sources them nor reads the expected log. The existing
  comparator still rejects empty vectors and empty operands in expected
  orchestration traces; the direct recorder check can compare those malformed
  calls against literal JSON arrays with jq.

## Scenarios and test dispositions

The [BATS-first review](2026-12-18-bats-first-design.md#test-decisions) calls
for retaining verifier, build, and cleanup outcomes and checking malformed
calls and argument boundaries. The current OpenCode image cases serve these
distinct purposes:

- **`image trace rejects invalid JSONL and incorrect calls`:** A broken
  comparator accepts malformed records, split arguments, or a different
  trace. Keep this check independent of recorder dispatch.
- **`image Docker stub records the runtime suite and rejects decoys`:** The
  recorder treats lookalikes as the suite, drops or duplicates arguments, or
  masks the injected status. Extend in place. Preserve positive and status-17
  checks and rejected decoys. Add malformed inspect, an invalid build or
  cleanup vector, and an extra runtime option or argument. Include a malformed
  call with an explicit empty operand. Require each original array exactly
  once, including on failure.
- **`image traces cover all six Make targets`:** A lane builds the wrong
  tag, Dockerfile or architecture, changes load/pull behavior, or verifies
  too early. Keep the complete traces for all six targets on `x86_64`,
  `arm64`, and `aarch64`.
- **`image trace selects the detected host platform`:** Explicit overrides
  can pass while host detection is wrong, or inherited flags redirect the
  test. Keep the no-override check.
- **`image traces stop at the failing Make call`:** Make masks a build, suite,
  or verifier failure or performs later work. Keep the injected failure
  matrix and exact prefixes. For every target, `IMAGE_BATS_STATUS=17` must
  cause Make failure with `Error 17` and leave the runtime suite as the final
  Docker call.
- **`image verifier uses the inspected ID and the checkout pin outside its
  directory`:** The verifier trusts a tag, assumes the caller's directory, or
  ignores a changed pin. Keep the spaced checkout, external working
  directory, changed pin, and version output cases.
- **`image verifier rejects invalid input before touching Docker`:**
  Invalid arguments or an unusable pin trigger image operations. Keep the
  zero-call assertions.
- **`image verifier stops at the failing Docker or version check`:** Inspect,
  ID, metadata, or version failure is ignored or followed by another call.
  Keep the trace through the failure, including a failed version command
  with matching output.
- **`image builder falls back to creation and stops if creation fails`:**
  Inspect failure never triggers creation, or failed creation allows
  bootstrap/build. Keep both paths and their ordered traces.
- **`image cleanup continues after failed removals`:** Cleanup stops on the
  first failed removal. Keep both injected failures and require all four
  removal attempts.

No case needs retirement. If overlap becomes apparent during implementation,
first show that a surviving check detects the same failure. Keep new cases in
the existing registered OpenCode suite. If a new suite becomes necessary,
register it in `tests/run-source-tests.sh` and update the selection checks in
`tests/test_validation_contracts.py` in the same change.

## Verification and delivery

First run the new malformed-inspect assertion in isolation with the old fixture
still installed. Invoke that fixture's recorder with `image inspect --format`,
require failure, and capture the assertion failing because the old stub
returns success. Then switch to Bash and rerun the check: require a nonzero
status and one exact `["image","inspect","--format"]` record. Keep all probes
inside disposable fixtures with no route to real Docker.

Run both required checks:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats
make test_source
```

Confirm the Python `FullValidationTests` and `FullValidationFixtureIsolationTests`
pass in the full source run. Record red/green and source results as local
verification; they establish no image build, hosted CI, or publication result.

Update the contributor source-testing guide and affected wiki pages with the
implementation. Grep every wiki `## Source map` for changed or removed paths
and correct affected citations and claims; set `updated:` to the edit date on
each changed page. Run the full repo-wiki audit with the personal roadmap
checks. Report page and line findings before fixing drift, then recheck.

Preserve unrelated work and follow the Superpowers plan, review, and integration
approval gates. Identify the actual default branch and verify the integrated
commit there before marking RM-008 `delivered`. Record the outcome, commit,
files, checks, and results. If the delivery gate cannot be met, retain the
prior status and record the gap. Refresh the roadmap summary, then report the
next eligible project with its title, rationale, and copyable `Roadmap ID` line
or explain the blocker. Stop before designing or starting that project.

## Wiki context used

- [Index](../../wiki/README.md) locates the source-grounded pages.
- [Roadmap](../../wiki/roadmap.md#rm-008) identifies RM-008 as next after
  RM-007 and leaves the full-validation migration to RM-009.
- [Repo map](../../wiki/repo-map.md) and [testing](../../wiki/testing.md)
  identify the existing fixture, source suite, and no-Docker guard.
- [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md)
  describe the base prerequisite and distinguish offline checks from real
  image operations. [Open questions](../../wiki/open-questions.md) provides
  historical publication evidence only.
- The standalone `wiki-context` and `llm-wiki` skills were unavailable.
  `repo-wiki-superpowers` supplies the context and audit workflows.

## Source-grounding notes

- **Confirmed:** The [Makefile](../../../Makefile) drives the six targets,
  builder fallback and cleanup. The [verifier](../../../scripts/verify-opencode2.sh)
  reads its checkout's pin, inspects a local ID, then checks that ID without
  pulling. The [fixture](../../../tests/test_helper/image-build.bash) puts a
  Python wrapper first on `PATH`; the [source runner](../../../tests/run-source-tests.sh)
  denies unmocked Docker. The [OpenCode suite](../../../tests/test-opencode-support.bats)
  owns the expected traces. The [Python stub](../../../tests/test_helper/image-docker.py)
  recognizes inspect by prefix and still has a separate
  [full-validation caller](../../../tests/test_validation_contracts.py).
- **Inferred:** Positional matching plus jq logging suffices. The exact
  integration traces and direct recorder checks protect different behavior,
  so the migration does not need to consolidate them.
- **Still to verify:** The isolated red/green result, full source checks, and
  delivery on the actual default branch. At design time, local `main` was
  clean and one unrelated documentation commit ahead of `origin/main`.
