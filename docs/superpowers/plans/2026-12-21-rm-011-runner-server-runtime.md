# RM-011: Runner.Server Runtime Probe Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Verify the installed Runner.Server's real readiness and graceful shutdown through one offline-built Go probe invoked by BATS.

**Architecture:** The existing Bash/jq package gate runs first in base-image BATS. A standard-library Go command then supervises the checked apphost and performs bounded direct loopback exchanges; the existing Runner.Server source suite exercises the same code against disposable sockets and children.

**Tech Stack:** BATS, Bash, jq, Go 1.22 standard library, Linux, Docker/Buildx.

**Spec:** [Approved RM-011 design](../specs/2026-12-21-rm-011-runner-server-runtime-design.md).

## Global Constraints

- Preserve the Bash/jq gate, Dockerfile installation checks, pins, Make and CI policy, unrelated tests, local changes and downstream Python tooling. Add no Python code or fixtures and do no wider cleanup.
- Use the registered `tests/test-runner-server-support.bats` and existing image runner. No new suite, Go module, third-party dependency, standalone Go gate or online source checks after setup.
- Build and test with the installed native toolchain and Go 1.22 APIs. Disable toolchain/download, workspace/module and cross-build overrides; use `/usr/bin/go` in the base image.
- Launch the checked apphost with `--urls http://127.0.0.1:0`, isolated temporary working directory and environment. Use one HTTP GET per attempt to `/_apis/ConnectionData`; cap the complete response at 1 MiB.
- Use 30 seconds for startup, no more than 2 seconds per absolute HTTP attempt, up to 100 ms between attempts, 5 seconds for graceful shutdown and a separate 5-second wait limit after forced kill. Shorter budgets are internal to tests.
- After requested `SIGTERM`, only normal exit status zero is success. Report phase, exit or request detail and captured logs on failure; reap the child and clean temporary files on every ordinary exit, and report if the final reap limit is exceeded.
- Prove replacements and actual image wiring before retiring Python. Verify the integrated commit on the actual default branch before marking delivered.

## Review Focus

- A response may contain exactly 1 MiB or contain a valid prefix followed by bytes over that limit: accept the exact boundary when valid and reject the overflow (Task 1).
- The last request can start with less than two seconds left: clip the whole attempt to the remaining startup time (Task 1).
- A `503` with ambiguous framing must not trigger retry just because of its status (Task 1).
- The logging process can write the listening line in fragments or print a non-loopback lookalike: dial only once a complete valid announcement is available (Task 2).
- A caller or user Go configuration can force a cross-compile, toolchain download or altered build flags: the BATS entry point must still build and run locally (Task 1).

---

## File map and execution setup

| Path | Responsibility |
| --- | --- |
| `tests/test_helper/runner-server-http.go`, `tests/test_helper/runner-server-http_test.go` | One strictly validated HTTP attempt and wire fixtures. |
| `tests/test_helper/runner-server-probe.go`, `tests/test_helper/runner-server-probe_test.go` | Probe CLI, isolated child supervision, retry loop and lifecycle fixtures. |
| `tests/test_helper/runner-server-go.bash`, `tests/test-runner-server-support.bats` | Offline native Go invocation and source BATS case; preserve all 13 package cases. |
| `tests/runtime/test-base-runtime.bats` | Ordered package assertion and Go build/probe assertions. |
| `tests/test_helper/runner_server_runtime.py`, `tests/test_runner_server_runtime.py` | Retire only after successful replacement probes. |
| `CONTRIBUTING.md`, `docs/wiki/{architecture,repo-map,roadmap,testing}.md` | Current commands, source maps and evidence; inspect the other indexed wiki pages for affected claims. |

- [ ] At execution, use the worktree skill and recheck branch, recent commits, local changes, RM-011 eligibility, native Docker and Go, and offline test prerequisites. Carry the approved spec and plan into the isolated branch; commit those two files by path using `docs: specify and plan RM-011 Runner.Server verification`. Preserve the user's pin-update commit and any subsequent local changes. Run setup separately if necessary, then keep source checks offline. Record the exact baseline used.

### Task 1: Validate one wire response offline

**Files:** Create `tests/test_helper/runner-server-http.go`, `tests/test_helper/runner-server-http_test.go`, `tests/test_helper/runner-server-go.bash`. Modify `tests/test-runner-server-support.bats`.

