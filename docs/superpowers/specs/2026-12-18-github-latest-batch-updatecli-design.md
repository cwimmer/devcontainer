# Nine GitHub Latest targets: direct Updatecli migration

**Status:** Approved by the owner on 2026-12-18. Implementation awaits review of
the [implementation plan](../plans/2026-12-18-github-latest-batch-updatecli.md).

## Intent and scope

Continue the incremental replacement of Bash-backed individual Make upgrades with
native Updatecli. Bundle nine applications that already share the same discovery
policy and destination shape into one design and one implementation branch.

Preserve the public `make upgrade-<tool>` names, GitHub's Latest designation,
leading-`v` removal, and each application's exact Dockerfile ARG. Make invokes
Updatecli directly, without a wrapper, custom selector, report parser, Python
implementation, or provisioning framework.

All destinations are in the base `Dockerfile`:

| Tool / Make suffix | GitHub repository | Destination ARG |
| --- | --- | --- |
| `tflint` | `terraform-linters/tflint` | `TFLINT_VERSION` |
| `trivy` | `aquasecurity/trivy` | `TRIVY_VERSION` |
| `terraform-docs` | `terraform-docs/terraform-docs` | `TERRAFORM_DOCS_VERSION` |
| `doctl` | `digitalocean/doctl` | `DOCTL_VERSION` |
| `gh` | `cli/cli` | `GH_VERSION` |
| `bats` | `bats-core/bats-core` | `BATS_VERSION` |
| `helm` | `helm/helm` | `HELM_VERSION` |
| `kind` | `kubernetes-sigs/kind` | `KIND_VERSION` |
| `kubectx` | `ahmetb/kubectx` | `KUBECTX_VERSION` |

## Approaches and decision

- **One application at a time:** smallest individual review, but repeats the
  established Terraform migration nine times. The owner instead selected a batch.
- **Nine independent native manifests in one batch:** selected. Reuse Terraform's
  public REST JSON source and file target, with one manifest per application.
  This preserves individual invocation and makes mappings directly reviewable.
- **Shared generated configuration or a runtime dispatcher:** rejected. It adds
  indirection to nine simple configurations and conflicts with direct invocation
  and the no-framework constraint. Native `githubrelease` is also unsuitable:
  the prior v2 investigation established that its GraphQL path needs credentials,
  whereas public REST is already proven in this repository.

This is a small migration using existing capabilities, not a new updater system.
Implementation and final branch review remain inline and independent,
respectively, as previously selected by the owner.

## Native manifests and Make recipes

Add `updatecli.d/<tool>.yaml` for each table row. Each source reads
`https://api.github.com/repos/<repository>/releases/latest`, selects `tag_name`
with native JSON and `dasel/v3`, then applies `trimprefix: v`.

For example, `updatecli.d/tflint.yaml`:

```yaml
---
name: Upgrade tflint

sources:
  version:
    kind: json
    spec:
      file: https://api.github.com/repos/terraform-linters/tflint/releases/latest
      key: tag_name
      engine: dasel/v3
    transformers:
      - trimprefix: v

targets:
  tflint:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile
      matchpattern: '(?m)^ARG TFLINT_VERSION=.*$'
      replacepattern: 'ARG TFLINT_VERSION={{ source "version" }}'
```

Substitute only the display name, repository, target ID, and ARG for other rows.
Do not add a semver filter, major cap, historical search, or fallback. In
particular, Helm remains free to follow an upstream Latest major change. GitHub's
documented Latest behavior is the selection policy, not a locally sorted version
history. Strip one leading `v`; leave an already unprefixed tag unchanged.

Keep each existing `.PHONY` declaration and echo. Replace only its Bash command:

```make
	updatecli pipeline apply --config updatecli.d/tflint.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

Use the corresponding manifest path for each target. No credentials, SCM,
actions, experimental flags, staging, committing, or pushing are configured.
Tokenless public REST remains subject to GitHub's unauthenticated rate limits;
request failures must fail the Make operation.

## Preserved boundaries and visible differences

- Leave `scripts/update-versions.sh` intact, including all nine discovery
  functions, explicit-version handling, and aggregate behavior.
- Leave aggregate `make upgrade` and the individual Go, kubectl, Updatecli,
  Runner.Server, asdf, and Node.js routes on Bash.
- Leave the completed Terraform, OpenCode v1, and OpenCode v2 migrations intact.
- Each new individual route edits only its mapped ARG and neither creates nor
  changes `.backup` files, matching the other migrated individual routes.
  Aggregate Bash upgrades retain their shared-backup, non-transactional behavior.
- Preserve unrelated dirty edits, similarly named ARGs, other base pins, derived
  Dockerfiles, and existing backup bytes.
- Do not change installation recipes, actual pins, tool defaults, test
  provisioning, image validation, CI/publication, or downstream Python tooling.
- Keep the separately planned BATS-first cleanup separate. Its current owner
  edits are not part of this design or its implementation commit.

Update `CONTRIBUTING.md` to identify all twelve direct Updatecli targets and the
remaining Bash routes. Show a preview using a single manifest:

```sh
updatecli pipeline diff --config updatecli.d/tflint.yaml \
    --disable-changelog --disable-version-check
