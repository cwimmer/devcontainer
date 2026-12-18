# OpenCode v1 Make target: native Updatecli

**Status:** Approved by the owner on 2026-12-18; implemented on the feature branch.

## Intent and scope

Preserve `make upgrade-opencode`, replacing only its Bash invocation with
Updatecli's native npm source and file target. Select the highest published,
canonical stable 1.x version of `opencode-ai`, independent of npm's `latest` tag.

Leave `make upgrade`, `make upgrade-opencode2`, Terraform's completed migration,
Node.js, and every other target unchanged. Change only
`Dockerfile.OpenCode:ARG OPENCODE_VERSION`.
No Python, wrapper, custom version selector, installer, or report parser.

## Approach

Use the native npm resource rather than generic JSON extraction: it already
supports semantic-version filtering. An anchored regex restricts candidates to
plain numeric three-component versions, strict semver rejects leading zeros,
and a major-version constraint selects only 1.x. The filter sorts numerically,
so `1.10.0` wins over `1.9.9` regardless of registry ordering.

The previous Bash source does not exclude deprecated releases. Explicitly
include them here too, rather than silently changing what "highest published
stable 1.x" means. No age/cooldown policy is introduced.

## Proposed Make recipe

Keep the existing `.PHONY` declaration and informational echo; replace only the
command in `Makefile:upgrade-opencode`:

```make
	updatecli pipeline apply --config updatecli.d/opencode.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

The flags match the tested Terraform recipe. No `--experimental` or
`--disable-udash-report`; no SCM or action.

## Proposed `updatecli.d/opencode.yaml`

```yaml
---
name: Upgrade OpenCode v1

sources:
  version:
    kind: npm
    spec:
      name: opencode-ai
      url: https://registry.npmjs.org/
      allowdeprecatedversion: true
      versionfilter:
        kind: regex/semver
        regex: '^([0-9]+\.[0-9]+\.[0-9]+)$'
        pattern: '>=1.0.0 <2.0.0'
        strict: true

targets:
  opencode:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile.OpenCode
      matchpattern: '(?m)^ARG OPENCODE_VERSION=.*$'
      replacepattern: 'ARG OPENCODE_VERSION={{ source "version" }}'
```

The npm source makes HTTP requests itself; it does not require npm or Node.js
to be installed.

## Verification before acceptance

Use BATS and the real installed Updatecli, with a temporary loopback npm registry
fixture and copied Dockerfiles. Redirect only the manifest's registry URL;
use documented npm metadata with version entries matching their version keys.

Prove highest stable 1.x selection with mixed majors, prereleases, build metadata,
numeric ordering traps, and a misleading `latest` tag. Include a deprecated
eligible version to verify preservation of the old selection policy.
Prove preview makes no changes, apply edits only the mapped ARG, repeated apply
is unchanged, and unrelated edits/backups remain intact. Test real operational
failures: registry/package lookup failure, no eligible 1.x release, and missing
target file or ARG. Check command status and file bytes.

Keep the existing tests for unmigrated paths. Do not add runtime validation
frameworks or block on speculative responses outside the registry's contract.
Any demonstrated incompatibility affecting documented npm behavior must be
reported with its actual impact before changing this design.

No live upgrade of owner pins, merge, push, or v2 migration without approval.

## Wiki context used

Consulted `docs/wiki/README.md`, `repo-map.md`, `architecture.md`, and
`open-questions.md`. They identify existing interfaces and sources; the current
Makefile, updater, and completed Terraform manifest are authoritative.

## Source-grounding notes

- Confirmed: `scripts/update-versions.sh:get_latest_opencode_version` selects
  canonical stable major-matching version keys, sorts numerically, and does not
  filter deprecated releases.
- Confirmed: `Makefile:upgrade-opencode` currently calls that source for
  `opencode-ai`, major 1; v2 uses a separate package and Dockerfile.
- Confirmed in Updatecli v0.126.0's npm source: non-`latest` filters use published
  version entries rather than `dist-tags.latest`; deprecated versions require
  `allowdeprecatedversion: true` to preserve this repository's policy.
- Documented: native `regex/semver`, constraints, and `strict` provide the required
  selection controls. Exact behavior remains to be proven with the installed
  binary; reading documentation is not a passing integration test.
- References: https://www.updatecli.io/docs/plugins/resource/npm/ and
  https://www.updatecli.io/docs/core/versionfilter/
