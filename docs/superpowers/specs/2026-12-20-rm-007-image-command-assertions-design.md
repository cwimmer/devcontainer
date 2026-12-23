# RM-007: Simplify image command assertions

## Intent and scope

Protect image identity and command order across the six Make image targets and
the standalone OpenCode v2 verifier. Replace `tests/test_helper/image_assertions.py`
with BATS and jq checks on the existing Docker stub's JSONL argument arrays.
Keep the checkout independently usable after this change.

Use the real Makefile, Dockerfile pins, and verifier in disposable fixtures.
Keep `tests/test_helper/image-docker.py`, its full-validation consumers,
production recipes and scripts, CI, and downstream Python and tools unchanged.
Add no Python code or fixtures. Run no real Docker or image builds. Leave other
roadmap projects out of this change.

## Approaches

- **Selected (owner endorsed the design on 2026-12-20):** Compare complete,
  ordered argument arrays with jq, with expectations visible in BATS. An exact
  trace catches a wrong argument, an omitted or reordered call, or any extra
  call. Equivalent changes to Docker option order can require a test update.
- **Compare normalized builds and selected calls:** Allow equivalent flag order,
  but parse options and maintain separate checks for order and failure. This
  retains much of the analyzer's machinery and makes unexpected calls easier to
  miss.

## Scenarios and test dispositions

| Failure to prevent | Observable check |
| --- | --- |
| A target builds the wrong image, omits an architecture, or changes load or pull behavior. | Run all six targets in the existing offline fixture with `HOST_ARCH` set to `x86_64`, `arm64`, and `aarch64`. Check complete traces against the build matrix below. Require the base's metadata, BATS and gh smoke calls and exact runtime suite invocation before any derived build. Fold the two image-target availability checks into these successful executions. |
| OpenCode v1 is never checked or the check uses the wrong image. | For both v1 targets, require metadata and `opencode --version` on the loaded `opencode` image after its builds. Retire the duplicate Makefile grep once the trace detects the missing or wrong call. |
| OpenCode v2 verifies a stale tag, pulls from a registry, or starts verification before the native load. | For both v2 targets, require all expected builds before `image inspect --format '{{.Id}}'` on `opencode2`, then metadata and `opencode --version` on the ID returned by the stub, both with `--pull=never`. Use a fixture-controlled ID rather than relying on the stub's default. Fold the v2 build and verifier checks into the six-target matrix. |
| Make's default host architecture selects the wrong native platform. | Preserve this check from the existing v2 success cases with one successful v2 invocation without a `HOST_ARCH` override; reuse a suitable scenario. Map the test host's `uname -m` to the expected platform independently of Make, and compare the complete trace including that `--platform` on the v2 `--load` build. Keep the explicit architecture matrix. |
| The standalone verifier assumes the caller's directory, ignores a changed pin, or proceeds on invalid input. | Keep direct execution outside the fixture checkout, including spaced paths, a changed pin, and supported version output forms. Require exact inspect and runtime vectors. Missing Dockerfile, missing/empty/duplicate pin, and missing, empty, or extra image arguments must fail before Docker runs. |
| A build or base runtime-suite failure is skipped, swallowed, or followed by more Docker work. | On the v2 targets inject the base and v2 native-load failures, plus the failed multi-platform build on `test_opencode2`. Exercise the v1 build failure on the v1 targets. Inject the base suite failure across all six targets. Require Make failure and the exact trace ending with the failing build or suite call, including the spaced bind-mount argument and all preceding calls. |
| A verifier failure is swallowed or a later Docker call runs. | In direct verifier cases check missing local image, invalid ID, metadata failure, failed version command even with matching output, empty output, and mismatch. Require failure and the trace through the relevant stage: inspect only, inspect plus metadata, or inspect plus both runtime calls. Keep the Make-to-verifier failure checks for missing image, version failure, and mismatch, with the build prefix and the exact verifier suffix. |
| Builder bootstrap proceeds after failed creation, or cleanup skips removals. | Require inspect, create, use, and bootstrap in order for the successful fallback, followed by the target's normal trace. Failed creation must stop at create. Cleanup must attempt the builder and all three image removals and succeed even when removing the builder or the base image fails. Check the stub's failure diagnostic and run without `make -k` so that Make's own failure handling is exercised. Fold the duplicate cleanup grep into the recorded trace. |
| The fixture splits arguments, silently accepts a malformed log, or treats a lookalike command as the runtime suite. | Compare whole JSON arrays; the spaced bind mount and shell command must each be one argument. Reject malformed JSON, non-array or empty records, and non-string or empty arguments. Reject validly encoded but incorrect calls, including missing option operands and extra or unknown commands. Relocate the direct stub check to BATS: the exact runner returns `0` or the injected `17`, decoys and an unknown runner fail, and each original vector is recorded intact. |

The build matrix describes the lane added by each target. Each derived target
first completes its corresponding base target. Multi-platform builds target
`linux/amd64,linux/arm64` without `--load`; subsequent native builds use
`--load`. Explicit native platforms map `x86_64` to `linux/amd64` and both ARM
spellings to `linux/arm64`.