```

Retain the documented aggregate/individual OpenCode v2 source difference.

## Acceptance: failures protected against

Use BATS and reusable Bash orchestration, with existing command-line assertions.
Exercise the real installed Updatecli in disposable checkouts, including paths
with spaces. No new repository-authored Python, inline Python, generated Python
fixture, dependency, or standalone Go program is needed for this batch.

Use a shared test-only table with the nine independently expected repository/ARG
mappings. Check each production URL against that table before redirecting the
copied manifest to a local JSON fixture. Unset GitHub credentials in the child
test environment. Never call live discovery or edit the owner's pins as a test.

Consolidate common cases rather than copying nine whole test suites:

| Failure prevented | Required observable check |
| --- | --- |
| Wrong Make route, manifest, arguments, or hidden validation | For every target, capture the exact Updatecli argv in a disposable fixture; reject Bash fallback and extra test/build/provisioning calls. Verify a failing CLI makes Make fail. |
| Wrong upstream, wrong ARG, or collateral writes | For every manifest, preview is nonmutating; native apply changes exactly its mapped ARG to a fixed fixture version; repeat leaves identical bytes. Compare complete fixture trees with independently constructed expectations. |
| Accidental lane restriction | For every manifest, accept a fixed Latest version from a different major than the fixture's current pin. Do not assert a live release number. |
| Damage to edits or backups | Include unrelated dirty lines, ARG-prefix decoys, derived Dockerfiles, and backups in complete-tree comparisons. Run the batch matrix with existing backups and with no backups. |
| Incorrect handling of unprefixed tags | Exercise an already unprefixed fixture through the common source/transformer pattern. |
| Swallowed source/transport failures | On a representative manifest, test missing and malformed JSON, missing `tag_name`, and refused loopback transport; require nonzero status and unchanged fixture bytes. |
| A target silently succeeding without its destination | For every manifest, remove its ARG and require failure with no writes. Exercise missing `Dockerfile` once for the common file-target behavior. |
| Unintended migration of aggregate or remaining routes | Keep one BATS routing check for aggregate and all six remaining Bash targets; preserve existing Bash discovery and explicit-version tests. |

Shared source failures need not be repeated nine times: per-manifest mapping,
preview/apply, and missing-ARG checks establish that all nine use the intended
configuration. Expand negative coverage only for an observed behavioral difference.
Do not add speculative GitHub contract-violation defenses such as validation of
a null required `tag_name`, duplicate ARG frameworks, or an API schema validator.

Remove the nine migrated names from the current legacy Bash-only tuple in
`tests/test_validation_contracts.py` if it still exists at implementation time.
This is deletion of obsolete expectations, not new Python logic. If the separate
BATS-first work has replaced that check, adjust its BATS successor instead; do not
restore Python. Put new coverage in the existing BATS source suite with a focused
Bash helper so the current source runner needs no new registration.

Run focused BATS checks test-first, then the complete current source and lint
gates. Obtain one independent final branch review. Local source evidence does
not establish live GitHub availability, artifact availability, image/runtime
success, remote CI, or publication.

## Approval and execution boundary

Follow the [implementation plan](../plans/2026-12-18-github-latest-batch-updatecli.md)
after its review. Use an isolated implementation worktree and inline execution;
do not reopen the execution-method choice.

Merging, pushing, live upgrades, image builds, and migrations beyond these nine
targets require separate authorization.

## Wiki context used

- [Index](../../wiki/README.md) and [repo map](../../wiki/repo-map.md) identify
  source boundaries.
- [Architecture](../../wiki/architecture.md) and
  [operations](../../wiki/operations.md) explain pins, Make entry points, and
  aggregate backup behavior.
- [Testing](../../wiki/testing.md) identifies current source/runtime gates.
- [Open questions](../../wiki/open-questions.md) records existing verification
  boundaries; none changes this batch's source policy.
- [Roadmap RM-001](../../wiki/roadmap.md#rm-001) and the
  [BATS-first design](2026-12-18-bats-first-design.md) identify separate planned
  test cleanup, not delivered behavior or authorization to perform it here.

The architecture's all-Bash version flow and parts of testing coverage predate
current migrations and testing-policy changes. Source and current `AGENTS.md`
take precedence. No wiki edits are included in this batch.

## Source-grounding notes

- **Confirmed-from-source:** `scripts/update-versions.sh` uses exactly the nine
  REST repositories and ARG destinations listed above, strips a leading `v`,
  and imposes no major-specific filter on these tools. `Makefile` still routes
  these nine individual targets through Bash.
- **Confirmed-from-source:** `updatecli.d/terraform.yaml` supplies the exact
  native JSON/file pattern. `tests/test_helper/terraform-updatecli.bash` and
  `tests/test-opencode-support.bats` establish disposable real-CLI fixtures,
  full-tree comparisons, and operational failure checks.
- **Confirmed-from-source:** `CONTRIBUTING.md` distinguishes direct targets from
  aggregate behavior. The legacy Python routing tuple remains in
  `tests/test_validation_contracts.py`; `AGENTS.md` now requires BATS-first tests
  and prohibits adding repository-authored Python.
- **Inferred-from-source:** one shared Bash test helper and data-driven BATS
  coverage suffice because the nine source/target structures are identical.
- **Still-uncertain:** native success/failure semantics for these new manifests
  await implementation tests. The separate testing cleanup may change test file
  locations before implementation; follow its delivered interfaces if present.
