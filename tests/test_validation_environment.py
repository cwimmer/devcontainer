"""Portable dependency setup must fail closed and never install during checks."""

import fcntl
import json
import os
import select
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parent / "test_helper"))

ROOT = Path(__file__).resolve().parent.parent


class EnvironmentTests(unittest.TestCase):
    @staticmethod
    def make_version_runner(outputs: dict[str, str]):
        def run(argv, **kwargs):
            return subprocess.CompletedProcess(argv, 0, stdout=outputs[argv[0]])

        return run

    @staticmethod
    def make_command_lookup(command: str):
        return lambda name: None if name == command else "/fixture"

    def setUp(self):
        import test_environment

        self.module = test_environment
        self.temp = tempfile.TemporaryDirectory(prefix="test environment ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repo"
        self.root.mkdir()
        (self.root / "tests").mkdir()
        # Fixed independent fixtures: upgrading the checkout must not invalidate
        # the mocked installed-version responses used by these setup tests.
        (self.root / "Dockerfile").write_text(
            "ARG BATS_VERSION=1.14.0\n"
            "ARG BATS_SUPPORT_VERSION=0.3.0\n"
            "ARG BATS_ASSERT_VERSION=2.1.0\n"
        )
        (self.root / "tests/requirements.txt").write_text(
            "PyYAML==6.0.3\nruff==0.14.0\n"
        )
        self.cache = Path(self.temp.name) / "cache"

    def test_python_floor_accepts_310_and_rejects_39(self):
        self.assertIsNone(self.module.require_supported_python((3, 10, 0)))
        with self.assertRaisesRegex(ValueError, "Python 3.10"):
            self.module.require_supported_python((3, 9, 0))

    def test_old_python_rejected_before_setup_side_effects(self):
        with (
            patch.object(self.module.sys, "version_info", (3, 9, 0)),
            patch.object(self.module.subprocess, "run") as run,
        ):
            for action in (
                self.module.check_prerequisites,
                lambda: self.module.setup_environment(self.root, self.cache),
            ):
                with self.subTest(action=action):
                    with self.assertRaisesRegex(ValueError, "Python 3.10"):
                        action()
                    run.assert_not_called()
                    self.assertFalse(self.cache.exists())

    def test_mock_callbacks_capture_each_iteration(self):
        runners = []
        lookups = []
        for command, output in (("bash", "first"), ("make", "second")):
            runners.append(self.make_version_runner({command: output}))
            lookups.append(self.make_command_lookup(command))
        self.assertEqual(runners[0](["bash"]).stdout, "first")
        self.assertEqual(runners[1](["make"]).stdout, "second")
        self.assertIsNone(lookups[0]("bash"))
        self.assertEqual(lookups[0]("make"), "/fixture")
        self.assertIsNone(lookups[1]("make"))
        self.assertEqual(lookups[1]("bash"), "/fixture")

    def test_fingerprint_changes_for_each_dependency_but_not_unrelated_pins(self):
        original = self.module.environment_path(self.root, self.cache)
        dockerfile = self.root / "Dockerfile"
        content = dockerfile.read_text()
        for pin in ("BATS_VERSION", "BATS_ASSERT_VERSION", "BATS_SUPPORT_VERSION"):
            with self.subTest(pin=pin):
                lines = content.splitlines()
                lines = [
                    f"ARG {pin}=99.0.0" if line.startswith(f"ARG {pin}=") else line
                    for line in lines
                ]
                dockerfile.write_text("\n".join(lines))
                self.assertNotEqual(
                    original, self.module.environment_path(self.root, self.cache)
                )
        dockerfile.write_text(content + "\nARG UNRELATED_VERSION=999\n")
        self.assertEqual(original, self.module.environment_path(self.root, self.cache))
        requirements = self.root / "tests/requirements.txt"
        requirements.write_text(requirements.read_text() + "\n")
        self.assertNotEqual(
            original, self.module.environment_path(self.root, self.cache)
        )

    def test_empty_cache_overrides_fall_back_outside_checkout(self):
        home = Path(self.temp.name) / "home"
        for xdg, expected in (
            ("", home / ".cache" / "devcontainer-tests"),
            (str(home / "xdg"), home / "xdg" / "devcontainer-tests"),
        ):
            with self.subTest(xdg=xdg):
                result = subprocess.run(
                    [
                        sys.executable,
                        str(ROOT / "tests/test_helper/test_environment.py"),
                        "path",
                    ],
                    cwd=self.root,
                    env={
                        **os.environ,
                        "HOME": str(home),
                        "XDG_CACHE_HOME": xdg,
                        "DEVCONTAINER_TEST_CACHE": "",
                    },
                    capture_output=True,
                    text=True,
                    check=True,
                )
                self.assertEqual(Path(result.stdout.strip()).parent, expected)

    def test_invalid_missing_and_duplicate_pins_fail(self):
        dockerfile = self.root / "Dockerfile"
        content = dockerfile.read_text()
        for changed in (
            content.replace("ARG BATS_VERSION=", "ARG NOT_BATS_VERSION="),
            content + "\nARG BATS_VERSION=1.0.0\n",
            content.replace("ARG BATS_VERSION=1.14.0", "ARG BATS_VERSION="),
        ):
            dockerfile.write_text(changed)
            with self.assertRaises(ValueError):
                self.module.dependency_pins(self.root)

    def test_incomplete_or_mismatched_cache_fails_with_setup_guidance(self):
        location = self.module.environment_path(self.root, self.cache)
        for manifest in (None, {}, {"fingerprint": "wrong"}):
            location.mkdir(parents=True, exist_ok=True)
            if manifest is not None:
                (location / "manifest.json").write_text(json.dumps(manifest))
            with self.assertRaisesRegex(ValueError, "make setup_tests"):
                self.module.check_environment(self.root, self.cache)

    def test_setup_failure_never_marks_environment_complete(self):
        with (
            patch.object(self.module.subprocess, "run", side_effect=OSError("offline")),
            self.assertRaises((ValueError, OSError)),
        ):
            self.module.setup_environment(self.root, self.cache)
        location = self.module.environment_path(self.root, self.cache)
        self.assertFalse((location / "manifest.json").exists())

    def test_interpreter_and_platform_identity_affect_fingerprint(self):
        original = self.module.environment_path(self.root, self.cache)
        with patch.object(self.module.sys, "_base_executable", "/different/python"):
            self.assertNotEqual(
                original, self.module.environment_path(self.root, self.cache)
            )
        with patch.object(self.module.platform, "machine", return_value="different"):
            self.assertNotEqual(
                original, self.module.environment_path(self.root, self.cache)
            )
        with patch.object(self.module.sys, "executable", "/some/venv/bin/python"):
            self.assertEqual(
                original, self.module.environment_path(self.root, self.cache)
            )
        with patch.object(self.module.sys, "version_info", (3, 99, 0)):
            self.assertNotEqual(
                original, self.module.environment_path(self.root, self.cache)
            )

    def test_valid_cache_checks_and_repeated_setup_do_not_install(self):
        location = self.module.environment_path(self.root, self.cache)
        for relative in (
            "venv/bin/python",
            "bats/bin/bats",
            "bats-support/load.bash",
            "bats-assert/load.bash",
        ):
            path = location / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        (location / "manifest.json").write_text(
            json.dumps(self.module._identity(self.root))
        )
        calls = []

        def installed_command(argv, **kwargs):
            calls.append(argv)
            if argv[0] == "bash":
                output = "5"
            elif argv[-1] == "--version":
                output = "Bats 1.14.0"
            else:
                output = '{"PyYAML":"6.0.3","ruff":"0.14.0"}'
            return subprocess.CompletedProcess(argv, 0, stdout=output)

        with patch.object(self.module.subprocess, "run", side_effect=installed_command):
            self.assertEqual(
                self.module.check_environment(self.root, self.cache), location
            )
            self.assertEqual(
                self.module.setup_environment(self.root, self.cache), location
            )
        self.assertFalse(any("clone" in call or "install" in call for call in calls))
        (location / "bats-assert/load.bash").unlink()
        with self.assertRaisesRegex(ValueError, "make setup_tests"):
            self.module.check_environment(self.root, self.cache)

    def test_helper_loading_supports_nested_tests_and_spaced_library_path(self):
        nested = Path(self.temp.name) / "nested"
        nested.mkdir()
        library = Path(self.temp.name) / "helper libraries"
        for name in ("bats-support", "bats-assert"):
            (library / name).mkdir(parents=True)
            (library / name / "load.bash").write_text(":\n")
        script = (
            'load() { source "$1.bash"; }\n'
            f'source "{ROOT}/tests/test_helper/common.bash"\n'
            'load_bats_helpers\nprintf "%s" "$REPO_ROOT"\n'
        )
        result = subprocess.run(
            ["bash", "-c", script],
            check=False,
            cwd=nested,
            env={**os.environ, "DEVCONTAINER_BATS_LIB_PATH": str(library)},
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, str(ROOT))

    def test_matching_image_tools_are_reused_and_stale_helper_is_excluded(self):
        image = Path(self.temp.name) / "image"
        (image / "tools").mkdir(parents=True)
        (image / "Dockerfile").write_text((self.root / "Dockerfile").read_text())
        bats = image / "tools/bats/bin/bats"
        bats.parent.mkdir(parents=True)
        bats.write_text("#!/bin/sh\necho 'Bats 1.14.0'\n")
        bats.chmod(0o755)
        git_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        git_env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        for name, version in (("bats-support", "0.3.0"), ("bats-assert", "2.1.0")):
            library = image / "tools" / name
            library.mkdir()
            (library / "load.bash").write_text(":\n")
            subprocess.run(["git", "init", "-q", str(library)], check=True, env=git_env)
            subprocess.run(
                ["git", "-C", str(library), "add", "load.bash"], check=True, env=git_env
            )
            subprocess.run(
                [
                    "git",
                    "-C",
                    str(library),
                    "-c",
                    "user.name=Test",
                    "-c",
                    "user.email=test@example.invalid",
                    "commit",
                    "-qm",
                    "fixture",
                ],
                check=True,
                env=git_env,
            )
            subprocess.run(
                ["git", "-C", str(library), "tag", "v" + version],
                check=True,
                env=git_env,
            )
        tools = self.module._image_tools(self.root, image)
        self.assertEqual(set(tools), {"bats", "bats-support", "bats-assert"})
        with patch.dict(
            os.environ,
            {
                "GIT_DIR": str(self.root / "unrelated.git"),
                "GIT_WORK_TREE": str(self.root),
            },
        ):
            self.assertEqual(
                set(self.module._image_tools(self.root, image)),
                {"bats", "bats-support", "bats-assert"},
            )
        (self.root / "Dockerfile").write_text(
            (self.root / "Dockerfile")
            .read_text()
            .replace("ARG BATS_ASSERT_VERSION=2.1.0", "ARG BATS_ASSERT_VERSION=9.0.0")
        )
        self.assertEqual(
            set(self.module._image_tools(self.root, image)), {"bats", "bats-support"}
        )
        (image / "tools/bats-support/load.bash").write_text("# corrupted\n")
        self.assertEqual(set(self.module._image_tools(self.root, image)), {"bats"})
        (image / "tools/bats-support/load.bash").unlink()
        self.assertEqual(set(self.module._image_tools(self.root, image)), {"bats"})

    def test_git_fixture_never_targets_inherited_repository(self):
        victim = Path(self.temp.name) / "victim"
        victim.mkdir()
        clean_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        subprocess.run(["git", "init", "-q", str(victim)], check=True, env=clean_env)
        (victim / "load.bash").write_text("do not change\n")
        result = subprocess.run(
            [
                sys.executable,
                "-m",
                "unittest",
                (
                    "test_validation_environment.EnvironmentTests."
                    "test_matching_image_tools_are_reused_and_stale_helper_is_excluded"
                ),
            ],
            check=False,
            cwd=ROOT / "tests",
            env={
                **clean_env,
                "GIT_DIR": str(victim / ".git"),
                "GIT_WORK_TREE": str(victim),
            },
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((victim / "load.bash").read_text(), "do not change\n")
        tags = subprocess.run(
            ["git", "-C", str(victim), "tag"],
            check=True,
            capture_output=True,
            text=True,
            env=clean_env,
        )
        self.assertEqual(tags.stdout, "")
        head = subprocess.run(
            ["git", "-C", str(victim), "rev-parse", "--verify", "HEAD"],
            check=False,
            capture_output=True,
            text=True,
            env=clean_env,
        )
        self.assertNotEqual(head.returncode, 0)

    def test_prerequisites_reject_missing_and_wrong_versions(self):
        with (
            patch.object(self.module.shutil, "which", return_value=None),
            self.assertRaisesRegex(ValueError, "bash"),
        ):
            self.module.check_prerequisites()
        with (
            patch.object(self.module.sys, "version_info", (3, 9, 0)),
            self.assertRaisesRegex(ValueError, "Python 3.10"),
        ):
            self.module.check_prerequisites()

        defaults = {
            "bash": "5",
            "make": "GNU Make 4.4",
            "sed": "sed (GNU sed) 4.9",
            "cp": "cp (GNU coreutils) 9.4",
            "pre-commit": "pre-commit 4.7.0",
        }
        for command, invalid, expected in (
            ("bash", "3", "Bash 4"),
            ("make", "BSD make", "GNU Make"),
            ("sed", "BSD sed", "GNU sed"),
            ("cp", "BSD cp", "GNU coreutils"),
            ("pre-commit", "pre-commit 1.0.0", "pre-commit 4.7.0"),
        ):
            with self.subTest(command=command):
                outputs = {**defaults, command: invalid}

                with (
                    patch.object(self.module.shutil, "which", return_value="/fixture"),
                    patch.object(
                        self.module.subprocess,
                        "run",
                        side_effect=self.make_version_runner(outputs),
                    ),
                    self.assertRaisesRegex(ValueError, expected),
                ):
                    self.module.check_prerequisites()

    def test_prerequisites_require_valid_published_image_setup(self):
        image = Path(self.temp.name) / "image setup"
        image.mkdir()
        output = {
            "bash": "5",
            "make": "GNU Make 4.4",
            "sed": "GNU sed 4.9",
            "cp": "GNU coreutils 9.4",
            "pre-commit": "pre-commit 4.7.0",
        }

        def run(argv, **kwargs):
            return subprocess.CompletedProcess(argv, 0, stdout=output[argv[0]])

        with (
            patch.object(self.module.shutil, "which", return_value="/fixture"),
            patch.object(self.module.subprocess, "run", side_effect=run),
        ):
            with self.assertRaisesRegex(ValueError, "published base"):
                self.module.check_prerequisites(image)
            for name in (
                "Dockerfile",
                "tests/requirements.txt",
                "tests/test_helper/test_environment.py",
            ):
                path = image / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            with patch.object(
                self.module,
                "_image_tools",
                return_value={
                    "bats": image,
                    "bats-support": image,
                    "bats-assert": image,
                },
            ):
                self.module.check_prerequisites(image)
            with (
                patch.object(self.module, "_image_tools", return_value={"bats": image}),
                self.assertRaisesRegex(ValueError, "published base"),
            ):
                self.module.check_prerequisites(image)
        for command in ("bash", "git", "make", "jq", "sed", "cp", "pre-commit"):
            with (
                self.subTest(missing=command),
                patch.object(
                    self.module.shutil,
                    "which",
                    side_effect=self.make_command_lookup(command),
                ),
                self.assertRaisesRegex(ValueError, command),
            ):
                self.module.check_prerequisites()

    def test_cache_detects_broken_link_even_with_valid_manifest(self):
        location = self.module.environment_path(self.root, self.cache)
        location.mkdir(parents=True)
        (location / "manifest.json").write_text(
            json.dumps(self.module._identity(self.root))
        )
        (location / "venv/bin").mkdir(parents=True)
        (location / "venv/bin/python").touch()
        (location / "bats").symlink_to(Path(self.temp.name) / "missing")
        with self.assertRaisesRegex(ValueError, "test dependencies unavailable"):
            self.module.check_environment(self.root, self.cache)

    def test_fingerprint_symlink_is_rejected_before_running_its_tools(self):
        location = self.module.environment_path(self.root, self.cache)
        location.parent.mkdir(parents=True)
        target = Path(self.temp.name) / "external environment"
        target.mkdir()
        (target / "manifest.json").write_text(
            json.dumps(self.module._identity(self.root))
        )
        for name in (
            "venv/bin/python",
            "bats/bin/bats",
            "bats-support/load.bash",
            "bats-assert/load.bash",
        ):
            path = target / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        location.symlink_to(target)
        with (
            patch.object(
                self.module.subprocess, "run", side_effect=AssertionError("executed")
            ),
            self.assertRaisesRegex(ValueError, "test dependencies unavailable"),
        ):
            self.module.check_environment(self.root, self.cache)
        self.assertTrue((target / "manifest.json").exists())

    def test_setup_reuses_matching_tools_and_repairs_incomplete_cache(self):
        location = self.module.environment_path(self.root, self.cache)
        location.mkdir(parents=True)
        (location / "incomplete").write_text("partial")
        images = Path(self.temp.name) / "image tools"
        images.mkdir()
        for name in ("bats", "bats-support"):
            (images / name).mkdir()
        clones = []

        def run(argv, **kwargs):
            if argv[0] == "bash":
                return subprocess.CompletedProcess(argv, 0, stdout="5")
            if "clone" in argv:
                clones.append(argv)
                Path(argv[-1]).mkdir()
            return subprocess.CompletedProcess(argv, 0, stdout="")

        def check(repo, cache):
            if not (location / "manifest.json").is_file():
                raise ValueError("incomplete")
            self.assertFalse((location / "incomplete").exists())
            self.assertTrue((location / "bats").is_symlink())
            self.assertTrue((location / "bats-support").is_symlink())
            self.assertTrue((location / "bats-assert").is_dir())
            return location

        with (
            patch.object(self.module.subprocess, "run", side_effect=run),
            patch.object(self.module, "check_environment", side_effect=check),
            patch.object(
                self.module,
                "_image_tools",
                return_value={
                    "bats": images / "bats",
                    "bats-support": images / "bats-support",
                },
            ),
        ):
            self.assertEqual(
                self.module.setup_environment(self.root, self.cache), location
            )
            self.assertEqual(
                self.module.setup_environment(self.root, self.cache), location
            )
        self.assertEqual(len(clones), 1)
        self.assertIn("https://github.com/bats-core/bats-assert.git", clones[0])

    def test_setup_waits_for_shared_cache_lock(self):
        self.cache.mkdir()
        program = """
import subprocess, sys
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, sys.argv[1])
import test_environment as environment
def check(repo, cache):
    print("ENTERED", flush=True)
    return cache / "ready"
def run(*args, **kwargs):
    return subprocess.CompletedProcess(args[0], 0, stdout="5")
with patch.object(environment.shutil, "which", return_value="/fixture"), \\
     patch.object(environment.subprocess, "run", side_effect=run), \\
     patch.object(environment, "check_environment", side_effect=check):
    print("READY", flush=True)
    environment.setup_environment(Path(sys.argv[2]), Path(sys.argv[3]), None)
"""
        with (self.cache / ".setup.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            process = subprocess.Popen(
                [
                    sys.executable,
                    "-c",
                    program,
                    str(ROOT / "tests/test_helper"),
                    str(self.root),
                    str(self.cache),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                self.assertEqual(process.stdout.readline().strip(), "READY")
                self.assertEqual(select.select([process.stdout], [], [], 0.2)[0], [])
                fcntl.flock(lock, fcntl.LOCK_UN)
                stdout, stderr = process.communicate(timeout=5)
                self.assertEqual(process.returncode, 0, stderr)
                self.assertIn("ENTERED", stdout)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()

    def test_setup_repairs_file_or_symlink_at_cache_location_without_touching_target(
        self,
    ):
        target = Path(self.temp.name) / "protected"
        target.mkdir()
        (target / "keep").write_text("untouched")
        for kind in ("file", "symlink"):
            with self.subTest(kind=kind):
                cache = Path(self.temp.name) / f"cache-{kind}"
                cache.mkdir()
                location = self.module.environment_path(self.root, cache)
                if kind == "file":
                    location.write_text("incomplete")
                else:
                    location.symlink_to(target)

                def command(argv, **kwargs):
                    output = "5" if argv[0] == "bash" else ""
                    if "clone" in argv:
                        Path(argv[-1]).mkdir()
                    return subprocess.CompletedProcess(argv, 0, stdout=output)

                with (
                    patch.object(self.module.subprocess, "run", side_effect=command),
                    patch.object(
                        self.module,
                        "check_environment",
                        side_effect=[ValueError("incomplete"), location],
                    ),
                ):
                    self.assertEqual(
                        self.module.setup_environment(self.root, cache, None), location
                    )
                self.assertTrue(location.is_dir())
                self.assertFalse(location.is_symlink())
                self.assertEqual((target / "keep").read_text(), "untouched")


if __name__ == "__main__":
    unittest.main()
