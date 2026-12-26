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

# 2. Check off verified Display Mode items
replacements = [
    (
        "- [ ] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden/minimal city labels",
        "- [x] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden city labels",
    ),
    (
        "- [ ] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag, resumes on idle)",
        "- [x] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag/wheel, resumes after 4.5s idle)",
    ),
]

for old, new in replacements:
    if old in text:
        text = text.replace(old, new, 1)

# 3. Record custom Three.js tilted 3D arc renderer under Completed Frontend
frontend_anchor = "### Frontend (`web/`)\n"
arc_item = (
    "- [x] Custom Three.js exact-anchor tilted 3D arcs (`CubicBezierCurve3` + `TubeGeometry`, vertex-color gradients, in-place fade decay, raycast hover tooltips, deterministic lanes, stepped heights, height-proportional tilt with tallest arc strictly vertical)\n"
)
if frontend_anchor in text and "Custom Three.js exact-anchor tilted 3D arcs" not in text:
    insert_at = text.find("\n\n", text.find(frontend_anchor))
    if insert_at != -1:
        text = text[:insert_at] + "\n" + arc_item.rstrip("\n") + text[insert_at:]

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "Display Mode visual profile\|Smart pendulum camera sweep\|Custom Three.js exact-anchor" "${ROADMAP_FILE}"
