#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE} with distinct stepped arc heights..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

replacements = [
    (
        "  const controlHeight = clamp(neededRadialLift / Math.max(0.54, Math.cos(tiltRad)), 0.14 * R, 0.92 * R);",
        "  const controlHeight = clamp(neededRadialLift / Math.max(0.54, Math.cos(tiltRad)), 0.10 * R, 1.20 * R);",
    ),
    (
        """    // Symmetrical fan angle from vertical (degrees -> radians)
    let maxTiltDeg = 0;
    if (count === 2) {
      maxTiltDeg = 24;
    } else if (count === 3) {
      maxTiltDeg = 34;
    } else if (count > 3) {
      maxTiltDeg = 54;
    }

    destArcs.forEach((arc, idx) => {
      const normalized = count > 1 ? (idx / (count - 1)) * 2 - 1 : 0; // [-1, 1]
      const tiltRad = (normalized * maxTiltDeg * Math.PI) / 180;

      // Center arches rise slightly higher while outer arches fan outward at lower angles
      const heightJitter = count > 1 ? (1 - Math.abs(normalized)) * 0.08 + idx * 0.012 : 0;
      const apexAlt = clamp(baseAlt + heightJitter, 0.14, 0.48);""",
        """    // Deterministic ordering so sockets keep stable lanes as peers open/close
    destArcs.sort((a, b) => a.key.localeCompare(b.key));

    // Symmetrical fan angle from vertical (degrees -> radians)
    let maxTiltDeg = 0;
    if (count === 2) {
      maxTiltDeg = 22;
    } else if (count === 3) {
      maxTiltDeg = 32;
    } else if (count > 3) {
      maxTiltDeg = 52;
    }

    // Distinct stepped heights across the bundle (always visible even for 2 arcs)
    const minAlt = mode === 'display' ? 0.16 : 0.12;
    const maxAlt = mode === 'display' ? 0.56 : 0.48;
    const maxStep = mode === 'display' ? 0.18 : 0.16;
    const centerAlt = mode === 'display' ? 0.34 : 0.25;
    const totalSpan = count > 1 ? Math.min(maxAlt - minAlt, (count - 1) * maxStep) : 0;
    const stepAlt = count > 1 ? totalSpan / (count - 1) : 0;
    const startAlt = clamp(centerAlt - totalSpan / 2, minAlt, maxAlt - totalSpan);

    destArcs.forEach((arc, idx) => {
      const normalized = count > 1 ? (idx / (count - 1)) * 2 - 1 : 0; // [-1, 1]
      const tiltRad = (normalized * maxTiltDeg * Math.PI) / 180;
      const apexAlt = count === 1 ? baseAlt : clamp(startAlt + idx * stepAlt, minAlt, maxAlt);""",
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
