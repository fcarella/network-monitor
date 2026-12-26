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

# 2. Check off completed Netlink kernel byte counter items
replacements = [
    (
        "- [ ] Replace simulated frontend byte growth with real socket counters via Linux Netlink `NETLINK_INET_DIAG` / `tcp_info` (`tcpi_bytes_acked`, `tcpi_bytes_received`)",
        "- [x] Replace simulated frontend byte growth with real socket counters via Linux Netlink `NETLINK_SOCK_DIAG` / `tcp_info` (`tcpi_bytes_acked`, `tcpi_bytes_received`) with `/proc/net/tcp` fallback",
    ),
    (
        "- [ ] Emit periodic `traffic_update` frames for active sockets",
        "- [x] Emit periodic batched `traffic_update` frames with `bytesSent`, `bytesReceived`, and `bytesPerSec` for active sockets",
    ),
    (
        "- [ ] Drive arc stroke width, thermal color, and live KB/s readouts from real throughput",
        "- [x] Drive arc stroke width, thermal color, tooltips, and live `THROUGHPUT` readouts from real Netlink throughput (with 2.5s idle-rate expiration)",
    ),
]

for old, new in replacements:
    if old in text:
        text = text.replace(old, new, 1)

# 3. Record completed Doxygen & JSDoc documentation pass under Environment & Tooling
tooling_anchor = "### Environment & Tooling\n"
doc_item = "- [x] AI-friendly Doxygen (`daemon/netmon-daemon/src/`) and JSDoc (`web/src/`) documentation across all source files\n"
if tooling_anchor in text and "AI-friendly Doxygen" not in text:
    insert_at = text.find("\n\n", text.find(tooling_anchor))
    if insert_at != -1:
        text = text[:insert_at] + "\n" + doc_item.rstrip("\n") + text[insert_at:]

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "NETLINK_SOCK_DIAG\|traffic_update\|THROUGHPUT\|AI-friendly Doxygen" "${ROADMAP_FILE}"