"""Verify a Runner.Server release and its bounded loopback startup."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path


def verify_release(install_dir: Path, version: str, runtime_arch: str) -> None:
    if runtime_arch not in ("x64", "arm64"):
        raise ValueError("unsupported runtime architecture")
    for name in (
        "Runner.Server",
        "Runner.Server.dll",
        "Runner.Server.runtimeconfig.json",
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
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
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
                        url = f"http://127.0.0.1:{match.group(1)}/_apis/ConnectionData"
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            break
                        try:
                            with opener.open(
                                url, timeout=min(2, remaining)
                            ) as response:
                                data = json.load(response)
                                if (
                                    response.status == 200
                                    and isinstance(data, dict)
                                    and data.get("instanceId")
                                    and isinstance(
                                        data.get("locationServiceData"), dict
                                    )
                                    and isinstance(
                                        data["locationServiceData"].get(
                                            "serviceDefinitions"
                                        ),
                                        list,
                                    )
                                ):
                                    break
                        except (OSError, ValueError, urllib.error.URLError):
                            pass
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
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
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
