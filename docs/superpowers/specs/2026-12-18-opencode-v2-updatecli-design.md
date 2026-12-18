# OpenCode v2: tokenless GitHub release discovery

**Status:** Design approved by the owner, including the tokenless REST refinement.

## Intent and scope

Preserve `make upgrade-opencode2`, replacing its Bash invocation with a direct
Updatecli command. OpenCode v2 is now the upstream default, so discover its version
from GitHub's public REST `releases/latest` endpoint, not npm metadata.

Keep the stable 2.x lane. If GitHub's latest moves to another major, fail without
changing files; do not search historical releases or silently follow a new major.
This deliberately replaces the earlier npm highest-published-2.x policy for this
individual Make target. Installation is unchanged: `Dockerfile.OpenCode2` still
runs the v2 installer with the pinned version and obtains its binaries from npm.

Only `Dockerfile.OpenCode2:ARG OPENCODE_VERSION` is the target. Preserve Terraform,
OpenCode v1, Node.js, every other individual target, and `make upgrade`.
The aggregate continues using the existing Bash/npm discovery until separately
migrated; leave that code intact and document the temporary source difference.

## Approaches and decision

- **npm resource:** preserves the former registry-based selection but does not
  use the upstream GitHub release designation the owner now wants.
- **Native `githubrelease`:** supports historical release filtering, but uses
  GitHub GraphQL and requires authentication. Rejected: this Make target must
  work without a GitHub token.
- **Native JSON source against GitHub REST:** selected by the owner. Follows the
  same tokenless approach already used for Terraform; no reason to add a different
  authentication path. Unlike historical release searching, this checks only
  the single release designated latest.

## Exact Make command

Keep the existing `.PHONY` declaration and echo; replace only its command:

```make
	updatecli pipeline apply --config updatecli.d/opencode2.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

## Exact manifest: `updatecli.d/opencode2.yaml`

```yaml
---
name: Upgrade OpenCode v2

sources:
  version:
    kind: json
    spec:
      file: https://api.github.com/repos/anomalyco/opencode/releases/latest
      key: tag_name
      engine: dasel/v3
    transformers:
      - find: '^v?2\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
      - trimprefix: v

targets:
  opencode2:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile.OpenCode2
      matchpattern: '(?m)^ARG OPENCODE_VERSION=.*$'
      replacepattern: 'ARG OPENCODE_VERSION={{ source "version" }}'
```

The anchored `find` accepts only canonical stable 2.x, with optional `v`.
It produces an empty string on a mismatch; the following `trimprefix` rejects
empty input. This ordering is intentional: native transformers enforce the lane
without a custom selector or runtime wrapper. Prove the installed CLI's nonzero
failure and unchanged-file behavior in integration tests before acceptance.

No credentials, SCM, action, Python implementation, report parser, installer
changes, npm lookup fallback, experimental flags, or new dependencies.
Unauthenticated public REST rate limits still apply; failures must propagate.

## Acceptance

Use BATS with the real installed Updatecli and disposable copies, following the
Terraform fixture pattern. Redirect only the manifest's endpoint to a local
JSON file, with all GitHub token variables unset. Use `v2.6.4` as a fixed fixture,
not a live expected version.

Prove preview is nonmutating; apply changes only the v2 ARG; repeat is unchanged;
dirty edits, v1's identical ARG, Node's ARG and existing/absent backups survive.
Test missing/malformed source data, loopback transport failure, missing target
ARG/file, and rejected tags (`v1.99.0`, `v3.0.0`, `v2.99.0-beta.1`,
`v2.99.0+build`, `v2.06.4`). Verify exit status and complete fixture bytes.
Do not add defensive machinery for hypothetical violations of GitHub's documented
latest-release contract (such as a null required `tag_name`).

Run the complete source and lint gates. Obtain one independent branch review.
No live upgrade of owner pins, merge, push, image build or next-target migration
without separate approval.

## Wiki context used

Consulted `docs/wiki/README.md`, `repo-map.md`, `architecture.md` and
`open-questions.md`. Their source maps identify Make/updater/Dockerfile boundaries.
The wiki's all-Bash description predates the Terraform/v1 migrations; source wins.
No wiki rewrite is part of this change.

## Source-grounding notes

- **Confirmed-from-source:** `Makefile:upgrade-opencode2` still calls Bash;
  `scripts/update-versions.sh` discovers highest canonical stable 2.x from
  `@opencode/cli`; `Dockerfile.OpenCode2` installs the explicit pin.
- **Confirmed-from-source:** `updatecli.d/terraform.yaml` already uses native
  JSON, public GitHub REST, `dasel/v3`, and a native file target.
- **Confirmed-upstream:** on inspection, GitHub latest was stable `v2.6.4`.
  The v2 installer downloads pinned npm artifacts. Neither observation is a
  build/publication guarantee or a fixed live test assertion.
- **Confirmed-upstream-source:** Updatecli 0.126.0 `githubrelease` searches via
  GraphQL; native `find` returns empty on mismatch and the next transformer
  rejects empty input. End-to-end failure semantics still need CLI tests.
- References: https://api.github.com/repos/anomalyco/opencode/releases/latest
  and https://opencode.ai/v2/install
- Transformer source:
  https://github.com/updatecli/updatecli/blob/v0.126.0/pkg/core/transformer/main.go
