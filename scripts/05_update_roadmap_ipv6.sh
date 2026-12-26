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

# 2. Check off IPv6 coverage
old_ipv6 = "- [ ] Parse `/proc/net/tcp6` for IPv6 outbound connections (including IPv4-mapped IPv6 addresses)"
new_ipv6 = "- [x] Dual-stack IPv6 monitoring via `AF_INET6` Netlink `SOCK_DIAG` (and `/proc/net/tcp6` fallback), IPv4-mapped normalization (`::ffff:x.x.x.x`), bracketed `[ip]:port` keys, and global unicast (`2000::/3`) filtering"

if old_ipv6 in text:
    text = text.replace(old_ipv6, new_ipv6, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${ROADMAP_FILE} updated successfully."
head -n 6 "${ROADMAP_FILE}"
grep -n "Dual-stack IPv6" "${ROADMAP_FILE}"