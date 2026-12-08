#!/usr/bin/env python3
"""Behavioral contracts for source-only and full validation."""

import copy
import json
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
            lambda c, l: c.update(features={}),
            lambda c, l: c.update(features={feature.replace(":4", ":2"): {}}),
            lambda c, l: c["features"][feature].update(moby=False),
            lambda c, l: l["features"][feature].update(version="4.0.0"),
            lambda c, l: l["features"][feature].update(integrity="sha256:wrong"),
            lambda c, l: l["features"][feature].update(resolved="wrong"),
            lambda c, l: c["customizations"]["vscode"]["extensions"].remove(
                "Gruntfuggly.todo-tree"
            ),
            lambda c, l: c["build"].update(dockerfile="../Dockerfile.OpenCode"),
            lambda c, l: c.update(
                mounts=[
                    "source=devcontainer-opencode-data,target=/root/.local/share/opencode,type=volume"
                ]
            ),
            lambda c, l: c.update(
                mounts=["source=config,target=/root/.config/opencode,type=volume"]
            ),
            lambda c, l: c.update(postCreateCommand="migrate"),
        ]
        for number, mutate in enumerate(mutations):
            with self.subTest(mutation=number):
                config, lock = copy.deepcopy(self.config), copy.deepcopy(self.lock)
                mutate(config, lock)
                with self.assertRaises((AssertionError, ValueError)):
                    self.check(config, lock)


if __name__ == "__main__":
    unittest.main()
