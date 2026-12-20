# Native Parallel Image CI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Shorten elapsed CI time while publishing only the six native images that passed verification together.

**Architecture:** Start source validation beside two native runners. Each runner retains a verified OCI layout, tests the base and builds both children concurrently against that base. Trusted runs stage by digest; one serialized release job validates both records and promotes three indexes after all checks pass.

**Tech Stack:** GitHub Actions, Bash, BuildKit/Buildx, Docker, OCI image layouts, ORAS CLI, GHCR, jq, upstream kislyuk/yq in a separate host-only venv, BATS.

**Spec:** [Approved native image CI design](../specs/2026-12-20-native-image-ci-design.md) — read both documents before execution. The approved revision may still be a working-tree change; carry it into the execution worktree without losing or reverting it.

## Global Constraints

- Keep push and pull request targeting `main`, manual dispatch, and the aggregate `build` check. No new runner infrastructure or QEMU.
- `linux/amd64` → `ubuntu-24.04`; `linux/arm64` → `ubuntu-24.04-arm`. Never wait for source or the other architecture before building.
- Preserve centralized Dockerfile `ARG` placement, image contents, local `latest` defaults and Make targets. Accepted cache invalidation is not a reason to reorder instructions.
- No PR or non-main registry writes, package-write credentials or trusted cache exports. No release tag changes until all required checks pass.
- Only `ghcr.io/cwimmer/devcontainer:{latest,opencode,opencode2}`; build once, verify immutable IDs with pulling disabled, preserve provenance, never rebuild for promotion.
- Offline source tests: BATS, Bash and CLI assertions; focused Go via BATS only when necessary. No new repository-authored Python, including fixtures. Keep downstream Python tools.
- Preserve the original 30-minute v2 build and 20-minute verification bounds. Goals, not gates: under 10 minutes cold and 5 warm versus 17–25 minutes.

## Review Focus

- One good pin beside a broken second declaration must not yield a usable installer input (Task 1).
- A store-created index with a second native candidate must fail even if the first matches (Task 3).
- A warm v1 build must still fail if its loaded executable reports the wrong version (Task 4).
- A plausible `unknown/unknown` descriptor with another image's subject must block every tag (Tasks 2 and 6).
- A superseded run must neither displace a queued current release nor overwrite a newer partial release (Tasks 6–8).

---

## File map and execution conventions

Keep build, runtime, registry and release boundaries in separate `scripts/ci/` Bash files. Use `set -euo pipefail`, explicit child statuses, quoted paths, diagnostics on stderr and JSON-only stdout for record producers. The workflow owns permissions and scheduling; scripts own behavior. `tests/test-native-ci-support.bats` and `tests/test_helper/native-ci.bash` own offline scenarios and disposable fixtures. Use `tests/test_helper/common.bash` and existing `load_bats_helpers`. Do not touch the concurrent RM-007 Make image-command migration.

For each task below, add the named BATS cases to that suite. Code excerpts are assertions within the named cases; fixture helpers are defined in the owning task. Run `bash tests/run-source-tests.sh --bats test-native-ci-support.bats` for each red/green cycle, after `make setup_tests` if needed. A red must fail for the specified missing behavior, not setup. Stage only the task's listed paths, inspect `git diff --cached --check`, and commit with the indicated message; let the repository hook run. Keep the existing workflow functional until Task 7.

### Task 1: Make host pin selection deterministic

**Files:** Create `scripts/ci/updatecli-version.sh`, `tests/test-native-ci-support.bats`, `tests/test_helper/native-ci.bash`; modify `tests/run-source-tests.sh`, `.github/workflows/image-build.yaml`.

**Interfaces:** `bash scripts/ci/updatecli-version.sh DOCKERFILE` → one `updatecli=vX.Y.Z` line, or nonzero and no stdout. `pin_fixture TEXT` writes `$BATS_TEST_TMPDIR/Dockerfile`; `pin` runs the script there using the absolute repository path.

- [ ] **Red:** Register the suite in the source runner's explicit list. Add `host pin ignores image symlink` with dangling and conflicting links, comments and `UPDATECLI_VERSION_EXTRA`; add `invalid pin never emits output`:

```bash
pin_fixture 'ARG UPDATECLI_VERSION=0.126.0'
run pin
assert_success
assert_output 'updatecli=v0.126.0'
for bad in '' 'ARG UPDATECLI_VERSION' 'ARG UPDATECLI_VERSION=' \
  'ARG UPDATECLI_VERSION=v1.2.3' 'ARG UPDATECLI_VERSION=1.2' \
  'ARG UPDATECLI_VERSION=1.b.3' 'ARG UPDATECLI_VERSION=01.2.3' \
  $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=bad' \
  $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=1.2.3' \
  $'ARG UPDATECLI_VERSION=1.2.3\nARG UPDATECLI_VERSION=1.2.4'; do
    pin_fixture "$bad"
    run --separate-stderr pin
    assert_failure
    assert_output ''
    [[ $stderr == *UPDATECLI_VERSION* ]]
done
```

