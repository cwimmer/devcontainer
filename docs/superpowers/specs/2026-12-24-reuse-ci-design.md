# REUSE CI: gate publication only

## Intent and approaches

Expose missing or invalid copyright and licensing information in a dedicated
check on every existing image workflow trigger.

- **Publication only (selected):** require REUSE for tag promotion while
  preserving `build` as the source and native image result.
- Independent check only: preserves publication but permits noncompliant releases.
- Gate `build` and publication: also makes licensing failures fail the aggregate
  check and requires changing its contract.

## Workflow

Add `reuse` (display name `REUSE`) to `.github/workflows/image-build.yaml`
without `needs` or `if`. Use `ubuntu-24.04`, inherited `contents: read`, and
`actions/checkout@v6` at `${{ github.sha }}` with `persist-credentials: false`.
Run [fsfe/reuse-action@v6](https://github.com/fsfe/reuse-action/tree/v6)
with default `reuse lint` and let failures and diagnostics reach Actions.

Add `reuse` to `release.needs` and require `needs.reuse.result == 'success'`
alongside all existing conditions. Failure, cancellation or skipping prevents
tag promotion. Trusted builds may still stage digests. Preserve all other jobs,
triggers, permissions and concurrency.

## Verification and scope

Extend `tests/test_helper/native-workflow.jq`, the `gate` fixture in
`tests/test_helper/native-ci.bash` and `tests/test-native-ci-support.bats`.
Reject dependencies, conditional execution, privilege increases, lint overrides,
failure bypasses and missing release guards. Exercise successful and unsuccessful
REUSE results against the release condition and preserve the aggregate assertions.
Run `make test_source` and the applicable pre-commit lint hooks. Update
`CONTRIBUTING.md` and affected wiki pages together with implementation.

## Wiki context used

The [index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md)
locate the contracts. [Architecture](../../wiki/architecture.md),
[operations](../../wiki/operations.md) and [testing](../../wiki/testing.md)
describe the gates. [Open questions](../../wiki/open-questions.md) and the
[roadmap](../../wiki/roadmap.md) provide historical publication evidence.

## Source-grounding notes

- **Confirmed:** The workflow, `scripts/ci/aggregate.sh` and tests above
  separate aggregate validation from release. At `3ca2534`, tracked files
  lack SPDX headers, REUSE annotations and license texts.
- **Inferred:** Expect failed lint and blocked tag updates pending approved
  copyright and license declarations covering in-scope files and corresponding
  license texts. Exclude remediation, ownership and policy decisions, image
  tooling and local hooks from this change.
- **Still uncertain:** Exact lint diagnostics and hosted execution remain
  unverified. Workflow contract tests alone cannot establish either.
