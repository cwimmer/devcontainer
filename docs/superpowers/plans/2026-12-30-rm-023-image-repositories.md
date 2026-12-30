# RM-023 Container Repository Restructuring Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Publish three complete Ubuntu 24.04 GHCR packages from one checkout while keeping both legacy OpenCode references usable.

**Architecture:** Native jobs verify Base and build both children against its exact local OCI manifest. They stage each verified graph directly into every required package. One serialized release job validates six records, prepares three indexes and reconciles five tags.

**Tech Stack:** GNU Make, Bash, jq, BATS, Buildx, OCI, ORAS 1.3.0, GitHub Actions, GHCR.

**Spec:** [Approved RM-023 design at 6eff305](../specs/2026-12-30-rm-023-image-repositories-design.md). Read both documents before execution.

## Global Constraints

- Owner approval of this plan is required before implementation. No branch creation, pushes, dispatches, publication, package changes or downstream edits are authorized here. Never publish intermediate commits.
- Prefix every repository below with `ghcr.io/cwimmer/`. Use the table as the independent test oracle.

| `image` | File | Primary | Compatibility |
| --- | --- | --- | --- |
| `base` | `Dockerfile` | `devcontainer:latest` | — |
| `opencode1` | `Dockerfile.OpenCode` | `devcontainer-opencode1:latest` | `devcontainer:opencode` |
| `opencode2` | `Dockerfile.OpenCode2` | `devcontainer-opencode2:latest` | `devcontainer:opencode2` |

- Keep Linux AMD64 and ARM64, Ubuntu 24.04, pins, v1 with Node.js, standalone v2 without Node.js, contributor startup and `devcontainer-opencode2-data`.
- Keep `.github/workflows/image-build.yaml` and `.github/actions/native-image/action.yml` trust, permissions, cache, artifact and aggregate gates, `native-image-release` queue and stale checks. Only trusted `cwimmer/devcontainer` main pushes and main dispatches may write.
- RM-022 stays advisory. No versioned tags, release activation, later phases or legacy deletion.
- Use existing suites, Bash and CLI tools; no repository-authored Python. Any new source suite requires registration in `tests/run-source-tests.sh` and `tests/test-source-runner-support.bats`.
- Follow `AGENTS.md`. For each commit stage only that task's changes, inspect `git diff --cached --check` and `git diff --cached --stat`, then commit by path. Each subject below takes exactly one separate `-m 'Release-Bump: …'` paragraph using the indicated impact. Never bypass hooks.

## Review Focus

1. A shared layer is absent in one package at staging or disappears after promotion: repair at staging, fail final verification and retry after restoration (Tasks 4–6).
2. A denied lookup mentions “not found”: stop before pushing or treating a tag as absent (Tasks 4–5).
3. Both child packages contain both graphs: reject swapped IDs using the attested image config even when every digest resolves (Tasks 2, 4–5).
4. A tag write succeeds but the response is lost: report uncertainty, retry without rewriting (Task 6).
5. A newer same-SHA run updated only a legacy tag: stop the entire older promotion (Task 5).

---

## File map and verification convention

| Responsibility | Files |
| --- | --- |
| Local build and traces | `Makefile`, `tests/test_helper/{image-build,image-docker}.bash`, `tests/test-{opencode,full-validation}-support.bats` |
| Edition mapping and verification | New `scripts/ci/editions.sh`; `scripts/ci/{native.sh,identity.sh,oci.sh,oci.jq}`, `Dockerfile`, `Dockerfile.OpenCode`, `Dockerfile.OpenCode2` |
| Transfer and promotion | `scripts/ci/{registry.sh,release.jq,release.sh}` |
| Native fixtures and assertions | `tests/test_helper/{native-ci,native-docker,native-oras}.bash`, `tests/test-native-ci-support.bats` |
| Rollout and evidence | `README.md`, `CONTRIBUTING.md`, wiki pages in Tasks 7–8 |

Run from the checkout root. Set `N=tests/test-native-ci-support.bats` and
`L=(tests/test-opencode-support.bats tests/test-full-validation-support.bats)`.
Use `make setup_tests` for missing BATS dependencies and `bash scripts/ci/workflow-parser.sh setup`
if `bash scripts/ci/workflow-parser.sh check` fails. In each cycle record
the named behavioral failure before editing production code. Green means
exit 0, all selected cases passed, no unexpected skips. Reuse existing cases
where they exercise the same behavior. Commit examples use Bash variables
for the staged paths: `git commit -m "$subject" -m "Release-Bump: $impact" -- "${paths[@]}"`.

