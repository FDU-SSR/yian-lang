from __future__ import annotations

#! /usr/bin/env python3

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import NoReturn, cast

from yianc.analysis.diagnostics import (
    Severity,
    Stage,
    diagnostic_from_error,
    format_source_error,
)
from yianc.analysis.documents import Document, DocumentStore
from yianc.analysis.package_map import PackageMap
from yianc.analysis.source_provenance import resolve_compiler_root, stdlib_root_of
from yianc.interop.positions import path_to_uri, to_lsp_range
from yianc.analysis.session import AnalysisResult, AnalysisSession, collect_an_files
from yianc.utils.log import CompilerLog
from yianc.utils.log import (
    format_cfg_output,
    format_hir_output, format_token_output,
)
from yianc.format import format_text
from yianc.frontend.lex.token import BoolLiteral
from yianc.frontend.observe import observe_ast, observe_tokens
from yianc.frontend.parse import ast as AST
from yianc.analysis.ty.context import TypeCtx
from yianc.analysis.unit.def_point import DefPoint
from yianc.codegen.cfg import ir as CFG_IR
from yianc.codegen.cfg.pipeline import CfgPipeline
from yianc.codegen.error import CodegenError
from yianc.codegen.llvm.pipeline.emit import Emitter
from yianc.codegen.llvm.base.module import LLModule
from yianc.codegen.llvm.pipeline.translator import LLTranslator
from yianc.runtime_lib import RuntimeBuildError, ensure_archive, ensure_object
from yianc.cli import parse_arguments
from yianc.target_layout import target_layout_provider
from yianc.error import CompilerError
from yianc.native_link import NativeLink


def parse_cli(argv: list[str] | None = None) -> argparse.Namespace:
    """Parse compiler options interleaved with input paths."""
    parser = argparse.ArgumentParser(
        prog="yianc/main.py",
        description="Yian compiler entrypoint.",
        add_help=False,
        allow_abbrev=False,
    )
    options: dict[str, argparse.Action] = {}

    def __register(action: argparse.Action) -> None:
        for name in action.option_strings:
            options[name] = action

    __register(parser.add_argument("-h", "--help", action="help", help="show this help message and exit"))
    parser.add_argument(
        "paths",
        nargs="+",
        type=Path,
        metavar="PATH",
        help="Input path(s).",
    )
    __register(parser.add_argument(
        "-t", "--target",
        choices=["none", "exe", "ll", "bc", "obj", "asm"],
        default="exe",
        help="Output target kind (default: exe). Use 'none' for analysis only.",
    ))
    __register(parser.add_argument(
        "-o", "--output",
        type=Path,
        metavar="PATH",
        default=None,
        help="Output file path (default: derived from first input file).",
    ))
    __register(parser.add_argument(
        "-O",
        type=int,
        metavar="LEVEL",
        default=0,
        choices=[0, 1, 2, 3],
        help="Optimization level: LLVM IR passes + backend + clang link (default: 0).",
    ))
    __register(parser.add_argument(
        "--profile",
        action="store_true",
        default=False,
        help="Print per-phase timing information.",
    ))
    __register(parser.add_argument(
        "--dump",
        type=str,
        metavar="DIR",
        default=None,
        help=(
            "Write intermediate dumps (tokens.txt/ast.txt/hir.txt/cfg.txt, plus "
            "ir.ll when codegen runs) into DIR. Default: off."
        ),
    ))
    __register(parser.add_argument(
        "--log-spec",
        type=str,
        metavar="SPEC",
        default="",
        help="Log configuration, e.g. 'all=INFO,type_check=DEBUG'.",
    ))
    __register(parser.add_argument(
        "--log-file",
        type=Path,
        metavar="PATH",
        default=None,
        help="Write log output to PATH in addition to stderr.",
    ))
    __register(parser.add_argument(
        "--packages",
        type=Path,
        metavar="PATH",
        default=None,
        help="Package map JSON file (enables package-mode import resolution).",
    ))
    __register(parser.add_argument("--link-lib", action="append", default=[], metavar="NAME"))
    __register(parser.add_argument("--link-search", action="append", default=[], type=Path, metavar="DIR"))
    __register(parser.add_argument(
        "--compiler-root",
        type=Path,
        metavar="PATH",
        default=None,
        help=(
            "YIAN checkout root used to locate the standard library "
            "(default: $YIAN_ROOT, then this checkout)."
        ),
    ))
    __register(parser.add_argument(
        "--analyze",
        action="store_true",
        default=False,
        help=(
            "Run analysis through type checking, comptime specialization, and definite-assignment "
            "validation; report diagnostics without code generation or build/ output."
        ),
    ))
    __register(parser.add_argument(
        "--frontend-json", choices=["tokens", "ast", "desugared"], default=None,
        help="Print a versioned frontend snapshot without semantic analysis.",
    ))
    __register(parser.add_argument(
        "--json",
        action="store_true",
        default=False,
        help=(
            "With --analyze, print one JSON object with the diagnostics on stdout. "
            "stdout then carries only that object; everything else goes to stderr."
        ),
    ))
    __register(parser.add_argument(
        "--format",
        action="store_true",
        default=False,
        help=(
            "Format the given source files (lex, parse, then re-emit with canonical "
            "whitespace, line breaks and comment placement). Prints to stdout; use "
            "-w to rewrite in place, or --check to report the files that differ."
        ),
    ))
    __register(parser.add_argument(
        "-w",
        "--write",
        action="store_true",
        default=False,
        help="With --format, rewrite the files in place instead of printing them.",
    ))
    __register(parser.add_argument(
        "--check",
        action="store_true",
        default=False,
        help="With --format, report the files that need formatting and exit 1 if any.",
    ))
    __register(parser.add_argument(
        "--raw-pointers",
        action="store_true",
        default=False,
        help=(
            "Use bare 8-byte pointers (no checks, no lock slots, no frame locks) across "
            "CFG and LLVM layers. Diagnostic mode only; raw pointers provide no memory-safety guarantee."
        ),
    ))
    arguments = sys.argv[1:] if argv is None else argv
    return parse_arguments(parser, options, arguments)