- [ ] Run the focused command; expect the valid pin case to fail before the script exists.
- [ ] **Green:** Replace the current `awk -F=` block from `0896c9f` with `bash scripts/ci/updatecli-version.sh Dockerfile >> "$GITHUB_OUTPUT"`. Count exact-name active declarations before validating the sole literal value; support indentation, tabs and case-insensitive instruction keywords. Reject trailing tokens, substitutions, signs and malformed defaults. Emit only at successful end. Keep `id: host_prerequisites`, `version: ${{ steps.host_prerequisites.outputs.updatecli }}`, jq, socat, venv and pre-commit 4.7.0. No `.tool-versions` reads.
- [ ] Run focused suite and `bash scripts/ci/updatecli-version.sh Dockerfile`; expect green and the current pin prefixed once.
- [ ] Commit `fix(ci): validate the Dockerfile Updatecli pin before installation`.

### Task 2: Validate the OCI graph and provenance offline

**Files:** Create `scripts/ci/oci.sh`, `scripts/ci/oci.jq`; extend `tests/test_helper/native-ci.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** `bash scripts/ci/oci.sh record DIR IMAGE ARCH` → JSON `{run_id,run_number,sha,image,arch,root,manifest,config,diff_ids,layers,attestations}`. IDs are strings from `GITHUB_RUN_ID`, `GITHUB_RUN_NUMBER`, `GITHUB_SHA`; `image` is the release tag, `arch` is `amd64|arm64`. `root`, `manifest`, `config`, `layers[]`, `attestations[]` are complete OCI descriptors, `diff_ids[]` are ordered digest strings. `oci_fixture ARCH` creates `$layout` with tiny real hashed blobs and sets test run metadata; `record` invokes the CLI for `latest`. `mutate_oci CASE` rewrites and rehashes enclosing descriptors except deliberate corruption.

- [ ] **Red:** Add `record selects runnable descriptor not first entry` with attestation first. In `reject untrusted graph` exercise each mutation from a fresh fixture:

```bash
oci_fixture amd64
run record
assert_success
jq -e '.manifest.platform.architecture=="amd64" and (.attestations|length)==1 and .config.digest != .manifest.digest' <<<"$output"
for fault in size digest wrong-os wrong-arch extra-runnable wrong-config layer-order missing-provenance foreign-subject fake-unknown; do
    oci_fixture amd64
    mutate_oci "$fault"
    run record
    assert_failure
done
```

- [ ] Run focused tests; expect missing `record` implementation.
- [ ] **Green:** Hash original `index.json` bytes and each reachable descriptor's bytes with `sha256sum`; check digest syntax before constructing paths, size, media type, platform, config and layer/diff-ID counts. Resolve nested indexes, reject missing/ambiguous leaves. Validate decompressible layer bytes against ordered config diff IDs (use gzip export, handle uncompressed fixtures). Use jq for structural checks. Recognize BuildKit attestation manifests by reference type and target digest, validate in-toto statements and subject SHA-256 against the runnable manifest, require SLSA provenance and retain associated attestations unchanged. Reject arbitrary unknown descriptors. Preserve raw bytes for copying; never hash reformatted JSON in place of original bytes.
- [ ] Run focused suite; expect valid AMD64 and ARM64 fixtures to pass and corruptions to fail.
- [ ] Commit `feat(ci): validate native OCI manifests and provenance`.

### Task 3: Prove runtime identity and base ancestry

**Files:** Create `scripts/ci/identity.sh`; extend `scripts/ci/oci.sh`, `scripts/ci/oci.jq`, `tests/test_helper/native-ci.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** `bash scripts/ci/identity.sh load DIR RECORD` → immutable Docker ID on stdout; `bash scripts/ci/identity.sh ancestry BASE_RECORD CHILD_RECORD CONTEXT_DIGEST` → status. `identity_fixture CASE` prepares `$layout`, `$record`, `$expected_id`, `$child`, `$base_digest` and a Docker recorder at the head of a temporary PATH. `load_id` runs `load` on the fixture.

- [ ] **Red:** Add `load binds config manifest and index IDs` and `unverifiable mappings and foreign parents fail`:

```bash
for kind in config manifest index store-index; do
    identity_fixture "$kind"
    run load_id
    assert_success
    assert_output "$expected_id"
done
for kind in unknown-id duplicate-native wrong-platform wrong-diff-ids missing-index-bytes; do
    identity_fixture "$kind"
    run load_id
    assert_failure
done
identity_fixture foreign-parent
run bash "$REPO_ROOT/scripts/ci/identity.sh" ancestry "$record" "$child" "$base_digest"
assert_failure
```

- [ ] Run focused tests; expect valid loads to fail.
- [ ] **Green:** Import a runtime-only OCI archive of the selected platform from the validated layout via `docker load --platform linux/$arch`; preserve the original layout. Use a unique local reference, inspect by immutable ID and check OS, architecture and `.RootFS.Layers` against the config. For config IDs require the verified config digest; for manifest IDs require the recorded manifest; for index IDs hash the exact local index bytes and traverse to the sole native manifest. For store-generated indexes read original content from the runner's Docker-managed containerd store by digest (read-only `ctr` in Docker's namespace); fail if not provable. Never substitute `docker save` reserialization as evidence. Compare base context digest to `BASE_RECORD.manifest.digest`, require same arch/run and exact ordered base layer and diff-ID prefixes in both children.
- [ ] Run focused tests, including successful ancestry and a wrong context digest with otherwise identical layers. Expect green. Before relying on this path in release, validate the actual Docker backend in Task 8.
- [ ] Commit `feat(ci): bind local Docker verification to selected OCI images`.

