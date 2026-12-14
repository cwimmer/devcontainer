"""Behavioral contracts for source-only and full validation."""

import copy
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections.abc import Hashable
from pathlib import Path
from unittest.mock import patch

import yaml

sys.path.insert(0, str(Path(__file__).parent / "test_helper"))
from data_copy_assertions import check_devcontainer

ROOT = Path(__file__).resolve().parent.parent


class UniqueKeySafeLoader(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        self.flatten_mapping(node)
        keys = set()
        for key_node, _ in node.value:
            key = self.construct_object(key_node, deep=deep)
            if isinstance(key, Hashable):
                if key in keys:
                    raise yaml.constructor.ConstructorError(
                        "while constructing a mapping",
                        node.start_mark,
                        f"duplicate key {key!r}; remove the duplicate declaration",
                        key_node.start_mark,
                    )
                keys.add(key)
        return super().construct_mapping(node, deep=deep)


def require_matching_ruff_pins(config_text: str, requirements_text: str) -> None:
    guidance = (
        "Update .pre-commit-config.yaml and tests/requirements.txt together "
        "to the same exact version, then run make setup_tests."
    )
    try:
        config = yaml.load(config_text, Loader=UniqueKeySafeLoader)
    except yaml.YAMLError as error:
        raise ValueError(
            f"Invalid .pre-commit-config.yaml: {error}. {guidance}"
        ) from error

    repos = config.get("repos") if isinstance(config, dict) else None
    valid_repos = isinstance(repos, list)
    if not valid_repos:
        raise ValueError(f"Invalid repos in .pre-commit-config.yaml. {guidance}")
    ruff_repos = [
        repo
        for repo in repos
        if isinstance(repo, dict)
        and repo.get("repo") == "https://github.com/astral-sh/ruff-pre-commit"
    ]
    if len(ruff_repos) != 1:
        raise ValueError(
            f"Expected exactly one Ruff repo in .pre-commit-config.yaml. {guidance}"
        )
    revision = ruff_repos[0].get("rev")
    numeric_version = r"[0-9]+(?:\.[0-9]+)*"
    if not isinstance(revision, str) or not re.fullmatch(
        "v" + numeric_version, revision
    ):
        raise ValueError(
            f"Ruff revision in .pre-commit-config.yaml must be a v-prefixed "
            f"exact version. {guidance}"
        )

    lines = [line.split("#", 1)[0].strip() for line in requirements_text.splitlines()]
    ruff_lines = [
        line
        for line in lines
        if re.match(r"ruff(?=$|[^a-zA-Z0-9_.-])", line, re.IGNORECASE)
    ]
    if len(ruff_lines) != 1:
        raise ValueError(
            f"Expected exactly one Ruff pin in tests/requirements.txt. {guidance}"
        )
    match = re.fullmatch(
        r"ruff\s*==\s*(" + numeric_version + r")", ruff_lines[0], re.IGNORECASE
    )
    if match is None:
        raise ValueError(
            f"Ruff pin in tests/requirements.txt must be an exact version. {guidance}"
        )
    if revision[1:] != match.group(1):
        raise ValueError(
            f"Ruff versions differ: .pre-commit-config.yaml has {revision}; "
            f"tests/requirements.txt has {match.group(1)}. {guidance}"
        )


class RuffPinContractTests(unittest.TestCase):
    RUFF_REPO = """\
  - repo: https://github.com/astral-sh/ruff-pre-commit
    rev: v0.17.7
    hooks:
      - id: ruff-check
      - id: ruff-format
"""
    CONFIG = "repos:\n" + RUFF_REPO

    def test_matching_pins_and_coordinated_bumps_pass(self):
        for version in ("0.14.0", "0.17.7", "99.1.2"):
            with self.subTest(version=version):
                config = self.CONFIG.replace("v0.17.7", "v" + version)
                self.assertIsNone(
                    require_matching_ruff_pins(config, "ruff==" + version)
                )

    def test_mismatched_pins_report_both_files_and_versions(self):
        with self.assertRaises(ValueError) as error:
            require_matching_ruff_pins(self.CONFIG, "ruff==0.14.0")
        for detail in (
            ".pre-commit-config.yaml",
            "tests/requirements.txt",
            "0.17.7",
            "0.14.0",
            "make setup_tests",
        ):
            self.assertIn(detail, str(error.exception))

    def test_missing_or_duplicate_declarations_are_rejected(self):
        fixtures = (
            ("repos: []\n", "ruff==0.17.7", ".pre-commit-config.yaml"),
            (
                "repos:\n" + self.RUFF_REPO * 2,
                "ruff==0.17.7",
                ".pre-commit-config.yaml",
            ),
            (self.CONFIG, "PyYAML==6.0.3\n", "tests/requirements.txt"),
            (self.CONFIG, "ruff==0.17.7\nruff==0.17.7\n", "tests/requirements.txt"),
            (self.CONFIG, "ruff==0.17.7\nruff==0.14.0\n", "tests/requirements.txt"),
        )
        for config, requirements, affected_file in fixtures:
            with self.subTest(config=config, requirements=requirements):
                with self.assertRaises(ValueError) as error:
                    require_matching_ruff_pins(config, requirements)
                self.assertIn(affected_file, str(error.exception))

    def test_duplicate_yaml_mapping_keys_are_rejected(self):
        fixtures = (
            ("duplicate repos", "repos: []\n" + self.CONFIG),
            ("identical repos", self.CONFIG + self.CONFIG),
            (
                "duplicate rev",
                self.CONFIG.replace("rev: v0.17.7", "rev: v0.14.0\n    rev: v0.17.7"),
            ),
            (
                "identical rev",
                self.CONFIG.replace("rev: v0.17.7", "rev: v0.17.7\n    rev: v0.17.7"),
            ),
        )
        for name, config in fixtures:
            with self.subTest(name=name):
                with self.assertRaises(ValueError) as error:
                    require_matching_ruff_pins(config, "ruff==0.17.7")
                for detail in (
                    ".pre-commit-config.yaml",
                    "duplicate",
                    "make setup_tests",
                ):
                    self.assertIn(detail, str(error.exception))

    def test_yaml_loader_rejects_unsafe_python_tags(self):
        config = "!!python/object/apply:os.system ['false']"
        with self.assertRaises(ValueError) as error:
            require_matching_ruff_pins(config, "ruff==0.17.7")
        self.assertIn(".pre-commit-config.yaml", str(error.exception))

    def test_comments_and_unrelated_dependencies_do_not_count_as_pins(self):
        config = (
            "# Ruff is managed below\nrepos:\n"
            "  - repo: https://example.com/other\n"
            "    rev: v1.0.0\n"
            "    hooks:\n      - id: other\n" + self.RUFF_REPO
        )
        requirements = (
            "# ruff==0.1.0\n\nPyYAML==6.0.3\nruff==0.17.7 # aligned\n"
            "ruff-helper==1.0.0\n"
        )
        self.assertIsNone(require_matching_ruff_pins(config, requirements))

    def test_malformed_ruff_pins_are_rejected(self):
        fixtures = (
            (self.CONFIG, "ruff>=0.17.7", "tests/requirements.txt"),
            (self.CONFIG, "ruff==", "tests/requirements.txt"),
            (
                self.CONFIG.replace("v0.17.7", "main"),
                "ruff==0.17.7",
                ".pre-commit-config.yaml",
            ),
        )
        for config, requirements, affected_file in fixtures:
            with self.subTest(config=config, requirements=requirements):
                with self.assertRaises(ValueError) as error:
                    require_matching_ruff_pins(config, requirements)
                self.assertIn(affected_file, str(error.exception))
                self.assertIn("exact version", str(error.exception))

    def test_repository_ruff_pins_match(self):
        self.assertIsNone(
            require_matching_ruff_pins(
                (ROOT / ".pre-commit-config.yaml").read_text(),
                (ROOT / "tests/requirements.txt").read_text(),
            )
        )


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
        self.assertEqual(
            self.config.get("postStartCommand"),
            ["bash", ".devcontainer/post-start.sh"],
        )
        self.assertEqual(self.config.get("waitFor"), "postStartCommand")
        self.assertIn("--pull", self.config["build"].get("options", []))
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
            lambda c, lock: c.update(postStartCommand="migrate"),
            lambda c, lock: c.update(
                postStartCommand=["bash", ".devcontainer/post-start.sh", "extra"]
            ),
            lambda c, lock: c.update(waitFor="postCreateCommand"),
            lambda c, lock: c["build"].update(options=[]),
            lambda c, lock: c.update(postAttachCommand="migrate"),
        ]
        for number, mutate in enumerate(mutations):
            with self.subTest(mutation=number):
                config, lock = copy.deepcopy(self.config), copy.deepcopy(self.lock)
                mutate(config, lock)
                expected = TypeError if number < 2 else (AssertionError, ValueError)
                with self.assertRaises(expected):
                    self.check(config, lock)