**Interfaces:** `probeConnectionData(ctx context.Context, port int, requestTimeout time.Duration) (retry bool, err error)` in package `main`. `false, nil` means ready; `true, err` requests a retry; `false, err` is terminal. The caller supplies the overall startup deadline on `ctx` and can cancel it when the child exits. Bash function `runner_server_go GO_COMMAND ARGS...` runs the given local compiler at `REPO_ROOT`.

- [ ] Implement `runner_server_go` in a subshell: anchor it at `REPO_ROOT`, unset inherited target/architecture tuning and `GOFLAGS`, and set `GOENV=off`, `GOTOOLCHAIN=local`, `GO111MODULE=off`, `GOWORK=off`, `GOPROXY=off`, `GOSUMDB=off`, `CGO_ENABLED=0`. Preserve the caller's `PATH` so the installed host Go/asdf shim is available. Missing Go or a compiler error must propagate.
- [ ] Add source BATS case `Runner.Server Go probe regressions pass offline`. Load the Go Bash helper. Invoke `run runner_server_go go test -count=1 -timeout=30s` with the explicit HTTP source and test paths and assert success.
- [ ] Write real TCP fixtures under `TestProbeConnectionData` using IPv4 loopback port zero and a server-side shutdown deadline. Read the GET and assert its exact path and connection-close request. Use `{"instanceId":"fixture","locationServiceData":{"serviceDefinitions":[]}}` as the valid body. Cases and expected results:
  - `valid`: 200 with fixed-length, chunked and valid close-delimited bodies, including empty `serviceDefinitions`; `retry == false && err == nil`.
  - `temporary`: connection refused, immediate EOF, a silent peer past its deadline, and a well-framed 503; `retry == true && err != nil` with a reason. `503` need not contain connection-data JSON.
  - `bad_wire`: redirect (target listener must receive no request), unsolicited `100` before a valid `200`, another non-200/non-503 status, malformed status and header names, duplicate or invalid length, duplicate/unsupported transfer encoding, simultaneous length and transfer encoding, truncated or extra framed data, and `503` with ambiguous length; `retry == false && err != nil`.
  - `bad_json`: invalid UTF-8/JSON, a second JSON document, absent/empty/non-string `instanceId`, and missing, `null` or non-array `serviceDefinitions`; `retry == false && err != nil`.
  - `limits`: valid 1 MiB wire response succeeds; the same response with an extra byte fails. A steadily trickling partial response fails terminally within the request budget plus scheduling slack; in a separate silent-peer case, a startup context shorter than the request budget bounds the attempt. Set proxy variables to a local sentinel and prove a valid request still goes directly to the advertised listener.
- [ ] Add a compile-only `package main` file with the agreed `probeConnectionData` signature returning a terminal “not implemented” error. Run `bash tests/run-bats.sh tests/test-runner-server-support.bats`; require valid/retry cases to fail because the probe is missing, while package cases still pass.
- [ ] Implement `probeConnectionData`. Use a numeric IPv4 address and a deadline capped by `ctx`; ensure context cancellation interrupts an active connection and closes it. Read at most `(1<<20)+1` wire bytes under the same absolute deadline. Inspect status and original header lines before `http.ReadResponse` can normalize framing; read its decoded body and check framing consumed exactly the received data. Classify retryable failures as specified, apply the wire/size checks to 503, and validate one complete UTF-8 JSON object and its required fields for a 200. Diagnostics must distinguish wire, size, status and JSON failures.
- [ ] Rerun focused BATS normally and with poisoned Go settings, for example `GOOS=windows GOARCH=amd64 GOFLAGS=-mod=vendor GOTOOLCHAIN=go99.0.0 GOENV=/nonexistent bash tests/run-bats.sh tests/test-runner-server-support.bats`. Require all existing package and new Go cases to pass in both runs.
- [ ] Commit the task paths with `test: validate Runner.Server readiness responses in Go`.

### Task 2: Supervise the isolated apphost

**Files:** Create `tests/test_helper/runner-server-probe.go` and `tests/test_helper/runner-server-probe_test.go`. Modify `tests/test-runner-server-support.bats` to add both files to the same Go invocation.

**Interfaces:** Consume `probeConnectionData`. Produce CLI `runner-server-probe EXECUTABLE` and `smokeRunnerServer(executable string, limits probeLimits) error`, where `probeLimits` has `startup`, `request`, `retryInterval`, `shutdown`, and `forcedWait` fields of type `time.Duration`. Use `requireLiveChild(pid int) error` for the shutdown-boundary check. CLI uses the production budgets from Global Constraints, prints failure to stderr, and exits nonzero.

