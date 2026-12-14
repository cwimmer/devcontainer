"""Offline tests for Runner.Server package and startup verification."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).parent / "test_helper"))
from runner_server_runtime import main, smoke_server, verify_release


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name in (
            "Runner.Server",
            "Runner.Server.dll",
            "Runner.Server.runtimeconfig.json",
        ):
            (self.root / name).write_text("{}")
        (self.root / "Runner.Server").chmod(0o755)

    def manifest(self, version="3.14.0", arch="x64"):
        (self.root / "Runner.Server.deps.json").write_text(
            json.dumps(
                {
                    "libraries": {f"Runner.Server/{version}": {"type": "project"}},
                    "runtimeTarget": {"name": f".NETCoreApp,Version=v8.0/linux-{arch}"},
                }
            )
        )

    def test_manifest_accepts_both_architectures_and_changed_pins(self):
        for version in ("3.14.0", "9.8.7"):
            for arch in ("x64", "arm64"):
                self.manifest(version, arch)
                verify_release(self.root, version, arch)

    def test_manifest_rejects_wrong_version_architecture_and_incomplete_layout(self):
        self.manifest()
        for version, arch in (("9.8.7", "x64"), ("3.14.0", "arm64")):
            with self.assertRaises(ValueError):
                verify_release(self.root, version, arch)
        (self.root / "Runner.Server.deps.json").write_text("not json")
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")
        self.manifest()
        (self.root / "Runner.Server.dll").unlink()
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")

    def test_manifest_rejects_missing_apphost(self):
        (self.root / "Runner.Server").unlink()
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")

    def test_manifest_rejects_duplicate_nonproject_and_nonexecutable(self):
        self.manifest()
        path = self.root / "Runner.Server.deps.json"
        data = json.loads(path.read_text())
        data["libraries"]["Runner.Server/9.9.9"] = {"type": "project"}
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")
        self.manifest()
        data = json.loads(path.read_text())
        data["libraries"]["Runner.Server/3.14.0"]["type"] = "package"
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")
        self.manifest()
        (self.root / "Runner.Server").chmod(0o644)
        with self.assertRaises(ValueError):
            verify_release(self.root, "3.14.0", "x64")

    def test_cli_requires_path_to_installed_apphost(self):
        with (
            patch("sys.argv", ["helper", "3.14.0", "x64"]),
            patch("runner_server_runtime.verify_release"),
            patch("runner_server_runtime.shutil.which", return_value="/bin/false"),
            patch("runner_server_runtime.smoke_server") as smoke,
        ):
            self.assertEqual(main(), 1)
            smoke.assert_not_called()


class StartupTests(unittest.TestCase):
    def test_smoke_bounds_early_exit(self):
        with self.assertRaisesRegex(RuntimeError, "startup"):
            smoke_server("/bin/false")

    def test_smoke_uses_isolated_home_and_reaps_on_success(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "server"
            path.write_text(
                "#!/usr/bin/env python3\n"
                "import http.server, json, os\n"
                "assert os.getcwd() == os.environ['HOME']\n"
                "assert os.environ['XDG_DATA_HOME'].startswith(os.environ['HOME'])\n"
                "class H(http.server.BaseHTTPRequestHandler):\n"
                " def do_GET(self):\n"
                "  assert self.path == '/_apis/ConnectionData'\n"
                "  self.send_response(200); self.end_headers()\n"
                "  self.wfile.write(json.dumps({'instanceId':'x','locationServiceData':{'serviceDefinitions':[]}}).encode())\n"
                "server=http.server.HTTPServer(('127.0.0.1',0),H)\n"
                "print('Now listening on: http://127.0.0.1:'+str(server.server_port),flush=True)\n"
                "server.serve_forever()\n"
            )
            path.chmod(0o755)
            with patch.dict(os.environ, {"http_proxy": "http://invalid:1"}):
                smoke_server(str(path))

    def test_smoke_bounds_timeout_and_forced_cleanup(self):
        process = MagicMock()
        process.poll.return_value = None
        process.wait.side_effect = [
            subprocess.TimeoutExpired("server", 5),
            0,
        ]
        with (
            patch("runner_server_runtime.subprocess.Popen", return_value=process),
            patch("runner_server_runtime.time.monotonic", side_effect=[0, 31, 31]),
            self.assertRaisesRegex(RuntimeError, "timed out"),
        ):
            smoke_server("server")
        process.terminate.assert_called_once()
        process.kill.assert_called_once()
        self.assertEqual(process.wait.call_count, 2)

    def test_smoke_rejects_malformed_http_response(self):
        process = MagicMock()
        process.poll.return_value = None

        def start(*args, **kwargs):
            kwargs["stdout"].write("Now listening on: http://127.0.0.1:54321\n")
            kwargs["stdout"].flush()
            return process

        response = MagicMock()
        response.status = 200
        response.__enter__.return_value = response
        response.read.return_value = b'{"instanceId":"x"}'
        opener = MagicMock()
        opener.open.return_value = response
        with (
            patch("runner_server_runtime.subprocess.Popen", side_effect=start),
            patch(
                "runner_server_runtime.urllib.request.build_opener", return_value=opener
            ),
            patch(
                "runner_server_runtime.time.monotonic", side_effect=[0, 1, 2, 31, 31]
            ),
            patch("runner_server_runtime.time.sleep"),
            self.assertRaisesRegex(RuntimeError, "timed out"),
        ):
            smoke_server("server")
        self.assertEqual(
            opener.open.call_args.args[0],
            "http://127.0.0.1:54321/_apis/ConnectionData",
        )
        self.assertLessEqual(opener.open.call_args.kwargs["timeout"], 2)
        process.terminate.assert_called_once()