### Task 1: Route local builds and cleanup to the three primary names

**Files:** Modify `Makefile`, `tests/test_helper/image-build.bash`, `tests/test_helper/image-docker.bash`, `tests/test-opencode-support.bats`. Test also `tests/test-full-validation-support.bats` and `tests/test-devcontainer-support.bats`.

**Interfaces:** Keep `test`, `test_native`, `test_opencode`, `test_native_opencode`, `test_opencode2`, `test_native_opencode2`, `test_all`, `builder`, `clean`. `expected_variant_calls TARGET PLATFORM` emits JSONL; `run_image_make TARGET` returns Make status.

- [ ] **Red:** Change the independent expected traces and strict Docker recorder to use the table for build, load, run, inspect and removal. In `image cleanup continues after failed removals` expect the three primary references in table order. Add this check alongside `image traces cover all six Make targets`:

```bash
@test "local children need only the published Base" {
    setup_image_build
    for file in Dockerfile.OpenCode Dockerfile.OpenCode2; do
        grep -Fx 'FROM ghcr.io/cwimmer/devcontainer:latest' "$IMAGE_REPO/$file"
    done
    run run_image_make test_opencode test_opencode2
    assert_success
    jq -es 'map(select(.[0]=="buildx" and .[1]=="build") | .[index("--tag")+1])
      | unique == ["ghcr.io/cwimmer/devcontainer-opencode1:latest",
                   "ghcr.io/cwimmer/devcontainer-opencode2:latest",
                   "ghcr.io/cwimmer/devcontainer:latest"]' "$IMAGE_LOG"
}
```

- [ ] Run `bash tests/run-bats.sh "${L[@]}"`; expect old child tags rejected.
- [ ] Replace shared child tags in `Makefile` with `BASE_REF`, `OPENCODE1_REF`, `OPENCODE2_REF` from separate repository variables and `TAG:=latest`. Keep the dependency graph, Buildx builder, native platform handling, v2 `--pull`, inspect-by-ID checks and best-effort cleanup. Do not add child pulls.
- [ ] Run `bash tests/run-bats.sh "${L[@]}" tests/test-devcontainer-support.bats`; require both serial and parallel shared-Base runs, source and worker failures, startup and mount checks green.
- [ ] Commit `build(images): route local checks to edition repositories` (patch; local tooling).

### Task 2: Switch record identity and native parent checks together

**Files:** Create `scripts/ci/editions.sh`. Modify `Dockerfile`, `Dockerfile.OpenCode`, `Dockerfile.OpenCode2`, `scripts/ci/{native.sh,identity.sh,oci.sh,oci.jq,registry.sh,release.jq,release.sh}`, `tests/test_helper/{native-ci,native-docker}.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** Sourcing `editions.sh` defines ordered Bash array `editions=(base opencode1 opencode2)` and associative string maps `recipe`, `primary_repo`, `primary_tag`, `legacy_repo`, `legacy_tag` indexed by ID. `validate_editions` returns zero only for complete, unique full references. `oci.sh record LAYOUT EXPECTED_EDITION ARCH` and shared `record_layout DIR EXPECTED_EDITION ARCH` emit one record only when the runnable config's `config.Labels["io.cwimmer.edition"]` matches the expected ID. `identity.sh ancestry BASE_RECORD CHILD_RECORD DIGEST` returns status. Keep artifact names and `.image` key.

- [ ] **Red:** Migrate fixture IDs, record defaults, worker markers, output paths and all record assertions together. Clear `PARENT` per native fixture. In `native-docker.bash` match full `--file`, `--tag <primary_repo>:local-<edition>` and `--build-context ghcr.io/cwimmer/devcontainer:latest=oci-layout://$OUT/base/oci@$PARENT` for both children. Retain overlap and failure probes. Check the source label with `grep -Fx 'LABEL org.opencontainers.image.source="https://github.com/cwimmer/devcontainer"' "$REPO_ROOT/Dockerfile"`. Add:

```bash
@test "edition mapping rejects collisions and unknown builds" {
    source "$CI_SCRIPTS/editions.sh"
    validate_editions
    assert_equal "${primary_repo[opencode1]}:${primary_tag[opencode1]}" ghcr.io/cwimmer/devcontainer-opencode1:latest
    primary_repo[opencode1]=${primary_repo[base]}
    run validate_editions
    assert_failure
    oci_fixture amd64
    run record amd64 latest
    assert_failure
}
```

- [ ] **Red:** Make `oci_fixture ARCH FAULT EDITION PARENT` encode the fixture recipe's literal ID in the runnable config **before** computing config, manifest and statement digests. `missing-edition` omits it; `inherited-base` leaves `base` on a child. Keep attestation configs unchanged. In BATS check each table recipe with `grep -Fx "LABEL io.cwimmer.edition=\"$id\"" "$REPO_ROOT/$file"` using independent literal pairs. Add:

```bash
@test "the attested config binds the edition independently of the record" {
    for arch in amd64 arm64; do
        oci_fixture "$arch" ok opencode1
        run record "$arch" opencode1
        assert_success
        jq -e '.image=="opencode1"' <<< "$output"
        run record "$arch" opencode2
        assert_failure
        assert_output --partial 'edition mismatch'
        for fault in missing-edition inherited-base; do
            oci_fixture "$arch" "$fault" opencode2
            run record "$arch" opencode2
            assert_failure
            assert_output --partial 'edition mismatch'
        done
    done
}
```

- [ ] Extend `children require both the verified base context and its ordered layers` with independent mutations of a valid `opencode1` child. For each filter use `jq "$edit" "$STORE/child" > "$STORE/wrong"` and `run bash "$CI_SCRIPTS/identity.sh" ancestry "$BASE_RECORD" "$STORE/wrong" "$parent"; assert_failure`:
  `.materials=[]`, `.diff_ids[0]="wrong"`, `.image="latest"`, `.arch="arm64"`, `.run_id="other"`, `.run_number="other"`, `.sha="other"`. Keep reversed layers and wrong digest tests.
- [ ] Run `bash tests/run-bats.sh "$N"`; expect old IDs, export names and parent layout failures. Confirm the current record reader accepts the same valid graph under the wrong child ID.
- [ ] Implement static maps from the table, no environment overrides. Validate exact keys, paired optional legacy fields and uniqueness before routing. Use fixed loop keys for map access. Add inherited `LABEL org.opencontainers.image.source="https://github.com/cwimmer/devcontainer"` to Base; keep both `FROM` lines unchanged.
- [ ] Set a literal `LABEL io.cwimmer.edition="base"` in Base and override it with `"opencode1"` and `"opencode2"` in the respective recipes. Never inject the ID from the record or a build argument. In `oci.jq` read the label from `$c`, the digest-checked config linked from the selected manifest. Require a known string equal to the expected edition or fail with `edition mismatch`. Emit `.image` from the checked label. Retain the in-toto subject digest check against that manifest and SLSA checks. This binds recipe → config → manifest → attestation for local export and every remote verification. Copy identical bytes to legacy destinations.
- [ ] In `native.sh` dispatch by edition, use `native-$arch-$edition` cache scope, exact export names and Base override above. Preserve maximum provenance, load binding, BATS pin, v1/v2 checks, record finalization after success and waiting for both children. Restrict OCI record creation to the three IDs and requested architecture; require `base` and one of the two children in ancestry.
- [ ] Update `release.jq` to require exactly the three new IDs per architecture. Update registry and release loops, file names, index keys and ancestry consumers in the same change. Until Tasks 4–5 keep existing public routing via the Base primary and two legacy mappings; no intermediate publication. Keep `.image` distinct from destination tags even in these loops.
- [ ] Run `bash tests/run-bats.sh "$N" "${L[@]}"`; require both architectures, cache hits, negative graph tests and current publication tests green.
- [ ] Commit `refactor(ci): separate edition identity from image tags` (patch; compatible internal change).

### Task 3: Model independent GHCR repositories in BATS

**Files:** Modify `tests/test_helper/{native-oras,native-ci}.bash`, `tests/test-native-ci-support.bats`.

