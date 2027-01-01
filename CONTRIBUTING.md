# Contributing

This guide is for developing the images in this repository. For using an image
in another project, see the [README](README.md).

## Development setup and Git hooks

Clone this repository and open its checkout in Dev Containers, or rebuild and
reopen it. On each start, Dev Containers waits for `make install-dev-tools`
to check prerequisites, prepare the test dependencies and workflow parser,
and install Git hooks. Run the same command from the checkout root to
repeat setup without restarting the container.

This checkout builds `../Dockerfile.OpenCode2` with context `..` and mounts
`devcontainer-opencode2-data` at `/root/.local/share/opencode`. OpenCode data
persists across container recreation when the same named volume is used.

Startup reuses valid dependencies and repairs incomplete or changed setup.
First-time setup and changed pins may need network access. If setup fails,
check its output and restart or rebuild the container. The rebuild pulls the
published base image. Startup checks its prerequisites before touching the
checkout. Setup works offline when the cache or installed tools cover all
three Dockerfile pins. It can fetch missing or invalid tools individually
without waiting for a new image. Source checks do not install
dependencies or contact version APIs. The BATS cache defaults to
`${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats`; set
`DEVCONTAINER_BATS_CACHE` to an absolute directory outside the checkout to
override it.

The image ships mikefarah/yq v4 for developers. Startup separately provisions
the CI workflow parser, kislyuk/yq 3.4.3, in a host-only environment
under `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-workflow-parser`. On a
host with the prerequisites installed, or to repair the caches manually, run:

```sh
make setup_tests
bash scripts/ci/workflow-parser.sh setup
```

`bash scripts/ci/workflow-parser.sh check` prints the verified executable
path offline. Source checks never install it or use a global `yq`.

Startup runs `pre-commit install --install-hooks` to install both `pre-commit`
and `commit-msg` and prepare their environments. Run it from the checkout root
to reinstall. Plain `pre-commit install` also installs both stages and leaves
environment setup until needed. Keep existing hooks in migration mode.

Normal commits with existing staged paths outside `docs/`, including symlinks
and submodules, run the entire source suite once. The source hook skips
docs-only commits. Independently, yamllint, ShellCheck and actionlint each
run on matching staged files.
Pre-commit filters out deleted files before matching hooks, so a deletion-only
commit outside `docs/`, or a rename from outside `docs/` into it, also skips
the source hook. Run `make test_source` explicitly when those changes need
local validation. Pre-commit checks staged changes using its normal
unstaged-change isolation. Even if you bypass local hooks, the image workflow
runs all configured file checks alongside native builds. It checks all
applicable tracked files, so even a docs-only change runs the source suite
once through `source-tests`.

`make pre-commit` is a separate setup/refresh command that installs and
**autoupdates** hooks; do not use it as a check-only command.
The remote `/update-devcontainer` driver intentionally runs it before updating
image pins, then stages `.pre-commit-config.yaml` with the three Dockerfiles so
the refreshed hook revisions are included in the reviewed update.

## Commit messages

The `commit-msg` hook checks every proposed message, including docs, tests,
metadata, empty commits and real merges. Follow [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):
`type(scope)!: description`. Supply a nonempty type and nonblank description.
The parenthesized scope and `!` are optional; a supplied scope must be nonblank.
Leave a blank line after the subject and between any body and the final trailers.

Choose one declaration for consumers of the base and both OpenCode images
together. Never infer it from type, changed paths, PR metadata or other commits.

**Patch** — compatible fixes or maintenance:

```text
docs: clarify image selection

Release-Bump: patch
```

**Minor** — backward-compatible capabilities:

```text
feat(image): add Ansible to the base image

Release-Bump: minor
Signed-off-by: Example Author <author@example.org>
```

**Major** — incompatibilities:

```text
build(base)!: move the base image to Ubuntu 26.04

BREAKING CHANGE: consumers must support the new Ubuntu generation
Release-Bump: major
```

A subject `!` immediately before `:` or any line starting with
`BREAKING CHANGE:` or `BREAKING-CHANGE:` requires `major`. Indent examples,
including those inside Markdown fences. You may declare `major` without a marker.

Git's `interpret-trailers --parse` determines the final block and normalizes
whitespace. The validator converts `BREAKING CHANGE:` to `BREAKING-CHANGE:`
in the input to Git only. Use exactly one `Release-Bump` in that block,
with the case and lowercase value shown. Use `Refs: #123` for references;
Git can ignore `Refs #123` or the whole block containing it.
An internal `feat` can be maintenance:

```text
feat(ci): add a workflow check

Refs: #123
Release-Bump: patch
```

Replace Git's generated merge subject and assess the merge itself:

```text
merge: integrate build fixes

Release-Bump: patch
```