- [ ] Add lifecycle fixtures and tests. Use an actual child, e.g. an executable link to the Go test binary with a scenario-specific basename and an early `TestMain` dispatch before test flags are parsed. Bind port zero; use flushed request/phase markers, an independent fixture deadline, and child-state checks. Pass shorter limits through `smokeRunnerServer`; allow scheduling slack for assertions and give setup enough time under load.

  | Test | Observable assertions |
  | --- | --- |
  | `TestRunnerServerGraceful` | Exact apphost arguments; private cwd, HOME, XDG and temporary paths; caller's Runner.Server/ASP.NET settings absent. A partial or non-loopback announcement is not dialed. A complete valid announcement leads to the exact route, a TERM handler exits normally with status zero, probe succeeds, child is reaped and private state is removed. |
  | `TestRunnerServerLaunchAndEarlyExit` | Missing executable reports launch error; real early exit 23 reports startup, status and captured output promptly, and child is reaped. |
  | `TestRunnerServerRetry` | Valid 503 then valid 200: two request markers and success within budget. Repeated valid 503: multiple requests, readiness timeout including last 503 and logs, bounded cleanup and reaping. No announcement: startup timeout, logs and reap. |
  | `TestRunnerServerTerminalReadiness` | A malformed response followed by a fixture prepared to return a valid one produces only the first request, a terminal response diagnostic, captured logs and reaping. |
  | `TestRunnerServerPrematureExit` | A valid response cannot mask zero exit before the shutdown request. Synchronize the phase boundary against a real exited child; also present an exited, unreaped child to the live-state check before waiter notification and require it to be recognized as exited. Require failure with logs and eventual reaping. |
  | `TestRunnerServerShutdown` | Separate ready subprocess modes: default SIGTERM disposition reports a shutdown failure naming `SIGTERM`; handler exiting 23 reports the status; ignored SIGTERM reports grace timeout and forced kill. Assert real signal death for the first mode rather than treating a shell's numeric 143 as evidence. Require captured logs, reaping and bounded cleanup in each mode. |

- [ ] Add the `probeLimits` fields and stubs for `smokeRunnerServer` and `requireLiveChild`. Run `bash tests/run-bats.sh tests/test-runner-server-support.bats`; require the new lifecycle cases to fail on the missing behavior while wire and package cases pass. Keep the Python probe and regressions active.
- [ ] Implement `smokeRunnerServer` and `main`. Use the exact apphost path (resolve a relative path before changing cwd), a temporary directory and explicit child environment. Capture stdout/stderr together without making `Wait` depend on a pipe held open by a descendant. Parse complete listening lines, validate numeric port `1..65535`, and retry only the HTTP result classifications described in the spec. Use one startup deadline for log discovery, retries and readiness validation; monitor and cancel on child exit.
- [ ] Implement the shutdown transition in `runner-server-probe.go`. Check authoritative Linux child state for a missing or zombie process, even when the sole `Wait` owner has not published its result; a channel poll or `kill -0` alone is insufficient. Keep that check callable by the synchronized fixture. Treat signaling failure as failure; distinguish native `SIGTERM` death, nonzero exit and successful zero exit. Terminate a still-running child on startup failure, preserve the original cause, escalate on grace expiry, and bound the final reap wait. Include logs and remove private state.
- [ ] Rerun focused BATS; require all package, wire, and lifecycle checks to pass. In a disposable copy restore acceptance of direct `SIGTERM` death and require the BATS case to fail at the direct-termination regression because the mutated probe reports success. Restore the zero-only rule and rerun. Verify the transient and persistent readiness variants pass with the restored code. Record red and green results before deleting any Python.
- [ ] Commit the task paths with `test: supervise Runner.Server startup and shutdown in Go`.

### Task 3: Verify the built-base wiring and retire replaced coverage

**Files:** Modify `tests/runtime/test-base-runtime.bats`. After successful image probes, delete `tests/test_helper/runner_server_runtime.py` and `tests/test_runner_server_runtime.py`.

**Interfaces:** Consume `verify_runner_server_package INSTALL_DIR VERSION RUNTIME_ARCH`, `runner_server_go /usr/bin/go build …`, and `runner-server-probe EXECUTABLE`. `tests/run-image-tests.sh` remains the image entry point.

