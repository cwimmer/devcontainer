"""Regression tests for the standalone test helpers."""

from __future__ import annotations

import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent


class RunnerTests(unittest.TestCase):
    def test_wrapper_delegates_spaced_arguments_and_preserves_status(self):
        import shutil

        for status in (0, 34):
            with tempfile.TemporaryDirectory(prefix="runner fixture ") as temporary:
                root = Path(temporary) / "tests"
                root.mkdir()
                shutil.copy(ROOT / "run-bats.sh", root)
                (root / "run-source-tests.sh").write_text(
                    '#!/bin/sh\nprintf "%s\\n" "$@"\nexit ' + str(status) + "\n"
                )
                result = subprocess.run(
                    [
                        "bash",
                        str(root / "run-bats.sh"),
                        "test suite.bats",
                        "--filter",
                        "case name",
                    ],
                    cwd="/",
                    check=False,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertEqual(
                    result.stdout.splitlines(),
                    ["--bats", "test suite.bats", "--filter", "case name"],
                )