Check a file with `bash scripts/validate-commit-message.sh FILE [SHA]`.
Add `--print-bump` before `FILE` to print the accepted declaration on success.
The optional SHA labels diagnostics. The hook checks the file Git supplies.
Use `git commit --no-verbose` if the editor includes a generated diff.
Exit 0 means accepted, 1 reports a
policy violation with a sample correction, and 2 indicates a usage, read or
parser error. Reassess the impact before using an example. For duplicates,
replace all declarations with one. The validator leaves the file intact.
After local rejection HEAD stays put. Save a copy if needed. For an ordinary
rejected `git commit`, edit and retry the preserved message:

```sh
git commit -e -F "$(git rev-parse --git-path COMMIT_EDITMSG)"
```

If the hook rejects `git merge`, Git preserves the pending merge message in
`MERGE_MSG`. `COMMIT_EDITMSG` may still contain an earlier commit's message.
Edit the file named by `git rev-parse --git-path MERGE_MSG`, save it, then
run `git commit` to review the corrected message and complete the merge.

## Push preflight and recovery

From a full checkout at the proposed tip, verify the live `main` SHA and
check the ordinary push range before pushing:

```sh
before=$(git ls-remote --exit-code https://github.com/cwimmer/devcontainer.git refs/heads/main | cut -f1)
git merge-base --is-ancestor "$before" HEAD &&
bash scripts/ci/validate-push.sh "$before" "$(git rev-parse HEAD)"
```

Stop on nonzero status. Resolve missing history or remote drift and repeat.
The driver checks every newly reachable commit across all parents, including
side commits and merges. The fixed last exempt commit is
`8decb626a8cf06bd7b9b1b84159ac0bc262ae687`; its ancestors are also exempt.
Include all subsequent commits with the enforcing workflow in the first
rollout push. Later pushes exclude everything reachable from their old tip.

If message validation fails on a push to `main`, GitHub already has the
commits. Promotion stops. A rerun checks the same range. Read each reported
SHA and reason, assess consumer impact, then document the issue and any fix
in a compliant follow-up commit and push normally. Keep published history
immutable: never amend, rebase or force-push it. A successful follow-up can
publish the earlier changes while the invalid ancestor remains public.
Do not infer a missing historical declaration.

PRs and manual dispatches skip message validation and stay read-only on
every ref. Avoid Actions skip directives in push messages: a missing run
can block subsequent releases. Resolve the original push before retrying
later runs. Never manufacture a replacement event.

## Image version preview

The offline calculator proposes one version for Base and both OpenCode
images. Direct pushes, docs and merges
count. The highest validated `Release-Bump` across `before..after` wins
once (`major` > `minor` > `patch`; smallest full SHA breaks ties). Declare
`major` for a new Ubuntu generation. The calculator reads declarations,
never Dockerfile differences. No preview reserves a version, writes refs
or feeds publication. Readiness computes the release from authenticated history.

### Reproduce a hypothetical push

