#!/usr/bin/env python3
"""Behavioral contracts for source-only and full validation."""

import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent / "test_helper"))
from data_copy_assertions import check_devcontainer

ROOT = Path(__file__).resolve().parent.parent


class DevcontainerContractTests(unittest.TestCase):
    def setUp(self):
        self.config = json.loads((ROOT / ".devcontainer/devcontainer.json").read_text())
        self.lock = json.loads(
            (ROOT / ".devcontainer/devcontainer-lock.json").read_text()
        )

    def check(self, config, lock):
        with tempfile.TemporaryDirectory(prefix="configuration fixture ") as directory:
            root = Path(directory)
            (root / ".devcontainer").mkdir()
            (root / ".devcontainer/devcontainer.json").write_text(json.dumps(config))
            (root / ".devcontainer/devcontainer-lock.json").write_text(json.dumps(lock))
            check_devcontainer(root)

    def test_current_v4_configuration_passes(self):
        self.check(self.config, self.lock)

    def test_inconsistent_configuration_is_rejected(self):
        feature = "ghcr.io/devcontainers/features/docker-in-docker:4"
        mutations = [
            lambda c, lock: c.update(features={}),
            lambda c, lock: c.update(features={feature.replace(":4", ":2"): {}}),
            lambda c, lock: c["features"][feature].update(moby=False),
            lambda c, lock: lock["features"][feature].update(version="4.0.0"),
            lambda c, lock: lock["features"][feature].update(integrity="sha256:wrong"),
            lambda c, lock: lock["features"][feature].update(resolved="wrong"),
            lambda c, lock: c["customizations"]["vscode"]["extensions"].remove(
                "Gruntfuggly.todo-tree"
            ),
            lambda c, lock: c["build"].update(dockerfile="../Dockerfile.OpenCode"),
            lambda c, lock: c.update(
                mounts=[
                    "source=devcontainer-opencode-data,target=/root/.local/share/opencode,type=volume"
                ]
            ),
            lambda c, lock: c.update(
                mounts=["source=config,target=/root/.config/opencode,type=volume"]
            ),
            lambda c, lock: c.update(postCreateCommand="migrate"),
        ]
        for number, mutate in enumerate(mutations):
            with self.subTest(mutation=number):
                config, lock = copy.deepcopy(self.config), copy.deepcopy(self.lock)
                mutate(config, lock)
                with self.assertRaises((AssertionError, ValueError)):
                    self.check(config, lock)


class SourceRunnerTests(unittest.TestCase):
    def run_fixture(self, arguments=(), failure="", escape=""):
        self.assertTrue((ROOT / "tests/run-source-tests.sh").exists())
        with tempfile.TemporaryDirectory(prefix="source runner ") as directory:
            root = Path(directory)
            tests = root / "tests"
            (tests / "test_helper").mkdir(parents=True)
            for name in ("run-source-tests.sh", "run-bats.sh"):
                shutil.copy(ROOT / "tests" / name, tests)
            shutil.copy(
                ROOT / "tests/test_helper/deny-external.sh", tests / "test_helper"
            )
            environment = root / "cached environment"
            (environment / "venv/bin").mkdir(parents=True)
            (environment / "bats/bin").mkdir(parents=True)
            (tests / "test_helper/test_environment.py").write_text(
                f"print({str(environment)!r})\n"
            )
            python = environment / "venv/bin/python"
            python.write_text(
                '#!/bin/sh\nstage="$3"\n'
                '[ "$2" = unittest ] && stage=unittest\n'
                'echo "$stage" >> "$EVENT_LOG"\n'
                '[ "$FAIL_STAGE" != "$stage" ] || exit 42\n'
            )
            python.chmod(0o755)
            bats = environment / "bats/bin/bats"
            bats.write_text(
                '#!/bin/sh\necho bats >> "$EVENT_LOG"\nprintf "%s\\n" "$@"\n'
                'if [ -n "$ESCAPE_COMMAND" ]; then "$ESCAPE_COMMAND" ignored || :; fi\n'
                '[ "$FAIL_STAGE" != bats ] || exit 42\n'
            )
            bats.chmod(0o755)
            result = subprocess.run(
                ["bash", str(tests / "run-source-tests.sh"), *arguments],
                cwd=directory,
                capture_output=True,
                text=True,
                env={
                    **os.environ,
                    "EVENT_LOG": str(root / "events"),
                    "FAIL_STAGE": failure,
                    "ESCAPE_COMMAND": escape,
                },
            )
            events = (
                (root / "events").read_text().splitlines()
                if (root / "events").exists()
                else []
            )
            return result, events

    def test_source_pipeline_runs_lint_units_and_explicit_source_suites(self):
        result, events = self.run_fixture()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(events, ["check", "format", "unittest", "bats"])
        for name in ("bats", "gh", "opencode", "file"):
            self.assertIn(f"test-{name}-support.bats", result.stdout)
        self.assertNotIn("runtime/", result.stdout)

    def test_each_stage_failure_propagates_and_stops_later_stages(self):
        stages = ["check", "format", "unittest", "bats"]
        for stage in stages:
            with self.subTest(stage=stage):
                result, events = self.run_fixture(failure=stage)
                self.assertEqual(result.returncode, 42, result.stderr)
                self.assertEqual(events, stages[: stages.index(stage) + 1])

    def test_unmocked_external_commands_fail_even_when_swallowed(self):
        for command in ("docker", "curl", "wget"):
            with self.subTest(command=command):
                result, _ = self.run_fixture(escape=command)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("unmocked external command", result.stderr)

    def test_focused_mode_rejects_empty_unknown_and_runtime_suites(self):
        for args in (
            ("--bats",),
            ("--bats", "unknown.bats"),
            ("--bats", "tests/runtime/test-base-runtime.bats"),
            ("--bogus",),
        ):
            with self.subTest(arguments=args):
                result, events = self.run_fixture(args)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(events, [])


if __name__ == "__main__":
    unittest.main()
