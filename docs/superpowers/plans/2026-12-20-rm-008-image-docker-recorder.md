# RM-008: Replace the Image Docker Stub Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the OpenCode source suite's Python Docker stub with a Bash recorder while keeping all six Make image targets and the standalone v2 verifier testable offline.

**Architecture:** Install a fail-closed executable as `docker` in the existing disposable fixture. Record argv before matching complete vectors, and continue comparing those records against independently constructed expectations in BATS.

**Tech Stack:** BATS, Bash, jq, GNU Make, and existing CLI tools.

**Spec:** [Approved RM-008 design](../specs/2026-12-20-rm-008-image-docker-recorder-design.md) (`c8b57f4`).

## Global Constraints

- Change only the Docker fixture used by `tests/test-opencode-support.bats`. Keep
  `tests/test_helper/image-docker.py`, `FullValidationTests`, and
  `FullValidationFixtureIsolationTests` for the existing full-validation path.
- Leave production Make recipes, `scripts/verify-opencode2.sh`, the native CI
  recorder, and downstream Python and Python-based tools unchanged. Add no
  Python code, inline scripts, or fixtures.
- Never reach real Docker. Keep the source runner's denial guard behind the
  fixture. The recorder must not invoke another Docker, run container commands,
  or evaluate shell snippets.
- Record each call once before matching, including rejected and injected
  failures. Only recognized vectors succeed. Keep expected traces independent.
- Preserve the six targets on `x86_64`, `arm64`, and `aarch64`, default host
  detection, the standalone verifier, builder fallback, and best-effort cleanup.
  `IMAGE_BATS_STATUS=17` returns `17` from the recorder; all six Make invocations
  fail with the suite as their last Docker call.
- Keep the existing registered suite. If a new suite is needed, update
  `tests/run-source-tests.sh` and the selection checks in
  `tests/test_validation_contracts.py` together. Show surviving coverage before
  retiring any overlap; no retirements are planned.
- Follow [AGENTS.md](../../../AGENTS.md), preserve unrelated work, and use
  Conventional Commits. Leave the checkout usable without RM-009.

## Review Focus

- Missing arguments versus an empty argument: record `[]` and an explicit `""` without treating either call as valid (Task 1).
- Literal newlines, quotes, spaces and leading flags: preserve them in one physical JSONL record (Task 1).
- An extra valid-looking Docker option on the runtime suite: reject it even with `IMAGE_BATS_STATUS=17` (Task 1).
- A valid-looking ID other than the configured inspect result: reject the v2 runtime check on it (Task 1).
- A log that cannot be opened: fail a normally successful vector without dispatching it (Task 1).

---

## File map

| Path | Responsibility |
| --- | --- |
| `tests/test_helper/image-docker.bash` | New executable: JSONL logging, strict matching, and fixture outcomes. |
| `tests/test_helper/image-build.bash` | Install the executable; preserve fixture isolation and the trace comparator. |
| `tests/test-opencode-support.bats` | Add focused recorder checks, adapt the direct runtime vector to the fixture, retain independent orchestration tests. |
| `CONTRIBUTING.md`, `docs/wiki/` | Update source testing guidance and affected source maps; audit and record delivery evidence or gaps. |

## Phase: Controller workflow

### Prerequisites — before Task 1

- [ ] After plan approval, commit only this plan by path as
  `docs: plan RM-008 image Docker recorder`. Use the selected execution skill
  and `using-git-worktrees` to isolate the work. Check status and recent
  history; preserve `114c55a` and any other unrelated work.
- [ ] Confirm RM-008 is still next and eligible. Run
  `bash tests/run-bats.sh tests/test-opencode-support.bats` on the unchanged
  worktree. Require zero failures and record its exit status and case count.

### Review, integration, and delivery — controller only

Begin after all numbered implementation tasks and their verification are complete.

- [ ] Complete the execution method's normal Superpowers whole-branch review.
  Resolve material findings on the feature branch and rerun the focused and
  full source checks before proceeding.
- [ ] Invoke `finishing-a-development-branch` and obtain the owner's integration
  decision. Confirm the repository's actual default branch from GitHub metadata
  or the remote symbolic HEAD; do not assume local `main` proves the target.
  Preserve unrelated commits and follow the approved integration method.
