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

# 1. Update or insert Last Update line at top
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

# 2. Check off completed ASN & hover/label items
replacements = [
    (
        "- [ ] Add `asn` and `org` fields to `src/types/telemetry.ts` and `GlobeArc` / `GlobePoint`",
        "- [x] Add `asn` and `org` fields to `src/types/telemetry.ts` and `GlobeArc` / `GlobePoint` (plus trunked `orgs[]`)",
    ),
    (
        "- [ ] Display `[AS<num> <org>]` tags in globe hover tooltips and the Analyze Mode live stream",
        "- [x] Display `[AS<num> <org>]` tags in globe hover tooltips (arc/point/label) and the Analyze Mode live stream",
    ),
    (
        "- [ ] Add ASN / Organization grouping or search filtering in Analyze Mode",
        "- [x] Add live search filtering (ASN, org, IP, port, city, process) in Analyze Mode\n- [x] Scale `globe.gl` arc stroke to angular degrees (`0.20°–1.10°`), add persistent city labels, and decouple layer rebuilds from 80ms ticks",
    ),
]

for old, new in replacements:
    if old in text:
        text = text.replace(old, new, 1)

# 3. Add Display Mode visual profile & smart camera sweep backlog items
display_anchor = "### Display Mode UX\n"
new_display_items = (
    "- [ ] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden/minimal city labels\n"
    "- [ ] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag, resumes on idle)\n"
)
if display_anchor in text and "Smart pendulum camera sweep" not in text:
    text = text.replace(display_anchor, display_anchor + new_display_items, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
