# Source Suite Phase 2: Updatecli Coverage Consolidation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reduce repeated native Updatecli work while demonstrating correct routing, pin changes, selection, failure safety and sequential execution.

**Architecture:** Keep one guarded, offline BATS gate. Use command recorders for Make behavior and real Updatecli against local data for every pin and distinct policy. Measure transport changes in isolation before simplifying other fixtures.

**Tech Stack:** Bash, Make, cache-selected BATS, Updatecli, jq, existing workflow parser, socat and GNU tools.

**Spec:** [Approved design](../specs/2026-12-26-source-suite-rationalization-design.md), shared requirements and Phase 2 only. Read [Phase 1](2026-12-26-source-suite-phase-1.md) and `AGENTS.md` first. Starting point: `cba2dbd`.

## Global Constraints

- The overall target is a warm median of **60 seconds or less** on the owner's normal machine. No Phase 2 quota, CI timeout, parallel test execution or gate split.
- Preserve Make recipes, manifests, retry defaults, tool inventory, backup behavior, image tests, publication, Actions version policy and remote staging. Leave the separate target-count documentation decision alone.
- No live discovery, image work, installs, new dependencies, permanent profiling, repository Python, arbitrary delays or elapsed-time assertions. Use existing commands and Bash helpers.
- Keep external denial, cache verification, Make isolation, focused selection, credential isolation and listener teardown. No writable fixtures shared between cases.
- Work in small commits with normal hooks. At each commit run `git diff --check` and the indicated focused checks; require exit 0, expected case inventory, no skips or guard violations. Keep evidence outside the checkout.

## Review Focus

1. A failed file source silently reported as a successful skip must fail even if the tree stays unchanged (Task 2).
2. A wrong manifest or ignored Git failure must be caught without exposing an upstream URL to a native process (Task 3).
3. A correct-looking value written to the other OpenCode Dockerfile or a neighboring ARG must fail the tree comparison (Task 4).
4. A permissive policy accidentally applied to strict releases, or the converse, must be observable in native selection (Task 4).
5. Ignoring a middle failure, overlapping invocations or editing the failing target must fail even if the final status looks plausible (Task 6).

---

## Evidence and file map

The saved Phase 1 raw series were 398.696/280.419/249.874 s and
232.349/231.992/230.966 s. The independent 247.311 s run is separate.
Only 99 ms of profiled case time belonged to the 17 removed tests.
Post-Phase 1: 10 suites, 194 cases; `tests/test-opencode-support.bats`
accounted for 180.820 of 224.790 summed seconds. Seven cases cost 159.118 s.
Case times include other operations; they cannot identify retry cost alone.

| File (helper paths under `tests/test_helper/`) | Responsibility |
| --- | --- |
| `tests/test-opencode-support.bats` | Edit upgrade cases in place until Task 7. Preserve all recipe, Runner.Server and image checks. |
| `github-latest-updatecli.bash`, `terraform-updatecli.bash`, `opencode2-updatecli.bash` | Independent GitHub/PyPI expectations, local JSON, recorded calls and snapshots; retire redundant Terraform helper when migrated. |
| `opencode-updatecli.bash`, `npm-registry-response.bash` | npm metadata, status, package requests and lifecycle. |
| `final-individual-updatecli.bash`, `release-response.bash` | Go, kubectl and Node expectations, local source and redirect fixture. |
| `aggregate-updatecli.bash` | Independent route order, simulated edits and overlap recorder. |
| `tests/test-updatecli-support.bats` (new), `tests/run-source-tests.sh` | Focused upgrade suite and explicit inventory, same gate. |
| `CONTRIBUTING.md`, `docs/wiki/{testing,repo-map,architecture,operations}.md` | Focused commands, coverage and source maps. |

## Verification procedures shared by tasks

