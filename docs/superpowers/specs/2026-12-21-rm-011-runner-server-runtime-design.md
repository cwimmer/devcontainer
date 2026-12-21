# RM-011: Bound Runner.Server startup and shutdown in Go

## Intent and scope

After the existing Bash/jq package gate passes, exercise the checked
Runner.Server apphost in the built base image. Require real HTTP readiness
and clean, bounded shutdown. Reuse the existing Runner.Server source BATS
suite to exercise the same Go probe with local fixtures. This change stands
alone: remove the replaced Python probe and its tests only after proving the
replacement. Preserve the package gate, Dockerfile installation checks, pins,
Make and CI policy, unrelated checks and local edits, and downstream Python
tools. Add no Python, including fixture code. Other Python cleanup is out of
scope.

## Approaches

1. **Bounded direct loopback exchange (owner selected).** One standard-library
   Go helper owns both the process and the connection. Check the original
   response framing, then reuse Go's HTTP body and JSON decoders. This keeps
   the Python probe's strict handling of the wire response with a narrow
   amount of extra validation.
2. **Standard `net/http.Client` semantics.** A local transport and explicit
   redirect policy would give simpler request cancellation and body handling.
   The client consumes informational responses and normalizes some framing
   before callers see it, so using its defaults would lose existing checks.

## Entry points and isolation

- Keep the order in the installed Runner.Server BATS case: derive the expected
  release and architecture as today, assert the package gate succeeds, then
  build and run the Go probe against `/opt/runner-server/Runner.Server`.
  The helper receives the apphost path explicitly; it never resolves
  `Runner.Server` again via `PATH`. Failure of either assertion reaches
  `tests/run-image-tests.sh` as a nonzero status.
- Keep the Go command and its `_test.go` fixture coverage together under
  `tests/test_helper/`. Use the existing `test-runner-server-support.bats`
  suite for focused `go test` and the base runtime BATS case for the probe
  executable. Compile with an installed local Go toolchain, standard library
  only, for the executing platform. Disable automatic toolchain selection or
  downloads, workspace/module resolution, and inherited cross-build settings.
  Write the binary to BATS temporary storage. The built image already
  supplies `/usr/bin/go`; use that compiler without depending on an asdf
  selection in the mounted checkout. Use APIs available in Go 1.22, the
  version observed in the RM-010 ARM64 image. Keep the existing source
  registration and selection regression; no standalone Go gate.
- Launch the exact apphost with `--urls http://127.0.0.1:0`. Use a fresh
  temporary working directory and private HOME, XDG data/config/cache/state
  and temporary paths. Start with a small explicit environment: those paths,
  a basic system `PATH` and a UTF-8 locale. Do not inherit ASP.NET, .NET, or
  Runner.Server settings or credentials. The pinned upstream host reads
  environment configuration, including an optional settings-file override.
  Capture both output streams together; keep them available for diagnostics
  on every probe failure. Read only a complete listening message for
  `http://127.0.0.1` with a valid nonzero port before attempting readiness.

## Deadlines and failure behavior

- Use the existing production budgets: 30 seconds for startup, no more than
  2 seconds for an entire HTTP attempt and no attempt past the startup
  deadline, 5 seconds for graceful shutdown, and a separate 5-second wait
  limit after forced kill. Shorter budgets are internal test parameters.
- Once the listening address appears, make one HTTP GET per attempt on a new
  direct connection to the reported IPv4 loopback port. Request
  `/_apis/ConnectionData` with `Connection: close`; there is no proxy,
  DNS lookup or redirect handling. Each attempt has one absolute deadline
  across connect, write and read: the earlier of two seconds from its start
  and the overall startup deadline. Cap the complete wire response at 1 MiB.
- Retry a connection or write failure, an EOF, reset or request timeout
  before any response bytes arrive, or a fully framed HTTP `503 Service
  Unavailable`. Wait up to 100 ms between attempts, interruptibly and never
  past the overall startup deadline. No new attempt starts after the deadline,
  and a response only establishes readiness if validation finishes within the
  startup budget. If retries exhaust the budget, report readiness timeout with
  the last retryable error and clean up the child. A launch error, child exit,
  or any other response failure ends startup immediately and triggers cleanup
  where needed. In particular, once response bytes arrive, a read timeout,
  truncated response or other read error is terminal; a trickle cannot extend
  the request deadline.
