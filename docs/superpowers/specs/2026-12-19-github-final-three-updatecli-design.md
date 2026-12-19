# asdf, Updatecli and Runner.Server: direct Updatecli migration

**Status:** Proposed design. The owner approved this three-target scope;
implementation awaits approval of this document and review of its plan.

## Intent and boundaries

Finish the individual GitHub Latest migrations without changing discovery
policies. Preserve `make upgrade-asdf`, `make upgrade-updatecli`, and
`make upgrade-runner-server`; replace only their Bash commands with direct native
Updatecli calls.

| Tool / manifest basename | GitHub repository | ARG in `Dockerfile` | Output policy |
| --- | --- | --- | --- |
| `asdf` | `asdf-vm/asdf` | `ASDF_VERSION` | Preserve `tag_name` unchanged, including leading `v`. |
| `updatecli` | `updatecli/updatecli` | `UPDATECLI_VERSION` | Require non-draft, non-prerelease and canonical `vMAJOR.MINOR.PATCH`; remove `v`. |
| `runner-server` | `ChristopherHX/runner.server` | `RUNNER_SERVER_VERSION` | Same strict policy as Updatecli. |

Keep aggregate `make upgrade` and `scripts/update-versions.sh` unchanged, including
all discovery, explicit-version, backup and partial-success behavior. Leave Go,
kubectl, Node.js and the twelve completed direct routes unchanged. Do not alter
owner pins, installation recipes, runtime defaults, test provisioning, image
validation, CI/publication or the separate BATS-first cleanup.

## Approaches and decision

- **Native JSON sources against public GitHub REST:** proposed implementation of
  the approved direct-native scope. Reuse the existing resource and transformer
  patterns; retain the stricter tools' validation inside their source evaluation.
- **Native `githubrelease`:** rejected as in the earlier migrations. Its GraphQL
  path requires authentication; these public upgrade operations remain tokenless.
- **Shell/jq validation or a custom selector program:** rejected. That retains an
  imperative updater layer rather than migrating to direct native Updatecli.
  Separate remote flag conditions would also split one release's validation over
  multiple requests; one source evaluation keeps tag and flags together.

This is a small extension of the established design, with two distinct source
profiles rather than a general validation framework. The embedded Dasel
expression below is a documented native resource query, not a custom program.

## Exact Make shape

Retain existing echoes and `.PHONY` declarations. For each tool, substitute its
manifest basename into:

```make
	updatecli pipeline apply --config updatecli.d/asdf.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

No wrapper, Python, report parser, new dependency, installer, SCM, action,
experimental flag, credentials or authentication fallback.

## Native source profiles

All three manifests use `kind: json`, `engine: dasel/v3`, and
`https://api.github.com/repos/<repository>/releases/latest`. Read only that one
release designation: no historical search, highest-version sorting, fallback or
major-version restriction.

### asdf: preserve the complete tag

`updatecli.d/asdf.yaml` reads `key: tag_name` with no transformers. A fixture
`v9.8.7` must produce `ARG ASDF_VERSION=v9.8.7`, not `9.8.7`.
An already unprefixed tag remains unprefixed. Do not introduce canonical-semver
validation or draft/prerelease filtering that the existing asdf route lacks.

### Updatecli and Runner.Server: preserve stable-release validation

Use the same source block in `updatecli.d/updatecli.yaml` and
`updatecli.d/runner-server.yaml`, substituting the approved repository:

```yaml
sources:
  version:
    kind: json
    spec:
      file: https://api.github.com/repos/updatecli/updatecli/releases/latest
      key: >-
        if (draft == false && prerelease == false)
        { tag_name } else { "" }
      engine: dasel/v3
    transformers:
      - find: '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
      - trimprefix: v
```

The conditional admits only releases whose two flags are false. The anchored
regex requires a leading `v`, all three numeric components, and no leading zero
except the component `0`. Reject unprefixed tags, prerelease/build suffixes,
partial matches and whitespace. These are existing policies, not new constraints.
Allow any major, including zero; do not pin Updatecli to its currently installed
major or confuse upgrading its Dockerfile pin with replacing the running CLI.

The false branch returns an empty candidate, which must fail source selection or
the subsequent transformer chain. Native `find` returns empty on a tag mismatch;
the following `trimprefix` rejects empty input, as proven for OpenCode v2.
Both preview and apply must return nonzero for rejection, not report a successful
skip. Verify this complete query/transformer combination with Updatecli 0.126.0
before accepting implementation; documentation alone is not execution evidence.
If it cannot express the policy, report the incompatibility rather than weakening
validation or adding a wrapper.

## Exact target shape

Each manifest declares `name: Upgrade <tool>` and one native file target:

```yaml
targets:
  asdf:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile
      matchpattern: '(?m)^ARG ASDF_VERSION=.*$'
      replacepattern: 'ARG ASDF_VERSION={{ source "version" }}'
```

Substitute the table's target ID and ARG for the other two. Edit only the exact
ARG line; preserve unrelated dirty edits, ARG-prefix decoys, other pins and both
derived Dockerfiles. As with all migrated individual routes, neither create
backups nor modify existing `.backup` files. Public unauthenticated GitHub rate
limits still apply; transport/source failures must propagate.

## Acceptance: behavior, not another defensive framework