class SourceRunnerTests(unittest.TestCase):
    def run_fixture(self, arguments=(), failure="", escape="", makeflags=""):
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
                'if [ -n "$MAKEFLAGS" ]; then echo inherited MAKEFLAGS >&2; exit 44; fi\n'
                'if [ -n "$ESCAPE_COMMAND" ]; then "$ESCAPE_COMMAND" ignored || :; fi\n'
                '[ "$FAIL_STAGE" != bats ] || exit 42\n'
            )
            bats.chmod(0o755)
            result = subprocess.run(
                ["bash", str(tests / "run-source-tests.sh"), *arguments],
                check=False,
                cwd=directory,
                capture_output=True,
                text=True,
                env={
                    **os.environ,
                    "EVENT_LOG": str(root / "events"),
                    "FAIL_STAGE": failure,
                    "ESCAPE_COMMAND": escape,
                    "MAKEFLAGS": makeflags,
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

    def test_source_runner_does_not_pass_outer_make_overrides_to_tests(self):
        result, _ = self.run_fixture(makeflags=" -- CONTAINER_NAME=poison")
        self.assertEqual(result.returncode, 0, result.stderr)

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


class FullValidationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="full validation ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "scripts").mkdir()
        (self.root / "bin").mkdir()
        for name in (
            "Makefile",
            "Dockerfile",
            "Dockerfile.OpenCode",
            "Dockerfile.OpenCode2",
        ):
            shutil.copy(ROOT / name, self.root)
        shutil.copy(ROOT / "scripts/verify-opencode2.sh", self.root / "scripts")
        self.log = self.root / "calls"
        self.env = {
            **{
                key: value
                for key, value in os.environ.items()
                if key not in {"MAKEFLAGS", "MFLAGS", "MAKELEVEL", "MAKEOVERRIDES"}
            },
            "IMAGE_REPO": str(self.root),
            "IMAGE_LOG": str(self.log),
            "PATH": str(self.root / "bin") + os.pathsep + os.environ["PATH"],
            "SKIP": "source-tests",
        }
        self.executable(
            "docker",
            f'#!/bin/sh\nexec python3 "{ROOT}/tests/test_helper/image-docker.py" "$@"\n',
        )
        self.executable(
            "pre-commit",
            """#!/usr/bin/env python3
import json,os,sys
with open(os.environ["IMAGE_LOG"],"a") as log:
    log.write(json.dumps(["pre-commit",*sys.argv[1:]])+"\\n")
if os.environ.get("SKIP"):
    sys.exit(88)
sys.exit(int(os.environ.get("SOURCE_STATUS","0")))
""",
        )

    def executable(self, name, contents):
        path = self.root / "bin" / name
        path.write_text(contents)
        path.chmod(0o755)

    def run_full(self, arch="x86_64", parallel=False, **overrides):
        self.log.write_text("")
        result = subprocess.run(
            [
                "make",
                "-s",
                *(["-j4"] if parallel else []),
                f"HOST_ARCH={arch}",
                "test_all",
            ],
            check=False,
            cwd=self.root,
            env={**self.env, **overrides},
            capture_output=True,
            text=True,
        )
        calls = [json.loads(line) for line in self.log.read_text().splitlines()]
        return result, calls

    def test_full_gate_runs_source_before_all_lanes_and_shares_base(self):
        for arch in ("x86_64", "arm64", "aarch64"):
            for parallel in (False, True):
                with self.subTest(arch=arch, parallel=parallel):
                    result, calls = self.run_full(arch, parallel)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(calls[0], ["pre-commit", "run", "--all-files"])
                    self.assertEqual(
                        sum(call[:1] == ["pre-commit"] for call in calls), 1
                    )
                    builds = [call for call in calls if call[:2] == ["buildx", "build"]]
                    self.assertEqual(len(builds), 6)
                    native = "linux/amd64" if arch == "x86_64" else "linux/arm64"
                    for dockerfile in (
                        "Dockerfile",
                        "Dockerfile.OpenCode",
                        "Dockerfile.OpenCode2",
                    ):
                        lane = [
                            call
                            for call in builds
                            if (
                                call[call.index("-f") + 1]
                                if "-f" in call
                                else "Dockerfile"
                            )
                            == dockerfile
                        ]
                        self.assertEqual(
                            [call[call.index("--platform") + 1] for call in lane],
                            ["linux/amd64,linux/arm64", native],
                        )
                    self.assertTrue(
                        any(call[-2:] == ["opencode", "--version"] for call in calls)
                    )
                    self.assertFalse(
                        any("--push" in call or "upgrade" in call for call in calls)
                    )

    def test_lint_or_source_failure_prevents_any_image_calls(self):
        result, calls = self.run_full(SOURCE_STATUS="17")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, [["pre-commit", "run", "--all-files"]])

    def test_build_and_runtime_failures_propagate(self):
        for failure in (
            "base-build",
            "v1-build",
            "v2-multi-build",
            "v2-native-build",
            "version",
        ):
            with self.subTest(failure=failure):
                result, _ = self.run_full(IMAGE_FAIL=failure)
                self.assertNotEqual(result.returncode, 0)
        result, calls = self.run_full(IMAGE_BATS_STATUS="17")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any("Dockerfile.OpenCode2" in call for call in calls))

    def test_upgrade_targets_remain_pin_only(self):
        targets = (
            "upgrade",
            "upgrade-terraform",
            "upgrade-golang",
            "upgrade-kubectl",
            "upgrade-tflint",
            "upgrade-trivy",
            "upgrade-terraform-docs",
            "upgrade-doctl",
            "upgrade-gh",
            "upgrade-bats",
            "upgrade-helm",
            "upgrade-kind",
            "upgrade-kubectx",
            "upgrade-updatecli",
            "upgrade-runner-server",
            "upgrade-asdf",
            "upgrade-nodejs",
            "upgrade-opencode",
            "upgrade-opencode2",
        )
        for target in targets:
            with self.subTest(target=target):
                result = subprocess.run(
                    ["make", "-sn", target],
                    check=False,
                    cwd=ROOT,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("scripts/update-versions.sh", result.stdout)
                for forbidden in (
                    "test_source",
                    "test_all",
                    "setup_tests",
                    "pre-commit",
                    "docker build",
                ):
                    self.assertNotIn(forbidden, result.stdout)


class RemoteUpdateTests(unittest.TestCase):
    def test_unchanged_checkout_still_validates_and_failures_stop_the_flow(self):
        driver = ROOT / "scripts/update-devcontainer.sh"
        self.assertTrue(driver.exists())
        expected = [
            "make pre-commit",
            "make upgrade",
            "git add -- Dockerfile Dockerfile.OpenCode Dockerfile.OpenCode2 .pre-commit-config.yaml",
            "git status --short",
            "git diff HEAD",
            "make setup_tests",
            "make test_all",
        ]
        for failure in ("", "pre-commit", "upgrade", "setup_tests", "test_all"):
            with (
                self.subTest(failure=failure),
                tempfile.TemporaryDirectory(prefix="remote update ") as temporary,
            ):
                root = Path(temporary)
                (root / "scripts").mkdir()
                shutil.copy(driver, root / "scripts")
                for name in ("make", "git"):
                    executable = root / name
                    executable.write_text(
                        '#!/bin/sh\nprintf "%s %s\\n" "${0##*/}" "$*" >> "$CALL_LOG"\n'
                        '[ "$1" != "$FAIL_COMMAND" ] || exit 23\n'
                    )
                    executable.chmod(0o755)
                result = subprocess.run(
                    ["bash", str(root / "scripts/update-devcontainer.sh")],
                    check=False,
                    cwd="/",
                    env={
                        **os.environ,
                        "PATH": str(root) + os.pathsep + os.environ["PATH"],
                        "CALL_LOG": str(root / "calls"),
                        "FAIL_COMMAND": failure,
                    },
                    capture_output=True,
                    text=True,
                )
                calls = (root / "calls").read_text().splitlines()
                stop = (
                    expected.index("make " + failure) + 1 if failure else len(expected)
                )
                self.assertEqual(calls, expected[:stop])
                self.assertEqual(result.returncode, 23 if failure else 0, result.stderr)


class FullValidationFixtureIsolationTests(unittest.TestCase):
    def test_parent_make_overrides_do_not_redirect_fixture_images(self):
        with patch.dict(os.environ, {"MAKEFLAGS": " -- CONTAINER_NAME=poison"}):
            fixture = FullValidationTests(
                "test_full_gate_runs_source_before_all_lanes_and_shares_base"
            )
            fixture.setUp()
            try:
                result, _ = fixture.run_full()
            finally:
                fixture.doCleanups()
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
