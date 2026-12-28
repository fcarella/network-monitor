/**
 * @file telemetryModel.ts
 * @brief Pure telemetry transformation helpers for connection lifecycle decay,
 *        Netlink throughput weighting, thermal color grading, coordinate trunking,
 *        atypical port classification, Top Talkers aggregation, and AI triage snapshots.
 */
import type {
  ConnectionOpenEvent,
  GlobeArc,
  GlobePoint,
  TrackedConnection,
} from '../types/telemetry';

/** Duration over which a closed socket linearly fades from opacity 1.0 to 0.0 before removal. */
export const FADE_DURATION_MS = 3000;
/** Interval driving decay opacity interpolation and idle-rate expiration. */
export const TICK_INTERVAL_MS = 80;
/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */
export const RATE_STALE_MS = 2500;
/** Rolling retention window for client-side beaconing and burst history. */
export const HISTORY_WINDOW_MS = 10 * 60 * 1000;
/** Maximum historical socket open summaries retained in memory. */
export const MAX_HISTORY_RECORDS = 300;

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

/** Deterministic heuristic anomaly category surfaced to both the UI and local AI prompt. */
export type AnomalyKind =
  | 'port'
  | 'upload-heavy'
  | 'unattributed'
  | 'high-share'
  | 'beaconing'
  | 'burst';

/** Lightweight socket-open summary retained for 10m beaconing/burst detection. */
export interface HistoricalConnectionEvent {
  openedAtMs: number;
  process: string;
  destIp: string;
  destPort: number;
  asnLabel: string;
  city: string;
  country: string;
}

/** Flagged behavioral or port anomaly computed deterministically before LLM triage. */
export interface TelemetryAnomaly {
  key: string;
  kind: AnomalyKind;
  severity: PortSeverity;
  label: string;
  detail: string;
  process?: string;
}

