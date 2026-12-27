"""Trusted source roots used by compiler security boundaries.

Source paths are input data and must not acquire standard-library privileges
merely because a user chose a directory name such as ``lib``.  This module
keeps the root selection and path classification shared by the prelude
and global resolver.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

#: Environment variables that point at the standard library, for installs that
#: do not sit next to the checkout.
ENV_ROOT = "YIAN_ROOT"


@dataclass(frozen=True)
class SourceTrust:
    """Canonical standard-library root used to classify input files."""

    stdlib_root: Path

    def is_stdlib(self, path: Path) -> bool:
        return _is_within(path, self.stdlib_root)


def default_stdlib_root() -> Path:
    """Return the standard library source root shipped with this checkout."""
    return resource_root_of(Path(__file__).resolve().parents[3]) / "lib" / "src"


def resource_root_of(compiler_root: Path) -> Path:
    root = compiler_root.resolve()
    nested = root / "toolchain"
    if (nested / "lib" / "src").is_dir():
        return nested
    return root


def stdlib_root_of(compiler_root: Path) -> Path:
    """The standard library source root inside *compiler_root*."""
    return (resource_root_of(compiler_root) / "lib" / "src").resolve()


def resolve_compiler_root(compiler_root: Path | None = None) -> Path:
    """Select the resource root shared by the standard library and runtime."""
    if compiler_root is not None:
        return compiler_root.resolve()
    root = os.environ.get(ENV_ROOT)
    return Path(root).resolve() if root else Path(__file__).resolve().parents[3]


def resolve_stdlib_root(compiler_root: Path | None = None) -> Path:
    """Return the canonical standard-library path under the selected resource root."""
    return stdlib_root_of(resolve_compiler_root(compiler_root))


def build_source_trust(stdlib_root: Path | None = None) -> SourceTrust:
    """Build standard-library source identity for a compiler invocation."""
    root = (stdlib_root or default_stdlib_root()).resolve()
    return SourceTrust(stdlib_root=root)


def _is_within(path: Path, root: Path) -> bool:
    resolved = path.resolve()
    try:
        resolved.relative_to(root)
    except ValueError:
        return False
    return True