**Measurement series.** From a clean root set `evidence=$(mktemp -d /tmp/opencode/source-phase2.XXXXXX)` once. For each of `baseline`, `transport`, `final`, create a fresh `out="$evidence/<stage>"` directory. Follow Phase 1 Task 1 steps 1–6, using that output directory and a fresh temporary sibling runner. Specifically:

- Record revision, status, target-machine identity, OS/container, architecture, CPU limits, filesystem, load, relevant overrides, cache paths and versions. Run `cache=$(bash scripts/bats-tools.sh check)` and `parser=$(bash scripts/ci/workflow-parser.sh check)` offline. Record the actual resolved Updatecli version with `version --disable-version-check`. Stop on missing prerequisites.
- Run the Phase 1 `TIMEFORMAT='%R'` block verbatim: unmeasured warm-up, then three consecutive successful serial `make test_source` runs with identical redirection. Record all samples, range and median. Preserve interrupted/failed attempts, diagnose, then restart in a fresh directory. Keep instrumented runs separate.
- Repeat Phase 1's guarded `--timing` block. Reconcile TAP plan and passes with `"$cache/bats/bin/bats" --count tests/test-*-support.bats`. Group `ok … in Nms` by **runner order** and per-file counts; verify boundary names. Report slow cases, suite sums and counts separately from wall time. Remove temporary runners before measuring or committing.

**Isolated checks.** Reuse the disposable-copy and exact-filter pattern in Phase 1 Task 2 `probe_route`. Copy current `tests`, `scripts`, Makefile, three Dockerfiles and `updatecli.d` into a fresh temporary directory. For probes involving discovery include `.github`. Keep the runner beside the original in the copy. For an exact test name in `name` and its registered filename in `suite`, use:

```bash
test "$(tail -n 1 tests/run-source-tests.sh)" = '"$environment/bats/bin/bats" "${files[@]}"' || exit 1
sed '$d' tests/run-source-tests.sh >tests/probe.sh
cat >>tests/probe.sh <<'SH'
"$environment/bats/bin/bats" --formatter tap --filter "$CASE_FILTER" "${files[@]}"
SH
CASE_FILTER="^${name}$" bash tests/probe.sh --bats "$suite"
```

Use literal names without regex metacharacters or escape them. Capture status and TAP for clean → fault → restored: `1..1`, exact `ok 1 NAME` → `not ok 1 NAME` with status 1 and the specified failing assertion → `ok 1 NAME`. Reject zero matches, skips, unrelated errors and status 97. Run each mutation separately; dispose of the copy after restoration. Never run an entire suite with a mutation present.

- **Routing and aggregate:** inject only in the private recorder checkout after `install_upgrade_guards`. Verify `command -v updatecli` and `command -v git` resolve to that checkout's executable stubs. No real manifest or native binary in that fixture. Never mutate the source Makefile.
- **Native:** modify only a verified local response or the one already-localized manifest in the fixture, before its snapshot. Confirm the expected source identity before substitution, then the exact local file or loopback URL. Stop on an unexpected source, missing replacement, or additional remote input. Do not rely on the shell Docker/curl/wget guards for Updatecli's internal HTTP. Never misroute native Make as a probe.

### Task 1: Establish baseline and attribute native invocations

**Files:** Read `Makefile`, `updatecli.d/*.yaml`, the existing suite and all upgrade helpers above. Temporary diagnostics only.

**Interfaces:** Produce `$evidence/baseline/` with the full series, profile and separate native trace. Repeat the same trace at the next two checkpoints.

