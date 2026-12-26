#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

mkdir -p "${WEB_DIR}/src/utils"

cat << 'EOF' > "${WEB_DIR}/src/utils/telemetryModel.ts"
/**
 * @file telemetryModel.ts
 * @brief Pure telemetry transformation helpers for connection lifecycle decay,
 *        Netlink throughput weighting, thermal color grading, and coordinate trunking.
 */
import type { GlobeArc, GlobePoint, TrackedConnection } from '../types/telemetry';

/** Duration over which a closed socket linearly fades from opacity 1.0 to 0.0 before removal. */
export const FADE_DURATION_MS = 3000;
/** Interval driving decay opacity interpolation and idle-rate expiration. */
export const TICK_INTERVAL_MS = 80;
/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */
export const RATE_STALE_MS = 2500;

/** Inputs required to derive filtered 3D globe arcs, points, and aggregate rate metrics. */
export interface DeriveTelemetryParams {
  connections: ReadonlyMap<string, TrackedConnection>;
  selectedProcess: string | null;
  isTrunked: boolean;
  hostLat: number;
  hostLng: number;
}

/** Derived render models and aggregate counters consumed by `NetworkGlobe` and HUD overlays. */
export interface DerivedTelemetryResult {
  arcs: GlobeArc[];
  points: GlobePoint[];
  liveSocketCount: number;
  totalBytesPerSec: number;
}

/**
 * Maps relative traffic share (`0.0`–`1.0`) and decay opacity into a `[start, end]` RGBA gradient.
 * Tiers align with the Analyze Mode legend: cyan (<5%), amber (5–20%), magenta/white (>20%).
 */
export function getThermalColor(share: number, opacity: number): [string, string] {
  if (share < 0.05) {
    return [
      `rgba(14, 165, 233, ${(0.55 * opacity).toFixed(3)})`,
      `rgba(56, 189, 248, ${(0.80 * opacity).toFixed(3)})`,
    ];
  }
  if (share < 0.20) {
    return [
      `rgba(245, 158, 11, ${(0.80 * opacity).toFixed(3)})`,
      `rgba(251, 191, 36, ${(0.95 * opacity).toFixed(3)})`,
    ];
  }
  return [
    `rgba(244, 63, 94, ${(0.95 * opacity).toFixed(3)})`,
    `rgba(255, 255, 255, ${(1.00 * opacity).toFixed(3)})`,
  ];
}

/** Formats optional GeoLite2-ASN fields into a consistent `AS<num> <org>` display label. */
export function formatAsnLabel(asn?: number, org?: string): string {
  const trimmedOrg = org?.trim();
  if (asn && asn > 0 && trimmedOrg) {
    return `AS${asn} ${trimmedOrg}`;
  }
  if (asn && asn > 0) {
    return `AS${asn}`;
  }
  if (trimmedOrg) {
    return trimmedOrg;
  }
  return 'Unknown ASN';
}