- Accept an HTTP/1.0 or HTTP/1.1 final `200` response with valid header
  syntax and unambiguous framing. Reject informational responses, redirects,
  malformed header lines, duplicate or invalid `Content-Length`, unsupported
  or duplicate `Transfer-Encoding`, simultaneous length and transfer encoding,
  and incomplete or extra framed data. Reuse the standard-library HTTP decoder
  for the body, including valid chunked encoding. Apply all wire and size
  checks before classifying a `503` as retryable. A `200` must contain one
  UTF-8 JSON object with a nonempty string `instanceId` and an array at
  `locationServiceData.serviceDefinitions`. An empty array is valid; `null`
  and other types are not. Other status codes, malformed or oversized
  responses, and invalid JSON or field types in a `200` are terminal.
- Monitor child exit throughout startup and the transition to requested
  shutdown. A child that has already exited at the transition fails even
  after a valid HTTP response and even when `Wait` has not yet reported the
  exit. Begin the shutdown request with a Linux process-state check for an
  already exited child (including a zombie); a check of the waiter channel
  alone is insufficient. Keep one owner of `Wait` after a successful start.
  Treat a failed `SIGTERM` delivery as failure too. After the live state check
  and successful signal, require normal exit with status zero within the
  grace period. Direct termination by `SIGTERM` is abnormal, even when
  requested; report the terminating signal, distinct from a nonzero exit
  status returned by a handler. If startup fails, still terminate and reap
  any running child. Escalate to `SIGKILL` when the grace period expires;
  forced kill is always a failure. Include the phase, available exit/request
  detail and captured logs, and report failure if reaping does not complete
  within the final wait limit. Remove temporary files after cleanup. The
  real image run will verify normal exit zero against the pinned server.

## Test dispositions

| Existing coverage | Failure it prevents today and disposition |
| --- | --- |
| `test_smoke_bounds_early_exit` | A dead apphost is retried until timeout or treated as ready. Replace with a real child that exits early; require a prompt failure with exit detail and its log. |
| `test_smoke_uses_isolated_home_and_reaps_on_success` | The child runs in the caller's workspace or home, uses a wrong URL, or survives nominal success. Replace with a real fixture that verifies its launch settings, binds loopback port zero, responds on the exact route, handles `SIGTERM`, and exits; verify isolation and reaping. Exercise proxy bypass and check that caller-supplied server configuration does not reach the child. |
| `test_smoke_bounds_timeout_and_forced_cleanup` | A never-ready process hangs startup or is left behind. Replace the clock and process mocks with a real never-ready child and short budgets; require timeout, logs and reaping. Share cleanup assertions with the forced-kill case. |
| `test_smoke_rejects_malformed_http_response` | An announced listening port without a valid response can pass readiness. Replace the mocked boolean with a real child that sends a malformed response and would serve valid data on the next request. Require terminal readiness failure, its specific diagnostic, logs and reaping. |
| Readiness retry behavior | A single transient response must not fail startup, and persistent retryable responses must not prolong it. Use a real child that returns a valid `503` first and valid connection data on its next connection; prove both requests occurred and the probe completed successfully within the startup and shutdown budgets. With a child that always returns a valid `503`, require more than one request, bounded readiness timeout, the last `503` diagnostic, logs and reaping. |
| `test_ready_server_ignoring_termination_is_failure_with_logs` | An otherwise-ready server can ignore termination and still pass or leak. Keep a separate real child that becomes ready, ignores `SIGTERM`, and is killed and reaped; require the forced-kill diagnostic and logs. |
| `test_server_exiting_after_readiness_is_failure_with_logs` | A valid response can mask an exit before shutdown is requested. Replace mocked poll ordering with controlled synchronization around a real child's exit; include a zero exit with waiter notification pending, and require failure with logs. |
| `test_server_nonzero_exit_during_cleanup_is_failure_with_logs` | Sending `SIGTERM` is mistaken for a successful shutdown despite an abnormal exit. Use a ready child that handles termination and exits nonzero; require failure with status and logs. |
| Direct termination by `SIGTERM` | Accepting signal death as clean shutdown would restore the Python probe's weaker rule. Use a separate ready child with the default `SIGTERM` disposition and no graceful handler. Require probe failure, a shutdown diagnostic naming `SIGTERM`, captured fixture logs, and proof the child was reaped. Keep this distinct from the zero-exit, nonzero-handler-exit and forced-kill cases. |
| `test_http_probe_has_absolute_deadline_and_rejects_redirects` | A status or byte prefix alone can pass HTTP validation, or steady progress can defeat a per-operation timeout. Replace with local wire fixtures for the old malformed headers/status/framing, informational response, redirect and trickle cases, plus oversized and malformed JSON/shape cases. Include correctly framed positive responses. |
| Existing Runner.Server package BATS suite (13 cases) | Wrong release/architecture, broken layout, malformed metadata or shadowed executable can pass the preflight. Keep all cases and their no-launch assertions. They test a different failure boundary from the lifecycle probe. |
| Built-base Runner.Server BATS case | A valid installed package can fail to serve or shut down, or an invalid package can reach launch. Keep one ordered case and assert both gates succeed; exercise the actual image runner for failure propagation. |
| Source suite selection regression | A focused suite could pass while omitted from the default source run. Keep the existing assertion for `runner-server`; the Go regressions enter through that suite. |

