# RM-006: Protect the remote update sequence

## Intent and scope

Keep direct Make upgrades pin-only, and protect the remote driver's validation
sequence even when no pins change. Replace `RemoteUpdateTests` with BATS and
close gaps in the existing Make routing cases. The checkout must remain usable
without any later roadmap work. Leave the Make recipes, remote driver, and image
behavior unchanged. No live update, image build, or publication is needed. Use
BATS, Bash, and existing CLI tools; add no Python code or fixtures, and preserve
downstream Python tooling.

## Approaches

- **Selected (owner endorsed the approach on 2026-12-19):** Run the real driver
  against recording Make and Git stubs in a dedicated BATS suite. Extend the
  existing Make routing cases for the separate pin-only contract. This isolates
  the two entry points and makes every failure deterministic.
- **Use real Git behind a recording wrapper:** This would also exercise index
  behavior, but requires additional repository state and configuration. Exact
  staging arguments and behavior on a failed Git call cover the driver's part
  of the contract.

## Scenarios and test dispositions

| Failure to prevent | Observable check |
| --- | --- |
| An unchanged update skips validation, or the driver runs from the caller's directory, stages the wrong files, or reorders work. | Call the actual driver by absolute path from a sibling of a disposable checkout whose path contains spaces. The stubs make no pin edits and return empty status and diff output. Require exit `0` and the complete ordered trace below, including the fixture root as the working directory for every command and each argument as a separate field. |
| A Make or Git failure is swallowed or followed by more work. | Inject a known nonzero status at each of the seven stages in turn. Require that exact status at the caller and compare the log with the expected prefix, including the failing call and excluding every later call. |
| `make upgrade` or an individual `upgrade-*` target refreshes hooks, stages files, sets up tests, runs tests, or builds images. | Fold forbidden-call checks into the existing executed aggregate and individual Make routing cases. Use fixture-local sentinels for pre-commit, Git, setup, source validation, and Docker; record forbidden attempts so an ignored failure cannot hide them. Retain the expected Updatecli arguments and aggregate edit/order checks. |
| An upgrade targets the wrong pin or modifies unrelated files. | Keep the existing native Updatecli cases that observe real pin edits, unchanged unrelated bytes and backups, and unchanged repeat runs. Keep aggregate partial-edit and stop-on-first-failure coverage. |

The expected remote trace is independent of the driver under test:

```text
make pre-commit
make upgrade
git add -- Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 .pre-commit-config.yaml
git status --short
git diff HEAD
make setup_tests
make test_all
```

Use the shared BATS loader and fresh fixture paths under BATS temporary storage.
Copy the driver for execution; use a controlled tool path and environment so the
recorders cannot fall through to real Make or Git. Log outside the checkout.
For routing checks, run the real Makefile with the existing Updatecli fixtures
and fixture-local guards. Keep the aggregate dry-run check for its distinct
purpose: printing every route without executing the updater. Treat the original
test dispositions as guidance; demonstrate equivalent detection before removing
any overlapping assertions. The pin-only Python test removed by `e5e6744` stays
retired.

## Registration and verification

Register `tests/test-remote-update-support.bats` in `tests/run-source-tests.sh`
and add it to the explicit selection list in
`tests/test_validation_contracts.py` in the same change.

While `RemoteUpdateTests` is still present, pass the replacement on the
original driver. In a disposable copy, make the driver skip `test_all` when
the diff is empty. Require the replacement to fail on the missing final call,
then rerun with the original driver before removing `RemoteUpdateTests`. Prove
any Make coverage used to remove overlap with a disposable Makefile regression.
Keep the regressions out of the committed tree. Run the final checks:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats tests/test-remote-update-support.bats
make test_source
```

A stubbed `test_all` establishes invocation only. `make test_source` is local
source verification; neither check establishes image, CI, or publication results.

## Documentation and delivery

Update the contributor guide and affected wiki pages in the implementation
change. Grep every wiki `## Source map` for changed and removed paths; move
current remote-driver coverage references from the Python contracts to the new
suite, preserve historical records, and set each changed wiki page's `updated:`
to the edit date.

After integration, inspect the implementation commit and verify the outcome on
the actual default branch. Record the outcome, commit, files, checks, and
results. Mark RM-006 delivered only after that verification; otherwise retain
its prior status and document the gap. Refresh the roadmap summary. Run the
full repo-wiki-superpowers audit with personal-repo-wiki roadmap checks and
llm-wiki if available; report findings, fix drift, and recheck. Keep local
evidence distinct from CI and publication. Report the next eligible project's
title, rationale, and copyable `Roadmap ID = RM-…` line, or report the blocker.
Do not design or start that project.

## Wiki context used

- [Index](../../wiki/README.md) locates the relevant pages;
  [roadmap](../../wiki/roadmap.md#rm-006) identifies RM-006 as planned, next, and
  free of prerequisites.
- [Repo map](../../wiki/repo-map.md) maps the suites and fixture helpers;
  [testing](../../wiki/testing.md) explains explicit source-suite selection and
  the offline boundary.
- [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md)
  distinguish direct pin editing from the remote validation gate.
- [Open questions](../../wiki/open-questions.md) provides the limits of historical
  runtime and publication evidence.

## Source-grounding notes

- **Confirmed:** The [driver](../../../scripts/update-devcontainer.sh) changes
  to its checkout root and runs the seven commands unconditionally with
  fail-fast shell behavior. At baseline `5b0ed76`, the
  [Python contracts](../../../tests/test_validation_contracts.py) exercise the
  unchanged path and four Make failures, but do not assert the working directory
  or argument boundaries or inject Git failures. The
  [Makefile](../../../Makefile) routes eighteen upgrades to Updatecli. The
  [OpenCode suite](../../../tests/test-opencode-support.bats) and
  [aggregate fixture](../../../tests/test_helper/aggregate-updatecli.bash)
  already check routing, edit outcomes, and failure handling. Some dry-run
  cases reject extra validation work, but do not check for Git staging. The
  [BATS-first design](2026-12-18-bats-first-design.md) is the original inventory.
- **Inferred:** Existing route and native-manifest cases can establish the
  pin-only behavior without a second routing matrix or production changes.
- **Still to verify:** The disposable regression results, focused and complete
  source checks, and delivery evidence on `main`, which GitHub identifies as
  the default branch. The standalone `wiki-context` skill was unavailable;
  repo-wiki-superpowers supplied the wiki context workflow.
