#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/ConnectionMonitor.h"

if [[ ! -f "${TARGET_FILE}" ]]; then
    echo "Error: file not found: ${TARGET_FILE}" >&2
    exit 1
fi

echo "Updating header documentation in ${TARGET_FILE}..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old_header = """/**
 * @file ConnectionMonitor.h
 * @brief Host TCP socket scanner, public-route filter, and /proc process attribution API.
 *
 * @note Header/implementation sync status: this header declares the Netlink/traffic-counter
 *       interface, while @c ConnectionMonitor.cpp currently still implements the older
 *       @c /proc/net/tcp-only methods and @c QSet<QString> tracking set.
 */"""

new_header = """/**
 * @file ConnectionMonitor.h
 * @brief Host TCP socket monitor using Linux NETLINK_SOCK_DIAG (with /proc/net/tcp fallback),
 *        public-route filtering, real tcp_info byte counters, and /proc process attribution.
 *
 * @note Must be driven from a single Qt event-loop thread; internal state is not mutex-guarded.
 *       The fallback path emits zeroed byte counters and omits @c trafficUpdated samples.
 */"""

if old_header not in text:
    print("Error: expected stale header doc block not found.", file=sys.stderr)
    sys.exit(1)

text = text.replace(old_header, new_header, 1)

old_sample = """/**
 * @brief Per-socket cumulative byte counters and computed throughput rate.
 */"""

new_sample = """/**
 * @brief Per-socket cumulative byte counters and computed throughput rate.
 * @note Emitted only when @c bytesSent or @c bytesReceived advances since the previous scan.
 */"""

if old_sample in text:
    text = text.replace(old_sample, new_sample, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${TARGET_FILE} updated (comments only; no logic or signature changes)."
