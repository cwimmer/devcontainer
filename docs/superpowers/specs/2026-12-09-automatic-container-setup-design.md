# Automatic dev container development setup

Status: approved by the user; approach 2 selected.

## Intent and scope

Development happens exclusively inside the configured dev container. Opening,
restarting, or rebuilding it must automatically prepare source tests and Git
hooks. No host development-tool installation or manual setup is required.

Preserve dependency pins, lint hooks, staged-change isolation, offline source
validation, CI's early source gate, full image validation, and all OpenCode
data-isolation/migration safeguards. Do not upgrade tools, change migration
behavior, or redesign validation tiers.

## Approaches

1. Build the local base automatically and pass it into the configured OpenCode2
   build. This is independent of registry publication, but adds build wiring.
2. Retain published-base inheritance. This keeps the configuration small, but
   requires verified publication before the configured container can receive
   base-image changes. **The user selected this approach.**

Do not silently switch to local-base inheritance or install missing OS tools
at startup to conceal an outdated published image.

## Image-time provisioning

The base `Dockerfile` owns everything independent of a mounted checkout:

| Prerequisite | Provisioning |
| --- | --- |
| GNU Make, Bash 4+, Git, jq, GNU sed/coreutils | Explicit Ubuntu packages; verify versions/capabilities in image checks |
| Python 3.10+ and venv support | Explicit Python/venv packages; verify that a venv can actually be created |
| pre-commit | Existing pipx installation, pinned to the existing reproducible version `4.7.0` |
| BATS and helper libraries | Existing Dockerfile ARG pins and image installations remain authoritative |
| Python test requirements | Existing `tests/requirements.txt`, through the adapted setup helper |
| Checkout hooks and their environments | Automatic post-start setup, not image-time Git installation |

Adapt `tests/test_helper/test_environment.py`, rather than introduce a second
test-dependency installer. Seed its existing content-addressed cache during the
image build using copied setup inputs and the same Python interpreter used at
runtime. Reuse the image's existing pinned BATS and helper installations when
their recorded pins and installed contents validate; do not download another
copy of matching image tools. A snapshot of the existing authoritative inputs
can record image provenance; it must not become a separately maintained pin list.

The setup helper must still support the existing CI provisioning path when no
image-provided dependencies exist. Checkout pin changes may select a new cache
and require setup downloads at startup; those are checkout-dependent setup.

## Automatic checkout setup

Add one small Bash startup script, invoked by an exact array-form
`postStartCommand` in `.devcontainer/devcontainer.json`. Set
`waitFor: postStartCommand` so readiness includes setup completion.

The script anchors itself to the mounted checkout, fails on errors, and:

1. Checks required image capabilities, including pre-commit and Python venv
   support. An outdated image produces a clear rebuild/publication diagnostic;
   startup never installs OS packages or changes tool pins.
2. Runs `make setup_tests`, reusing or repairing the authoritative dependency
   environment.
3. Runs `pre-commit install --install-hooks` to install the configured hooks and
   prepare their pinned environments. Never run `make pre-commit` or autoupdate.
4. Prints completion only after every step succeeds.

Keep setup caches outside the checkout and outside OpenCode's persistent data
volume. Use the same cache lookup for image seeding, startup, and source checks;
respect existing cache overrides. An empty overridden cache must also work.

Repeated starts validate and reuse healthy dependencies and hook environments.
Keep the existing setup lock and incomplete-environment recovery. Extend checks
where necessary so stale/missing helper libraries or broken reused image paths
cannot pass merely because a manifest exists. Failed setup remains nonzero and
retryable, without marking incomplete dependencies healthy or changing pins.
Do not override an incompatible Git hooksPath or discard existing user hooks;
surface any pre-commit installation conflict.

## Lifecycle and validation contracts

Narrow `data_copy_assertions.py` to require precisely the approved post-start
entry point and readiness setting, while rejecting other lifecycle commands
and alternate post-start payloads. Preserve exact OpenCode data mounts, the ban
on original-data/configuration mounts, Docker feature locking, extensions, and
copy/migration safeguards. Update positive and negative configuration regressions.

`make test_source` and check-only hooks must not provision dependencies or make
real image operations. Preserve the external-command denial guard and staged
isolation regressions. Startup regression tests use disposable checkouts and
controlled tools/caches; real container checks belong outside the source gate.
Keep CI provisioning automatic and retain its source-before-images ordering.