class _CompilationFailed(Exception):
    """Internal: a diagnostic has been reported; unwind to main() and exit 1."""


#: Source text of the current run, so an error is rendered against the text the
#: compiler actually read rather than re-reading a file that may have moved on.
#: Module level and outside any class body, hence the double underscore.
__DOCUMENTS = DocumentStore()


def __report_error(error: Exception, *, stage: Stage | None = None) -> NoReturn:
    """Render a compiler diagnostic to stderr and unwind to ``main``."""
    diagnostic = diagnostic_from_error(error, stage=stage)
    path = diagnostic.span.path
    try:
        text = __DOCUMENTS.text(path)
    except OSError:
        text = ""
    print(format_source_error(diagnostic, text), file=sys.stderr)
    raise _CompilationFailed


def __load_packages(path: Path, compiler_root: Path) -> PackageMap:
    packages = PackageMap.parse(path)
    if packages.packages["std"].source_root != stdlib_root_of(compiler_root):
        raise CompilerError("package map std.sourceRoot must match lib/src under the compiler resource root")
    return packages


def __analyze(args: argparse.Namespace) -> int:
    """Run full semantic analysis and report diagnostics; no codegen or build/ output.

    With ``--json`` the diagnostics are printed as one JSON object on stdout and
    nothing else is written there, so the output can be consumed by a tool.  The
    exit code only distinguishes success from failure (docs/grammar/16).
    """
    CompilerLog.init(spec=args.log_spec, file="", noop=not args.log_spec)

    compiler_root = resolve_compiler_root(args.compiler_root)
    packages: PackageMap | None = None
    if args.packages:
        try:
            packages = __load_packages(args.packages, compiler_root)
        except CompilerError as error:
            print(f"error: {error}", file=sys.stderr)
            return 1

    session = AnalysisSession(
        compiler_root=compiler_root,
        packages=packages,
        raw_pointers=args.raw_pointers,
        type_layout_factory=target_layout_provider,
    )
    paths = list(args.paths)
    if packages is None:
        # Standalone analysis adds the standard library implicitly, matching the native compiler.
        paths.append(stdlib_root_of(compiler_root))
    result = session.analyze(paths)

    if args.json:
        print(json.dumps(__analyze_payload(result), ensure_ascii=False, indent=2))
    elif result.diagnostics:
        print(result.formatted(), file=sys.stderr)

    return 0 if result.ok() else 1