- [ ] After integration, inspect the actual integrated commit on the confirmed
  default branch and its fixture, scenario, and documentation paths. In a clean
  checkout at that commit, run
  `bash tests/run-bats.sh tests/test-opencode-support.bats` and `make test_source`.
  Record exit statuses, counts, and the named Python full-validation results.
  These are local source checks, with no new image, CI, or publication evidence.
- [ ] Record the outcome, integrated commit, files, checks and results in the
  RM-008 entry. Only mark `delivered` if the gate passes; otherwise retain
  `planned` and record the blocker. Refresh the BATS-first summary and set the
  changed wiki pages' `updated:` dates. Recheck the full wiki and roadmap
  entries, reporting findings and fixes by page and line. Commit only the
  evidence update as `docs: record RM-008 verification and roadmap status`.
- [ ] From the refreshed roadmap, report the next eligible project's title,
  rationale, and copyable `Roadmap ID = RM-…` line, or explain the blocker.
  Stop without designing, planning, or starting that project.

---

### Task 1: Add the recorder and cut the OpenCode fixture over

**Files:** Create `tests/test_helper/image-docker.bash`; modify
`tests/test_helper/image-build.bash`, `tests/test-opencode-support.bats`,
`CONTRIBUTING.md`, and the affected wiki pages.

**Interfaces:** `setup_image_build` exports `IMAGE_REPO`, `IMAGE_LOG`, and
`IMAGE_BIN`, and puts `$IMAGE_BIN/docker` first on `PATH`. `docker ARG...`
appends one JSON array to `IMAGE_LOG` and returns an operation-specific status.
Keep the existing `IMAGE_FAIL`, `IMAGE_ID`, `IMAGE_VERSION_OUTPUT`,
`IMAGE_VERSION_STATUS`, and `IMAGE_BATS_STATUS` controls. Leave
`assert_image_trace EXPECTED_JSONL_FILE` and the BATS expected trace builders
independent of the executable.

- [ ] Add `image Docker recorder rejects incomplete inspect calls` to the
  existing suite, ahead of the other new checks. Use the installed fixture by
  absolute path so this probe cannot fall through to real Docker:

  ```bash
  setup_image_build
  run "$IMAGE_BIN/docker" image inspect --format
  assert_failure 1
  [[ "$(wc -l < "$IMAGE_LOG")" -eq 1 ]]
  jq -e -s '. == [["image","inspect","--format"]]' "$IMAGE_LOG"
  ```

- [ ] Run just that case with provisioned BATS and the old wrapper still in
  place. The wrapper `tests/run-bats.sh` does not take a filter, so use
  provisioned BATS directly for this absolute-path-only probe:

  ```bash
  environment=$(python3 tests/test_helper/test_environment.py check) &&
  PATH="$environment/venv/bin:$environment/bats/bin:$PATH" \
    BATS_LIB_PATH="$environment" DEVCONTAINER_BATS_LIB_PATH="$environment" \
    "$environment/bats/bin/bats" --filter '^image Docker recorder rejects incomplete inspect calls$' \
    tests/test-opencode-support.bats
  ```

  Require exactly one failing case with recorder status `0` where `1` was
  expected. Record that result. This uses the existing Python setup checker;
  it adds no Python code.

- [ ] Extend `image Docker stub records the runtime suite and rejects decoys`.
  In its valid prefix, read `BATS_VERSION` from the fixture `Dockerfile` and use
  `"$IMAGE_REPO:/repo"` as the single mount argument. Preserve the existing
  success, `17`, environment/mount decoy, alternate runner, and trailing
  argument checks. For `--pull=never` inserted immediately after `--rm`, require
  exit `1` even with `IMAGE_BATS_STATUS=17`. For each, clear the log before the
  attempt and compare the complete record as before.
