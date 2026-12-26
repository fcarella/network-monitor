#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/HostOriginResolver.cpp"

echo "Fixing QLatin1Char warning in ${TARGET_FILE}..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old_code = "if (orgStr.startsWith(QLatin1Char('AS'), Qt::CaseInsensitive)) {"
new_code = 'if (orgStr.startsWith(QStringLiteral("AS"), Qt::CaseInsensitive)) {'

if old_code not in text:
    print("Error: expected block not found", file=sys.stderr)
    sys.exit(1)

path.write_text(text.replace(old_code, new_code, 1), encoding="utf-8")
print("Successfully fixed QLatin1Char warning.")
PYEOF

echo "Done."