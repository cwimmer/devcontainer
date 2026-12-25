# Manage pre-commit and REUSE pins through Updatecli

Contributors should be able to preview and upgrade either pipx tool independently
or through `make upgrade`. Keep the installed versions, hook revisions, other
tools, and existing upgrade infrastructure unchanged.

## Approaches

- **Selected: PyPI for both.** This uses the registry pipx installs from and
  gives both manifests the same policy. It needs local PyPI response fixtures.
- GitHub for pre-commit and PyPI for REUSE would reuse some GitHub fixtures
  but require two discovery policies.
- GitHub for both would need downgrade protection and could miss published
  packages. GitHub Latest returned REUSE `v6.2.0` while PyPI reported `6.3.0`.

## Proposed design

Add `ARG PRE_COMMIT_VERSION=4.7.0` and `ARG REUSE_VERSION=6.3.0` to the
Dockerfile version block. Quote each existing pipx package requirement and
expand its corresponding ARG after `==`.

Use native JSON sources in `updatecli.d/pre-commit.yaml` and
`updatecli.d/reuse.yaml` against `https://pypi.org/pypi/<package>/json`.
Require `info.yanked == false` and a canonical numeric `info.version` with
three components. PyPI already supplies bare versions. Reject missing fields,
prereleases, malformed values and transport failures without editing files.
Use the registry's current release without scanning historical releases.
Each native file target matches only its own Dockerfile ARG. `pipeline diff`
previews changes; `pipeline apply` leaves an equal pin untouched.

Append phony `upgrade-pre-commit` and `upgrade-reuse` to `UPGRADE_TARGETS`.
Use the existing apply flags and sequential loop, including under `make -j`.
Keep earlier edits on failure and skip later targets. Upgrades create no
backups, commits or pushes. Leave `make pre-commit` and its hook updates intact.

Use one small Bash reader for `PRE_COMMIT_VERSION` in startup/runtime validation
and the CI source job. Read the checkout's Dockerfile relative to the script,
require exactly one literal numeric triple, and fail on missing, duplicate or
invalid declarations. Compare the full `pre-commit --version` output with
`pre-commit <pin>` and install `pre-commit==<pin>` in the CI venv. Keep the
existing Updatecli action version reader unchanged. An older image must still
fail startup after a pin bump until the matching image is available.

## Verification and documentation

Extend offline BATS fixtures to run real Updatecli against local PyPI JSON.
Check diff without writes, exact single-pin edits, repeat applies, invalid
responses, unavailable sources and missing targets. Extend individual and
aggregate routing checks for all 21 targets, serial execution and early failure.
Use disposable Dockerfiles to exercise changed pins, exact matches, mismatches,
invalid declarations and CI provisioning. Keep real hook installation coverage.
Check both installed versions in runtime BATS and run `make test_source`.

Update `CONTRIBUTING.md` and affected wiki pages with the 21-target count,
preview commands, PyPI policy, pipx installation and pin-derived requirements.
Leave historical records intact.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md): source locations.
- [Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md): upgrade order and side effects.
- [Configuration](../../wiki/configuration.md) and [testing](../../wiki/testing.md): pin and validation boundaries.
- [Open questions](../../wiki/open-questions.md): no outstanding decision affecting this change.

## Source-grounding notes

- **Confirmed-from-source:** `Dockerfile` uses inline pipx pins (commit
  `00695cc` supersedes the wiki's apt description). `Makefile` lists 19 targets.
  `scripts/image-prerequisites.sh`, `.github/workflows/image-build.yaml` and
  `tests/test-container-startup-support.bats` repeat the pre-commit version.
  `updatecli.d/nodejs.yaml` and `updatecli.d/updatecli.yaml` demonstrate native
  JSON extraction and file targets.
- **Inferred-from-source:** `tests/test-opencode-support.bats` and
  `tests/test_helper/aggregate-updatecli.bash` can cover the new routes with
  small fixture extensions.
- **Still-uncertain:** Future PyPI version formats may differ. Unsupported
  formats should fail visibly. Native manifest behavior and built images
  remain to be verified during implementation.
