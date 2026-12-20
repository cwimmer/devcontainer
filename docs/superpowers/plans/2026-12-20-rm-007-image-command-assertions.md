# RM-007: Simplify Image Command Assertions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Python Docker log analyzer while protecting the image identity, order, and failure behavior of all six Make image targets and the v2 verifier.

**Architecture:** Run the real recipes and verifier in the existing disposable fixture against the existing Docker stub. Build independent expectations as JSONL argument vectors in BATS, validate both logs, and compare the entire ordered trace or the exact expected prefix through a failure.

**Tech Stack:** BATS, Bash, jq, GNU Make, existing test fixtures and CLI tools.

**Spec:** [Approved RM-007 design](../specs/2026-12-20-rm-007-image-command-assertions-design.md), revised at `97d0a31`.

## Global Constraints

- Keep `tests/test_helper/image-docker.py`, its full-validation consumers,
  production recipes and scripts, CI, and downstream Python and tools unchanged.
- Add no Python code or fixtures. Run no real Docker or image builds. Leave other
  roadmap projects out of this change.
- Keep the explicit matrix for `x86_64`, `arm64`, and `aarch64` and at least one
  successful v2 invocation without a `HOST_ARCH` override.
- Keep the existing registered OpenCode suite. If a separate suite proves
  necessary, update `tests/run-source-tests.sh` and its selection check in
  `tests/test_validation_contracts.py` together.
- Demonstrate surviving coverage before removal. Preserve unrelated work and
  follow `AGENTS.md`, including Conventional Commits.

## Review Focus

- A wrong default architecture can leave every explicit override green; require the no-override probe to fail independently (Task 2).
- An ignored extra Docker call can leave a command successful or preserve its expected failure status; compare the entire trace, including the absence of a suffix (Task 2).
- Invalid UTF-8 can be replaced by jq, and multiple JSON values can be accepted by stream parsing; reject both at the physical-record boundary (Task 1).
- The stub must reject the runtime runner path in a decoy argument, a trailing argument on the real command, and an unsupported runner; invoke the unchanged stub directly (Task 1).
- Matching version output from a failed command must not pass verification; assert the failure stage and exact trace (Task 2).

---

## File map

| Paths | Responsibility |
| --- | --- |
| `tests/test_helper/image-build.bash` | Existing stub fixture; add the shared JSONL trace comparison. |
| `tests/test-opencode-support.bats` | Expected vectors and offline Make, verifier, log, and direct-stub cases. |
| `tests/test_helper/image_assertions.py`, `tests/test_opencode_helpers.py` | Delete the analyzer and retire only the replaced image-related tests and unused imports/constants. |
| `CONTRIBUTING.md`, `docs/wiki/{testing,repo-map,architecture,operations,roadmap}.md` | Update affected guidance and source citations; record delivery or gaps. Inspect all wiki pages for affected claims before deciding which to edit. |

## Before implementation

- [ ] After plan approval, check the index and commit only this plan by path as
  `docs: plan RM-007 image command assertions`. Use the selected execution skill
  and `using-git-worktrees` to isolate implementation. Carry the approved spec
  and plan into the worktree without undoing unrelated work.
- [ ] Confirm RM-007 is still next and eligible. Run the existing suite through
  `bash tests/run-bats.sh tests/test-opencode-support.bats` and record the
  baseline. Resolve any failure before editing tests.

### Task 1: Verify recorded arguments and preserve the direct stub contract

**Files:** Modify `tests/test_helper/image-build.bash` and
`tests/test-opencode-support.bats`. Leave the old analyzer and its callers active.

**Interfaces:** Keep `setup_image_build` and its `IMAGE_REPO`, `IMAGE_LOG`, and
stand-in `docker` on `PATH`. Add `assert_image_trace EXPECTED_JSONL_FILE`, which
compares with `$IMAGE_LOG`, returning `0` only for valid, equal ordered traces.
In the suite, `image_call ARG...` writes one expected JSONL argument vector
using jq positional strings; it never runs the command.

- [ ] Add `image trace rejects invalid JSONL and incorrect calls`. Assert that an
  empty file matches an empty expected trace and that one valid spaced vector
  matches itself. After a valid first record, try a blank line, `not-json`,
  `{}`, `[]`, `[""]`, `["run",1]`, adjacent arrays on one line, a split record,
  and a quoted string containing a raw `\377` byte. Require failure with a
  record diagnostic (or a UTF-8 diagnostic for invalid bytes). Separately replace
  a valid build with `["buildx","build","--tag"]` or a missing `--platform`
  operand; append an unknown call; and split a spaced argument. Require a trace
  mismatch for these valid JSONL inputs.
