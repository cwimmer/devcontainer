# Terraform Make target: direct Updatecli

Approved by the owner on 2026-12-18, with `--disable-udash-report` removed.
This is the first step of a staged migration, not a redesign of all maintenance.

## Intent and boundaries

Keep the existing `make upgrade-terraform` interface and replace its Bash
updater invocation with direct Updatecli configuration. No Python, wrapper,
report parser, independent tool environment, or provisioning framework is added.
Use the installed Updatecli; the inspected installation reports `0.126.0`.

`make upgrade`, every other upgrade target, and `scripts/update-versions.sh`
remain unchanged during this first step. Existing Python test infrastructure is
not replaced; its obsolete Terraform-only assertion may be removed in favor of
BATS coverage. No Python implementation or new Python test logic is added.

## Approaches

- **Selected: one target first.** Prove Terraform's behavior before expanding.
  Small review surface; aggregate maintenance temporarily retains the old path.
- **Not selected: all targets at once.** More difficult to isolate failures and
  assess whether native plugins preserve each application's selection policy.
- **Rejected: custom orchestration.** Moving Bash logic into Python or another
  wrapper defeats the purpose of using Updatecli.

## Approved production change

Retain the `.PHONY` declaration and existing informational echo. Replace only
the updater command in `Makefile` with:

```make
	updatecli pipeline apply --config updatecli.d/terraform.yaml \
		--commit=false --push=false \
		--disable-changelog --disable-version-check
```

Add `updatecli.d/terraform.yaml`:

```yaml
name: Upgrade Terraform

sources:
  version:
    kind: json
    spec:
      file: https://api.github.com/repos/hashicorp/terraform/releases/latest
      key: tag_name
      engine: dasel/v3
    transformers:
      - trimprefix: v

targets:
  terraform:
    kind: file
    sourceid: version
    spec:
      file: Dockerfile
      matchpattern: '(?m)^ARG TERRAFORM_VERSION=.*$'
      replacepattern: 'ARG TERRAFORM_VERSION={{ source "version" }}'
```

No SCM or action is configured. Keep GitHub Latest selection, remove the tag's
leading `v`, and change only `Dockerfile:ARG TERRAFORM_VERSION`.
Do not add `--experimental` or `--disable-udash-report`.

## Acceptance and stop condition

Use BATS and the real installed Updatecli in disposable checkout fixtures.
Redirect only the source URL to local JSON fixture files; no live discovery or
Python HTTP server is needed. Exercise preview, apply, unchanged repeat, unrelated
dirty content, similarly named ARGs, missing targets, malformed/missing source
data, and a loopback connection failure. Record native exit status and verify
file bytes, not just console output. Never update the owner's real pins as a test.

Source or target failures must not be presented as successful upgrades. If native
Updatecli fails that requirement, stop and show the owner the reproduction.
Do not add an unapproved workaround, change version, or claim acceptance passed.
Any broader solution needs a new decision from the owner.

## Wiki context used

Read `docs/wiki/README.md`, `repo-map.md`, `architecture.md`, `operations.md`,
and `open-questions.md`. They identify existing interfaces and source paths;
loading them does not authorize a general wiki audit or rewrite.

## Source-grounding notes

- Confirmed: `Makefile:upgrade-terraform` calls the existing Bash updater.
- Confirmed: `scripts/update-versions.sh:get_latest_terraform_version` reads
  GitHub Latest's `tag_name` and strips `v`.
- Confirmed: existing Make contracts in `tests/test_validation_contracts.py`
  incorrectly require every upgrade target to call the Bash script after this
  migration; transfer only Terraform's case to BATS, retaining all others.
- Confirmed: installed CLI supports the approved command and flags; native JSON
  and file plugin documentation describe the proposed configuration.
- Unverified: this exact configuration's behavior and failure exit statuses.
  Prior rejected work exposed false-success cases; do not assume they are solved.
