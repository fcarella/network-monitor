#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/types/telemetry.ts"

echo "Updating ${TARGET_FILE} with HostInfoEvent..."

cat << 'INNER_EOF' >> "${TARGET_FILE}"

/** Inbound WebSocket event emitted by the daemon providing the host station's exit geolocation. */
export interface HostInfoEvent {
  type: 'host_info';
  timestamp: string;
  publicIp: string;
  latitude: number;
  longitude: number;
  city: string;
  country: string;
  asn?: number;
  org?: string;
  isValid: boolean;
}
INNER_EOF

# Append HostInfoEvent to TelemetryMessage union
sed -i 's/| HeartbeatEvent;/| HeartbeatEvent\n  | HostInfoEvent;/' "${TARGET_FILE}"

echo "Done. ${TARGET_FILE} updated successfully."