Use Bash, Git, jq, GNU tools and a full checkout at `after` with the
[exempt boundary](#push-preflight-and-recovery) reachable from `before`.
Provision `svu` **3.4.4** locally for source tests and active increments.
If installed through asdf without a local selection, export
`ASDF_SVU_VERSION=3.4.4`. Startup and source tests do not install it.

This example treats the last first-parent step as a hypothetical push.
For an actual push or rerun use the original payload's `repository.full_name`,
`ref`, `before`, `after`, `created`, `deleted` and `forced` values. Only
ordinary forward `push` events with the flags below qualify. Never derive
the original range from today's branch tip or the payload's commit list.

```bash
(
  set -euo pipefail
  before=$(git rev-parse HEAD^1)
  after=$(git rev-parse HEAD)
  remote=${PREVIEW_REMOTE:-https://github.com/cwimmer/devcontainer.git}
  tags=$(git ls-remote --refs --tags "$remote" |
    jq -Rn '[inputs | split("\t") |
      if length == 2 then {oid:.[0],ref:.[1]} else error("bad tag row") end]')
  jq -n --arg before "$before" --arg after "$after" --argjson tags "$tags" '
    {event:"push",repository:"cwimmer/devcontainer",ref:"refs/heads/main",
     $before,$after,created:false,deleted:false,forced:false,
     mode:"preview",$tags,activation:null,prior_release:null,
     predecessors:[],disposition:null}' |
    bash scripts/ci/version-preview.sh
)
```

Only inventory capture needs remote access. For an offline fixture set
`PREVIEW_REMOTE` to an independent full mirror. Capture **direct** tag
object IDs, including annotations, before peeling to commits. An empty
array means discovery succeeded with no tags. Stop on discovery failure.
Missing inventory, shallow or missing history, and mismatched full tags
cannot establish a baseline. Restore the full checkout and recapture the
inventory. With no canonical `vMAJOR.MINOR.PATCH` tags, `preview` proposes
`v1.0.0` regardless of winner. Existing full tags require release context.

### RM-024 request and result

The offline command reads one JSON object on stdin. Use full lowercase
40-digit Git IDs. The push identity is `(repository, ref, before, after)`;
run numbers and attempts do not create pushes. `preview` is hypothetical.
For offline scenarios change the example's jq object as follows:

- **Activation:** use `mode:"activate",activation:{$before,$after}` for
  exactly the approved first U24 push. Keep the other context empty.
  RM-024 must rule out prior or partial publication. The first proposal
  here is `v1.0.1` because the manual `v1.0.0` milestone already exists.
  Keep that direct ref in `tags`. A failed activation
  needs explicit approval of its replacement.
- **Active:** for the push immediately after that release, pass the
  activation's old tip as `--arg start "$start"` and use
  `mode:"active",activation:{before:$start,after:$before},prior_release:{tag:"v1.0.1",sha:$before}`.
  Keep the original activation pair thereafter. Supply the last completed
  main `{tag,sha}` reachable from the original `before`. For merged
  maintenance lines also supply `main_releases`, the ordered array of
  main `{tag,sha}` pairs from activation through that prior release.
  Tags must agree with ancestry and numeric order. `svu` applies the
  explicit winning bump to the exact prior tag. Collisions fail.
- **Ordering:** supply same-ref `predecessors` oldest first, each
  `{before,after,outcome}` connecting the prior SHA to this push.
  Gaps, `pending` and `awaiting_publication` delay prediction. For final
  `failed_checks` or `invalid_messages`, revalidation retains every valid
  declaration as a floor, even after a revert. Invalid messages still
  fail their own push. Assess all retained changes in the compliant
  follow-up; no missing impact is inferred.
- **Retries:** replace `disposition:null` with `{kind,tag,sha,before,after}`
  using the original endpoints and verified `completed` release at `after`
  or the next `included` release covering that push. Restore original
  context for replay. RM-024 owns durable event and outcome records,
  retry eligibility, serialization, fresh tag checks and publication.

Stdout contains one object with these fields (diagnostics go to stderr):

| Fields | Value |
| --- | --- |
| `mode`, `repository`, `ref`, `before`, `after` | Request context |
| `status`, `refusal_reason` | Outcome below and reason on refusal |
| `prior_release` | Verified `{tag,sha}` baseline |
| `winning_sha`, `winning_declaration` | Selected commit and impact |
| `proposed_version` | Conditional version or original replay tag |
| `unresolved_predecessor` | `{after}` plus `before` when known |
| `invalid_ancestor_shas` | Array of invalid commit IDs, otherwise `[]` |

Unavailable values are `null`. Exit **0** means `preview`, `pending`
or `replay`. Exit **1** means `refused` for policy (`invalid_messages`
or `already_included`); only `already_included` adds `covering_release`
as `{tag,sha}`. Exit **2** means `refused` for input, history or tool
errors. Neither pending nor refused results propose a version.

CI verifies the host `svu` archive checksum and version before file checks.
Setup failure fails `source`. After checkout, non-cancelled pushes still
run mandatory validation. Failure blocks publication.

## Release activation and recovery

The manual `v1.0.0` Git milestone at `a2f6f98` has no image release.
Only the original annotation `f12b459514c8fb2cfd7832a652f749465effff8b`
qualifies. The `main` push starting at that commit activates `v1.0.1`.
Actions verifies the five existing aliases against the RM-023 publication
at `27afab0`, publishes all three packages and records the digests in the
annotated `v1.0.1` tag. No Actions repository variables are required.
Later pushes recover the activation endpoints from that verified release.
If it is missing, recover the original run before publishing another push.

Verify package grants and tag creation rights before rollout. The workflow
reads live repository and inherited rulesets. It permits tag update and
deletion protections and stops on other active tag rules because it cannot
assume bypass rights. Never move a tag or weaken a rule to finish a release.

1. In Actions, locate the **push** run for the original `main` SHA and
   verify the before/after pair against repository Activity. Record its
   run ID, attempts and the blocking run named in the summary. Resolve
   blockers oldest first. Queue order cannot establish push order.
2. Rerun failed prerequisites on their original run. For a failed
   `release` with valid admission and retained inputs, rerun that job.
   For a blocked or changed proposal rerun `publication_ready` and its
   dependents after clearing the blocker. A verified completion or a push
   already covered by another release needs no further publication.
3. Inspect each observed digest against the proposal. Only proven zero
   writes allow reconsideration; folding a failed publisher also requires
   admission and authenticated failure or cancellation. A lost reply,
   partial publication or uncertain write reserves the original proposal.
   Resume only that owner. A missing tag alone cannot prove zero writes.
   Stop on conflicting bytes, missing proof or a competing writer.
4. Before retention expires, preserve immutable native, release, resume
   and outcome archives, their IDs and digests, job metadata and binding
   step logs. If reruns are exhausted or unavailable, use the procedure
   below. Missing evidence may prevent recovery even with write access.

### Exclusive local recovery

Use a clean, reviewed checkout outside Actions with `gh` read access,
`GITHUB_ACTOR` set to the registry username, `RELEASE_REGISTRY_READ_TOKEN`
for read access, Git, jq with decimal ID support, ORAS and pinned
`svu`. Use absolute, owner-only paths outside the checkout. Keep scratch
`D`, archive root `ARCHIVE`, reports `RELEASE_RECOVERY_REPORT_DIR` and
the owner configuration directory separate. Export `RELEASE_RECOVERY_CONFIG`
pointing to a private JSON file containing `repository` (`cwimmer/devcontainer`),
`activation` (the first push's endpoints) and `tag_policy_sha256`. For this
local recovery pin, order the reviewed ruleset details by numeric ID, remove
`_links` and `current_user_can_bypass`, and hash the bytes of `jq -csS .`
including the final newline. A previously
verified archive can be identified by `retained.directory` and its
independently pinned `retained.sha256`. Choose a fresh archive ID and a
new `PIN` file in a private directory outside the archive and scratch.

```bash
bash scripts/ci/recover-release.sh inspect "$D" "$RUN_ID"
bash scripts/ci/recover-release.sh prepare "$D" "$RUN_ID" "$ARCHIVE" "$ID" "$PIN"
```

Both commands leave remote refs unchanged. Review `D/recovery.json` and
`$ARCHIVE/$ID/review.json` against the original event, baseline, tools,
inputs, digests, Git object, authority and outstanding writes. Independently
approve and retain the exact manifest SHA-256 from `PIN`. Pause main
pushes and retries, drain competing writers and keep the pause until
completion is verified. Supply separate approved `RELEASE_GIT_TOKEN` and
`RELEASE_REGISTRY_READ_TOKEN` credentials, plus `RELEASE_REGISTRY_WRITE_TOKEN`
only when package writes remain. Keep credentials out of shell history.

```bash
bash scripts/ci/recover-release.sh resume "$D" "$RUN_ID" "$ARCHIVE" "$ID" \
  "$APPROVED_MANIFEST_SHA256"
```

Type the exact displayed confirmation after checking the run, archive ID,
digest and pause. Retain attempted and verified checkpoints, their separate
pins and the completion digest. After interruption use the same archive,
approval, reports and pins. Keep the pause on any unexplained difference.

### Replay a locally completed release

If `recover-release.sh resume` verified a release and GitHub Actions has
no successful Git finalization record, replay the original run from a
trusted local checkout:

```bash
bash scripts/ci/recover-release.sh replay "$D" "$RUN_ID" "$ARCHIVE" "$ID" \
  "$APPROVED_MANIFEST_SHA256" "$PINNED_COMPLETION_SHA256"
```

Use an owner-private scratch directory `D`, the same owner configuration
(`RELEASE_RECOVERY_CONFIG`) and checkpoint root
(`RELEASE_RECOVERY_REPORT_DIR`), and read access to Git, the Actions
history and GHCR. The command needs no release write credential or pause
confirmation. On success, `D/recovery.json` contains the historical
decision, version result and predecessor classification.

Obtain both SHA-256 values from the independent owner records. Use the
manifest digest approved before mutation and the completion digest retained
beside the owner configuration in
`.recovery-pins-RUN_ID-ID/completion.json.sha256`. Do not derive either
pin from the archive or the checkpoint report being verified. Replay
verifies the complete archive manifest, the separately pinned Git send
and readback checkpoints, and `completion.json`. It checks the exact
annotated tag and image graphs against current Git and GHCR inventory
and uses the verified completion window to classify the original push
from current Activity and job history. Conflicting evidence, missing
history, or overlapping predecessor attempts cause replay to fail.
Verify the owner's clock against Actions when recording completion
times. This path is unavailable in GitHub Actions.

## Source testing

After startup, use `make test_source` for the source suite alone. To reproduce
the CI file checks, including lint and the source suite, run:

```sh
env -u SKIP pre-commit run --all-files
```

This runs only the file stage. Use the separate message and range checks above.

Run `make test_integration` for the offline suites in
[`tests/integration`](tests/integration). They exercise native builds and
registry staging, installed hooks and push histories in disposable Git
repositories, and a successful release with simulated services. They use
the same BATS cache and external-command guards as `make test_source`.
Local pre-commit skips this suite. The hosted `source` job runs it separately
after file checks and any push validation.

`make test_source` runs the source BATS suites, including source contracts
and mocked updater/Docker orchestration. It needs no Python test venv and
never builds, pulls, or runs images. For full
image validation, see [Image builds and full validation](#image-builds-and-full-validation).
Source tests record each Make upgrade route, run native Updatecli against
local release fixtures for all 22 pins and check GitHub Actions discovery.
Built-base tests compare the installed `gh` package with `GH_VERSION` and
check that `file` identifies text and ELF binaries.

Run a focused source BATS suite if needed:

```sh
# Image recipes and Docker command traces
bash tests/run-bats.sh tests/test-opencode-support.bats
# Upgrade routes, selection policies and failure handling
bash tests/run-bats.sh tests/test-updatecli-support.bats
# Equivalent to the former combined OpenCode suite
bash tests/run-bats.sh tests/test-opencode-support.bats tests/test-updatecli-support.bats
bash tests/run-bats.sh tests/test-devcontainer-support.bats
# Direct commit-message validation; installed hooks run in make test_integration
bash tests/run-bats.sh tests/test-validation-hooks-support.bats
bash tests/run-bats.sh tests/test-version-preview-support.bats
bash tests/run-bats.sh tests/test-container-startup-support.bats
bash tests/run-bats.sh tests/test-remote-update-support.bats
bash tests/run-bats.sh tests/test-full-validation-support.bats
bash tests/run-bats.sh tests/test-runner-server-support.bats
bash tests/run-bats.sh tests/test-native-ci-support.bats
bash tests/run-bats.sh tests/test-bats-support.bats tests/test-source-runner-support.bats
```

`run-bats.sh` accepts explicit source-suite filenames, not runtime files or
arbitrary BATS options. BATS remains the integration runner: keep command
orchestration and readable scenarios in BATS, and use jq for JSON checks such
as the repository devcontainer config and feature lock. The hook integration suite uses
real Git, pre-commit, and Make in offline, disposable repositories to check
staged content and preservation of rejected changes. It verifies that
config-only and mixed commits run `make test_source` once without filenames
and docs-only commits skip it. Run the gate explicitly for deletions and
renames into `docs/`, which pre-commit can filter out. The startup suite uses
disposable checkouts to check stage failures, checkout isolation, and hook
execution after repeated starts. An incompatible pre-commit version stops
startup before setup. The built-base suite runs the same prerequisite check,
creates a temporary Python venv and exercises system and venv pip, pipx and cz.
The remote-update suite runs
the driver from outside a disposable checkout with recording Make and Git
stubs. It checks that the driver validates unchanged pins and stops on a failure. Its
stubbed `test_all` checks invocation only. The OpenCode suite uses a Bash Docker
recorder for all six Make image targets and the standalone v2 verifier. It
records each attempted call as a JSONL argument array and rejects unrecognized
calls. The suite compares the ordered trace with jq to check image identity,
native platform selection, and where commands stop after a failure. The
full-validation suite runs real serial and parallel `make test_all` in a
disposable checkout with recording stubs. It checks that pre-commit and
integration tests pass before Docker starts, the shared base runs once, and both
variants build and verify. It also checks image references and failure
propagation. Follow the [testing philosophy](AGENTS.md#testing-philosophy) for
new checks. The Native CI source suite uses `tests/test_helper/native-workflow.jq`
to check workflow policy, integration routing and release gates. The release
smoke test uses private registry data and tag history. Hosted queues and live
publication require separate verification. The Runner.Server suite exercises the same Bash/jq
package checks as the base image, using offline x64 and arm64 fixtures. It also
uses the installed Go compiler to test the startup and shutdown probe with
disposable processes and loopback HTTP. The retry test checks the responses
sent by the fixture separately from the final error: a deadline can interrupt
the last request before a 503 reaches the probe. These checks run without
downloading modules or a toolchain.

Source BATS files are explicitly selected from `tests/test-*-support.bats`;
the source runner suite compares the default selection against that inventory
and checks failures, Make isolation, and blocked external commands in a
disposable checkout. The existing BATS support suite independently checks
that the focused wrapper can select the source runner suite and forwards
paths and exit statuses unchanged. The runner checks the BATS cache before
dispatching the verified executable with both helper paths set. Run
`make setup_tests` explicitly if the cache is missing or stale. Image-only checks live in
`tests/runtime/` and existing Make/verifier smoke commands. Source validation
denies unmocked Docker/curl/wget calls, including failures swallowed by a test.
Inside the built base with the checkout mounted at `/repo`, run
`bash /repo/tests/run-image-tests.sh` offline before setup. It verifies the
installed BATS tools and the selected runner without using the source cache.

### Standalone BATS setup and check

To use only the Dockerfile-pinned BATS executable and helper libraries on a
Linux host with Bash, Git, GNU tools and `flock`, run:

```sh
bash scripts/bats-tools.sh setup
bats_home="$(bash scripts/bats-tools.sh check)" &&
  DEVCONTAINER_BATS_LIB_PATH="$bats_home" \
  "$bats_home/bats/bin/bats" path/to/your-suite.bats
```

Both commands print the verified environment directory. For each tool, `setup`
prefers a valid cache entry, then a verified installation, then a tagged fetch.
`check` runs offline and never
installs or repairs; rerun `setup` to repair a damaged cache. A valid cache can
also run `setup` offline. The cache defaults to
`${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-bats`. Set
`DEVCONTAINER_BATS_CACHE` to an absolute directory outside the checkout to
override it; an empty override uses the default.

To diagnose the image itself, run `bash scripts/bats-tools.sh check-installed`.
It checks the pinned asdf core and both tagged helper trees under
`/usr/local/share` offline, ignores the cache and exits silently on success.
On failure it names the tool and expected pin. Repair or rebuild the image
to fix its installation; `setup` repairs only the source cache.

The standalone command needs no Python environment. Make, startup, and the
focused wrapper share this cache. To run the offline fixture regression after
normal setup:

```sh
bash tests/run-bats.sh tests/test-bats-support.bats
```

## Image builds and full validation

On GitHub, each native runner validates and runtime-tests its checkout Base
before it builds both OpenCode editions in parallel. For each child, CI
overrides the exact `FROM` key `ghcr.io/cwimmer/devcontainer:latest` with
`oci-layout://<base-layout>@<verified-platform-manifest-digest>`. It verifies
each child's runtime and binds the child's provenance, layers and diff IDs
to that Base. Manual dispatch defaults to a fresh build; clear `fresh` to
reuse architecture-specific caches.

The verification targets cover the base image, OpenCode v1, and OpenCode v2.
The `test`, `test_opencode`, and `test_opencode2` targets first build both
`linux/amd64` and `linux/arm64` into the builder cache without exporting an
image. A separate host-native build uses `--load` to put the image in the
local Docker image store for runtime checks. The `test_native*` targets run
only the host-native build and checks.

```sh
make test                    # base: multi-platform build, native runtime checks
make test_opencode           # v1: multi-platform build, native runtime checks
make test_opencode2          # v2: multi-platform build, native runtime checks
make test_native             # base: host-native build and runtime checks
make test_native_opencode    # v1: host-native build and runtime checks
make test_native_opencode2   # v2: host-native build and runtime checks
```

The v1 and v2 targets share the checkout Base build and checks as a prerequisite.
The Make targets resolve their parent from the published
`ghcr.io/cwimmer/devcontainer:latest` through the Buildx builder. Make uses
the three primary references as local build tags; it does not pull either
child. The v2 build uses `--pull` for its parent, and its runtime verifier
checks the pinned version on the inspected local image ID.

On a capable isolated Docker host, run `make test_all` and `make -j3 test_all`.
Each runs all configured file checks, then `make test_integration`, builds all
three editions for `linux/amd64` and `linux/arm64`, and runtime-tests the
host-native images. Record the host architecture; the other platform is only
built locally.

On the remote machine, `/update-devcontainer` delegates to:

```sh
bash scripts/update-devcontainer.sh
```

The driver refreshes pre-commit hook pins, updates image pins, stages the three
Dockerfiles and `.pre-commit-config.yaml`, inspects the entire checkout,
refreshes test setup, and runs `make test_all` **even when no pins changed**.
Allow at least 60 minutes. Failed, unavailable, skipped, or timed-out required
checks are not success. Full validation does not push or publish;
image-build/native-runtime results are separate evidence from GitHub Actions
or registry publication.

## Image repository rollout checklist

The [five migration references](README.md#image-variants) use independent
primary `latest` tags and retain both legacy OpenCode tags. Only a trusted
`cwimmer/devcontainer` push on `main` can write to GHCR. PRs and
all dispatches stay read-only. Each trusted architecture job stages by
digest after all three images pass native verification, even while source
checks are running. The job uploads and reads back the full runnable and
attestation graphs in each destination package: once for Base and twice for
each child. Successful staging yields one artifact with three verified
records per architecture and does not change consumer tags.

The `main-image-release` queue covers the entire trusted workflow.
Successful source, native and aggregate checks precede read-only readiness.
The publisher rechecks admission, six records and all destination graphs.
It verifies three exact tags, six series aliases, three primary `latest`
tags and two legacy aliases before creating the annotated Git tag last.
Each legacy index matches its primary byte for byte.

- [ ] Pass the [focused and source checks](#source-testing) and both full
  local validations above; record counts, skips and host limitations in
  [Testing](docs/wiki/testing.md#rm-023-local-verification--2026-12-30).
- [ ] Before publication, the owner checks the `cwimmer` package inventory:
  confirm ownership or availability of both new names, access to the existing
  Base package, Actions package creation policy and `packages: write` grants
  for the workflow token. Resolve collisions and missing grants before
  rollout. Leave unrelated packages under their current ownership.
- [ ] With a clean Docker configuration, pull `ghcr.io/cwimmer/devcontainer:latest`,
  `ghcr.io/cwimmer/devcontainer:opencode`, and `ghcr.io/cwimmer/devcontainer:opencode2`
  anonymously. Stop if any existing reference fails.
- [ ] Obtain explicit rollout authorization before pushing to `main`.
  Record the integrated SHA, hosted U24 run URL,
  required job outcomes and three primary index digests.
- [ ] Independently read back all five indexes and their full graphs on
  both platforms, including configs, layers, diff IDs, provenance subjects
  and Base materials. Compare with the verified run and confirm each
  legacy index matches its corresponding primary. Record the registry
  results separately from the Actions outcomes.
- [ ] Once the new packages exist, verify their actual GHCR repository
  linkage and Actions grants. Check each edition's source label
  `org.opencontainers.image.source=https://github.com/cwimmer/devcontainer`
  in the published configs. A label alone does not establish linkage. New
  packages may start private. The owner must confirm intended visibility
  and explicitly authorize any change.
- [ ] Test consumer access separately from publisher access. Pull all five
  references anonymously with clean Docker configurations on both
  architectures. Run Base runtime tests and the child version and Node.js
  checks on the pulled identities: Node.js present with v1 and absent with v2.
  Start a fresh disposable devcontainer from a new primary and verify its
  tools. Record consumer and publisher evidence separately; keep legacy
  examples available and announce the new names only after consumer checks
  pass.

GHCR updates across tags are not atomic. Follow the
[original-run recovery procedure](#release-activation-and-recovery).

## Tool-version maintenance

```sh
make upgrade                  # base tools plus stable OpenCode 1.x and 2.x
make upgrade-terraform        # Terraform only, directly through Updatecli
make upgrade-tflint           # tflint only, directly through Updatecli
make upgrade-opencode         # OpenCode v1 only, directly through Updatecli
make upgrade-opencode2        # OpenCode v2 only, directly through Updatecli
make upgrade-svu              # Semantic Version Utility only, directly through Updatecli
make upgrade-updatecli        # Updatecli pin only, directly through Updatecli
make upgrade-yq               # mikefarah/yq v4 only, directly through Updatecli
make upgrade-runner-server    # Runner.Server only, directly through Updatecli
make upgrade-asdf             # asdf only, directly through Updatecli
make upgrade-golang           # Go only, directly through Updatecli
make upgrade-kubectl          # kubectl only, directly through Updatecli
make upgrade-nodejs           # Node.js major only, directly through Updatecli
make upgrade-pre-commit       # pre-commit CLI only
make upgrade-reuse            # REUSE CLI only
```

`make upgrade` iterates the individual targets in the explicit
`UPGRADE_TARGETS` list in `Makefile`, sequentially even under `make -j`.
It stops with an error on the first failed target; later targets are not attempted,
and earlier successful pin edits remain without rollback. Each target uses its
existing Updatecli manifest and selection policy, including GitHub Latest stable
2.x for OpenCode v2.

Aggregate and individual upgrade targets edit pins only. They do not refresh
hooks, stage files, set up tests, run tests, or build images. Run the
[source gate](#source-testing) before committing, or use the
[remote driver](#image-builds-and-full-validation) for complete update-and-validation.

`make upgrade-pre-commit` and `make upgrade-reuse` update `PRE_COMMIT_VERSION`
and `REUSE_VERSION` respectively. Each reads the current release from PyPI,
requires a non-yanked `major.minor.patch` version and uses it directly for
pipx. Invalid releases fail without searching older versions. Preview either
change without writing files:

```sh
updatecli pipeline diff --config updatecli.d/pre-commit.yaml \
  --disable-changelog --disable-version-check
updatecli pipeline diff --config updatecli.d/reuse.yaml \
  --disable-changelog --disable-version-check
```

`make pre-commit` installs both stages, updates pins and runs file checks. After changing the
CLI pin, CI provisions that exact version. Startup checks the same pin, so
rebuild with the updated published base if the installed version differs.

`make upgrade-terraform` uses the installed Updatecli with
`updatecli.d/terraform.yaml`. It reads GitHub's latest Terraform release and
updates only `ARG TERRAFORM_VERSION` in `Dockerfile`, without staging, committing,
or pushing. Preview that update without changing files:

```sh
updatecli pipeline diff --config updatecli.d/terraform.yaml \
    --disable-changelog --disable-version-check
```

`make upgrade-opencode` uses `updatecli.d/opencode.yaml` to select the highest
canonical stable 1.x version of `opencode-ai` from npm, independent of the
`latest` tag. Deprecated releases remain eligible.
It updates only `ARG OPENCODE_VERSION` in `Dockerfile.OpenCode`, without staging,
committing, or pushing. Preview without changing files:

```sh
updatecli pipeline diff --config updatecli.d/opencode.yaml \
    --disable-changelog --disable-version-check
```

`make upgrade-opencode2` uses `updatecli.d/opencode2.yaml` to read GitHub's
public latest release for `anomalyco/opencode`, without requiring a GitHub token.
It accepts only canonical stable 2.x tags, strips an optional `v`, and updates only
`ARG OPENCODE_VERSION` in `Dockerfile.OpenCode2`, without staging, committing, or
pushing. A latest tag outside stable 2.x fails without changes; it does not search
older releases. Installation is unchanged: the v2 installer still downloads the
pinned binaries from npm. Preview without changing files:

```sh
updatecli pipeline diff --config updatecli.d/opencode2.yaml \
    --disable-changelog --disable-version-check
```

The individual `upgrade-tflint`, `upgrade-trivy`, `upgrade-terraform-docs`,
`upgrade-doctl`, `upgrade-gh`, `upgrade-bats`, `upgrade-helm`, `upgrade-kind`,
`upgrade-kubectx`, and `upgrade-svu` targets also invoke Updatecli directly. Each uses its matching
`updatecli.d/<tool>.yaml` manifest to read the existing upstream repository's
public GitHub REST latest release, strip a leading `v` if present, and edit only
that tool's ARG in `Dockerfile`. They require no GitHub token, impose no new
major-version filter, and do not search older releases. Public GitHub rate limits
apply; discovery failures fail the command. Preview one without changing files:

```sh
updatecli pipeline diff --config updatecli.d/tflint.yaml \
    --disable-changelog --disable-version-check
```

`make upgrade-asdf` uses `updatecli.d/asdf.yaml` to read GitHub Latest for
`asdf-vm/asdf` and write the complete tag to `ARG ASDF_VERSION` in `Dockerfile`.
It preserves a leading `v` and adds no semver or release-flag filter.

`make upgrade-updatecli` and `make upgrade-runner-server` use their matching
`updatecli.d/<tool>.yaml` manifests and the GitHub Latest repositories
`updatecli/updatecli` and `ChristopherHX/runner.server`. They
retain the stricter existing policy: both `draft` and `prerelease` must be false,
and `tag_name` must be canonical `vMAJOR.MINOR.PATCH`. They strip `v` and update
only `ARG UPDATECLI_VERSION` or `ARG RUNNER_SERVER_VERSION` in `Dockerfile`.
Unprefixed tags, leading-zero components, prerelease/build suffixes and invalid
metadata fail; any major is allowed, including zero. Upgrading the Updatecli pin
does not replace the locally running Updatecli executable. Preview it with:

```sh
updatecli pipeline diff --config updatecli.d/updatecli.yaml \
    --disable-changelog --disable-version-check
```

These three targets also use tokenless public REST, subject to GitHub rate limits,
without history searching or fallback.

`make upgrade-yq` uses `updatecli.d/yq.yaml` to read GitHub Latest for
`mikefarah/yq` without a token. The release must have `draft` and `prerelease`
set to false and a canonical `v4.MINOR.PATCH` tag. The manifest strips `v` and
updates only `ARG YQ_VERSION` in `Dockerfile`. A rejected release leaves the
pin unchanged; the updater does not search older releases.

The final three individual routes use these tokenless sources through their
matching `updatecli.d/<tool>.yaml` manifests:

| Target | Source policy | Pin |
| --- | --- | --- |
| `upgrade-golang` | First line of `https://go.dev/VERSION?m=text`, removing one initial `go`; ignore subsequent build-time metadata. | `GOLANG_VERSION` in `Dockerfile` |
| `upgrade-kubectl` | `https://dl.k8s.io/release/stable.txt`, following redirects and removing a terminal newline and one initial `v`. | `KUBECTL_VERSION` in `Dockerfile` |
| `upgrade-nodejs` | First entry's `version` at `https://nodejs.org/dist/index.json`; extract only its major digits. | `NODE_MAJOR` in `Dockerfile.OpenCode` |

Go and kubectl accept unprefixed values and impose no new semver or major filter.
Node.js follows the first index entry, not latest LTS or highest semver; it
preserves major digits textually, including leading zeroes, and adds no
stable-release filter. Malformed Node versions fail native extraction rather
than passing through as an invalid pin. Source/transport failures fail the command
without writes. Preview Node's major update without changing files:

```sh
updatecli pipeline diff --config updatecli.d/nodejs.yaml \
    --disable-changelog --disable-version-check
```

All individual upgrade targets invoke Updatecli directly. Aggregate
and individual targets do not stage, commit, push, create backups, or modify
existing `.backup` files. They only edit pins; success does not run validation.

Runtime image tests select the generated asdf defaults and compare svu,
Updatecli and yq with their Dockerfile pins. The yq test also runs a YAML query.
Before starting Runner.Server, the built-image suite verifies its upstream
dependency manifest against the checkout's pin and the image architecture,
checks the required runtime files, and confirms `PATH` resolves to the installed
apphost. The image then builds the Go probe offline and runs the checked apphost
on an ephemeral loopback port. The probe requires valid connection data within
the startup deadline and a normal zero exit after requesting shutdown. Either
check can fail image validation. The self-contained 3.14.0
release bundles .NET 8.0.23; its runtime updates depend on future upstream releases.

When adding a new asdf-managed tool to this repository, update these together:
`Dockerfile`, the `/usr/local/share/asdf-tool-versions` block in `Dockerfile`,
the matching `updatecli.d/<tool>.yaml` manifest, the individual `upgrade-<tool>`
Make target, `UPGRADE_TARGETS` in `Makefile`, `README.md`, the maintenance
instructions here, and related source and smoke tests.