- [ ] **1. Run the baseline series** before test edits. Expect 194 cases across 10 suites at `cba2dbd`; reconcile drift. Do not combine earlier samples with this series.
- [ ] **2. Count native launches independently.** Use the disposable copy procedure above, including `.github` and `updatecli.d`. Only in that copy, rename the suite's `native_updatecli_binary` definition to `resolve_real_updatecli`. Add a temporary `native_updatecli_binary()` returning the absolute path to an executable Bash recorder outside the fixture. Resolve the real binary once through the original function before changing PATH/HOME (e.g. `setup_file` exporting `REAL_UPDATECLI=$(resolve_real_updatecli)` with an explicit executable check). Keep the checked runner and normal stubs. Run `bash tests/run-bats.sh tests/test-opencode-support.bats` there, switching to the upgrade filename after Task 7.
- [ ] **3. Trace actual commands.** In that recorder identify `--config` from argv; record manifest basename, `pipeline diff`, `pipeline apply` or `manifest show`, local source class, exit status and start/end `EPOCHREALTIME` to an absolute log outside snapshots. Forward unchanged argv and streams to `"$REAL_UPDATECLI" "$@"`, returning its status. For pipeline calls require a readable localized config with one source pointing to the fixture's `file://` path or `http://127.0.0.1:` endpoint. Reject other inputs before dispatch and log recorder errors separately so expected-negative tests cannot hide them. Count port 0 as refusal. Treat only the existing Actions `manifest show` as discovery. Confirm no recorder error, no native call for command stubs, and the same case outcomes as the uninstrumented run. Count CLI launches, not internal attempts.
- [ ] **4. Reconcile this prediction with the trace** and the seven timed cases. For fixture costs count setup calls, full-manifest copies, binary lookups and listener starts from these loops. If needed add temporary timestamp pairs around those helpers in the copy, writing only to the external log. Do not confuse nested setup and CLI time.

| Existing failure path | Profile (s) | Refused native launches |
| --- | ---: | ---: |
| Final individuals | 86.299 | 3 tools × 2 backup states × diff/apply = 12 |
| PyPI | 29.952 | 2 packages × diff/apply = 4 |
| Final GitHub (Updatecli) | 14.415 | diff/apply = 2 |
| GitHub Latest (tflint) | 7.234 | apply = 1 |
| OpenCode v1, Terraform, OpenCode v2 | 7.080 / 7.076 / 7.062 | one apply each = 3 |

- [ ] **5. Verify attribution.** Compare summed refused time with the missing local source samples. The independent 0.127.0 measurements (7.063 vs 0.037 s) predict about 154 s of overhead across 22 calls. Record observed differences, including any other slow paths. Resolve count discrepancies before consolidation. No repository commit.

### Task 2: Consolidate refused connections first, then remeasure

**Files:** `tests/test-opencode-support.bats`; use existing `final-individual-updatecli.bash` and `github-latest-updatecli.bash` assertions. No other matrix or fixture optimizations here.

**Interfaces:** Consume Task 1 evidence. Produce an independently measured transport-only commit and `$evidence/transport/`.

- [ ] **1. Establish the distinct contracts.** Keep one refused loopback **Make apply** for Go, whose file-source target references the source to keep failures fatal. For kubectl's separately configured target try a missing local `file://` source with valid destination and unchanged dirty tree. In isolated kubectl fixtures compare refusal and missing file before and after removing only the localized target's source-dependent `name`. Check for a successful skip; count a probe as detecting it only if the status assertion goes red. If the cheaper case misses a failure the refused endpoint detects, keep that additional refused apply instead. If neither distinguishes the mutation, record the limitation and use the explicit success control in Step 2. Never tune retry behavior.
- [ ] **2. Extract `Go transport failure leaves the checkout unchanged`.** Use `setup_native_final_individual golang present`, replace its local URL with `http://127.0.0.1:0/release`, confirm substitution, and call `assert_native_github_latest_failure` (snapshot, Make failure, recursive comparison). Verify the trace and diagnostic identify the refused endpoint, not a bad config. Use the same apply-only assertion for `kubectl source failure leaves the checkout unchanged` with the Step 1 choice. For each explicit red check replace only that local URL with the working listener; the failure assertion must reject success. Restore and pass.
- [ ] **3. Remove repeated refusal branches** from the three-tool backup loop, both PyPI packages and both GitHub batches; remove standalone Terraform and OpenCode refusal cases. Keep npm's actual 404 and request check, local missing files, invalid JSON, empty data, extraction failures, redirect and successful native sources. These exercise different handlers. No repository-specific network recovery exists in the shared Make invocation. Do not replace 21 refusals with 21 artificial errors.
- [ ] **4. Verify and commit** `bash tests/run-bats.sh tests/test-opencode-support.bats`, then `test(updatecli): consolidate repeated transport failure checks`. Expect 22 → 1 refused launches unless Step 1 justifies another. The cheaper kubectl call is counted separately.
- [ ] **5. Measurement checkpoint before any further cleanup.** Run the `transport` series and trace. Report baseline versus transport medians, ranges, seven case costs or surviving equivalents, refused counts and summed durations, other native launch deltas and unexplained variation. Verify all other matrices remain intact. Investigate discrepancies before continuing; no savings threshold.

