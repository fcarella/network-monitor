#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/ConnectionMonitor.cpp"

if [[ ! -f "${TARGET_FILE}" ]]; then
    echo "Error: file not found: ${TARGET_FILE}" >&2
    exit 1
fi

python3 - "${TARGET_FILE}" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

old = """struct FdGuard {
    int fd{-1};
    ~FdGuard()"""

new = """struct FdGuard {
    int fd{-1};
    explicit FdGuard(int f = -1) : fd(f) {}
    ~FdGuard()"""

if new in text:
    print("FdGuard constructor already present; no change needed.")
    sys.exit(0)

if old not in text:
    print("Error: expected FdGuard definition not found.", file=sys.stderr)
    sys.exit(1)

path.write_text(text.replace(old, new, 1), encoding="utf-8")
print(f"Patched FdGuard constructor in {path}")
PY

cmake --build "${DAEMON_DIR}/builds/Qt-6.11.2-linux-g++-x86_64_from_PATH/Debug"
