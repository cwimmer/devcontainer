# RM-025 v1 maintenance implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship an urgent U24 patch from retained `v1` without changing main's images.

**Architecture:** Keep the existing workflow and publisher. Ship both exact
ref checks on U24; the branch's push filter selects which one runs. Main
keeps its existing push validation, parallel builds and release rules.

**Tech Stack:** Git, Actions, Bash, BATS, jq, svu, Buildx, ORAS.

**Spec:** [Approved design](../specs/2027-01-01-v1-maintenance-design.md)

## Global Constraints

Keep U24 on main. No live branch, push, publication, migration or downstream edits.
Use existing jobs, native queues, original artifacts and manual recovery.
Use BATS and existing fixtures; no repository-authored Python.

## Review Focus

1. A first push with a zero predecessor still validates every new commit.
2. A patch on top of v2 history must fail on v1.
3. A partial v1 release must not block main or permit conflicting retries.
4. Local `--pull` must never substitute a published parent.
5. A workflow edit alone should not cause an accidental maintenance release.

---

### Task 1: Rehearse the branch edit and restrict publication

Files: `.github/workflows/image-build.yaml`, `scripts/ci/{aggregate,registry,release,editions}.sh`,
`tests/test_helper/{native-ci.bash,native-workflow.jq}`, `tests/test-native-ci-support.bats`,
`tests/integration/test-{release,native-ci}.bats`.

- [ ] In disposable Git history, put `push_batch missing` **after** the exempt
  boundary and **before** annotated `v1.8.3`. Show ordinary zero-before
  validation rejects it. First-push v1 validation must accept a new patch
  and reject the same missing trailer anywhere after the tag.
- [ ] Rehearse the Task 3 setup, then publish `v2.0.0` from `v1.8.3` with
  main's normal major bump. Advance main to `v2.1.1`; push only the v1 fix.
  Compare tag attempts (`$REG/manifest.writes` excluding `@` digests) and
  successes (`$REG/tags`) per run against explicit lists, retaining duplicates.
  Main writes 14 (exact, minor, major, latest per
  package plus both legacy aliases); v1 writes only `v1.8.4`, `v1.8`, `v1`
  per package. Check exacts first, annotated tag targets and unchanged
  prior exact, older minor, v2, latest and legacy digests across the patch.
- [ ] Cover unchanged creation, first push with a fix, dormant resume,
  `v1.8.5`, replay and main advancing during a partial v1 publication.
  Assert no protected tag attempts even on failure or retry.
- [ ] Exercise both workflow configurations and actual staging guards.
  Assert zero writes for deletion, wrong repository/ref/workflow, forced
  updates, wrong base, current major, invalid/mixed trailers and validation runs.
  Interrupt after an exact write; test identical retry and conflicting bytes.
- [ ] Run `bash tests/run-source-tests.sh --integration test-{release,native-ci}.bats`
  and `bash tests/run-bats.sh test-native-ci-support.bats`.
  Confirm failures on historical validation, main-only guards and global selection.
- [ ] For `refs/heads/v1` **replace** ordinary `before..after` validation
  in the read-only source job with `validate_range "$base" "$GITHUB_SHA" false "$tmp"`.
  Use the latest completed v1 tag's peeled commit even on creation. Require
  all new commits to pass and declare `patch`. Reject v2 ancestry. Gate
  trusted v1 jobs on this result and a completed newer main major. Queue
  by branch, check event and destinations before staging, recheck at release.
- [ ] Scope prior tag and incomplete exact checks by series, including main's
  major transition. In `release_refs VERSION` emit the existing first nine
  refs for v1 maintenance; reserve `promotion_refs` for main's alias writes.
  Keep graph verification, exact-byte comparison, readback and Git tag last.
- [ ] Repeat both focused commands; require all pass. Commit the tested change
  with `Release-Bump: minor` for the new compatible capability.

### Task 2: Bind both local children to the checkout Base

Files: `Makefile`, `tests/test_helper/{image-build,image-docker}.bash`,
`tests/integration/test-{opencode,full-validation}.bats`.

- [ ] Replace the published-parent expectation with trace assertions for
  both native and multi-platform targets: both children consume the same
  verified Base per platform; failed Base verification blocks both.
- [ ] Run `bash tests/run-source-tests.sh --integration test-{opencode,full-validation}.bats`;
  confirm the missing parent override fails.
- [ ] Export checkout Base once per requested platform. For each of `linux/amd64`
  and `linux/arm64`, pass both children that platform's verified manifest via
  `--build-context ghcr.io/cwimmer/devcontainer:latest=oci-layout://PATH@DIGEST`
  with matching `--platform`, as in `scripts/ci/native.sh`. Load native
  images from those exports for runtime tests. Share Base under parallel Make.
- [ ] On a capable Docker host run `make test_opencode test_opencode2` with
  real Buildx. For all four child manifests use the existing OCI records
  and `identity.sh ancestry` to verify parent digest and ordered layer/diff-ID
  prefixes against the matching Base. Record results or the specific host
  limitation; command traces alone cannot verify BuildKit resolution.
- [ ] Repeat the focused command; require all pass. Commit the compatible
  parent fix with `Release-Bump: patch`.

### Task 3: Record rehearsal and delivery limits

- [ ] Repeat all focused commands and run `make test_source`. Require zero
  failures. Record workflow selection, before/after refs and digests, Git
  targets, prohibited-write checks and simulation limits in `docs/wiki/testing.md`.
- [ ] Document in `CONTRIBUTING.md` the **migration-only** setup: retain `v1`
  at the final verified U24 tag, preserving existing work. On v1 alone change
  `.github/workflows/image-build.yaml` → `on.push.branches: [main]` to `[v1]`.
  Use this setup commit alone; leave main's workflow untouched:

      ci: enable v1 patches [skip ci]

      Release-Bump: patch

  Validate locally first: `[skip ci]` skips all push workflows for that push.
  Verify no release at migration. Rehearsal checks the edited YAML and message;
  only GitHub can confirm the skip. The first fix still validates both commits.
- [ ] Update `README.md` and `docs/wiki/{architecture,operations,roadmap}.md`.
  For emergencies apply a compatible patch and push once. Document verifying
  all images and protected refs, retrying with original artifacts and leaving
  v1 idle. Exact, digest and older minor pins need explicit updates.
- [ ] Check links and `git diff --check`; commit documentation with `Release-Bump: patch`.
- [ ] Verify integrated source, successful hosted run, annotated tag and
  three U24 package digests before declaring delivery. If unavailable,
  record the gap and stop. After verification name RM-026 next and stop.
