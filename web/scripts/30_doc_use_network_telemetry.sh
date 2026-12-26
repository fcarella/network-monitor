#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/hooks"
TARGET_FILE="${TARGET_DIR}/useNetworkTelemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Adding JSDoc documentation to ${TARGET_FILE}..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file useNetworkTelemetry.ts
 * @brief React hook managing the netmon-daemon WebSocket stream, connection lifecycle decay,
 *        simulated throughput weighting (until Netlink `traffic_update` wiring), trunking, and UI filters.
 */
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type {
  AppMode,
  ConnectionOpenEvent,
  TelemetryMessage,
  TrackedConnection,
  GlobeArc,
  GlobePoint,
} from '../types/telemetry';

/** Duration over which a closed socket linearly fades from opacity 1.0 to 0.0 before removal. */
const FADE_DURATION_MS = 3000;
/** Interval driving decay opacity interpolation and simulated throughput accumulation. */
const TICK_INTERVAL_MS = 80;

/** Configuration options for `useNetworkTelemetry`. */
interface UseNetworkTelemetryOptions {
  wsUrl?: string;
  hostLat?: number;
  hostLng?: number;
}

/**
 * Maps relative traffic share (`0.0`–`1.0`) and decay opacity into a `[start, end]` RGBA gradient.
 * Tiers align with the Analyze Mode legend: cyan (<5%), amber (5–20%), magenta/white (>20%).
 */
