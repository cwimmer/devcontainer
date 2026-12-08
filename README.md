# devcontainer

A Docker container used as the base for development containers.
Includes common CLI tools managed by [asdf](https://asdf-vm.com/).

## Installed tools

| Tool | Manager |
| ---- | ------- |
| terraform | asdf |
| golang | asdf |
| bats | asdf |
| helm | asdf |
| kind | asdf |
| kubectl | asdf |
| kubectx | asdf |
| kubens | asdf (via kubectx) |
| terraform-docs | asdf |
| tflint | asdf |
| trivy | asdf |
| doctl | binary |
| gh | apt |
| file | apt |
| pre-commit | pipx |
| commitizen | pipx |

## Image variants

| Dockerfile | Image recipe | Availability |
| ---------- | ------------ | ------------ |
| `Dockerfile` | Base development tools | `ghcr.io/cwimmer/devcontainer:latest` |
| `Dockerfile.OpenCode` | Base tools, Node.js, and OpenCode v1 | `ghcr.io/cwimmer/devcontainer:opencode` |
| `Dockerfile.OpenCode2` | Base tools and standalone OpenCode v2, without Node.js | Configured publication destination: `ghcr.io/cwimmer/devcontainer:opencode2` |

## Using default tool versions

The image installs all asdf-managed tools and ships a
`.tool-versions`-compatible file at
`/usr/local/share/asdf-tool-versions` containing their default
versions. Those tools become active when asdf finds a
`.tool-versions` file in the current directory or home directory.

For ad hoc `docker run` checks, the supported path is to link
`/usr/local/share/asdf-tool-versions` to `~/.tool-versions` before
invoking the tool.

You can adopt these defaults in your project using either method:

### Option 1: Symlink

```sh
ln -s /usr/local/share/asdf-tool-versions .tool-versions
```

This makes your project use the container's default versions. The
symlink target updates automatically when the container is rebuilt.

**Note:** The symlink points into the container filesystem and will be
broken outside the devcontainer. Add `.tool-versions` to your
`.gitignore` to avoid committing it:

```sh
echo '.tool-versions' >> .gitignore
```

### Option 2: Global home symlink

Create a symlink in your home directory so asdf uses the container's
defaults globally:

> **Note:** This will overwrite any existing `~/.tool-versions`.

```sh
ln -sf /usr/local/share/asdf-tool-versions ~/.tool-versions
```

**Note:** The home directory is ephemeral in most devcontainers — this
symlink is lost when the container is rebuilt. To persist it, add the
`ln` command to your dotfiles or a `postCreateCommand` in
`devcontainer.json`.

This applies to all directories that don't have a project-level
`.tool-versions` file.

### Overriding individual tools

If you need a different version of one tool, create your own
`.tool-versions` file in your project instead of symlinking. You can
copy the defaults as a starting point:

```sh
cp /usr/local/share/asdf-tool-versions .tool-versions
```

Then edit the version for the tool you want to change.

## Development

### Building

The verification targets cover the base image, OpenCode v1, and OpenCode v2.
The `test*` targets build both `linux/amd64` and `linux/arm64`; the
`test_native*` targets build only the host's native platform. Each target runs
runtime checks on the locally loaded image for the relevant variant. A
multi-platform target also loads its native-platform image for those runtime
checks; it does not runtime-test the other architecture.

```sh
make test                    # base: multi-platform build, native runtime checks
make test_opencode           # v1: multi-platform build, native runtime checks
make test_opencode2          # v2: multi-platform build, native runtime checks
make test_native             # base: host-native build and runtime checks
make test_native_opencode    # v1: host-native build and runtime checks
make test_native_opencode2   # v2: host-native build and runtime checks
```

The v1 and v2 targets depend on the base target, which independently builds and
checks the base image from this checkout. That local base image is not passed to
the derived-image build: derived builds explicitly resolve their base from the
published `ghcr.io/cwimmer/devcontainer:latest` image. The v2 image is configured
for the `opencode2` destination above; this configuration alone is not evidence
of a completed registry publication.

### OpenCode v2 data transition

Before the first v2 reopen, copy the complete stopped v1 data volume to a new
volume with the standalone preparation script. This repository now mounts
`devcontainer-opencode2-data` at `/root/.local/share/opencode`; the original
`devcontainer-opencode-data` remains the v1 rollback source. Rebuild and reopen
with VS Code's **Dev Containers: Rebuild and Reopen in Container**, then verify
`opencode --version` reports the `2.0.29` pin and confirm sessions persist after
recreation. Rollback requires restoring both the v1 Dockerfile and original
volume mount. See the reusable [OpenCode v2 transition runbook](docs/opencode-v2-transition.md)
for host-side copy, continuity, downstream, and rollback instructions.

### Testing

Validation has two tiers:

- **Laptop/commit:** `make test_source` runs source contracts, Python regressions,
  and mocked updater/Docker orchestration. It never builds, pulls, or runs images.
- **Capable remote host:** `make test_all` runs every configured lint hook and the
  source suite, builds base/v1/v2 for `linux/amd64` and `linux/arm64`, and checks
  host-native images. It does not runtime-test the other architecture.

#### Host setup (no container required)

Install GNU Make, Bash 4+, Python 3.10+ with venv support, Git, jq, and GNU
sed/coreutils. On Ubuntu, the host packages include `make bash python3-venv git
jq sed coreutils`; use your normal package installation procedure. On macOS,
install newer Bash, GNU sed and coreutils (for example with Homebrew) and put
their `bin`/`gnubin` directories ahead of the system tools on `PATH`. macOS's
default Bash 3 and BSD `sed -i` do not support the existing updater suite.

Install `pre-commit==4.7.0` in an isolated environment (for example
`pipx install pre-commit==4.7.0`), then:

```sh
make setup_tests
pre-commit install
make test_source
```

Setup downloads pinned BATS/helper libraries and the Python dependencies from
`tests/requirements.txt` into an isolated content-addressed host cache. Re-run
`make setup_tests` after a dependency-pin change or an incomplete setup. Warm
source runs use the cache without installing dependencies or contacting version
APIs. Missing/stale dependencies fail with setup guidance, not skipped tests.
The default cache is `${XDG_CACHE_HOME:-$HOME/.cache}/devcontainer-tests`;
`DEVCONTAINER_TEST_CACHE` overrides its parent directory.

Normal commits run the entire source suite once, even for configuration-only or
deletion-only changes, plus the existing linters. Pre-commit checks staged
changes using its normal unstaged-change isolation. Hooks are locally
bypassable; CI reruns the source gate before any image build.

Run the focused source BATS suite or all commit checks manually:

```sh
bash tests/run-bats.sh tests/test-opencode-support.bats
pre-commit run --all-files
```

`run-bats.sh` accepts explicit source-suite filenames (not runtime files or
arbitrary BATS options). `make pre-commit` is a separate setup/refresh command
that installs and **autoupdates** hooks; do not use it as a check-only command.

BATS remains the integration runner: keep command orchestration, simple
assertions, and readable scenario intent in BATS. Literal heredocs are suitable
for short fixture data, while substantial Python-backed assertions belong in
named Python helpers, organized by purpose rather than line count. Command-log
checks live in `tests/test_helper/image_assertions.py`, semantic workflow checks
in `tests/test_helper/workflow_assertions.py`, and their Python regressions in
`tests/test_opencode_helpers.py`.

Source BATS files are explicitly selected from `tests/test-*-support.bats`;
Python regression discovery covers `tests/test_*.py`. Image-only checks live in
`tests/runtime/` and existing Make/verifier smoke commands. Source validation
denies unmocked Docker/curl/wget calls, including failures swallowed by a test.
Direct provisioned BATS usage needs the cache's tools and Python on `PATH` and
`DEVCONTAINER_BATS_LIB_PATH` set to the cache environment directory.

On the remote machine, `/update-devcontainer` delegates to:

```sh
bash scripts/update-devcontainer.sh
```

The driver updates pins, inspects the entire checkout, refreshes test setup,
and runs `make test_all` **even when no pins changed**. Allow at least 60
minutes. Failed, unavailable, skipped, or timed-out required checks are not
success. Full validation does not push or publish; image-build/native-runtime
results are separate evidence from GitHub Actions or registry publication.

### Upgrading tool versions

```sh
make upgrade                  # base tools plus stable OpenCode 1.x and 2.x
make upgrade-opencode         # OpenCode v1 only
make upgrade-opencode2        # OpenCode v2 only
bash scripts/update-versions.sh --all --check-only
bash scripts/update-versions.sh --tool opencode2 --version 2.0.29
```

`make upgrade` and individual upgrade targets edit pins only; success does not
mean tests passed. Run the source gate before committing, or use the remote
command above for complete update-and-validation.

For OpenCode, discovery selects the highest canonical stable 1.x version for
`opencode` and 2.x version for `opencode2`. Explicit OpenCode versions must
also be canonical stable versions, and the two updates are independent. Other
tools retain their existing source behavior. Node.js continues to target only
`Dockerfile.OpenCode` (v1).

Use `make test_native_opencode2` to build and verify v2 on the host-native
platform, or `make test_opencode2` to build both supported platforms and verify
the native image. The v2 runtime check compares the reported OpenCode version
with the pin in `Dockerfile.OpenCode2`. These checks establish local build and
runtime results only; report workflow/CI execution and registry publication as
separate evidence.

When adding a new asdf-managed tool to this repository, update these
together: `Dockerfile`, the `/usr/local/share/asdf-tool-versions`
block in `Dockerfile`, `scripts/update-versions.sh`, `Makefile`,
`README.md`, and any related smoke tests.
