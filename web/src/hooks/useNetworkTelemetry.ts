/**
 * @file useNetworkTelemetry.ts
 * @brief React hook managing the netmon-daemon WebSocket stream, bi-directional control
 *        commands (`get_status`, `set_interval`, `probe_origin`, `set_filter`, `clear_filter`),
 *        connection lifecycle decay, real Netlink `tcp_info` throughput weighting, coordinate
 *        trunking, solo/mute filters, stream freeze-frame buffering, Top Talkers aggregation,
 *        and Analyze Mode inspection state.
 */
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type {
  AppMode,
  CameraFocusTarget,
  ConnectionOpenEvent,
  DaemonFilter,
  DaemonStatusResult,
  TelemetryMessage,
  TrackedConnection,
  InspectionSelection,
} from '../types/telemetry';
import {
  TICK_INTERVAL_MS,
  advanceConnectionLifecycle,
  appendHistoryEvent,
  computeTopTalkers,
  deriveGlobeTelemetry,
  makeCoordKey,
  type HistoricalConnectionEvent,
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

export interface HostPinOverride {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
}

export interface HostLocationInfo {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
  publicIp?: string;
  isValid: boolean;
  isPinned?: boolean;
  exitCity?: string;
  exitCountry?: string;
}

/** Transient status/error feedback shown inside the Daemon Control popover. */
export interface DaemonFeedback {
  ok: boolean;
  text: string;
}

const HOST_OVERRIDE_STORAGE_KEY = 'netmon.hostOverride';

function readInitialHostOverride(): HostPinOverride | null {
  const params = new URLSearchParams(window.location.search);
  const qLat = Number(params.get('hostLat'));
  const qLng = Number(params.get('hostLng'));
  if (
    params.has('hostLat') &&
    params.has('hostLng') &&
    Number.isFinite(qLat) &&
    Number.isFinite(qLng) &&
    qLat >= -90 && qLat <= 90 &&
    qLng >= -180 && qLng <= 180 &&
    (qLat !== 0 || qLng !== 0)
  ) {
    return {
      lat: qLat,
      lng: qLng,
      city: params.get('hostCity') || undefined,
      country: params.get('hostCountry') || undefined,
    };
  }
  try {
    const raw = window.localStorage.getItem(HOST_OVERRIDE_STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<HostPinOverride>;
    if (
      typeof parsed.lat === 'number' && Number.isFinite(parsed.lat) &&
      typeof parsed.lng === 'number' && Number.isFinite(parsed.lng) &&
      parsed.lat >= -90 && parsed.lat <= 90 &&
      parsed.lng >= -180 && parsed.lng <= 180 &&
      (parsed.lat !== 0 || parsed.lng !== 0)
    ) {
      return {
        lat: parsed.lat,
        lng: parsed.lng,
        city: typeof parsed.city === 'string' ? parsed.city : undefined,
        country: typeof parsed.country === 'string' ? parsed.country : undefined,
      };
    }
  } catch {
    // Ignore malformed storage
  }
  return null;
}

function parseDaemonFilter(value: unknown): DaemonFilter | null {
  if (!value || typeof value !== 'object') return null;
  const obj = value as Record<string, unknown>;
  if (typeof obj.process !== 'string') return null;
  if (typeof obj.excludeLocal !== 'boolean') return null;
  if (typeof obj.minBytesPerSec !== 'number') return null;
  return {
    process: obj.process,
    excludeLocal: obj.excludeLocal,
    minBytesPerSec: obj.minBytesPerSec,
  };
}

function parseDaemonStatus(value: unknown): DaemonStatusResult | null {
  if (!value || typeof value !== 'object') return null;
  const obj = value as Record<string, unknown>;
  const clients = obj.clients as Record<string, unknown> | undefined;
  const filter = parseDaemonFilter(obj.filter);
  if (
    typeof obj.version !== 'string' ||
    typeof obj.port !== 'number' ||
    typeof obj.localSocketPath !== 'string' ||
    typeof obj.localListening !== 'boolean' ||
    typeof obj.scanIntervalMs !== 'number' ||
    typeof obj.activeSockets !== 'number' ||
    !clients ||
    typeof clients.total !== 'number' ||
    typeof clients.webSocket !== 'number' ||
    typeof clients.local !== 'number' ||
    !filter
  ) {
    return null;
  }
  return {
    version: obj.version,
    port: obj.port,
    localSocketPath: obj.localSocketPath,
    localListening: obj.localListening,
    scanIntervalMs: obj.scanIntervalMs,
    activeSockets: obj.activeSockets,
    ebpfActive: typeof obj.ebpfActive === 'boolean' ? obj.ebpfActive : undefined,
    clients: {
      total: clients.total,
      webSocket: clients.webSocket,
      local: clients.local,
    },
    filter,
  };
}

/**
 * Connects to the daemon WebSocket server, tracks active and decaying sockets, handles
 * bi-directional control commands, and derives filtered `GlobeArc`/`GlobePoint` models
 * for either exploded or coordinate-trunked rendering.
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
  const [hostOverride, setHostOverrideState] = useState<HostPinOverride | null>(readInitialHostOverride);
  const [daemonHostLocation, setDaemonHostLocation] = useState<HostLocationInfo>({
    lat: hostLat,
    lng: hostLng,
    isValid: false,
  });
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);
  const [historyEvents, setHistoryEvents] = useState<HistoricalConnectionEvent[]>([]);
  const [isStreamPaused, setIsStreamPaused] = useState<boolean>(false);
  const [pausedBufferedCount, setPausedBufferedCount] = useState<number>(0);
  const [daemonStatus, setDaemonStatus] = useState<DaemonStatusResult | null>(null);
  const [daemonFeedback, setDaemonFeedback] = useState<DaemonFeedback | null>(null);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);
  const focusSeqRef = useRef<number>(1);
  const isStreamPausedRef = useRef<boolean>(false);
  const pendingEventsRef = useRef<ConnectionOpenEvent[]>([]);
  const connectRef = useRef<() => void>(() => {});
  const requestIdRef = useRef<number>(1);
  const feedbackTimerRef = useRef<number | null>(null);

  useEffect(() => {
    isStreamPausedRef.current = isStreamPaused;
  }, [isStreamPaused]);

  useEffect(() => {
    return () => {
      if (feedbackTimerRef.current !== null) {
        window.clearTimeout(feedbackTimerRef.current);
      }
    };
  }, []);

  const showDaemonFeedback = useCallback((ok: boolean, text: string) => {
    setDaemonFeedback({ ok, text });
    if (feedbackTimerRef.current !== null) {
      window.clearTimeout(feedbackTimerRef.current);
    }
    feedbackTimerRef.current = window.setTimeout(() => {
      setDaemonFeedback(null);
      feedbackTimerRef.current = null;
    }, 3200);
  }, []);

  const sendDaemonCommand = useCallback(
    (cmd: string, params?: Record<string, unknown>): boolean => {
      const ws = wsRef.current;
      if (!ws || ws.readyState !== WebSocket.OPEN) {
        showDaemonFeedback(false, 'Daemon WebSocket is not connected.');
        return false;
      }
      const requestId = requestIdRef.current++;
      const payload: Record<string, unknown> = { cmd, requestId };
      if (params !== undefined) {
        payload.params = params;
      }
      ws.send(JSON.stringify(payload));
      return true;
    },
    [showDaemonFeedback]
  );

  // Keyboard shortcut listener ('D' for Display, 'A' for Analyze, Space to toggle, Esc to close drawer)
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      // Do not hijack hotkeys while the user types in an input field.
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

  // 1. WebSocket Ingestion & Control Replies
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

    const ws = new WebSocket(wsUrl);
    wsRef.current = ws;

    ws.onopen = () => {
      setStatus('connected');
      const requestId = requestIdRef.current++;
      ws.send(JSON.stringify({ cmd: 'get_status', requestId }));
    };
    ws.onclose = () => {
      setStatus('disconnected');
      setDaemonStatus(null);
      reconnectTimeoutRef.current = window.setTimeout(() => connectRef.current(), 2000);
    };
    ws.onerror = () => ws.close();

    ws.onmessage = (event: MessageEvent<string>) => {
      try {
        const data = JSON.parse(event.data) as TelemetryMessage;
        const now = Date.now();

        if (data.type === 'host_info') {
          if (data.isValid && data.latitude !== 0 && data.longitude !== 0) {
            setDaemonHostLocation({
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

          setHistoryEvents((prev) => appendHistoryEvent(prev, data, now));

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
        } else if (data.type === 'command_ack') {
          if (data.cmd === 'get_status') {
            const parsed = parseDaemonStatus(data.result);
            if (parsed) {
              setDaemonStatus(parsed);
            }
          } else if (data.cmd === 'set_interval') {
            const nextMs = data.result?.scanIntervalMs;
            if (typeof nextMs === 'number') {
              setDaemonStatus((prev) => (prev ? { ...prev, scanIntervalMs: nextMs } : prev));
              showDaemonFeedback(true, `Scan interval updated to ${nextMs} ms`);
            }
          } else if (data.cmd === 'probe_origin') {
            showDaemonFeedback(true, 'Host origin probe triggered');
          } else if (data.cmd === 'set_filter') {
            const nextFilter = parseDaemonFilter(data.result?.filter);
            if (nextFilter) {
              setDaemonStatus((prev) => (prev ? { ...prev, filter: nextFilter } : prev));
              const activeLabel = nextFilter.process
                ? `process "${nextFilter.process}"`
                : nextFilter.minBytesPerSec > 0
                  ? `>= ${nextFilter.minBytesPerSec} B/s`
                  : 'unrestricted';
              showDaemonFeedback(true, `Server filter: ${activeLabel}`);
            }
          } else if (data.cmd === 'clear_filter') {
            const nextFilter = parseDaemonFilter(data.result?.filter);
            if (nextFilter) {
              setDaemonStatus((prev) => (prev ? { ...prev, filter: nextFilter } : prev));
            }
            showDaemonFeedback(true, 'Server filter cleared');
          }
        } else if (data.type === 'command_error') {
          showDaemonFeedback(false, data.error || 'Daemon command failed');
        }
      } catch (err) {
        console.error('Failed to parse telemetry message:', err);
      }
    };
  }, [wsUrl, showDaemonFeedback]);

  const refreshDaemonStatus = useCallback(() => {
    sendDaemonCommand('get_status');
  }, [sendDaemonCommand]);

  const setDaemonScanInterval = useCallback(
    (scanIntervalMs: number) => {
      sendDaemonCommand('set_interval', { scanIntervalMs });
    },
    [sendDaemonCommand]
  );

  const triggerOriginProbe = useCallback(() => {
    sendDaemonCommand('probe_origin');
  }, [sendDaemonCommand]);

  const setServerFilter = useCallback(
    (filter: { process?: string; minBytesPerSec?: number; replay?: boolean }) => {
      const doReplay = filter.replay ?? true;
      const sent = sendDaemonCommand('set_filter', {
        process: filter.process ?? '',
        minBytesPerSec: filter.minBytesPerSec ?? 0,
        replay: doReplay,
      });
      if (sent && doReplay) {
        setConnections(new Map());
      }
    },
    [sendDaemonCommand]
  );

  const clearServerFilter = useCallback(
    (replay = true) => {
      const sent = sendDaemonCommand('clear_filter', { replay });
      if (sent && replay) {
        setConnections(new Map());
      }
    },
    [sendDaemonCommand]
  );

  const reconnectNow = useCallback(() => {
    setStatus('connecting');
    connect();
  }, [connect]);

  useEffect(() => {
    connectRef.current = reconnectNow;
  }, [reconnectNow]);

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

  const setHostOverride = useCallback((next: HostPinOverride | null) => {
    setHostOverrideState(next);
    try {
      if (next) {
        window.localStorage.setItem(HOST_OVERRIDE_STORAGE_KEY, JSON.stringify(next));
      } else {
        window.localStorage.removeItem(HOST_OVERRIDE_STORAGE_KEY);
      }
    } catch {
      // Ignore storage errors
    }
  }, []);

  const hostLocation = useMemo<HostLocationInfo>(() => {
    if (!hostOverride) return daemonHostLocation;
    return {
      lat: hostOverride.lat,
      lng: hostOverride.lng,
      city: hostOverride.city,
      country: hostOverride.country,
      publicIp: daemonHostLocation.publicIp,
      isValid: true,
      isPinned: true,
      exitCity: daemonHostLocation.city,
      exitCountry: daemonHostLocation.country,
    };
  }, [daemonHostLocation, hostOverride]);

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
    reconnectNow,
    daemonStatus,
    daemonFeedback,
    refreshDaemonStatus,
    setDaemonScanInterval,
    triggerOriginProbe,
    setServerFilter,
    clearServerFilter,
    activeCount: liveSocketCount,
    conduitCount: arcs.length,
    totalBytesPerSec,
    recentEvents,
    historyEvents,
    isStreamPaused,
    pausedBufferedCount,
    toggleStreamPaused,
    connections,
    topTalkers,
    arcs,
    points,
    hostLocation,
    hostOverride,
    setHostOverride,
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
