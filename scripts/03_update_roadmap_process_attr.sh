#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROADMAP_FILE="${SCRIPT_DIR}/../ROADMAP.md"

if [[ ! -f "${ROADMAP_FILE}" ]]; then
    echo "Error: ${ROADMAP_FILE} not found." >&2
    exit 1
fi

STAMP="$(date '+%Y-%m-%d %H:%M %Z')"
echo "Updating ${ROADMAP_FILE} (${STAMP})..."

ROADMAP_PATH="${ROADMAP_FILE}" STAMP="${STAMP}" python3 - << 'PYEOF'
import os
import re
from pathlib import Path

path = Path(os.environ["ROADMAP_PATH"])
stamp = os.environ["STAMP"]
text = path.read_text(encoding="utf-8")

# 1. Refresh Last Update line at top
if re.search(r"^\*\*Last Update:\*\*.*$", text, flags=re.MULTILINE):
    text = re.sub(
        r"^\*\*Last Update:\*\*.*$",
        f"**Last Update:** {stamp}",
        text,
        count=1,
        flags=re.MULTILINE,
    )
else:
    text = text.replace(
        "# Network Monitor — Roadmap\n",
        f"# Network Monitor — Roadmap\n\n**Last Update:** {stamp}\n",
        1,
    )

# 2. Check off completed Smarter Process Attribution items
replacements = [
    (
        "- [ ] Read `/proc/<pid>/cmdline` (and Flatpak context if present) in `ConnectionMonitor`",
        "- [x] Read `/proc/<pid>/cmdline` (and Flatpak context via `/proc/<pid>/environ` `FLATPAK_ID`) in `ConnectionMonitor`",
    ),
    (
        "- [ ] Surface meaningful app names instead of generic runtime binaries (e.g., `node /app/libexec/stremio/server.js` -> `stremio`, `vite`, etc.)",
        "- [x] Surface meaningful app names instead of generic runtime binaries (e.g., `node /app/libexec/stremio/server.js` -> `stremio`, `vite`, etc.)",
    ),
    (
        "- [ ] Preserve raw `pid` and executable name for drill-down inspection",
        "- [x] Preserve raw `pid`, `rawProcess`, and truncated `cmdline` in `connection_open` JSON payloads",
    ),
]

for old, new in replacements:
    if old in text:
        text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "FLATPAK_ID\|Surface meaningful app names\|Preserve raw" "${ROADMAP_FILE}"