def __analyze_payload(result: object) -> dict[str, object]:
    """Build the ``--analyze --json`` payload.

    Positions use the shared LSP schema (0-based lines, UTF-16 characters,
    ``file://`` URIs) produced by the common position-conversion module.
    """
    assert isinstance(result, AnalysisResult)
    diagnostics: list[dict[str, object]] = []
    errors = 0
    warnings = 0
    for diagnostic in result.diagnostics:
        text = result.sources.get(diagnostic.span.path, "")
        if diagnostic.severity is Severity.ERROR:
            errors += 1
        elif diagnostic.severity is Severity.WARNING:
            warnings += 1
        diagnostics.append(
            {
                "code": diagnostic.code,
                "severity": diagnostic.severity.value,
                "message": diagnostic.message,
                "uri": path_to_uri(diagnostic.span.path),
                "range": to_lsp_range(diagnostic.span, text),
                "recovered": diagnostic.recovered,
            }
        )
    return {
        "format": 1,
        "ok": result.ok(),
        "stage": result.failed_stage.value if result.failed_stage is not None else None,
        "summary": {"errors": errors, "warnings": warnings},
        "diagnostics": diagnostics,
    }


def __cfg(type_ctx: TypeCtx, raw_pointers: bool, def_points: dict[int, DefPoint]) -> dict[int, CFG_IR.Function]:
    """Lower HIR definitions and run CFG transformations."""
    try:
        return CfgPipeline(type_ctx, raw_pointers).run(def_points)
    except CodegenError as error:
        __report_error(error, stage=Stage.CODEGEN)


def __llvm_codegen(
    cfg_functions: dict[int, CFG_IR.Function],
    type_ctx: TypeCtx,
    unit_names: dict[int, str],
    raw_pointers: bool = False,
    entry_type_id: int | None = None,
) -> LLModule:
    """CFG IR → LLVM IR pass. Lowers CFG Functions into an LLVM Module."""
    translator = LLTranslator(type_ctx, unit_names, raw_pointers=raw_pointers, entry_type_id=entry_type_id)
    try:
        translator.run(cfg_functions)
    except CodegenError as error:
        __report_error(error, stage=Stage.CODEGEN)
    return translator.export()


def __derive_output(args: argparse.Namespace, src_files: list[Path]) -> Path:
    """Determine the output file path from CLI args or derive from input files."""
    if args.output is not None:
        return args.output

    first_stem = src_files[0].stem if src_files else "output"
    out_dir = Path("build")
    out_dir.mkdir(parents=True, exist_ok=True)

    if args.target == "exe":
        return out_dir / "a.out"
    if args.target == "ll":
        return out_dir / (first_stem + ".ll")
    if args.target == "bc":
        return out_dir / (first_stem + ".bc")
    if args.target == "obj":
        return out_dir / (first_stem + ".o")
    if args.target == "asm":
        return Path(first_stem + ".s")
    return Path(first_stem)


def __select_linker() -> str:
    """C compiler used to link object files.

    Resolution order: $YIAN_CC, clang, then cc. Do not implicitly fall back to
    versioned clang-18/clang-20: the environment explicitly selects the toolchain
    (see scripts/setup_llvm_toolchain.sh), preventing accidental version mismatches.
    """
    override = os.environ.get("YIAN_CC", "")
    if override:
        resolved = shutil.which(override)
        if resolved is None and Path(override).exists():
            resolved = override
        if resolved is None:
            print(f"error: YIAN_CC={override!r} not found", file=sys.stderr)
            sys.exit(1)
        return resolved
    linker = shutil.which("clang") or shutil.which("cc")
    if linker is None:
        print(
            "error: no linker found (tried clang, cc). Install clang or point YIAN_CC at one"
            " (see scripts/setup_llvm_toolchain.sh --check).",
            file=sys.stderr,
        )
        sys.exit(1)
    return linker