- [ ] Add `image Docker stub records the runtime suite and rejects decoys`.
  Define one valid argument vector: `run --rm -e ASDF_BATS_VERSION=1.14.0 -v`
  followed by the single argument `/copied repo:/repo`, then `-w /repo/tests`
  and `ghcr.io/cwimmer/devcontainer:latest bash /repo/tests/run-image-tests.sh`.
  Require exit `0` with no injected status and exit `17` with
  `IMAGE_BATS_STATUS=17` for the same vector. With no injected status, require
  rejection of each of these vectors:

  | Case | Invocation |
  | --- | --- |
  | Environment decoy | `run --rm -e TEST=/repo/tests/run-image-tests.sh ghcr.io/cwimmer/devcontainer:latest not-a-command` |
  | Mount decoy | `run --rm -v /repo/tests/run-image-tests.sh:/data ghcr.io/cwimmer/devcontainer:latest not-a-command` |
  | Unexpected argument | The valid vector with `unexpected.bats` appended after `/repo/tests/run-image-tests.sh`. |
  | Unsupported runner | The valid vector with `bash /repo/tests/run-bats.sh` replacing `bash /repo/tests/run-image-tests.sh`. |

  Reset the log before each of the six invocations and require it to contain
  exactly the original argument vector, even on failure. These decoys replace
  the two legacy `run-bats.sh` option-value fixtures. Keep `image-docker.py`
  unchanged.
- [ ] Run the two new cases with provisioned BATS and `--filter 'image trace rejects|image Docker stub records'`.
  Require failure at the missing comparison helper, not at fixture setup.
  For filtered runs, resolve `environment=$(python3 tests/test_helper/test_environment.py check)`
  and invoke `"$environment/bats/bin/bats"` with the provisioned BATS and venv on
  `PATH` and `DEVCONTAINER_BATS_LIB_PATH="$environment"`. The public wrapper has
  no filter option.
- [ ] Implement the helper. Validate UTF-8 without permitting jq's replacement
  of invalid bytes; follow the existing byte-round-trip approach in
  [the devcontainer suite](../../../tests/test-devcontainer-support.bats).
  Read the JSONL as text; parse each physical line as one JSON value, with no
  skipped blank lines. Require nonempty arrays of nonempty strings, keep record
  numbers in diagnostics, and report expected and actual traces on inequality.
  Keep the parser and comparator shared rather than adding scenario modes.
- [ ] Rerun the two filtered cases and require both to pass. Run `git diff --check`
  and commit only the additive helper and cases as `test: validate recorded Docker argument arrays`.

### Task 2: Prove and adopt complete Make and verifier traces

**Files:** Modify `tests/test-opencode-support.bats`,
`tests/test_helper/image-build.bash`, `tests/test_opencode_helpers.py`,
`CONTRIBUTING.md`, and affected wiki pages. Delete `tests/test_helper/image_assertions.py`
only after proof.

**Interfaces:** Use `image_call ARG...` and `assert_image_trace EXPECTED_JSONL_FILE`
from Task 1. In BATS, `expected_make_image_calls TARGET NATIVE_PLATFORM` writes
the success trace to stdout; `expected_v2_verifier_calls IMAGE_REF IMAGE_ID`
writes the three-command verifier suffix. Keep the fixture-controlled image ID
in one place and pass the same ID to the stub and the expected verifier vectors.
For failures, write a success trace to a file, take the expected prefix with
`head -n`, and compare that prefix with the entire actual log.

