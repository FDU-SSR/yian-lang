"""Cold bootstrap and transactionally install the complete native toolchain."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import uuid
from pathlib import Path
from typing import Any

SCRIPTS_ROOT = Path(__file__).resolve().parents[1]
if str(SCRIPTS_ROOT) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_ROOT))

from _toolchain.identity import (  # noqa: E402
    component_source_sha256,
    dump_build_info,
    file_sha256,
    resources_source_sha256,
    tool_build_info,
    tree_sha256,
)
from _toolchain.bootstrap_anx import (  # noqa: E402
    BootstrapError,
    build_recipe,
    compiler_arguments,
)


class ColdInstallError(Exception):
    """The cold build could not produce a complete, safe installation."""


class InterruptedBuild(ColdInstallError):
    """A handled termination signal interrupted the cold build."""


def _parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path, help=argparse.SUPPRESS)
    parser.add_argument("--prefix", required=True, type=Path)
    return parser.parse_args(argv)


def _resolve_executable(path: Path) -> Path:
    raw = str(path)
    resolved = shutil.which(raw)
    if resolved is None:
        raise ColdInstallError(f"required executable was not found: {raw}")
    candidate = Path(resolved).resolve()
    if not candidate.is_file() or not os.access(candidate, os.X_OK):
        raise ColdInstallError(f"required executable is not executable: {candidate}")
    return candidate


def _version_major(output: str) -> int | None:
    match = re.search(r"(?<!\d)(\d+)\.(?:\d+|x)", output)
    return int(match.group(1)) if match else None


def _preflight(python: Path) -> dict[str, dict[str, str]]:
    check = (
        "import sys, llvmlite, llvmlite.binding as llvm; "
        "sys.exit(0 if sys.version_info >= (3, 12) and "
        "tuple(map(int, llvmlite.__version__.split('.')[:2])) >= (0, 49) and "
        "llvm.llvm_version_info[0] == 22 else 1)"
    )
    python_check = subprocess.run(
        [str(python), "-c", check], check=False, capture_output=True, text=True
    )
    if python_check.returncode != 0:
        raise ColdInstallError(
            "cold bootstrap requires Python 3.12+, llvmlite 0.49+, and bundled LLVM 22"
        )

    tools: dict[str, dict[str, str]] = {}
    for name in ("llvm-config", "clang", "llvm-ar"):
        executable = _resolve_executable(Path(name))
        version_flag = "--version" if name != "llvm-config" else "--version"
        completed = subprocess.run(
            [str(executable), version_flag], check=False, capture_output=True, text=True
        )
        version = f"{completed.stdout}\n{completed.stderr}".strip()
        if completed.returncode != 0 or _version_major(version) != 22:
            raise ColdInstallError(f"{name} must be LLVM 22; found {version or 'no version output'}")
        tools[name] = {"path": str(executable), "version": version, "sha256": file_sha256(executable)}
    return tools


def _record_command(path: Path, *, label: str, argv: list[str], cwd: Path, code: int) -> None:
    event = {
        "time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "label": label,
        "argv": argv,
        "cwd": str(cwd),
        "exit_code": code,
    }
    with path.open("a", encoding="utf-8") as stream:
        stream.write(json.dumps(event, ensure_ascii=False) + "\n")


def _run(
    argv: list[str],
    *,
    cwd: Path,
    environment: dict[str, str],
    journal: Path,
    label: str,
) -> None:
    completed = subprocess.run(argv, cwd=cwd, env=environment, check=False)
    _record_command(journal, label=label, argv=argv, cwd=cwd, code=completed.returncode)
    if completed.returncode != 0:
        raise ColdInstallError(f"{label} failed with exit code {completed.returncode}: {argv!r}")


def _lock(root: Path, prefix: Path):
    lock_root = root / "build" / "toolchain-workflows" / "locks"
    lock_root.mkdir(parents=True, exist_ok=True)
    key = __import__("hashlib").sha256(str(prefix).encode("utf-8")).hexdigest()
    stream = (lock_root / f"{key}.lock").open("a+")
    try:
        fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        stream.close()
        raise ColdInstallError(f"another toolchain operation is using this checkout and prefix: {prefix}")
    return stream


def _source_snapshot(root: Path) -> dict[str, str]:
    return {
        "yianc": component_source_sha256(root, "yianc"),
        "anx": component_source_sha256(root, "anx"),
        "yian-fmt": component_source_sha256(root, "yian-fmt"),
        "yian-lsp": component_source_sha256(root, "yian-lsp"),
        "resources": resources_source_sha256(root),
    }


def _smoke_formatter(formatter: Path, *, cwd: Path, environment: dict[str, str], journal: Path) -> None:
    version = subprocess.run(
        [str(formatter), "--version"], cwd=cwd, env=environment, check=False, capture_output=True, text=True
    )
    _record_command(journal, label="version-yian-fmt", argv=[str(formatter), "--version"], cwd=cwd, code=version.returncode)
    if version.returncode != 0 or not version.stdout.startswith("yian-fmt "):
        raise ColdInstallError(f"staged yian-fmt failed its version check: {formatter}")
    help_check = subprocess.run(
        [str(formatter), "--help"], cwd=cwd, env=environment, check=False, capture_output=True, text=True
    )
    _record_command(journal, label="help-yian-fmt", argv=[str(formatter), "--help"], cwd=cwd, code=help_check.returncode)
    if help_check.returncode != 0 or "Usage: yian-fmt" not in help_check.stdout:
        raise ColdInstallError(f"staged yian-fmt failed its help check: {formatter}")
    source = "fn main(){let (a,b)=(1,2);}\n"
    expected = "fn main() { let (a, b) = (1, 2); }\n"
    smoke = subprocess.run(
        [str(formatter), "--stdin", "--stdin-filepath", "smoke.an"],
        cwd=cwd,
        env=environment,
        input=source,
        check=False,
        capture_output=True,
        text=True,
    )
    _record_command(
        journal,
        label="stdin-yian-fmt",
        argv=[str(formatter), "--stdin", "--stdin-filepath", "smoke.an"],
        cwd=cwd,
        code=smoke.returncode,
    )
    if smoke.returncode != 0 or smoke.stdout != expected or smoke.stderr != "":
        raise ColdInstallError(f"staged yian-fmt failed its stdin smoke check: {formatter}")


def _smoke_lsp(
    lsp: Path,
    *,
    cwd: Path,
    environment: dict[str, str],
    journal: Path,
) -> str:
    version = subprocess.run(
        [str(lsp), "--version"], cwd=cwd, env=environment, check=False, capture_output=True, text=True
    )
    _record_command(journal, label="version-yian-lsp", argv=[str(lsp), "--version"], cwd=cwd, code=version.returncode)
    if version.returncode != 0 or not version.stdout.startswith("yian-lsp "):
        raise ColdInstallError(f"staged yian-lsp failed its version check: {lsp}")

    messages = (
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"processId": None, "capabilities": {}}},
        {"jsonrpc": "2.0", "method": "initialized", "params": {}},
        {"jsonrpc": "2.0", "id": 2, "method": "shutdown", "params": None},
        {"jsonrpc": "2.0", "method": "exit", "params": None},
    )
    request = bytearray()
    for message in messages:
        body = json.dumps(message, separators=(",", ":")).encode("utf-8")
        request.extend(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii"))
        request.extend(body)

    argv = [str(lsp), "--stdio"]
    try:
        handshake = subprocess.run(
            argv,
            cwd=cwd,
            env=environment,
            input=bytes(request),
            check=False,
            capture_output=True,
            timeout=10,
        )
    except subprocess.TimeoutExpired as error:
        _record_command(journal, label="stdio-yian-lsp", argv=argv, cwd=cwd, code=-1)
        raise ColdInstallError(f"staged yian-lsp handshake timed out: {lsp}") from error
    _record_command(
        journal, label="stdio-yian-lsp", argv=argv, cwd=cwd, code=handshake.returncode
    )
    response = handshake.stdout.decode("utf-8", errors="replace")
    if handshake.returncode != 0:
        raise ColdInstallError(f"staged yian-lsp handshake failed with exit code {handshake.returncode}: {lsp}")
    for expected in ("serverInfo", '"id":1', '"id":2'):
        if expected not in response:
            raise ColdInstallError(f"staged yian-lsp handshake response is missing {expected}: {lsp}")
    return version.stdout.rstrip()


def _build(args: argparse.Namespace) -> None:
    root = args.root.resolve()
    python = _resolve_executable(Path("python3"))
    prefix_input = args.prefix
    if prefix_input.is_symlink():
        raise ColdInstallError(f"refusing to use a symlinked installation prefix: {prefix_input}")
    prefix = prefix_input.resolve()
    if prefix.exists() and not prefix.is_dir():
        raise ColdInstallError(f"installation prefix is not a directory: {prefix}")

    tools = _preflight(python)
    lock = _lock(root, prefix)
    try:
        run_root = root / "build" / "toolchain-workflows"
        run_root.mkdir(parents=True, exist_ok=True)
        run_id = f"cold-{time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())}-{os.getpid()}-{uuid.uuid4().hex[:8]}"
        run_dir = run_root / run_id
        run_dir.mkdir()
        stage = run_dir / "stage"
        stage.mkdir()
        journal = run_dir / "commands.jsonl"
        bundle = stage / "bundle"
        binaries = bundle / "bin"
        data = bundle / "share" / "yian"
        binaries.mkdir(parents=True)
        lsp_data = bundle / "share" / "yian-lsp"
        lsp_data.mkdir(parents=True)
        (data / "lib").mkdir(parents=True)
        (data / "runtime").mkdir(parents=True)

        try:
            yianc_recipe = build_recipe(root, root_package="yianc")
            anx_recipe = build_recipe(root, root_package="anx")
        except BootstrapError as error:
            raise ColdInstallError(str(error)) from None

        recipe_dir = stage / "recipes"
        recipe_dir.mkdir()
        yianc_map = recipe_dir / "yianc.json"
        anx_map = recipe_dir / "anx.json"
        yianc_map.write_text(
            json.dumps(yianc_recipe.package_map, indent=2) + "\n", encoding="utf-8"
        )
        anx_map.write_text(
            json.dumps(anx_recipe.package_map, indent=2) + "\n", encoding="utf-8"
        )

        initial_sources = _source_snapshot(root)
        clean_environment = os.environ.copy()
        for variable in ("YIANC", "YIAN_ROOT", "YIAN_FMT", "PYTHONPATH"):
            clean_environment.pop(variable, None)
        build_environment = clean_environment.copy()
        build_environment["YIAN_ROOT"] = str(root / "toolchain")
        build_environment["YIAN_CC"] = tools["clang"]["path"]
        python_environment = build_environment.copy()
        python_environment["PYTHONPATH"] = str(root / "python")

        staged_yianc = binaries / "yianc"
        print("Building raw native yianc with the Python recovery compiler...", flush=True)
        _run(
            [
                str(python),
                "-m",
                "yianc.main",
                *compiler_arguments(yianc_recipe, yianc_map, staged_yianc),
            ],
            cwd=root,
            environment=python_environment,
            journal=journal,
            label="build-yianc-python-recovery",
        )
        if not staged_yianc.is_file() or not os.access(staged_yianc, os.X_OK):
            raise ColdInstallError(f"Python yianc did not create an executable compiler: {staged_yianc}")

        staged_anx = binaries / "anx"
        print("Building raw native anx with the Python recovery compiler...", flush=True)
        _run(
            [
                str(python),
                "-m",
                "yianc.main",
                *compiler_arguments(anx_recipe, anx_map, staged_anx),
            ],
            cwd=root,
            environment=python_environment,
            journal=journal,
            label="build-anx-python-recovery",
        )
        if not staged_anx.is_file() or not os.access(staged_anx, os.X_OK):
            raise ColdInstallError(f"Python recovery compiler did not create an executable anx: {staged_anx}")

        staged_fmt = binaries / "yian-fmt"
        print("Building raw native yian-fmt with the seed anx...", flush=True)
        fmt_environment = build_environment.copy()
        fmt_environment["YIANC"] = str(staged_yianc)
        _run(
            [str(staged_anx), "build", str(root / "toolchain" / "fmt"), "--raw-pointers", "-O2"],
            cwd=root,
            environment=fmt_environment,
            journal=journal,
            label="build-yian-fmt-seed-anx",
        )
        built_fmt = root / "toolchain" / "fmt" / "build" / "app"
        if not built_fmt.is_file() or not os.access(built_fmt, os.X_OK):
            raise ColdInstallError(f"seed anx did not create an executable yian-fmt: {built_fmt}")
        shutil.copy2(built_fmt, staged_fmt)

        staged_lsp = binaries / "yian-lsp"
        print("Building raw native yian-lsp with the seed anx...", flush=True)
        lsp_environment = build_environment.copy()
        lsp_environment["YIANC"] = str(staged_yianc)
        _run(
            [str(staged_anx), "build", str(root / "toolchain" / "lsp"), "--raw-pointers", "-O2"],
            cwd=root,
            environment=lsp_environment,
            journal=journal,
            label="build-yian-lsp-seed-anx",
        )
        built_lsp = root / "toolchain" / "lsp" / "build" / "app"
        if not built_lsp.is_file() or not os.access(built_lsp, os.X_OK):
            raise ColdInstallError(f"seed anx did not create an executable yian-lsp: {built_lsp}")
        shutil.copy2(built_lsp, staged_lsp)

        if _source_snapshot(root) != initial_sources:
            raise ColdInstallError("toolchain source inputs changed during the cold build; refusing publication")

        for command_name in ("yianc", "anx"):
            command = binaries / command_name
            if not command.is_file() or not os.access(command, os.X_OK):
                raise ColdInstallError(f"cold build did not produce executable {command_name}: {command}")
            _run(
                [str(command), "--help"],
                cwd=root,
                environment=clean_environment,
                journal=journal,
                label=f"help-{command_name}",
            )
        _smoke_formatter(staged_fmt, cwd=root, environment=clean_environment, journal=journal)

        shutil.copytree(root / "toolchain" / "lib" / "src", data / "lib" / "src")
        shutil.copy2(root / "toolchain" / "lib" / "package.anx", data / "lib" / "package.anx")
        shutil.copytree(root / "toolchain" / "runtime" / "src", data / "runtime" / "src")
        shutil.copytree(root / "toolchain" / "runtime" / "include", data / "runtime" / "include")
        lsp_runtime_environment = clean_environment.copy()
        lsp_runtime_environment.pop("YIAN_LSP_TRACE_FILE", None)
        lsp_runtime_environment.pop("YIAN_LSP_PROFILE_FILE", None)
        lsp_runtime_environment["YIAN_FMT"] = str(staged_fmt)
        lsp_version = _smoke_lsp(
            staged_lsp,
            cwd=root,
            environment=lsp_runtime_environment,
            journal=journal,
        )
        if _source_snapshot(root) != initial_sources:
            raise ColdInstallError("toolchain source inputs changed during the cold build; refusing publication")

        info = tool_build_info(
            root,
            yianc=staged_yianc,
            anx=staged_anx,
            formatter=staged_fmt,
            lsp=staged_lsp,
            python=python,
            build_options={
                "optimization": "-O2",
                "pointer_mode": "raw",
                "lsp_pointer_mode": "raw",
                "workflow": "cold",
            },
            build_tools=tools,
            resource_stage=data,
        )
        dump_build_info(data / ".build-info", info)
        resource_hash = tree_sha256(
            data, excluded_names=frozenset({".native-install", ".build-info"})
        )
        build_info_hash = file_sha256(data / ".build-info")
        (data / ".native-install").write_text(
            "yian-native-install-v1\n"
            f"yianc={file_sha256(staged_yianc)}\n"
            f"anx={file_sha256(staged_anx)}\n"
            f"yian-fmt={file_sha256(staged_fmt)}\n"
            f"resources={resource_hash}\n"
            "yianc_build_mode=raw\n"
            "anx_build_mode=raw\n"
            "fmt_build_mode=raw\n"
            "optimization=2\n"
            "pointer_mode=raw\n",
            encoding="utf-8",
        )
        with (data / ".native-install").open("a", encoding="utf-8") as stream:
            stream.write(f"build_info_sha256={build_info_hash}\n")

        lsp_build_info = {
            "format": 1,
            "component": "yian-lsp",
            "source_sha256": initial_sources["yian-lsp"],
            "artifact_sha256": file_sha256(staged_lsp),
            "seed_sha256": file_sha256(staged_anx),
            "build_mode": "raw",
            "optimization": 2,
            "resources_source_sha256": initial_sources["resources"],
            "resources_artifact_sha256": resource_hash,
        }
        dump_build_info(lsp_data / ".build-info", lsp_build_info)
        lsp_build_info_hash = file_sha256(lsp_data / ".build-info")
        lsp_hash = file_sha256(staged_lsp)
        (lsp_data / ".native-install").write_text(
            "yian-lsp-install-v1\n"
            f"version={lsp_version}\n"
            f"sha256={lsp_hash}\n"
            f"build_info_sha256={lsp_build_info_hash}\n"
            "build_mode=raw\n"
            "optimization=2\n"
            f"shared_resources_sha256={resource_hash}\n",
            encoding="utf-8",
        )

        _run(
            [
                "bash",
                str(root / "scripts" / "_toolchain" / "publish.sh"),
                "--prefix",
                str(prefix),
                "--bundle",
                str(bundle),
            ],
            cwd=root,
            environment=clean_environment,
            journal=journal,
            label="publish-toolchain",
        )
        print(f"Installed native yianc, anx, yian-fmt and yian-lsp under {prefix}", flush=True)
        shutil.rmtree(run_dir)
    finally:
        fcntl.flock(lock.fileno(), fcntl.LOCK_UN)
        lock.close()


def main(argv: list[str] | None = None) -> int:
    args = _parse_args(argv)
    previous_term = signal.getsignal(signal.SIGTERM)

    def interrupt(signum: int, _frame: Any) -> None:
        raise InterruptedBuild(f"received signal {signum}; restoring the active build output")

    signal.signal(signal.SIGTERM, interrupt)
    try:
        _build(args)
        return 0
    except (ColdInstallError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    finally:
        signal.signal(signal.SIGTERM, previous_term)


if __name__ == "__main__":
    raise SystemExit(main())