def __link_exe(
    obj_path: Path, output_path: Path, opt_level: int, native: NativeLink,
    libraries: list[str], search_paths: list[Path], compiler_root: Path, profile: bool = False,
) -> None:
    """Link a .o file plus the runtime library to a native executable via clang."""
    linker = __select_linker()
    native.verify_linker(linker)
    if profile:
        version = subprocess.run([linker, "--version"], capture_output=True, text=True, check=False)
        first_line = version.stdout.splitlines()[0] if version.stdout else "version unknown"
        print(f"  linker: {linker} ({first_line})", file=sys.stderr)

    runtime_archive = ensure_archive(compiler_root)
    with tempfile.TemporaryDirectory(prefix="yian-native-", dir=output_path.parent) as temp:
        shim_objects = native.compile_shims(linker, Path(temp))
        cmd = [
            linker, str(obj_path), *map(str, shim_objects), str(runtime_archive),
            *native.llvm_flags(), *(f"-L{path}" for path in search_paths),
            *(f"-l{name}" for name in libraries), "-lm", "-o", str(output_path),
            f"-O{opt_level}",
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            print(f"error: linker failed:\n{proc.stderr}", file=sys.stderr)
            sys.exit(proc.returncode)

    # Remove intermediate .o file
    if obj_path.exists():
        obj_path.unlink()


def __merge_runtime_object(obj_path: Path, output_path: Path, native: NativeLink, compiler_root: Path) -> None:
    """Merge the user object with the runtime object into one relocatable object.

    The -t obj output is self-contained: clang -r merges user and runtime objects,
    and the result links like an ordinary object.
    """
    linker = __select_linker()
    native.verify_linker(linker)
    runtime_object = ensure_object(compiler_root)
    with tempfile.TemporaryDirectory(prefix="yian-native-", dir=output_path.parent) as temp:
        shim_objects = native.compile_shims(linker, Path(temp))
        merged_path = Path(temp) / "merged.o"
        proc = subprocess.run(
            [linker, "-r", "-nostdlib", str(obj_path), str(runtime_object),
             *map(str, shim_objects), "-o", str(merged_path)],
            capture_output=True, text=True, check=False,
        )
        if proc.returncode != 0:
            print(f"error: merging the runtime object failed:\n{proc.stderr}", file=sys.stderr)
            sys.exit(proc.returncode)
        merged_path.replace(output_path)


def main(argv: list[str] | None = None) -> int:
    """CLI entry point: report diagnostics on stderr and never exit mid-pass."""

    try:
        return __run(argv)
    except _CompilationFailed:
        # A diagnostic has already been rendered; failure is the exit code.
        return 1
    except FileNotFoundError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


def __format(args: argparse.Namespace) -> int:
    """The ``--format`` path: no analysis, no build/ output, just layout."""
    files = collect_an_files(args.paths)
    if not files:
        print("error: --format needs at least one source file", file=sys.stderr)
        return 1
    if not args.write and not args.check and len(files) != 1:
        print("error: --format prints one file; add -w or --check", file=sys.stderr)
        return 1
    unformatted: list[Path] = []
    for path in files:
        text = path.read_text()
        formatted = format_text(text, path=path)
        if formatted is None:
            print(f"skip {path}: cannot be formatted", file=sys.stderr)
            continue
        if formatted == text:
            continue
        unformatted.append(path)
        if args.check:
            continue
        if args.write:
            path.write_text(formatted)
        else:
            sys.stdout.write(formatted)
    if args.check:
        for path in unformatted:
            print(path)
        print(f"{len(unformatted)} of {len(files)} file(s) need formatting")
        return 1 if unformatted else 0
    if args.write:
        print(f"{len(files)} file(s) checked, {len(unformatted)} rewritten")
    return 0


def __requires_byte_pointer_metadata(analysis: AnalysisResult, std_root: Path) -> bool:
    vec_path = (std_root / "core" / "vec.an").resolve()
    for unit in analysis.units.values():
        if not unit.is_stdlib or unit.path.resolve() != vec_path:
            continue
        for item in unit.items():
            if (
                isinstance(item, AST.ConstDef)
                and item.name.name == "VEC_REQUIRES_BYTE_POINTER_METADATA"
                and not item.attrs
                and isinstance(item.value, AST.Literal)
                and isinstance(item.value.literal, BoolLiteral)
                and item.value.literal.value
            ):
                return True
    return False


def __run(argv: list[str] | None = None) -> int:
    args = parse_cli(argv)

    if args.dump is not None and args.dump == "":
        print("error: --dump DIR cannot be empty", file=sys.stderr)
        return 1

    if args.frontend_json is not None:
        files = collect_an_files(args.paths)
        if args.frontend_json == "tokens":
            status, result = observe_tokens(files)
        else:
            status, result = observe_ast(files, desugared=args.frontend_json == "desugared")
        print(result)
        return status

    if args.json and not args.analyze:
        print("error: --json requires --analyze", file=sys.stderr)
        return 1

    if args.format:
        return __format(args)

    if args.analyze:
        return __analyze(args)

    # ── initialise compiler log ──────────────────────────────────────────
    log_file = str(args.log_file) if args.log_file else "build/compile.log"
    CompilerLog.init(spec=args.log_spec, file=log_file)
    ch_main = CompilerLog.get("main")

    ch_main.info(f"compiling {len(args.paths)} source file(s)")
    timings: dict[str, float] = {}
    t0 = time.perf_counter() if args.profile else 0.0

    compiler_root = resolve_compiler_root(args.compiler_root)
    packages: PackageMap | None = None
    if args.packages:
        try:
            packages = __load_packages(args.packages, compiler_root)
        except CompilerError as error:
            print(f"error: {error}", file=sys.stderr)
            return 1
    for library in args.link_lib:
        if not library or library.startswith("-") or any(
            not (char.isalnum() or char in "_+.-") for char in library
        ):
            print(f"error: invalid --link-lib name {library!r}", file=sys.stderr)
            return 1
    session = AnalysisSession(
        compiler_root=compiler_root, packages=packages, raw_pointers=args.raw_pointers,
        type_layout_factory=target_layout_provider,
    )
    trust_root = session.std_root
    if not trust_root.is_dir():
        print(
            f"error: standard library source root {trust_root} does not exist.\n"
            "       Point the compiler at a checkout with YIAN_ROOT or --compiler-root;\n"
            "       a non-editable install does not carry lib/.",
            file=sys.stderr,
        )
        return 1
    analysis = session.analyze(
        args.paths,
        recover=False,
        capture_ast_dump=args.dump is not None,
    )
    if not analysis.ok():
        print(analysis.formatted(), file=sys.stderr)
        return 1
    dump_dir = Path(args.dump) if args.dump is not None else None
    if dump_dir is not None:
        dump_dir.mkdir(parents=True, exist_ok=True)
        if analysis.tokens:
            token_files = list(analysis.tokens)
            token_lists = [list(analysis.tokens[path]) for path in token_files]
            (dump_dir / "tokens.txt").write_text(
                format_token_output(token_files, token_lists), encoding="utf-8"
            )
        if analysis.ast_dump is not None:
            (dump_dir / "ast.txt").write_text(
                analysis.ast_dump, encoding="utf-8",
            )
    if (
        not args.raw_pointers
        and args.target != "none"
        and __requires_byte_pointer_metadata(analysis, trust_root)
    ):
        print(
            "error: this standard library Vec requires byte pointer metadata; "
            "use --raw-pointers with the Python recovery compiler",
            file=sys.stderr,
        )
        return 1
    if analysis.diagnostics:
        print(analysis.formatted(), file=sys.stderr)
    for path, source in analysis.sources.items():
        __DOCUMENTS.add(Document(path=path, text=source))
    type_ctx = analysis.type_ctx
    assert type_ctx is not None
    src_files = list(analysis.sources)
    unit_names = dict(analysis.unit_names)
    def_points = dict(analysis.def_points)
    ch_main.debug(f"type-checked {len(analysis.def_points)} definitions")
    if args.profile:
        timings.update(analysis.timings)

    # HIR → CFG IR pass
    cfg_start = time.perf_counter() if args.profile else 0.0
    cfg_functions = __cfg(type_ctx, args.raw_pointers, def_points)
    ch_main.debug(f"generated {len(cfg_functions)} CFG functions")
    if dump_dir is not None:
        (dump_dir / "hir.txt").write_text(
            format_hir_output(dict(analysis.units), def_points, type_ctx), encoding="utf-8"
        )
        (dump_dir / "cfg.txt").write_text(format_cfg_output(cfg_functions), encoding="utf-8")
    if args.profile:
        timings["cfg_codegen"] = time.perf_counter() - cfg_start

    # Derive output path and run codegen (skip only when --target none)
    if args.target != "none":
        output_path = __derive_output(args, src_files)
        try:
            native = NativeLink(packages)
        except CompilerError as error:
            print(f"error: {error}", file=sys.stderr)
            return 1

        # CFG → LLVM IR pass
        llvm_start = time.perf_counter() if args.profile else 0.0
        llvm_module = __llvm_codegen(
            cfg_functions,
            type_ctx,
            unit_names,
            raw_pointers=args.raw_pointers,
            entry_type_id=analysis.entry_type_id,
        )
        if args.profile:
            timings["llvm_codegen"] = time.perf_counter() - llvm_start

        # Emitter
        emit_start = time.perf_counter() if args.profile else 0.0
        emitter = Emitter()

        if dump_dir is not None:
            (dump_dir / "ir.ll").write_text(str(llvm_module), encoding="utf-8")

        # Emit target output — all under build/ by default
        out_dir = output_path.parent
        stem = output_path.stem if output_path.suffix else output_path.name
        try:
            if args.target in ("ll", "bc", "obj", "asm"):
                emitted = Path(emitter.emit_module(llvm_module, str(out_dir), args.target, stem, opt_level=args.O))
                if args.target == "obj":
                    __merge_runtime_object(emitted, output_path, native, compiler_root)
            elif args.target == "exe":
                obj_path = out_dir / (stem + ".o")
                emitter.emit_module(llvm_module, str(out_dir), "obj", stem, opt_level=args.O)
                __link_exe(
                    obj_path, output_path, args.O, native, args.link_lib, args.link_search, compiler_root,
                    profile=args.profile,
                )
        except (RuntimeBuildError, CompilerError) as exc:
            print(f"error: {exc}", file=sys.stderr)
            sys.exit(1)
        if args.profile:
            timings["emit"] = time.perf_counter() - emit_start

    if args.profile:
        total = time.perf_counter() - t0
        print(f"\n{' Phase ':-^40}", file=sys.stderr)
        for phase, elapsed in timings.items():
            pct = elapsed / total * 100 if total > 0 else 0
            print(f"  {phase:<20} {elapsed:8.4f}s  ({pct:5.1f}%)", file=sys.stderr)
        print(f"  {'total':<20} {total:8.4f}s", file=sys.stderr)
        try:
            import llvmlite.binding as _binding

            version_info = cast("tuple[int, ...]", _binding.llvm_version_info)  # type: ignore[reportUnknownMemberType]
            llvm_version = ".".join(str(part) for part in version_info)
        except Exception:
            llvm_version = "unknown"
        print(f"  llvmlite: LLVM {llvm_version}", file=sys.stderr)
        print(f"{'':-^40}", file=sys.stderr)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
