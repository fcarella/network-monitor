#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/types"
TARGET_FILE="${TARGET_DIR}/telemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with Netlink traffic_update and byte-rate schemas..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file telemetry.ts
 * @brief Shared TypeScript contracts mirroring the netmon-daemon WebSocket JSON protocol
 *        and the derived view models consumed by the 3D globe and HUD overlay.
 */

/** UI operating profile: diagnostic controls ('analyze') or ambient kiosk view ('display'). */
export type AppMode = 'analyze' | 'display';

/**
 * Inbound WebSocket event emitted when the daemon detects a new outbound TCP socket.
 * Field names match the JSON keys serialized by `daemon/netmon-daemon/src/main.cpp`.
 */
export interface ConnectionOpenEvent {
  type: 'connection_open';
  timestamp: string;
  /** Canonical 4-tuple identifier (`localIp:localPort->remoteIp:remotePort`) used to pair open/close events. */
  key: string;
  localIp: string;
  localPort: number;
  destIp: string;
  destPort: number;
  process: string;
  rawProcess?: string;
  cmdline?: string;
  pid: number;
  state: string;
  latitude: number;
  longitude: number;
  city: string;
  country: string;
  /** Autonomous system number from GeoLite2-ASN; 0 or omitted when unresolved. */
  asn?: number;
  /** Autonomous system organization name from GeoLite2-ASN; empty or omitted when unresolved. */
  org?: string;
  /** Initial confirmed outbound bytes from `tcp_info.tcpi_bytes_acked`. */
  bytesSent?: number;
  /** Initial inbound bytes from `tcp_info.tcpi_bytes_received`. */
  bytesReceived?: number;
  /** Legacy fallback byte total if supplied without split sent/received fields. */
  bytes?: number;
}

/** Per-socket byte counters and throughput rate included inside a `TrafficUpdateEvent` batch. */
export interface TrafficSample {
  key: string;
  bytesSent: number;
  bytesReceived: number;
  bytesPerSec: number;
}

/** Batched WebSocket event emitted by the daemon when active socket byte counters advance. */
export interface TrafficUpdateEvent {
  type: 'traffic_update';
  timestamp: string;
  samples: TrafficSample[];
}

/** Inbound WebSocket event emitted when a previously tracked socket leaves the active table. */
export interface ConnectionCloseEvent {
  type: 'connection_close';
  timestamp: string;
  /** Canonical 4-tuple key matching the prior `ConnectionOpenEvent.key`. */
  key: string;
}

/** Periodic keepalive frame emitted by the daemon while at least one WebSocket client is attached. */
export interface HeartbeatEvent {
  type: 'heartbeat';
  timestamp: string;
}

/** Discriminated union of all WebSocket JSON frames handled by `useNetworkTelemetry`. */
export type TelemetryMessage =
  | ConnectionOpenEvent
  | TrafficUpdateEvent
  | ConnectionCloseEvent
  | HeartbeatEvent;

/**
 * Client-side socket record extending `ConnectionOpenEvent` with fade-out decay,
 * cumulative kernel byte counters, and live throughput state.
 */
export interface TrackedConnection extends ConnectionOpenEvent {
  /** Transitions to 'decaying' on close instead of deleting immediately so arcs fade out smoothly. */
  status: 'active' | 'decaying';
  /** Epoch milliseconds when the socket transitioned to 'decaying'. */
  closedAt?: number;
  bytesSent: number;
  bytesReceived: number;
  /** Combined `bytesSent + bytesReceived` used for relative share calculations. */
  bytes: number;
  /** Measured instantaneous throughput (`bytes/sec`) from Netlink counter deltas. */
  bytesPerSec: number;
  /** Epoch milliseconds when this socket last received a non-zero `traffic_update` sample. */
  lastTrafficAt: number;
  /** Fraction of total weighted traffic across all active and decaying sockets (`0.0`–`1.0`). */
  trafficShare: number;
  /** Current visual alpha (`1.0` active, linearly fading to `0.0` during decay). */
  opacity: number;
}

/**
 * Derived 3D arc view model representing either a single socket (exploded view)
 * or multiple sockets aggregated at the same destination coordinate (trunked view).
 */
export interface GlobeArc {
  key: string;
  startLat: number;
  startLng: number;
  endLat: number;
  endLng: number;
  /** Start-to-end RGBA gradient strings encoding thermal traffic tier and current decay opacity. */
  color: [string, string];
  /** Abstract stroke weight derived from traffic share and trunk density; scaled to world units by `NetworkGlobe`. */
  stroke: number;
  process: string;
  /** All unique process labels grouped in this conduit. */
  processes: string[];
  /** Number of parallel sockets represented (1 in exploded mode, >=1 in trunked mode). */
  connectionCount: number;
  destIp: string;
  destPort: number;
  city: string;
  country: string;
  asn?: number;
  org?: string;
  /** All unique formatted ASN/organization tags grouped in this conduit. */
  orgs: string[];
  /** Combined cumulative bytes (`bytesSent + bytesReceived`) for this socket or trunk. */
  totalBytes: number;
  /** Aggregated real-time throughput (`bytes/sec`) for this socket or trunk. */
  bytesPerSec: number;
  trafficShare: number;
  /** True only when the socket (or every socket inside a trunk) is in the fade-out phase. */
  isDecaying: boolean;
}

/** Endpoint landing-point marker rendered on the globe surface at exact city coordinates. */
export interface GlobePoint {
  lat: number;
  lng: number;
  size: number;
  color: string;
  /** HTML tooltip string passed to `globe.gl`; dynamic values must be escaped before interpolation. */
  label: string;
  connectionCount: number;
  opacity?: number;
}
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."