- [ ] Add one grouped recorder boundary case in the same suite. Invoke
  `"$IMAGE_BIN/docker"` directly. For each rejected vector reset the log and
  assert exit `1`, exactly one physical line, and exact decoded argv. Use
  literal expected arrays in the jq assertions:

  | Input vector | Assertion on the slurped log |
  | --- | --- |
  | No arguments | `. == [[]]` |
  | `image inspect --format '{{.Id}}' ''` | `. == [["image","inspect","--format","{{.Id}}",""]]` |
  | `buildx build --tag` | `. == [["buildx","build","--tag"]]` |
  | `rmi --unexpected` and one argument consisting of `space "quote"` then newline then `next` | `. == [["rmi","--unexpected","space \"quote\"\nnext"]]` |
  | `run --rm --pull=never WRONG_ID opencode --version` with `IMAGE_ID="$TRACE_IMAGE_ID"` | Compare with `[["run","--rm","--pull=never",$wrong,"opencode","--version"]]`; pass `WRONG_ID` as `--arg wrong` and set it to `sha256:` followed by 64 `b` characters. |

  Clear the normal log. Run a valid inspect by absolute fixture path with
  `IMAGE_ID="$TRACE_IMAGE_ID"`. Require success and the configured ID as
  output. Save the normal log, then repeat the same call with `IMAGE_LOG`
  pointing to the fixture directory. Require failure, no configured ID in the
  output, and a byte-for-byte unchanged normal log:

  ```bash
  : > "$IMAGE_LOG"
  local saved_log="$BATS_TEST_TMPDIR/inspect-success.jsonl"
  local -a inspect_args=(image inspect --format '{{.Id}}' example/opencode-v2:logging)
  run env IMAGE_ID="$TRACE_IMAGE_ID" "$IMAGE_BIN/docker" "${inspect_args[@]}"
  assert_success
  assert_output "$TRACE_IMAGE_ID"
  cp -- "$IMAGE_LOG" "$saved_log"

  run env IMAGE_ID="$TRACE_IMAGE_ID" IMAGE_LOG="$IMAGE_REPO" \
    "$IMAGE_BIN/docker" "${inspect_args[@]}"
  assert_failure
  refute_output --partial "$TRACE_IMAGE_ID"
  cmp -- "$saved_log" "$IMAGE_LOG"
  ```
- [ ] Implement the executable. Encode once with
  `jq -cn --args '$ARGS.positional' -- "$@"`, append one line to `IMAGE_LOG`,
  and propagate a write failure before dispatch. Match argument counts and
  values in their actual positions; no `$*`, `eval`, or Docker fallback.
  Use the exact vectors from the [Makefile](../../../Makefile#L1-L87) and
  [verifier](../../../scripts/verify-opencode2.sh#L43-L70) as the source of
  supported operations. Keep separate matches for base, v1, and v2 build forms
  and their existing injected failure names. Read the fixture pin for the BATS
  environment operand and require the exact mount, working directory, tag and
  runner operands. Keep the old stub's default ID, version simulation, failure
  controls and diagnostics that the BATS suite asserts. Preserve unset versus
  explicitly empty overrides. Recognize the v2 runtime commands only for the
  configured ID; the standalone inspect reference is supplied by the caller.
- [ ] In `setup_image_build`, replace the Python copy/wrapper with
  `install -m 0755 -- "$REPO_ROOT/tests/test_helper/image-docker.bash" "$IMAGE_BIN/docker"`
  and return failure if installation fails. Export the fixture path only after
  installation. Keep the environment resets and comparator. Set the
  recorder's executable bit and verify staged mode `100755` before committing.
- [ ] Rerun the isolated inspect probe and require one passing case. Then run
  `bash tests/run-bats.sh tests/test-opencode-support.bats` and require zero
  failures. Inspect the output for the direct cases, the six-target success and
  status-17 matrices, all failure prefixes, builder and cleanup, and the
  standalone verifier. Record the results, including the prior red outcome.
- [ ] Update `CONTRIBUTING.md#source-testing`; grep changed paths in every
  wiki `## Source map`, then check the associated claims. In particular, update
  `testing.md`, `repo-map.md`, and `roadmap.md` to distinguish the new OpenCode
  recorder from the retained Python full-validation stub. Check `operations.md`
  and `architecture.md` for relevant claims. Link the spec, plan, and recorder
  in the roadmap source map. Keep RM-008 `planned` until Task 2 and set every
  changed wiki page's `updated:` to the edit date.
- [ ] Run the full `repo-wiki-superpowers` audit plus the `personal-repo-wiki`
  roadmap checks. Compare every source map against tracked and local changes;
  inspect actual claims, links, index, frontmatter, and roadmap authority and
  delivery evidence. Report findings by page and line before correcting drift,
  then recheck the fixes.
- [ ] Run `make test_source` and require zero failures, including all methods
  of `FullValidationTests` and `FullValidationFixtureIsolationTests`. Run
  `git diff --check`. Record the focused and full command results with case
  counts, and commit only the reviewed scope as
  `test: replace the OpenCode image Docker stub with Bash`.
