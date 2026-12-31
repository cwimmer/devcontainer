# devcontainer

A Docker container used as the base for development containers.
Includes common CLI tools managed by [asdf](https://asdf-vm.com/).

[Contributing](CONTRIBUTING.md)

## Use in your project

Create `.devcontainer/devcontainer.json` in your project:

```json
{
  "image": "ghcr.io/cwimmer/devcontainer:latest"
}
```

Open your project in Dev Containers. For another edition, set `image` to
its existing pull reference below.

## Image variants

| Dockerfile | Image recipe | Existing pull reference | Primary migration target |
| ---------- | ------------ | ----------------------- | ------------------------ |
| `Dockerfile` | Base development tools | `ghcr.io/cwimmer/devcontainer:latest` | `ghcr.io/cwimmer/devcontainer:latest` |
| `Dockerfile.OpenCode` | Base tools, Node.js, and OpenCode v1 | `ghcr.io/cwimmer/devcontainer:opencode` | `ghcr.io/cwimmer/devcontainer-opencode1:latest` |
| `Dockerfile.OpenCode2` | Base tools and standalone OpenCode v2, without Node.js | `ghcr.io/cwimmer/devcontainer:opencode2` | `ghcr.io/cwimmer/devcontainer-opencode2:latest` |

All five migration references target Ubuntu 24.04 on Linux AMD64 and ARM64.
The two new OpenCode names are migration targets; keep using the existing
references until consumer access to the new packages has been verified.
Both legacy OpenCode references remain supported during the migration.
See the [rollout checklist](CONTRIBUTING.md#image-repository-rollout-checklist).

### Selecting a release

These examples assume a verified `v1.5.2` release after activation. Replace
the example version with one from a completed release. Each primary package
uses the same version. `v1.5.2` stays fixed, `v1.5` follows patches, `v1`
follows the major series and `latest` follows the newest release.

```sh
docker pull ghcr.io/cwimmer/devcontainer:v1.5.2
docker pull ghcr.io/cwimmer/devcontainer-opencode1:v1.5
docker pull ghcr.io/cwimmer/devcontainer-opencode2:v1
docker pull ghcr.io/cwimmer/devcontainer:latest
docker pull ghcr.io/cwimmer/devcontainer:opencode
docker pull ghcr.io/cwimmer/devcontainer:opencode2
```

For reproducible builds or rollback, take the three **index** digests
(`sha256:…`) from the same verified release. Use the older release's
values to roll back. Set `image` in `devcontainer.json` to the corresponding
expanded reference and rebuild the workspace.

```sh
docker pull "ghcr.io/cwimmer/devcontainer@${BASE_DIGEST}"
docker pull "ghcr.io/cwimmer/devcontainer-opencode1@${V1_DIGEST}"
docker pull "ghcr.io/cwimmer/devcontainer-opencode2@${V2_DIGEST}"
```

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
| [svu (Semantic Version Utility)](https://github.com/caarlos0/svu) | asdf |
| terraform-docs | asdf |
| tflint | asdf |
| trivy | asdf |
| updatecli | asdf |
| [yq (mikefarah, v4)](https://github.com/mikefarah/yq) | asdf |
| Runner.Server | upstream release |
| doctl | binary |
| gh | apt |
| file | apt |
| pre-commit | pipx |
| commitizen | pipx |

Runner.Server is installed but is not started automatically.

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
`ln` command to your dotfiles.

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
