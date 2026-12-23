"""Behavioral contracts for source validation."""

import re
import unittest
from collections.abc import Hashable
from pathlib import Path

import yaml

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


if __name__ == "__main__":
    unittest.main()