**Interfaces:** `registry_fixture` creates a fresh `REG`, empty logs and clears `CORRUPT`, `FAIL_TAG`, `DENY`, `LOSE_REPLY`, `FAIL_READ_AFTER_WRITE`, `MISSING_LIVE`. Set faults only after fixture setup, scoped to one `run`. `family_fixture ARCH` sets `OUT`; `release_fixture` seeds two architectures. Store objects at `$REG/repos/<package>/<ref>` where ref is a digest or tag. Log full references in `tags` (applied writes), `*.reads` (body fetches), `*.writes` (all push attempts, logged before faults), `descriptor.lookups` (all descriptor attempts) and `live.misses` (injected failures). Fault selectors match a full reference.

- [ ] **Red:** Add this direct double test; adapt existing log and path assertions to full references.

```bash
@test "equal tags and shared digests have independent package namespaces" {
    registry_fixture
    a=ghcr.io/cwimmer/devcontainer
    b=$a-opencode1
    echo one > "$REG/one"
    echo two > "$REG/two"
    oras manifest push "$a:latest" "$REG/one"
    oras manifest push "$b:latest" "$REG/two"
    run oras manifest fetch "$a:latest"
    assert_success
    assert_output one
    d=sha256:$(sha256sum < "$REG/one" | cut -d' ' -f1)
    oras blob push "$a@$d" "$REG/one"
    run oras blob fetch --descriptor "$b@$d"
    assert_failure
    assert_output --partial 'not found'
}
```

- [ ] Run `bash tests/run-bats.sh "$N"`; expect `two` returned for the first tag with the flat double.
- [ ] Parse the push destination or final fetch argument before removing the tag/digest delimiter. Reject unexpected packages. Use package paths for all fetches, descriptors, writes and faults. `FAIL_TAG` fails before copying; `LOSE_REPLY` fails after copying and logging; `DENY` reports `403 denied: not found`. Preserve corruption and descriptor byte-size behavior.
- [ ] Implement `MISSING_LIVE` only for `blob fetch --descriptor` of the exact selected `repo@digest` after all five distinct expected references appear in `$REG/tags`. Append the full target to `live.misses`, report `not found` and fail without deleting bytes. Preflight, body reads, tag reads and other repositories stay healthy. In the double test seed the blob in both packages, assert success before promotion, then seed all five tag log entries and assert only the selected lookup fails. Unsetting the fault restores access.
- [ ] Update `copy_release_inputs FROM TO` to copy `repos/` recursively and only the record files, isolating logs and mutable state. Seed the three existing tags in `release_fixture` with valid prior two-platform indexes from fixture records and a distinct prior revision, without logging tag writes. Leave both new tags absent.
- [ ] Run `bash tests/run-bats.sh "$N"`; require isolated tag/blob behavior and existing stale/retry tests green.
- [ ] Commit `test(ci): isolate registry fixtures by GHCR package` (patch).

### Task 4: Stage and read back every destination by digest

**Files:** Modify `scripts/ci/{editions.sh,registry.sh,release.sh}`, `tests/test-native-ci-support.bats`, `tests/test_helper/native-ci.bash`.

**Interfaces:** `repositories_for EDITION` prints primary then optional legacy repository, one per line. `upload_graph REPO DIR` and `verify_record REPO EXPECTED_EDITION FILE LEDGER_ROOT` return status. Use function-local `repo` for `fetch_content DIGEST SIZE TYPE PATH`. Preserve `registry.sh stage ARCH OUT`; keep the standalone `verify FILE LEDGER_ROOT` entry checking all mapped repositories for the allowlisted edition, subject to Task 2's independent config check.

- [ ] **Red:** Expand `stage writes exactly digest destinations, verifies and reuses shared blobs` to compare the sorted manifest writes against each layout's runnable and attestation digests at each table destination. Add:

```bash
@test "staging repairs a shared layer missing in only one child package" {
    registry_fixture
    family_fixture amd64
    stage
    d=$(jq -r '.layers[0].digest' "$OUT/base/record.json")
    rm "$REG/repos/devcontainer-opencode1/$d"
    : > "$REG/blob.writes"
    : > "$REG/blob.reads"
    stage
    assert_equal "$(cat "$REG/blob.writes")" "ghcr.io/cwimmer/devcontainer-opencode1@$d"
    for p in devcontainer devcontainer-opencode1 devcontainer-opencode2; do
        assert_equal "$(grep -Fxc "ghcr.io/cwimmer/$p@$d" "$REG/blob.reads")" 1
    done
    jq -e 'map(.image)|sort==["base","opencode1","opencode2"]' "$OUT/records-amd64.json"
}
```

