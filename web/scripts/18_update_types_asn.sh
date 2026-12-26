#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/types"
TARGET_FILE="${TARGET_DIR}/telemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with ASN and Organization fields..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
export type AppMode = 'analyze' | 'display';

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
  asn?: number;
  org?: string;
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
 * An active socket connection tracked locally with decay and throughput stats
 */
export interface TrackedConnection extends ConnectionOpenEvent {
  status: 'active' | 'decaying';
  closedAt?: number;
  bytes: number;
  trafficShare: number;
  opacity: number;
}

/**
 * 3D Arc representation supporting both individual and aggregated trunk conduits
 */
export interface GlobeArc {
  key: string;
  startLat: number;
  startLng: number;
  endLat: number;
  endLng: number;
  color: [string, string];
  stroke: number;
  process: string;
  processes: string[];     // All unique processes grouped in this trunk
  connectionCount: number; // e.g., 18 parallel sockets in this conduit
  destIp: string;
  destPort: number;
  city: string;
  country: string;
  asn?: number;
  org?: string;
  orgs: string[];          // All unique ASN/organization tags grouped in this trunk
  trafficShare: number;
  isDecaying: boolean;
}

/**
 * Endpoint landing point marker
 */
export interface GlobePoint {
  lat: number;
  lng: number;
  size: number;
  color: string;
  label: string;
  connectionCount: number;
  opacity?: number;
}
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."
