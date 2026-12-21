# RM-010: Check Runner.Server Package Identity with jq Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Use a shared offline-tested package gate to reject an invalid Runner.Server install before the built-image startup check.

**Architecture:** Load one Bash/jq function in the source fixture suite and the base runtime suite. Assert package validity and Python startup success separately in the same built-image case, reusing the existing startup probe.

**Tech Stack:** BATS, Bash, jq, GNU coreutils, the existing Python startup probe, and Docker Buildx.

**Spec:** [Approved RM-010 design](../specs/2026-12-21-rm-010-runner-server-package-design.md).

## Global Constraints

- Follow [AGENTS.md](../../../AGENTS.md). Use local fixtures and existing tools; keep source checks offline after setup.
- Keep the Dockerfile's installation checks, release pin, package layout, updater, image entry points, and CI policy. Keep the Python runtime and downstream tools.
- Add no Python code or fixtures; remove only the Python package checks and their tests. Narrow the existing Python entry point as approved. Preserve all eight startup tests, process management, and HTTP behavior. Leave RM-011 and RM-019 out of scope.
- Require a nonempty version and accept only `x64` or `arm64`. Verify package identity and the installed apphost before any startup attempt. Keep a failing startup visible through `tests/run-image-tests.sh`.
- Prove replacement coverage before retiring overlapping checks. Register the new source suite and extend its existing selection regression together.
- Use the [wiki index](../../wiki/README.md), [roadmap](../../wiki/roadmap.md#rm-010), [testing](../../wiki/testing.md), [architecture](../../wiki/architecture.md), and [repo map](../../wiki/repo-map.md) as maps to source. Follow both wiki skills for updates, audit, and delivery.

## Review Focus

- Malformed UTF-8, non-JSON numerals, and extra JSON documents must fail even if package identity would otherwise match (Task 1).
- Legitimate Unicode, quoted numeric strings, and extra unrelated libraries must not invalidate an otherwise valid package (Task 1).
- A wrong executable can be first on `PATH` even when the correct symlink is available later; reject it without invoking either executable (Task 1).
- A required runtime filename occupied by a directory is still missing as a file (Task 1).
- An early-exiting apphost can pass package validation; failure must propagate through the actual BATS case and image runner (Task 2).

---

## File map

| Path | Responsibility |
| --- | --- |
| `tests/test_helper/runner-server-package.bash` | Shared jq manifest check, required files, and canonical apphost lookup. |
| `tests/test-runner-server-support.bats` | Disposable packages and offline acceptance and rejection cases. |
| `tests/run-source-tests.sh`, `tests/test_validation_contracts.py` | Explicitly select the new source suite and assert selection. |
| `tests/runtime/test-base-runtime.bats` | Ordered package and startup assertions using the image installation. |
| `tests/test_helper/runner_server_runtime.py`, `tests/test_runner_server_runtime.py` | Retain startup behavior and its tests; remove superseded package code and test class. |
| `tests/test-opencode-support.bats` | Retire the Runner.Server runtime wiring grep after image probes; retain recipe and consumer checks. |
| `CONTRIBUTING.md`, affected `docs/wiki/` pages | Describe the test entry points, record verified outcomes, and reconcile affected source maps. |

## Before Task 1

- [ ] After plan approval, recheck the actual default branch with `git ls-remote --symref origin HEAD` and confirm RM-010 is still next. In the original checkout, inspect staged changes and record the approved design and plan **before** creating the execution worktree. Stage and commit only these two paths:

  ```bash
  spec=docs/superpowers/specs/2026-12-21-rm-010-runner-server-package-design.md
  plan=docs/superpowers/plans/2026-12-21-rm-010-runner-server-package.md
  git add -- "$spec" "$plan"
  git commit --only -m "docs: specify and plan RM-010 package validation" -- "$spec" "$plan"
  docs_commit=$(git rev-parse HEAD)
  ```

  Inspect `git show --stat "$docs_commit"` and confirm that only the two documents were committed. Compare the original checkout's diff and staged state for `Dockerfile` and `Dockerfile.OpenCode2` before and after; do not stage, discard, or incorporate those pin edits.
- [ ] Use the selected execution skill and `using-git-worktrees` to set up the execution worktree after recording the docs. In the new checkout, require `git merge-base --is-ancestor "$docs_commit" HEAD`, `git ls-files --error-unmatch -- "$spec" "$plan"`, and `git diff --exit-code "$docs_commit" HEAD -- "$spec" "$plan"`. Verify the working tree is clean and uses the committed Dockerfile pins before running tests.
- [ ] On the unchanged execution checkout, verify the warm test environment with `python3 tests/test_helper/test_environment.py check`, then run `make test_source` as the baseline. Record results; if tooling needs setup, use the repository's existing setup commands before repeating offline.

### Task 1: Prove and register the shared offline package gate

**Files:** Create `tests/test-runner-server-support.bats` and `tests/test_helper/runner-server-package.bash`. Modify `tests/run-source-tests.sh` and `tests/test_validation_contracts.py`. Retain the existing Python package checks and tests during this task.

**Interfaces:** `verify_runner_server_package INSTALL_DIR VERSION RUNTIME_ARCH` is a Bash function callable via BATS `load` or Bash `source`. Returns zero on success, nonzero with a diagnostic on stderr on failure, and never starts the apphost. `PATH` supplies the command lookup. The manifest is `$INSTALL_DIR/Runner.Server.deps.json`.

- [ ] Write the following cases using `test_helper/common`, `load_bats_helpers`, and a fresh `$BATS_TEST_TMPDIR` fixture per case. Put the package in `package with spaces`, with one `Runner.Server` symlink in a fixture `bin` on `PATH`. Use executable shell apphosts that record execution to a fixture marker; checking a package must leave the marker absent. Construct the manifest with jq and mutate one condition at a time from a valid baseline.

  | BATS case | Assertions |
  | --- | --- |
  | `Runner.Server accepts both release architectures and changed pins` | `assert_success` for `3.14.0` and `9.8.7` on `x64` and `arm64`, using `.NETCoreApp,Version=v8.0/linux-<arch>`, the canonical symlink, and an additional unrelated library. Include legitimate Unicode (`café`, `雪`, and U+FFFD as literal UTF-8 bytes) and quoted strings `"01"`, `"+1"`, `".1"`, and `"1."` in otherwise ignored metadata. The invocation marker stays absent. |
  | `Runner.Server rejects invalid expected identity and dependency metadata` | `assert_failure` for empty expected version, unsupported `s390x`, wrong expected pin, mismatched target architecture, wrong target prefix, non-project entry, unreadable or absent manifest, malformed JSON, and two JSON documents with the second valid. Each failure names the relevant version, architecture, project entry, or manifest check. Use a missing manifest to test an open failure without depending on permission checks under root. |
  | `Runner.Server rejects invalid UTF-8 in dependency metadata` | Insert the raw byte `\377` inside a quoted unrelated metadata value with Bash `printf`; keep the project and architecture valid. Require failure naming `Runner.Server.deps.json` and UTF-8, with no invocation marker. |
  | `Runner.Server rejects non-JSON numeral …` (one case per spelling) | In otherwise valid manifests, write `01`, `+1`, `.1`, and `1.` as unquoted values in an unrelated metadata member, one per case. Use raw text substitution or `printf` so jq does not normalize the fixture at generation time. Require failure naming `Runner.Server.deps.json` and invalid JSON numbers or literals, with no invocation marker. |
  | `Runner.Server rejects duplicate project entries` | Add `Runner.Server/9.9.9` alongside `Runner.Server/3.14.0`; require failure naming the project identity check. |
  | `Runner.Server rejects missing or nonexecutable package files` | Remove each required file in turn, then replace `Runner.Server.dll` with a directory and make the apphost mode `0644` in separate probes. Require failure naming the file or executable check. |
  | `Runner.Server rejects absent and shadowed PATH apphosts` | Supply a scoped `PATH` with jq, `cmp`, and `realpath` but no Runner.Server, then put a different executable ahead of the correct symlink. Require a `PATH` diagnostic in each case and no invocation marker. |

- [ ] Before adding the helper, run the new suite with provisioned BATS and require it to fail because the helper cannot load. For filtered runs, use:

  ```bash
  cache=$(python3 tests/test_helper/test_environment.py check)
  DEVCONTAINER_BATS_LIB_PATH="$cache" "$cache/bats/bin/bats" \
    tests/test-runner-server-support.bats
  ```

- [ ] Implement `verify_runner_server_package` in `tests/test_helper/runner-server-package.bash`. Check the version and architecture arguments. Require regular files `Runner.Server`, `Runner.Server.dll`, `Runner.Server.runtimeconfig.json`, `System.Private.CoreLib.dll`, `libcoreclr.so`, `libhostfxr.so`, and `libhostpolicy.so`, plus apphost execute permission.
- [ ] Validate the manifest's raw inputs before examining package identity. Follow [`check_devcontainer`](../../../tests/test-devcontainer-support.bats#L13): compare its bytes with `cmp -s -- "$manifest" <(jq -Rsj . "$manifest")` and reject a mismatch as unreadable or invalid UTF-8. This detects lossy decoding without rejecting a legitimately encoded U+FFFD. Feed the raw manifest to jq (use `jq -ne --rawfile manifest "$manifest"` and the existing `--arg` values). Follow [`document` and `json_scalars`](../../../tests/test_helper/devcontainer-contract.jq#L7): use `fromjson` to require a single JSON object, then mask quoted strings and check raw, unquoted tokens against the existing JSON scalar grammar so jq's permissive numeric spellings fail. Keep these checks local to the Runner.Server helper, without moving the existing devcontainer filter or adding a generic validator.
- [ ] On the parsed manifest, require exactly one `Runner.Server/` library equal to `Runner.Server/$version` with type `project`, and a string runtime target with prefix `.NETCoreApp,Version=` and suffix `/linux-$arch`. Reject invalid types and report actionable errors. Use `command -v` and compare successful `realpath -e --` resolutions of the command and installed apphost; two failed resolutions cannot count as a match. Return explicitly at each failed check so the gate also works under BATS `run`.
- [ ] Add `tests/test-runner-server-support.bats` to the explicit source list and `runner-server` to `SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites`. Run `bash tests/run-bats.sh tests/test-runner-server-support.bats` and the existing selection assertion below. Require both to pass with the six Python package cases still present.

  ```bash
  cache=$(python3 tests/test_helper/test_environment.py check)
  (cd tests && "$cache/venv/bin/python" -m unittest -v \
    test_validation_contracts.SourceRunnerTests.test_source_pipeline_runs_lint_units_and_explicit_source_suites)
  ```

- [ ] In a disposable source copy, make only the project check accept additional `Runner.Server/` entries when the pinned project is present. Run the provisioned BATS command from the copy with `--filter 'rejects duplicate project entries'`. Require failure because the modified gate accepts the duplicate. Restore the original helper in the copy and require that case to pass. In another disposable copy, remove only the new source list entry and require the selection assertion above to fail; restore it and require a pass. Record the outcomes before deleting the old package coverage.
- [ ] Before retiring the Python package verifier, record `jq --version` in the execution environment. In a disposable copy, bypass only the byte round-trip check and run the invalid UTF-8 case; then restore it, bypass only the raw scalar check, and run the malformed numeral case for all four inputs. Use the exact fixture payloads and record what plain jq accepts so the failing regressions are attributable to the missing checks rather than fixture generation. With both guards restored, require rejection of every malformed payload and success for the valid Unicode and numeric-string fixtures. Record the failing and restored results and retain the Python package verifier until these checks pass.
- [ ] Commit only Task 1 paths with `test: verify Runner.Server package identity offline`.

### Task 2: Gate built-image startup and retire superseded checks

**Files:** Modify `tests/runtime/test-base-runtime.bats`, `tests/test_helper/runner_server_runtime.py`, `tests/test_runner_server_runtime.py`, and after the built-image probes, `tests/test-opencode-support.bats`.

**Interfaces:** Consume `verify_runner_server_package INSTALL_DIR VERSION RUNTIME_ARCH`. The existing `python3 tests/test_helper/runner_server_runtime.py EXECUTABLE` entry point now accepts only the checked executable path. `smoke_server(executable)` and `read_connection_data(port, deadline)` retain their current behavior.

- [ ] In the existing Runner.Server base-image case, load `../test_helper/runner-server-package`. Read `RUNNER_SERVER_VERSION` from the checkout's `Dockerfile` through `REPO_ROOT`, map `amd64` to `x64` and `arm64` to `arm64` using `dpkg --print-architecture`, and reject any other result. Use `run verify_runner_server_package /opt/runner-server "$expected" "$arch"` and `assert_success`, then separately `run python3 "$REPO_ROOT/tests/test_helper/runner_server_runtime.py" /opt/runner-server/Runner.Server` and `assert_success`. Keep the case in the existing `tests/run-image-tests.sh` path.
- [ ] Once Task 1 coverage is proven, remove `verify_release`, its CLI lookup and unused imports from the Python helper. Reuse the existing `main` argument/error handling for the executable and keep the startup routines intact. Remove `ReleaseTests` and its unused imports in `tests/test_runner_server_runtime.py`; retain all eight `StartupTests` and their existing fixtures. Run the retained class:

  ```bash
  cache=$(python3 tests/test_helper/test_environment.py check)
  (cd tests && "$cache/venv/bin/python" -m unittest -v test_runner_server_runtime.StartupTests)
  ```

- [ ] Build the native base image from the isolated RM-010 checkout. Use a unique local tag, a working Buildx builder, and the matching daemon platform (`linux/arm64` on an aarch64 daemon, `linux/amd64` on an x86_64 daemon). Record the build command, commit, and image ID. Use the image ID for all probes in a series.

  ```bash
  docker buildx build --load --platform "$platform" --tag "$local_tag" .
  image_id=$(docker image inspect --format '{{.Id}}' "$local_tag")
  bats_version=$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)
  docker run --rm --pull=never --network none \
    -e "ASDF_BATS_VERSION=$bats_version" -v "$PWD:/repo:ro" -w /repo/tests \
    "$image_id" bash /repo/tests/run-image-tests.sh
  ```

- [ ] For each invalid-package probe, run the same image runner with `--network none` and a disposable container. Use an executable shell sentinel at the installed apphost path to log attempted execution to a writable temporary marker. Make one change per run: set the mounted fixture checkout's pin to `9.8.7`, insert an extra `Runner.Server/9.9.9` project into the installed manifest, shadow the installed command with a distinct recording executable earlier on `PATH`, or remove `libhostpolicy.so`. Capture the runner status even when nonzero. Require the Runner.Server case and runner to fail with the specific package diagnostic and the marker to be absent. Leave the real image layers and working checkout intact.
- [ ] In a separate disposable container, keep the matching pin, all files and metadata, and the real `PATH` symlink. Replace only `/opt/runner-server/Runner.Server` with a mode-`0755` shell sentinel that writes the invocation marker, prints `RM-010 startup sentinel`, and exits `23`. `source /repo/tests/test_helper/runner-server-package.bash` and call `verify_runner_server_package` with the mounted pin and resolved architecture; assert zero and no marker before running the image tests. Run `bash /repo/tests/run-image-tests.sh` without filtering, capture its nonzero exit, and require the marker, the Runner.Server `not ok` result, `Runner.Server startup failed: Runner.Server exited during startup`, and the sentinel log. Require the other image cases to pass so the diagnostic isolates startup.
- [ ] Launch a clean container from the same image and repeat the unmodified runner command above. Require every case to pass, including the Runner.Server package gate, real startup, connection-data readiness, and bounded shutdown. Capture this result with the negative probes before retiring the runtime grep.
- [ ] Remove only `Runner.Server runtime check compares the checkout pin and bounds startup` from `tests/test-opencode-support.bats`. Run `bash tests/run-bats.sh tests/test-opencode-support.bats`, `bash tests/run-bats.sh tests/test-runner-server-support.bats`, the selection regression and retained startup suite above, `make test_source`, and the unmodified image runner. Require all cases to pass. A failed build or unavailable platform is a reported evidence gap, never a pass.
- [ ] Commit only Task 2 paths with `test: gate Runner.Server startup on package identity`.

### Task 3: Reconcile and verify documentation

**Files:** Modify `CONTRIBUTING.md` and affected `docs/wiki/` pages, initially `testing.md`, `architecture.md`, `repo-map.md`, and `roadmap.md`; audit the full index for further affected claims.

**Interfaces:** The focused source entry point is `bash tests/run-bats.sh tests/test-runner-server-support.bats`; image verification remains `bash /repo/tests/run-image-tests.sh`. This task ends at the documentation commit. Whole-branch review, integration, and delivery belong to the execution controller.

- [ ] Update the contributor guide with the focused command and the ordered image checks. Grep every wiki `## Source map` against all changed paths, including the Python files whose roles narrowed. Update affected claims and source maps, keep dated evidence scoped to its original commit, and set `updated:` to the edit date on each changed wiki page. Refresh current suite counts while preserving the existing RM-019 gap.
- [ ] Audit the full wiki against the public and personal roadmap checklists: cross-page claims, navigation, links, source maps and committed/current drift, metadata, and roadmap IDs, fields, statuses, basis, and delivery evidence. Report findings by page and line before fixes, correct documentation drift, and recheck. Keep RM-010 at its prior status until the delivery gate passes.
- [ ] Verify documented commands against their entry points, check edited links and anchors, and run `git diff --check`. Commit the documentation with `docs: describe Runner.Server package validation`.

## After all implementation tasks: execution controller only

These steps are not assigned to any implementation task or task implementer.

- [ ] Obtain an independent review of the complete committed branch, including the documentation commit, against the approved spec. Resolve material findings, rerun affected checks, and confirm the fixes with the reviewer before moving to integration.
- [ ] Invoke `finishing-a-development-branch` and obtain the owner's integration approval for the actual default branch. Do not integrate as part of an implementation task or solely because branch checks passed.
- [ ] Integrate only with approval. Reconfirm GitHub's actual default branch and inspect the integrated commit and files there. In a clean checkout of that commit, repeat the focused suites, selection and retained startup checks, and `make test_source`; verify the build and all image probes against that exact revision or inspect durable results tied to it. Do not let a dirty checkout change the pin used for evidence.
- [ ] After verifying the integrated outcome, record the delivery commit, files, commands, results, and image ID/platform; distinguish source, built-image, hosted CI and publication evidence. Mark delivered only after passing that gate. If checks or integration are blocked, retain the prior status and document the specific gap. Refresh the roadmap summary, recheck the roadmap against both wiki skill checklists, and commit evidence by path (`docs: record RM-010 verification and roadmap status`). Return the next eligible title, why it qualifies, and `Roadmap ID = RM-…`, or state what blocks selection. Stop there.