## Verification, review and delivery

1. Work in isolation from the unstaged pre-commit and Ruff pin edits. Build the
   focused replacement coverage using BATS. Before retiring Python, restore
   the old shutdown acceptance rule in a disposable copy (normal exit zero
   or direct `SIGTERM` death), and require the direct-termination regression
   to fail because the probe reports success. Restore the zero-only rule
   and rerun the replacement suite. The transient and persistent readiness
   fixtures must both pass. Keep tests based on observed status, time, logs
   and child state rather than mocked call counts.
2. Build the current base recipe natively using `make test_native` or an
   equivalent fresh build with a disposable tag. Run the complete
   `tests/run-image-tests.sh` suite with `--network none`. In disposable
   container state, use an invalid package and an apphost launch sentinel to
   show the preflight blocks launch. Separately leave the package gate valid
   and replace only its apphost with a recording sentinel that exits
   nonzero; require the Runner.Server case to fail, a captured sentinel log,
   and a nonzero image runner status. Run a clean container from the same
   image and require the complete suite to pass with the real pinned server,
   including readiness and normal exit zero after requested shutdown. Record
   the architecture and image identity.
3. Retire the two superseded Python files after the replacements are proven.
   Run focused BATS and `make test_source` offline after setup, and rerun the
   image suite on the integrated revision. Document the contributor entry
   points and trace changed, renamed and removed paths in every wiki Source
   map. Update affected claims, maps and links with current `updated:` dates;
   pin historical RM-010 citations for removed files to its verified revision.
4. Run the full wiki audit with both checklists, report page-and-line findings
   before fixes, correct drift, and recheck. Confirm the actual default branch
   and verify the implementation on its integrated commit before marking
   RM-011 delivered. Record files, commit, checks and results, distinguishing
   source, image, hosted CI and publication evidence. If an essential check
   cannot be verified, retain the prior status and record the gap. Refresh
   the roadmap summary and report the next eligible title and copyable roadmap
   ID, or the blocker. Stop there.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) locate
  the source suite, image suite and probe callers.
- [Roadmap](../../wiki/roadmap.md#rm-011) establishes eligibility after RM-010
  and the migration boundary. The [BATS-first design](2026-12-18-bats-first-design.md)
  supplies the original coverage dispositions.
- [Testing](../../wiki/testing.md) defines the offline source and image-test
  entry points. [Architecture](../../wiki/architecture.md) grounds the package
  gate order and distinguishes the local base from published images.
- [Open questions](../../wiki/open-questions.md) provides historical ARM64
  and publication evidence, which does not verify RM-011.

## Source-grounding notes

- **Confirmed from source:** `tests/test_helper/runner_server_runtime.py` owns
  process supervision and wire checks with 30/2/5/5-second budgets. It
  retries unsuccessful readiness checks and accepts either normal exit zero
  or direct `SIGTERM` after requesting shutdown.
  `tests/test_runner_server_runtime.py` has eight probe regressions with a mix
  of real sockets and mocked lifecycle cases. `tests/runtime/test-base-runtime.bats`
  calls the Python probe after the Bash/jq gate; `tests/run-image-tests.sh`
  directly propagates BATS status. `tests/run-source-tests.sh` and
  `tests/test_validation_contracts.py` already include the Runner.Server source
  suite. The `Dockerfile` installs Go and `.tool-versions` selects a local
  version for repository work. The workflow's hosted source lane uses Ubuntu;
  no gate or workflow change is part of this design. The
  [pinned upstream entry point](https://github.com/ChristopherHX/runner.server/blob/v3.14.0/src/Runner.Server/Program.cs)
  reads caller environment configuration, which the probe will isolate.
- **Inferred from source:** The direct exchange can keep the response contract
  without a third-party dependency. The current suite split lets the existing
  source entry point exercise Go while leaving native execution to image BATS.
- **Still uncertain:** Docker, Buildx and Go are available on the local ARM64
  host. The fresh image build, real server shutdown status and integrated
  result remain to be verified. GitHub reports `main` as the default branch;
  recheck at integration. Local results do not establish hosted CI or publication.
