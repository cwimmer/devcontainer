# RM-014: Provision pinned BATS dependencies independently

## Intent and scope

Prove that the base Dockerfile's pinned `bats-core`, `bats-support` and
`bats-assert` work together without a Python virtual environment. Add one
standalone Bash command. Keep the repository independently usable through its
current Make, post-start, CI and source-test entry points. Preserve the image
seed, version pins, Python checks, Ruff, downstream Python tooling, unrelated
checks and local changes. Add no Python, including inline code or fixtures.

## Approaches

1. **Copy matching image tools into a separate BATS cache (owner-selected
   design).** Reuse the installed files and fetch only tools that are missing
   or stale. Copying a small tree makes the resulting cache independent of the
   image paths and lets validation reject cache symlinks uniformly.
2. **Link to matching image tools from the cache.** This saves the copy and
   resembles the current Python helper, but validation must authenticate
   intentional links, and moving or replacing an image target breaks the cache.

## Command contract

- `bash scripts/bats-tools.sh setup` provisions and verifies the tools.
  `bash scripts/bats-tools.sh check` only verifies. Both print one absolute
  environment path to stdout on success, with diagnostics on stderr. The
  environment provides `bats/bin/bats`, `bats-support`, and `bats-assert`.
  Callers can invoke BATS by absolute path and set `DEVCONTAINER_BATS_LIB_PATH`
  to that directory for the existing shared loader.
- Locate the base Dockerfile relative to the script, independently of the
  caller's working directory. Require exactly one `ARG` declaration for each
  of `BATS_VERSION`, `BATS_SUPPORT_VERSION` and `BATS_ASSERT_VERSION`, with
  an explicit numeric `major.minor.patch` value. A second declaration counts
  as a duplicate even if its value is malformed or missing. Diagnose the
  offending pin before writing anything.
  The three versions alone select the cache entry; unrelated image pins and
  Python identity or requirements have no effect.
- Default to `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats`, with an
  absolute `DEVCONTAINER_BATS_CACHE` override. Treat an empty override as
  unset. Require a cache outside the checkout; diagnose missing or unsuitable
  cache paths and missing command prerequisites.
- Validate bats-core by running the selected executable by absolute path.
  Require both the exact pinned `--version` output and successful execution of
  one trivial BATS test. Run the probe in disposable scratch space outside the
  environment being checked, without inheriting BATS runner state or resolving
  another BATS from `PATH`. Use the same probe for a published cache, staged
  tools, and the image candidate before reuse.
- Reuse tools from the existing `/usr/local/share/devcontainer-test-setup`
  seed per tool. Require its matching Dockerfile pin and the same verification
  used for the cache: the version and execution probe for bats-core, or the
  required files, pinned tag at `HEAD`, and clean tracked contents for a
  library. The image-created aliases under `tools/` are expected; treat image
  input as trusted and allow a fixture to supply a different trusted seed. Do
  not copy unsafe links into the cache. For anything missing, incomplete or
  stale, provision the matching `v<version>` tag from the corresponding
  `bats-core` organization repository.
- For both provisioning and validation, isolate Git from inherited `GIT_*`
  variables and caller/system Git configuration. Verify each library in its
  own checkout: both the expected tag and the tracked-file comparison must
  come from that checkout, even when another repository was selected by the
  caller.
- Reject unsafe links at and above the cache root and within tool entries
  before executing a cached tool or loading a library. Check must diagnose an
  absent, incomplete or stale environment with the explicit setup command and
  must never create or repair cache state. Setup can replace an incomplete entry
  or unlink an unsafe entry within the cache, without following links to read,
  execute or delete their targets. Reject unsafe cache roots rather than
  repairing them.
- Serialize setup for a shared cache. Recheck under the lock, build in a private
  staging directory on the same filesystem, then publish only a verified
  environment. A failed attempt must not expose half-installed tools as ready.
  Repeating setup with valid tools succeeds offline without reinstalling, even
  if the image seed or fetch source is no longer available.

## Test dispositions

Extend `tests/test-bats-support.bats`, already selected by
`tests/run-source-tests.sh` and asserted in `tests/test_validation_contracts.py`.
Use disposable spaced paths, a restricted tool `PATH` without Python or a
venv, independent cache and image-seed fixtures, and real tagged local
repositories. Use a recording Git wrapper to map approved fetches to those
fixtures and fail unexpected fetches, including any attempt during warm
checks. Exercise real BATS and both real libraries in a nested BATS suite
using `tests/test_helper/common.bash`; assert the expected repository root and
exercise both support and assertion behavior.

| Existing coverage | Failure it prevents today and disposition |
| --- | --- |
| Python environment pin and fingerprint checks | The active setup accepts invalid pins, uses stale BATS, or ignores a Python requirement/interpreter change. Keep for the active setup. Exercise missing, duplicate, malformed and changed values for all three pins plus an unrelated image pin change against the new command. |
| Python cache fallback, incomplete setup, failed setup, warm reuse and repair checks | The active setup writes under the caller's checkout, accepts an incomplete environment, or installs on verification. Keep. In BATS, inspect writes with empty overrides and verify failed cold provisioning never publishes an environment. Separately damage a previously working published cache and prove offline diagnosis, explicit repair, and offline warm reuse. |
| Python helper-loading check | The shared loader breaks on a spaced library path or resolves a nested suite against the wrong checkout. Keep the existing Python checks in this project; the new BATS case exercises the actual loader, executable and helper behavior together. |
| Python image-tool reuse and prerequisite checks | The active setup reuses the wrong tools or startup proceeds without a supported published seed, GNU tooling, Python or pre-commit. Keep. Prove that matching tools avoid fetches, only missing, incomplete or stale tools are provisioned, and a missing standalone prerequisite is named. With the same execution component removed from a matching seed, assert that its version still reports correctly but only bats-core is fetched. |
| Python inherited-Git checks | Inherited selectors can hide a valid library or let an invalid library pass by reading a foreign repository. Keep. With conflicting `GIT_DIR` and `GIT_WORK_TREE`, prove the matching libraries are reused without fetching. Then make one library stale or modify a tracked file, and give the unrelated repository the expected tag and clean tracked contents. Require a fetch only for the invalid library and verify the unrelated repository remains unchanged. |
| Python symlink and lock checks | The active setup can follow an unsafe entry or let competing writers enter setup at once. Keep. Assert link targets are untouched, including an execution sentinel. Start two overlapping setups and require both to succeed with one usable published environment and no duplicate provisioning. Assert the outcome rather than the lock implementation. |
| Existing `test-bats-support.bats` cases | They catch loss of the upgrade target, base image pin declaration, asdf installation/plugin and generated defaults, and consumer documentation. A synthetic pin fixture cannot replace those checks. Keep all five cases. |

