#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/components/NetworkGlobe.tsx"

echo "Patching ${TARGET_FILE} to size dynamically via ResizeObserver..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

replacements = [
    (
        """      .width(window.innerWidth)
      .height(window.innerHeight)""",
        """      .width(Math.max(1, container.clientWidth || window.innerWidth))
      .height(Math.max(1, container.clientHeight || window.innerHeight))""",
    ),
    (
        """    const handleResize = () => {
      if (globeInstanceRef.current) {
        globeInstanceRef.current
          .width(window.innerWidth)
          .height(window.innerHeight);
      }
    };

    container.addEventListener('pointermove', onPointerMove);
    container.addEventListener('pointerleave', onPointerLeave);
    window.addEventListener('resize', handleResize);

    return () => {
      window.removeEventListener('resize', handleResize);""",
        """    const syncSize = () => {
      if (!globeInstanceRef.current) return;
      const rect = container.getBoundingClientRect();
      const width = Math.max(1, Math.floor(rect.width));
      const height = Math.max(1, Math.floor(rect.height));
      globeInstanceRef.current.width(width).height(height);
    };

    // Track the parent pane size so collapsing/expanding Analyze Mode docks keeps the globe centered.
    const resizeObserver = new ResizeObserver(() => {
      syncSize();
    });
    resizeObserver.observe(container);

    container.addEventListener('pointermove', onPointerMove);
    container.addEventListener('pointerleave', onPointerLeave);
    window.addEventListener('resize', syncSize);
    syncSize();

    return () => {
      resizeObserver.disconnect();
      window.removeEventListener('resize', syncSize);""",
    ),
    (
        """      <div
        ref={containerRef}
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          width: '100vw',
          height: '100vh',
          overflow: 'hidden',
          backgroundColor: '#030712',
        }}
      />""",
        """      <div
        ref={containerRef}
        style={{
          position: 'relative',
          width: '100%',
          height: '100%',
          overflow: 'hidden',
          backgroundColor: '#030712',
        }}
      />""",
    ),
]

for old, new in replacements:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
print("Patched NetworkGlobe.tsx successfully.")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."