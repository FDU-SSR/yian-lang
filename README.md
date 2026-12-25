# YIAN

YIAN is a statically typed programming language. Its compiler, formatter and package manager are written in YIAN and live in the root `yianc/`, `fmt/` and `anx/` packages. Their shared JSON, TOML, LLVM, FFI, codec and protocol libraries live under `bootstrap/`.

## Requirements

- Linux x86-64.
- Python 3.12+ and llvmlite 0.49+ for the initial native compiler build.
- LLVM 22, clang 22, `llvm-config`, and a C toolchain for compilation and linking.

The installed `yianc`, `anx`, `yian-fmt`, and `yian-lsp` commands are native executables. The language server and `anx fmt` invoke the installed formatter; the language server uses the same installed toolchain resources and LLVM runtime libraries.

For a fresh development environment, install the Python dependencies for bootstrapping from the requirements file, then install the LLVM and native C build tools system-wide:

```bash
conda create -n yian-env python=3.12 -y
conda activate yian-env
python -m pip install -r python/requirements.txt
bash scripts/setup_llvm_toolchain.sh
export YIAN_CC=/usr/lib/llvm-22/bin/clang
```

`setup_llvm_toolchain.sh` does not depend on Python. It installs missing LLVM 22 tools from the official `apt.llvm.org` repository and native C build tools from the distribution repository using `sudo`, then switches unversioned LLVM commands to version 22. Use `--check` to report the current state without installing anything. The script does not install Python packages.

## Install

Build and install native `yianc`, `anx`, `yian-fmt`, the standard library, and the runtime from this checkout:

```bash
conda run --no-capture-output -n yian-env bash scripts/bootstrap_toolchain.sh \
  --prefix "$HOME/.local" --python python
```

The cold bootstrap does not build the language server. If you also need `yian-lsp`, refresh the complete native toolchain with the newly installed native seeds:

```bash
scripts/refresh_toolchain.sh --anx "$HOME/.local/bin/anx" \
  --yianc "$HOME/.local/bin/yianc" --prefix "$HOME/.local"
"$HOME/.local/bin/yian-lsp" --version
```

The server analyzes source in fat mode by default. Set `yian.languageServer.args` to `["--raw-pointers"]` in the VS Code settings to analyze raw-pointer targets.

Remove only the language server while keeping the compiler tools and shared resources, or remove the complete managed installation:

```bash
scripts/uninstall.sh --lsp-only --prefix "$HOME/.local"
scripts/uninstall.sh --prefix "$HOME/.local"
```

The cold bootstrap builds raw `yianc` and `anx` with the Python recovery compiler from their fixed source closures, then builds raw `yian-fmt` with the staged `anx`. It never selects installed `yianc`, `anx`, or `yian-fmt` from `PATH` and does not build the language server. The warm refresh freezes a matched native `yianc`/`anx` seed pair, builds the new raw/O2 `yianc` and `anx` with that pair, then builds raw/O2 `yian-fmt` and `yian-lsp` with the new pair. It verifies the formatter smoke check and a stdio handshake against staged resources, and publishes the complete set transactionally.

If working native `yianc` and `anx` commands are already available, refresh the full native toolchain, including the language server, without a Python runtime:

```bash
scripts/refresh_toolchain.sh --anx "$HOME/.local/bin/anx" --yianc "$HOME/.local/bin/yianc" --prefix "$HOME/.local"
```

## Compile YIAN programs

`yianc` compiles one `.an` file and adds the standard library from the configured resource roots. Use
`anx build` for multi-file projects. For manual handoff, `--unit` describes one package's sources and dependency
artifacts, and `--link` links a program object against the selected artifacts:

```bash
yianc tests/basic/array/assign.an
yianc -t ll tests/basic/array/assign.an -o assign.ll
yianc --log --log-spec "main=DEBUG" tests/basic/array/assign.an
```

See the [compiler CLI guide](yianc/docs/compile_script.md) for targets, single-package and link descriptors,
analysis, and diagnostics.

## Format sources

`yian-fmt` formats `.an` sources with the native frontend and needs no standard-library or package-descriptor input:

```bash
yian-fmt src/main.an              # Print one formatted file.
yian-fmt --write src              # Rewrite files in a directory.
yian-fmt --check src              # List files that need formatting; exit 1 on differences.
yian-fmt --stdin --stdin-filepath src/main.an < src/main.an
```

Exit codes are `0` success, `1` formatting differences under `--check`, `2` usage/IO/runtime failure, and `3`
lexical or syntax failure. `anx fmt` and the language server run the same command as a subprocess; they select
it with a nonempty `YIAN_FMT`, then the calling executable's directory, then `PATH`. See the
[formatter guide](docs/manual/28.formatter.md) for the layout rules, known limitations, and checks.

## Use anx

`anx` manages projects, local dependencies, builds, tests, formatting, and package graphs:

```bash
anx new myapp
cd myapp
anx run
anx build --profile       # Save compiler pass timings under build/profile/<run-id>/.
anx run --profile         # Build, save compiler statistics, and run.
anx check
anx test
anx fmt --check
anx graph --json
```

Packages declare local dependencies in `package.anx` and import them by package name.
`anx build`, `run`, `check`, and `test` reuse unchanged package artifacts from
`<project>/build/.anx-cache/v1/` and recompile only affected packages; `--log` bypasses reuse.
See the [anx guide](docs/anx/index.md).

## Run checks

The test runner uses the already installed native compiler tools and never builds or refreshes them. It runs fat and raw target modes by default; `--pointer-mode fat|raw` selects one mode. The safety suite reports raw cases as N/A because raw pointers do not provide the runtime checks those cases exercise. Prepare a current installation explicitly with the cold or warm toolchain entry before selecting native/package suites:

The examples below select the complete test matrix. In repository work, inspect suite selection and nested package-test effects and obtain explicit authorization before running broad checks. The LSP `--mode check` command runs the default protocol scenarios in both pointer modes; `--mode infrastructure` runs bootstrap package tests, all unit tests, formatter checks, and runtime normal/sanitized checks without running the protocol scenarios.

```bash
conda run --no-capture-output -n yian-env python scripts/run_tests.py --all -q
```

Check the native language-server protocol against standalone, JSON-package, and compiler-package workspaces:

```bash
PATH="$HOME/.local/bin:$PATH" \
  conda run --no-capture-output -n yian-env python scripts/check_lsp.py --mode check
```

## Documentation

The [CVE witness dataset](cve/README.md) contains 40 C projects and 40
vulnerable YIAN projects built with anx, independently of `tests/`.
All 40 cases have a `cve/<id>/README.md` documenting the C-to-YIAN translation; seventeen
are source-mapped to upstream records and the rest are earlier minimized
witnesses audited under the same pair contract. Select an exact
case with `python scripts/run_cve.py --case CVE-2021-33304`; `--list` and
`--check-layout` inspect the dataset without compiling or running it.

- [C-to-YIAN syntax rewriting rules](docs/c-to-yian.md)
- [Language reference](docs/grammar/index.md)
- [anx guide](docs/anx/index.md)
- [Compiler developer manual](yianc/docs/index.md)
- [Toolchain developer manual](docs/manual/index.md)
- [Language-server installation and manual verification](docs/manual/27.language_server.md)
- [Quick start](docs/grammar/00.quick_start.md)
- [Language and tooling overview](docs/proposal.md)
- [Memory-safety model](docs/security.md)
- [Lean 4 memory-safety proofs](proof/README.md)
- [Type inference rules — proof sketch](docs/type-inference-proof.md)
