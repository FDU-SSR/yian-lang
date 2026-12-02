"""The ``--packages`` contract used by the recovery compiler."""

from __future__ import annotations

import json
import re
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from types import MappingProxyType
from typing import cast

from yianc.error import CompilerError

#: Package name reserved for the bundled standard library.
STD_PACKAGE = "std"

KINDS = ("bin", "lib", "hybrid")


@dataclass(frozen=True)
class NativeLLVM:
    major: int
    components: tuple[str, ...]
    sources: tuple[Path, ...]


@dataclass(frozen=True)
class PackageSpec:
    """One package as described by the ``packages`` table."""

    name: str
    source_root: Path
    kind: str
    entry: Path | None  # None for "lib"
    dependencies: tuple[str, ...]  # direct dependencies, by canonical name
    ffi: bool = False
    allow_restricted: bool = False
    native_llvm: NativeLLVM | None = None


@dataclass(frozen=True)
class PackageMap:
    """A parsed ``--packages`` file."""

    root: str
    packages: Mapping[str, PackageSpec]

    @classmethod
    def parse(cls, path: Path) -> PackageMap:
        """Read and validate the package map at *path*.

        Raises :class:`CompilerError` for anything that is not a complete,
        self-consistent document.
        """
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except OSError as error:
            raise CompilerError(f"could not read --packages file {path}: {error}") from error
        except json.JSONDecodeError as error:
            raise CompilerError(f"could not parse --packages file {path}: {error}") from error
        return cls.from_document(raw, source=f"--packages file {path}")

    @classmethod
    def from_document(cls, raw: object, *, source: str) -> PackageMap:
        """Validate an already-parsed document.

        Python compiler clients can validate an already-parsed payload without
        writing a file. The native language server builds its map with the
        native anx writer and validates it with the native compiler loader.
        *source* names the origin in error messages.
        """
        data = _as_table(raw)
        if data is None:
            raise CompilerError(f"{source} must contain a JSON object")

        if "format" in data:
            raise CompilerError(f"{source} contains obsolete 'format'; regenerate the package map")
        native_roots = data.get("nativeRoots", [])
        if not isinstance(native_roots, list) or not all(isinstance(item, str) for item in native_roots):
            raise CompilerError(f"{source}: 'nativeRoots' must be an array of strings")
        if native_roots:
            raise CompilerError(f"{source}: Python recovery does not support nativeRoots")

        table = _as_table(data.get("packages"))
        if table is None:
            raise CompilerError(f"{source} must contain a 'packages' object")

        packages: dict[str, PackageSpec] = {}
        for name, value in table.items():
            spec = _as_table(value)
            if spec is None:
                raise CompilerError(f"{source}: packages entry '{name}' must be an object")
            if "nativeC" in spec:
                raise CompilerError(f"{source}: Python recovery does not support nativeC")
            packages[name] = _parse_spec(name, spec)

        if STD_PACKAGE not in packages:
            raise CompilerError(f"{source} must describe the '{STD_PACKAGE}' package")

        root_value = data.get("root")
        if not isinstance(root_value, str) or not root_value or root_value not in packages:
            raise CompilerError(
                f"{source}: 'root' must name a package declared in the file, got {root_value!r}"
            )

        return cls(root=root_value, packages=MappingProxyType(packages))

    def package_of(self, file: Path) -> str | None:
        """Return the package owning *file*, by longest source-root prefix."""
        resolved = file.resolve()
        best: str | None = None
        best_depth = -1
        for name, spec in self.packages.items():
            if spec.source_root not in resolved.parents:
                continue
            depth = len(spec.source_root.parts)
            if depth > best_depth:
                best = name
                best_depth = depth
        return best

    def visible_from(self, package: str | None) -> frozenset[str]:
        """The packages *package* may import: itself, its direct dependencies, ``std``.

        An unknown importer (a file outside every source root) may reference any
        package in the map; visibility is only meaningful for a known package.
        """
        if package is None:
            return frozenset(self.packages)
        spec = self.packages.get(package)
        if spec is None:
            return frozenset(self.packages)
        return frozenset({package, *spec.dependencies, STD_PACKAGE})

    def entry_paths(self) -> frozenset[Path]:
        """Resolved entry files of every package; none of them may be imported."""
        return frozenset(
            spec.entry for spec in self.packages.values() if spec.entry is not None
        )


