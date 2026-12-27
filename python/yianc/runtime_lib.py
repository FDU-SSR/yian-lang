"""Locate and build the runtime library on demand.

Linking uses the runtime's static library for -t exe and relocatable object for -t obj.
Cache artifacts in build/runtime/ and rebuild only when runtime sources are newer.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

from yianc.analysis.source_provenance import resource_root_of


class RuntimeBuildError(Exception):
    """Runtime build failure due to missing sources or clang errors."""


# Size-class table: Python mirror of yian_rt.h::YIAN_CLASS_BYTES; the index is the class number.
# runtime/build.py --check asserts element-by-element equality.
CLASS_BYTES: tuple[int, ...] = (
    16, 20, 25, 32, 40, 50, 64, 80, 100,
    128, 160, 200, 256, 320, 400, 512, 640, 800,
    1024, 1280, 1600, 2048, 2560, 3200, 4096, 5120, 6400,
    8192, 10240, 12800, 16384, 20480, 25600, 32768, 40960, 49152,
)


def class_index_for_payload(payload: int) -> int | None:
    """Return the smallest class fitting payload bytes, or None above the largest class."""
    for index, capacity in enumerate(CLASS_BYTES):
        if payload <= capacity:
            return index
    return None


def __ensure_built(root: Path) -> Path:
    runtime = resource_root_of(root) / "runtime"
    script = Path(__file__).resolve().parents[2] / "toolchain" / "runtime" / "build.py"
    if (root / "toolchain" / "yianc").is_dir():
        project_root = root
    elif (root.parent / "toolchain" / "yianc").is_dir():
        project_root = root.parent
    else:
        project_root = Path(__file__).resolve().parents[2]
    build = project_root / "build" / "runtime"
    archive = build / "libyian_rt.a"
    obj = build / "libyian_rt.o"
    if not (runtime / "include/yian_rt.h").is_file() or not any((runtime / "src").glob("*.c")):
        raise RuntimeBuildError(f"missing runtime sources under {runtime}")
    if not script.is_file():
        raise RuntimeBuildError(f"missing recovery runtime build script: {script}")
    if archive.is_file() and obj.is_file():
        built = min(archive.stat().st_mtime, obj.stat().st_mtime)
        sources = [script, *runtime.rglob("*.c"), *runtime.rglob("*.h")]
        if all(path.stat().st_mtime <= built for path in sources):
            return build
    proc = subprocess.run(
        [sys.executable, str(script), "--quiet"],
        capture_output=True, text=True, cwd=project_root, check=False,
        env={**os.environ, "YIAN_ROOT": str(root)},
    )
    if proc.returncode != 0:
        raise RuntimeBuildError(f"runtime build failed:\n{proc.stdout}\n{proc.stderr}")
    return build


def ensure_archive(root: Path) -> Path:
    """Return the selected checkout's runtime static library."""
    return __ensure_built(root) / "libyian_rt.a"


def ensure_object(root: Path) -> Path:
    """Return the selected checkout's relocatable runtime object."""
    return __ensure_built(root) / "libyian_rt.o"
