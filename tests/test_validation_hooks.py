"""Exercise our real local hook registration without touching the real index."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent


class HookIsolationTests(unittest.TestCase):
    def setUp(self):
        self.assertIsNotNone(shutil.which("pre-commit"), "install pre-commit==4.7.0")
        config = yaml.safe_load((ROOT / ".pre-commit-config.yaml").read_text())
        hooks = [
            hook
            for repo in config["repos"]
            if repo["repo"] == "local"
            for hook in repo["hooks"]
            if hook["id"] == "source-tests"
        ]
        self.assertEqual(len(hooks), 1, "source-tests local hook is required")
        self.hook = hooks[0]
        self.temp = tempfile.TemporaryDirectory(prefix="commit fixture ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repository"
        self.root.mkdir()
        self.env = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith("GIT_") and key not in ("SKIP", "PRE_COMMIT")
        }
        self.env["PRE_COMMIT_HOME"] = str(Path(self.temp.name) / "precommit-cache")
        self.env["GIT_CONFIG_GLOBAL"] = os.devnull
        self.env["GIT_CONFIG_NOSYSTEM"] = "1"
        self.run_command("git", "init", "-q")
        self.run_command("git", "config", "user.name", "Test")
        self.run_command("git", "config", "user.email", "test@example.invalid")
        (self.root / ".pre-commit-config.yaml").write_text(
            yaml.safe_dump(
                {
                    "repos": [{"repo": "local", "hooks": [self.hook]}],
                }
            )
        )
        (self.root / "Makefile").write_text(
            f'.PHONY: test_source\ntest_source:\n\t"{sys.executable}" check.py\n'
        )
        (self.root / "check.py").write_text(
            "import json,pathlib,sys\n"
            'p=pathlib.Path("config.json")\n'
            'assert p.exists(), "configuration missing"\n'
            'assert json.loads(p.read_text())["valid"], "configuration invalid"\n'
            'assert len(sys.argv)==1, "filenames passed to source suite"\n'
            'with open("calls.log","a") as log: log.write("source\\n")\n'
        )
        (self.root / ".gitignore").write_text("calls.log\n")
        (self.root / "config.json").write_text('{"valid":true}\n')
        self.run_command("git", "add", ".")
        self.run_command(
            "git", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "baseline"
        )
        self.run_command("pre-commit", "install")

    def run_command(self, *argv, check=True):
        result = subprocess.run(
            argv,
            check=False,
            cwd=self.root,
            env=self.env,
            capture_output=True,
            text=True,
        )
        if check:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def test_registration_runs_once_without_filename_arguments(self):
        self.assertEqual(self.hook["language"], "system")
        self.assertEqual(self.hook["entry"], "make test_source")
        self.assertIs(self.hook["always_run"], True)
        self.assertIs(self.hook["pass_filenames"], False)
        self.run_command("pre-commit", "run", "source-tests", "--all-files")
        self.assertEqual((self.root / "calls.log").read_text(), "source\n")

    def test_staged_broken_configuration_is_not_hidden_by_unstaged_repair(self):
        before = self.run_command("git", "rev-parse", "HEAD").stdout
        path = self.root / "config.json"
        broken = '{"valid":false}\n'
        repair = '{"valid":true,"unstaged":true}\n'
        path.write_text(broken)
        self.run_command("git", "add", "config.json")
        path.write_text(repair)
        result = self.run_command("git", "commit", "-m", "must fail", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("configuration invalid", result.stdout + result.stderr)
        self.assertEqual(path.read_text(), repair)
        self.assertEqual(self.run_command("git", "show", ":config.json").stdout, broken)
        self.assertEqual(self.run_command("git", "rev-parse", "HEAD").stdout, before)

    def test_valid_configuration_only_commit_runs_source_checks(self):
        (self.root / "config.json").write_text(
            json.dumps({"valid": True, "changed": True})
        )
        self.run_command("git", "add", "config.json")
        self.run_command("git", "commit", "-qm", "valid")
        self.assertEqual((self.root / "calls.log").read_text(), "source\n")

    def test_deletion_only_commit_is_not_silently_skipped(self):
        self.run_command("git", "rm", "config.json")
        result = self.run_command("git", "commit", "-m", "delete config", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("configuration missing", result.stdout + result.stderr)

    def test_missing_dependencies_fail_the_hook(self):
        (self.root / "Makefile").write_text(
            'test_source:\n\t@echo "run make setup_tests" >&2; exit 1\n'
        )
        self.run_command("git", "add", "Makefile")
        result = self.run_command("git", "commit", "-m", "unavailable", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("make setup_tests", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
