#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/TelemetryOverlay.tsx"

echo "Updating ${TARGET_FILE} with live throughput readouts..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

replacements = [
    (
        """/** Props accepted by `TelemetryOverlay`. */
interface TelemetryOverlayProps {
  mode: AppMode;
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  conduitCount: number;
  availableProcesses: string[];
  selectedProcess: string | null;
  onSelectProcess: (process: string | null) => void;
  isTrunked: boolean;
  onToggleTrunked: () => void;
  recentEvents: ConnectionOpenEvent[];
  hostLocation: { lat: number; lng: number };
}""",
        """/** Props accepted by `TelemetryOverlay`. */
interface TelemetryOverlayProps {
  mode: AppMode;
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  conduitCount: number;
  totalBytesPerSec: number;
  availableProcesses: string[];
  selectedProcess: string | null;
  onSelectProcess: (process: string | null) => void;
  isTrunked: boolean;
  onToggleTrunked: () => void;
  recentEvents: ConnectionOpenEvent[];
  hostLocation: { lat: number; lng: number };
}

/** Formats instantaneous byte throughput into `B/s`, `KB/s`, `MB/s`, or `GB/s`. */
function formatByteRate(bytesPerSec: number): string {
  if (bytesPerSec < 1024) return `${Math.round(bytesPerSec)} B/s`;
  if (bytesPerSec < 1024 * 1024) return `${(bytesPerSec / 1024).toFixed(1)} KB/s`;
  if (bytesPerSec < 1024 * 1024 * 1024) return `${(bytesPerSec / (1024 * 1024)).toFixed(2)} MB/s`;
  return `${(bytesPerSec / (1024 * 1024 * 1024)).toFixed(2)} GB/s`;
}""",
    ),
    (
        """  activeCount,
  conduitCount,
  availableProcesses,""",
        """  activeCount,
  conduitCount,
  totalBytesPerSec,
  availableProcesses,""",
    ),
    (
        """          <span style={styles.displayMetric}>{conduitCount} CONDUITS</span>
          <button""",
        """          <span style={styles.displayMetric}>{conduitCount} CONDUITS</span>
          <span style={styles.displayDivider}>|</span>
          <span style={styles.displayRate}>{formatByteRate(totalBytesPerSec)}</span>
          <button""",
    ),
    (
        """            <div style={styles.metricCard}>
              <span style={styles.metricValue}>{conduitCount}</span>
              <span style={styles.metricLabel}>{isTrunked ? 'TRUNKS' : 'ARCS'}</span>
            </div>
          </div>""",
        """            <div style={styles.metricCard}>
              <span style={styles.metricValue}>{conduitCount}</span>
              <span style={styles.metricLabel}>{isTrunked ? 'TRUNKS' : 'ARCS'}</span>
            </div>

            <div style={styles.metricCard}>
              <span style={{ ...styles.metricValue, color: '#38bdf8' }}>
                {formatByteRate(totalBytesPerSec)}
              </span>
              <span style={styles.metricLabel}>THROUGHPUT</span>
            </div>
          </div>""",
    ),
    (
        """  displayMetric: {
    color: '#cbd5e1',
  },""",
        """  displayMetric: {
    color: '#cbd5e1',
  },
  displayRate: {
    color: '#38bdf8',
    fontWeight: 'bold',
  },""",
    ),
]

for old, new in replacements:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."