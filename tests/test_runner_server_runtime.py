"""Offline tests for Runner.Server package and startup verification."""

import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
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
            "System.Private.CoreLib.dll",
            "libcoreclr.so",
            "libhostfxr.so",
            "libhostpolicy.so",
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

    def test_manifest_rejects_missing_self_contained_runtime(self):
        self.manifest()
        (self.root / "libhostpolicy.so").unlink()
        with self.assertRaisesRegex(ValueError, "libhostpolicy"):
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

        with (
            patch("runner_server_runtime.subprocess.Popen", side_effect=start),
            patch(
                "runner_server_runtime.read_connection_data", return_value=False
            ) as probe,
            patch(
                "runner_server_runtime.time.monotonic", side_effect=[0, 1, 2, 31, 31]
            ),
            patch("runner_server_runtime.time.sleep"),
            self.assertRaisesRegex(RuntimeError, "(?s)timed out.*Now listening on:"),
        ):
            smoke_server("server")
        self.assertEqual(probe.call_args.args[0], 54321)
        process.terminate.assert_called_once()

    def test_ready_server_ignoring_termination_is_failure_with_logs(self):
        process = MagicMock()
        process.poll.return_value = None
        process.wait.side_effect = [subprocess.TimeoutExpired("server", 5), 0]

        def start(*args, **kwargs):
            kwargs["stdout"].write("Now listening on: http://127.0.0.1:54321\n")
            kwargs["stdout"].flush()
            return process

        with (
            patch("runner_server_runtime.subprocess.Popen", side_effect=start),
            patch("runner_server_runtime.read_connection_data", return_value=True),
            self.assertRaisesRegex(RuntimeError, "Now listening on:"),
        ):
            smoke_server("server")
        process.kill.assert_called_once()

    def test_server_exiting_after_readiness_is_failure_with_logs(self):
        process = MagicMock()
        process.poll.side_effect = [None, 1, 1]

        def start(*args, **kwargs):
            kwargs["stdout"].write("Now listening on: http://127.0.0.1:54321\n")
            kwargs["stdout"].flush()
            return process

        with (
            patch("runner_server_runtime.subprocess.Popen", side_effect=start),
            patch("runner_server_runtime.read_connection_data", return_value=True),
            self.assertRaisesRegex(RuntimeError, "(?s)exited.*Now listening on:"),
        ):
            smoke_server("server")

    def test_server_nonzero_exit_during_cleanup_is_failure_with_logs(self):
        process = MagicMock()
        process.poll.return_value = None
        process.wait.return_value = 1

        def start(*args, **kwargs):
            kwargs["stdout"].write("Now listening on: http://127.0.0.1:54321\n")
            kwargs["stdout"].flush()
            return process

        with (
            patch("runner_server_runtime.subprocess.Popen", side_effect=start),
            patch("runner_server_runtime.read_connection_data", return_value=True),
            self.assertRaisesRegex(RuntimeError, "(?s)exit.*Now listening on:"),
        ):
            smoke_server("server")

    def test_http_probe_has_absolute_deadline_and_rejects_redirects(self):
        import runner_server_runtime as helper

        def serve(payload, trickle=False):
            listener = socket.socket()
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            port = listener.getsockname()[1]

            def worker():
                try:
                    with listener, listener.accept()[0] as connection:
                        connection.recv(4096)
                        for byte in payload:
                            connection.sendall(bytes([byte]))
                            if trickle:
                                time.sleep(0.02)
                except OSError:
                    pass

            thread = threading.Thread(target=worker, daemon=True)
            thread.start()
            return port, thread

        port, thread = serve(
            b"HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n" + b"x" * 1000, True
        )
        started = time.monotonic()
        self.assertFalse(helper.read_connection_data(port, started + 0.25))
        self.assertLess(time.monotonic() - started, 1.0)
        thread.join(1)
        port, thread = serve(
            b"HTTP/1.1 302 Found\r\nLocation: http://example.com/\r\nContent-Length: 0\r\n\r\n"
        )
        self.assertFalse(helper.read_connection_data(port, time.monotonic() + 2))
        thread.join(1)
        body = b'{"instanceId":"x","locationServiceData":{"serviceDefinitions":[]}}'
        port, thread = serve(b"HTTP/1.1 200 OK\r\nContent-Length : 71\r\n\r\n" + body)
        self.assertFalse(helper.read_connection_data(port, time.monotonic() + 2))
        thread.join(1)
        port, thread = serve(
            b"HTTP/1.1 100 Continue\r\n\r\n"
            b"HTTP/1.1 200 OK\r\nContent-Length : 71\r\n\r\n" + body
        )
        self.assertFalse(helper.read_connection_data(port, time.monotonic() + 2))
        thread.join(1)
        port, thread = serve(b"not an HTTP status line\r\n\r\n")
        self.assertFalse(helper.read_connection_data(port, time.monotonic() + 2))
        thread.join(1)
        port, thread = serve(
            b"HTTP/1.1 200 OK\r\nContent-Length: garbage\r\n\r\n" + body
        )
        self.assertFalse(helper.read_connection_data(port, time.monotonic() + 2))
        thread.join(1)
