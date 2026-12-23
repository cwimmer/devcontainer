# RM-017 — Verify installed tools without a Python test seed

The base should prove what downstream users can run, and a checkout should
work before the new base is published. Scope is [RM-017](../../wiki/roadmap.md#rm-017)
only. Keep downstream Python tools, Ruff hooks, the separate workflow parser,
CI policy and existing entry points. Defer the final program inventory.

## Approaches

The owner chose **A: direct discovery and shared verification** on 2026-12-23.
Both bases install the same kinds of tools. Reusing the shell verifier avoids
two definitions of a good installation. **B**, retaining aliases and a pin
manifest, changes less setup code but keeps a second image contract.
**C**, separate runtime assertions, offers independence but duplicates the
Git and executable checks. Use independent failure probes instead.

## Contracts

- In `scripts/bats-tools.sh`, add a read-only `check-installed` action alongside
  `setup` and `check`. Use the checkout Dockerfile's three unique numeric pins.
  Locate BATS with `asdf where bats "$pin"` and both libraries directly in
  `/usr/local/share`. Verify the exact core version and test execution, and
  each library's loader, tagged HEAD and tracked contents using the existing
  isolated Git and scratch probes. Report the failing tool and expected pin.
  This action needs neither a cache nor a lock, never fetches, and cannot
  succeed from a good cache masking a broken installation. Exercise the
  installed runner and both real libraries through `tests/run-image-tests.sh`;
  verify the runner actually selected reports the Dockerfile version too.
- Keep `check` cache-only and offline. For `setup`, prefer valid cached tools,
  then independently verified installed tools, then fetch only missing or
  rejected pins. Missing asdf on a CI host is a normal miss. Keep safe paths,
  isolated Git, locking, staging and validation before publication. Use a
  fixture asdf command and isolated library root in tests; remove reliance on
  the seed's Dockerfile and aliases, even on the previous base. Never modify
  installed tools. Leave exact fixture wiring to the builder.
- Replace the Python call in `.devcontainer/post-start.sh` with a small Bash
  prerequisite command shared with runtime BATS. Retain Bash 4+, Git, jq,
  GNU Make, GNU sed, GNU coreutils, Python 3.10+ (parse `python3 --version`
  numerically), venv and ensurepip CLI availability, and exact `pre-commit
  4.7.0`. Keep tool-specific errors, stage diagnostics, exit propagation,
  Git cleanup and checkout-root isolation. Let setup handle missing BATS
  pins; startup must not reject an otherwise usable older image. Preserve
  the order: prerequisites, checkout, setup, parser, hooks.
- In `tests/runtime/test-base-runtime.bats`, exercise the prerequisite command,
  run Git and jq, create a disposable venv with pip, check both system and
  venv pip, `pipx --version` and `cz version`. Use CLI calls only. Leave
  file, Updatecli, yq and Runner.Server coverage intact.

## Failure coverage and retirement

Prove replacements first in disposable fixtures, then remove overlap.

| Current coverage | Failure to preserve or reason to retire |
| --- | --- |
| Runtime prerequisite case and startup recorder | A bad tool must stop real startup. Substitute a wrong pre-commit version, require both diagnostics and no setup, parser or hook installation, restore and require successful startup in the same isolated checkout. Retain stage failures, foreign Git state, spaced paths and hook preservation. Probe old Python and missing jq. |
| Inline version checks and venv smoke | A tool can be present but unusable. Move version checks to the shared command; keep real offline venv creation and pip execution in the image. |
| Missing seed alias, seed pin mismatch and Python cache check | Aliases, copied pins, manifest, PyYAML and Ruff test-venv versions cease to be products. Replace their useful signal with direct rejection of wrong or broken BATS and stale, absent or modified helpers, including with a valid cache. Restore and show success. |
| BATS setup fixtures | A clean checkout might fetch unnecessarily, trust stale data or write to the wrong place. Keep per-tool fallback, warm reuse, cache safety, concurrency, nested execution and inherited Git isolation; change the fixtures to represent actual installs. |

Extend the existing startup and BATS suites. If another source suite becomes
necessary, register it and verify selection in the same change. No new Go or
repository-authored Python is needed. Recheck callers, then remove the entire
Dockerfile seed block, `tests/test_helper/test_environment.py` and
`tests/requirements.txt`. Correct stale comments without changing parser behavior.

## Verification and delivery

1. Build the native base from clean source. Before setup, mount the checkout
   at `/repo` and run `bash /repo/tests/run-image-tests.sh` with networking
   disabled and no prefilled checkout cache. Confirm no seed or cache was
   needed. Record architecture, image identity, command and result.
2. Identify the previous published base by digest. On it and the new base,
   run fresh and warm `make setup_tests` offline with matching pins. Check
   for fetch attempts and replacement of valid tools. On a seedless CI-like
   host allow explicit cold setup to fetch, then verify warm reuse offline.
   Provision parser and hook dependencies separately where needed.
3. After setup run `bash tests/run-bats.sh` for BATS setup, startup and
   source selection, then `make test_source` offline. Record results by
   environment and compare any Updatecli mismatch with the unchanged baseline.
   Do not change unrelated pins or count a failed run as passing.
4. Recheck wiki Source maps before edits. Update contributor guidance, links
   and affected pages together, dating edited pages. Preserve the local
   RM-013 edits. Audit the whole wiki and roadmap, report findings by page
   and line before fixes, fix drift and recheck.
5. Verify the integrated commit on the actual default branch from a clean
   snapshot before recording delivery. Capture files, checks and results;
   keep `planned` and record gaps if essential evidence is missing. Separate
   local results from hosted CI and publication. Refresh the summary and
   recheck eligibility without starting another project.

## Wiki context used

[Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) locate
callers. [Architecture](../../wiki/architecture.md), [configuration](../../wiki/configuration.md)
and [operations](../../wiki/operations.md) explain published-base startup.
[Testing](../../wiki/testing.md) separates source and image gates.
[Open questions](../../wiki/open-questions.md) records historical publication;
[roadmap](../../wiki/roadmap.md#rm-016) records the prerequisite and prior limits.

## Source-grounding notes

- **Confirmed-from-source:** `Dockerfile` installs core via asdf and clones
  tagged libraries before seeding. `scripts/bats-tools.sh` gates reuse on
  copied metadata. `.devcontainer/post-start.sh` and the runtime suite call
  the Python helper; `tests/test-container-startup-support.bats` records it.
  `tests/run-source-tests.sh` already uses shell `check`. The workflow
  invokes Make and `scripts/ci/workflow-parser.sh` owns its own environment.
- **Inferred-from-source:** Both bases can use one discovery path. The
  [original dispositions](2026-12-18-bats-first-design.md) predate the
  shell verifier and do not justify retaining private seed assertions.
- **Still-uncertain:** Previous-image identity, native build storage, actual
  offline results and the known `.tool-versions` Updatecli 0.126.0 versus
  Dockerfile 0.127.0 discrepancy require execution. Local default branch
  `main` is ahead of the remote; local integration does not establish publication.
