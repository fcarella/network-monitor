#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE} so higher arcs rise more vertically..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old = """    // Symmetrical fan angle from vertical (degrees -> radians)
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
      const apexAlt = count === 1 ? baseAlt : clamp(startAlt + idx * stepAlt, minAlt, maxAlt);"""

new = """    // Max outward tilt from vertical (applied to lowest arcs; tallest arc is always 0°)
    let maxTiltDeg = 0;
    if (count === 2) {
      maxTiltDeg = 28;
    } else if (count === 3) {
      maxTiltDeg = 38;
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
      // Higher arcs lean less; the tallest arc rises strictly vertically (0°)
      const heightProgress = count > 1 ? idx / (count - 1) : 1;
      const side = idx % 2 === 0 ? -1 : 1;
      const tiltDeg = side * (1 - heightProgress) * maxTiltDeg;
      const tiltRad = (tiltDeg * Math.PI) / 180;
      const apexAlt = count === 1 ? baseAlt : clamp(startAlt + idx * stepAlt, minAlt, maxAlt);"""

if old not in text:
    print("Error: expected block not found in NetworkGlobe.tsx", file=sys.stderr)
    sys.exit(1)

path.write_text(text.replace(old, new, 1), encoding="utf-8")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."