- [ ] Keep untrusted-event checks separate. For **each** corruption case call `registry_fixture` then `family_fixture amd64`, derive the v2 primary reference anew for manifest, config, shared layer, attestation or statement, and use `CORRUPT="$ref" run stage; assert_failure; [[ ! -e $OUT/records-amd64.json ]]`. In another fresh fixture swap child `.image` values and require failure with both write logs empty. Give denial its own test:

```bash
@test "a denied child lookup is never an upload opportunity" {
    registry_fixture
    family_fixture amd64
    d=$(jq -r '.layers[0].digest' "$OUT/base/record.json")
    target=ghcr.io/cwimmer/devcontainer-opencode2@$d
    DENY="$target" run stage
    assert_failure
    assert_output --partial '403 denied: not found'
    grep -Fx "$target" "$REG/descriptor.lookups"
    run grep -Fx "$target" "$REG/blob.writes"
    assert_failure 1
    [[ ! -e $OUT/records-amd64.json && ! -e $REG/repos/devcontainer-opencode2/$d ]]
}
```

- [ ] Run `bash tests/run-bats.sh "$N"`; expect missing child objects or a skipped child lookup. Once routing reaches the target, demonstrate the old broad `not found` match attempts a forbidden push. The explicit missing-layer repair case above is the positive control.
- [ ] Validate all three directory/record ID pairs and architecture before upload. Pass explicit mapped repositories to both loops. Namespace upload markers and the walker's entire ledger (`.meta`, `.diff`, `.live`, bytes) by package beneath private temp roots. Reuse only within that package. Require successful descriptor identity/size or explicit absence; reject denial, network errors and ambiguous output before considering absence.
- [ ] Upload missing blobs, then runnable and attestation manifests by digest. For all five graphs pass the expected edition from the fixed loop to `verify_record` and `record_layout`; compare to the source record excluding only `.root`. Both copies of a child must verify against the same recipe identity. Keep atomic three-record output, no result on failure and existing metrics with failure phase/repository. Adapt release call sites to the new signature. Never accept a user-provided write destination.
- [ ] Run `bash tests/run-bats.sh "$N"`; require complete package-local reads, digest-only writes, denied/corrupt cases and trust checks green.
- [ ] Commit `feat(ci): stage verified graphs in each edition package` (minor; adds package capability).

### Task 5: Preflight and promote three indexes to five references

**Files:** Modify `scripts/ci/{editions.sh,release.jq,release.sh,registry.sh}`, `tests/test-native-ci-support.bats`, `tests/test_helper/native-ci.bash`.

**Interfaces:** `release.sh RECORDS_DIR` keeps its CLI. `release.jq` emits an object keyed by edition. `verify_family` iterates fixed edition/reference pairs and architectures, sets the active full reference before `verify_record REPO EXPECTED_EDITION FILE LEDGER_ROOT` and propagates failure with that context intact. `check_head` skips superseded runs successfully. `promotion_refs` emits `EDITION<TAB>FULL_REF` in the order below; check its status before iterating.

- [ ] **Red:** In the existing queue/retry test update `FAIL_TAG` to the second new primary. Assert only the first full reference changed before retry. After retry require exactly the following cumulative writes, then zero writes on a complete retry:

```bash
root=ghcr.io/cwimmer/devcontainer
assert_equal "$(cat "$REG/tags")" "$(printf '%s\n' "$root-opencode1:latest" \
    "$root-opencode2:latest" "$root:latest" "$root:opencode" "$root:opencode2")"
for n in 1 2; do
    tag=opencode; [[ $n == 1 ]] || tag=opencode2
    cmp "$REG/repos/devcontainer-opencode$n/latest" "$REG/repos/devcontainer/$tag"
done
```

- [ ] Extend `six records or zero tags` with `.[1].repository="foreign"`, `.[1].image="opencode2"` and `.[0].run_number="wrong"`. For each run assert failure and `[[ ! -s $REG/tags ]]`. Remove only the ARM64 v2 attestation from its primary package and require the same. Preserve platform, digest, config and token failures.
- [ ] Add the following isolation-independent regression. Copy **all digest objects** both ways, including both architectures, configs, layers and attestation content. Change only the record IDs. Restore the same records for the positive control.

