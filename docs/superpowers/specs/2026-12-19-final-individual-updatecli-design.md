# Go, kubectl and Node.js: finish individual Updatecli routes

**Status:** Approved by the owner on 2026-12-19. Specification only;
implementation awaits review of the
[implementation plan](../plans/2026-12-19-final-individual-updatecli.md).

## Intent and boundaries

Convert the final three individual Make upgrades to direct native Updatecli.
Preserve their current source designation, output granularity, Make names and
destination ARGs. This completes all eighteen individual routes without deciding
the separate aggregate migration.

| Target / manifest basename | Source | Destination | Selection and output |
| --- | --- | --- | --- |
| `golang` | `https://go.dev/VERSION?m=text` | `Dockerfile`, `GOLANG_VERSION` | First response line; remove one initial `go`. Ignore subsequent Go build-time metadata. |
| `kubectl` | `https://dl.k8s.io/release/stable.txt` | `Dockerfile`, `KUBECTL_VERSION` | Upstream stable designation; remove one initial `v`. Follow HTTP redirects. |
| `nodejs` | `https://nodejs.org/dist/index.json` | `Dockerfile.OpenCode`, `NODE_MAJOR` | First array entry's `version`; extract the digits between initial `v` and first dot. |

No highest-version search, alternate endpoint, LTS filter, major ceiling or new
canonical-semver restriction. In particular, Node.js is **not** latest LTS and
does not write a full version. Go and kubectl retain unprefixed values as-is.

Leave aggregate `make upgrade`, `scripts/update-versions.sh`, its explicit-version
interface, and its backup/partial-success behavior unchanged. Preserve the fifteen
completed manifests and recipes. Do not alter owner pins, installers, generated
asdf defaults, credentials, provisioning, runtime validation or CI/publication.
The separate BATS-first cleanup is not part of this batch.

## Approaches

Continue the established **native sources and native file targets**, with Make
invoking Updatecli directly. This is the proposed continuation of the owner's
existing conversion constraints, not a new updater architecture.

- **Endpoint-preserving file/JSON resources:** selected proposal. Native text
  sources can read the two text designations, and native JSON can select Node's
  first entry. Native transformers perform prefix removal and major extraction.
- **Language-specific latest-version plugins:** not selected. They may use
  different sources, sorting or release filters; equivalent output today would
  not establish equivalent discovery policy.
- **Shell/jq sources, wrappers or custom selector programs:** not selected.
  They preserve an imperative updater layer instead of completing the native
  conversion. No Python, report parser or provisioning framework.

This is a small extension of the existing design, with three explicit source
profiles rather than a generalized updater framework.

## Make interface and manifests

Create `updatecli.d/golang.yaml`, `updatecli.d/kubectl.yaml` and
`updatecli.d/nodejs.yaml`. Preserve existing echoes and `.PHONY` declarations.
Each individual recipe invokes:

```make
	updatecli pipeline apply --config updatecli.d/golang.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

Substitute the matching basename. No Bash fallback, SCM/action, authentication,
automatic dependency setup, validation or image build.

### Go

Use native `kind: file` with the exact Go URL and `spec.line: 1`, followed by
native `trimprefix: go`. A response:

```text
go9.8.7
time 2026-12-01T00:00:00Z
```

must yield `9.8.7`, never include the timestamp, and not search subsequent lines
when the first line is empty. Preserve first-line values such as `go9.8rc1`
as `9.8rc1`; do not introduce stable-semver filtering.

### kubectl

Use native `kind: file` against the exact stable-text URL, then native prefix
removal. A normal one-line response `v9.8.7` with or without its terminal newline
must yield `9.8.7`, not include that newline in the ARG.

Do not substitute GitHub Latest, impose a major cap, or add canonical-semver
validation. Preserve `9.8.7` unprefixed. Handle endpoint redirects natively.

### Node.js

Use native `kind: json` and `engine: dasel/v3` against the exact index URL,
selecting only the first entry's `version`. Use a native transformer to extract
the major digits, retaining their text rather than coercing through an integer.

A candidate is the native `findsubmatch` transformer with pattern
`^v([0-9]+)\.` and capture index `1`. The implementation plan must settle the
exact selector/transformer syntax against the installed CLI before acceptance.
There is no npm query, LTS test, historical scan or sorting.

For `[{"version":"v9.8.7","lts":false},{"version":"v99.0.0","lts":"Example"}]`,
write `NODE_MAJOR=9`, not `99` or `9.8.7`. A first version `v0.1.0` yields `0`;
`v09.8.7` yields `09`; `v9.8.7-rc.1` yields `9`. Do not add stable-release
filtering absent from the current extraction.

### Response and failure boundary

Native source queries and transformers must return nonzero on transport failure,
empty selection, malformed JSON or missing required data, without target writes.
Do not report a successful skip for these failures.

This specification preserves discovery policy on endpoint-shaped responses,
not every accidental shell behavior on arbitrary malformed bodies. The current
Node sed command can pass through a nonmatching nonempty value unchanged; this
proposal instead permits native extraction to reject such invalid version data.
Approval of this design covers that bounded failure-behavior difference. Do not
silently add further schema/type validation or normalize whitespace/prefixes
beyond the documented output rules. If native text handling changes meaningful
response content, report it rather than adding a wrapper or weakening a test.

## Targets and file safety

Use one exact-ARG native file target per manifest, reusing the established shape:

```yaml
targets:
  golang:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile
      matchpattern: '(?m)^ARG GOLANG_VERSION=.*$'
      replacepattern: 'ARG GOLANG_VERSION={{ source "version" }}'
