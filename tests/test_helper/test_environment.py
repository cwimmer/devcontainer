"""Explicit setup and offline verification of pinned host test dependencies."""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
IMAGE_SETUP_ROOT = Path("/usr/local/share/devcontainer-test-setup")


def require_supported_python(version: tuple[int, ...]) -> None:
    if version < (3, 10):
        raise ValueError(
            "Python 3.10+ required; run make setup_tests with newer Python"
        )


def check_prerequisites(image_root: Path = IMAGE_SETUP_ROOT) -> None:
    require_supported_python(tuple(sys.version_info))
    for command in ("bash", "git", "make", "jq", "sed", "cp", "pre-commit"):
        if not shutil.which(command):
            raise ValueError(f"{command} required in the development container")
    try:
        import ensurepip  # noqa: F401
        import venv  # noqa: F401
    except ImportError as error:
        raise ValueError("Python venv and ensurepip are required") from error
    commands = (
        (["bash", "-c", 'printf "%s" "${BASH_VERSINFO[0]}"'], "bash"),
        (["make", "--version"], "GNU Make"),
        (["sed", "--version"], "GNU sed"),
        (["cp", "--version"], "GNU coreutils"),
        (["pre-commit", "--version"], "pre-commit"),
    )
    output = {}
    for argv, name in commands:
        result = subprocess.run(argv, check=True, capture_output=True, text=True)
        output[name] = result.stdout.strip()
    if int(output["bash"]) < 4:
        raise ValueError("Bash 4+ required")
    for name in ("GNU Make", "GNU sed", "GNU coreutils"):
        if name not in output[name]:
            raise ValueError(f"{name} required")
    if output["pre-commit"] != "pre-commit 4.7.0":
        raise ValueError("pre-commit 4.7.0 required")
    required = (
        "Dockerfile",
        "tests/requirements.txt",
        "tests/test_helper/test_environment.py",
    )
    if not all((image_root / name).is_file() for name in required) or set(
        _image_tools(image_root, image_root)
    ) != {"bats", "bats-support", "bats-assert"}:
        raise ValueError(
            "image setup is missing or invalid; rebuild after the updated "
            "published base is available"
        )


def _check_helper(library: Path, version: str) -> None:
    if not (library / "load.bash").is_file():
        raise ValueError(f"missing {library.name}/load.bash")
    git_env = {
        key: value for key, value in os.environ.items() if not key.startswith("GIT_")
    }
    commits = [
        subprocess.run(
            ["git", "-C", str(library), "rev-parse", "--verify", reference],
            check=True,
            capture_output=True,
            text=True,
            env=git_env,
        ).stdout.strip()
        for reference in ("HEAD", f"refs/tags/v{version}^{{commit}}")
    ]
    if commits[0] != commits[1]:
        raise ValueError(f"{library.name} version differs")
    subprocess.run(
        ["git", "-C", str(library), "diff", "--quiet", "HEAD", "--"],
        check=True,
        capture_output=True,
        env=git_env,
    )


def _check_tools(location: Path, pins: dict[str, str]) -> None:
    bats = location / "bats/bin/bats"
    if not bats.is_file():
        raise ValueError("missing bats/bin/bats")
    version = subprocess.run(
        [str(bats), "--version"], check=True, capture_output=True, text=True
    ).stdout.strip()
    if version != f"Bats {pins['BATS_VERSION']}":
        raise ValueError("BATS version differs")
    for name, pin in (
        ("bats-support", "BATS_SUPPORT_VERSION"),
        ("bats-assert", "BATS_ASSERT_VERSION"),
    ):
        _check_helper(location / name, pins[pin])


def _image_tools(repo: Path, image_root: Path) -> dict[str, Path]:
    try:
        image_pins = dependency_pins(image_root)
        pins = dependency_pins(repo)
    except (OSError, ValueError):
        return {}
    tools = {}
    for name, pin in (
        ("bats", "BATS_VERSION"),
        ("bats-support", "BATS_SUPPORT_VERSION"),
        ("bats-assert", "BATS_ASSERT_VERSION"),
    ):
        if pins[pin] != image_pins[pin]:
            continue
        path = image_root / "tools" / name
        try:
            if name == "bats":
                if not (path / "bin/bats").is_file():
                    continue
                output = subprocess.run(
                    [str(path / "bin/bats"), "--version"],
                    check=True,
                    capture_output=True,
                    text=True,
                ).stdout.strip()
                if output != f"Bats {pins[pin]}":
                    continue
            else:
                _check_helper(path, pins[pin])
        except (OSError, ValueError, subprocess.CalledProcessError):
            continue
        tools[name] = path.resolve()
    return tools


def dependency_pins(repo: Path) -> dict[str, str]:
    contents = (repo / "Dockerfile").read_text()
    pins = {}
    for name in ("BATS_VERSION", "BATS_SUPPORT_VERSION", "BATS_ASSERT_VERSION"):
        matches = re.findall(rf"^ARG {name}=(.*)$", contents, re.MULTILINE)
        if len(matches) != 1 or not re.fullmatch(r"\d+\.\d+\.\d+", matches[0]):
            raise ValueError(f"expected exactly one numeric {name} pin")
        pins[name] = matches[0]
    return pins


