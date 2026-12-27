#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -f "web/src/utils/telemetryModel.ts" ]]; then
  TARGET="web/src/utils/telemetryModel.ts"
elif [[ -f "src/utils/telemetryModel.ts" ]]; then
  TARGET="src/utils/telemetryModel.ts"
else
  echo "Error: Could not find src/utils/telemetryModel.ts. Run from repo root or web/." >&2
  exit 1
fi

cat <<'EOF' > "$TARGET"
/**
 * @file telemetryModel.ts
 * @brief Pure telemetry transformation helpers for connection lifecycle decay,
 *        Netlink throughput weighting, thermal color grading, coordinate trunking,
 *        atypical port classification, and Top Talkers / Top ASNs aggregation.
 */
import type { GlobeArc, GlobePoint, TrackedConnection } from '../types/telemetry';

/** Duration over which a closed socket linearly fades from opacity 1.0 to 0.0 before removal. */
export const FADE_DURATION_MS = 3000;
/** Interval driving decay opacity interpolation and idle-rate expiration. */
export const TICK_INTERVAL_MS = 80;
/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */
export const RATE_STALE_MS = 2500;

/** Visual severity tier for highlighted non-standard or elevated-risk egress ports. */
export type PortSeverity = 'amber' | 'rose';

/** Classification badge metadata for a notable destination TCP port. */
export interface PortBadge {
  port: number;
  tag: string;
  label: string;
  severity: PortSeverity;
}

/** Ranked aggregate entry used by the Summary drawer tab (Top Processes / Top ASNs). */
export interface TopTalkerEntry {
  key: string;
  label: string;
  bytes: number;
  bytesPerSec: number;
  share: number;
  socketCount: number;
}

/** Aggregated Top Talkers and Top ASNs snapshot derived from tracked sockets. */
export interface TopTalkersSummary {
  processes: TopTalkerEntry[];
  asns: TopTalkerEntry[];
  totalBytes: number;
  totalBytesPerSec: number;
}