### Task 3: Consolidate direct Make routing and failure guards

**Files:** `tests/test-opencode-support.bats`, `tests/test_helper/{github-latest,terraform,opencode,opencode2,aggregate}-updatecli.bash`.

**Interfaces:** Use `aggregate_upgrade_tools` as the independent literal list, existing `setup_github_latest_make TOOL`, `stub_github_latest_updatecli` and `install_upgrade_guards CHECKOUT`. Preserve native setup entry points for Task 4.

- [ ] **1. Add `each individual upgrade calls its own manifest without side effects`.** Iterate all 22 names, including `github-actions`. Retain the same-name file collision (phony behavior), empty forbidden log and exact argument record. Compare one call with `printf '%s\n' pipeline apply --config "updatecli.d/$tool.yaml" --commit=false --push=false --disable-changelog --disable-version-check`. Append to a fresh log so duplicate calls fail. Check the literal route names against the manifest filenames during review.
- [ ] **2. Prove the new case.** Adapt Phase 1's two `bats` probes to the new name and loop. Wrong `gh.yaml` must fail `cmp`; `@git status || :` must fail `test ! -s "$UPGRADE_FORBIDDEN_LOG"`. Test a duplicate recorder call against the exact log. Restore each.
- [ ] **3. Replace per-family boilerplate.** Reuse the same recorder for a nonzero 29 invocation, clearing its argument log first. Keep status and forbidden-log checks for independent recipes in one loop; an ignored exit in one recipe is a distinct regression. Retain only tflint's restricted-PATH missing-executable case with diagnostic and unchanged snapshot. Remove redundant CLI stubs, stale argument variables, `json_make_cases` if unused and three repeated missing-CLI cases. Expected native reduction: zero; these are cheap stub and PATH checks.
- [ ] **4. Preserve native Actions discovery** via `manifest show --disable-version-check` for both workflows and the composite, excluding Dependabot. No native Actions apply. Run the focused suite and commit `test(updatecli): share guarded routing checks across upgrade targets`.

### Task 4: Consolidate GitHub, PyPI and OpenCode integrations

**Files:** `tests/test-opencode-support.bats`, `tests/test_helper/{github-latest,terraform,opencode,opencode2}-updatecli.bash`. Read their corresponding manifests.

**Interfaces:** Keep literal case tables independent of the manifests. In `github-latest-updatecli.bash` use `assert_json_pin ARG OLD NEW` for a native Make apply and full-tree comparison against an independent edit in `Dockerfile`. Keep lane-specific OpenCode fixtures and output paths. Return nonzero on setup or assertion failure.