- [ ] Keep the existing release pin and `dpkg` architecture lookup, `run verify_runner_server_package …`, and `assert_success`. Only then build the two production Go files into `$BATS_TEST_TMPDIR/runner-server-probe` via `runner_server_go /usr/bin/go build -o …`, assert build success, then run the binary with `/opt/runner-server/Runner.Server` and assert probe success. Keep the other image tests intact.
- [ ] Build an equivalent fresh base with the isolated checkout and a unique local tag. Determine the native platform from the Docker daemon and record the build input revision, command, and inspected image ID/architecture. Use the same image ID for all containers in this series:

  ```bash
  docker buildx build --no-cache --load --platform "$platform" --tag "$local_tag" .
  image_id=$(docker image inspect --format '{{.Id}}' "$local_tag")
  bats_version=$(sed -n 's/^ARG BATS_VERSION=//p' Dockerfile)
  docker run --rm --pull=never --network none \
    -e "ASDF_BATS_VERSION=$bats_version" -v "$PWD:/repo:ro" -w /repo/tests \
    "$image_id" bash /repo/tests/run-image-tests.sh
  ```

- [ ] Run the complete suite with external networking disabled and invalid package metadata in disposable container state (e.g. extra project library). Replace only the apphost with an executable shell sentinel that would write `/tmp/rm-011-started` and exit 23. Mutate the manifest in that container, preserve the PATH symlink, and require nonzero image runner status, the package diagnostic, and no launch marker.
- [ ] In separate disposable container state with valid metadata, use the same sentinel and additionally print `RM-011 startup sentinel`. Require the package gate succeeds before launch (no marker before the runner), then require nonzero runner status, the Runner.Server BATS failure, an invocation marker, early-exit status 23 and the captured sentinel log. Other image cases must pass.
- [ ] Run the unmodified image command in a fresh container from the same image ID. Require the full suite to pass including real readiness and normal zero exit after the shutdown request. Record architecture, image ID and positive/negative results, and keep Python if the replacement is not proven.
- [ ] Delete exactly the two superseded Python files. Verify no live callers remain. Run `bash tests/run-bats.sh tests/test-runner-server-support.bats`, `bash tests/run-bats.sh tests/test-opencode-support.bats`, and `make test_source` offline; require success. Preserve existing Go-through-BATS selection (no source runner or selection-file changes needed).
- [ ] Commit the task paths with `test: run the Go Runner.Server probe in base image checks`.

### Task 4: Reconcile the contributor guide and derived wiki

**Files:** Modify `CONTRIBUTING.md` and affected `docs/wiki/` pages.

- [ ] Document the existing focused command, installed Go prerequisite, and ordered package/readiness/shutdown steps. Search every wiki `## Source map` for all changed, added or removed paths; also inspect narrative mentions and links. Update affected pages, add current Go sources and documentation, remove stale paths and pin historical RM-010 links to the verified revision. Set `updated:` to the edit date on each edited wiki page. Refresh the roadmap summary and record the evidence available so far without changing RM-011's prior status.
- [ ] Apply the full public and personal roadmap audit checklists across all pages. Check cross-page claims, orphans, links/anchors and index, metadata and sections, committed source history and uncommitted source drift, IDs/fields/enums, Basis and delivery claims. Report findings by page and line before fixes, fix drift, then recheck. Preserve dated evidence and separately scoped roadmap gaps.
- [ ] Verify documented commands against source, check links and run `git diff --check`. Commit the task paths with `docs: describe Runner.Server readiness and shutdown verification`.

## Whole-branch review, integration and delivery

- [ ] Obtain independent whole-branch review against the spec. Resolve findings and rerun affected checks. Use `finishing-a-development-branch` for the integration decision; confirm the actual default branch and obtain authorization before integrating or publishing.
- [ ] On the clean integrated default-branch revision, rerun the focused Runner.Server and OpenCode BATS suites and `make test_source`. Verify the native image and network-disabled probes against that exact revision, or inspect durable verification tied to it. Record the commit, files, commands, results and tested architecture. Source architecture fixtures do not prove a native run on both architectures.
- [ ] Only after the delivery gate passes, mark RM-011 delivered and record verified evidence. Otherwise retain its prior status and record the specific gap. Distinguish source, image, hosted CI and publication evidence. Refresh the roadmap summary, recheck the audit findings and roadmap gates, and commit the evidence with `docs: record RM-011 verification and roadmap status`.
- [ ] Re-evaluate prerequisites and conflicts in the updated roadmap. Check RM-012 and RM-013 against the current native CI design before counting either as eligible, and check the independent setup items. Report the next eligible title, its satisfied prerequisites and a copyable `Roadmap ID = RM-…`, or the blocker if none qualifies. Stop without starting the next project.