| Target | Dockerfile | Tag suffix | Build sequence | `--pull` |
| --- | --- | --- | --- | --- |
| `test` | `Dockerfile` (implicit) | `latest` | Multi-platform, then explicit native | No |
| `test_native` | `Dockerfile` (implicit) | `latest` | Native, no `--platform` | No |
| `test_opencode` | `Dockerfile.OpenCode` | `opencode` | Multi-platform, then explicit native | No |
| `test_native_opencode` | `Dockerfile.OpenCode` | `opencode` | Native, no `--platform` | No |
| `test_opencode2` | `Dockerfile.OpenCode2` | `opencode2` | Multi-platform, then explicit native | Both builds |
| `test_native_opencode2` | `Dockerfile.OpenCode2` | `opencode2` | Explicit native | Yes |

Use `tests/test_helper/image-build.bash` for fixture setup and a shared jq
comparison. Validate one UTF-8 JSON array of nonempty strings per physical log
line before comparing; an empty file is the expected trace only for zero calls.
Report the offending record for parse/shape failures and show expected and
actual calls for comparison failures. Keep expectations independent of the
recipes and avoid parsing Docker options or reconstructing shell commands.
For negative Make cases, require the expected failure stage as well as a
nonzero status: GNU Make reports its own failure status rather than returning
the Docker child's status verbatim. Compare the entire trace, not just a
selected set of calls.

Use the [original test review](2026-12-18-bats-first-design.md) as a disposition
guide. Replace the analyzer's synthetic order and failure cases with the real
entry-point checks above. Preserve the direct stub test from
`ImageAssertionsAdditionalTests`. Retire tests of the removed Python CLI's
diagnostic wording and optimization behavior. Keep the workflow policy,
updater, and full-validation tests outside this migration.

## Registration and verification

Keep the scenarios in `tests/test-opencode-support.bats`, already registered in
`tests/run-source-tests.sh` and the Python selection check. If a separate suite
proves necessary, update both registry and selection check in the same change.

Run the new checks against the unmodified fixture while the old tests are still
present. In a disposable Makefile, change only the default `HOST_ARCH` to a
value that selects the other platform. Show that the no-override v2 check fails
on the recorded native platform while the explicit architecture matrix still
passes with that same Makefile. In a separate mutation, verify v2 before the
successful native load and show that the replacement fails on the changed call
order. Also prove the recorded-call checks used to retire the v1 version and
cleanup greps detect their corresponding omissions. Restore the fixture, pass
the replacement checks, then remove the analyzer and overlapping tests. Run:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats
make test_source
```

These are local source checks of orchestration with a stub. They do not prove
real image behavior, a successful CI run, or publication.

## Documentation and delivery

Update `CONTRIBUTING.md` and the affected derived wiki pages in the
implementation change. Search every wiki `## Source map` for changed and removed
paths, repair affected claims and citations, preserve historical records, and
set `updated:` to the edit date on each changed page.

After integration, identify the actual default branch and verify the outcome
on its integrated commit. Record the outcome, commit, files, checks, and
results. Mark RM-007 delivered only after this gate passes; otherwise retain
the prior status and document what is missing. Refresh the roadmap summary.
Run the full `repo-wiki-superpowers` audit with the `personal-repo-wiki`
roadmap checks and `llm-wiki` if available. Report findings by page and line,
fix drift, and recheck. Report the next eligible project's title, rationale,
and copyable `Roadmap ID = RM-…` line, or explain the blocker. Stop before
designing or starting that project.

## Wiki context used

- The [wiki index](../../wiki/README.md) locates the relevant pages; the
  [roadmap](../../wiki/roadmap.md#rm-007) identifies RM-007 as next, with no
  prerequisite and with RM-008 following it.
- [Repo map](../../wiki/repo-map.md) and [testing](../../wiki/testing.md) locate
  the assertions, fixtures, and explicit source gate.
- [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md)
  explain the base prerequisite and the distinction between local image checks
  and publication. [Open questions](../../wiki/open-questions.md) provides
  historical publication evidence only.
- The standalone `wiki-context` and `llm-wiki` skills could not be loaded.
  `repo-wiki-superpowers` supplies the corresponding context and audit workflows.

## Source-grounding notes

- **Confirmed:** The [Makefile](../../../Makefile) defines the matrix and
  cleanup behavior. The [verifier](../../../scripts/verify-opencode2.sh)
  reads the pin relative to its own path and uses the inspected ID. The
  [fixture](../../../tests/test_helper/image-build.bash) already uses a checkout
  with spaces and the [stub](../../../tests/test_helper/image-docker.py)
  records original argument vectors before simulating outcomes. The
  [OpenCode suite](../../../tests/test-opencode-support.bats) has separate
  build projection and verifier-order checks; the
  [helper tests at `9da8be3`](https://github.com/cwimmer/devcontainer/blob/9da8be3f85ee30b7fc18f27348a5232e7c05fe88/tests/test_opencode_helpers.py) also call the stub
  directly. The [source runner](../../../tests/run-source-tests.sh) and
  [selection contract at `9da8be3`](https://github.com/cwimmer/devcontainer/blob/9da8be3f85ee30b7fc18f27348a5232e7c05fe88/tests/test_validation_contracts.py) include the
  OpenCode suite. At baseline `9da8be3`, it passed all 96 BATS cases and both
  Ruff checks.
- **Inferred:** Complete ordered traces can replace projections and separate
  failure predicates while retaining scenario coverage. jq and Bash suffice;
  this change needs no Go helper.
- **Still to verify:** The replacement's behavior against disposable
  regressions, the final source checks, and the delivery gate on the actual
  default branch. The baseline provides no new image, CI, or publication
  evidence.
