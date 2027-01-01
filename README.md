# devcontainer

Three development container images for Linux AMD64 and ARM64.
Choose `:v1` for Ubuntu 24.04 or, once `v2.0.0` is published, `:v2` for
Ubuntu 26.04. All three `:latest` tags follow `main` across this transition.
All three include [common CLI tools](#installed-tools) managed by [asdf](https://asdf-vm.com/).

[Contributing](CONTRIBUTING.md)

## Use in your project

Choose one of the following configurations and save it as
`.devcontainer/devcontainer.json` in your project. If you already have
that file, update its `image` field. Then reopen the project in Dev Containers.

**Base** — development tools without OpenCode:

```json
{
  "image": "ghcr.io/cwimmer/devcontainer:v1"
}
```

**OpenCode v1** — Base plus Node.js and OpenCode v1:

```json
{
  "image": "ghcr.io/cwimmer/devcontainer-opencode1:v1"
}
```

**OpenCode v2** — Base plus standalone OpenCode v2, without Node.js:

```json
{
  "image": "ghcr.io/cwimmer/devcontainer-opencode2:v1"
}
```

The repository name selects the OpenCode edition. The `:v1` tag selects
the **container release series**, so it applies to both OpenCode editions.

## Image variants

To pull an image directly with Docker, choose the command for your edition:

```sh
docker pull ghcr.io/cwimmer/devcontainer:v1
docker pull ghcr.io/cwimmer/devcontainer-opencode1:v1
docker pull ghcr.io/cwimmer/devcontainer-opencode2:v1
```

### Selecting a release

All three images share the same release numbers. Replace `:v1` in any
example above to choose which updates you receive on your next pull.

| Tag | What you get |
| --- | --- |
| `:v1.0.2` | Exactly release `v1.0.2`. Use this to keep a team on the same version. |
| `:v1.0` | The newest patch in the `1.0` series. |
| `:v1` | Ubuntu 24.04, including any emergency patches. |
| `:v2` | Ubuntu 26.04, starting with `v2.0.0`. |
| `:latest` | The newest release from `main`, including new major versions that may introduce breaking changes. |

If an emergency patch such as `v1.8.4` ships after main moves to v2,
pull and rebuild `:v1` or `:v1.8` to receive it. Exact versions, digests
and older minor pins such as `:v1.7` require an explicit update. Backports
are discretionary.

To roll back, set `image` to a previous exact release, such as
`ghcr.io/cwimmer/devcontainer-opencode2:v1.1.0`, and rebuild the container.
Versioned images start at `v1.0.1`. Browse the [release tags](https://github.com/cwimmer/devcontainer/tags)
for available versions.

### Pinning an image by digest

Each edition has its own multi-platform index digest. To pin the exact
image content, copy the full `ghcr.io/…@sha256:…` reference for your edition
from the annotated Git tag. For example, `git show v1.0.2` in a clone of
this repository lists all three references. The Base image for that release is:

```json
{
  "image": "ghcr.io/cwimmer/devcontainer@sha256:4da064bb64fb015f537a38ef158a6353a995de265bdd3a1bb64f40d332c451c8"
}
```

### Legacy OpenCode aliases

At the Ubuntu 26.04 transition both aliases freeze at their final Ubuntu
24.04 digests. They receive no further updates, including emergency patches.
Use these replacements for U24 updates or change `:v1` to `:v2` for U26.

| Legacy reference | Ubuntu 24.04 replacement |
| --- | --- |
| `ghcr.io/cwimmer/devcontainer:opencode` | `ghcr.io/cwimmer/devcontainer-opencode1:v1` |
| `ghcr.io/cwimmer/devcontainer:opencode2` | `ghcr.io/cwimmer/devcontainer-opencode2:v1` |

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