- [ ] **1. Make native fixtures fail closed.** In `setup_native_json` verify the exact expected repo/package URL, copy only the selected manifest and verify the replacement. Keep other pin helpers equally strict, including npm registry and `opencode-ai` request. Preserve temporary HOME, unset credentials, executable discovery before HOME changes and dirty sibling files. In an isolated setup change the expected upstream identity only: setup must fail before any native launch. Confirm the trace is empty.
- [ ] **2. Pin successes.** For each row require a real update from a different old value, one exact expected `ARG` edit and `diff -r` of the entire checkout, including decoys and backups. Check old and expected pins exist independently so a no-op cannot pass. Preserve one pre-commit preview with old/new diff, unchanged snapshot, first apply and unchanged repeat. Use existing backups there and absent backups on REUSE. For other ordinary JSON successes use one apply each. Migrate Terraform to `github_latest_cases` (`hashicorp/terraform`, `TERRAFORM_VERSION`); remove its helper and load after migrating its unique assertions.
- [ ] **3. Preserve these boundaries while dropping redundant sequences.** Every rejection below requires nonzero status and an unchanged dirty tree. Use `assert_native_github_latest_failure` for apply-only negatives; retain one rejected preview plus apply for invalid PyPI metadata. Keep distinct policy tests per independently edited manifest where one can drift.

| Failure protected | Retained input and observable result | Remove / expected native delta |
| --- | --- | --- |
| Wrong GitHub Latest destination or unwanted filtering | Terraform, tflint, trivy, terraform-docs, doctl, gh, bats, helm, kind, kubectx: independent upstream and ARG table, prefixed tag stripped; tflint also accepts bare tag with no flags | Nine batch successes 54 → 9; Terraform success 3 → 1. |
| asdf normalization; strict manifests accepting invalid releases | asdf keeps literal `v`, unprefixed, noncanonical and flagged tags. Runner.Server and Updatecli reject draft, prerelease, missing flags, bare, leading-zero, partial, prerelease/build and unanchored tags; accept zero. Keep yq's separate v4, canonical and flag boundaries. | Three final successes 18 → 3. Strict flag/tag failures 56 → at most 28 by dropping repeated previews; keep independently meaningful regex boundaries. |
| PyPI selects yanked or invalid version | Both package pins; reject true, absent or mistyped `yanked`, absent version, noncanonical versions including prefix and suffix. Keep malformed document separate from field errors. | Successes 12 → 4; post-transport negatives 44 → 19 (nine field cases per package, one failed preview; generic JSON parse and destination checks below). |
| Wrong OpenCode lane or version | npm selects deprecated stable `1.20.10` over latest 2.x and prerelease/build candidates; no eligible version and 404 fail with package request; retain listener reaping. v2 accepts `v2.6.4` and `2.6.4` without credentials, rejects other majors, suffixes and partials. Compare each lane's tree including the other Dockerfile. | Keep npm preview for registry selection. Remove both extra no-backup applies, redundant repeats and v2 preview (5 launches); combine duplicate 404 with listener cleanup (1). |
| Parser or destination failure writes files | tflint: malformed JSON, missing field and missing local source. Keep strict missing tag. Missing ARG and missing Dockerfile with valid data in base; exercise wrong-lane decoys in derived images. | Drop duplicate Terraform, final GitHub, PyPI and v2 generic JSON errors and per-tool missing-destination loops. Base batch missing ARG 9 → 1. Keep both OpenCode destination pairs: same ARG, different files. |

- [ ] **4. Prove the remaining assertions.** In isolated local v2 success change only the fixture target to `Dockerfile.OpenCode` with a matching decoy; require a failed tree comparison. In separate probes relax yq's localized major filter to admit v5, and add strict filtering to asdf's flagged input path. Expect rejection-case `assert_failure` and permissive-case success/tree assertions respectively to go red. Confirm restored passes and actual localized CLI runs. Reconcile per-manifest success records for these 18 pins and Actions discovery.
- [ ] **5. Run the focused suite**, check for abandoned helper references and commit `test(updatecli): consolidate JSON and npm policy coverage`.

### Task 5: Simplify Go, kubectl and Node fixtures

**Files:** `tests/test-opencode-support.bats`, `tests/test_helper/final-individual-updatecli.bash`, `tests/test_helper/release-response.bash` if needed.