def _parse_spec(name: str, spec: dict[str, object]) -> PackageSpec:
    source_root = spec.get("sourceRoot")
    if not isinstance(source_root, str) or source_root == "":
        raise CompilerError(f"--packages entry '{name}' needs a non-empty 'sourceRoot'")

    kind = spec.get("kind", "bin")
    if not isinstance(kind, str) or kind not in KINDS:
        raise CompilerError(f"--packages entry '{name}' has invalid kind {kind!r}")

    entry_value = spec.get("entry")
    if entry_value is None:
        entry: Path | None = None
    elif isinstance(entry_value, str) and entry_value != "":
        entry = Path(entry_value).resolve()
    else:
        raise CompilerError(f"--packages entry '{name}' has an invalid 'entry'")

    dependencies_value = spec.get("dependencies", [])
    if not isinstance(dependencies_value, list):
        raise CompilerError(f"--packages entry '{name}' has a non-array 'dependencies'")
    dependencies: list[str] = []
    for dependency in cast("list[object]", dependencies_value):
        if not isinstance(dependency, str):
            raise CompilerError(f"--packages entry '{name}' has a non-string dependency")
        dependencies.append(dependency)

    ffi = spec.get("ffi", False)
    if not isinstance(ffi, bool):
        raise CompilerError(f"--packages entry '{name}' has a non-boolean 'ffi'")
    allow_restricted = spec.get("allowRestricted", False)
    if not isinstance(allow_restricted, bool):
        raise CompilerError(f"--packages entry '{name}' has a non-boolean 'allowRestricted'")

    native_llvm: NativeLLVM | None = None
    native_value = spec.get("nativeLLVM")
    if native_value is not None:
        native = _as_table(native_value)
        if native is None:
            raise CompilerError(f"--packages entry '{name}' has invalid nativeLLVM")
        major = native.get("major")
        components_value = native.get("components")
        sources_value = native.get("sources")
        if set(native) - {"major", "components", "sources"}:
            raise CompilerError(f"--packages entry '{name}' has unknown nativeLLVM field")
        if major != 22 or isinstance(major, bool) or not isinstance(components_value, list) \
                or not isinstance(sources_value, list):
            raise CompilerError(f"--packages entry '{name}' has invalid nativeLLVM")
        components: list[str] = []
        for value in cast("list[object]", components_value):
            if not isinstance(value, str) or re.fullmatch(r"[A-Za-z][A-Za-z0-9]*", value) is None:
                raise CompilerError(f"--packages entry '{name}' has invalid LLVM component")
            components.append(value)
        if not components:
            raise CompilerError(f"--packages entry '{name}' needs LLVM components")
        package_root = Path(source_root).resolve().parent
        sources: list[Path] = []
        for value in cast("list[object]", sources_value):
            if not isinstance(value, str) or not value or Path(value).suffix != ".c":
                raise CompilerError(f"--packages entry '{name}' has invalid native source")
            source = Path(value)
            if source.is_absolute() or ".." in source.parts \
                    or not (package_root / source).resolve().is_relative_to(package_root):
                raise CompilerError(f"--packages entry '{name}' has native source outside package")
            resolved = (package_root / source).resolve()
            if not resolved.is_file():
                raise CompilerError(f"--packages entry '{name}' has missing native source {source}")
            sources.append(resolved)
        if not ffi:
            raise CompilerError(f"--packages entry '{name}' needs ffi permission for nativeLLVM")
        native_llvm = NativeLLVM(22, tuple(components), tuple(sources))

    return PackageSpec(
        name=name,
        source_root=Path(source_root).resolve(),
        kind=kind,
        entry=entry,
        dependencies=tuple(dependencies),
        ffi=ffi,
        allow_restricted=allow_restricted,
        native_llvm=native_llvm,
    )


def _as_table(value: object) -> dict[str, object] | None:
    """Return *value* as a string-keyed table, or ``None`` when it is not one."""
    if not isinstance(value, dict):
        return None
    table: dict[str, object] = {}
    for key, item in cast("dict[object, object]", value).items():
        if not isinstance(key, str):
            return None
        table[key] = item
    return table
