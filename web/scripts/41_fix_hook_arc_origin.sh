#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/hooks/useNetworkTelemetry.ts"

echo "Patching arc start coordinates and host_info dedupe in ${TARGET_FILE}..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old_start = """          startLat: hostLat,
          startLng: hostLng,"""
new_start = """          startLat: hostLocation.lat,
          startLng: hostLocation.lng,"""

count = text.count(old_start)
if count != 2:
    print(f"Error: expected 2 occurrences of startLat/startLng using hostLat/hostLng, found {count}.", file=sys.stderr)
    sys.exit(1)

text = text.replace(old_start, new_start)

old_set = """            setHostLocation({
              lat: data.latitude,
              lng: data.longitude,
              city: data.city,
              country: data.country,
              publicIp: data.publicIp,
              isValid: true,
            });"""

new_set = """            setHostLocation((prev) =>
              prev.isValid &&
              prev.lat === data.latitude &&
              prev.lng === data.longitude &&
              prev.city === data.city &&
              prev.country === data.country &&
              prev.publicIp === data.publicIp
                ? prev
                : {
                    lat: data.latitude,
                    lng: data.longitude,
                    city: data.city,
                    country: data.country,
                    publicIp: data.publicIp,
                    isValid: true,
                  }
            );"""

if old_set in text:
    text = text.replace(old_set, new_set, 1)

path.write_text(text, encoding="utf-8")
print("Patched both arc origins and host_info dedupe successfully.")
PYEOF

echo "Done. ${TARGET_FILE} updated successfully."