**Interfaces:** Preserve `final_individual_cases`, `setup_native_final_individual TOOL BACKUPS`, `assert_final_individual_version EXPECTED` and `assert_final_individual_rejected` with one Make apply each outside explicit previews. Preserve Task 2 transport detection.

- [ ] **1. Keep each upstream, destination and successful native edit.** Check original URL before rewriting only the selected manifest. Preserve `$FINAL_FILE`, `$FINAL_ARG`, unrelated changes, wrong-file ARG decoys, request evidence for HTTP and full-tree comparisons. Reduce six preview/apply/repeat success fixtures (18 launches) to three single applies. Use those successes as the canonical inputs below.
- [ ] **2. Reduce permutations by failure.** Go: first line, optional `go`, ignored metadata, noncanonical text, empty first line. kubectl: optional `v`, with/without final newline, noncanonical designation and real `/redirect` → `/release` requests. Keep one space and tab boundary per text tool without backup multiplication. Node: first non-LTS before higher LTS, zero, leading zeros and prerelease major; malformed JSON, empty array, absent or unusable version fail. Remove repeated normal successes and per-input previews (40 additional positive launches → at most 16). Preserve empty responses for distinct parsers. Post-transport dirty-source matrix 32 → at most 8 applies. Keep missing ARG and missing file for the text transformer and Node's derived destination (24 → 4 applies).
- [ ] **3. Use measurement to simplify setup.** First remove redundant fixture construction from the loops. If listener startup remains significant, try `file://` only for local content transformations; keep loopback for redirects, transport and npm. Compare identical output bytes, rejection status and tree diffs, including trailing whitespace. Reject substitutions that change parsing or add complexity without savings. Keep bounded readiness and kill/wait on failures. Preserve per-test executable caching; avoid a shared mutable checkout or new cache.
- [ ] **4. Verify** by locally selecting Node's second entry; expect the exact major comparison to fail and recover. Repeat Task 2's retained failure probe, check all 21 pins now have native successful edits, and run the focused suite. Commit `test(updatecli): reduce repeated text and Node integration scenarios`.

### Task 6: Reduce aggregate orchestration to representative paths

**Files:** `tests/test-opencode-support.bats`, `tests/test_helper/aggregate-updatecli.bash`.

**Interfaces:** Keep `aggregate_upgrade_tools`, `setup_aggregate_upgrade BACKUPS` and `assert_aggregate_upgrade_result [FAILED_TOOL]`. Keep snapshots after guard installation; remove the superseded earlier snapshot while preserving dry-run setup.

- [ ] **1. Exercise `make --no-print-directory -s -j8 ... upgrade`** once successfully with existing backups, then fail `terraform`, `gh`, `github-actions` separately without backups. Keep `assert_success` or `assert_failure` plus `Error 29`, empty forbidden log, exact recorded prefix including the failed call, and expected tree with only earlier pins changed. This cuts 16 executions to 4 (270 → 53 recorded CLI calls; zero native). Keep one `-sn -j8` dry run: recursive Make can execute under `-n`; require complete printed routing, no recorder calls, forbidden actions or edits.
- [ ] **2. Prove overlap detection without elapsed-time assertions.** Retain atomic `mkdir`, overlap marker, exit 98 and EXIT cleanup. In a disposable guarded success fixture pre-acquire the recorder lock before Make; require marker, nonzero exit and no edit. Restore. Remove the unconditional `sleep 0.01`; compare the exact trace and final tree under parallel Make. Use the forced lock collision as deterministic evidence of detector behavior; a passing schedule alone cannot prove absence of races.
- [ ] **3. Demonstrate fail-fast protection.** Only inside the aggregate stub fixture for `gh`, change `|| exit $$?` to `|| :` in its private Makefile. Inspect the log for calls after `gh` and require the focused case to fail. Separately simulate editing the failed pin before exit 29; require the expected-tree comparison to fail. Restore and verify each. Run the focused suite and commit `test(updatecli): reduce aggregate upgrade permutations`.

