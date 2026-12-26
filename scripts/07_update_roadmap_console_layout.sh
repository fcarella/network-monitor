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

# 2. Record completed Option A Console Shell layout under Frontend
frontend_anchor = "### Frontend (`web/`)\n"
layout_item = (
    "- [x] Option A Console Shell layout in Analyze Mode: slim top toolbar + process strip, "
    "`ResizeObserver`-driven unoccluded globe pane (stable fiber slot prevents WebGL teardown on mode switch), "
    "and collapsible full-width bottom stream dock (`L` hotkey, expanded by default)\n"
)
if frontend_anchor in text and "Option A Console Shell layout" not in text:
    insert_at = text.find("\n\n", text.find(frontend_anchor))
    if insert_at != -1:
        text = text[:insert_at] + "\n" + layout_item.rstrip("\n") + text[insert_at:]

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "Option A Console Shell layout" "${ROADMAP_FILE}"