"""Focused T013 checks for recovery format boundaries and declared native inputs."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "python"))

from _toolchain.identity import component_source_files, component_source_sha256
from yianc.analysis.package_map import PackageMap
from yianc.error import CompilerError


class NativePackageMapIdentityTests(unittest.TestCase):
    def test_python_recovery_rejects_unsupported_native_fields(self) -> None:
        spec = {"sourceRoot": str(ROOT / "toolchain/lib/src")}
        base = {"root": "app", "packages": {"app": spec, "std": spec}}
        for data, message in (
            ({**base, "format": 2}, "obsolete"),
            ({**base, "nativeRoots": ["app"]}, "nativeRoots"),
            ({**base, "packages": {"app": {**spec, "nativeC": {}}, "std": spec}}, "nativeC"),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(CompilerError, message):
                PackageMap.from_document(data, source="recovery fixture")

    def test_declared_native_c_inputs_change_component_identity(self) -> None:
        with tempfile.TemporaryDirectory(prefix="native identity fixture ") as temporary:
            root = Path(temporary)
            package = root / "toolchain" / "anx"
            (package / "src").mkdir(parents=True)
            (package / "native").mkdir()
            (package / "include").mkdir()
            (package / "lib").mkdir()
            (root / "toolchain" / "lib" / "src" / "std").mkdir(parents=True)
            (root / "toolchain" / "lib" / "src" / "std" / "core.an").write_text("", encoding="utf-8")
            (package / "package.anx").write_text(
                "[package]\nname='anx'\nkind='hybrid'\nffi=true\n"
                "[native.c]\nsources=['native/shim.c']\n"
                "include-dirs=['include']\narchives=['lib/local.a']\n",
                encoding="utf-8",
            )
            (package / "src" / "main.an").write_text("fn main() {}\n", encoding="utf-8")
            (package / "native" / "shim.c").write_text("int value(void) { return 1; }\n", encoding="utf-8")
            header = package / "include" / "value.h"
            header.write_text("#define VALUE 1\n", encoding="utf-8")
            archive = package / "lib" / "local.a"
            archive.write_bytes(b"!<arch>\ninitial")

            files = component_source_files(root, "anx")
            self.assertIn(header.resolve(), files)
            self.assertIn(archive.resolve(), files)
            initial = component_source_sha256(root, "anx")

            header.write_text("#define VALUE 2\n", encoding="utf-8")
            after_header = component_source_sha256(root, "anx")
            self.assertNotEqual(initial, after_header)

            archive.write_bytes(b"!<arch>\nchanged")
            after_archive = component_source_sha256(root, "anx")
            self.assertNotEqual(after_header, after_archive)


if __name__ == "__main__":
    unittest.main()
