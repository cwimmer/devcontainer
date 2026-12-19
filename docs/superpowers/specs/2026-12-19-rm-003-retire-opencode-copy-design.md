# RM-003: Retire the one-time OpenCode volume copy command

## Intent and scope

Retire the completed migration's copy command and its dedicated fixtures. The
checkout must still verify its OpenCode v2 storage configuration independently
and pass the source gate without a follow-up project. Leave the storage and
startup configuration in place. Do not add a replacement migration command,
Python code, or any operations on real Docker volumes.

## Approaches

- **Selected (owner, 2026-12-19): one cleanup commit.** Prove the existing
  storage check before removal, then delete the command and its test
  infrastructure together. Verify the Docker guard in a disposable fixture.
- **Two cleanup commits:** first scope the copy fixture to the 11 copy tests,
  then delete it. This would make the isolation transition independently
  reviewable, at the cost of a temporary change to code slated for removal.

## Cleanup and verification

Delete `scripts/prepare-opencode2-data.sh`; `tests/test_helper/data-copy.bash`,
`data-copy-docker.py`, and `data_copy_assertions.py` under `tests/test_helper/`;
and the 11 data-preparation tests, helper load, and `setup_data_copy` call in
`tests/test-opencode-support.bats`. Keep `setup_updater` and the image fixtures.

| Copy test | Failure it protects against |
| --- | --- |
| Help and malformed arguments | Help or bad input reaches Docker, or bad input returns the wrong status. |
| Missing source and existing destination | An absent source or existing destination still permits creation or a helper mount. |
| Preflight failures | Docker, inspection, image, or helper errors still permit creation or transfer. |
| Running consumers | A writer goes unreported, or the command creates a destination, stops a consumer, or removes it. |
| Verified copy | An unsafe helper invocation or an unchecked copy is reported as successful. |
| Docker endpoint precedence | The reported endpoint disagrees with the active context and host overrides. |
| Destination populated at mount time | Transfer overwrites a concurrent writer's data or deletes the destination. |
| Consumer appears after creation | Transfer proceeds without detecting a newly attached writer. |
| Partial destination on failure | Failure or interruption deletes the destination or misreports its state. |
| Standalone invocation with spaces | The script depends on checkout files or splits a spaced path or image argument. |
| `sh` and `dash` parity | Success or malformed-argument behavior changes with the shell. |

These are copy-command behaviors and need no replacements. For live storage,
run the existing devcontainer suite before and after the cleanup: it must
accept the checked-in config and reject fixture copies with the old volume name
or wrong mount target, with `mounts` in the diagnostic.

To exercise offline isolation after cleanup, use a disposable source fixture
with the surviving OpenCode suite setup and fake `DOCKER_HOST` and
`DOCKER_CONTEXT` values. Check that `docker` resolves to the runner's deny
guard before invoking it. Swallow the command status in the probe and require
the outer runner to report `unmocked external command: docker` and exit `97`.
Run the intact OpenCode suite with the same fake overrides to verify that its
image, updater, and loopback fixtures still work. Do not retain the probe.

Run all three acceptance checks:

```sh
bash tests/run-bats.sh tests/test-devcontainer-support.bats
bash tests/run-bats.sh tests/test-opencode-support.bats
make test_source
```

Search tracked callers and current docs and grep every wiki `## Source map`
for changed or removed paths. Update affected guides and wiki pages alongside
the cleanup; preserve historical records and replace the RM-002 delivery
record's deleted-file link with a link at the verified RM-002 commit. Date
each changed wiki content page. Verify the integrated cleanup commit on the
default branch (`main`), then record the commit and results or gaps, refresh
the roadmap summary, audit the full wiki and roadmap, fix drift, and recheck.
Distinguish local integration from remote state. Identify the next eligible
project without starting it.

## Wiki context used

- [Wiki index](../../wiki/README.md) locates the current wiki pages.
- [Roadmap](../../wiki/roadmap.md#rm-003) and [BATS-first test inventory](2026-12-18-bats-first-design.md#existing-bats-119)
  establish the prerequisite, project boundary, and original test dispositions.
- [Repo map](../../wiki/repo-map.md) maps the script and fixture sources.
- [Architecture](../../wiki/architecture.md#persistent-data) and
  [configuration](../../wiki/configuration.md#devcontainer-and-opencode) identify the live mount.
- [Testing](../../wiki/testing.md#source-and-commit-gate) identifies the source runner,
  checks, and offline guard; [open questions](../../wiki/open-questions.md) provides
  the boundary for prior runtime and publication evidence.

## Source-grounding notes

- **Confirmed:** RM-002 merge `8e6b7e1` is an ancestor of local `main`.
  [`test-devcontainer-support.bats`](../../../tests/test-devcontainer-support.bats)
  exercises the actual config and lock and rejects mount mutations through
  [`devcontainer-contract.jq`](../../../tests/test_helper/devcontainer-contract.jq).
  The copy fixture shadows Docker and clears its host and context overrides.
  [`run-source-tests.sh`](../../../tests/run-source-tests.sh) supplies a separate
  Docker/curl/wget deny guard. The image fixture supplies its own Docker stub;
  updater discovery is stubbed or uses local fixtures. The [contributor guide](../../../CONTRIBUTING.md#source-testing)
  already lists both suites independently.
- **Inferred:** Removing the copy fixture will expose unmocked Docker calls to
  the runner guard without affecting independently mocked calls.
- **Still to verify:** Baseline and post-cleanup storage results, the isolation
  probe, the three acceptance checks, and verification of the integrated commit.
