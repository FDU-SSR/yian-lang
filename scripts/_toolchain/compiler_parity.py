#!/usr/bin/env python3
"""Run the stable compiler case catalog against native binaries and fixed oracles."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, TypeAlias, cast

__SCRIPT_ROOT = Path(__file__).resolve().parents[1]
__ROOT = __SCRIPT_ROOT.parent
sys.path.insert(0, str(__SCRIPT_ROOT))

from _toolchain.identity import component_source_sha256, file_sha256
from _toolchain.native import NativeToolError, resolve_native

Json: TypeAlias = None | bool | int | float | str | list["Json"] | dict[str, "Json"]


@dataclass(frozen=True)
class Case:
    name: str
    group: str
    sources: tuple[str, ...]
    arguments: tuple[str, ...]
    json_output: bool = False
    run: bool = False
    root_option: bool = True
    package: bool = False
    package_sources: bool = False
    observability: str = ""
    expected_error: str = ""
    expected_error_count: int | None = None
    expected_error_code: str = ""
    # Repository project directory: its manifest supplies the explicit package map.
    fixture: str = ""
    environment: tuple[tuple[str, str], ...] = ()
    newlines: str = ""
    separator: bool = False
    executable: str = "result"
    interleave: bool = False
    source_prefix: str = ""
    artifact_patterns: tuple[str, ...] = ("result*",)
    preexisting: tuple[tuple[str, str], ...] = ()
    target_modes: tuple[bool, ...] = (False, True)
    expected_exit_code: int | None = None
    expected_output: str = ""


class __Arguments(argparse.Namespace):
    native: str
    anx: str | None
    formatter: str | None
    groups: str
    filter: str
    report: Path
    full_corpus: bool
    full_analysis: bool
    failed_from: Path | None


def __cases() -> list[Case]:
    cases = [
        Case("untyped-integer", "analyze", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("--check",)),
        Case("untyped-type-argument", "analyze", ("verification/language/basic/type/comptime_untyped_argument.an",), ("--check",)),
        Case("integer-conversion", "analyze", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("--check",)),
        Case("float-conversion", "analyze", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("--check",)),
        Case("nonfinite-cast", "analyze", ("verification/language/basic/diagnostics/comptime_nonfinite_cast.err.an",), ("--check",)),
        Case("bool-float-cast", "analyze", ("verification/language/basic/diagnostics/comptime_bool_float_cast.err.an",), ("--check",)),
        Case("bool-integer-constant-error", "analyze", ("verification/language/basic/diagnostics/comptime_bool_integer_cast.err.an",), ("--check",)),
        Case("bool-integer-casts", "analyze", ("verification/language/compiler_parity/bool_conversion.an",), ("--check",), expected_error="cannot convert bool to an integer", expected_error_count=10),
        Case("division-by-zero", "analyze", ("verification/language/basic/error/comptime_if_div_zero.err.an",), ("--check",), expected_error_code="E503", expected_error_count=1),
        Case("defer-uninitialized", "analyze", ("verification/language/basic/error/defer_uninitialized.err.an",), ("--check",), expected_error_code="E502", expected_error_count=1),
        Case("referenced-concrete-definition", "analyze", ("verification/language/basic/error/referenced_concrete_definition.err.an",), ("--check",), expected_error_code="E502", expected_error_count=1),
        Case("referenced-comptime-condition", "analyze", ("verification/language/basic/error/referenced_comptime_condition.err.an",), ("--check",), expected_error_code="E503", expected_error_count=1),
        Case("negative-shift", "analyze", ("verification/language/basic/error/comptime_if_negative_shift.err.an",), ("--check",)),
        Case("multiple-errors", "analyze", ("verification/language/compiler_parity/multiple_errors.an",), ("--check",)),
        Case("strict-partial-input", "analyze", ("verification/language/compiler_parity/partial_analysis_invalid.an",), ("--check",), expected_error="Unknown identifier 'missing'", expected_error_code="E301", expected_error_count=1),
        Case("stage-error-order", "analyze", ("verification/language/compiler_parity/parse_before_lex.an", "verification/language/compiler_parity/later_lex_error.an"), ("--check",), package_sources=True),
        Case("syntax-error", "analyze", ("verification/language/compiler_parity/parse_before_lex.an",), ("--check",)),
        Case("entry-errors", "analyze", ("verification/language/compiler_parity/entry_error_order.an",), ("--check",)),
        Case("strict-entry-first", "cli", ("verification/language/compiler_parity/entry_error_order.an",), ("--check",), expected_error="Unknown identifier 'missing_called'"),
        Case("unicode-range", "analyze", ("verification/language/compiler_parity/unicode_error.an",), ("--check",)),
        Case("pattern-warnings", "analyze", ("verification/language/compiler_parity/irrefutable_else.an",), ("--check",)),
        Case("existing-warning", "analyze", ("verification/language/basic/match/unreachable.an",), ("--check",)),
        Case("pattern-condition", "analyze", ("verification/language/basic/pattern/positions.an",), ("--check",)),
        Case("nested-witness", "analyze", ("verification/language/basic/diagnostics/non_exhaustive_nested.err.an",), ("--check",)),
        Case("character-witness", "analyze", ("verification/language/basic/diagnostics/non_exhaustive_char.err.an",), ("--check",)),
        Case("multiple-standalone-inputs", "cli", ("verification/language/basic/array/access.an", "verification/language/basic/literal/str.an"), ("--check",), expected_error="requires one .an file"),
        Case("default-roots", "cli", ("verification/language/basic/array/access.an",), ("--check",), root_option=False),
        Case("explicit-root-precedence", "cli", ("verification/language/basic/array/access.an",), ("--check",), environment=(("YIAN_ROOT", "/nonexistent/checkout"),)),
        Case("analysis-observation-flags", "cli", ("verification/language/basic/array/access.an",), ("--check", "--profile", "--dump")),
        Case("missing-package-entry", "cli", ("verification/language/basic/array/access.an",), ("--check",), package=True),
        Case("profile", "observability", ("verification/language/basic/array/access.an",), ("--check", "--profile"), observability="profile"),
        Case("log-file", "observability", ("verification/language/basic/array/access.an",), ("--check", "--log", "--log-spec", "main=DEBUG"), observability="log"),
        Case("log-off", "observability", ("verification/language/basic/array/access.an",), ("--check", "--log", "--log-spec", "all=OFF"), observability="off"),
        Case("log-empty-spec", "observability", ("verification/language/basic/array/access.an",), ("--check", "--log", "--log-spec", ""), observability="off"),
        Case("log-invalid-spec", "cli", ("verification/language/basic/array/access.an",), ("--check", "--log", "--log-spec", "OFF")),
        Case("empty-output-dir", "cli", ("verification/language/basic/array/access.an",), ("--check", "--output-dir", "")),
        Case("dump-none", "observability", ("verification/language/basic/array/access.an",), ("--check", "--dump"), observability="dump"),
        Case("dump-parse-failure", "observability", ("verification/language/compiler_parity/parse_before_lex.an",), ("--check", "--dump"), observability="dump"),
        Case("empty-root-environment", "cli", ("verification/language/basic/array/access.an",), ("--check",), root_option=False, environment=(("YIAN_ROOT", ""),)),
        Case("checkout-environment", "cli", ("verification/language/basic/array/access.an",), ("--check",), root_option=False, environment=(("YIAN_ROOT", str(__ROOT)),)),
        Case("restricted-bitcast", "analyze", ("verification/language/basic/error/restricted_bitcast.err.an",), ("--check",), expected_error="restricted operation '@bitcast' requires package permission allow_restricted", expected_error_code="E501", expected_error_count=1),
        Case("no-input", "cli", (), ("--check",)),
        Case("invalid-option", "cli", (), ("--unknown-option",)),
        Case("invalid-optimization", "cli", (), ("-O4",)),
        Case("invalid-unit", "cli", (), ("--check", "--unit", "unit.json"), expected_error="unknown unit field", preexisting=(("unit.json", '{"bad": 1}'),)),
        Case("blocked-output-directory", "native", ("verification/language/basic/array/access.an",), ("--output-dir", "result", "-o", "app"), preexisting=(("result", "preserved output"),)),
        Case("invalid-library", "cli", ("verification/language/basic/array/access.an",), ("-o", "result", "--link-lib", "bad/name")),
        Case("empty-library", "cli", ("verification/language/basic/array/access.an",), ("-o", "result", "--link-lib", "")),
        Case("unicode-library", "cli", ("verification/language/basic/array/access.an",), ("-o", "result", "--link-lib", "中²")),
        Case("nonalnum-library", "cli", ("verification/language/basic/array/access.an",), ("-o", "result", "--link-lib", "bad😀")),
        Case("input-separator", "cli", ("verification/language/basic/array/access.an",), ("--check",), separator=True),
        Case("interleaved-options", "cli", ("verification/language/basic/array/access.an",), ("--check",), interleave=True),
        Case("unicode-source-path", "analyze", ("verification/language/compiler_parity/unicode_error.an",), ("--check",), source_prefix="source space 中文"),
        Case("attached-options", "native", ("verification/language/basic/array/access.an",), ("-texe", "-O2", "-oresult"), run=True),
        Case("output-space", "native", ("verification/language/basic/array/access.an",), ("-O2", "-o", "result with space"), run=True, executable="result with space"),
        Case("output-extension", "native", ("verification/language/basic/array/access.an",), ("-t", "ll", "-o", "result.old")),
    ]
    for name, flags in (("analyze", ("--check",)), ("compile", ("--check",))):
        cases.append(Case("missing-input-" + name, "cli", (), (*flags, "missing.an"), expected_error="error[E399]"))
        cases.append(Case("empty-input-" + name, "cli", (), (*flags, "empty"), json_output=False, expected_error="error[E399]", preexisting=(("empty/.keep", ""),)))
    # Formatting belongs to yian-fmt. The compiler must reject its former options.
    for old_option in ("--format", "--format-check", "--write", "-w"):
        cases.append(Case(
            "removed-" + old_option.strip("-"), "cli", ("verification/language/basic/array/access.an",), (old_option,),
            expected_error="unknown option",
        ))
    for flags, name in ((("--check",), "check"), (("--write",), "write"), ((), "stdout")):
        cases.append(Case("crlf-format-" + name, "format", ("verification/language/format/fixtures/comments/mixed.an",), flags, newlines="\r\n"))
    for name, flags in (("format-stdout", ()), ("format-check", ("--check",)), ("format-write", ("--write",))):
        cases.append(Case(name, "format", ("verification/language/format/fixtures/comments/mixed.an",), flags))
    format_fixtures = __ROOT / "verification/language/format/fixtures"
    for fixture in sorted(format_fixtures.rglob("*.an")):
        if not fixture.name.endswith(".expected.an"):
            cases.append(Case("fixture-" + fixture.relative_to(format_fixtures).as_posix(), "format", (fixture.relative_to(__ROOT).as_posix(),), ()))
    for name in ("mixed", "only"):
        for flag in ("--write", "--check"):
            cases.append(Case(f"comments-{name}-{flag[2:]}", "format", (f"verification/language/format/fixtures/comments/{name}.an",), (flag,)))
    for target in ("exe", "ll", "bc"):
        cases.append(Case("no-main-" + target, "cli", ("verification/language/compiler_parity/no_main.an",), ("-t", target, "-o", "result")))
        cases.append(Case("output-" + target, "native", ("verification/language/basic/type/sizeof_full.an",), ("-t", target, "-o", "result"), run=target == "exe"))
        cases.append(Case("default-output-" + target, "native", ("verification/language/basic/array/access.an",), ("-t", target), run=target == "exe", executable="build/a.out", artifact_patterns=("build/a.out", "build/*.o", "build/*.ll", "build/*.bc", "*.s")))
    cases.append(Case("repeated-target", "native", ("verification/language/basic/array/access.an",), ("-t", "ll", "--target", "exe", "-o", "result"), run=True))
    cases.append(Case("missing-native-tool", "native", ("verification/language/basic/array/access.an",), ("-o", "result"), environment=(("YIAN_CC", "/missing/yian-compiler-cc"),)))
    cases.append(Case("empty-native-tool", "native", ("verification/language/basic/array/access.an",), ("-o", "result"), run=True, environment=(("YIAN_CC", ""),)))
    cases.append(Case("failed-native-tool", "native", ("verification/language/basic/array/access.an",), ("-o", "result"), environment=(("YIAN_CC", "/bin/false"),)))
    cases.append(Case("untyped-run", "native", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("-O3", "-o", "result"), run=True))
    cases.append(Case("untyped-type-run", "native", ("verification/language/basic/type/comptime_untyped_argument.an",), ("-O3", "-o", "result"), run=True))
    cases.append(Case("integer-conversion-run", "native", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("-O3", "-o", "result"), run=True))
    cases.append(Case("float-conversion-run", "native", ("verification/language/basic/control_flow/comptime_untyped_integer.an",), ("-O3", "-o", "result"), run=True))
    cases.append(Case("untyped-runtime-comparison", "native", ("verification/language/basic/control_flow/assert.an",), ("-O3", "-o", "result"), run=True))
    cases.append(Case("boolean-conversion", "native", ("verification/language/compiler_parity/bool_conversion.an",), ("-O0", "-o", "result"), expected_error="cannot convert bool to an integer"))
    cases.append(Case("boolean-integer-conversion", "native", ("verification/language/basic/type/bool_integer_cast.err.an",), ("-O0", "-o", "result"), expected_error="cannot convert bool to an integer"))
    cases.append(Case("llvm-consumer", "native", ("verification/language/package/ffi_llvm/src/main.an",), ("-O2", "-o", "result"), run=True, fixture="verification/language/package/ffi_llvm"))
    # Dangling and out-of-bounds programs have defined failure behavior only in fat mode.
    for source in (
        "fat_stack_dangle.an", "pool_reuse_uaf.an", "fat_oob_read_one_past.an",
        "pointer/frame_lock_shadow_stack_nested.an", "pointer/fat_one_past_end.an", "pointer/del_slice_whole.an",
    ):
        for optimization in (0, 3):
            cases.append(Case(f"safety-{source}-O{optimization}", "native", ("verification/language/safety/" + source,), (f"-O{optimization}", "-o", "result"), run=True, target_modes=(False,)))
    return cases


def __normalize(value: Json, directory: Path, stdlib_root: Path) -> Json:
    if isinstance(value, str):
        return value.replace(str(stdlib_root), "<stdlib>").replace(str(directory), "<work>")
    if isinstance(value, list):
        return [__normalize(item, directory, stdlib_root) for item in value]
    if isinstance(value, dict):
        return {key: __normalize(item, directory, stdlib_root) for key, item in value.items()}
    return value


cases = __cases


def __run_format(
    formatter: list[str],
    case: Case,
    directory: Path,
) -> dict[str, Json]:
    """Run one format case through the standalone formatter, without compiler inputs."""
    sources: list[str] = []
    for path, contents in case.preexisting:
        destination = directory / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(contents, encoding="utf-8")
    for source in case.sources:
        destination = directory / case.source_prefix / source
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(__ROOT / source, destination)
        if case.newlines:
            text = destination.read_text(encoding="utf-8")
            destination.write_bytes(text.replace("\n", case.newlines).encode())
        sources.append(str(destination))

    source_inputs = {
        source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
        for source in case.sources
    }
    command = [*formatter, *case.arguments, *sources]
    environment = os.environ.copy()
    for name in ("YIAN_FMT", "YIANC", "YIAN_ROOT", "YIAN_LOG_FILE"):
        environment.pop(name, None)
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)
    result: dict[str, Json] = {
        "status": process.returncode,
        "stdout": process.stdout,
        "stderr": process.stderr,
        "source_inputs": cast(Json, source_inputs),
        "sources": {
            source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
            for source in case.sources
        },
    }
    return {
        "command": [str(value) for value in command],
        "observation": __normalize(result, directory, __ROOT / "toolchain/lib/src"),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def __write_unit(path: Path, source_root: Path, kind: str, entry: Path | None) -> dict[str, Json]:
    """Write a minimal single-package descriptor and return its record."""
    modules: list[Json] = []
    for source in sorted(source_root.rglob("*.an")):
        modules.append({
            "name": source.relative_to(source_root).as_posix()[: -len(".an")],
            "path": str(source),
        })
    record: dict[str, Json] = {
        "name": "probe",
        "kind": kind,
        "modules": modules,
        "dependencies": [],
        "libraries": [],
    }
    if entry is not None:
        record["entry"] = entry.relative_to(source_root).as_posix()[: -len(".an")]
    path.write_text(json.dumps(record), encoding="utf-8")
    return record


def __run_fixture(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    """Drive one project fixture through anx with the staged native compiler."""
    if anx is None:
        raise RuntimeError(f"native anx is required for fixture case {case.name}")
    project = directory / "project"
    shutil.copytree(
        __ROOT / case.fixture,
        project,
        ignore=shutil.ignore_patterns("build", "__pycache__", ".pytest_cache"),
    )
    optimization = next((flag for flag in case.arguments if flag.startswith("-O")), "")
    command = [*anx, "build", str(project)]
    if optimization:
        command.append(optimization)
    if raw:
        command.append("--raw-pointers")
    environment = os.environ.copy()
    for name in ("YIAN_LOG_FILE", "YIANC"):
        environment.pop(name, None)
    environment["YIAN_ROOT"] = str(default_library.parent.parent.resolve())
    environment["YIANC"] = native[0]
    environment["PATH"] = str(Path(native[0]).resolve().parent) + os.pathsep + environment.get("PATH", "")
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)
    run_result: Json = None
    executable = project / "build" / "app"
    if process.returncode == 0 and executable.is_file():
        run = subprocess.run([str(executable)], cwd=directory, env=environment,
                             capture_output=True, text=True, check=False)
        run_result = {"status": run.returncode, "stdout": run.stdout, "stderr": run.stderr}
    observation: dict[str, Json] = {
        "status": process.returncode,
        "stdout": process.stdout,
        "stderr": process.stderr,
        "run": run_result,
    }
    return {
        "command": [str(value) for value in command],
        "environment": {"YIANC": environment["YIANC"], "YIAN_ROOT": environment["YIAN_ROOT"]},
        "observation": __normalize(observation, directory, default_library),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def __profile_measured(directory: Path) -> bool:
    try:
        records = [
            cast(Json, json.loads(line))
            for line in (directory / "profile.jsonl").read_text(encoding="utf-8").splitlines()
        ]
    except (OSError, ValueError):
        return False
    if not records or not isinstance(records[-1], dict) or records[-1].get("kind") != "end":
        return False
    durations: list[int] = []
    for record in records:
        if isinstance(record, dict) and record.get("kind") == "span" and record.get("valid") is True:
            duration = record.get("duration_ns")
            if type(duration) is int:
                durations.append(duration)
    return (directory / "profile.txt").is_file() and len(durations) >= 3 and sum(durations) > 0


def __run(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    if case.fixture:
        return __run_fixture(native, case, directory, raw, default_library, anx)
    if case.group == "format":
        return __run_format(native, case, directory)

    sources: list[str] = []
    for path, contents in case.preexisting:
        destination = directory / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(contents, encoding="utf-8")
    for source in case.sources:
        destination = directory / case.source_prefix / source
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(__ROOT / source, destination)
        if case.newlines:
            text = destination.read_text(encoding="utf-8")
            destination.write_bytes(text.replace("\n", case.newlines).encode())
        sources.append(str(destination))

    source_inputs = {
        source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
        for source in case.sources
    }
    unit: dict[str, Json] | None = None
    arguments = list(case.arguments)
    if "-o" in arguments and "--output-dir" not in arguments:
        arguments.extend(("--output-dir", "."))
    if case.root_option:
        arguments.extend(("--compiler-root", str(default_library.parent.parent)))
    if case.package:
        entry_root = directory / "entry"
        entry_root.mkdir(parents=True, exist_ok=True)
        entry = entry_root / "main.an"
        entry.write_text("fn main() {}\n", encoding="utf-8")
        unit = __write_unit(directory / "unit.json", entry_root, "bin", entry)
        arguments.extend(("--unit", str(directory / "unit.json")))
    elif case.package_sources:
        unit = __write_unit(directory / "unit.json", directory, "bin", Path(sources[0]))
        arguments.extend(("--unit", str(directory / "unit.json")))
    if raw:
        arguments.append("--raw-pointers")

    positional = [] if unit is not None else sources
    command = [*native, *arguments, *(["--"] if case.separator else []), *positional]
    if case.interleave and unit is None:
        command = [*native, sources[0], *arguments, *sources[1:]]
    environment = os.environ.copy()
    for name in ("YIAN_ROOT", "YIAN_LOG_FILE", "YIANC"):
        environment.pop(name, None)
    environment["YIAN_ROOT"] = str(default_library.parent.parent.resolve())
    environment["YIANC"] = native[0]
    environment.update(dict(case.environment))
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)

    stdout: Json = process.stdout
    if case.json_output:
        try:
            stdout = cast(Json, json.loads(process.stdout))
        except json.JSONDecodeError:
            pass
    artifacts: list[Json] = [
        name
        for name in sorted({
            path.relative_to(directory).as_posix()
            for pattern in case.artifact_patterns
            for path in directory.glob(pattern)
            if path.is_file()
        })
    ]
    result: dict[str, Json] = {
        "status": process.returncode,
        "stdout": stdout,
        "stderr": process.stderr,
        "artifacts": artifacts,
    }
    if unit is not None:
        result["unit"] = cast(Json, unit)
    if case.preexisting:
        result["preserved"] = {
            path: (directory / path).read_text(encoding="utf-8") == contents
            for path, contents in case.preexisting
        }
    expected_error = __expected_error_text(case)
    if expected_error:
        if case.json_output:
            diagnostics = cast(list[dict[str, Json]], stdout.get("diagnostics", [])) if isinstance(stdout, dict) else []
            errors = [item for item in diagnostics if item.get("severity") == "error"]
            rendered_errors = "\n".join(
                " ".join(str(item.get(key, "")) for key in ("code", "message")) for item in errors
            )
            result["expected_error"] = (
                process.returncode == 1
                and bool(errors)
                and expected_error in rendered_errors
            )
            if case.expected_error_count is not None:
                result["expected_error"] = result["expected_error"] is True and len(errors) == case.expected_error_count
            if case.expected_error_code:
                result["expected_error_code"] = process.returncode == 1 and any(
                    item.get("code") == case.expected_error_code for item in errors
                )
        else:
            result["expected_error"] = process.returncode != 0 and expected_error in process.stderr
    if case.group == "format":
        result["source_inputs"] = cast(Json, source_inputs)
        result["sources"] = {
            source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
            for source in case.sources
        }
    if case.observability == "profile":
        result["profile_measured"] = __profile_measured(directory / "build" / "profile")
    elif case.observability in ("log", "off"):
        log = directory / "build" / "compile.log"
        result["log_created"] = log.is_file()
        contents = log.read_text(encoding="utf-8") if log.is_file() else ""
        result["log_enabled"] = bool(contents)
        result["stderr_logging"] = bool(process.stderr)
    elif case.observability == "dump":
        required = ("tokens.txt", "ast.txt", "hir.txt", "cfg.txt")
        result["dumps"] = {
            name: (directory / "build" / "dump" / name).is_file()
            and (directory / "build" / "dump" / name).stat().st_size > 0
            for name in required
        }
        result["llvm_dump"] = (directory / "build/dump/ir.ll").is_file()

    if case.run and process.returncode == 0:
        executable = directory / case.executable
        if executable.is_file():
            run = subprocess.run([str(executable)], cwd=directory, env=environment,
                                 capture_output=True, text=True, check=False)
            result["run"] = {"status": run.returncode, "stdout": run.stdout, "stderr": run.stderr}
        else:
            result["run"] = "missing executable"
    return {
        "command": [str(value) for value in command],
        "observation": __normalize(result, directory, default_library),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def run_case(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    """Run one native compiler or package case in an isolated work directory."""
    return __run(native, case, directory, raw, default_library, anx)


def __normalize(value: Json, directory: Path, stdlib_root: Path) -> Json:
    if isinstance(value, str):
        return value.replace(str(stdlib_root), "<stdlib>").replace(str(directory), "<work>")
    if isinstance(value, list):
        return [__normalize(item, directory, stdlib_root) for item in value]
    if isinstance(value, dict):
        return {key: __normalize(item, directory, stdlib_root) for key, item in value.items()}
    return value


cases = __cases


def __run_format(
    formatter: list[str],
    case: Case,
    directory: Path,
) -> dict[str, Json]:
    """Run one format case through the standalone formatter, without compiler inputs."""
    sources: list[str] = []
    for path, contents in case.preexisting:
        destination = directory / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(contents, encoding="utf-8")
    for source in case.sources:
        destination = directory / case.source_prefix / source
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(__ROOT / source, destination)
        if case.newlines:
            text = destination.read_text(encoding="utf-8")
            destination.write_bytes(text.replace("\n", case.newlines).encode())
        sources.append(str(destination))

    source_inputs = {
        source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
        for source in case.sources
    }
    command = [*formatter, *case.arguments, *sources]
    environment = os.environ.copy()
    for name in ("YIAN_FMT", "YIANC", "YIAN_ROOT", "YIAN_LOG_FILE"):
        environment.pop(name, None)
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)
    result: dict[str, Json] = {
        "status": process.returncode,
        "stdout": process.stdout,
        "stderr": process.stderr,
        "source_inputs": cast(Json, source_inputs),
        "sources": {
            source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
            for source in case.sources
        },
    }
    return {
        "command": [str(value) for value in command],
        "observation": __normalize(result, directory, __ROOT / "toolchain/lib/src"),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def __write_unit(path: Path, source_root: Path, kind: str, entry: Path | None) -> dict[str, Json]:
    """Write a minimal single-package descriptor and return its record."""
    modules: list[Json] = []
    for source in sorted(source_root.rglob("*.an")):
        modules.append({
            "name": source.relative_to(source_root).as_posix()[: -len(".an")],
            "path": str(source),
        })
    record: dict[str, Json] = {
        "name": "probe",
        "kind": kind,
        "modules": modules,
        "dependencies": [],
        "libraries": [],
    }
    if entry is not None:
        record["entry"] = entry.relative_to(source_root).as_posix()[: -len(".an")]
    path.write_text(json.dumps(record), encoding="utf-8")
    return record


def __run_fixture(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    """Drive one project fixture through anx with the staged native compiler."""
    if anx is None:
        raise RuntimeError(f"native anx is required for fixture case {case.name}")
    project = directory / "project"
    shutil.copytree(
        __ROOT / case.fixture,
        project,
        ignore=shutil.ignore_patterns("build", "__pycache__", ".pytest_cache"),
    )
    optimization = next((flag for flag in case.arguments if flag.startswith("-O")), "")
    command = [*anx, "build", str(project)]
    if optimization:
        command.append(optimization)
    if raw:
        command.append("--raw-pointers")
    environment = os.environ.copy()
    for name in ("YIAN_LOG_FILE", "YIANC"):
        environment.pop(name, None)
    environment["YIAN_ROOT"] = str(default_library.parent.parent.resolve())
    environment["YIANC"] = native[0]
    environment["PATH"] = str(Path(native[0]).resolve().parent) + os.pathsep + environment.get("PATH", "")
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)
    run_result: Json = None
    executable = project / "build" / "app"
    if process.returncode == 0 and executable.is_file():
        run = subprocess.run([str(executable)], cwd=directory, env=environment,
                             capture_output=True, text=True, check=False)
        run_result = {"status": run.returncode, "stdout": run.stdout, "stderr": run.stderr}
    observation: dict[str, Json] = {
        "status": process.returncode,
        "stdout": process.stdout,
        "stderr": process.stderr,
        "run": run_result,
    }
    return {
        "command": [str(value) for value in command],
        "environment": {"YIANC": environment["YIANC"], "YIAN_ROOT": environment["YIAN_ROOT"]},
        "observation": __normalize(observation, directory, default_library),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def __run(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    if case.fixture:
        return __run_fixture(native, case, directory, raw, default_library, anx)
    if case.group == "format":
        return __run_format(native, case, directory)

    sources: list[str] = []
    for path, contents in case.preexisting:
        destination = directory / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(contents, encoding="utf-8")
    for source in case.sources:
        destination = directory / case.source_prefix / source
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(__ROOT / source, destination)
        if case.newlines:
            text = destination.read_text(encoding="utf-8")
            destination.write_bytes(text.replace("\n", case.newlines).encode())
        sources.append(str(destination))

    source_inputs = {
        source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
        for source in case.sources
    }
    unit: dict[str, Json] | None = None
    arguments = list(case.arguments)
    if "-o" in arguments and "--output-dir" not in arguments:
        arguments.extend(("--output-dir", "."))
    if case.root_option:
        arguments.extend(("--compiler-root", str(default_library.parent.parent)))
    if case.package:
        entry_root = directory / "entry"
        entry_root.mkdir(parents=True, exist_ok=True)
        entry = entry_root / "main.an"
        entry.write_text("fn main() {}\n", encoding="utf-8")
        unit = __write_unit(directory / "unit.json", entry_root, "bin", entry)
        arguments.extend(("--unit", str(directory / "unit.json")))
    elif case.package_sources:
        unit = __write_unit(directory / "unit.json", directory, "bin", Path(sources[0]))
        arguments.extend(("--unit", str(directory / "unit.json")))
    if raw:
        arguments.append("--raw-pointers")

    positional = [] if unit is not None else sources
    command = [*native, *arguments, *(["--"] if case.separator else []), *positional]
    if case.interleave and unit is None:
        command = [*native, sources[0], *arguments, *sources[1:]]
    environment = os.environ.copy()
    for name in ("YIAN_ROOT", "YIAN_LOG_FILE", "YIANC"):
        environment.pop(name, None)
    environment["YIAN_ROOT"] = str(default_library.parent.parent.resolve())
    environment["YIANC"] = native[0]
    environment.update(dict(case.environment))
    process = subprocess.run(command, cwd=directory, env=environment, capture_output=True,
                             text=True, check=False)

    stdout: Json = process.stdout
    if case.json_output:
        try:
            stdout = cast(Json, json.loads(process.stdout))
        except json.JSONDecodeError:
            pass
    artifacts: list[Json] = [
        name
        for name in sorted({
            path.relative_to(directory).as_posix()
            for pattern in case.artifact_patterns
            for path in directory.glob(pattern)
            if path.is_file()
        })
    ]
    result: dict[str, Json] = {
        "status": process.returncode,
        "stdout": stdout,
        "stderr": process.stderr,
        "artifacts": artifacts,
    }
    if unit is not None:
        result["unit"] = cast(Json, unit)
    if case.preexisting:
        result["preserved"] = {
            path: (directory / path).read_text(encoding="utf-8") == contents
            for path, contents in case.preexisting
        }
    expected_error = __expected_error_text(case)
    if expected_error:
        if case.json_output:
            diagnostics = cast(list[dict[str, Json]], stdout.get("diagnostics", [])) if isinstance(stdout, dict) else []
            errors = [item for item in diagnostics if item.get("severity") == "error"]
            rendered_errors = "\n".join(
                " ".join(str(item.get(key, "")) for key in ("code", "message")) for item in errors
            )
            result["expected_error"] = (
                process.returncode == 1
                and bool(errors)
                and expected_error in rendered_errors
            )
            if case.expected_error_count is not None:
                result["expected_error"] = result["expected_error"] is True and len(errors) == case.expected_error_count
            if case.expected_error_code:
                result["expected_error_code"] = process.returncode == 1 and any(
                    item.get("code") == case.expected_error_code for item in errors
                )
        else:
            result["expected_error"] = process.returncode != 0 and expected_error in process.stderr
    if case.group == "format":
        result["source_inputs"] = cast(Json, source_inputs)
        result["sources"] = {
            source: (directory / case.source_prefix / source).read_bytes().decode("utf-8")
            for source in case.sources
        }
    if case.observability == "profile":
        result["profile_measured"] = __profile_measured(directory / "build" / "profile")
    elif case.observability in ("log", "off"):
        log = directory / "build" / "compile.log"
        result["log_created"] = log.is_file()
        contents = log.read_text(encoding="utf-8") if log.is_file() else ""
        result["log_enabled"] = bool(contents)
        result["stderr_logging"] = bool(process.stderr)
    elif case.observability == "dump":
        required = ("tokens.txt", "ast.txt", "hir.txt", "cfg.txt")
        result["dumps"] = {
            name: (directory / "build" / "dump" / name).is_file()
            and (directory / "build" / "dump" / name).stat().st_size > 0
            for name in required
        }
        result["llvm_dump"] = (directory / "build/dump/ir.ll").is_file()

    if case.run and process.returncode == 0:
        executable = directory / case.executable
        if executable.is_file():
            run = subprocess.run([str(executable)], cwd=directory, env=environment,
                                 capture_output=True, text=True, check=False)
            result["run"] = {"status": run.returncode, "stdout": run.stdout, "stderr": run.stderr}
        else:
            result["run"] = "missing executable"
    return {
        "command": [str(value) for value in command],
        "observation": __normalize(result, directory, default_library),
        "raw_stdout": process.stdout,
        "raw_stderr": process.stderr,
    }


def run_case(
    native: list[str],
    case: Case,
    directory: Path,
    raw: bool,
    default_library: Path,
    anx: list[str] | None,
) -> dict[str, Json]:
    """Run one native compiler or package case in an isolated work directory."""
    return __run(native, case, directory, raw, default_library, anx)


__ANALYSIS_ERRORS = frozenset({
    "nonfinite-cast", "bool-float-cast", "bool-integer-constant-error",
    "bool-integer-casts", "division-by-zero", "negative-shift", "multiple-errors",
    "stage-error-order", "syntax-error", "entry-errors", "unicode-range",
    "nested-witness", "character-witness",
})
__CLI_ERRORS = frozenset({
    "strict-entry-first", "missing-package-entry", "log-invalid-spec", "empty-output-dir",
    "no-input", "invalid-option", "invalid-optimization",
    "invalid-unit", "invalid-library", "empty-library", "unicode-library",
    "nonalnum-library", "no-main-exe", "no-main-ll", "no-main-bc",
})
__NATIVE_ERRORS = frozenset({
    "blocked-output-directory", "missing-native-tool", "failed-native-tool",
    "boolean-conversion", "boolean-integer-conversion",
})


def __expects_error(case: Case) -> bool:
    if case.expected_error or case.name in __ANALYSIS_ERRORS | __CLI_ERRORS | __NATIVE_ERRORS:
        return True
    return any(source.endswith(".err.an") for source in case.sources)


def __expected_error_text(case: Case) -> str:
    if case.expected_error:
        return case.expected_error
    for source in case.sources:
        path = Path(source)
        if path.parts[:3] != ("verification", "language", "basic") or not path.name.endswith(".err.an"):
            continue
        relative = Path(*path.parts[3:])
        expected_name = relative.with_name(relative.name[:-7] + ".an.ans")
        expected = __ROOT / "verification/language/output/basic" / expected_name
        if expected.is_file():
            return expected.read_text(encoding="utf-8").rstrip("\n")
    return ""


def __output_expectation(source: str) -> tuple[int, str] | None:
    path = Path(source)
    if path.parts[:3] == ("verification", "language", "basic"):
        relative = Path(*path.parts[3:])
        if relative.name.endswith(".err.an"):
            relative = relative.with_name(relative.name[:-7] + ".an")
        expected = __ROOT / "verification/language/output/basic" / (relative.as_posix() + ".ans")
    elif path.parts[:3] == ("verification", "language", "safety"):
        relative = Path(*path.parts[3:])
        expected = __ROOT / "verification/language/output/safety" / (relative.as_posix() + ".ans")
    else:
        return None
    if not expected.is_file():
        return (0, "")
    text = expected.read_text(encoding="utf-8").rstrip("\n")
    if text.startswith("Exit code "):
        header, _, text = text.partition("\n")
        return (int(header.removeprefix("Exit code ")), text)
    return (0, text)


def __format_expected(case: Case, source: str) -> str | None:
    path = __ROOT / source
    expected = path.with_name(path.stem + ".expected.an")
    if expected.is_file():
        return expected.read_text(encoding="utf-8")
    return None


def oracle_passes(case: Case, record: dict[str, Json]) -> bool:
    """Check one native observation against a fixed source, output or behavior oracle."""
    observation = cast(dict[str, Json], record["observation"])
    status = observation.get("status")
    expects_error = __expects_error(case)

    if case.group == "format":
        source_texts = observation.get("sources")
        source_inputs = observation.get("source_inputs")
        if not isinstance(source_texts, dict):
            return False
        for source in case.sources:
            arguments = set(case.arguments)
            actual = source_texts.get(source)
            original = source_inputs.get(source) if isinstance(source_inputs, dict) else None
            if not isinstance(actual, str) or not isinstance(original, str):
                return False
            if case.name.startswith("crlf-format-"):
                normalized_path = "<work>/" + "/".join(part for part in (case.source_prefix, source) if part)
                formatted = __format_expected(case, source)
                if formatted is None:
                    return False
                if "--check" in arguments:
                    expected_stdout = normalized_path + "\n1 of 1 file(s) need formatting\n"
                    return status == 1 and actual == original and "\r" in original and observation.get("stdout") == expected_stdout
                if "--write" in arguments:
                    expected_stdout = "1 file(s) checked, 1 rewritten\n"
                    return status == 0 and actual == formatted and "\r" not in actual and observation.get("stdout") == expected_stdout
                output = observation.get("stdout")
                return status == 0 and output == formatted and "\r" not in output
            formatted = __format_expected(case, source)
            if formatted is None:
                return False
            if "--write" in arguments:
                expected_stdout = f"1 file(s) checked, {1 if original != formatted else 0} rewritten\n"
                if status != 0 or actual != formatted or observation.get("stdout") != expected_stdout:
                    return False
            elif "--check" in arguments:
                expected_status = 0 if original == formatted else 1
                expected_stdout = ""
                if original != formatted:
                    expected_stdout += "<work>/" + "/".join(part for part in (case.source_prefix, source) if part) + "\n"
                changed = 1 if original != formatted else 0
                expected_stdout += f"{changed} of 1 file(s) need formatting\n"
                if status != expected_status or actual != original or observation.get("stdout") != expected_stdout:
                    return False
            else:
                if status != 0 or observation.get("stdout") != formatted:
                    return False
        return True

    if case.group == "analyze":
        stderr = observation.get("stderr")
        stdout = observation.get("stdout")
        if not isinstance(stderr, str) or not isinstance(stdout, str):
            return False
        if expects_error:
            if status == 0:
                return False
            expected = __expected_error_text(case)
            if expected and expected not in stderr:
                return False
            if case.expected_error_code and f"error[{case.expected_error_code}]" not in stderr:
                return False
            if case.expected_error_count is not None and stderr.count("error[") != case.expected_error_count:
                return False
            return True
        if status != 0:
            return False
        if case.name in {"pattern-warnings", "existing-warning"}:
            return "warning[" in stderr
        return stdout == ""

    if case.group == "cli":
        if expects_error:
            if not isinstance(status, int) or status == 0:
                return False
            result = observation.get("stdout")
            if isinstance(result, dict):
                diagnostics = result.get("diagnostics")
                if result.get("ok") is not False or not isinstance(diagnostics, list):
                    return False
                if not any(isinstance(item, dict) and item.get("severity") == "error" for item in diagnostics):
                    return False
            elif not observation.get("stderr"):
                return False
            if __expected_error_text(case) and observation.get("expected_error") is not True:
                return False
            return True
        return status == 0

    if case.group == "observability":
        if case.observability == "profile":
            return status == 0 and observation.get("profile_measured") is True
        if case.observability == "dump":
            dumps = observation.get("dumps")
            if not isinstance(dumps, dict):
                return False
            if case.name == "dump-parse-failure":
                return (
                    status != 0
                    and all(value is False for value in dumps.values())
                    and observation.get("llvm_dump") is False
                )
            if case.name == "dump-none":
                return (
                    status == 0
                    and dumps.get("tokens.txt") is True
                    and dumps.get("ast.txt") is True
                    and dumps.get("hir.txt") is True
                    and dumps.get("cfg.txt") is False
                    and observation.get("llvm_dump") is False
                )
            return (
                status == 0
                and all(value is True for value in dumps.values())
                and observation.get("llvm_dump") is False
            )
        if case.observability == "off":
            return status == 0 and observation.get("log_enabled") is False and observation.get("stderr_logging") is False
        return status == 0 and observation.get("log_created") is True and observation.get("log_enabled") is True

    if expects_error:
        if not isinstance(status, int) or status == 0:
            return False
        if __expected_error_text(case) and observation.get("expected_error") is not True:
            return False
        if case.preexisting and not all(cast(dict[str, Json], observation.get("preserved", {})).values()):
            return False
        return True
    if status != 0:
        return False
    if case.run:
        run = observation.get("run")
        if not isinstance(run, dict):
            return False
        expected = __output_expectation(case.sources[0]) if case.sources else (0, "")
        if expected is not None:
            expected_status, expected_output = expected
            actual_output = cast(str, run.get("stdout", ""))
            actual_error = cast(str, run.get("stderr", ""))
            if run.get("status") != expected_status:
                return False
            if expected_status == 0 and actual_output.rstrip("\n") != expected_output:
                return False
            if expected_status != 0 and (actual_output + actual_error).rstrip("\n") != expected_output:
                return False
        elif run.get("status") != 0 or run.get("stdout") != "" or run.get("stderr") != "":
            return False
    if case.package:
        return status == 0 and isinstance(observation.get("unit"), dict)
    if case.group == "native":
        expected_artifact = {
            "output-exe": "result",
            "default-output-exe": "build/a.out",
            "output-ll": "result",
            "default-output-ll": "build/a.ll",
            "output-bc": "result",
            "default-output-bc": "build/a.bc",
            "output-obj": "result.o",
            "default-output-obj": "build/access.o",
            "output-asm": "result.s",
            "default-output-asm": "access.s",
            "output-space": "result with space",
            "output-extension": "result.old",
        }.get(case.name)
        artifacts = observation.get("artifacts")
        if expected_artifact is not None and (
            not isinstance(artifacts, list) or expected_artifact not in artifacts
        ):
            return False
        if case.name == "blocked-output-directory":
            preserved = observation.get("preserved")
            return isinstance(preserved, dict) and preserved.get("result") is True
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", required=True, help="Native yianc executable.")
    parser.add_argument("--anx", help="Native anx executable for package build cases.")
    parser.add_argument("--formatter", help="Native yian-fmt executable for format cases.")
    parser.add_argument("--groups", default="analyze,cli,frontend,format,native,observability")
    parser.add_argument("--filter", default="")
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--full-corpus", action="store_true", help="include all nonexperimental basic frontend sources")
    parser.add_argument("--full-analysis", action="store_true", help="include semantic analysis cases from the basic suite")
    parser.add_argument("--failed-from", type=Path, help="select cases that failed in a previous native report")
    args = parser.parse_args(namespace=__Arguments())

    try:
        native_path = resolve_native(args.native)
    except NativeToolError as error:
        parser.error(str(error))
    native = [str(native_path)]
    installed_root = native_path.parent.parent / "share/yian"
    native_library = installed_root / "lib/src"
    if not native_library.is_dir():
        native_library = __ROOT / "toolchain/lib/src"

    available = __cases()
    if args.full_analysis:
        from run_tests import discover_tests

        for test in discover_tests():
            if "experimental" in Path(test.name).parts:
                continue
            available.append(Case(
                "analysis-" + test.name,
                "analyze",
                tuple(path.relative_to(__ROOT).as_posix() for path in test.source_files),
                ("--check", *test.compiler_args),
                expected_error=test.expected_substring,
                expected_exit_code=test.expected_exit_code,
                expected_output=test.expected_output,
            ))
    if args.full_corpus:
        for source in sorted((__ROOT / "verification/language/basic").rglob("*.an")):
            if "experimental" in source.parts or source.name.endswith(".err.an"):
                continue
            name = source.relative_to(__ROOT).as_posix()
            available.append(Case("corpus-" + name, "analyze", (name,), ("--check",)))

    if len({case.name for case in available}) != len(available):
        parser.error("case names must be unique")
    if args.failed_from:
        try:
            previous = cast(dict[str, Json], json.loads(args.failed_from.read_text(encoding="utf-8")))
            previous_cases = cast(list[dict[str, Json]], previous["cases"])
        except (OSError, json.JSONDecodeError, KeyError, TypeError) as error:
            parser.error(f"cannot read previous report {args.failed_from}: {error}")
        failed_names = {
            cast(str, item["case"])
            for item in previous_cases
            if item.get("passed") is False and isinstance(item.get("case"), str)
        }
        missing = failed_names - {case.name for case in available}
        if missing:
            parser.error("previous failures are absent from this corpus: " + ", ".join(sorted(missing)))
        available = [case for case in available if case.name in failed_names]

    groups = set(args.groups.split(","))
    selected = [case for case in available if case.group in groups and args.filter in case.name]
    if not selected:
        parser.error("no matching cases; an empty native oracle selection is not a verification")
    anx_command: list[str] | None = None
    if any(case.fixture for case in selected):
        if not args.anx:
            parser.error("--anx PATH is required when the selection contains a package build case")
        try:
            anx_command = [str(resolve_native(args.anx))]
        except NativeToolError as error:
            parser.error(str(error))
    formatter_path: Path | None = None
    if any(case.group == "format" for case in selected):
        if not args.formatter:
            parser.error("--formatter PATH is required when the selection contains a format case")
        try:
            formatter_path = resolve_native(args.formatter)
        except NativeToolError as error:
            parser.error(str(error))

    revision = subprocess.run(
        ["git", "rev-parse", "HEAD"], cwd=__ROOT, text=True, capture_output=True, check=False
    ).stdout.strip()
    changes = subprocess.run(
        ["git", "status", "--porcelain"], cwd=__ROOT, text=True, capture_output=True, check=False
    ).stdout
    source_identity = file_sha256(native_path)
    records: list[Json] = []
    failures = 0
    args.report.parent.mkdir(parents=True, exist_ok=True)
    failure_log = args.report.with_suffix(".failures.jsonl")
    failure_log.write_text("", encoding="utf-8")

    for case in selected:
        modes = (False,) if case.group == "format" else case.target_modes
        for raw in modes:
            mode = "none" if case.group == "format" else ("raw" if raw else "fat")
            with tempfile.TemporaryDirectory(prefix="yian-native-parity-") as temporary:
                program = [str(formatter_path)] if case.group == "format" else native
                observed = run_case(
                    program,
                    case,
                    Path(temporary),
                    raw,
                    native_library,
                    anx_command,
                )
            passed = oracle_passes(case, observed)
            record: dict[str, Json] = {
                "case": case.name,
                "group": case.group,
                "pointer_mode": mode,
                "native": observed,
                "oracle_passed": passed,
                "passed": passed,
            }
            records.append(record)
            if not passed:
                with failure_log.open("a", encoding="utf-8") as stream:
                    stream.write(json.dumps(record, ensure_ascii=False) + "\n")
            print(f"{'PASS' if passed else 'FAIL'} {case.name}@{mode}", flush=True)
            failures += not passed

    report: dict[str, Json] = {
        "format": 2,
        "mode": "native-oracle",
        "revision": revision,
        "source_worktree": changes,
        "native": str(native_path),
        "native_sha256": source_identity,
        "native_source_sha256": component_source_sha256(__ROOT, "yianc"),
        "anx": anx_command[0] if anx_command else None,
        "formatter": str(formatter_path) if formatter_path else None,
        "formatter_sha256": file_sha256(formatter_path) if formatter_path else None,
        "formatter_source_sha256": component_source_sha256(__ROOT, "yian-fmt") if formatter_path else None,
        "total": len(records),
        "failures": failures,
        "cases": records,
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Total: {len(records)}; failures: {failures}; report: {args.report}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
