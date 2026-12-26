#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${WEB_DIR}/src/hooks/useNetworkTelemetry.ts"
/**
 * @file useNetworkTelemetry.ts
 * @brief React hook managing the netmon-daemon WebSocket stream, connection lifecycle decay,
 *        real Netlink `tcp_info` throughput weighting, coordinate trunking, UI filters,
 *        and Analyze Mode inspection/camera-focus state.
 */
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type {
  AppMode,
  CameraFocusTarget,
  ConnectionOpenEvent,
  TelemetryMessage,
  TrackedConnection,
  GlobeArc,
  GlobePoint,
  InspectionSelection,
} from '../types/telemetry';

/** Duration over which a closed socket linearly fades from opacity 1.0 to 0.0 before removal. */
const FADE_DURATION_MS = 3000;
/** Interval driving decay opacity interpolation and idle-rate expiration. */
const TICK_INTERVAL_MS = 80;
/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */
const RATE_STALE_MS = 2500;

/** Configuration options for `useNetworkTelemetry`. */
interface UseNetworkTelemetryOptions {
  wsUrl?: string;
  hostLat?: number;
  hostLng?: number;
}

export interface HostLocationInfo {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
  publicIp?: string;
  isValid: boolean;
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

/** Formats cumulative byte counts into compact human-readable units. */
function formatByteCount(bytes: number): string {
  if (bytes < 1024) return `${Math.round(bytes)} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

/** Formats instantaneous throughput into `B/s`, `KB/s`, or `MB/s`. */
function formatByteRate(bytesPerSec: number): string {
  return `${formatByteCount(bytesPerSec)}/s`;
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

/** Returns the ~110 m coordinate bucket key used for trunking and city-level inspection. */
export function makeCoordKey(lat: number, lng: number): string {
  return `${lat.toFixed(3)},${lng.toFixed(3)}`;
}

/**
 * Computes normalized traffic share (`0.0`–`1.0`) blending live throughput (80%) and cumulative
 * bytes (20%) when transfers are active, falling back to cumulative share when all sockets are idle.
 */
function computeTrafficShare(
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
  const [selectedInspection, setSelectedInspection] = useState<InspectionSelection | null>(null);
  const [cameraFocusTarget, setCameraFocusTarget] = useState<CameraFocusTarget | null>(null);

  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [hostLocation, setHostLocation] = useState<HostLocationInfo>({
    lat: hostLat,
    lng: hostLng,
    isValid: false,
  });
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);
  const focusSeqRef = useRef<number>(1);

  // Keyboard shortcut listener ('D' for Display, 'A' for Analyze, Space to toggle, Esc to close drawer)
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      // Do not hijack hotkeys while the user types in the stream search input.
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;

      if (e.key === 'Escape') {
        setSelectedInspection(null);
      } else if (e.key === 'd' || e.key === 'D') {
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
        const now = Date.now();

        if (data.type === 'host_info') {
          if (data.isValid && data.latitude !== 0 && data.longitude !== 0) {
            setHostLocation({
              lat: data.latitude,
              lng: data.longitude,
              city: data.city,
              country: data.country,
              publicIp: data.publicIp,
              isValid: true,
            });
          }
        } else if (data.type === 'connection_open') {
          setConnections((prev) => {
            const next = new Map(prev);
            const bytesSent = data.bytesSent ?? 0;
            const bytesReceived = data.bytesReceived ?? 0;
            const totalBytes = bytesSent + bytesReceived > 0 ? bytesSent + bytesReceived : (data.bytes ?? 0);

            next.set(data.key, {
              ...data,
              status: 'active',
              bytesSent,
              bytesReceived,
              bytes: totalBytes,
              bytesPerSec: 0,
              lastTrafficAt: now,
              trafficShare: 0,
              opacity: 1.0,
            });
            return next;
          });

          // Retain only the 50 newest connection_open events for the Analyze Mode feed.
          setRecentEvents((prev) => [data, ...prev.slice(0, 49)]);
        } else if (data.type === 'traffic_update') {
          if (data.samples.length === 0) return;

          setConnections((prev) => {
            let changed = false;
            const next = new Map(prev);

            data.samples.forEach((sample) => {
              const existing = next.get(sample.key);
              if (!existing || existing.status === 'decaying') return;

              next.set(sample.key, {
                ...existing,
                bytesSent: sample.bytesSent,
                bytesReceived: sample.bytesReceived,
                bytes: sample.bytesSent + sample.bytesReceived,
                bytesPerSec: sample.bytesPerSec,
                lastTrafficAt: now,
              });
              changed = true;
            });

            return changed ? next : prev;
          });
        } else if (data.type === 'connection_close') {
          setConnections((prev) => {
            const existing = prev.get(data.key);
            if (!existing || existing.status === 'decaying') return prev;

            const next = new Map(prev);
            next.set(data.key, {
              ...existing,
              status: 'decaying',
              bytesPerSec: 0,
              closedAt: now,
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

  // 2. Lifecycle, Fade-Out Animation, and Idle Rate Expiration Ticker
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
              const newOpacity = Math.max(0, 1 - elapsed / FADE_DURATION_MS);
              if (Math.abs(newOpacity - conn.opacity) > 0.03) {
                next.set(key, { ...conn, opacity: newOpacity });
                changed = true;
              }
            }
          } else if (conn.bytesPerSec > 0 && now - conn.lastTrafficAt >= RATE_STALE_MS) {
            // Daemon suppresses zero-delta samples; expire stale throughput once a socket goes quiet.
            next.set(key, { ...conn, bytesPerSec: 0 });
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

  // 4. Trunking & Arc Calculation driven by real Netlink throughput and cumulative bytes
  const { arcs, points, liveSocketCount, totalBytesPerSec } = useMemo(() => {
    let totalHostBytes = 0;
    let totalHostRate = 0;
    let liveSockets = 0;

    // Denominator spans all tracked sockets (including filtered-out processes) so share remains global.
    const filtered: TrackedConnection[] = [];
    connections.forEach((conn) => {
      totalHostBytes += conn.bytes;
      if (conn.status === 'active') {
        liveSockets++;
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
      // Exploded View: 1 Arc per Socket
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
          startLat: hostLocation.lat,
          startLng: hostLocation.lng,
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
      // Trunked View: Aggregate sockets by geographic destination (rounded to 3 decimal places ≈ 110 m).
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
          startLat: hostLocation.lat,
          startLng: hostLocation.lng,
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
  }, [connections, selectedProcess, isTrunked, hostLocation.lat, hostLocation.lng]);

  // 5. Live sockets matching the currently inspected city/arc selection
  const inspectedConnections = useMemo(() => {
    if (!selectedInspection) return [];

    const matches: TrackedConnection[] = [];
    connections.forEach((conn) => {
      if (makeCoordKey(conn.latitude, conn.longitude) === selectedInspection.coordKey) {
        matches.push(conn);
      }
    });

    // Sort active sockets first, then by live rate and cumulative bytes descending.
    matches.sort((a, b) => {
      if (a.status !== b.status) return a.status === 'active' ? -1 : 1;
      if (b.bytesPerSec !== a.bytesPerSec) return b.bytesPerSec - a.bytesPerSec;
      return b.bytes - a.bytes;
    });

    return matches;
  }, [connections, selectedInspection]);

  const focusCoordinates = useCallback((lat: number, lng: number, altitude = 1.25) => {
    focusSeqRef.current += 1;
    setCameraFocusTarget({
      lat,
      lng,
      altitude,
      requestId: focusSeqRef.current,
    });
  }, []);

  const inspectTarget = useCallback(
    (selection: InspectionSelection, shouldFocus = true) => {
      setSelectedInspection(selection);
      if (shouldFocus && (selection.lat !== 0 || selection.lng !== 0)) {
        focusCoordinates(selection.lat, selection.lng, 1.25);
      }
    },
    [focusCoordinates]
  );

  const showAllAtInspectedCity = useCallback(() => {
    setSelectedInspection((prev) => (prev ? { ...prev, socketKey: undefined } : null));
  }, []);

  const clearInspection = useCallback(() => {
    setSelectedInspection(null);
  }, []);

  const resetCameraToHost = useCallback(() => {
    focusCoordinates(hostLocation.lat, hostLocation.lng, 2.0);
  }, [focusCoordinates, hostLocation.lat, hostLocation.lng]);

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
    totalBytesPerSec,
    recentEvents,
    arcs,
    points,
    hostLocation,
    selectedInspection,
    inspectedConnections,
    cameraFocusTarget,
    inspectTarget,
    showAllAtInspectedCity,
    clearInspection,
    focusCoordinates,
    resetCameraToHost,
  };
}
EOF

echo "Updated src/hooks/useNetworkTelemetry.ts"