### Task 4: Build and verify one native image family

**Files:** Create `scripts/ci/native.sh`, `scripts/ci/verify-v1.sh`; extend `tests/test_helper/native-ci.bash`, `tests/test-native-ci-support.bats`. Reuse `scripts/verify-opencode2.sh` and `tests/run-image-tests.sh`.

**Interfaces:** `bash scripts/ci/native.sh ARCH OUT CACHE_MODE` with `CACHE_MODE=read|write|fresh|fresh-local` → `OUT/TAG/{oci,record.json}` for three tags. `bash scripts/ci/verify-v1.sh ID DOCKERFILE` → status. `native_fixture ARCH CASE` sets up fake Buildx, Docker and store commands, immutable OCI fixtures, `$events` and `$out`; `native MODE` calls the real orchestrator. Record normalized command vectors as JSON lines, separate per child to avoid interleaving.

- [ ] **Red:** Add `native children overlap only after base success` with a bounded two-child rendezvous (each recorder signals entry then waits for its sibling, no timing comparison). Add `cache hits never skip v1` and `runtime failures propagate`:

```bash
for arch in amd64 arm64; do
    native_fixture "$arch" cache-hit
    run native read
    assert_success
    jq -es --arg id "$expected_v1_id" 'any(.[]; .argv==["run","--rm","--pull=never",$id,"opencode","--version"])' "$events"
    for fault in base-failed v1-missing v1-nonzero v1-empty v1-wrong-version v2-failed child-build-failed; do
        native_fixture "$arch" "$fault"
        run native read
        assert_failure
    done
done
```

- [ ] Set `$expected_v1_id` from the fixture manifest before invoking the code under test, not from the recorded command. Run focused tests; expect no native entry point.
- [ ] **Green:** Build `Dockerfile` once with Buildx docker-container driver, `--pull`, native `--platform`, `--provenance=mode=max` (never pass credentials via build args), `--output type=oci,tar=false,compression=gzip,dest=...`. Record and load via Tasks 2–3. Run base by ID with `--rm --pull=never -e ASDF_BATS_VERSION=1.14.0 -v "$GITHUB_WORKSPACE:/repo" -w /repo/tests ... bash /repo/tests/run-image-tests.sh`. On success launch two background Bash workers for `Dockerfile.OpenCode` and `Dockerfile.OpenCode2`; collect both `wait` statuses even if one fails. Apply bounded `timeout` to builds and checks.
- [ ] Override the exact `ghcr.io/cwimmer/devcontainer:latest` FROM using Buildx `--build-context` with `oci-layout:///absolute/path@sha256:...` selected from the tested base. Check the override was used from BuildKit build metadata/provenance and validate ancestry before runtime. Fail on fallback. After each load run the v1 script or `sh scripts/verify-opencode2.sh ID`. V1 always executes `docker run --rm --pull=never "$id" opencode --version`; require zero and exact unique v1 pin after optional leading `v` removal.
- [ ] Scope `type=gha,version=2` cache by `native-ARCH-TAG`. `read` imports only, `write` imports and exports `mode=max`, `fresh` uses `--no-cache` without importing and refreshes the trusted export. `fresh-local` uses `--no-cache` with neither import nor export. Force refreshed Ubuntu resolution; no cache dependency for correctness. Log elapsed phases, cache hits and disk samples without credentials. Remove disposable load archives promptly.
- [ ] Run focused suite; assert no variants after base failure, both statuses collected, exact v2 script and base argv, no registry `latest` fallback, no PR export, fresh bypass and warm v1 validation. Expect green.
- [ ] Commit `feat(ci): build and verify parallel variants from a native base`.

### Task 5: Stage immutable content and verify GHCR readback

**Files:** Create `scripts/ci/registry.sh`; extend `tests/test_helper/native-ci.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** `bash scripts/ci/registry.sh stage ARCH OUT` → `OUT/records-ARCH.json` array of three Task 2 records only after readback. `bash scripts/ci/registry.sh verify RECORD VERIFIED_DIR` → status, sharing a private verification ledger across records within one job. `registry_fixture CASE` prepares a disposable ORAS recorder backed by OCI fixtures plus `$out`, `$writes` (all manifest destinations, one per line), `$expected` (required digest destinations derived independently from fixture descriptors), `$reads` (blob GET digests), `$shared_layer`, trusted event and SHA. Reset logs for each case. `stage` calls the CLI for AMD64.

- [ ] **Red:** Add `stage only verified digest destinations` and `readback rejects substitution even with identical config`:

```bash
registry_fixture valid
run stage
assert_success
jq -e 'map(.image)|sort==["latest","opencode","opencode2"]' "$out/records-amd64.json"
[[ -s "$writes" && -s "$expected" ]]
run grep -Ev '^ghcr.io/cwimmer/devcontainer@sha256:[0-9a-f]{64}$' "$writes"
assert_failure 1
diff -u <(LC_ALL=C sort -u "$expected") <(LC_ALL=C sort -u "$writes")
run grep -Fxc "$shared_layer" "$reads"
assert_success
assert_output 1
for fault in changed-manifest same-config-new-manifest missing-blob stripped-provenance; do
    registry_fixture "$fault"
    run stage
    assert_failure
    [[ ! -e "$out/records-amd64.json" ]]
