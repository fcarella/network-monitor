#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -f "web/src/hooks/useNetworkTelemetry.ts" ]]; then
  TARGET="web/src/hooks/useNetworkTelemetry.ts"
elif [[ -f "src/hooks/useNetworkTelemetry.ts" ]]; then
  TARGET="src/hooks/useNetworkTelemetry.ts"
else
  echo "Error: Could not find src/hooks/useNetworkTelemetry.ts. Run from repo root or web/." >&2
  exit 1
fi

cat <<'EOF' > "$TARGET"
/**
 * @file useNetworkTelemetry.ts
 * @brief React hook managing the netmon-daemon WebSocket stream, connection lifecycle decay,
 *        real Netlink `tcp_info` throughput weighting, coordinate trunking, solo/mute filters,
 *        stream freeze-frame buffering, Top Talkers aggregation, and Analyze Mode inspection state.
 */
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type {
  AppMode,
  CameraFocusTarget,
  ConnectionOpenEvent,
  TelemetryMessage,
  TrackedConnection,
  InspectionSelection,
} from '../types/telemetry';
import {
  TICK_INTERVAL_MS,
  advanceConnectionLifecycle,
  computeTopTalkers,
  deriveGlobeTelemetry,
  makeCoordKey,
} from '../utils/telemetryModel';

export { makeCoordKey };

/** Maximum number of recent connection_open events retained in the live stream ring. */
const MAX_RECENT_EVENTS = 50;
/** Upper bound on events buffered while the stream dock is paused. */
const MAX_PAUSED_BUFFER = 200;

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

  const [selectedProcess, setSelectedProcessState] = useState<string | null>(null);
  const [mutedProcesses, setMutedProcesses] = useState<Set<string>>(() => new Set());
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
  const [isStreamPaused, setIsStreamPaused] = useState<boolean>(false);
  const [pausedBufferedCount, setPausedBufferedCount] = useState<number>(0);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);
  const focusSeqRef = useRef<number>(1);
  const isStreamPausedRef = useRef<boolean>(false);
  const pendingEventsRef = useRef<ConnectionOpenEvent[]>([]);

  isStreamPausedRef.current = isStreamPaused;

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
    if (reconnectTimeoutRef.current !== null) {
      clearTimeout(reconnectTimeoutRef.current);
      reconnectTimeoutRef.current = null;
    }

    if (wsRef.current) {
      // Detach handlers before closing so manual reconnect never spawns a duplicate retry timer.
      wsRef.current.onclose = null;
      wsRef.current.onerror = null;
      wsRef.current.close();
      wsRef.current = null;
    }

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
            const totalBytes =
              bytesSent + bytesReceived > 0 ? bytesSent + bytesReceived : (data.bytes ?? 0);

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

          if (isStreamPausedRef.current) {
            // Keep the globe live while buffering incoming feed rows until resumed.
            const nextBuf = [data, ...pendingEventsRef.current];
            pendingEventsRef.current = nextBuf.slice(0, MAX_PAUSED_BUFFER);
            setPausedBufferedCount((prev) => prev + 1);
          } else {
            // Retain only the newest MAX_RECENT_EVENTS connection_open events for the feed.
            setRecentEvents((prev) => [data, ...prev.slice(0, MAX_RECENT_EVENTS - 1)]);
          }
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
      if (reconnectTimeoutRef.current !== null) {
        clearTimeout(reconnectTimeoutRef.current);
        reconnectTimeoutRef.current = null;
      }
      if (wsRef.current) {
        // Clear onclose before closing so unmount never schedules a stale reconnect timer.
        wsRef.current.onclose = null;
        wsRef.current.close();
        wsRef.current = null;
      }
    };
  }, [connect]);

  // 2. Lifecycle, Fade-Out Animation, and Idle Rate Expiration Ticker
  useEffect(() => {
    const timer = setInterval(() => {
      setConnections((prev) => advanceConnectionLifecycle(prev, Date.now()));
    }, TICK_INTERVAL_MS);

    return () => clearInterval(timer);
  }, []);

  // 3. Extract unique processes for filter chips (including currently muted ones)
  const availableProcesses = useMemo(() => {
    const procs = new Set<string>();
    connections.forEach((conn) => {
      if (conn.process) procs.add(conn.process);
    });
    mutedProcesses.forEach((proc) => procs.add(proc));
    return Array.from(procs).sort();
  }, [connections, mutedProcesses]);

  // Soloing a muted process automatically unmutes it for predictable feedback.
  const setSelectedProcess = useCallback((process: string | null) => {
    setSelectedProcessState(process);
    if (process) {
      setMutedProcesses((prev) => {
        if (!prev.has(process)) return prev;
        const next = new Set(prev);
        next.delete(process);
        return next;
      });
    }
  }, []);

  // Toggles mute/hide visibility for a process; clears solo if muting the soloed process.
  const toggleMuteProcess = useCallback((process: string) => {
    let didMute = false;
    setMutedProcesses((prev) => {
      const next = new Set(prev);
      if (next.has(process)) {
        next.delete(process);
        didMute = false;
      } else {
        next.add(process);
        didMute = true;
      }
      return next;
    });

    if (didMute) {
      setSelectedProcessState((cur) =>
        cur && cur.toLowerCase() === process.toLowerCase() ? null : cur
      );
    }
  }, []);

  const clearMutedProcesses = useCallback(() => {
    setMutedProcesses((prev) => (prev.size === 0 ? prev : new Set()));
  }, []);

  // Freeze-frame toggle for the live connection stream dock.
  const toggleStreamPaused = useCallback(() => {
    setIsStreamPaused((wasPaused) => {
      if (wasPaused) {
        const flushed = pendingEventsRef.current;
        pendingEventsRef.current = [];
        setPausedBufferedCount(0);
        if (flushed.length > 0) {
          setRecentEvents((prev) => [...flushed, ...prev].slice(0, MAX_RECENT_EVENTS));
        }
        return false;
      }
      return true;
    });
  }, []);

  // 4. Trunking & Arc Calculation driven by real Netlink throughput and cumulative bytes
  const { arcs, points, liveSocketCount, totalBytesPerSec } = useMemo(
    () =>
      deriveGlobeTelemetry({
        connections,
        selectedProcess,
        mutedProcesses,
        isTrunked,
        hostLat: hostLocation.lat,
        hostLng: hostLocation.lng,
      }),
    [connections, selectedProcess, mutedProcesses, isTrunked, hostLocation.lat, hostLocation.lng]
  );

  // 5. Ranked Top 5 Processes and Top 5 ASNs for the Summary drawer tab
  const topTalkers = useMemo(() => computeTopTalkers(connections, 5), [connections]);

  // 6. Live sockets matching the currently inspected city/arc selection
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
    mutedProcesses,
    toggleMuteProcess,
    clearMutedProcesses,
    availableProcesses,
    isTrunked,
    setIsTrunked,
    status,
    reconnectNow: connect,
    activeCount: liveSocketCount,
    conduitCount: arcs.length,
    totalBytesPerSec,
    recentEvents,
    isStreamPaused,
    pausedBufferedCount,
    toggleStreamPaused,
    topTalkers,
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

echo "Updated $TARGET"