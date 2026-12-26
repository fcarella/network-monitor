#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/TelemetryOverlay.tsx"

echo "Patching ${TARGET_FILE} to show dynamic host city, country, and exit IP..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

replacements = [
    (
        """  recentEvents: ConnectionOpenEvent[];
  hostLocation: { lat: number; lng: number };
}""",
        """  recentEvents: ConnectionOpenEvent[];
  hostLocation: {
    lat: number;
    lng: number;
    city?: string;
    country?: string;
    publicIp?: string;
    isValid?: boolean;
  };
}""",
    ),
    (
        """            <span style={styles.stationLabel}>
              HOST: {hostLocation.lat.toFixed(2)}°, {hostLocation.lng.toFixed(2)}°
            </span>""",
        """            <span style={styles.stationLabel}>
              HOST:{' '}
              {[hostLocation.city, hostLocation.country].filter(Boolean).join(', ') || 'Resolving...'}
              {hostLocation.publicIp ? ` · ${hostLocation.publicIp}` : ''}
              {` (${hostLocation.lat.toFixed(2)}°, ${hostLocation.lng.toFixed(2)}°)`}
            </span>""",
    ),
]

for old, new in replacements:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
print("Patched TelemetryOverlay.tsx successfully.")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."