done
for event in pull-request fork-pr non-main; do
    registry_fixture "$event"
    run stage
    assert_failure
    [[ ! -s "$writes" && ! -e "$out/records-amd64.json" ]]
    [[ ! -s "$blob_writes" ]]
done
```

- [ ] Run focused tests; expect staging to be absent.
- [ ] **Green:** Restrict staging to `push|workflow_dispatch` on `refs/heads/main` before login or registry access. Use ORAS CLI v1.3.0 with Docker login credentials, copying verified OCI graphs by digest, including attestation manifests. Treat layout `index.json` as an entry point, not an uploaded blob unless stored by digest. Record blob uploads separately in `$blob_writes`. Use a clean registry fixture so all required manifests must be written; add negative controls with a tagged destination and an empty write log. A grep error (2) must fail just like a forbidden match (0).
- [ ] Split upload and readback into distinct timed phases. Upload missing blobs once per repository/digest using registry existence checks; never use existence as proof of content. For readback, GET raw manifests, configs, attestations and layers by digest and enforce Task 2. Stream large layers, recording verified size, compressed digest and uncompressed diff ID only after complete successful validation. For repeated references check every descriptor and expected diff ID against the ledger; revalidate provenance binding for every subject. Fail on conflicting descriptors. Never cache failures or trust cache hits as identity evidence. Write records atomically; pass no image tarballs between jobs.
- [ ] Emit JSONL phase records to stderr and summarize in `$GITHUB_STEP_SUMMARY`: `phase`, `arch`, `elapsed_ms`, `uploaded_bytes`, `downloaded_bytes`, `unique_blobs`, `reused_blobs`, `status`. Use monotonic elapsed time and actual transferred payload counts, excluding skipped transfers. Require separate `registry_stage` and `registry_readback` records even when all uploads are reused. Assert fixture counts and fail a truncated first GET rather than marking it verified.
- [ ] Run focused tests; require no writes for untrusted events and no tag writes on either success or failure.
- [ ] Commit `feat(ci): stage verified image graphs by digest only`.

### Task 6: Validate the complete release before tagging

**Files:** Create `scripts/ci/release.sh`, `scripts/ci/release.jq`; extend `tests/test_helper/native-ci.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** `bash scripts/ci/release.sh RECORDS_DIR` consumes `records-{amd64,arm64}.json`, `GITHUB_*` run context and `GH_TOKEN` for current-head lookup. `release_fixture CASE` extends Task 5 with both architectures, fake `gh`, registry index state and `$tags` recording only release-tag writes; `promote` runs the release CLI.

- [ ] **Red:** Add `six records or zero tags`, `stale retry cannot overwrite newer partial release`, and `retry republishes only missing indexes`:

```bash
for fault in foreign-run wrong-sha missing-image duplicate-arm64 third-platform foreign-subject wrong-registry-digest; do
    release_fixture "$fault"
    run promote
    assert_failure
    [[ ! -s "$tags" ]]
done
release_fixture newer-same-sha-on-one-tag
run promote
assert_success
[[ ! -s "$tags" ]]
release_fixture partial-retry
run promote
assert_success
assert_equal "$(sort "$tags")" $'opencode\nopencode2'
```

- [ ] Run focused tests; expect valid retry failure.
- [ ] **Green:** After admission to the release lock, require `GH_TOKEN` and query `gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha`. Skip stale heads with zero writes. Reject duplicates or missing combinations before constructing indexes. Validate tag/arch allowlists, SHA, run ID and number, and Task 5 readback. Create deterministic OCI indexes in AMD64/ARM64 order with all linked provenance descriptors and annotations `org.opencontainers.image.revision`, `io.cwimmer.run-id`, `io.cwimmer.run-number`. Validate exactly two runnable platforms plus bound attestations. Prepare and verify all three index byte streams by digest before the first tag write.
- [ ] Use a fresh release-job ledger shared across all six `verify RECORD VERIFIED_DIR` calls and post-tag verification. Re-fetch and hash each unique registry blob once in this trust boundary, never inheriting a runner-local ledger from artifacts. Always fetch each tag's actual index bytes, match the prepared digest, rewalk every referenced manifest/config/layer and attestation binding against verified bytes or ledger entries, and check continued registry availability. Never re-download identical base layers per variant or per tag. Test with repeated digests, a conflicting size, a missing blob, and a changed post-tag index. Emit Task 5 metrics for `release_preflight`, `tag_promotion` and `release_verification` separately; exclude queue time.
- [ ] Immediately before the first tag write, recheck main and inspect all existing tag annotations under the same lock. Skip superseded heads and older same-SHA runs; distinguish absent/legacy tags from lookup errors. A failed head lookup or missing token must fail with no tag writes. Promote the prepared bytes with ORAS, skip identical digests, re-fetch all tags and verify index bytes and graph. On partial failure report changed and pending tags in `$GITHUB_STEP_SUMMARY`, exit nonzero and reuse the same artifacts for a release-only retry. No automatic rollback or transaction claim.
- [ ] Run focused tests including a failed second tag, readback mismatch, changed main head, normal release and no-op retry. Expect green and no build invocations.
- [ ] Commit `feat(ci): gate multi-platform release tags on verified image sets`.

### Task 7: Provision the parser and switch the workflow and contracts together