The [BATS-first inventory](2026-12-18-bats-first-design.md#test-decisions)
guides these dispositions. The Python helper remains in use by the current
entry points, so no overlapping Python checks are retired in RM-014.

## Verification and delivery

1. In separate disposable fixtures, verify both failure paths:
   - Force cold provisioning to fail. Require setup failure with no published
     entry and require offline check to report missing setup.
   - Provision a valid environment and run the nested suite. Remove
     `bats/libexec/bats-core/bats-exec-test` and assert that the exact pinned
     `--version` still succeeds. Disable fetching; check must fail, name the
     incomplete BATS runtime, and give the explicit setup command. Verify
     that check neither changed the published entry nor attempted a fetch.
     Allow fixture provisioning for explicit setup, rerun the nested suite,
     then disable fetching again and require warm setup to reuse the same
     installed files without replacing them. Use this case for red/green:
     bypass the execution probe in a disposable command copy, show that the
     damaged cache is incorrectly accepted, and restore the probe and rerun.
2. Exercise inherited Git state with disposable image, cache, and unrelated
   repositories and the recording Git wrapper. On a fresh cache, inject
   `GIT_DIR` and `GIT_WORK_TREE` pointing at an unrelated repository that
   lacks the expected tags. Require both matching libraries to be reused with
   no fetch. On a second fresh cache, retain the conflicting selectors but
   give the unrelated repository the affected library's expected tag at
   its `HEAD` and a clean work tree. Leave the actual library at the pinned
   tag and modify a tracked file. Require exactly the damaged library to be
   fetched and verify that the installed libraries work. Compare the
   unrelated repository's refs, index, config and work tree before and after
   each invocation. Keep the fixture isolated from caller/system Git
   configuration throughout.
3. Verify source validation offline after setup:
   `bash tests/run-bats.sh tests/test-bats-support.bats` and `make test_source`.
   The outer runners still use their existing setup; the fixture proves the
   standalone command works without it. Where the installed image seed is
   available, also run standalone setup and check with that seed, a disposable
   empty cache, a restricted `PATH` and fetching disabled.
4. Update `CONTRIBUTING.md` and affected wiki claims, links and Source maps.
   Search every wiki Source map for the changed paths, including old names
   and deletions, and set edited wiki pages' `updated:` to the edit date. Run
   the full repo wiki audit and personal roadmap checks; report findings by
   page and line before fixing drift, then recheck.
5. Verify the integrated commit on the actual default branch before marking
   RM-014 delivered. Record files, commit, checks and results; distinguish
   source validation, local reuse of installed image tools, fresh image
   validation, hosted CI and publication. If essential evidence is missing,
   retain the prior status and record the gap. Refresh the roadmap summary,
   check dependencies and conflicts, and report the next eligible project
   with a copyable roadmap ID or explain the blocker. Stop there.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) locate
  the setup, runner, helper and contributor guide.
- [Roadmap](../../wiki/roadmap.md#rm-014) establishes eligibility and separates
  this command from the later source-runner and startup cutover.
- [Architecture](../../wiki/architecture.md) and
  [configuration](../../wiki/configuration.md) explain the image seed and
  existing environment configuration.
- [Testing](../../wiki/testing.md) and [operations](../../wiki/operations.md)
  distinguish source validation, startup and image verification.
  [Open questions](../../wiki/open-questions.md) records historical
  publication evidence, which does not verify this project.

## Source-grounding notes

- **Confirmed from source:** The [Dockerfile](../../../Dockerfile) installs
  BATS through asdf, clones both helpers at pinned tags, and links all three
  into the image seed. The [Python setup](../../../tests/test_helper/test_environment.py)
  verifies version/tag and library checkout changes, but couples provisioning
  to a venv. The [environment regressions](../../../tests/test_validation_environment.py)
  cover that active setup, and the [shared loader](../../../tests/test_helper/common.bash)
  already quotes the library path. The [source runner](../../../tests/run-source-tests.sh)
  and its [selection regression](../../../tests/test_validation_contracts.py)
  include the existing [BATS support suite](../../../tests/test-bats-support.bats).
  In a disposable copy of the installed BATS 1.14.0 tree, removing
  `libexec/bats-core/bats-exec-test` left `--version` working but caused a
  one-test run to fail without executing its test body.
- **Inferred from source:** The installed tool trees can seed a separate cache
  without changing Dockerfile, startup or runner interfaces.
- **Still to verify:** Red/green, cold and warm setup, actual image-tool reuse,
  and integrated source checks. GitHub reported `main` as the default branch
  at `2019ffe`; recheck at integration. Local results do not establish hosted
  CI success or publication.