/** Compact JSON payload (~400-700 tokens) summarizing host telemetry for local LLM triage. */
export interface TelemetryAiSnapshot {
  capturedAt: string;
  host: {
    city?: string;
    country?: string;
    publicIp?: string;
  };
  totals: {
    activeSockets: number;
    decayingSockets: number;
    bytesPerSec: number;
    cumulativeBytes: number;
  };
  topProcesses: Array<{
    process: string;
    rate: string;
    bytes: string;
    sharePct: number;
    sockets: number;
  }>;
  topAsns: Array<{
    asn: string;
    rate: string;
    bytes: string;
    sharePct: number;
    sockets: number;
  }>;
  anomalies: TelemetryAnomaly[];
  notableSockets: Array<{
    process: string;
    rawProcess?: string;
    pid: number;
    endpoint: string;
    asn: string;
    location: string;
    sent: string;
    received: string;
    rate: string;
    portTag?: string;
    cmdline?: string;
  }>;
  recentDestinations: string[];
  window10m?: {
    totalOpened: number;
    uniqueDestinations: number;
    topRepeatTargets: string[];
  };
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
 * Builds a deterministic telemetry snapshot and anomaly list sized (~400-700 tokens) for local
 * CPU-bound LLMs (`qwen3:1.7b`) as well as clipboard export.
 */
/**
 * Appends a `connection_open` event to the 10-minute rolling history ring and prunes expired
 * records beyond `HISTORY_WINDOW_MS`.
 */
export function appendHistoryEvent(
  prev: readonly HistoricalConnectionEvent[],
  evt: ConnectionOpenEvent,
  nowMs: number
): HistoricalConnectionEvent[] {
  const cutoff = nowMs - HISTORY_WINDOW_MS;
  const entry: HistoricalConnectionEvent = {
    openedAtMs: nowMs,
    process: evt.process?.trim() || 'unknown',
    destIp: evt.destIp,
    destPort: evt.destPort,
    asnLabel: formatAsnLabel(evt.asn, evt.org),
    city: evt.city || 'Unknown',
    country: evt.country || '??',
  };

  const kept: HistoricalConnectionEvent[] = [entry];
  for (const item of prev) {
    if (kept.length >= MAX_HISTORY_RECORDS) break;
    if (item.openedAtMs >= cutoff) {
      kept.push(item);
    }
  }
  return kept;
}

/**
 * Analyzes the 10-minute rolling connection history for periodic beaconing (steady inter-arrival
 * intervals) and high-frequency connection bursts.
 */
export function detectBeaconingAndBursts(
  history: readonly HistoricalConnectionEvent[],
  nowMs: number
): {
  anomalies: TelemetryAnomaly[];
  totalOpened: number;
  uniqueDestinations: number;
  topRepeatTargets: string[];
} {
  const cutoff = nowMs - HISTORY_WINDOW_MS;
  const groups = new Map<string, HistoricalConnectionEvent[]>();
  const destSet = new Set<string>();
  let totalOpened = 0;

  for (const item of history) {
    if (item.openedAtMs < cutoff) continue;
    totalOpened += 1;
    const endpoint = `${item.destIp}:${item.destPort}`;
    destSet.add(endpoint);
    const groupKey = `${item.process.toLowerCase()}|${endpoint}`;
    const list = groups.get(groupKey);
    if (list) {
      list.push(item);
    } else {
      groups.set(groupKey, [item]);
    }
  }

  const anomalies: TelemetryAnomaly[] = [];
  const repeatSummary: Array<{ count: number; text: string }> = [];

  groups.forEach((items, groupKey) => {
    const first = items[0];
    const endpoint = `${first.destIp}:${first.destPort}`;
    if (items.length >= 2) {
      repeatSummary.push({
        count: items.length,
        text: `${first.process} → ${endpoint} (${items.length}×, ${first.asnLabel})`,
      });
    }

    if (items.length < 4) return;

    const times = items.map((i) => i.openedAtMs).sort((a, b) => a - b);
    const deltas: number[] = [];
    for (let i = 1; i < times.length; i += 1) {
      deltas.push(times[i] - times[i - 1]);
    }

    const meanMs = deltas.reduce((s, d) => s + d, 0) / deltas.length;
    const meanSec = meanMs / 1000;
    const variance =
      deltas.reduce((s, d) => s + (d - meanMs) * (d - meanMs), 0) / deltas.length;
    const cv = meanMs > 0 ? Math.sqrt(variance) / meanMs : 1;

    if (meanSec >= 3 && cv <= 0.35) {
      anomalies.push({
        key: `beacon:${groupKey}`,
        kind: 'beaconing',
        severity: 'rose',
        label: `BEACON ~${Math.round(meanSec)}s`,
        detail: `${first.process} opened ${items.length}× to ${endpoint} (${first.asnLabel}) every ~${Math.round(meanSec)}s`,
        process: first.process,
      });
    } else if (items.length >= 8) {
      anomalies.push({
        key: `burst:${groupKey}`,
        kind: 'burst',
        severity: 'amber',
        label: `BURST ×${items.length}`,
        detail: `${first.process} opened ${items.length}× to ${endpoint} (${first.asnLabel}) in 10m`,
        process: first.process,
      });
    }
  });

  repeatSummary.sort((a, b) => b.count - a.count);

  return {
    anomalies,
    totalOpened,
    uniqueDestinations: destSet.size,
    topRepeatTargets: repeatSummary.slice(0, 4).map((r) => r.text),
  };
}

export function buildTelemetryAiSnapshot(
  connections: ReadonlyMap<string, TrackedConnection>,
  host: { city?: string; country?: string; publicIp?: string },
  recentEvents: readonly ConnectionOpenEvent[],
  historyEvents: readonly HistoricalConnectionEvent[] = [],
  nowMs: number = Date.now()
): TelemetryAiSnapshot {
  const top = computeTopTalkers(connections, 5);
  let activeSockets = 0;
  let decayingSockets = 0;

  const anomalies: TelemetryAnomaly[] = [];
  const seenAnomalyKey = new Set<string>();
  const orderedSockets: TrackedConnection[] = [];

  connections.forEach((conn) => {
    if (conn.status === 'active') activeSockets += 1;
    else decayingSockets += 1;
    orderedSockets.push(conn);

    const portBadge = classifyPort(conn.destPort);
    if (portBadge && !seenAnomalyKey.has(`port:${conn.key}`)) {
      seenAnomalyKey.add(`port:${conn.key}`);
      anomalies.push({
        key: conn.key,
        kind: 'port',
        severity: portBadge.severity,
        label: portBadge.label,
        detail: `${conn.process || 'unknown'} → ${conn.destIp}:${conn.destPort} (${formatAsnLabel(conn.asn, conn.org)})`,
      });
    }

    if (
      conn.bytesSent >= 64 * 1024 &&
      conn.bytesSent > Math.max(conn.bytesReceived * 2, 1) &&
      !seenAnomalyKey.has(`up:${conn.key}`)
    ) {
      seenAnomalyKey.add(`up:${conn.key}`);
      anomalies.push({
        key: conn.key,
        kind: 'upload-heavy',
        severity: 'amber',
        label: 'UPLOAD >2× DOWN',
        detail: `${conn.process || 'unknown'} sent ${formatByteCount(conn.bytesSent)} vs ${formatByteCount(conn.bytesReceived)} received (${conn.destIp}:${conn.destPort})`,
      });
    }

    if (
      (conn.pid <= 0 || conn.process.toLowerCase() === 'unknown') &&
      !seenAnomalyKey.has(`pid:${conn.key}`)
    ) {
      seenAnomalyKey.add(`pid:${conn.key}`);
      anomalies.push({
        key: conn.key,
        kind: 'unattributed',
        severity: 'amber',
        label: 'UNATTRIBUTED PID',
        detail: `${conn.destIp}:${conn.destPort} (${formatAsnLabel(conn.asn, conn.org)})`,
      });
    }
  });

  const historyDiag = detectBeaconingAndBursts(historyEvents, nowMs);
  historyDiag.anomalies.forEach((anom) => anomalies.push(anom));

  top.processes.forEach((proc) => {
    if (proc.share >= 0.45 && proc.bytesPerSec > 0) {
      anomalies.push({
        key: `proc:${proc.key}`,
        kind: 'high-share',
        severity: 'rose',
        label: `${(proc.share * 100).toFixed(0)}% SHARE`,
        detail: `${proc.label} driving ${formatByteRate(proc.bytesPerSec)} across ${proc.socketCount} socket(s)`,
        process: proc.label,
      });
    }
  });

  // Sort sockets by live rate, then cumulative bytes, capping at 8 notable sockets for compact context.
  orderedSockets.sort((a, b) => {
    if (b.bytesPerSec !== a.bytesPerSec) return b.bytesPerSec - a.bytesPerSec;
    return b.bytes - a.bytes;
  });

  const notableSockets = orderedSockets.slice(0, 8).map((conn) => {
    const portBadge = classifyPort(conn.destPort);
    const loc = [conn.city || 'Unknown', conn.country || '??'].filter(Boolean).join(', ');
    return {
      process: conn.process || 'unknown',
      rawProcess: conn.rawProcess && conn.rawProcess !== conn.process ? conn.rawProcess : undefined,
      pid: conn.pid,
      endpoint: `${conn.destIp}:${conn.destPort}`,
      asn: formatAsnLabel(conn.asn, conn.org),
      location: loc,
      sent: formatByteCount(conn.bytesSent),
      received: formatByteCount(conn.bytesReceived),
      rate: formatByteRate(conn.bytesPerSec),
      portTag: portBadge?.label,
      cmdline: conn.cmdline ? conn.cmdline.slice(0, 120) : undefined,
    };
  });

  const recentSet = new Set<string>();
  const recentDestinations: string[] = [];
  for (const evt of recentEvents) {
    const entry = `${evt.process || 'unknown'} → ${evt.destIp}:${evt.destPort} (${formatAsnLabel(evt.asn, evt.org)}, ${evt.city || '??'})`;
    if (!recentSet.has(entry)) {
      recentSet.add(entry);
      recentDestinations.push(entry);
      if (recentDestinations.length >= 6) break;
    }
  }

  return {
    capturedAt: new Date().toISOString(),
    host: {
      city: host.city,
      country: host.country,
      publicIp: host.publicIp,
    },
    totals: {
      activeSockets,
      decayingSockets,
      bytesPerSec: top.totalBytesPerSec,
      cumulativeBytes: top.totalBytes,
    },
    topProcesses: top.processes.map((p) => ({
      process: p.label,
      rate: formatByteRate(p.bytesPerSec),
      bytes: formatByteCount(p.bytes),
      sharePct: Number((p.share * 100).toFixed(1)),
      sockets: p.socketCount,
    })),
    topAsns: top.asns.map((a) => ({
      asn: a.label,
      rate: formatByteRate(a.bytesPerSec),
      bytes: formatByteCount(a.bytes),
      sharePct: Number((a.share * 100).toFixed(1)),
      sockets: a.socketCount,
    })),
    anomalies: anomalies.slice(0, 8),
    notableSockets,
    recentDestinations,
    ...(historyDiag.totalOpened > 0
      ? {
          window10m: {
            totalOpened: historyDiag.totalOpened,
            uniqueDestinations: historyDiag.uniqueDestinations,
            topRepeatTargets: historyDiag.topRepeatTargets,
          },
        }
      : {}),
  };
}

/** Builds a constrained system + user prompt pair for whole-host telemetry triage. */
export function buildSnapshotPrompt(snapshot: TelemetryAiSnapshot): {
  system: string;
  user: string;
} {
  return {
    system:
      'You are a Linux network telemetry analyst for NETMON. Use ONLY facts present in the JSON snapshot. Do not invent protocol mechanisms or unseen details. Be concise and direct.',
    user:
      'Analyze this Linux outbound TCP snapshot and reply with:\n' +
      '1. **Activity Summary** (1-2 sentences on what apps dominate bandwidth)\n' +
      '2. **Notable / Risk Signals** (bullet any flagged anomalies, upload-heavy ratios, unknown PIDs, or non-standard ports—or state "None observed")\n' +
      '3. **What to Check Next** (1 concise actionable check)\n\n' +
      `JSON:\n${JSON.stringify(snapshot)}`,
  };
}

/** Builds a constrained system + user prompt pair explaining a single inspected socket. */
export function buildSocketExplainPrompt(conn: TrackedConnection): {
  system: string;
  user: string;
} {
  const portBadge = classifyPort(conn.destPort);
  const payload = {
    process: conn.process || 'unknown',
    rawProcess: conn.rawProcess,
    pid: conn.pid,
    state: conn.status === 'active' ? conn.state || 'ESTABLISHED' : 'CLOSING',
    endpoint: `${conn.localIp}:${conn.localPort} -> ${conn.destIp}:${conn.destPort}`,
    portFlag: portBadge?.label ?? null,
    asn: formatAsnLabel(conn.asn, conn.org),
    location: [conn.city || 'Unknown', conn.country || '??'].join(', '),
    sent: formatByteCount(conn.bytesSent),
    received: formatByteCount(conn.bytesReceived),
    rate: formatByteRate(conn.bytesPerSec),
    cmdline: conn.cmdline ?? null,
  };

  return {
    system:
      'You are a Linux network telemetry analyst. Explain this single outbound TCP socket using ONLY the provided JSON fields. Do not speculate beyond standard networking facts.',
    user:
      'In 3 short bullets explain:\n' +
      '- **Service / ASN:** Who owns the remote endpoint and what role it typically serves\n' +
      '- **Behavior & Ratio:** Whether the port, cmdline, and sent/received byte ratio look normal\n' +
      '- **Assessment:** Normal vs worth investigating\n\n' +
      `Socket JSON:\n${JSON.stringify(payload)}`,
  };
}

/** Formats a self-contained prompt + JSON snapshot suitable for pasting into any external AI. */
export function formatSnapshotForClipboard(snapshot: TelemetryAiSnapshot): string {
  const { system, user } = buildSnapshotPrompt(snapshot);
  return `${system}\n\n${user}`;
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