**Files:** Modify `.devcontainer/post-start.sh`, `.github/workflows/image-build.yaml`, `tests/test-container-startup-support.bats`, `tests/test-native-ci-support.bats`, `tests/test_helper/native-ci.bash`, `tests/test-opencode-support.bats`, `tests/test_opencode_helpers.py` (deletions only), `CONTRIBUTING.md`; create `scripts/ci/workflow-parser.sh`, `.github/actions/native-image/action.yml`, `.github/actionlint.yaml`, `tests/test_helper/native-workflow.jq`, `scripts/ci/select-cache.sh`, `scripts/ci/aggregate.sh`; retire `tests/test_helper/workflow_assertions.py` after replacement. Update `docs/wiki/{README,architecture,configuration,operations,testing}.md` using the repository wiki skill.

**Interfaces:** Composite inputs `arch`, `trusted`, `fresh` are strings. `bash scripts/ci/select-cache.sh TRUSTED FRESH` prints one Task 4 mode or exits nonzero on invalid booleans. `bash scripts/ci/aggregate.sh EVENT REF SOURCE NATIVE TRUSTED` returns success only for the applicable successful jobs. `bash scripts/ci/workflow-parser.sh setup` provisions or repairs the host parser; `check` is strictly offline and prints only its verified absolute executable path. In `tests/test_helper/native-ci.bash`, `workflow_check FILE` uses `"$workflow_yq" '.' "$file" | jq -e -f "$REPO_ROOT/tests/test_helper/native-workflow.jq"` under pipefail. All YAML reads and mutations use that same checked executable, never PATH or the image-seeded venv.

#### 7a. Automatic development and CI setup

**Image boundary:** `Dockerfile:158–166` copies `tests/requirements.txt` and `tests/test_helper/test_environment.py` and runs setup at build time. Leave both files, the Dockerfiles, the seeded cache, `Makefile` and `make setup_tests` unchanged. Do not add a parser prerequisite to image runtime checks. Use Bash orchestration and upstream tools only; no new repository-authored Python.

- [ ] **Red — startup:** In `tests/test-container-startup-support.bats`, have `install_fixture_files` create a disposable `scripts/ci/workflow-parser.sh` that forwards `"$@"` to a `workflow-parser` link to the existing command recorder. No real pip in fixtures. Update `assert_stages` to expect `python3` prerequisites, `make setup_tests`, `workflow-parser 1 setup`, then `pre-commit 2 install --install-hooks`, all in the spaced checkout. Update repeated success and hook-stage counts to four; preserve earlier failure counts, checkout isolation and hook protection. Add:

```bash
@test "parser setup failure prevents hook installation" {
    run startup "$repo" FAIL_COMMAND=workflow-parser FAIL_STATUS=44
    assert_stage_failure 44 'workflow parser'
    assert_stages "$repo" 3
    [[ ! -e "$repo/.git/hooks/pre-commit" ]]
}
```

- [ ] **Red — dependency checks:** Add `host parser check never provisions`, `setup repairs only the host parser` and `workflow parser ignores PATH` in the native suite. Use an isolated `XDG_CACHE_HOME`, Bash recorders for `python3 -m venv`, its pip invocation and deliberately broken executables. Assert no network or writes from `check` on missing, incomplete, wrong-version or unusable installations; no fallback even with global `yq`. Verify a failed setup leaves no ready marker, retry repairs it, healthy setup invokes no installer, and a sentinel in the image-seeded environment is untouched. Run `bash tests/run-source-tests.sh --bats test-container-startup-support.bats test-native-ci-support.bats`; expect missing parser/stage failures.
- [ ] **Green — helper:** In `scripts/ci/workflow-parser.sh` pin `yq==3.4.3` once. Check `jq`, `flock` and `python3 -m venv --help` in host setup with a named error for a missing prerequisite. Use a private `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-workflow-parser/3.4.3` venv, outside both the checkout and seeded cache. Resolve an absolute path, reject unsafe symlinks and serialize setup with `flock`. Reuse a healthy install; otherwise rebuild only this version's dedicated directory in place with `python3 -m venv` and its `bin/python -m pip install 'yq==3.4.3'` using the pin variable. Do not relocate venv shebangs. Mark ready only after checks pass. Send installation logs to stderr.
- [ ] **Green — offline check:** Require the ready marker, executable `bin/yq`, exact `yq 3.4.3` version and a successful YAML 1.2 probe through jq. `check` must not create directories, lock files, install or repair; set `PYTHONDONTWRITEBYTECODE=1`. Fail nonzero with `bash scripts/ci/workflow-parser.sh setup` recovery guidance. In the native suite's `setup_file`, export `workflow_yq` only after successful `workflow_yq="$(bash "$REPO_ROOT/scripts/ci/workflow-parser.sh" check)"`. Exercise the real checked binary with a failing PATH shadow and a spaced filename containing `on: push` and `enabled: false`; require `jq -e '.on=="push" and .enabled==false'`. Keep negative cache fixtures scoped to individual tests after real setup.
- [ ] **Wire both entry points:** In `.devcontainer/post-start.sh` insert `run_stage "workflow parser" bash scripts/ci/workflow-parser.sh setup` immediately after `make setup_tests` and before Git hooks. Add a distinct, mandatory `bash scripts/ci/workflow-parser.sh setup` step between `make setup_tests` and `make test_source` in the current workflow; preserve it in Task 7b. Verify CI rejects a missing, reordered, skipped or failure-tolerant parser step. Never install from a commit hook or source test.
- [ ] **Verify and document:** Run `make setup_tests`, `bash scripts/ci/workflow-parser.sh setup`, `bash scripts/ci/workflow-parser.sh check`, then the two focused suites above and `make test_source`. Require green with no global parser. Document automatic startup, the two explicit host setup commands, offline checks, restart/repair and the distinction from image-seeded tools in `CONTRIBUTING.md` and the configuration, operations and testing wiki pages. Commit `test(ci): provision the workflow parser outside the image seed`.