Use BATS and Bash with the real installed CLI and disposable checkouts, including
paths with spaces. Reuse existing fixture orchestration where it remains clear;
keep the three tools' independent expected mappings and output policies explicit.
Do not append asdf blindly to tests that expect every tag's `v` to be removed.
Resolve the binary before isolating HOME/XDG state, unset GitHub credentials, and
redirect only copied manifests' verified production URLs to local JSON responses.
Run preview from the fixture directory, not merely with an absolute config path.

- For each target, capture exact Make argv, prove CLI errors propagate and no
  Bash fallback or validation/build/provisioning step runs.
- For each manifest and both backup states, preview changes no bytes, apply
  changes exactly its ARG, and repeat leaves the expected complete tree unchanged.
  Include dirty edits, decoys, other pins, derived files and distinct backups.
- Use fixed response `{"tag_name":"v9.8.7","draft":false,"prerelease":false}`:
  asdf retains `v9.8.7`; the other two write `9.8.7`. Use fixture old versions
  `v1.2.3` and `1.2.3`, respectively, to prove cross-major updates.
- Prove asdf also preserves an unprefixed tag and does not gain the other tools'
  strict version filter. A noncanonical fixture tag such as `v9.8.7+build` must
  remain unchanged by asdf discovery.
- For both strict tools, reject `draft:true` and `prerelease:true` independently.
  Also reject `9.8.7`, `v09.8.7`, `v9.08.7`, `v9.8.07`, `v9.8`,
  `v9.8.7-rc.1`, `v9.8.7+build`, `prefix-v9.8.7`, and surrounding whitespace.
  Require nonzero preview/apply and unchanged complete fixture bytes. Prove
  `v0.0.0` remains valid.
- Cover missing/malformed source data, missing `tag_name`, refused loopback
  transport, missing destination ARG and missing `Dockerfile`, requiring failure
  without writes. Shared parsing/transport failures need not be copied three times;
  exercise missing flags for the strict source profile.
- Retain all Bash explicit-version and aggregate tests. Existing broad malformed
  API/type fixtures belong to that still-supported Bash path; do not duplicate
  every hypothetical API-contract violation in new native tests. Do not remove
  the two explicit stable-release flag checks as an optimization.
- Narrow the remaining-Bash routing loop to `all golang kubectl nodejs`.
  Replace the now-obsolete two-tool Bash Make-routing assertions with the direct
  contracts; retain independent tests of the actual Bash script.
- Delete these three names from the legacy Python Bash-only tuple if it still
  exists; add no Python logic or fixtures. If already replaced by separate
  BATS-first work, adjust its delivered BATS successor instead.

Update `CONTRIBUTING.md` to identify fifteen direct targets, the three remaining
individual Bash routes and aggregate route. Explain asdf's preserved tag and the
two strict tools' stable-release policy, tokenless discovery, backup behavior,
pin-only scope, and previews such as:

```sh
updatecli pipeline diff --config updatecli.d/updatecli.yaml \
    --disable-changelog --disable-version-check
```

Preserve the documented aggregate/individual OpenCode v2 source distinction.
Run test-first focused BATS, the complete current source suite and all hooks.
Obtain one independent whole-branch review after inline implementation, not
per-task agent reviews. Do not run live upgrades against owner pins as tests.

## Approval boundary

TODO: After design approval, write the implementation plan and wait for its review.
Use an isolated implementation worktree and the already selected inline execution.
This scope approval does not authorize implementation from an unapproved design,
merging this new batch, pushing, image builds, or migrating the remaining sources.

## Wiki context used

- [Index](../../wiki/README.md), [repo map](../../wiki/repo-map.md) and
  [architecture](../../wiki/architecture.md): pin/Make/updater boundaries.
- [Open questions](../../wiki/open-questions.md): existing verification limits.
- [Roadmap](../../wiki/roadmap.md): BATS-first cleanup remains separate planned
  work, not a prerequisite or permission to expand this migration.

The architecture's all-Bash description predates completed migrations; current
source takes precedence. No wiki rewrite is included.

## Source-grounding notes

- **Confirmed-from-source:** `scripts/update-versions.sh` retains asdf's tag and
  validates Updatecli/Runner.Server's flags, mandatory `v`, canonical numeric
  components, and final unprefixed pin. `Makefile` still routes these three via
  Bash. `tests/test-opencode-support.bats` protects both strict tools' discovery,
  explicit versions and aggregate behavior.
- **Confirmed-from-source:** existing manifests and
  `tests/test_helper/github-latest-updatecli.bash` establish native JSON/file
  resources and disposable fixture comparisons. `updatecli.d/opencode2.yaml`
  establishes the intentional `find` then `trimprefix` failure pattern.
- **Confirmed-upstream:** Updatecli 0.126.0 embeds Dasel v3.11.2 and supports
  native JSON source queries. Dasel documents `if (...) { ... } else { ... }`
  and boolean expressions. References:
  [JSON resource](https://www.updatecli.io/docs/plugins/resource/json/),
  [Dasel conditionals](https://daseldocs.tomwright.me/syntax/conditionals.md),
  [pinned dependencies](https://github.com/updatecli/updatecli/blob/v0.126.0/go.mod),
  [JSON source](https://github.com/updatecli/updatecli/blob/v0.126.0/pkg/plugins/resources/json/source.go).
- **Inferred-from-source:** the single-source conditional plus existing native
  transformers can preserve the strict policy without remote condition checks.
- **Still-uncertain:** real-CLI acceptance of the combined query, failure exit
  status and unchanged-file semantics await implementation tests. No new live
  upstream query, build, runtime, remote-CI or publication verification was done.
