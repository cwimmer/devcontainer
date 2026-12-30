# RM-023 — Publish three Ubuntu 24.04 image repositories

2026-12-30 · Phase 3 of 6 · Proposed for owner review

Consumers choose an edition by repository name. Keep `cwimmer/devcontainer`
as the single source repository, reuse its Base package and add exactly two
packages. Ubuntu upgrades will keep these names. All five references below
use the prefix `ghcr.io/cwimmer/` and support Linux AMD64 and ARM64.

| Edition ID | Recipe | Primary | Also maintain |
| --- | --- | --- | --- |
| `base` | `Dockerfile` | `devcontainer:latest` | — |
| `opencode1` | `Dockerfile.OpenCode` | `devcontainer-opencode1:latest` | `devcontainer:opencode` |
| `opencode2` | `Dockerfile.OpenCode2` | `devcontainer-opencode2:latest` | `devcontainer:opencode2` |

Preserve the toolsets, including Node.js with v1 and standalone v2 without
Node.js. Keep RM-022 advisory. OpenCode pins select bundled software only.
No release version activation, versioned Git or image tags, legacy removal,
downstream edits, emergency releases, Ubuntu upgrade or RM-024 automation.

## Prerequisite evidence

RM-022 meets the prerequisite. The [local record](../../wiki/testing.md#rm-022-local-verification--2026-12-29)
reports 223 passing source tests at `98659b2`. The GitHub API confirmed
[main push 52720218539](https://github.com/cwimmer/devcontainer/actions/runs/52720218539)
at `b9035c1696406fe87cc30bf4147c0ded15e1bcd3`, including mandatory checks,
preview, both trusted native jobs, aggregate and release. The owner supplied
the rendered conditional summary: `preview`, prior none, winner `minor`
at `3010fcbaaaf54eab450616e6a7ed47ea3cb8d50d`, proposal `v1.0.0`, no refusal
or pending endpoint. Git confirms the winner's declaration and ancestry.
The public tags list was empty. The advisory step's conclusion alone would
not establish the proposal.

Independent anonymous GHCR reads returned both Linux platforms and that run
and revision on all three existing indexes. SHA-256 of the response bytes:

| Existing tag | Index SHA-256 |
| --- | --- |
| `latest` | `fb1bdc7f3464f6d9523dae85f79006ab162e8f4a418d9ee87896251734e1c42b` |
| `opencode` | `ca6efbd50781195246ba8e01c79ab0ec0fd5d468afbdd7c87f3d89b30e0a3135` |
| `opencode2` | `3fc0303594f7db226a011dc7b4e6e392ace9ed0654b0c52cbe680904ce6d6311` |

These are predecessor results. Record them separately when updating the
roadmap, which still lists RM-022 as in-progress. They do not establish
RM-023 delivery.

## Approaches

- **A — Direct staging to every destination (owner selected).** Reuse the
  native runners' verified OCI files and existing ORAS traversal. This costs
  additional transfer and verification per package but requires no registry
  copy mechanism or second build.
- **B — Stage primary packages and copy to legacy destinations.** May save
  uploads when registry-side reuse works. Adds a transfer path and another
  failure boundary before promotion.
- **C — Also use local OCI parents in Make.** Closer parity with CI, at the
  cost of multi-platform layout management, storage and cleanup for developers.

## Build and verification

Use a fixed mapping in the checkout, keyed by edition, with separate recipe,
primary repository, primary tag and optional legacy repository and tag.
Use it for native build selection, staging and promotion. Make can use plain
reference variables checked against the same table by BATS. Reject unknown
editions and duplicate destinations. Never derive a write target from an
artifact, Dockerfile text or caller-supplied registry URL.

Use edition IDs for output directories, cache scopes (also include architecture),
runtime dispatch and the record's existing `image` field. Update all producers
and readers together. The three `latest` tags are independent. Use the primary
repository with a local-only export tag for BuildKit's provenance subject.
Never push that tag. Legacy copies retain the same subject and bytes.

**Local.** Keep all six Make image targets, builder, native load, smoke,
verification, `test_all` and best-effort `clean`. Tag local outputs with the
three primary names; use those same references for inspection, execution
and removal. Do not pull either child. Preserve v2's `--pull` for its parent
and runtime verification by inspected ID. With the existing Buildx builder
both child recipes resolve `FROM ghcr.io/cwimmer/devcontainer:latest` from
the published Base. The checkout Base test is a shared prerequisite, not a
parent override. Keep the contributor v2 recipe, `make install-dev-tools`,
startup wait and `devcontainer-opencode2-data` mount unchanged.

**CI.** On each native runner, export Base with maximum provenance, validate
the OCI graph, bind the loaded ID to the selected image and run the checkout's
Base tests. Only then finalize its record and start both children in parallel.
Override the exact `FROM` key `ghcr.io/cwimmer/devcontainer:latest` with
`oci-layout://<base-layout>@<verified-platform-manifest-digest>`. Wait for
both workers. Either failure fails the job and prevents its staging.

Retain checks of descriptor sizes and digests, Linux platform and config,
ordered layer digests, computed uncompressed diff IDs, attestation linkage,
in-toto subjects and SLSA provenance. Bind child to Base by architecture,
commit, run ID and number, exact Base manifest in provenance materials and
matching ordered Base layer and diff-ID prefixes. Recheck ancestry during
release. Run both existing generation-specific verifiers on the exact loaded
images even on cache hits. Finalize records only after runtime success.

## Staging and promotion

Keep read-only untrusted jobs, trusted cache rules and the existing workflow
gates. Only `cwimmer/devcontainer` main pushes and main dispatches may stage
or promote. Keep digest staging after native verification, independently of
source checks. Promotion requires successful source, trusted matrix and
aggregate results, no cancellation and the existing `native-image-release`
queue. Keep the preview out of the release inputs.

1. **Stage by digest.** For each architecture, upload Base once and each
   child twice from its one verified layout. For each destination upload
   missing configs and layers before their manifests, including attestation
   configs and statements. Push the runnable manifest before its attestations.
   Key existence, upload reuse, readback files, diff-ID caches and final live
   checks by repository and digest. A hit in Base proves nothing in another
   package. Only an explicit missing object permits fallback to upload;
   access failures, ambiguous responses and mismatches stop the job.
2. **Read back.** Walk each of the five destination graphs per architecture
   through its own repository. Reconstruct the record and compare to the
   verified export, excluding only the local layout root as today. Emit one
   existing run-scoped artifact per architecture with three records only
   after all reads pass. The legacy destinations need no additional records.
3. **Preflight.** Under the release lock, check current main. Require the
   exact six records, once per edition and architecture, for this SHA, run
   ID and number. Revalidate all destination graphs and both families'
   parentage. Prepare three deterministic OCI indexes in stable platform
   order, with both runnable descriptors, their attestations and the current
   revision and run annotations. Reuse identical serialized child index
   bytes for the corresponding legacy tag. Calculate expected digests.
4. **Inspect all five references before writing any.** Reject unreadable
   states. Allow confirmed absent new tags. For Base and both legacy tags,
   require a publisher-readable index with one runnable Linux descriptor
   for each required architecture. This checks continuity of the existing
   references; full graph verification here applies to the incoming content.
   Check existing consumer pulls separately before rollout. Skip the whole
   stale run if any reference
   shows a higher run number for this SHA or main has advanced. Compare
   current bytes with prepared bytes, then recheck main immediately before
   the first write. A matching reference needs no rewrite.
5. **Promote and verify.** Proposed order: both new primaries, Base, then
   both legacy children, v1 before v2 within each pair. This leaves all old
   paths untouched if a new package rejects its tag. Replace tags directly;
   never delete or temporarily repoint one. Read back each write immediately.
   Finally verify all five indexes and recheck each referenced graph in its
   repository, including live descriptor checks for already verified content.

### Failure and retry

GHCR offers no transaction across these references. A mixed set of builds
can be visible temporarily; every promoted index must already be complete.
Stop on the first failure. Report each full reference, expected digest when
known, observed digest when available, and whether unchanged, changed and
verified, pending or uncertain. A failed response after a possible write
is uncertain until readback. Include the failing phase and repository.
Do not roll back over a newer run.

For promotion failures, rerun the failed release job in the same Actions
run with the retained architecture artifacts. Repeat every gate and read,
recompute indexes and write only outstanding differences. A lost response
after a successful write therefore causes no duplicate write. Superseded
runs stop. Missing records or unavailable staged content block promotion;
restore access and retry first. If the verified inputs are gone, require a
new authorized verified build. A partial native stage never qualifies as a
release. No new retry service or permanent release ledger.

## Owner access and rollout

Before any authorized publication, the owner must inspect the `cwimmer`
package inventory with sufficient privileges, confirm ownership or availability
of the two names, confirm Base access, and resolve collisions or missing
Actions write grants. Never take over an unrelated package. Check Actions
package creation policy and `packages: write`. Use the existing workflow
token and include `org.opencontainers.image.source=https://github.com/cwimmer/devcontainer`
on all built images. Verify the actual repository link and grants in GHCR
after creation; a label alone is insufficient.

Proposed consumer baseline: anonymous pull like today's Base. Before rollout,
test all three existing references with a clean Docker configuration. Stop
the rollout if any fails. New packages may start private. The owner must
confirm intended visibility and explicitly authorize any changes. Consumer
access to new names gates announcement and delivery, not tag promotion:
the workflow can finish while the owner resolves visibility because the
legacy references stay in the existing package. Repeat consumer checks for
all five references independently of publisher access. Keep legacy examples
available and do not announce new references as usable until these checks
pass. A push to main can trigger
publication; this design authorizes neither action.

## Acceptance and handoff

- Before implementation changes demonstrate relevant failing BATS scenarios.
  Exercise both Docker recorders, exact parent override, serial and parallel
  Make dependencies, shared Base, source failure, both child failures,
  cleanup, platform/config mismatches, wrong parent, provenance and ordered
  layer and diff-ID rejection. Keep existing runtime and workflow assertions.
- Give the ORAS double independent repositories for objects and tags. Prove
  routing of three equal tag names, a shared blob missing only in one
  package, missing attestations, denied access, corrupt readback, wrong or
  incomplete records, stale runs, no early writes, partial promotion, lost
  response and successful same-record retry without rebuilds or rewrites.
- Run focused suites, `make test_source` and applicable full `make test_all`
  on a capable host. Register any new suite in `tests/run-source-tests.sh`
  and `tests/test-source-runner-support.bats`. Use BATS and existing CLI
  tools; no repository-authored Python. Record skips and unavailable checks.
- With separate authorization, record the integrated main SHA, U24 Actions
  URL, job outcomes and three primary index digests. Independently fetch
  all five references and their graphs from GHCR. For both platforms compare
  manifests, configs, layers, diff IDs, provenance subjects and Base materials
  with the verified run. If legacy index metadata differs, compare platform
  payloads and attestations and explain the difference. Unexpected publisher
  readback differences still fail the byte check.
- Pull through the normal consumer path on both architectures and run Base
  runtime tests and child version/Node.js checks against pulled identities.
  Start a fresh disposable devcontainer using a new primary and verify its
  tools. Record linkage, visibility, permissions and consumer evidence.
- Update `README.md`, `CONTRIBUTING.md`, affected wiki pages and roadmap;
  check Source map paths, links and modification dates. Separate local,
  hosted, registry and consumer evidence and list gaps. Keep RM-023 open
  until all delivery checks pass. Hand the mapping, legacy behavior and
  evidence to RM-024, identify it as next and stop.

The builder may choose helper boundaries, mapping syntax, temporary directory
names and fixture organization. Owner approval of this reviewed design and
then a separately reviewed plan is required before implementation.

## Wiki context used

- [Wiki index](../../wiki/README.md), [repository map](../../wiki/repo-map.md)
  and [architecture](../../wiki/architecture.md): build and validation boundaries.
- [Roadmap](../../wiki/roadmap.md#working-agreement), [RM-022](../../wiki/briefs/rm-022-version-calculation.md)
  and [RM-023](../../wiki/briefs/rm-023-image-repositories.md): decisions and gates.
- [Testing](../../wiki/testing.md) and [open questions](../../wiki/open-questions.md):
  historical evidence and its limits.

## Source-grounding notes

- **Confirmed from source at `b9035c1`:** `README.md`, `CONTRIBUTING.md`,
  `Makefile`, the three Dockerfiles and `.devcontainer/devcontainer.json`
  establish the current references and local behavior. `.github/workflows/image-build.yaml`,
  `.github/actions/native-image/action.yml` and `scripts/ci/{native.sh,identity.sh,oci.sh,oci.jq,registry.sh,release.jq,release.sh}`
  establish the verified build, single-repository caches and promotion gates.
  `tests/test_helper/{image-docker,native-docker,native-oras}.bash` and
  `tests/test-{opencode,full-validation,native-ci}-support.bats` cover current behavior.
- **Inferred from source:** The retained verified layouts and existing two
  artifacts suffice for direct staging and promotion retry. Measure added
  transfer costs using existing phase summaries.
- **Still uncertain:** Anonymous GHCR token requests returned 200 for Base
  and 403 for both proposed names. Only authorized inventory and actual
  publication and pull checks can settle the access questions. See
  [GitHub's Container registry guidance](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry).