- [ ] Add `image traces cover all six Make targets` and
  `image trace selects the detected host platform`. Assert Make exit `0` and
  full trace equality for every explicit target/architecture pair in the
  [spec matrix](../specs/2026-12-20-rm-007-image-command-assertions-design.md#scenarios-and-test-dispositions).
  For the second case run `test_native_opencode2` without passing `HOST_ARCH` and
  compute the expected platform from a direct `uname -m`, mapping `arm64` and
  `aarch64` to `linux/arm64` and otherwise to `linux/amd64`. Ensure no inherited
  Make override affects that run. Before adding the expected trace functions,
  verify the filtered cases fail at the missing functions.
- [ ] Implement the expected trace functions as literal vectors and reuse only
  commands common to targets. Start with `buildx inspect builder`, `buildx use builder`,
  and `buildx inspect --bootstrap`. Follow the spec matrix for exact tag, platform,
  `--load`, `--pull`, Dockerfile, and `.` context. Use the base's metadata, BATS,
  and gh calls from [the recipes](../../../Makefile) and the suite argv with
  `ASDF_BATS_VERSION` from the fixture pin, `"$IMAGE_REPO:/repo"` as one argument,
  `-w /repo/tests`, the `latest` tag, and `bash /repo/tests/run-image-tests.sh`.
  Require the `opencode` tag for v1 metadata and version, and for v2 inspect the
  `opencode2` tag using `{{.Id}}`, then run metadata and version with
  `--rm --pull=never` against the inspected ID. Do not generate any expected
  command from a Make dry run or the actual Docker log.
- [ ] Add `image traces stop at the failing Make call`. For each target inject
  `IMAGE_BATS_STATUS=17` and require `Error 17`; the log must end with the base
  suite (9 calls for multi-platform, 8 for native). For both v2 targets inject
  `base-build` (4 calls) and `v2-native-build` (11 for multi-platform, 9 for
  native); for `test_opencode2` also inject `v2-multi-build` (10). For both v1
  targets inject `v1-build` (10 for multi-platform, 9 for native). Require
  nonzero Make status, the matching stub failure diagnostic, and the exact
  prefix including the failed attempt. On `test_native_opencode2`, retain
  Make-to-verifier failure checks for `missing-image` (10 calls), `version`
  (12), and mismatch (12); assert each verifier diagnostic and Make failure.
- [ ] Cover direct verifier success and failure with the same exact traces.
  Keep the changed `2.8.14` pin, raw or prefixed version outputs, and execution
  outside the checkout with spaces. Require status `2`, `Usage:`, and zero calls
  for missing, empty, or extra image arguments. Require status `1` for missing
  Dockerfile or absent, empty, or duplicate pin (zero calls), missing image or
  invalid ID (inspect only), failed metadata (inspect plus metadata), and
  failed version with matching output, empty output, or mismatch (all three
  calls). Require the corresponding diagnostic; set `IMAGE_VERSION_STATUS=9`
  with matching output to prove the exit status matters.
- [ ] Assert complete traces for builder fallback and cleanup. Insert
  `buildx create --name builder` immediately after builder inspect for the
  `builder-inspect` fallback, followed by use, bootstrap and the unchanged target
  trace. For `builder-create`, require the documented stub diagnostic, nonzero
  Make status and only inspect and create. For `clean` without `-k`, assert the
  exact four removals in recipe order, exit `0`, and the appropriate injected
  failure diagnostic in each of `IMAGE_FAIL=remove-builder` and `IMAGE_FAIL=remove`.
- [ ] Run the new cases against the original fixture while the old checks are
  still present. Then run the named replacement cases against a disposable
  source copy containing current BATS/helper edits, changing only that copy's
  Makefile. Use provisioned BATS as in Task 1, with the source runner's
  `deny-external.sh` guard on `PATH` for Docker, curl, and wget behind the fixture
  stub; require no guard records. Run one mutation at a time:
  1. Change only `HOST_ARCH:=` to the architecture that selects the opposite
     platform on the current host. Run both explicit and no-override cases
     against that copy: the explicit matrix must pass; the no-override case
     must fail at the v2 native build's `--platform` comparison.
  2. Move the `test_opencode2` verifier ahead of its native `--load`. Make with
     the stub must succeed; the new matrix must fail on call order.
  3. Omit v1 `opencode --version` and, separately, omit the `opencode` image
     removal. Require failure at the corresponding replacement trace.
  4. In the runtime suite failure scenario, add an ignored Docker call in a
     failure branch while preserving exit `17`. Require the nonzero status and
     `Error 17` assertions to pass, then the trace assertion to reject the extra
     call. This probes the failure suffix check independently of exit status.
- [ ] Restore the disposable fixture and rerun the replacement checks to green.
  Record the mutation and restored results. Then retire the overlapping BATS
  cases and greps covered above (including the two v1 target availability
  checks), the analyzer-only Bash wrappers, the analyzer, and only the replaced
  `ImageAssertionsTests` and `ImageAssertionsAdditionalTests` classes and their
  unused imports/constants. Retain updater, workflow, full-validation and
  unrelated wrapper tests. Check that no live `image_assertions.py` reference
  remains. Historical design references stay intact.
- [ ] Update `CONTRIBUTING.md` and search every wiki `## Source map` for changed
  or removed paths. Correct affected live claims and citations, particularly the
  deleted analyzer entry in `repo-map.md`; preserve history and date each
  changed page. Leave RM-007's status and readiness unchanged until the delivery
  check. `tests/run-source-tests.sh` and the Python selection check already
  include the suite.
- [ ] Run `bash tests/run-bats.sh tests/test-opencode-support.bats`,
  `make test_source`, and `git diff --check`; require exit `0` and record the
  test counts. Commit the migration and guide/wiki updates together as
  `test: replace Python image assertions with BATS and jq`.

## Review, integration, and delivery

- [ ] Review the whole implementation against the approved spec and mutation
  results; fix findings and reverify. Use `finishing-a-development-branch` and
  obtain integration approval. Identify the actual default branch independently
  using `git ls-remote --symref origin HEAD` or GitHub repository metadata.
- [ ] Inspect the integrated commit and files on the actual default branch and
  run the focused BATS command and `make test_source` from that exact tree.
  Record the commit, files, local checks and results, including the disposable
  probes; distinguish this evidence from image, CI, and publication evidence.
  Only after passing this gate mark RM-007 delivered; otherwise retain `planned`
  and record the gap. Refresh the roadmap summary either way.
- [ ] Run the full repo-wiki-superpowers audit with personal-repo-wiki roadmap
  checks and llm-wiki if available; otherwise disclose the existing fallback.
  Check page contradictions, stale claims, Source map drift against Git history
  and the working tree, links, orphans, index, frontmatter and required sections,
  and roadmap IDs, fields, authority, basis and delivery evidence. Report
  findings by page and line before fixing. Fix drift, date changed pages,
  recheck, and commit evidence and fixes by path.
- [ ] From the updated roadmap, report the next eligible project's title and
  rationale and a copyable `Roadmap ID = RM-…`, or explain the blocker. Stop
  before designing, planning or starting that project.