## Published-base delivery and verification

Keep `Dockerfile.OpenCode2` inheriting
`ghcr.io/cwimmer/devcontainer:latest`. Configure the dev container rebuild to
pull that base, rather than silently reuse an old cached tag.

Publication of the updated base is a release prerequisite, not an implementation
claim. Do not publish or push images without separate authorization. Until a
verified updated base is published, report fresh configured-container acceptance
as blocked, even if local-base checks pass.

Verification has distinct evidence:

1. Source regressions: cold/warm/repaired/failed provisioning; hook installation
   and reuse; failure propagation; exact lifecycle allowlist; no autoupdate or
   installation/image operations in routine source checks.
2. Applicable base and derived image checks, retaining `make test_all` and its
   both-architecture builds/native-only runtime boundary. Extend image runtime
   checks for required tools and seeded dependency readiness without installing.
3. The actual configured startup path, through a Dev Container client/CLI:
   build from the published base, use a disposable checkout and fresh test and
   pre-commit caches, allow lifecycle setup, then run `make test_source` and
   `pre-commit run --all-files` without manual provisioning. Repeat startup,
   remove/corrupt a setup artifact and verify recovery, and inject a setup failure
   to verify visible failure. Do not reuse or mutate real OpenCode data during
   this verification; a disposable configuration may change only the data-volume
   name for isolation while preserving the production build/lifecycle settings.
4. Record the published base digest actually used and its setup provenance.
   Local Dockerfile checks, configured tags, CI results, and registry publication
   are separate evidence. Explicitly report any unavailable checks.

Docker and Compose are available in the current environment. The Dev Container
CLI is not installed; test tooling availability and any required external
downloads must be reported rather than treated as successful verification.

## Documentation

Replace README's host setup section with opening/rebuilding the dev container,
waiting for automatic setup, and running checks. Reconcile directly related
host/laptop/manual-setup wording; preserve the distinction between source checks
and capable-machine full image validation. Recovery guidance should normally
direct users to restart/rebuild, not require manual provisioning. The setup
target remains available for CI, automation, and dependency-maintenance tooling.

Update affected derived wiki pages in the same implementation change:
configuration, testing, operations, architecture, repository map, and their
index as needed. Set edited dates to the actual modification date. Recheck their
Source maps and audit for drift, broken links, index coverage, and frontmatter.
Do not fix unrelated historical migration/version issues.

## Wiki context used

- `docs/wiki/README.md`: index and affected-page selection.
- `docs/wiki/repo-map.md`: setup, contract, runner, and image source locations.
- `docs/wiki/architecture.md`: published-base ancestry and validation flow.
- `docs/wiki/configuration.md`: caches, features, and OpenCode mounts.
- `docs/wiki/testing.md`: source/full boundaries and existing setup semantics.
- `docs/wiki/operations.md`: automation and publication evidence boundaries.
- `docs/wiki/open-questions.md`: pre-existing gaps kept outside this change.
- `docs/wiki/overview.md`: overall image/tool roles.

## Source-grounding notes

- **Confirmed-from-source:** `Dockerfile`, `Dockerfile.OpenCode2`,
  `.devcontainer/devcontainer.json`, `Makefile`,
  `tests/test_helper/test_environment.py`,
  `tests/test_helper/data_copy_assertions.py`, `tests/requirements.txt`,
  `tests/run-source-tests.sh`, `tests/run-image-tests.sh`,
  `tests/test_validation_environment.py`, `tests/test_validation_contracts.py`,
  `tests/test_validation_hooks.py`, `.pre-commit-config.yaml`,
  `.github/workflows/image-build.yaml`, and recent validation commits establish
  the current provisioning and validation boundaries described above.
- **Inferred-from-source:** seeding and validating the existing dependency cache
  is smaller and safer than introducing a new container-only installer.
- **Still-uncertain:** current registry contents, actual updated-image startup,
  and complete image results require observed verification.

## Implementation discretion and skill availability

The builder chooses minimal internal helper interfaces, provenance-file layout,
and test-fixture organization consistent with the contracts above. Do not add a
general provisioning framework or unrelated image changes.

The exact requested `wiki-context` and `llm-wiki` skills are unavailable.
`repo-wiki-superpowers` supplies the context workflow and audit checklist as an
explicitly disclosed substitute.
