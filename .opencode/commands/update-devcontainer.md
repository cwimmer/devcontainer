---
description: Validate an authorized Ubuntu 24.04 emergency patch
name: update-devcontainer
model: github-copilot/gpt-6-luna
---
# Update the retained U24 images

Use only for an owner-authorized emergency patch on `v1`. Confirm the
branch and latest completed v1 tag using `CONTRIBUTING.md`. Stop if the
current major on main has not advanced or the checkout is stale.

Apply only the approved compatible fix. Skip weekly upgrades and the
aggregate update driver. Keep both child parents at
`ghcr.io/cwimmer/devcontainer:v1`. Make and CI override that reference
with the verified checkout Base for each architecture.

Run `make setup_tests` and `make test_all`. Record both build architectures,
native runtime results, skips and failures separately. Verify every commit
since the latest v1 tag declares `Release-Bump: patch`.

Do not push, publish or trigger workflows. Report hosted and registry
results only if independently observed. A v1 release updates only exact,
minor and major tags for the three packages.
