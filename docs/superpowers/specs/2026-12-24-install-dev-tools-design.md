# Development tool installation

Keep automatic setup and make the same operation available from the checkout
with `make install-dev-tools`. Set `postStartCommand` to
`["make", "install-dev-tools"]`, retain `waitFor: postStartCommand`, and
delete `.devcontainer/post-start.sh`.

## Approaches

The owner chose automatic startup so each start still prepares the checkout.
Manual-only setup would shorten startup but require contributors to remember
to install dependencies and hooks.

## Behavior

Keep the target phony. Clear inherited Git overrides, check image prerequisites
and checkout ownership, run `make setup_tests`, prepare the workflow parser,
then install pre-commit hooks. Stop at the first failure and report the stage
and its exit status. GNU Make itself returns 2 on recipe failure.

## Wiki context used

[Architecture](../../wiki/architecture.md) and [operations](../../wiki/operations.md)
describe startup and recovery. The [repo map](../../wiki/repo-map.md) identifies
the startup tests.

## Source-grounding notes

- Confirmed: `.devcontainer/devcontainer.json` waits for the script.
  `tests/test-container-startup-support.bats` checks isolation and failure
  handling. `Makefile` already provides `setup_tests`.
- Inferred: running Make from the workspace root matches normal container startup.
- Still uncertain: a real client restart requires a devcontainer environment.