/** Formats cumulative byte counts into compact human-readable units. */
export function formatByteCount(bytes: number): string {
  if (bytes < 1024) return `${Math.round(bytes)} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

/** Formats instantaneous throughput into `B/s`, `KB/s`, or `MB/s`. */
export function formatByteRate(bytesPerSec: number): string {
  return `${formatByteCount(bytesPerSec)}/s`;
}

/** Escapes dynamic strings before interpolating into HTML tooltips rendered by `globe.gl`. */
export function escapeHtml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/** Returns the ~110 m coordinate bucket key used for trunking and city-level inspection. */
export function makeCoordKey(lat: number, lng: number): string {
  return `${lat.toFixed(3)},${lng.toFixed(3)}`;
}

/**
 * Computes normalized traffic share (`0.0`–`1.0`) blending live throughput (80%) and cumulative
 * bytes (20%) when transfers are active, falling back to cumulative share when all sockets are idle.
 */
export function computeTrafficShare(
  bytes: number,
  bytesPerSec: number,
  totalBytes: number,
  totalBytesPerSec: number,
  totalSocketCount: number
): number {
  if (totalBytesPerSec > 0) {
    const rateShare = bytesPerSec / totalBytesPerSec;
    const byteShare = totalBytes > 0 ? bytes / totalBytes : 0;
    return rateShare * 0.8 + byteShare * 0.2;
  }
  if (totalBytes > 0) {
    return bytes / totalBytes;
  }
  return totalSocketCount > 0 ? 1 / totalSocketCount : 0;
}

/**
 * Advances socket fade-out opacity and expires stale instantaneous rates at `nowMs`.
 * Returns the original `prev` Map reference unchanged when no socket updates occur so React
 * state setters can bail out without re-rendering.
 */
export function advanceConnectionLifecycle(
  prev: Map<string, TrackedConnection>,
  nowMs: number
): Map<string, TrackedConnection> {
  if (prev.size === 0) return prev;

  const next = new Map(prev);
  let changed = false;

  next.forEach((conn, key) => {
    if (conn.status === 'decaying') {
      const elapsed = nowMs - (conn.closedAt ?? nowMs);

      if (elapsed >= FADE_DURATION_MS) {
        next.delete(key);
        changed = true;
      } else {
        const newOpacity = Math.max(0, 1 - elapsed / FADE_DURATION_MS);
        if (Math.abs(newOpacity - conn.opacity) > 0.03) {
          next.set(key, { ...conn, opacity: newOpacity });
          changed = true;
        }
      }
    } else if (conn.bytesPerSec > 0 && nowMs - conn.lastTrafficAt >= RATE_STALE_MS) {
      // Daemon suppresses zero-delta samples; expire stale throughput once a socket goes quiet.
      next.set(key, { ...conn, bytesPerSec: 0 });
      changed = true;
    }
  });

  return changed ? next : prev;
}

/**
 * Derives filtered exploded or coordinate-trunked `GlobeArc` and `GlobePoint` models.
 * Excludes Null Island `(0, 0)` coordinates and keeps traffic-share denominators global across
 * all tracked sockets even when a process filter is active.
 */
export function deriveGlobeTelemetry({
  connections,
  selectedProcess,
  isTrunked,
  hostLat,
  hostLng,
}: DeriveTelemetryParams): DerivedTelemetryResult {
  let totalHostBytes = 0;
  let totalHostRate = 0;
  let liveSockets = 0;

  const filtered: TrackedConnection[] = [];
  connections.forEach((conn) => {
    totalHostBytes += conn.bytes;
    if (conn.status === 'active') {
      liveSockets += 1;
      totalHostRate += conn.bytesPerSec;
    }

    if (selectedProcess && conn.process.toLowerCase() !== selectedProcess.toLowerCase()) {
      return;
    }
    if ((conn.latitude === 0 && conn.longitude === 0) || conn.opacity <= 0.02) {
      return;
    }

    filtered.push(conn);
  });

  const totalSockets = connections.size;
  const arcList: GlobeArc[] = [];
  const pointList: GlobePoint[] = [];

  if (!isTrunked) {
    filtered.forEach((conn) => {
      const trafficShare = computeTrafficShare(
        conn.bytes,
        conn.bytesPerSec,
        totalHostBytes,
        totalHostRate,
        totalSockets
      );
      const stroke = Number((0.8 + Math.min(trafficShare * 8, 1) * 3.7).toFixed(2));
      const color = getThermalColor(trafficShare, conn.opacity);
      const asnLabel = formatAsnLabel(conn.asn, conn.org);

      arcList.push({
        key: conn.key,
        startLat: hostLat,
        startLng: hostLng,
        endLat: conn.latitude,
        endLng: conn.longitude,
        color,
        stroke,
        process: conn.process,
        processes: [conn.process],
        connectionCount: 1,
        destIp: conn.destIp,
        destPort: conn.destPort,
        city: conn.city,
        country: conn.country,
        asn: conn.asn,
        org: conn.org,
        orgs: [asnLabel],
        totalBytes: conn.bytes,
        bytesPerSec: conn.bytesPerSec,
        trafficShare,
        isDecaying: conn.status === 'decaying',
      });

      pointList.push({
        lat: conn.latitude,
        lng: conn.longitude,
        size: Math.min(0.8, 0.3 + stroke * 0.1),
        color: color[1],
        opacity: conn.opacity,
        connectionCount: 1,
        coordKey: makeCoordKey(conn.latitude, conn.longitude),
        city: conn.city,
        country: conn.country,
        label: `<b>[${escapeHtml(conn.process)}]</b> ${escapeHtml(conn.city || 'Unknown')}, ${escapeHtml(conn.country || '??')}<br/>${escapeHtml(conn.destIp)}:${conn.destPort}<br/>${escapeHtml(asnLabel)}<br/>${formatByteCount(conn.bytes)} · ${formatByteRate(conn.bytesPerSec)}`,
      });
    });
  } else {
    const groups = new Map<string, TrackedConnection[]>();

    filtered.forEach((conn) => {
      const coordKey = makeCoordKey(conn.latitude, conn.longitude);
      const existing = groups.get(coordKey) || [];
      existing.push(conn);
      groups.set(coordKey, existing);
    });

    groups.forEach((group, coordKey) => {
      const first = group[0];
      const trunkBytes = group.reduce((sum, c) => sum + c.bytes, 0);
      const trunkRate = group.reduce((sum, c) => sum + c.bytesPerSec, 0);
      const trafficShare = computeTrafficShare(
        trunkBytes,
        trunkRate,
        totalHostBytes,
        totalHostRate,
        totalSockets
      );
      const maxOpacity = Math.max(...group.map((c) => c.opacity));
      const allDecaying = group.every((c) => c.status === 'decaying');

      const uniqueProcesses = Array.from(new Set(group.map((c) => c.process)));
      const procSummary =
        uniqueProcesses.slice(0, 3).join(', ') + (uniqueProcesses.length > 3 ? '...' : '');

      const uniqueOrgs = Array.from(new Set(group.map((c) => formatAsnLabel(c.asn, c.org))));
      const orgSummary =
        uniqueOrgs.slice(0, 2).join(', ') +
        (uniqueOrgs.length > 2 ? ` +${uniqueOrgs.length - 2}` : '');

      const densityFactor = Math.log2(group.length + 1) * 0.9;
      const bandwidthFactor = Math.min(trafficShare * 7, 2.5);
      const stroke = Number(Math.min(6.0, 1.0 + densityFactor + bandwidthFactor).toFixed(2));

      const color = getThermalColor(trafficShare, maxOpacity);

      arcList.push({
        key: `trunk-${coordKey}`,
        startLat: hostLat,
        startLng: hostLng,
        endLat: first.latitude,
        endLng: first.longitude,
        color,
        stroke,
        process: procSummary,
        processes: uniqueProcesses,
        connectionCount: group.length,
        destIp: first.destIp,
        destPort: first.destPort,
        city: first.city,
        country: first.country,
        asn: first.asn,
        org: first.org,
        orgs: uniqueOrgs,
        totalBytes: trunkBytes,
        bytesPerSec: trunkRate,
        trafficShare,
        isDecaying: allDecaying,
      });

      pointList.push({
        lat: first.latitude,
        lng: first.longitude,
        size: Math.min(1.0, 0.4 + stroke * 0.12),
        color: color[1],
        opacity: maxOpacity,
        connectionCount: group.length,
        coordKey,
        city: first.city,
        country: first.country,
        label: `<b>${escapeHtml(first.city || 'Unknown')}, ${escapeHtml(first.country || '??')}</b><br/><b>[TRUNK ×${group.length}]</b> ${escapeHtml(procSummary)}<br/>${escapeHtml(orgSummary)}<br/>${formatByteCount(trunkBytes)} · ${formatByteRate(trunkRate)} (${(trafficShare * 100).toFixed(1)}%)`,
      });
    });
  }

  return {
    arcs: arcList,
    points: pointList,
    liveSocketCount: liveSockets,
    totalBytesPerSec: totalHostRate,
  };
}
EOF

echo "Created src/utils/telemetryModel.ts"