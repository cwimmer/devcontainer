# RM-002: Separate live devcontainer checks from migration code

## Intent and scope

[RM-002](../../wiki/roadmap.md#rm-002) moves the live v2 configuration contract
into BATS and jq. The configuration and lock must still pass as checked in,
and the checks must catch meaningful regressions independently of the
volume-copy fixtures. RM-002 is planned and has no prerequisites. The copy
command, all 11 copy scenarios, unrelated Python checks, and downstream
Python and Python-based tools remain in place. This changes source validation
only; no image, startup, configuration, or Docker volume changes are needed.

## Approaches

- **Dedicated `test-devcontainer-support.bats` (selected on 2026-12-19).**
  The contract and its negative cases share one check and run without the
  updater or copy setup. This adds one source-runner registration and updates
  the selection tests.
- **Keep the jq check in `test-opencode-support.bats`.** Saves the registration,
  but focused config validation still goes through a suite that sets up the
  updater and copy fixtures for every test.

## Contract and coverage

Use a small jq contract with independent expected values. Check the real
`.devcontainer/devcontainer.json` and `.devcontainer/devcontainer-lock.json`
through the same check used for negative fixtures. Keep existing acceptance
rules: require the specified fields and types without restricting unrelated
keys. Each file must contain one valid JSON object. Report the offending file
or field on failure.

| Failure to protect against | Required check and representative negative cases |
| --- | --- |
| Wrong build or stale base | Require `../Dockerfile.OpenCode2`, context `..`, and options exactly `["--pull"]`; reject the v1 recipe, a wrong context, and a missing pull option. |
| Wrong persistence or exposure of old data/config | Require exactly `source=devcontainer-opencode2-data,target=/root/.local/share/opencode,type=volume` as the sole mount. Reject a legacy volume, a mount at `/root/.config/opencode`, an extra mount, and a wrongly typed mount. This allowlist makes a second substring blacklist redundant. |
| Startup setup is skipped, mistimed, or replaced | Require `postStartCommand` exactly `["bash", ".devcontainer/post-start.sh"]` and `waitFor` equal to `postStartCommand`. Reject a replacement string, extra arguments, the wrong wait target, or the presence of any other lifecycle hook (`initializeCommand`, `onCreateCommand`, `updateContentCommand`, `postCreateCommand`, `postAttachCommand`), even if null. |
| Feature selection or provisioning changes | Require the `ghcr.io/devcontainers/features/docker-in-docker:4` entry with an empty options object. Reject missing or wrong-major entries and a changed feature option. |
| Lock no longer identifies the approved feature release | Require the v4 lock entry's `4.1.3` version, integrity equal to the approved digest (`sha256:fae40f3c8be5a7c3b0db344c1d30341bc2c91ba38d1d5b14cd2ad72e6d65d084`), and the resolved reference exactly `ghcr.io/devcontainers/features/docker-in-docker@` followed by that digest. Reject drift in each field independently. |
| A required extension disappears | Require the existing ordered list: `ms-vscode.makefile-tools`, `redhat.vscode-yaml`, `DavidAnson.vscode-markdownlint`, `Gruntfuggly.todo-tree`, `sst-dev.opencode`. Reject a missing extension. |
| Invalid input is accepted or fails without context | Reject malformed JSON, non-object roots, and wrongly typed nested objects. Require a diagnostic naming the file or field. |

Apply each negative mutation to a fresh copy of the passing files under the
BATS temporary directory. Verify the mutation succeeds, then require a failing
contract result naming the intended field or file. Prove those cases before
removing overlapping coverage.

### Existing test dispositions

- `test-opencode-support.bats`: replace the positive config check with one
  against the real files in the new suite. Retain the copy scenarios and setup.
- `test_validation_contracts.py`: consolidate the duplicate positive case and
  replace the negative config cases with the BATS fixtures. Keep the existing
  runner tests and add the new suite name to the existing default selection
  expectation. Verify focused selection through the real wrapper. Add no new
  Python checks, fixtures, or helpers.
- `test_opencode_helpers.py`: retire the direct test of the removed Python
  config type validator and replace the malformed-config CLI case with
  observable BATS rejection and diagnostics. Keep the workflow type and CLI
  subcases in the mixed tests, as well as standalone workflow coverage.
- `data_copy_assertions.py`: remove the config branch, constants, and helpers
  used only by it. Preserve the `calls LOG SCENARIO` interface used by
  `data-copy.bash`.

## Verification and delivery

Register the new file in `tests/run-source-tests.sh` without changing the
offline guard, Python discovery, or the separation of source and runtime
suites. Run both focused suites through `tests/run-bats.sh`, confirm all copy
scenarios pass with mocked Docker, and run `make test_source`. No built-image
verification applies to this test-only change.

Update the contributor guide and affected wiki claims. Check the wiki Source
maps for citations of changed files and date each changed content page.
Report and fix semantic or structural drift identified by the combined wiki
and personal roadmap audit, then recheck the affected pages. Record delivery
only after inspecting and verifying the implementation commit on the actual
integration branch (`main` in the inspected checkout). Record its commit,
affected files, check results, and remaining gaps. Identify the next eligible
project in the handoff without starting it.

## Wiki context used

- [Roadmap](../../wiki/roadmap.md#rm-002) sets the scope, finish criteria, and
  dependency direction. The [program test review](2026-12-18-bats-first-design.md)
  is the starting inventory; test names and behavior take precedence over old line numbers.
- [Testing](../../wiki/testing.md) and [Architecture](../../wiki/architecture.md)
  establish the source and image validation boundaries.
- [Repo Map](../../wiki/repo-map.md) and [Configuration](../../wiki/configuration.md)
  locate the existing callers and describe the live v2 configuration.

## Source-grounding notes

- **Confirmed from source:** The two `.devcontainer` JSON files match the
  approved values in `tests/test_helper/data_copy_assertions.py`. The `config`
  path has both BATS and Python callers; `data-copy.bash` invokes `calls`.
  `tests/run-source-tests.sh` explicitly allows source suites, and CI already
  provisions jq before `make test_source`.
- **Inferred from source:** A standalone suite avoids per-test copy setup and
  will remain independently selectable after the migration suite is retired.
- **Still uncertain:** Mutation, full source, and integration results await
  implementation and execution.
