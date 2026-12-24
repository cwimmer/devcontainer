# REUSE CI: standalone check for DC0011

## Requirements and approach

Add exactly one REUSE workflow at `.github/workflows/reuse.yaml`. Copy
[the pinned FSFE example, lines 30–49](https://github.com/fsfe/reuse-action/blob/6ac5c823270d369f01e3c491c708f706f2bdc355/README.md#L30-L49)
byte for byte, including both SPDX notices, all whitespace and the final LF.
Omit the Markdown fences.

GitHub Actions runs the check independently on `push` and `pull_request`.
Leave `.github/workflows/image-build.yaml` unchanged. Add no integrated job
or REUSE dependency. Preserve all existing build, validation and publication
behavior regardless of the REUSE result.

In `.pre-commit-config.yaml`, add `exclude: ^\.github/workflows/reuse\.yaml$`
only to the existing yamllint hook. Keep strict yamllint for all other
matching files and actionlint for both workflows.

## Scope

Leave `devcontainer-audit` and unrelated findings alone. Add no local REUSE
tools, hooks, dependencies or test infrastructure. The owner will handle
licences, copyright declarations and REUSE configuration separately.

## Acceptance checks

- Confirm `devcontainer-audit .` no longer reports DC0011. Review the diff
  for a single REUSE workflow and only the scoped yamllint exclusion.
- Run `make test_source` and the applicable pre-commit checks, including
  actionlint on both workflows. All must pass.
- On GitHub Actions, confirm the independent check reaches REUSE lint.
  The first run is expected to fail because licensing information is missing.
  A workflow setup failure would still need investigation.

## Wiki context used

The [repo map](../../wiki/repo-map.md) locates the lint hooks and workflow.
[Architecture](../../wiki/architecture.md) describes the image checks and
publication conditions that remain unchanged.

## Source-grounding notes

- **Confirmed:** The external `cmd/devcontainer-audit/reuse_workflow.go`
  compares the exact file contents for public repositories. The pinned
  example passes actionlint. Strict yamllint flags the 86-character SPDX
  line and unquoted `on`, requiring the file-specific exclusion.
- **Expected:** Missing licensing information explains the anticipated
  compliance failure. Hosted execution and diagnostics remain unverified.