```bash
@test "co-located complete child graphs cannot legitimize swapped editions" {
    release_fixture
    a=$REG/repos/devcontainer-opencode1
    b=$REG/repos/devcontainer-opencode2
    cp "$a"/sha256:* "$b/"
    cp "$b"/sha256:* "$a/"
    for arch in amd64 arm64; do
        jq 'map(if .image=="opencode1" then .image="opencode2"
                elif .image=="opencode2" then .image="opencode1" else . end)' \
            "$REG/$arch/records-$arch.json" > "$REG/records-$arch.json"
    done
    run promote
    assert_failure
    assert_output --partial 'edition mismatch'
    [[ ! -s $REG/tags ]]
    run grep -E ':(latest|opencode|opencode2)$' "$REG/manifest.writes"
    assert_failure 1
    for arch in amd64 arm64; do
        cp "$REG/$arch/records-$arch.json" "$REG/"
    done
    run promote
    assert_success
    assert_equal "$(wc -l < "$REG/tags")" 5
    cmp "$a/latest" "$REG/repos/devcontainer/opencode"
    cmp "$b/latest" "$REG/repos/devcontainer/opencode2"
}
```
- [ ] Add `migration preflight protects every existing path`: use fresh `release_fixture` per case; remove a legacy tag, duplicate a Base Linux descriptor, remove ARM64, or deny the absent v2 primary. Each `run promote` must fail with no tag writes. Set only `devcontainer/opencode2` to the current SHA and run number `"11"` against fixture run `"10"`; `run promote; assert_success; [[ ! -s $REG/tags ]]`. Keep both main-head checks.
- [ ] Run `bash tests/run-bats.sh "$N"`; expect three writes instead of five and missing preflight failures. Task 2 should already reject the swap.
- [ ] Validate both record arrays, run metadata and platform set in `release.jq`. In `release.sh` verify all ten graph locations and both children against Base per architecture. Compare the config-derived `.image` to the fixed expected ID and the artifact record, excluding only `.root` as in Task 4. Reject unexpected fields. Serialize one `jq -ceS` index per edition, AMD64 then ARM64 followed by attestations; preserve SHA, run ID and run number annotations. Compute expected SHA-256 from exact bytes.
- [ ] Before any write, fetch all five references, allowing explicit absence only for new primaries. Require existing Base and legacy OCI indexes with exactly one runnable Linux manifest per required platform. Fail closed on unreadable or ambiguous states. Apply same-SHA higher-run suppression across all five, skip identical bytes, recheck main. Keep the existing queue and cancellation gates.
- [ ] Push only differences in the asserted order, compare immediate readback bytes before continuing, then independently fetch all five indexes and repeat `verify_family` in `release_verification`. In `fetch_content` require a fresh descriptor lookup and matching digest/size once per repository and digest before returning cached metadata or diff IDs. Create that package's `.live` marker only on success. Propagate failures through the walker to the release process. Preserve metrics and stale retry behavior; do not delete tags.
- [ ] Run `bash tests/run-bats.sh "$N"`; require all preflight, queue, retry and platform checks green. In a disposable test copy, revert only the label check and `.image` derivation to the old caller-supplied ID; require the swap case to fail because promotion now accepts the records. Discard the mutation.
- [ ] Commit `feat(ci): promote three edition indexes and maintain legacy pulls` (minor).

### Task 6: Report uncertain writes and recover from the same records

**Files:** Modify `scripts/ci/release.sh`, `tests/test-native-ci-support.bats`, `tests/test_helper/native-oras.bash`. Exercise `scripts/ci/registry.sh` from Task 5.

**Interfaces:** `finish` writes phase, failing repository and one row per full reference to `$GITHUB_STEP_SUMMARY`: reference, state (`unchanged`, `changed and verified`, `pending`, `uncertain`), expected digest and observed digest when known. For final graph failure include the active full reference, phase and failed object digest in one diagnostic line, using Task 5's caller context. Keep `promote` and `older_same_sha` fixture commands.

- [ ] **Red:** Add the following test and a second case where immediate readback fails after the first write (`FAIL_READ_AFTER_WRITE` matches full ref only after a logged write). Require no later writes, all three original paths byte-identical to their prior values and summary rows for all five references. Use `before=$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})` and `assert_equal "$(sha256sum "$REG"/repos/devcontainer/{latest,opencode,opencode2})" "$before"` around the failed attempt. On a separate retry remove a staged child config and assert failure with unchanged tag log.

