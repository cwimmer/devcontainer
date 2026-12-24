# REUSE CI: gate publication only

## Intent and approaches

Expose missing or invalid copyright and licensing information in a dedicated
check on every existing image workflow trigger.

- **Publication only (selected):** require REUSE for tag promotion while
  preserving `build` as the source and native image result.
- Independent check only: preserves publication but permits noncompliant releases.
- Gate `build` and publication: also makes licensing failures fail the aggregate
  check and requires changing its contract.

## Audit compatibility (proposed for approval)

Keep the integrated job and also install `.github/workflows/reuse.yaml`
verbatim from the [FSFE example pinned by DC0011](https://github.com/fsfe/reuse-action/blob/6ac5c823270d369f01e3c491c708f706f2bdc355/README.md#L30-L49).
Preserve its existing FSFE copyright and CC0 notice, whitespace and final LF.
The installed `devcontainer-audit` checks the exact bytes for public repositories
(`cmd/devcontainer-audit/reuse_workflow.go`, `checkReuseWorkflow`, in the
external dotfiles checkout). Renaming a job or adding `workflow_call` fails
that check. The standalone workflow cannot satisfy a same-workflow `needs`
dependency or cover manual dispatch by itself.

This choice runs lint twice on pushes to `main` and PRs targeting `main`.
Other pushes and PRs run the standalone workflow; dispatch runs only the
integrated check. Only the integrated result gates publication. The standalone
example requires `ubuntu-latest` and `actions/checkout@v4` with default ref
and credential persistence. Keep `contents: read` and limit these exceptions
to this exact file. If those exceptions are unacceptable, the audit rule
would need to change outside this repository.

## Integrated workflow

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
Add a BATS check of the standalone file's SHA-256 against the DC0011 example
(`3ab169e37733f0dfddffeb57a6f022fa286c7599f4a1b1f65076a62b2d1039fa`).
Document the upstream source beside the assertion. Exclude only
`^\.github/workflows/reuse\.yaml$` from the existing yamllint hook in
`.pre-commit-config.yaml`: strict yamllint rejects the mandatory 86-character
SPDX line and unquoted `on`. Keep actionlint on both workflows and strict
yamllint on all other matching files. Add no local REUSE hook or dependency.

Run `make test_source`, applicable pre-commit hooks and `devcontainer-audit .`.
Require DC0011 to clear; DC0010 checks local CLI availability separately and
is outside scope. Check default lint with compliant and missing-metadata
fixtures when a REUSE 6 runtime is available; confirm the latter exits nonzero
and identifies the affected path. Record the checkout's lint result before
enforcement and distinguish it from the workflow contract test results. Update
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
- **Confirmed:** `devcontainer-audit .` reported DC0011 and DC0010. The
  canonical example passed actionlint on stdin and failed strict yamllint
  on the two findings above. No wiki Source map cites the new workflow or
  this spec. Recheck affected Source maps at implementation time.
- **Inferred:** Expect failed lint and blocked tag updates pending approved
  copyright and license declarations covering in-scope files and corresponding
  license texts. Exclude remediation, ownership and policy decisions, image
  tooling and local REUSE installation from this change.
- **Still uncertain:** Exact lint diagnostics and hosted execution remain
  unverified. Workflow contract tests alone cannot establish either.