### Task 7: Separate focused execution and document coverage

**Files:** `tests/test-opencode-support.bats`, new `tests/test-updatecli-support.bats`, `tests/run-source-tests.sh`, `tests/test-source-runner-support.bats` (verify), `CONTRIBUTING.md` and four wiki pages in the file map.

**Interfaces:** Both explicit filenames remain available through `tests/run-bats.sh`; default execution includes both once.

- [ ] **1. Move upgrade tests, helper loads, CLI resolver, guard setup and listener teardown** into the new suite. Keep common helpers in both. Leave yq recipe, Runner.Server, Docker traces and verifier cases intact in the existing suite. This permits image-only work without starting Updatecli or listeners. No intended case or native invocation delta.
- [ ] **2. Run `bash tests/run-bats.sh tests/test-source-runner-support.bats` before registering the new suite.** Expect inventory failure naming the omitted file. Register it beside the existing suite, rerun green. Run each filename separately, then both in one focused invocation. Verify pre-move case names partition exactly once and the image-only invocation needs no native Updatecli.
- [ ] **3. Update focused commands and coverage descriptions** including the two-file equivalent of the previous focused run. Correct helper references, preview claims and source maps, dates and verification limits via `repo-wiki-superpowers`. Keep unrelated policy and staging decisions untouched. Commit `test(source): separate focused upgrade and image checks`.

### Task 8: Verify and report, then stop

**Files:** Review all changed files. Write `$evidence/report.md` outside the repository.

**Interfaces:** Compare `baseline`, `transport` and `final` evidence for the approval checkpoint.

- [ ] **1. Verify scope** with `git diff --stat cba2dbd..HEAD`, `git diff --check cba2dbd..HEAD` and `git diff --exit-code cba2dbd HEAD -- Makefile updatecli.d scripts .github .pre-commit-config.yaml`. Require unchanged production paths, clean checkout and no orphaned fixtures. Run `env -u SKIP pre-commit run --all-files` with provisioned hooks; require source and applicable lint checks green.
- [ ] **2. Run the final series, profile and native trace.** Reconcile counts by suite, command, manifest and source class. Verify 21 distinct native pin updates, separate Actions discovery and 22 recorded routes. Check all deliberate faults failed for their intended reasons and recovered. Explain any differences from estimated reductions without treating estimates as quotas.
- [ ] **3. Report** revisions, environment, all timing samples, ranges, medians, absolute and percentage changes for each interval and overall, slowest remaining cases, fixture costs, suite/case counts and actual refused/native invocation deltas. List retired scenarios and receiving assertions, preserved distinctions, documentation, verification, interruptions, uncertainties and trade-offs. Distinguish measured results from inferred savings; mark target-machine results provisional unless confirmed.
- [ ] **4. Stop for explicit review.** No Phase 3 plan, split decision, merge or push.

## Wiki context used

[Index](../../wiki/README.md), [repo map](../../wiki/repo-map.md) and [testing](../../wiki/testing.md) locate the runner and fixture ownership. [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md) describe ordering, backups and upgrade boundaries. [Open questions](../../wiki/open-questions.md) contains no blocking upgrade decision.

## Source-grounding notes

- **Confirmed from source:** `Makefile`, `updatecli.d/`, `tests/run-source-tests.sh`, the suite and helpers above establish 22 routes including discovery, despite historical references to 21. The Phase 1 `report.md`, raw `.seconds`, `sums`, `cases` and `timing.tap` under `/tmp/opencode/source-phase1.AbCiTb/` corroborate the timings.
- **Inferred from source:** loop counts predict 22 refused launches. Updatecli owns retry timing. Count predictions describe the inspected revision, not future requirements.
- **Still uncertain:** directly traced durations, equivalence of cheap file failures for target-specific behavior, final savings and target-machine identity. Resolve with the specified measurements and probes.
