"""Post-start behavior in disposable workspaces."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class StartupTests(unittest.TestCase):
    def run_startup(self, failure=""):
        with tempfile.TemporaryDirectory(prefix="startup fixture ") as temporary:
            root = Path(temporary) / "space in repo"
            (root / ".devcontainer").mkdir(parents=True)
            (root / "bin").mkdir()
            git_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
            git_env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
            subprocess.run(["git", "init", "-q", str(root)], check=True, env=git_env)
            shutil.copy(ROOT / ".devcontainer/post-start.sh", root / ".devcontainer")
            log = root / "calls"
            for command in ("python3", "make", "pre-commit"):
                executable = root / "bin" / command
                executable.write_text(
                    "#!/bin/bash\n"
                    'printf "%s|%s|%s\\n" "${0##*/}" "$*" "$PWD" >> "$CALL_LOG"\n'
                    '[[ "${0##*/}" != "$FAIL_COMMAND" ]] || exit 42\n'
                )
                executable.chmod(0o755)
            result = subprocess.run(
                ["bash", str(root / ".devcontainer/post-start.sh")],
                check=False,
                cwd="/",
                env={
                    **os.environ,
                    "PATH": str(root / "bin") + os.pathsep + os.environ["PATH"],
                    "CALL_LOG": str(log),
                    "FAIL_COMMAND": failure,
                },
                capture_output=True,
                text=True,
            )
            calls = log.read_text().splitlines() if log.exists() else []
            return result, calls, root

    def test_startup_runs_setup_and_installs_hooks_from_workspace(self):
        result, calls, root = self.run_startup()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            calls,
            [
                f"python3|tests/test_helper/test_environment.py prerequisites|{root}",
                f"make|setup_tests|{root}",
                f"pre-commit|install --install-hooks|{root}",
            ],
        )
        self.assertIn("complete", result.stdout.lower())

    def test_each_failure_stops_later_setup(self):
        for command, expected in (("python3", 1), ("make", 2), ("pre-commit", 3)):
            with self.subTest(command=command):
                result, calls, _ = self.run_startup(command)
                self.assertEqual(result.returncode, 42)
                self.assertEqual(len(calls), expected)
                self.assertIn("failed", result.stderr.lower())
                self.assertNotIn("complete", result.stdout.lower())


class StartupHookTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="startup hook ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repo"
        self.root.mkdir()
        (self.root / ".devcontainer").mkdir()
        shutil.copy(ROOT / ".devcontainer/post-start.sh", self.root / ".devcontainer")
        (self.root / "tests/test_helper").mkdir(parents=True)
        (self.root / "tests/test_helper/test_environment.py").write_text("pass\n")
        (self.root / "Makefile").write_text("setup_tests:\n\t@true\n")
        (self.root / ".pre-commit-config.yaml").write_text(
            "repos:\n- repo: local\n  hooks:\n  - id: fixture\n"
            "    name: fixture\n    entry: 'true'\n    language: system\n"
            "    always_run: true\n    pass_filenames: false\n"
        )
        self.env = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith("GIT_") and key not in ("SKIP", "PRE_COMMIT")
        }
        self.env["PRE_COMMIT_HOME"] = str(Path(self.temp.name) / "cache")
        self.env["GIT_CONFIG_GLOBAL"] = os.devnull
        self.env["GIT_CONFIG_NOSYSTEM"] = "1"
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.invalid")

    def git(self, *args):
        return subprocess.run(
            ["git", *args],
            cwd=self.root,
            env=self.env,
            check=True,
            capture_output=True,
            text=True,
        )

    def startup(self):
        return subprocess.run(
            ["bash", ".devcontainer/post-start.sh"],
            check=False,
            cwd=self.root,
            env=self.env,
            capture_output=True,
            text=True,
        )

    def test_installs_repeatedly_without_discarding_existing_hook(self):
        hook = self.root / ".git/hooks/pre-commit"
        hook.write_text("#!/bin/sh\nexit 0\n")
        hook.chmod(0o755)
        first = self.startup()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertTrue((self.root / ".git/hooks/pre-commit.legacy").is_file())
        second = self.startup()
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertTrue(os.access(hook, os.X_OK))
        self.assertIn("pre-commit", hook.read_text())
        self.git("add", ".pre-commit-config.yaml")
        committed = self.git("commit", "-m", "fixture")
        self.assertIn("fixture", committed.stdout)

    def test_conflicting_hooks_path_remains_unchanged_and_fails(self):
        self.git("config", "core.hooksPath", "custom-hooks")
        result = self.startup()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(
            self.git("config", "core.hooksPath").stdout.strip(), "custom-hooks"
        )
        self.assertNotIn("complete", result.stdout.lower())

    def test_hook_install_ignores_inherited_git_repository(self):
        victim = Path(self.temp.name) / "other"
        victim.mkdir()
        subprocess.run(["git", "init", "-q", str(victim)], check=True, env=self.env)
        other_hook = victim / ".git/hooks/pre-commit"
        other_hook.write_text("#!/bin/sh\nexit 0\n")
        other_hook.chmod(0o755)
        self.env["GIT_DIR"] = str(victim / ".git")
        self.env["GIT_WORK_TREE"] = str(victim)
        result = self.startup()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(other_hook.read_text(), "#!/bin/sh\nexit 0\n")
        self.assertFalse((victim / ".git/hooks/pre-commit.legacy").exists())
        self.assertTrue((self.root / ".git/hooks/pre-commit").is_file())

    def test_missing_checkout_git_does_not_install_parent_hook(self):
        child = self.root / "nested-checkout"
        (child / ".devcontainer").mkdir(parents=True)
        (child / "tests/test_helper").mkdir(parents=True)
        shutil.copy(ROOT / ".devcontainer/post-start.sh", child / ".devcontainer")
        (child / "tests/test_helper/test_environment.py").write_text("pass\n")
        (child / "Makefile").write_text("setup_tests:\n\t@true\n")
        shutil.copy(self.root / ".pre-commit-config.yaml", child)
        result = subprocess.run(
            ["bash", ".devcontainer/post-start.sh"],
            check=False,
            cwd=child,
            env=self.env,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / ".git/hooks/pre-commit").exists())


class ImageSetupContractTests(unittest.TestCase):
    def test_image_declares_pinned_prerequisites_and_shared_setup(self):
        dockerfile = (ROOT / "Dockerfile").read_text()
        for package in (
            "make",
            "bash",
            "python3",
            "python3-venv",
            "git",
            "jq",
            "sed",
            "coreutils",
        ):
            self.assertRegex(dockerfile, rf"(?m)^\s+{package}\s*\\$")
        self.assertIn("pipx install pre-commit==4.7.0", dockerfile)
        self.assertIn("COPY tests/requirements.txt", dockerfile)
        self.assertIn("COPY tests/test_helper/test_environment.py", dockerfile)
        self.assertIn("test_environment.py setup", dockerfile)
        self.assertNotIn("pre-commit install --install-hooks", dockerfile)


if __name__ == "__main__":
    unittest.main()