```bash
@test "lost acknowledgement retries from retained records without rewriting" {
    release_fixture
    ref=ghcr.io/cwimmer/devcontainer-opencode2:latest
    before=$(sha256sum "$REG"/records-*.json)
    LOSE_REPLY="$ref" run promote
    assert_failure
    grep -F "$ref" "$GITHUB_STEP_SUMMARY" | grep -F uncertain
    grep -F 'ghcr.io/cwimmer/devcontainer:opencode2' "$GITHUB_STEP_SUMMARY" | grep -F pending
    assert_equal "$(wc -l < "$REG/tags")" 2
    run promote
    assert_success
    assert_equal "$(sha256sum "$REG"/records-*.json)" "$before"
    assert_equal "$(grep -Fxc "$ref" "$REG/tags")" 1
    assert_equal "$(wc -l < "$REG/tags")" 5
}
```

- [ ] **Red:** Add a separate case using Task 3's post-promotion fault. Require preflight body reads in all three repositories, five successful writes, a failed live check only in v2, and no extra writes on recovery.

```bash
@test "final live verification detects a shared layer lost only in v2" {
    release_fixture
    d=$(jq -r '.[] | select(.image=="base") | .layers[0].digest' "$REG/records-amd64.json")
    repo=ghcr.io/cwimmer/devcontainer-opencode2
    target=$repo@$d
    before=$(sha256sum "$REG"/records-*.json)
    MISSING_LIVE="$target" run promote
    assert_failure
    assert_equal "$(wc -l < "$REG/tags")" 5
    for p in devcontainer devcontainer-opencode1 devcontainer-opencode2; do
        grep -Fx "ghcr.io/cwimmer/$p@$d" "$REG/blob.reads"
    done
    assert_equal "$(cat "$REG/live.misses")" "$target"
    grep -F release_verification "$GITHUB_STEP_SUMMARY" | grep -F "$repo:latest" | grep -F "$d"
    grep -F "$repo:latest" "$GITHUB_STEP_SUMMARY" | grep -F uncertain
    run grep -F 'ghcr.io/cwimmer/devcontainer:opencode2' "$GITHUB_STEP_SUMMARY"
    assert_success
    refute_output --partial uncertain
    writes=$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")
    : > "$REG/descriptor.lookups"
    : > "$GITHUB_STEP_SUMMARY"
    run promote
    assert_success
    grep -Fx "$target" "$REG/descriptor.lookups"
    assert_equal "$(sha256sum "$REG"/records-*.json)" "$before"
    assert_equal "$(sha256sum "$REG/tags" "$REG/manifest.writes" "$REG/blob.writes")" "$writes"
}
```

- [ ] Run `bash tests/run-bats.sh "$N"`; expect incomplete status reporting. Task 5's live check should already fail the release.
- [ ] Initialize status by full reference before preflight. Mark uncertain before each push, changed and verified only after byte equality, unchanged on matching preflight, uncertain on failed final verification. Preserve exit status on cleanup; report phase and affected package even on preflight failure. Retry by running the same release job, repeating gates and recomputing differences; no new ledger, rollback or re-staging.
- [ ] Run `bash tests/run-bats.sh "$N"`; require correct v2-only attribution despite matching tag bytes, successful recovery with retained records and restored access, no repeated writes, stale suppression and hard failure if required content disappeared. In a disposable copy bypass only the final repository-specific descriptor probe on cache hits. Rerun the suite: the new case must fail at `assert_failure` because the release incorrectly succeeds. Discard the mutation and rerun unmodified.
- [ ] Commit `fix(ci): report uncertain tag writes and verify retry recovery` (patch).

### Task 7: Validate locally and document the migration

**Files:** Modify `README.md`, `CONTRIBUTING.md`, `docs/wiki/{README,repo-map,architecture,configuration,testing,operations,roadmap}.md` where affected. Test `tests/test-{opencode,full-validation,native-ci,devcontainer,version-preview,source-runner}-support.bats`.

**Interfaces:** Produce a rollout checklist in `CONTRIBUTING.md` and dated local evidence in `docs/wiki/testing.md`. Keep hosted and consumer evidence separate.

