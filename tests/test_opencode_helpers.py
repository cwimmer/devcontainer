"""Regression tests for the standalone test helpers."""

from __future__ import annotations

import copy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "test_helper"))
from workflow_assertions import (
    check_existing_lanes,
    check_v2_workflow,
    load_workflow,
    verifier_argv,
)

ROOT = Path(__file__).resolve().parent


class ValidationTypeTests(unittest.TestCase):
    def test_source_gate_cli_reports_non_string_run_without_traceback(self):
        import yaml

        original = load_workflow(ROOT.parent / ".github/workflows/image-build.yaml")
        for step_id in ("setup_source_tests", "test_source"):
            with (
                self.subTest(step_id=step_id),
                tempfile.TemporaryDirectory() as temporary,
            ):
                workflow = copy.deepcopy(original)
                step = next(
                    step
                    for step in workflow["jobs"]["build"]["steps"]
                    if step.get("id") == step_id
                )
                step["run"] = []
                path = Path(temporary) / "workflow.yaml"
                path.write_text(yaml.safe_dump(workflow), encoding="utf-8")
                result = subprocess.run(
                    [
                        sys.executable,
                        str(ROOT / "test_helper/workflow_assertions.py"),
                        str(path),
                        "source",
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertNotIn("Traceback", result.stderr)
                self.assertIn(f"{step_id}.run", result.stderr)

    def test_cli_reports_non_string_step_id_with_index_without_traceback(self):
        import yaml

        workflow = load_workflow(ROOT.parent / ".github/workflows/image-build.yaml")
        workflow["jobs"]["build"]["steps"][0]["id"] = []
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "workflow.yaml"
            path.write_text(yaml.safe_dump(workflow), encoding="utf-8")
            for contract in ("v2", "existing", "source"):
                with self.subTest(contract=contract):
                    result = subprocess.run(
                        [
                            sys.executable,
                            str(ROOT / "test_helper/workflow_assertions.py"),
                            str(path),
                            contract,
                        ],
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertNotIn("Traceback", result.stderr)
                    self.assertIn("jobs.build.steps[0].id", result.stderr)

    def test_type_validators_reject_wrong_types(self):
        import workflow_assertions

        for validator, value in (
            (workflow_assertions._mapping, []),
            (workflow_assertions._sequence, {}),
            (workflow_assertions._split_values, []),
            (workflow_assertions._check_condition, []),
            (workflow_assertions.verifier_argv, []),
        ):
            with (
                self.subTest(validator=validator.__name__),
                self.assertRaisesRegex(TypeError, "fixture"),
            ):
                validator(value, "fixture")

    def test_workflow_loader_rejects_non_mapping_root(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "workflow.yaml"
            path.write_text("[]", encoding="utf-8")
            with self.assertRaisesRegex(TypeError, "workflow.yaml"):
                load_workflow(path)

    def test_cli_type_errors_are_contextual_without_tracebacks(self):
        import yaml

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            workflow_path = root / "workflow.yaml"
            workflow_path.write_text("[]", encoding="utf-8")
            workflow = load_workflow(ROOT.parent / ".github/workflows/image-build.yaml")
            verify = next(
                step
                for step in workflow["jobs"]["build"]["steps"]
                if step.get("id") == "verify_opencode2"
            )
            verify["run"] = []
            invalid_run = root / "invalid-run.yaml"
            invalid_run.write_text(yaml.safe_dump(workflow), encoding="utf-8")
            cases = (
                ("workflow_assertions.py", [str(workflow_path), "v2"], "workflow.yaml"),
                (
                    "workflow_assertions.py",
                    [str(invalid_run), "v2"],
                    "verify_opencode2].run",
                ),
            )
            for script, args, expected in cases:
                with self.subTest(script=script, expected=expected):
                    result = subprocess.run(
                        [sys.executable, str(ROOT / "test_helper" / script), *args],
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(expected, result.stderr)
                    self.assertNotIn("Traceback", result.stderr)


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


class WorkflowAssertionsTests(unittest.TestCase):
    workflow_path = ROOT.parent / ".github" / "workflows" / "image-build.yaml"

    def setUp(self) -> None:
        self.workflow = load_workflow(self.workflow_path)

    def invoke(self, path: Path, contract: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [
                sys.executable,
                str(ROOT / "test_helper" / "workflow_assertions.py"),
                str(path),
                contract,
            ],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_current_workflow_satisfies_both_contracts(self) -> None:
        check_v2_workflow(self.workflow)
        check_existing_lanes(self.workflow)

    def test_source_gate_precedes_builds_and_rejects_bypasses(self):
        import workflow_assertions

        self.assertTrue(hasattr(workflow_assertions, "check_source_gate"))
        check_source_gate = workflow_assertions.check_source_gate
        check_source_gate(self.workflow)
        steps = self.workflow["jobs"]["build"]["steps"]
        source_index = next(
            i for i, step in enumerate(steps) if step.get("id") == "test_source"
        )
        setup_index = next(
            i for i, step in enumerate(steps) if step.get("id") == "setup_source_tests"
        )
        build_index = next(
            i
            for i, step in enumerate(steps)
            if step.get("uses", "").startswith("docker/build-push-action@")
        )
        mutations = [
            lambda w: w["jobs"]["build"]["steps"].pop(source_index),
            lambda w: w["jobs"]["build"]["steps"].append(
                w["jobs"]["build"]["steps"].pop(source_index)
            ),
            lambda w: w["jobs"]["build"]["steps"].append(
                copy.deepcopy(w["jobs"]["build"]["steps"][source_index])
            ),
            lambda w: w["jobs"]["build"]["steps"][source_index].update(
                run="make test_source || true"
            ),
            lambda w: w["jobs"]["build"]["steps"][setup_index].update(
                run="echo setup skipped"
            ),
            lambda w: w["jobs"]["build"].update({"continue-on-error": True}),
        ]
        for index in (source_index, setup_index, build_index):
            mutations.extend(
                [
                    lambda w, i=index: w["jobs"]["build"]["steps"][i].update(
                        {"continue-on-error": True}
                    ),
                    lambda w, i=index: w["jobs"]["build"]["steps"][i].update(
                        {"if": "always()"}
                    ),
                    lambda w, i=index: w["jobs"]["build"]["steps"][i].update(
                        {"if": "github.event_name != 'pull_request'"}
                    ),
                ]
            )
        for number, mutate in enumerate(mutations):
            with self.subTest(mutation=number):
                changed = copy.deepcopy(self.workflow)
                mutate(changed)
                with self.assertRaises(ValueError):
                    check_source_gate(changed)
        result = self.invoke(self.workflow_path, "source")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_existing_lane_contract_rejects_legacy_behavior_mutations(self) -> None:
        base_name = "Build and push base multi-architecture image"
        v1_name = "Build and push OpenCode multi-architecture image"
        mutations = (
            (
                "base tag",
                lambda workflow: self.named_step(workflow, base_name)["with"].update(
                    tags="ghcr.io/cwimmer/devcontainer:wrong"
                ),
                "base multi-architecture image.*with\\.tags",
            ),
            (
                "v1 tag",
                lambda workflow: self.named_step(workflow, v1_name)["with"].update(
                    tags="ghcr.io/cwimmer/devcontainer:wrong"
                ),
                "OpenCode multi-architecture image.*with\\.tags",
            ),
            (
                "base platforms",
                lambda workflow: self.named_step(workflow, base_name)["with"].update(
                    platforms="linux/amd64"
                ),
                "base multi-architecture image.*with\\.platforms",
            ),
            (
                "v1 platforms",
                lambda workflow: self.named_step(workflow, v1_name)["with"].update(
                    platforms="linux/amd64"
                ),
                "OpenCode multi-architecture image.*with\\.platforms",
            ),
            (
                "base publication expression",
                lambda workflow: self.named_step(workflow, base_name)["with"].update(
                    push="${{ github.ref == 'refs/heads/release' }}"
                ),
                "base multi-architecture image.*with\\.push",
            ),
            (
                "v1 publication expression",
                lambda workflow: self.named_step(workflow, v1_name)["with"].update(
                    push="${{ github.ref == 'refs/heads/release' }}"
                ),
                "OpenCode multi-architecture image.*with\\.push",
            ),
            (
                "push trigger branches",
                lambda workflow: workflow["on"]["push"].update(branches=["release"]),
                "on\\.push\\.branches",
            ),
            (
                "pull request trigger branches",
                lambda workflow: workflow["on"]["pull_request"].update(
                    branches=["release"]
                ),
                "on\\.pull_request\\.branches",
            ),
            (
                "manual trigger",
                lambda workflow: workflow["on"].pop("workflow_dispatch"),
                "on\\.workflow_dispatch",
            ),
        )
        for label, mutate, expected_field in mutations:
            with self.subTest(contract=label):
                workflow = copy.deepcopy(self.workflow)
                mutate(workflow)
                self.assert_contract_error(workflow, "existing", expected_field)

    def test_existing_lane_contract_accepts_main_with_additional_branches(self) -> None:
        workflow = copy.deepcopy(self.workflow)
        for trigger in ("push", "pull_request"):
            workflow["on"][trigger]["branches"] = ["main", "release"]

        check_existing_lanes(workflow)

    def test_existing_lane_contract_retains_branch_list_type_validation(self) -> None:
        for trigger in ("push", "pull_request"):
            with self.subTest(trigger=trigger):
                workflow = copy.deepcopy(self.workflow)
                workflow["on"][trigger]["branches"] = "main"
                with self.assertRaisesRegex(
                    TypeError, rf"on\.{trigger}\.branches: expected a list"
                ):
                    check_existing_lanes(workflow)

    def named_step(self, workflow: dict, name: str) -> dict:
        return next(
            step
            for step in workflow["jobs"]["build"]["steps"]
            if step.get("name") == name
        )

    def test_wrong_tags_platforms_order_and_push_are_rejected_with_paths(self) -> None:
        mutations = (
            (
                "build_opencode2_native",
                "tags",
                "ghcr.io/cwimmer/devcontainer:wrong",
                "tags",
            ),
            ("build_opencode2_native", "platforms", "linux/arm64", "platforms"),
            (
                "publish_opencode2",
                "push",
                "${{ github.ref == 'refs/heads/release' }}",
                "push",
            ),
        )
        for step_id, field, value, expected in mutations:
            with self.subTest(step=step_id, field=field):
                workflow = copy.deepcopy(self.workflow)
                step = self.step_by_id(workflow, step_id)
                step["with"][field] = value
                self.assert_contract_error(workflow, "v2", expected)

        workflow = copy.deepcopy(self.workflow)
        verify = self.step_by_id(workflow, "verify_opencode2")
        workflow["jobs"]["build"]["steps"].remove(verify)
        self.assert_contract_error(workflow, "v2", "verify_opencode2")

        workflow = copy.deepcopy(self.workflow)
        steps = workflow["jobs"]["build"]["steps"]
        native_index = steps.index(self.step_by_id(workflow, "build_opencode2_native"))
        verify_index = steps.index(self.step_by_id(workflow, "verify_opencode2"))
        steps[native_index], steps[verify_index] = (
            steps[verify_index],
            steps[native_index],
        )
        self.assert_contract_error(workflow, "v2", "order")

    def test_failure_bypasses_and_unsupported_conditions_are_rejected(self) -> None:
        for value in (True, "${{ github.event_name == 'push' }}"):
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "verify_opencode2")["continue-on-error"] = value
            self.assert_contract_error(workflow, "v2", "continue-on-error")

        for value in (
            "always()",
            "${{ failure() }}",
            "github.ref == 'refs/heads/main'",
        ):
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "verify_opencode2")["if"] = value
            self.assert_contract_error(workflow, "v2", "if")

        workflow = copy.deepcopy(self.workflow)
        workflow["jobs"]["build"]["if"] = "always()"
        self.assert_contract_error(workflow, "v2", "jobs.build.if")

    def test_yaml_formatting_and_scalar_forms_are_semantically_equivalent(self) -> None:
        original = self.workflow_path.read_text(encoding="utf-8")
        variants = (
            original.replace("'on':", "on:", 1),
            "# reordered and reformatted\n"
            + __import__("yaml").safe_dump(self.workflow, sort_keys=True),
            original.replace(
                "tags: ghcr.io/cwimmer/devcontainer:opencode2",
                "tags: |\n            ghcr.io/cwimmer/devcontainer:opencode2",
                1,
            ),
            original.replace(
                "platforms: linux/amd64,linux/arm64",
                "platforms: >-\n            linux/amd64,\n            linux/arm64",
                1,
            ),
        )
        for source in variants:
            with (
                self.subTest(source=source[:70]),
                tempfile.TemporaryDirectory() as temporary,
            ):
                path = Path(temporary) / "workflow.yaml"
                path.write_text(source, encoding="utf-8")
                workflow = load_workflow(path)
                check_v2_workflow(workflow)
                check_existing_lanes(workflow)

    def test_yaml_boolean_resolution_is_local_and_false_defaults_are_literal(
        self,
    ) -> None:
        import yaml

        before = yaml.safe_load("on: false")
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "workflow.yaml"
            path.write_text("on: false\n", encoding="utf-8")
            self.assertIs(load_workflow(path)["on"], False)
        self.assertEqual(yaml.safe_load("on: false"), before)

        for value in (False, " false ", "FaLsE"):
            with self.subTest(value=value):
                workflow = copy.deepcopy(self.workflow)
                self.step_by_id(workflow, "build_opencode2_native")["with"]["push"] = (
                    value
                )
                check_v2_workflow(workflow)
        for value in (False, " false ", "FaLsE"):
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "publish_opencode2")["with"]["push"] = value
            self.assert_contract_error(workflow, "v2", "push")
        for value in (True, "true", None, 0, 1, "no", "${{ false }}"):
            with self.subTest(value=value):
                workflow = copy.deepcopy(self.workflow)
                self.step_by_id(workflow, "build_opencode2_native")["with"]["push"] = (
                    value
                )
                self.assert_contract_error(workflow, "v2", "push")

        for value in (False, " false ", "FALSE"):
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "verify_opencode2")["continue-on-error"] = value
            check_v2_workflow(workflow)

        for false_scalar in ("false", "' false '", '"FaLsE"'):
            workflow = copy.deepcopy(self.workflow)
            native = self.step_by_id(workflow, "build_opencode2_native")
            native["with"]["push"] = yaml.safe_load(f"value: {false_scalar}")["value"]
            self.step_by_id(workflow, "verify_opencode2")["continue-on-error"] = (
                yaml.safe_load(f"value: {false_scalar}")["value"]
            )
            source = yaml.safe_dump(workflow, sort_keys=False)
            with (
                self.subTest(false_scalar=false_scalar),
                tempfile.TemporaryDirectory() as temporary,
            ):
                path = Path(temporary) / "workflow.yaml"
                path.write_text(source, encoding="utf-8")
                check_v2_workflow(load_workflow(path))

    def test_missing_required_and_optional_boolean_fields_differ(self) -> None:
        workflow = copy.deepcopy(self.workflow)
        del self.step_by_id(workflow, "build_opencode2_native")["with"]["load"]
        self.assert_contract_error(workflow, "v2", "load")

        workflow = copy.deepcopy(self.workflow)
        del self.step_by_id(workflow, "build_opencode2_native")["with"]["pull"]
        self.assert_contract_error(workflow, "v2", "pull")

        workflow = copy.deepcopy(self.workflow)
        workflow["jobs"]["build"]["steps"].append(
            {
                "id": "verify_opencode2",
                "run": "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2",
            }
        )
        with self.assertRaisesRegex(ValueError, "verify_opencode2.*duplicate"):
            check_v2_workflow(workflow)

        workflow = copy.deepcopy(self.workflow)
        self.step_by_id(workflow, "build_opencode2_native")["with"].pop("push", None)
        check_v2_workflow(workflow)

        workflow = copy.deepcopy(self.workflow)
        self.step_by_id(workflow, "build_opencode2_native")["with"]["push"] = " false "
        check_v2_workflow(workflow)

        workflow = copy.deepcopy(self.workflow)
        self.step_by_id(workflow, "build_opencode2_native")["with"]["push"] = True
        self.assert_contract_error(workflow, "v2", "push")

        for value in (None, 0, 1, "no", "${{ false }}"):
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "build_opencode2_native")["with"]["push"] = value
            self.assert_contract_error(workflow, "v2", "push")

        workflow = copy.deepcopy(self.workflow)
        self.step_by_id(workflow, "verify_opencode2")["continue-on-error"] = True
        self.assert_contract_error(workflow, "v2", "continue-on-error")

        workflow = copy.deepcopy(self.workflow)
        self.step_by_id(workflow, "verify_opencode2").pop("continue-on-error", None)
        check_v2_workflow(workflow)

    def test_verifier_command_subset_and_exact_argv(self) -> None:
        import yaml

        expected = [
            "sh",
            "scripts/verify-opencode2.sh",
            "ghcr.io/cwimmer/devcontainer:opencode2",
        ]
        positive = (
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2",
            "sh 'scripts/verify-opencode2.sh' \"ghcr.io/cwimmer/devcontainer:opencode2\"",
            "sh scripts/verify-opencode2.sh \\\n                ghcr.io/cwimmer/devcontainer:opencode2",
            "\n\nsh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2\n\n",
            "sh scripts/verify-opencode2.sh\\\n    ghcr.io/cwimmer/devcontainer:opencode2",
            "sh scripts/verify-opencode2.sh \\\n                ghcr.io/cwimmer/devcontainer:opencode2",
            yaml.safe_load(
                "run: >-\n  sh scripts/verify-opencode2.sh\n  ghcr.io/cwimmer/devcontainer:opencode2"
            )["run"],
            yaml.safe_load(
                "run: |\n  sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2"
            )["run"],
        )
        for command in positive:
            with self.subTest(command=command):
                self.assertEqual(
                    verifier_argv(command, "jobs.build.steps[verify_opencode2].run"),
                    expected,
                )

        negative_command_forms = (
            "sh scripts/verify-opencode2.sh\nghcr.io/cwimmer/devcontainer:opencode2",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2; true",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2\ntrue",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2 && true",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2 | cat",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2 > /tmp/out",
            "sh scripts/verify-opencode2.sh $(echo image)",
            "sh scripts/verify-opencode2.sh `echo image`",
            "sh 'unterminated",
            "sh 'scripts/verify-opencode2.sh \\\n                ghcr.io/cwimmer/devcontainer:opencode2'",
        )
        for command in negative_command_forms:
            with (
                self.subTest(command=command),
                self.assertRaisesRegex(
                    ValueError, "jobs.build.steps\\[verify_opencode2\\].run.*command"
                ),
            ):
                verifier_argv(command, "jobs.build.steps[verify_opencode2].run")

        for command in (
            "bash scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2",
            "sh scripts/other.sh ghcr.io/cwimmer/devcontainer:opencode2",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:wrong",
            "sh scripts/verify-opencode2.sh",
            "sh scripts/verify-opencode2.sh ghcr.io/cwimmer/devcontainer:opencode2 extra",
        ):
            with (
                self.subTest(command=command),
                self.assertRaisesRegex(ValueError, "argument vector"),
            ):
                verifier_argv(command, "jobs.build.steps[verify_opencode2].run")

    def test_cli_reports_contextual_errors_and_preserves_spaced_paths(self) -> None:
        with tempfile.TemporaryDirectory(prefix="workflow assertions ") as temporary:
            path = Path(temporary) / "image workflow.yaml"
            workflow = copy.deepcopy(self.workflow)
            self.step_by_id(workflow, "verify_opencode2")["timeout-minutes"] = 19
            import yaml

            path.write_text(yaml.safe_dump(workflow, sort_keys=False), encoding="utf-8")
            result = self.invoke(path, "v2")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("verify_opencode2", result.stderr)
        self.assertIn("timeout-minutes", result.stderr)

    def step_by_id(self, workflow: dict, step_id: str) -> dict:
        return next(
            step
            for step in workflow["jobs"]["build"]["steps"]
            if step.get("id") == step_id
        )

    def assert_contract_error(
        self, workflow: dict, contract: str, expected: str
    ) -> None:
        check = check_v2_workflow if contract == "v2" else check_existing_lanes
        with self.assertRaisesRegex(ValueError, expected):
            check(workflow)


if __name__ == "__main__":
    unittest.main()
