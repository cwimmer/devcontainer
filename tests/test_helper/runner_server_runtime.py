"""Verify a Runner.Server release and its bounded loopback startup."""

import http.client
import io
import json
import os
import re
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def read_connection_data(port: int, deadline: float) -> bool:
    """Read only the loopback response, within the request's absolute deadline."""
    if not 0 < port < 65536:
        return False
    deadline = min(deadline, time.monotonic() + 2)
    try:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return False
        with socket.create_connection(("127.0.0.1", port), timeout=remaining) as conn:
            conn.settimeout(max(0.001, deadline - time.monotonic()))
            conn.sendall(
                b"GET /_apis/ConnectionData HTTP/1.1\r\n"
                b"Host: 127.0.0.1\r\nConnection: close\r\n\r\n"
            )
            conn.setblocking(False)
            content = bytearray()
            while len(content) <= 1_048_576:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not select.select([conn], [], [], remaining)[0]:
                    return False
                chunk = conn.recv(min(65536, 1_048_577 - len(content)))
                if not chunk:
                    break
                content.extend(chunk)
            if len(content) > 1_048_576:
                return False

        header, separator, _ = bytes(content).partition(b"\r\n\r\n")
        if not separator:
            return False
        lines = header.split(b"\r\n")
        if not re.fullmatch(
            rb"HTTP/1\.[01] 200(?: [\t\x20-\x7e\x80-\xff]*)?", lines[0]
        ):
            return False
        for line in lines[1:]:
            if not re.fullmatch(
                rb"[!#$%&'*+\-.^_`|~0-9A-Za-z]+:[\t\x20-\x7e\x80-\xff]*", line
            ):
                return False

        class BufferSocket:
            def makefile(self, *args, **kwargs):
                return io.BytesIO(content)

        response = http.client.HTTPResponse(BufferSocket())
        response.begin()
        if response.status != 200:
            return False
        lengths = response.headers.get_all("Content-Length", [])
        if lengths and (len(lengths) != 1 or not re.fullmatch(r"[0-9]+", lengths[0])):
            return False
        encodings = response.headers.get_all("Transfer-Encoding", [])
        if encodings and (len(encodings) != 1 or encodings[0].lower() != "chunked"):
            return False
        if lengths and encodings:
            return False
        data = json.loads(response.read())
        return (
            isinstance(data, dict)
            and bool(data.get("instanceId"))
            and isinstance(data.get("locationServiceData"), dict)
            and isinstance(data["locationServiceData"].get("serviceDefinitions"), list)
        )
    except (OSError, ValueError, http.client.HTTPException):
        return False


def verify_release(install_dir: Path, version: str, runtime_arch: str) -> None:
    if runtime_arch not in ("x64", "arm64"):
        raise ValueError("unsupported runtime architecture")
    for name in (
        "Runner.Server",
        "Runner.Server.dll",
        "Runner.Server.runtimeconfig.json",
        "System.Private.CoreLib.dll",
        "libcoreclr.so",
        "libhostfxr.so",
        "libhostpolicy.so",
    ):
        if not (install_dir / name).is_file():
            raise ValueError(f"missing {name}")
    if not os.access(install_dir / "Runner.Server", os.X_OK):
        raise ValueError("Runner.Server is not executable")
    try:
        manifest = json.loads((install_dir / "Runner.Server.deps.json").read_text())
        libraries = manifest["libraries"]
        matches = [key for key in libraries if key.startswith("Runner.Server/")]
        target = manifest["runtimeTarget"]["name"]
        if (
            matches != [f"Runner.Server/{version}"]
            or libraries[matches[0]]["type"] != "project"
            or not target.startswith(".NETCoreApp,Version=")
            or not target.endswith(f"/linux-{runtime_arch}")
        ):
            raise ValueError("release version or architecture mismatch")
    except (
        OSError,
        TypeError,
        KeyError,
        AttributeError,
        json.JSONDecodeError,
    ) as error:
        raise ValueError("invalid Runner.Server dependency manifest") from error


def smoke_server(executable: str) -> None:
    with tempfile.TemporaryDirectory(prefix="runner-server-smoke-") as directory:
        env = os.environ.copy()
        env.update(
            HOME=directory,
            XDG_DATA_HOME=f"{directory}/data",
            XDG_CACHE_HOME=f"{directory}/cache",
            TMPDIR=directory,
        )
        log_path = Path(directory) / "startup.log"
        error = None
        with log_path.open("w+") as log:
            try:
                process = subprocess.Popen(
                    [executable, "--urls", "http://127.0.0.1:0"],
                    cwd=directory,
                    env=env,
                    stdout=log,
                    stderr=subprocess.STDOUT,
                )
            except OSError as exc:
                raise RuntimeError(f"Runner.Server startup failed: {exc}") from exc
            try:
                deadline = time.monotonic() + 30
                while time.monotonic() < deadline:
                    if process.poll() is not None:
                        raise RuntimeError("Runner.Server exited during startup")
                    log.flush()
                    log.seek(0)
                    match = re.search(
                        r"Now listening on:\s*http://127\.0\.0\.1:(\d+)",
                        log.read(),
                    )
                    if match:
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            break
                        if read_connection_data(int(match.group(1)), deadline):
                            if process.poll() is not None:
                                raise RuntimeError(
                                    "Runner.Server exited after readiness"
                                )
                            break
                    time.sleep(min(0.1, max(0, deadline - time.monotonic())))
                else:
                    raise RuntimeError("Runner.Server readiness timed out")
                if time.monotonic() >= deadline:
                    raise RuntimeError("Runner.Server readiness timed out")
            except (RuntimeError, OSError) as exc:
                error = exc
            finally:
                if process.poll() is None:
                    process.terminate()
                elif error is None:
                    error = RuntimeError("Runner.Server exited after readiness")
                try:
                    returncode = process.wait(timeout=5)
                    if error is None and returncode not in (0, -signal.SIGTERM):
                        error = RuntimeError(
                            f"Runner.Server exited with status {returncode}"
                        )
                except subprocess.TimeoutExpired:
                    process.kill()
                    error = RuntimeError(
                        f"Runner.Server ignored termination; forced kill (previous error: {error})"
                    )
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        error = RuntimeError("Runner.Server could not be reaped")
                log.flush()
                log.seek(0)
                output = log.read()
            if error:
                raise RuntimeError(
                    f"Runner.Server startup failed: {error}\n{output}"
                ) from error


def main() -> int:
    try:
        if len(sys.argv) != 3:
            raise ValueError("expected version and runtime architecture")
        install = Path("/opt/runner-server")
        verify_release(install, sys.argv[1], sys.argv[2])
        command = shutil.which("Runner.Server")
        if (
            command is None
            or Path(command).resolve() != (install / "Runner.Server").resolve()
        ):
            raise ValueError("Runner.Server PATH does not resolve to installed apphost")
        smoke_server(command)
    except (ValueError, RuntimeError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
