#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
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

# 2. Check off dynamic host origin detection
old_host = "- [ ] Auto-detect host origin coordinates (accounting for active VPN exit vs. physical location) instead of hardcoded Ottawa coordinates"
new_host = "- [x] Auto-detect host origin coordinates via `HostOriginResolver` (live `ipinfo.io/json` with local MaxMind fallback, 60s refresh, `host_info` replay on client connect, dynamic arc/pin/HUD anchoring without WebGL teardown)"

if old_host in text:
    text = text.replace(old_host, new_host, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "HostOriginResolver" "${ROADMAP_FILE}"