- [ ] Run `bash tests/run-bats.sh "${L[@]}" "$N" tests/test-{devcontainer,version-preview,source-runner}-support.bats` and `make test_source`. Record counts and any skips. Require green before rollout.
- [ ] On a capable isolated Docker host run `make test_all` and `make -j3 test_all`; require both platform builds and host-native verification. Record host architecture and limitations. If unavailable, record the blocker; fixture runs cannot replace real validation.
- [ ] Document the five references as migration targets with existing working examples retained. Explain Make parent resolution versus CI override, trust gates, digest staging, first publication, private-package possibility, partial summaries and retry via **Re-run failed jobs** for a release-only failure. If artifacts are gone, require a new authorized build. Keep the contributor recipe and mount unchanged.
- [ ] Use both wiki skills. Check default branch, integrated RM-022 files and the approved spec's distinct local, hosted, owner-summary and GHCR evidence before recording RM-022 delivery. Record RM-023 progress and remaining `TODO:` evidence only. Refresh affected Source maps, index and edit dates; verify every cited path and relative link. Run `git diff --check`; expect no diagnostics.
- [ ] Commit `docs(images): explain edition routing and migration checks` (patch). Stop for explicit rollout authorization.

### Task 8: Verify authorized delivery and hand off

**Files:** After authorization and verification, update `README.md`, `CONTRIBUTING.md`, `docs/wiki/{README,testing,operations,roadmap}.md` and affected Source maps. No downstream changes.

**Interfaces:** Delivery record contains integrated SHA, Actions URL, primary index digests, per-platform payload and parent evidence, access results, legacy equivalence and gaps. Use artifacts `native-RUN_ID-amd64` and `native-RUN_ID-arm64`.

- [ ] **Before any push:** Owner checks authenticated `cwimmer` inventory, name ownership or availability, creation policy, source linkage and workflow write grants. Resolve collisions first. Check the three existing pulls with an empty temporary `DOCKER_CONFIG` on each platform. A 403 cannot establish availability. Stop for any missing authorization or failed existing path.
- [ ] With specific authorization for integration and publication, verify `gh run view "$run" -R cwimmer/devcontainer --json url,headSha,headBranch,event,conclusion,jobs` against the integrated main SHA. Require source, trusted AMD64 and ARM64, aggregate and release success on U24. Record job outcomes; verify RM-022 remains advisory. Obtain run artifacts separately from consumer credentials. Inspect all three GHCR package links, ownership and effective grants; owner controls visibility changes.
- [ ] From a clean consumer environment use `oras manifest fetch "$ref" > "$file"` then `sha256sum "$file"` for each of the five tags. Check revision/run annotations and platform descriptors against the artifacts. Fetch each runnable and attestation manifest with `oras manifest fetch "$repo@$digest"` and referenced configs, layers and statements with `oras blob fetch --output - "$repo@$digest"`. Check sizes and hashes, the runnable config's `io.cwimmer.edition` against the table, ordered layer prefixes, uncompressed diff IDs, statement subjects and SLSA materials against the same-architecture Base digest. Compare both legacy platform payloads and attestations with their primaries even if index metadata differs; investigate and record discrepancies.
- [ ] On each native host use `docker pull --platform "linux/$arch" "$ref"` for all five references with clean credentials. Match the pulled image identity to the verified config before runtime checks. Run the Base runtime command from `make test_native` against the pulled ID without rebuilding; use `bash scripts/ci/verify-v1.sh "$id" Dockerfile.OpenCode` and `sh scripts/verify-opencode2.sh "$id"` on matching children. Check `node --version` on v1 and absence of `node` on v2. Record exact pins and results.
- [ ] Create a disposable workspace with `.devcontainer/devcontainer.json` containing `{"image":"ghcr.io/cwimmer/devcontainer-opencode2:latest"}`. Run `devcontainer up --workspace-folder "$workspace"` then `devcontainer exec --workspace-folder "$workspace" opencode --version`; require the checkout v2 pin. Remove only disposable resources.
- [ ] Once all checks pass, publish verified examples in the guides, record evidence and delivery against the integrated commit using both wiki skills, refresh dates and verify links and Source maps. Otherwise keep RM-023 open, document blockers and retain working guidance. Run `git diff --check` and inspect the evidence against the spec.
- [ ] Commit verified results as `docs(images): record RM-023 verification evidence` (patch). No automatic push. Hand the table, legacy behavior and evidence to RM-024 only on delivery; identify it as next and stop.