function getThermalColor(share: number, opacity: number): [string, string] {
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
function formatAsnLabel(asn?: number, org?: string): string {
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

/** Escapes dynamic strings before interpolating into HTML tooltips rendered by `globe.gl`. */
function escapeHtml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/**
 * Connects to the daemon WebSocket server, tracks active and decaying sockets, and derives
 * filtered `GlobeArc`/`GlobePoint` models for either exploded or coordinate-trunked rendering.
 *
 * @note Coordinates at `(0, 0)` (Null Island / unresolved GeoIP) are excluded from rendered arcs and points.
 * @note Keep hook call order stable across edits to avoid Vite HMR hook-order mismatches.
 */
export function useNetworkTelemetry({
  wsUrl = 'ws://localhost:8080',
  hostLat = 45.4215,
  hostLng = -75.6972,
}: UseNetworkTelemetryOptions = {}) {
  // Mode: Default to Display if ?mode=display in URL, otherwise Analyze
  const [mode, setMode] = useState<AppMode>(() => {
    const params = new URLSearchParams(window.location.search);
    return params.get('mode') === 'display' ? 'display' : 'analyze';
  });

  const [selectedProcess, setSelectedProcess] = useState<string | null>(null);
  const [isTrunked, setIsTrunked] = useState<boolean>(true);

  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);

  // Keyboard shortcut listener ('D' for Display, 'A' for Analyze, Space to toggle)
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      // Do not hijack hotkeys while the user types in the stream search input.
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;

      if (e.key === 'd' || e.key === 'D') {
        setMode('display');
      } else if (e.key === 'a' || e.key === 'A') {
        setMode('analyze');
      } else if (e.code === 'Space') {
        e.preventDefault();
        setMode((prev) => (prev === 'analyze' ? 'display' : 'analyze'));
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, []);

  // 1. WebSocket Ingestion
  const connect = useCallback(() => {
    setStatus('connecting');
    const ws = new WebSocket(wsUrl);
    wsRef.current = ws;

    ws.onopen = () => setStatus('connected');
    ws.onclose = () => {
      setStatus('disconnected');
      reconnectTimeoutRef.current = window.setTimeout(connect, 2000);
    };
    ws.onerror = () => ws.close();

    ws.onmessage = (event: MessageEvent<string>) => {
      try {
        const data = JSON.parse(event.data) as TelemetryMessage;

        if (data.type === 'connection_open') {
          setConnections((prev) => {
            const next = new Map(prev);
            const initialBytes = data.bytes ?? (Math.floor(Math.random() * 40000) + 15000);

            next.set(data.key, {
              ...data,
              status: 'active',
              bytes: initialBytes,
              trafficShare: 0,
              opacity: 1.0,
            });
            return next;
          });

          // Retain only the 50 newest connection_open events for the Analyze Mode feed.
          setRecentEvents((prev) => [data, ...prev.slice(0, 49)]);
        } else if (data.type === 'connection_close') {
          setConnections((prev) => {
            const existing = prev.get(data.key);
            if (!existing || existing.status === 'decaying') return prev;

            const next = new Map(prev);
            next.set(data.key, {
              ...existing,
              status: 'decaying',
              closedAt: Date.now(),
            });
            return next;
          });
        }
      } catch (err) {
        console.error('Failed to parse telemetry message:', err);
      }
    };
  }, [wsUrl]);

  useEffect(() => {
    connect();
    return () => {
      if (reconnectTimeoutRef.current) clearTimeout(reconnectTimeoutRef.current);
      if (wsRef.current) {
        // Clear onclose before closing so unmount never schedules a stale reconnect timer.
        wsRef.current.onclose = null;
        wsRef.current.close();
      }
    };
  }, [connect]);

  // 2. Lifecycle & Fade-Out Animation Ticker
  useEffect(() => {
    const timer = setInterval(() => {
      setConnections((prev) => {
        if (prev.size === 0) return prev;

        const next = new Map(prev);
        const now = Date.now();
        let changed = false;

        next.forEach((conn, key) => {
          if (conn.status === 'decaying') {
            const elapsed = now - (conn.closedAt ?? now);

            if (elapsed >= FADE_DURATION_MS) {
              next.delete(key);
              changed = true;
            } else {
              const newOpacity = Math.max(0, 1 - (elapsed / FADE_DURATION_MS));
              if (Math.abs(newOpacity - conn.opacity) > 0.03) {
                next.set(key, { ...conn, opacity: newOpacity });
                changed = true;
              }
            }
          } else {
            // Placeholder throughput growth until Netlink `traffic_update` frames are wired in.
            const newBytes = conn.bytes + Math.floor(Math.random() * 5000 + 2000);
            next.set(key, { ...conn, bytes: newBytes });
            changed = true;
          }
        });

        return changed ? next : prev;
      });
    }, TICK_INTERVAL_MS);

    return () => clearInterval(timer);
  }, []);

  // 3. Extract unique processes for filter chips
  const availableProcesses = useMemo(() => {
    const procs = new Set<string>();
    connections.forEach((conn) => {
      if (conn.process) procs.add(conn.process);
    });
    return Array.from(procs).sort();
  }, [connections]);

  // 4. Trunking & Arc Calculation
  const { arcs, points, liveSocketCount } = useMemo(() => {
    let totalHostBytes = 0;
    let liveSockets = 0;

    // Denominator spans all tracked sockets (including filtered-out processes) so share remains global.
    const filtered: TrackedConnection[] = [];
    connections.forEach((conn) => {
      totalHostBytes += conn.bytes;
      if (conn.status === 'active') liveSockets++;

      if (selectedProcess && conn.process.toLowerCase() !== selectedProcess.toLowerCase()) {
        return;
      }
      if ((conn.latitude === 0 && conn.longitude === 0) || conn.opacity <= 0.02) {
        return;
      }

      filtered.push(conn);
    });

    const arcList: GlobeArc[] = [];
    const pointList: GlobePoint[] = [];

    if (!isTrunked) {
      // Exploded View: 1 Arc per Socket
      filtered.forEach((conn) => {
        const trafficShare = totalHostBytes > 0 ? (conn.bytes / totalHostBytes) : 0;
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
          label: `<b>[${escapeHtml(conn.process)}]</b> ${escapeHtml(conn.city || 'Unknown')}, ${escapeHtml(conn.country || '??')}<br/>${escapeHtml(conn.destIp)}:${conn.destPort}<br/>${escapeHtml(asnLabel)}`,
        });
      });
    } else {
      // Trunked View: Aggregate sockets by geographic destination (rounded to 3 decimal places ≈ 110 m).
      const groups = new Map<string, TrackedConnection[]>();

      filtered.forEach((conn) => {
        const coordKey = `${conn.latitude.toFixed(3)},${conn.longitude.toFixed(3)}`;
        const existing = groups.get(coordKey) || [];
        existing.push(conn);
        groups.set(coordKey, existing);
      });

      groups.forEach((group, coordKey) => {
        const first = group[0];
        const trunkBytes = group.reduce((sum, c) => sum + c.bytes, 0);
        const trafficShare = totalHostBytes > 0 ? (trunkBytes / totalHostBytes) : 0;
        const maxOpacity = Math.max(...group.map((c) => c.opacity));
        const allDecaying = group.every((c) => c.status === 'decaying');

        const uniqueProcesses = Array.from(new Set(group.map((c) => c.process)));
        const procSummary = uniqueProcesses.slice(0, 3).join(', ') + (uniqueProcesses.length > 3 ? '...' : '');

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
          label: `<b>${escapeHtml(first.city || 'Unknown')}, ${escapeHtml(first.country || '??')}</b><br/><b>[TRUNK ×${group.length}]</b> ${escapeHtml(procSummary)}<br/>${escapeHtml(orgSummary)}<br/>Share: ${(trafficShare * 100).toFixed(1)}%`,
        });
      });
    }

    return { arcs: arcList, points: pointList, liveSocketCount: liveSockets };
  }, [connections, selectedProcess, isTrunked, hostLat, hostLng]);

  return {
    mode,
    setMode,
    toggleMode: () => setMode((m) => (m === 'analyze' ? 'display' : 'analyze')),
    selectedProcess,
    setSelectedProcess,
    availableProcesses,
    isTrunked,
    setIsTrunked,
    status,
    activeCount: liveSocketCount,
    conduitCount: arcs.length,
    recentEvents,
    arcs,
    points,
    hostLocation: { lat: hostLat, lng: hostLng },
  };
}
INNER_EOF

echo "Done. ${TARGET_FILE} updated (comments only; no logic or signature changes)."