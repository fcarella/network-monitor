#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/types"
TARGET_FILE="${TARGET_DIR}/telemetry.ts"

echo "Updating ${TARGET_FILE} with decay and traffic metrics..."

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
  bytes?: number;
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
 * An active connection managed locally with lifecycle decay and traffic weighting
 */
export interface TrackedConnection extends ConnectionOpenEvent {
  status: 'active' | 'decaying';
  closedAt?: number;
  bytes: number;
  trafficShare: number; // 0.0 to 1.0 (percentage of overall host traffic)
  opacity: number;      // 1.0 down to 0.0 during decay
}

/**
 * 3D Arc representation with dynamic thickness and thermal styling
 */
export interface GlobeArc {
  key: string;
  startLat: number;
  startLng: number;
  endLat: number;
  endLng: number;
  color: [string, string];
  stroke: number;       // Scaled thickness (0.6px to 4.5px) based on traffic share
  process: string;
  destIp: string;
  destPort: number;
  city: string;
  country: string;
  trafficShare: number;
  isDecaying: boolean;
}

/**
 * Pulse point marker rendered at remote endpoints
 */
export interface GlobePoint {
  lat: number;
  lng: number;
  size: number;
  color: string;
  label: string;
  opacity?: number;
}
EOF

echo "Done. ${TARGET_FILE} updated successfully."