def _identity(repo: Path) -> dict:
    return {
        "schema": 1,
        "pins": dependency_pins(repo),
        "requirements": (repo / "tests/requirements.txt").read_text(),
        "python": str(Path(getattr(sys, "_base_executable", sys.executable)).resolve()),
        "version": list(sys.version_info[:3]),
        "system": platform.system(),
        "machine": platform.machine(),
    }


def environment_path(repo: Path, cache_root: Path) -> Path:
    fingerprint = hashlib.sha256(
        json.dumps(_identity(repo), sort_keys=True).encode()
    ).hexdigest()
    return cache_root / fingerprint


def _requirements(repo: Path) -> dict[str, str]:
    return dict(
        line.strip().split("==", 1)
        for line in (repo / "tests/requirements.txt").read_text().splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )


def check_environment(repo: Path, cache_root: Path) -> Path:
    location = environment_path(repo, cache_root)
    try:
        if location.is_symlink():
            raise ValueError("cache environment must not be a symlink")
        manifest = json.loads((location / "manifest.json").read_text())
        if manifest != _identity(repo):
            raise ValueError("dependency manifest differs")
        for relative in (
            "venv/bin/python",
            "bats/bin/bats",
            "bats-support/load.bash",
            "bats-assert/load.bash",
        ):
            if not (location / relative).is_file():
                raise ValueError(f"missing {relative}")
        _check_tools(location, dependency_pins(repo))
        versions = subprocess.run(
            [
                str(location / "venv/bin/python"),
                "-c",
                (
                    "import importlib.metadata as m,json,sys;"
                    "print(json.dumps({n:m.version(n) for n in sys.argv[1:]}))"
                ),
                *_requirements(repo),
            ],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        if json.loads(versions) != _requirements(repo):
            raise ValueError("Python dependency versions differ")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise ValueError(
            f"test dependencies unavailable ({error}); run make setup_tests"
        ) from error
    return location


def setup_environment(
    repo: Path, cache_root: Path, image_root: Path | None = IMAGE_SETUP_ROOT
) -> Path:
    require_supported_python(tuple(sys.version_info))
    for command in ("bash", "git", "make", "jq", "pre-commit"):
        if not shutil.which(command):
            raise ValueError(
                f"{command} required; install prerequisites for make setup_tests"
            )
    major = subprocess.run(
        ["bash", "-c", 'printf "%s" "${BASH_VERSINFO[0]}"'],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    if int(major) < 4:
        raise ValueError("Bash 4+ required on PATH for make setup_tests")
    cache_root.mkdir(parents=True, exist_ok=True)
    with (cache_root / ".setup.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            return check_environment(repo, cache_root)
        except ValueError:
            pass
        location = environment_path(repo, cache_root)
        # Only this content-addressed environment is ours to replace.
        if location.is_symlink() or (location.exists() and not location.is_dir()):
            location.unlink()
        elif location.exists():
            shutil.rmtree(location)
        location.mkdir()
        subprocess.run(
            [sys.executable, "-m", "venv", str(location / "venv")], check=True
        )
        subprocess.run(
            [
                str(location / "venv/bin/python"),
                "-m",
                "pip",
                "install",
                "-r",
                str(repo / "tests/requirements.txt"),
            ],
            check=True,
            stdout=sys.stderr,
        )
        pins = dependency_pins(repo)
        image_tools = _image_tools(repo, image_root) if image_root else {}
        for name, pin in (
            ("bats", "BATS_VERSION"),
            ("bats-support", "BATS_SUPPORT_VERSION"),
            ("bats-assert", "BATS_ASSERT_VERSION"),
        ):
            if name in image_tools:
                (location / name).symlink_to(
                    image_tools[name], target_is_directory=True
                )
                continue
            project = "bats-core" if name == "bats" else name
            subprocess.run(
                [
                    "git",
                    "clone",
                    "--quiet",
                    "--depth",
                    "1",
                    "--branch",
                    f"v{pins[pin]}",
                    f"https://github.com/bats-core/{project}.git",
                    str(location / name),
                ],
                check=True,
                stdout=sys.stderr,
                env={
                    key: value
                    for key, value in os.environ.items()
                    if not key.startswith("GIT_")
                },
            )
        manifest = location / "manifest.json"
        manifest.write_text(json.dumps(_identity(repo), sort_keys=True))
        try:
            return check_environment(repo, cache_root)
        except (ValueError, OSError):
            manifest.unlink(missing_ok=True)
            raise


def main(arguments: list[str]) -> int:
    default_cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    cache = (
        Path(
            os.environ.get("DEVCONTAINER_TEST_CACHE")
            or default_cache / "devcontainer-tests"
        )
        .expanduser()
        .resolve()
    )
    if arguments == ["setup"]:
        print(setup_environment(REPO, cache))
    elif arguments == ["check"]:
        print(check_environment(REPO, cache))
    elif arguments == ["path"]:
        print(environment_path(REPO, cache))
    elif arguments == ["prerequisites"]:
        check_prerequisites()
    else:
        raise ValueError("usage: test_environment.py {setup|check|path|prerequisites}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv[1:]))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"test environment: {error}", file=sys.stderr)
        raise SystemExit(1) from None
