#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/types"
TARGET_FILE="${TARGET_DIR}/telemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
export interface ConnectionOpenEvent {
  type: 'connection_open';
  timestamp: string;
  key: string;
  localIp: string;
  localPort: number;
  destIp: string;
  destPort: number;
  process: string;
  pid: number;
  state: string;
  latitude: number;
  longitude: number;
  city: string;
  country: string;
}

export interface ConnectionCloseEvent {
  type: 'connection_close';
  timestamp: string;
  key: string;
}

export interface HeartbeatEvent {
  type: 'heartbeat';
  timestamp: string;
}

export type TelemetryMessage = ConnectionOpenEvent | ConnectionCloseEvent | HeartbeatEvent;

/**
 * Visual arc representation rendered on the 3D globe
 */
export interface GlobeArc {
  key: string;
  startLat: number;
  startLng: number;
  endLat: number;
  endLng: number;
  color: [string, string];
  process: string;
  destIp: string;
  destPort: number;
  city: string;
  country: string;
}

/**
 * Pulse point marker rendered at the destination coordinates
 */
export interface GlobePoint {
  lat: number;
  lng: number;
  size: number;
  color: string;
  label: string;
}
EOF

echo "Done. ${TARGET_FILE} created successfully."