```

Substitute the correct file, target ID and ARG from the table. For Node.js this
must be `Dockerfile.OpenCode` and `NODE_MAJOR`, never either base-image Node
configuration or `Dockerfile.OpenCode2`.

Preserve unrelated dirty edits, ARG-prefix decoys, other pins, both other
Dockerfiles and all existing `.backup` files. Create no backups. Missing
destination files or ARGs must fail without writes.

## Acceptance and verification

- TODO: Add BATS/Bash tests first and observe relevant failures before changing
  production recipes or adding manifests. No new Python code or fixtures.
- For every route, assert exact direct Make argv, propagated CLI failure and
  missing-executable failure with no Bash fallback, provisioning or image work.
- Use the real installed Updatecli in disposable checkouts with spaces in their
  paths. Resolve its executable before isolating HOME/XDG state. Verify copied
  production URLs before replacing only those copies with local fixture URLs.
  Run preview from the disposable checkout directory.
- For each tool and both backup states, preview changes no bytes; apply changes
  exactly the intended ARG; a second apply leaves the expected complete tree
  unchanged. Include unrelated dirty edits and ARG-prefix decoys in all three
  Dockerfiles, including a `NODE_MAJOR` decoy in a non-target Dockerfile.
- Exercise Go's ignored second line, unprefixed value, noncanonical first-line
  value, and empty first line without falling through to a valid second line.
- Exercise kubectl with/without a final newline and with/without `v`. Use a
  bounded local HTTP redirect fixture to prove redirect handling, not a live
  registry call. Do not infer redirect support from local-file fixtures alone.
- Exercise Node first-entry selection using an unsorted index with a higher
  later version and conflicting LTS status. Cover zero, leading-zero digits and
  prerelease suffix examples above. Assert only the major is written.
- Require nonzero preview and apply and unchanged fixture bytes for representative
  source/transport failures, empty text, malformed/empty Node index and missing
  first-entry version. Cover missing mapped ARG and destination for all three.
  Share parser/transport checks where behavior is genuinely shared; do not build
  a comprehensive malformed-API schema framework.
- Prove sensitivity to wrong Go line selection, Node sorting/LTS/full-version
  mistakes, a wrong destination ARG/file, and missing newline handling.
- Reuse small existing fixture operations where clear, but do not force these
  text/derived-file cases through GitHub-specific repository and base-file
  assumptions. Preserve existing independent GitHub tables and expectations.
- Narrow the remaining-Bash Make-routing check to aggregate `all`. Remove only
  these three obsolete entries from the legacy Python Bash-only tuple if it
  still exists; retain the aggregate assertion and all actual Bash-script tests.
  If separate cleanup has replaced that tuple, update its delivered successor.
- Update `CONTRIBUTING.md`: eighteen direct individual routes, aggregate still
  Bash, source profiles, pin-only/no-backup behavior and preview examples.
  Preserve the aggregate/individual OpenCode v2 discovery distinction.
- Run focused BATS, the complete current source gate and configured hooks.
  Record protected pin, backup, prior-manifest and installed-CLI identities.
  Measure the current baseline; do not assume earlier counts remain current.
- Implement inline in an isolated worktree with one independent final whole-branch
  review, not implementer/reviewer agents per task. No live owner-pin upgrade as
  a test, image build, push or merge without separate authorization.

Native text URL access, Go line selection, terminal-newline handling, HTTP
redirects and Node query/extraction must be proven with the installed CLI.
If any cannot satisfy this design natively, stop and report the specific
incompatibility before expanding scope.

## Approval boundary

Next: owner review of this design, then an executable implementation plan.
Neither writing this specification nor approving it authorizes implementation,
aggregate migration or Bash retirement. After this batch, aggregate
`make upgrade` remains the only Bash-backed Make upgrade route.

## Wiki context used

- [Index](../../wiki/README.md), [repo map](../../wiki/repo-map.md) and
  [architecture](../../wiki/architecture.md): image, Make and pin boundaries.
- [Open questions](../../wiki/open-questions.md): existing verification scope.
- [Roadmap](../../wiki/roadmap.md): BATS-first cleanup remains separate work.

The wiki's all-Bash version-flow description predates the completed migrations.
Current source takes precedence; no wiki rewrite is included.

## Source-grounding notes

- **Confirmed-from-source:** `scripts/update-versions.sh` contains the exact
  endpoints and transformations above and maps Node to `Dockerfile.OpenCode`.
  `Makefile` still routes these three individual targets and aggregate via Bash.
  Existing manifests establish direct JSON/file targets and disabled commit/push.
- **Confirmed-from-source:** `tests/test-opencode-support.bats` retains aggregate
  endpoint/backup tests and remaining-Bash Make checks;
  `tests/test_validation_contracts.py` still lists the three Bash-only names.
  `tests/test_helper/github-latest-updatecli.bash` provides reusable safety
  patterns but assumes a GitHub JSON source and base Dockerfile.
- **Confirmed-upstream:** pinned Updatecli 0.126.0 file sources support URL reads
  and line selection; transformers support prefix removal and capture extraction.
  References: [file resource](https://www.updatecli.io/docs/plugins/resource/file/),
  [pinned file implementation](https://github.com/updatecli/updatecli/blob/v0.126.0/pkg/plugins/resources/file/main.go),
  [pinned transformers](https://github.com/updatecli/updatecli/blob/v0.126.0/pkg/core/transformer/main.go).
- **Inferred-from-source:** these native resources can cover the three policies
  without another updater layer.
- **Still-uncertain:** real installed-CLI text/newline/redirect/query behavior
  awaits implementation tests. No live discovery, image/runtime, remote CI or
  publication verification is claimed.
