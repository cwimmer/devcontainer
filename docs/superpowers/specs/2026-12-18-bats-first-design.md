# BATS-first testing and retirement of the OpenCode copy utility

Owner decisions, 2026-12-18: retire the completed migration, remove repository-authored
Python (level 2), and judge tests by the failure they prevent. See
[RM-001](../../wiki/roadmap.md#rm-001) and [testing philosophy](../../../AGENTS.md#testing-philosophy).
The dispositions below are proposed implementation decisions, not delivery evidence.

## Approaches

Selective conversion leaves two runners. Translating each helper to Go preserves
the cost of testing obsolete interfaces. Instead, make BATS the single entry
point for scenarios, use Bash and jq for commands and JSON, and call Go from
BATS for structured workflow policy and bounded process/HTTP checks. No parallel
Go test gate. No Python files, inline Python or generated Python fixtures owned
by this repo. Keep downstream Python, pip, venv, pipx, Commitizen, pre-commit,
their installation commands and other Python-based tools. Historical records and
the external Superpowers submodule are outside the conversion.

Preserve offline source validation after setup, isolated Git fixtures, automatic
startup, pinned dependencies, focused BATS runs, and separate native image checks.
Keep existing Make entry points, update behavior and publication policy. Do not
copy, inspect or delete any actual volumes when retiring the utility.

## Test decisions

Inventory at `79c8312`. Numbers are definition start lines under `tests/`, not
execution counts. Each Python method is identified once. Ranges for BATS cover
every test starting in the inclusive interval. Grouped cases share a rationale.
Retire implementation checks when the implementation disappears, and remove
overlap only after the surviving test detects the corresponding failure.

### test_container_setup.py (7)

- 48, 61: BATS — a failed prerequisite or setup must stop hook installation.
- 119, 134: BATS — repeat installation must respect existing hooks and conflicts.
- 143, 158: BATS — neither inherited Git variables nor a missing local checkout may modify another repo.
- 179: replace recipe-string checks with actual image tool and offline setup checks.

### test_validation_hooks.py (5)

- 84, 107, 115: BATS — count one invocation without filenames for both config-only and deletion-only commits.
- 92: BATS — reject bad staged content despite a good working copy; preserve both and HEAD.
- 121: keep one commit failure with missing tools; installation diagnostics belong to setup.

### test_validation_contracts.py (21)

- 112, 120, 132, 150, 174, 180, 193, 210: delete with Ruff; its two pins and custom YAML loader cease to exist.
- 234, 243: merge into the current v2 BATS config check with independent expected values and negative fixtures.
- 337, 345: replace exact lint/unittest event sequences with source selection and failure propagation.
- 353, 360, 364: BATS — swallowed external calls, inherited Make overrides and runtime suite selection must fail or be isolated.
- 444, 483, 488: BATS — source failure blocks builds even in parallel; one shared base and both variants; propagate build/runtime errors.
- 503: merge into upgrade routing checks; upgrades must not trigger validation.
- 544: BATS — unchanged pins still validate; a failed stage stops the remote driver.
- 593: merge with 360, checking actual image names in the disposable fixture.

### test_validation_environment.py (20)

- 52, 57, 72, 164: delete interpreter assumptions and mocks of the old setup code.
- 85, 134: BATS — missing, duplicate or changed BATS/library pins matter; unrelated image pins do not.
- 108: BATS — empty overrides must not put a cache in the checkout.
- 146, 155, 183, 488: consolidate into incomplete setup, successful repair and warm offline reuse.
- 221: BATS — nested suites must load helpers from a path with spaces.
- 244, 354, 394: BATS — reuse matching image tools, reject stale tools and diagnose missing prerequisites; drop private seed-layout assertions.
- 309: merge with startup isolation; dependency provisioning must also ignore inherited Git state.
- 449, 461, 582: BATS — reject broken links and unsafe cache roots without executing or deleting their targets.
- 536: test concurrent setup leaves a usable cache; drop the assertion about a specific lock implementation.

### test_opencode_helpers.py (32)

- 28, 61, 86, 104, 111: replace Python type/error formatting assertions with malformed workflow and config rejection; identify the offending field.
- 169, 874: merge wrong tag/platform and verification-before-build into BATS image command sequences.
- 205: BATS — focused wrapper preserves spaced arguments and child status.
- 255, 259, 316: BATS invokes workflow checker on real workflow and fixtures with missing, reordered or bypassed gates.
- 386, 393: retain valid additional branch triggers and reject invalid branch lists; publication remains main-only.
- 410, 448: preserve negative tag, platform, order, push and failure-bypass cases in a Go table invoked by BATS.
- 467, 495, 547: keep equivalent formatting and false/missing/invalid policy values; drop PyYAML resolver details.
- 591, 654: check verifier command and image identity, including spaced workflow paths; drop Python CLI message snapshots.
- 721, 769: BATS — mock only the actual image test command; a failed suite must prevent later checks.
- 811: preserve argument boundaries in the BATS Docker mock; no command-string reconstruction.
- 840, 850, 863: replace parser diagnostics with rejection of invalid call records, missing arguments and unknown commands.
- 920, 970, 997, 1059, 1080: merge into existing image failure scenarios; prove the failing step ran and no forbidden later command ran.
- 1113: delete; Python optimization cannot disable a BATS assertion.

### test_runner_server_runtime.py (14)

- 46, 52, 65, 70, 76, 95: BATS + jq on disposable packages — correct release, architecture, unique project, executable on PATH and complete self-contained runtime.
- 107, 111, 132: Go via BATS — early exit, isolated successful startup and bounded timeout with child reaping.
- 149, 224: Go via BATS — malformed, redirected, oversized or slow responses cannot signal readiness.
- 173, 191, 207: Go via BATS — forced kill, premature exit or abnormal shutdown must fail with logs.

### Existing BATS (119)

| Suite and lines | Disposition and root need |
| --- | --- |
| `test-bats-support.bats` 11–36; `test-gh-support.bats` 11–31; `test-file-support.bats` 6 | Keep upgrade, pin, installation and consumer documentation coverage; no migration dependency. |
| `test-opencode-support.bats` 21–357 | Keep real Updatecli fixture behavior, Make routing, no unintended writes, failure handling and listener cleanup. |
| 363–452 | Keep architecture, release, asset, discovery and Dockerfile checks; source tests must catch bad recipes before a build. |
| 463, 472 | Replace implementation greps with observed runtime defaults, pin mismatch and timeout behavior. |
| 477, 483 | Keep consumer documentation and current config; replace config helper with jq. |
| 488–624 | Retire all 11 data-preparation scenarios with the retired command, including races and partial destinations. |
| 641–656 | Fold availability checks into actual target invocations; retain any target without an execution check. |
| 661–1239 | Keep independent and aggregate Bash updater behavior; direct Updatecli targets do not replace aggregate or explicit-version behavior. |
| 1248–1258 | Fold Make and workflow text checks into actual calls, cleanup and parsed tag policy. |
| 1263, 1268 | Combine into one parsed workflow policy check plus meaningful negative fixtures. |
| 1273–1489 | Keep verifier, build and cleanup scenarios; replace assertion machinery, not the expected outcomes. |
| `runtime/test-base-runtime.bats` 6–17, 45 | Keep real installed file identification and Updatecli version checks. |
| 23, 40 | Keep real prerequisites, venv/pip and offline BATS checks; use CLI commands instead of inline Python and private cache layout. |
| 61 | Keep installed Runner.Server release and response check; call the same helpers exercised offline. |

## Wiki context used

[Testing](../../wiki/testing.md) separates source and runtime checks;
[architecture](../../wiki/architecture.md) explains published base reuse;
[repo map](../../wiki/repo-map.md) identifies external submodule ownership;
[open questions](../../wiki/open-questions.md) records prior publication evidence.

## Source-grounding notes

- Confirmed: `tests/run-source-tests.sh`, `tests/test_helper/data_copy_assertions.py`,
  `Dockerfile`, `.devcontainer/post-start.sh` and `.github/workflows/image-build.yaml`
  couple setup, checks and delivery. The [prior cleanup](2026-12-13-remove-opencode-migration-docs-design.md)
  only retired documentation. The current decision supersedes retaining the script.
- Inferred: two narrow Go responsibilities suffice; avoid a general shell or Actions interpreter.
- Uncertain: actual cold/warm timing and native image behavior require execution.
