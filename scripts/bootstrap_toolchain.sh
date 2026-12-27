#!/usr/bin/env bash
# Build and install the complete native toolchain without relying on installed native tools.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX="${PREFIX:-}"

usage() {
    cat <<'EOF'
Build and install the complete native toolchain from this checkout using the Python reference compiler.

Usage: scripts/bootstrap_toolchain.sh [options]

Options:
  --prefix PATH  Installation prefix (default: $HOME/.local; PREFIX is honored).
  -h, --help     Show this help.

Requires Python 3.12+ available as python3, llvmlite 0.49+ linked to LLVM 22,
and llvm-config, clang and llvm-ar from LLVM 22. The Python recovery compiler
builds raw yianc and anx from their fixed package closures; the seed anx then
builds raw yian-fmt and yian-lsp. The formatter smoke check and LSP
initialization handshake must pass before the complete toolchain is published.
The workflow does not use installed yianc, anx, yian-fmt or yian-lsp commands.
EOF
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prefix)
            [[ $# -ge 2 ]] || die "--prefix requires a path"
            PREFIX="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1 (try --help)"
            ;;
    esac
done

command -v python3 >/dev/null 2>&1 || die "Python 3 was not found: python3"
BUILD_PYTHON="$(command -v python3)"

if [[ -z "$PREFIX" ]]; then
    [[ -n "${HOME:-}" ]] || die "HOME is unset; pass --prefix PATH"
    PREFIX="$HOME/.local"
fi
if [[ "$PREFIX" != /* ]]; then
    PREFIX="$PWD/$PREFIX"
fi

exec "$BUILD_PYTHON" "$ROOT_DIR/scripts/_toolchain/cold.py" \
    --root "$ROOT_DIR" --prefix "$PREFIX"
