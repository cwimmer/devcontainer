---
title: RM-025 — Emergency maintenance releases
type: operations
updated: 2026-12-28
confidence: high
---

# RM-025 — Emergency maintenance releases

[Phase 5 of 6](../roadmap.md#rm-025) · After [RM-024](../roadmap.md#rm-024) is verified.
Use the [working agreement](../roadmap.md#working-agreement) and draft a
prompt for this project alone. Recheck the sources at handoff.

## Outcome

Give the owner a way to ship an urgent, compatible fix to consumers who
cannot change Ubuntu generations yet. The owner decides when the impact
justifies a backport. Once the fix is pushed to the designated maintenance
branch, the same automated workflow validates and publishes it.

Build and rehearse this capability while `main` still publishes U24.
A later branch starting at the last v1 release must contain the workflow
and scripts that know how to process a maintenance push. No scheduled
builds, routine refreshes, permanent branch, support window or automatic
promise to maintain the previous major is implied.

## Example to preserve

Assume `main` is at `v2.1.0` on Ubuntu 26.04. The latest v1 release is
`v1.8.3` on Ubuntu 24.04. A critical OpenCode fix affects both.

1. Apply the appropriate fix to `main`. A patch push releases `v2.1.1`.
2. If the owner calls for the U24 backport, start `maintenance/v1` at the
   verified Git release tag `v1.8.3`, or check the existing branch against
   the latest completed v1 release. Preserve any work already there.
3. Apply the minimum compatible change. Cherry-pick only when appropriate.
   Every new commit requires `Release-Bump: patch`. No merging all of v2
   into v1. A fix that only affects v1 needs no artificial main release.
4. Push once. Release `v1.8.4` for Base, OpenCode v1 and OpenCode v2 even
   if only one child changed. The branch may then remain dormant.

Expected values after the maintenance push, for **each** package:

| Reference | Before maintenance | After maintenance |
| --- | --- | --- |
| `:v1.8.3` | Original digest | Same digest |
| `:v1.8.4` | Absent | New verified U24 digest |
| `:v1.8` and `:v1` | `v1.8.3` | `v1.8.4` |
| `:v1.7` if present | Prior 1.7 release | Unchanged |
| `:v2`, `:v2.1` and `:latest` | `v2.1.1` | Unchanged |

A project pinned to an exact version or an older minor needs an explicit
update to receive this fix. Include this distinction in the operator guide.

## Boundaries and failure handling

- Reuse the existing workflow. Limit trusted publication to `main` and
  eligible `maintenance/vN` pushes in the intended repository. Validate the
  complete ref, older major, prior release ancestry and permitted tags before
  writing. A branch name alone is insufficient. Keep arbitrary branches,
  PRs and validation runs from gaining write access.
- On the first remote push, the branch may be new and already contain the
  patch. Use the verified maintenance base to identify new commits.
  Creating a ref at an existing release, deleting it or rerunning a job
  must not publish an extra patch. Reject a mismatched base, invalid
  history and any `minor` or `major` declaration. Never downgrade the request.
- Keep ordering, retry state and prior-version selection specific to the
  series. A v1 run cannot consume v2 numbering or move a v2 alias. Verify
  the Git tag target and read back unchanged current digests. Document the
  allowed destinations for the original OpenCode aliases before writing.
- Verify both child images use the same old-series base from that build.
  Do not let a floating `latest` on U26 enter local or CI backport builds.
  Preserve two-platform testing, provenance checks and partial-write recovery.

## Proof without a production incident

Rehearse the two histories in disposable Git repositories with an isolated
registry or the repository's registry fixtures. Include branch creation
with and without a fix, a second patch, a dormant branch, a concurrent
main release, replay, invalid trailers, a prohibited version jump and a
partial publication. Assert both the intended writes and the absence of
writes to protected references. Run the focused suites and `make test_source`.

Record before and after refs, digests, workflow selection and the limits
of simulation. Document how to identify the last completed release, apply
the fix, verify all three images, resume an interrupted run and leave the
branch idle. Verify the capability is present in a completed U24 release
before Phase 6. Do not create a live maintenance branch or trigger a real
emergency release for acceptance.

After verification, name [RM-026](../roadmap.md#rm-026) as next and stop.

## Source map

- Owner decisions on 2026-12-28 — scope and sequence of the six release projects.
- `docs/wiki/roadmap.md` — project status, dependencies and delivery rules.
- `.github/workflows/image-build.yaml` — event filters, trusted jobs, publication and concurrency.
- `.github/actions/native-image/action.yml` — boundary between validation and authenticated staging.
- `scripts/ci/aggregate.sh` — event and ref selection of required jobs.
- `scripts/ci/select-cache.sh` — trusted and untrusted build modes.
- `scripts/ci/native.sh` — per-architecture parent substitution.
- `scripts/ci/registry.sh` — ref checks and write destinations.
- `scripts/ci/release.sh` — current main query and promotion state.
- `tests/test_helper/native-workflow.jq` — exact event, job and permission checks.
- `tests/test_helper/native-ci.bash` — simulated main and registry inputs.
- `tests/test-native-ci-support.bats` — refusal, integrity, ordering and retry scenarios.
- `docs/wiki/operations.md` — existing operator instructions.
- [GitHub Actions workflow selection](https://docs.github.com/en/actions/concepts/workflows-and-actions/workflows) — workflow version associated with an event.
- [Git cherry-pick](https://git-scm.com/docs/git-cherry-pick) — selective backports.

## Confidence / gaps

- Solid: maintenance is urgent-only, owner-initiated and patch-only. Current
  CI at intake has several independent checks for main.
- Uncertain / to verify: eligibility checks for an older line, legacy alias policy
  and first-push behavior need proof in the rehearsal. Versions above are examples.
