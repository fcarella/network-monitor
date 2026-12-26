#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/NetworkGlobe.tsx"

echo "Updating ${TARGET_FILE} with live byte/rate tooltips and dynamic radius buckets..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old_tooltip = """/** Builds escaped HTML tooltip markup describing an individual socket or aggregated trunk arc. */
function formatArcTooltip(arc: GlobeArc): string {
  const city = escapeHtml(arc.city || 'Unknown');
  const country = escapeHtml(arc.country || '??');
  const orgSummary =
    arc.orgs.length > 0
      ? arc.orgs.slice(0, 2).join(', ') + (arc.orgs.length > 2 ? ` +${arc.orgs.length - 2}` : '')
      : 'Unknown ASN';
  const header =
    arc.connectionCount > 1
      ? `<b>${city}, ${country}</b><br/><b>[TRUNK ×${arc.connectionCount}]</b> ${escapeHtml(arc.process)}`
      : `<b>[${escapeHtml(arc.process)}]</b> ${city}, ${country}<br/>${escapeHtml(arc.destIp)}:${arc.destPort}`;
  const status = arc.isDecaying ? ' <i>(Terminating...)</i>' : '';

  return `${header}<br/>${escapeHtml(orgSummary)}<br/>Share: ${(arc.trafficShare * 100).toFixed(1)}%${status}`;
}"""

new_tooltip = """/** Formats cumulative byte counts into compact human-readable units. */
function formatByteCount(bytes: number): string {
  if (bytes < 1024) return `${Math.round(bytes)} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

/** Formats instantaneous throughput into `B/s`, `KB/s`, or `MB/s`. */
function formatByteRate(bytesPerSec: number): string {
  return `${formatByteCount(bytesPerSec)}/s`;
}

/** Builds escaped HTML tooltip markup describing an individual socket or aggregated trunk arc. */
function formatArcTooltip(arc: GlobeArc): string {
  const city = escapeHtml(arc.city || 'Unknown');
  const country = escapeHtml(arc.country || '??');
  const orgSummary =
    arc.orgs.length > 0
      ? arc.orgs.slice(0, 2).join(', ') + (arc.orgs.length > 2 ? ` +${arc.orgs.length - 2}` : '')
      : 'Unknown ASN';
  const header =
    arc.connectionCount > 1
      ? `<b>${city}, ${country}</b><br/><b>[TRUNK ×${arc.connectionCount}]</b> ${escapeHtml(arc.process)}`
      : `<b>[${escapeHtml(arc.process)}]</b> ${city}, ${country}<br/>${escapeHtml(arc.destIp)}:${arc.destPort}`;
  const status = arc.isDecaying ? ' <i>(Terminating...)</i>' : '';
  const metrics = `${formatByteCount(arc.totalBytes)} · ${formatByteRate(arc.bytesPerSec)} (${(arc.trafficShare * 100).toFixed(1)}%)`;

  return `${header}<br/>${escapeHtml(orgSummary)}<br/>${metrics}${status}`;
}"""

old_struct_key = "const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}`).sort().join('|')}`;"
new_struct_key = "const arcsStructKey = `${mode}|${arcs.map((a) => `${a.key}:${a.connectionCount}:${a.isDecaying ? 1 : 0}:${Math.round(a.stroke * 2)}`).sort().join('|')}`;"

for old, new in [(old_tooltip, new_tooltip), (old_struct_key, new_struct_key)]:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."