#### 7b. Workflow, composite and release gate

- [ ] **Red:** Add `source and both native lanes start independently`, `only selected matrix may satisfy build`, `publication requires every validation`, and `pin installer and composite preserve exact arguments`. Parse YAML structurally. Test the real files and mutations via yq on temporary copies:

```bash
workflow="$REPO_ROOT/.github/workflows/image-build.yaml"
run workflow_check "$workflow"
assert_success
original="$BATS_TEST_TMPDIR/original.json"
"$workflow_yq" '.' "$workflow" > "$original" || return 1
mutations=()
for edit in '.jobs.source.needs="native"' '.jobs.release.needs=["source"]' \
  '.jobs.native.permissions.packages="write"' '.jobs.source.steps[0]["continue-on-error"]=true' \
  '.jobs.trusted.strategy.matrix.include[1].runner="ubuntu-24.04"' \
  '.jobs.release.if="always()"'; do
    candidate="$BATS_TEST_TMPDIR/bad-${#mutations[@]}.yml"
    "$workflow_yq" "$edit" "$workflow" > "$candidate" || return 1
    jq -se 'length == 2 and (.[1] | type == "object") and .[0] != .[1]' \
        "$original" "$candidate" >/dev/null || return 1
    mutations+=("$candidate")
done
assert_equal "${#mutations[@]}" 6
for candidate in "${mutations[@]}"; do
    run workflow_check "$candidate"
    assert_failure
done
```

- [ ] Run focused tests; expect current single-job workflow to fail.
- [ ] **Green:** Set workflow `contents: read`. Define `source` without needs, retaining Task 1 then `make setup_tests`, `bash scripts/ci/workflow-parser.sh setup`, `make test_source` in that order. `trusted.if` is `${{ github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'workflow_dispatch') }}`. `native.if` is its explicit logical negation. Both are independent matrices, `fail-fast: false`, `include: [{arch: amd64, runner: ubuntu-24.04}, {arch: arm64, runner: ubuntu-24.04-arm}]`. Explicitly set `permissions: {contents: read, packages: write}` on **both** `trusted` and `release`; job permissions replace defaults. Keep `native` and `source` read-only. All checkouts use `actions/checkout@v6` with `ref: ${{ github.sha }}` and `persist-credentials: false`. No `pull_request_target`.
- [ ] Add boolean `workflow_dispatch.inputs.fresh` default `true`. Both matrices call the same local action, with `trusted` fixed by job and `fresh: ${{ github.event_name == 'workflow_dispatch' && inputs.fresh }}`. Set up Buildx, expose the Actions cache runtime via `crazy-max/ghaction-github-runtime@v3` and use `RUNNER_TEMP` outside the checkout. The composite's `id: build_native` Bash step maps `inputs.trusted`, `inputs.fresh`, `inputs.arch` to `TRUSTED`, `FRESH`, `ARCH` via `env`, sets `OUT` under runner temp and runs exactly:

```bash
mode="$(bash scripts/ci/select-cache.sh "$TRUSTED" "$FRESH")"
bash scripts/ci/native.sh "$ARCH" "$OUT" "$mode"
```

- [ ] Only trusted jobs install ORAS via `oras-project/setup-oras@v1` with `version: 1.3.0`, log in to GHCR with `docker/login-action@v4` **after verification**, run `stage` and use `actions/upload-artifact@v4` for `native-RUN_ID-ARCH` with missing files fatal. Support retry replacement for the same architecture, never merge unrelated runs.
- [ ] In `non-main manual dispatch refreshes without writes`, verify the `build_native` step's env values are exactly `${{ inputs.trusted }}`, `${{ inputs.fresh }}`, `${{ inputs.arch }}` and the native output location under `runner.temp`. Execute its production step under the fixture PATH from the repo root. The helper `composite_run` reads the unique `build_native` step's `run` string using the venv CLI (`-er`); reject missing/duplicate steps. Require the selector invocation and passing its output into `native.sh`; a negative control swapping `TRUSTED` and `FRESH` must fail. Do not supply a preselected mode.

```bash
native_fixture arm64 cache-miss
step="$(composite_run)"
run env TRUSTED=false FRESH=true ARCH=arm64 OUT="$out" bash -eo pipefail -c "$step"
assert_success
jq -es 'map(select(.argv[:2]==["buildx","build"])) | length==3 and all(.[];
  (.argv|index("--no-cache")!=null) and
  (.argv|all(.[]; test("^--cache-(from|to)(=|$)")|not)))' "$events"
```
- [ ] Repeat with `(false,false) → read`, `(true,true) → fresh`, `(true,false) → write`; check all three Buildx vectors for Task 4 import/export scope and bypass flags. Reject non-booleans before Buildx. Assert the workflow passes `fresh=false` for push/PR and preserves manual false.
- [ ] Define `build` (`name: build`, `if: ${{ always() }}`, `needs: [source, native, trusted]`, read-only). Check out the exact workflow commit and invoke `aggregate.sh` with event, ref and all three `needs.*.result` strings through quoted env variables. Require source success, selected matrix success and only the unselected matrix skipped. For `release` use exactly:

```yaml
---
jobs:
  release:
    runs-on: ubuntu-24.04
    needs: [source, trusted, build]
    if: >-
      ${{ !cancelled() &&
      github.ref == 'refs/heads/main' &&
      (github.event_name == 'push' ||
      github.event_name == 'workflow_dispatch') &&
      needs.source.result == 'success' &&
      needs.trusted.result == 'success' &&
      needs.build.result == 'success' }}
    permissions:
      contents: read
      packages: write
    concurrency:
      group: native-image-release
      queue: max
      cancel-in-progress: false
```

- [ ] Merge `release` into the existing `jobs` map. Retain the repository's quoted `'on':` trigger key for strict yamllint; the unquoted parser probe belongs only in a temporary fixture. Keep the folded scalar lines equally indented so YAML inserts exactly one space at each break and `>-` strips the final newline. Compare the decoded value byte-for-byte to the single-line guard before exercising the truth table; do not normalize away embedded newlines.
- [ ] The explicit status function disables the implicit `success()` check across skipped ancestors. Do not use `success()` or `!failure()` as a substitute. Check out `${{ github.sha }}` in `release` before invoking any repository code, with credentials persistence disabled. Download exactly `native-${{ github.run_id }}-amd64` and `native-${{ github.run_id }}-arm64` via two `actions/download-artifact@v4` steps into one fresh records directory, require both expected filenames, install ORAS 1.3.0, check `gh --version`, and log in to GHCR using `github.actor` and `github.token`. Run `bash scripts/ci/release.sh "$RECORDS_DIR"` with step-local `GH_TOKEN: ${{ github.token }}` for the authenticated head lookup. Fail on missing tools, token or records. Test mutations removing checkout, changing its ref, dropping either permission, omitting `GH_TOKEN`, or selecting another run.
- [ ] **Gate tests:** In BATS, read the actual `native.if`, `trusted.if`, `build.if`, `release.if`, `needs` and aggregate invocation from the workflow. Validate exact normalized expressions and dependencies, including `!cancelled()` and absence of implicit-only status gating. Exercise the extracted expressions, not a separate policy implementation: use a restricted token translator in `tests/test_helper/native-ci.bash` mapping just the documented context fields to jq data fields, `always()` to `true`, `!cancelled()` to `(.cancelled|not)`, quoted literals to JSON strings and boolean operators to jq equivalents. Preserve parentheses, reject unknown syntax, never shell-eval YAML. Run `aggregate.sh` with the resulting synthetic needs. Check this table, expanding each slash-separated value separately:

| Event/ref | source / native / trusted | build | release |
|---|---|---|---|
| push or dispatch, main | success / skipped / success | success | yes |
| PR or dispatch off main | success / success / skipped | success | no |
| eligible, each required result individually failure, skipped or cancelled | mutate source, trusted or build from success | failed or unavailable | no |
| eligible, unexpected native success/failure/cancellation | success / unexpected / success | failure | no |
| untrusted, selected native failed/skipped/cancelled | success / not successful / skipped | failure | no |
| cancelled workflow even with all required successes | success / skipped / success | irrelevant | no |

  Also force all three release needs to success on PR, non-main dispatch and unsupported event to test the event guard independently. Reject mutations dropping a result check, changing AND to OR, removing the status function or adding a source dependency to a matrix. Confirm actual skip propagation in Task 8.
- [ ] **Serialization and lint:** GitHub's [multi-pending queue](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) retains up to 100 waiting jobs. Keep one stable release group, never a SHA-specific group. Default single-pending concurrency can evict a current run. Do not rely on ordering; Task 6 checks freshness inside the lock. Monitor overflow and rerun a rejected current release after capacity clears. Keep actionlint v1.7.12. In `.github/actionlint.yaml` scope the following exact diagnostic exception to this workflow only:

```yaml
---
paths:
  .github/workflows/image-build.yaml:
    ignore:
      - >-
        ^unexpected key "queue" for "concurrency" section\.
        expected one of "cancel-in-progress", "group"$
```