/** Inputs required to derive filtered 3D globe arcs, points, and aggregate rate metrics. */
export interface DeriveTelemetryParams {
  connections: ReadonlyMap<string, TrackedConnection>;
  selectedProcess: string | null;
  /** Optional process names hidden from rendered arcs/points (case-insensitive). */
  mutedProcesses?: ReadonlySet<string>;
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
 * Classifies notable non-standard or elevated-risk destination TCP ports for subtle UI badges.
 * Standard web/mail/DNS ports (e.g., 443, 80, 53) return `null` to keep displays uncluttered.
 */
export function classifyPort(port: number): PortBadge | null {
  if (!Number.isFinite(port) || port <= 0) return null;

  if ((port >= 6881 && port <= 6889) || port === 51413) {
    return { port, tag: 'P2P', label: `:${port} [P2P]`, severity: 'amber' };
  }

  switch (port) {
    case 21:
      return { port, tag: 'FTP', label: ':21 [FTP]', severity: 'rose' };
    case 22:
      return { port, tag: 'SSH', label: ':22 [SSH]', severity: 'amber' };
    case 23:
      return { port, tag: 'TELNET', label: ':23 [TELNET]', severity: 'rose' };
    case 1080:
    case 3128:
      return { port, tag: 'PROXY', label: `:${port} [PROXY]`, severity: 'amber' };
    case 3389:
      return { port, tag: 'RDP', label: ':3389 [RDP]', severity: 'rose' };
    case 5900:
    case 5901:
      return { port, tag: 'VNC', label: `:${port} [VNC]`, severity: 'rose' };
    case 6667:
    case 6697:
      return { port, tag: 'IRC', label: `:${port} [IRC]`, severity: 'amber' };
    case 8000:
    case 8080:
    case 8443:
    case 8888:
      return { port, tag: 'ALT-HTTP', label: `:${port} [ALT-HTTP]`, severity: 'rose' };
    case 9050:
    case 9150:
      return { port, tag: 'TOR', label: `:${port} [TOR]`, severity: 'rose' };
    default:
      return null;
  }
}

/**
 * Maps relative traffic share (`0.0`–`1.0`) and decay opacity into a `[start, end]` RGBA gradient.
 * Tiers align with the Analyze Mode legend: cyan (<5%), amber (5–20%), rose/white (>20%).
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
 * Computes ranked Top Processes and Top ASNs using the same weighted traffic-share formula
 * as the globe thermal tiers.
 */
export function computeTopTalkers(
  connections: ReadonlyMap<string, TrackedConnection>,
  limit = 5
): TopTalkersSummary {
  let totalBytes = 0;
  let totalBytesPerSec = 0;
  const totalSockets = connections.size;

  const procMap = new Map<string, { label: string; bytes: number; rate: number; count: number }>();
  const asnMap = new Map<string, { label: string; bytes: number; rate: number; count: number }>();

  connections.forEach((conn) => {
    const rate = conn.status === 'active' ? conn.bytesPerSec : 0;
    totalBytes += conn.bytes;
    totalBytesPerSec += rate;

    const procLabel = conn.process?.trim() || 'unknown';
    const procKey = procLabel.toLowerCase();
    const procEntry = procMap.get(procKey);
    if (procEntry) {
      procEntry.bytes += conn.bytes;
      procEntry.rate += rate;
      procEntry.count += 1;
    } else {
      procMap.set(procKey, { label: procLabel, bytes: conn.bytes, rate, count: 1 });
    }

    const asnLabel = formatAsnLabel(conn.asn, conn.org);
    const asnKey = asnLabel.toLowerCase();
    const asnEntry = asnMap.get(asnKey);
    if (asnEntry) {
      asnEntry.bytes += conn.bytes;
      asnEntry.rate += rate;
      asnEntry.count += 1;
    } else {
      asnMap.set(asnKey, { label: asnLabel, bytes: conn.bytes, rate, count: 1 });
    }
  });

  const toRanked = (
    map: Map<string, { label: string; bytes: number; rate: number; count: number }>
  ): TopTalkerEntry[] => {
    const list: TopTalkerEntry[] = [];
    map.forEach((val, key) => {
      list.push({
        key,
        label: val.label,
        bytes: val.bytes,
        bytesPerSec: val.rate,
        share: computeTrafficShare(val.bytes, val.rate, totalBytes, totalBytesPerSec, totalSockets),
        socketCount: val.count,
      });
    });

    list.sort((a, b) => {
      if (b.share !== a.share) return b.share - a.share;
      if (b.bytesPerSec !== a.bytesPerSec) return b.bytesPerSec - a.bytesPerSec;
      if (b.bytes !== a.bytes) return b.bytes - a.bytes;
      return a.label.localeCompare(b.label);
    });

    return list.slice(0, Math.max(1, limit));
  };

  return {
    processes: toRanked(procMap),
    asns: toRanked(asnMap),
    totalBytes,
    totalBytesPerSec,
  };
}

/**
 * Derives filtered exploded or coordinate-trunked `GlobeArc` and `GlobePoint` models.
 * Excludes Null Island `(0, 0)` coordinates and keeps traffic-share denominators global across
 * all tracked sockets even when a process solo filter or mute set is active.
 */
export function deriveGlobeTelemetry({
  connections,
  selectedProcess,
  mutedProcesses,
  isTrunked,
  hostLat,
  hostLng,
}: DeriveTelemetryParams): DerivedTelemetryResult {
  let totalHostBytes = 0;
  let totalHostRate = 0;
  let liveSockets = 0;

  const mutedLower = new Set<string>();
  if (mutedProcesses && mutedProcesses.size > 0) {
    mutedProcesses.forEach((proc) => mutedLower.add(proc.toLowerCase()));
  }
  const selectedLower = selectedProcess ? selectedProcess.toLowerCase() : null;

  const filtered: TrackedConnection[] = [];
  connections.forEach((conn) => {
    totalHostBytes += conn.bytes;
    if (conn.status === 'active') {
      liveSockets += 1;
      totalHostRate += conn.bytesPerSec;
    }

    const procLower = (conn.process || '').toLowerCase();
    if (selectedLower && procLower !== selectedLower) {
      return;
    }
    if (!selectedLower && mutedLower.has(procLower)) {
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
      const portBadge = classifyPort(conn.destPort);
      const portSuffix = portBadge
        ? ` <span style="color:${portBadge.severity === 'rose' ? '#fb7185' : '#fbbf24'}">${escapeHtml(portBadge.label)}</span>`
        : '';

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
        label: `<b>[${escapeHtml(conn.process)}]</b> ${escapeHtml(conn.city || 'Unknown')}, ${escapeHtml(conn.country || '??')}<br/>${escapeHtml(conn.destIp)}:${conn.destPort}${portSuffix}<br/>${escapeHtml(asnLabel)}<br/>${formatByteCount(conn.bytes)} · ${formatByteRate(conn.bytesPerSec)}`,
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

echo "Updated $TARGET"