- [ ] Require the decoded ignore list to contain only the original anchored expression `^unexpected key "queue" for "concurrency" section\. expected one of "cancel-in-progress", "group"$` at that exact workflow path. Test the literal backslash, single separating space and absence of a trailing newline. Do not broaden the exception or relax any lint rule.
- [ ] Require BATS to check the exact concurrency mapping, no competing workflow-level group and no other `queue` keys. Reject missing, misspelled, `single`, changed group or cancellation-enabled mutations. Run `pre-commit run actionlint --all-files` before and after the exception; require only the queue diagnostic to disappear. Verify an unrelated invalid key still fails in a temporary copy. Remove the exception when the pinned linter supports `queue`. Simulate a held lock A, current-main B pending, older C completing late: preserve B, run Task 6 for B and C in both possible admission orders, assert only B updates the three tags, and verify the final SHA and run number.
- [ ] Port existing workflow-only coverage to BATS/jq before deleting obsolete code: triggers, scalar types, equivalent YAML, spaced paths, diagnostics, exact commands, conditional pushes, timeouts, failure bypasses and verifier invocation. Mutate the composite as well as workflow. Remove only superseded workflow BATS cases, `ValidationTypeTests`, `WorkflowAssertionsTests` and now-unused imports after checking current RM-007 changes; retain unrelated tests. Delete `tests/test_opencode_helpers.py` only if no tests remain. No new Python. Update contributor guidance, wiki source maps and verification limits, distinguishing local Make behavior and hosted evidence.
- [ ] Run `pre-commit run yamllint --all-files` (v1.38.0, `--strict`) and `pre-commit run actionlint --all-files` (v1.7.12); both must pass on the final files, including strict YAML lint of the actionlint config, workflow and composite. Then require `pre-commit run --all-files` and `make test_source` green. Verify no diff from the execution baseline in `Makefile`, the Dockerfiles, `tests/requirements.txt` or `tests/test_helper/test_environment.py`.
- [ ] Commit `ci: run native image validation beside source tests and gate releases`.

### Task 8: Hosted acceptance and timing evidence

**Files:** Update `docs/wiki/testing.md` and `docs/wiki/README.md` with dated evidence using the wiki skill. No workflow changes solely to manufacture passing results.

**Interfaces:** Use GitHub run IDs, job logs, step timings, recorded OCI digests and public GHCR index readback. This task needs repository-authorized PR, main and dispatch runs; report unavailable access as pending rather than treating local fixtures as hosted evidence.

**Separate hosted prerequisite:** [Run 50568619621](https://github.com/cwimmer/devcontainer/actions/runs/50568619621/job/156035083234) failed building the base at the `gh=$GH_VERSION` APT install (exit 100; reported availability failure for `gh` 2.107.0). Before claiming hosted image acceptance, obtain evidence that this pin installs on both architectures or link a separately authorized resolution. If blocked, report image checks and benchmarks pending with the run URL. Do not change `GH_VERSION`, APT sources, image contents or any other pin in this work to work around it.

- [ ] Start a fresh development container with the existing image seed, empty host parser cache, no global `yq` and a clean checkout. Allow automatic post-start to provision online. Confirm `bash scripts/ci/workflow-parser.sh check` resolves the separate 3.4.3 executable, the seed is unchanged and hooks are installed. Disable external networking but retain loopback; require `make test_source` green. Remove only the disposable host parser executable and require offline failure with recovery instructions and no repair attempt. Reconnect, restart to repair automatically and repeat startup to verify reuse. Confirm another offline pass. In CI verify the same setup on a clean host and that installer failure stops the source job before validation. Record these checks separately from image build results.
- [ ] On a fork PR verify read-only permissions, no login/staging, source setup without the symlink target, overlapping jobs, native architecture, exact ID mappings, base ancestry and both runtime results per runner. Confirm the aggregate rejects an intentionally failing validation in a disposable PR; compare tags before/after and distinguish unrelated main releases.
- [ ] On an authorized main run verify `native` skipped, `source`, `trusted` and `build` successful, and `release` actually executed on the recorded SHA despite the skipped ancestor. Verify all six records and registry readback. Fetch each tag with `oras manifest fetch ghcr.io/cwimmer/devcontainer:TAG`; compare raw manifest digests, platform/config and attestation subject sets with the records using Tasks 2, 5 and 6. Test release-only retry while current; expect no changed tags for identical bytes.
- [ ] Verify overlapping releases in an authorized sandbox with the same GitHub-hosted runner class, production queue settings and gate, isolated test tag destinations and no production credentials. Use a bounded test-only hold before A's head lookup, queue current-main B, then let superseded C (older SHA, slower build) reach the queue. Capture job state while both wait and the eventual conclusions showing B was not cancelled. Release A after it is stale; require stale jobs to skip writes regardless of order, B to complete, and all three test tags to name B's SHA and run number. Treat unavailable overlap evidence as pending; do not deliberately race production tags or introduce holds into the shipped workflow.
- [ ] Benchmark the same SHA cold and warm: dispatch on main with `fresh=true`, wait for completion, then dispatch with `fresh=false`. Check both runs' head SHAs match and require logs proving hits rather than inferring warmth from duration.
- [ ] Use `gh api repos/cwimmer/devcontainer/actions/runs/RUN_ID/jobs --paginate` and `gh run view RUN_ID --log` to record queue delay, elapsed time, phase overlap, cache hits and peak disk use. For **each** cold and warm run tabulate `registry_stage` and `registry_readback` separately per architecture, then `release_preflight`, `tag_promotion` and `release_verification` separately for the release job. Report milliseconds, actual bytes transferred and unique/reused blob counts; verify one payload download per shared layer per verification boundary and no loss of per-image digest or provenance checks. Do not sum overlapping jobs as wall time. Compare to historical runs `49444437015`, `49431932325`, `49196873034`. Diagnose misses without relocating Dockerfile arguments. Record run links, measured outcomes and any limits.
- [ ] Run `git diff --check`; expect clean. Commit `docs: record native CI verification and benchmark evidence` only when evidence exists.
