/**
 * @file TelemetryOverlay.tsx
 * @brief NETMON Cyber-NOC HUD components for Analyze Mode (`TelemetryHeader` with Host Override
 *        and Daemon Control popovers, `TelemetryInspectDrawer` with Inspector/Summary tabs and
 *        local Ollama AI Analyst, `TelemetryStreamDock`) and Display Mode (`DisplayPill`).
 */
import React, { useEffect, useMemo, useRef, useState } from 'react';
import '../styles/netmon.css';
import { AiFormattedText } from './AiFormattedText';
import type {
  ConnectionOpenEvent,
  DaemonStatusResult,
  InspectionSelection,
  TrackedConnection,
} from '../types/telemetry';
import type { DaemonFeedback } from '../hooks/useNetworkTelemetry';
import {
  buildSnapshotPrompt,
  buildSocketExplainPrompt,
  buildTelemetryAiSnapshot,
  classifyPort,
  formatAsnLabel,
  formatByteCount,
  formatByteRate,
  formatSnapshotForClipboard,
  type HistoricalConnectionEvent,
  type TelemetryAnomaly,
  type TopTalkersSummary,
} from '../utils/telemetryModel';
import {
  DEFAULT_OLLAMA_MODEL,
  OllamaAbortError,
  streamOllamaChat,
} from '../utils/ollamaClient';

/** Active tab inside the right-side Analyze Mode drawer. */
export type DrawerTab = 'inspector' | 'summary';

const OLLAMA_MODEL_STORAGE_KEY = 'netmon.ollamaModel';
const SCAN_INTERVAL_PRESETS = [250, 500, 1000, 2000] as const;

/** Host geolocation summary displayed in the Analyze Mode top bar. */
export interface HostPinInput {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
}

export interface HostDisplayLocation {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
  publicIp?: string;
  isValid?: boolean;
  isPinned?: boolean;
  exitCity?: string;
  exitCountry?: string;
}

const HOST_PRESETS: Array<{ label: string; value: HostPinInput }> = [
  { label: 'Sault Ste. Marie', value: { city: 'Sault Ste. Marie', country: 'CA', lat: 46.5136, lng: -84.3358 } },
  { label: 'Toronto', value: { city: 'Toronto', country: 'CA', lat: 43.6532, lng: -79.3832 } },
  { label: 'Ottawa', value: { city: 'Ottawa', country: 'CA', lat: 45.4215, lng: -75.6972 } },
];

/** Props accepted by `TelemetryHeader`. */
export interface TelemetryHeaderProps {
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  wsUrl?: string;
  onReconnectNow?: () => void;
  daemonStatus?: DaemonStatusResult | null;
  daemonFeedback?: DaemonFeedback | null;
  onRefreshDaemonStatus?: () => void;
  onSetScanInterval?: (intervalMs: number) => void;
  onTriggerOriginProbe?: () => void;
  onSetServerFilter?: (filter: { process?: string; minBytesPerSec?: number; replay?: boolean }) => void;
  onClearServerFilter?: () => void;
  activeCount: number;
  conduitCount: number;
  totalBytesPerSec: number;
  availableProcesses: string[];
  selectedProcess: string | null;
  onSelectProcess: (process: string | null) => void;
  mutedProcesses?: ReadonlySet<string>;
  onToggleMuteProcess?: (process: string) => void;
  onClearMutedProcesses?: () => void;
  isTrunked: boolean;
  onToggleTrunked: () => void;
  isSummaryOpen?: boolean;
  onToggleSummary?: () => void;
  hostLocation: HostDisplayLocation;
  onSetHostOverride?: (override: HostPinInput | null) => void;
}

/** Props accepted by `TelemetryInspectDrawer`. */
export interface TelemetryInspectDrawerProps {
  selection: InspectionSelection | null;
  connections: TrackedConnection[];
  allConnections?: ReadonlyMap<string, TrackedConnection>;
  hostLocation?: HostDisplayLocation;
  recentEvents?: ConnectionOpenEvent[];
  historyEvents?: readonly HistoricalConnectionEvent[];
  status?: 'connecting' | 'connected' | 'disconnected';
  topTalkers?: TopTalkersSummary;
  activeTab?: DrawerTab;
  onTabChange?: (tab: DrawerTab) => void;
  onInspectConnection?: (conn: TrackedConnection) => void;
  onSoloProcess?: (process: string) => void;
  onShowAllAtCity: () => void;
  onFocusCamera: () => void;
  onResetView: () => void;
  onClose: () => void;
}

/** Props accepted by `TelemetryStreamDock`. */
export interface TelemetryStreamDockProps {
  status?: 'connecting' | 'connected' | 'disconnected';
  wsUrl?: string;
  onReconnectNow?: () => void;
  selectedProcess: string | null;
  onClearProcessFilter?: () => void;
  recentEvents: ConnectionOpenEvent[];
  isPaused?: boolean;
  pausedBufferedCount?: number;
  onTogglePause?: () => void;
  selectedSocketKey?: string;
  onSelectEvent?: (evt: ConnectionOpenEvent) => void;
}

/** Props accepted by `DisplayPill`. */
export interface DisplayPillProps {
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  conduitCount: number;
  totalBytesPerSec: number;
}

interface SocketExplainState {
  socketKey: string;
  text: string;
  isStreaming: boolean;
  error: string | null;
  tokensPerSec?: number;
}

/** Maps thermal traffic share (`0.0`–`1.0`) to CSS variable accent colors. */
function getThermalAccent(share: number): string {
  if (share < 0.05) return 'var(--nm-primary)';
  if (share < 0.20) return 'var(--nm-amber)';
  return 'var(--nm-rose)';
}

/** Formats socket lifetime duration into compact `Xs`, `Xm Ys`, or `Xh Ym` strings. */
function formatDuration(openedAtIso: string, nowMs: number, closedAtMs?: number): string {
  const startMs = Date.parse(openedAtIso);
  if (!Number.isFinite(startMs)) return '—';
  const endMs = closedAtMs ?? nowMs;
  const totalSec = Math.max(0, Math.floor((endMs - startMs) / 1000));
  if (totalSec < 60) return `${totalSec}s`;
  const mins = Math.floor(totalSec / 60);
  const secs = totalSec % 60;
  if (mins < 60) return `${mins}m ${String(secs).padStart(2, '0')}s`;
  const hours = Math.floor(mins / 60);
  return `${hours}h ${String(mins % 60).padStart(2, '0')}m`;
}

/** Formats the ambient Display Mode local clock (e.g., `11:49 EST`). */
function formatAmbientClock(date: Date): string {
  return date.toLocaleTimeString(undefined, {
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
    timeZoneName: 'short',
  });
}

function readStoredModel(): string {
  try {
    return window.localStorage.getItem(OLLAMA_MODEL_STORAGE_KEY) || DEFAULT_OLLAMA_MODEL;
  } catch {
    return DEFAULT_OLLAMA_MODEL;
  }
}

/* === Lightweight Inline SVG Icons === */
const BrandGlobeIcon: React.FC<{ offline?: boolean }> = ({ offline }) => (
  <svg
    width="20"
    height="20"
    viewBox="0 0 24 24"
    fill="none"
    aria-hidden="true"
    className={`nm-brand-icon${offline ? ' nm-brand-icon--offline' : ''}`}
  >
    <circle cx="12" cy="12" r="9" stroke="currentColor" strokeWidth="1.5" strokeOpacity="0.45" />
    <ellipse cx="12" cy="12" rx="4.5" ry="9" stroke="currentColor" strokeWidth="1.2" strokeOpacity="0.6" />
    <line x1="3" y1="12" x2="21" y2="12" stroke="currentColor" strokeWidth="1.2" strokeOpacity="0.5" />
    <circle cx="12" cy="12" r="2.2" fill="currentColor" />
  </svg>
);

const CloseIcon: React.FC<{ size?: number }> = ({ size = 14 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
    <line x1="18" y1="6" x2="6" y2="18" />
    <line x1="6" y1="6" x2="18" y2="18" />
  </svg>
);

const SearchIcon: React.FC = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
    <circle cx="11" cy="11" r="7" />
    <line x1="20" y1="20" x2="16.2" y2="16.2" />
  </svg>
);

const EyeIcon: React.FC<{ off?: boolean }> = ({ off }) => (
  <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z" />
    <circle cx="12" cy="12" r="3" />
    {off && <line x1="3" y1="3" x2="21" y2="21" />}
  </svg>
);

const PauseIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
    <rect x="6" y="4" width="4" height="16" rx="1" />
    <rect x="14" y="4" width="4" height="16" rx="1" />
  </svg>
);

const PlayIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
    <path d="M7 4.5v15a.8.8 0 0 0 1.2.7l12-7.5a.8.8 0 0 0 0-1.4l-12-7.5A.8.8 0 0 0 7 4.5z" />
  </svg>
);

const WifiOffIcon: React.FC = () => (
  <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" style={{ color: 'var(--nm-amber)' }}>
    <line x1="2" y1="2" x2="22" y2="22" />
    <path d="M8.5 16.5a5 5 0 0 1 7 0" />
    <path d="M2 8.8a15 15 0 0 1 4.2-2.7" />
    <path d="M10.7 5A15 15 0 0 1 22 8.8" />
    <path d="M5 12.6a10 10 0 0 1 5.2-2.5" />
    <path d="M16.2 11.2a10 10 0 0 1 2.8 1.4" />
    <circle cx="12" cy="20" r="1" fill="currentColor" />
  </svg>
);

const CloudOffIcon: React.FC = () => (
  <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" style={{ color: 'var(--nm-amber)' }}>
    <line x1="2" y1="2" x2="22" y2="22" />
    <path d="M22.6 16.9A5 5 0 0 0 18 10h-1.26a8 8 0 0 0-7.05-6" />
    <path d="M5 5a8 8 0 0 0 4 15h9a5 5 0 0 0 1.8-.33" />
  </svg>
);

const FullscreenIcon: React.FC<{ active: boolean }> = ({ active }) => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {active ? (
      <>
        <polyline points="4 14 10 14 10 20" />
        <polyline points="20 10 14 10 14 4" />
        <polyline points="14 14 20 14" />
        <polyline points="10 10 4 10" />
      </>
    ) : (
      <>
        <polyline points="15 3 21 3 21 9" />
        <polyline points="9 21 3 21 3 15" />
        <polyline points="21 15 21 21 15 21" />
        <polyline points="3 9 3 3 9 3" />
      </>
    )}
  </svg>
);

const CopyIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <rect x="9" y="9" width="13" height="13" rx="2" ry="2" />
    <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1" />
  </svg>
);

const CheckIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <polyline points="20 6 9 17 4 12" />
  </svg>
);

const CopyTextButton: React.FC<{ text: string; title?: string }> = ({
  text,
  title = 'Copy AI response to clipboard',
}) => {
  const [copied, setCopied] = useState<boolean>(false);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
      timerRef.current = window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // Ignore clipboard permission errors silently
    }
  };

  return (
    <button
      type="button"
      onClick={() => void handleCopy()}
      className={`nm-btn nm-btn--xs nm-focus${copied ? ' nm-btn--active' : ''}`}
      title={title}
      aria-label={title}
    >
      {copied ? <CheckIcon /> : <CopyIcon />}
      <span>{copied ? 'COPIED' : 'COPY'}</span>
    </button>
  );
};

/**
 * Minimalist frosted-glass floating pill rendered in Display Mode along with a subtle
 * top-right local clock and `[F]` fullscreen toggle.
 */
const DISPLAY_IDLE_FADE_MS = 4000;

export const DisplayPill: React.FC<DisplayPillProps> = ({
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  totalBytesPerSec,
}) => {
  const [clockText, setClockText] = useState<string>(() => formatAmbientClock(new Date()));
  const [isFullscreen, setIsFullscreen] = useState<boolean>(() => Boolean(document.fullscreenElement));
  const [isIdle, setIsIdle] = useState<boolean>(false);
  const isHoveringChromeRef = useRef<boolean>(false);

  const toggleFullscreen = () => {
    if (!document.fullscreenElement && document.documentElement.requestFullscreen) {
      document.documentElement.requestFullscreen().catch(() => {});
    } else if (document.fullscreenElement && document.exitFullscreen) {
      document.exitFullscreen().catch(() => {});
    }
  };

  useEffect(() => {
    const clockTimer = window.setInterval(() => {
      setClockText(formatAmbientClock(new Date()));
    }, 15000);

    let idleTimer = window.setTimeout(() => {
      if (!isHoveringChromeRef.current) setIsIdle(true);
    }, DISPLAY_IDLE_FADE_MS);

    const wakeChrome = () => {
      setIsIdle(false);
      window.clearTimeout(idleTimer);
      idleTimer = window.setTimeout(() => {
        if (!isHoveringChromeRef.current) setIsIdle(true);
      }, DISPLAY_IDLE_FADE_MS);
    };

    const onFsChange = () => setIsFullscreen(Boolean(document.fullscreenElement));
    const onKeyDown = (e: KeyboardEvent) => {
      wakeChrome();
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'f' || e.key === 'F') {
        toggleFullscreen();
      }
    };

    document.addEventListener('fullscreenchange', onFsChange);
    window.addEventListener('pointermove', wakeChrome, { passive: true });
    window.addEventListener('pointerdown', wakeChrome, { passive: true });
    window.addEventListener('wheel', wakeChrome, { passive: true });
    window.addEventListener('touchstart', wakeChrome, { passive: true });
    window.addEventListener('keydown', onKeyDown);

    return () => {
      window.clearInterval(clockTimer);
      window.clearTimeout(idleTimer);
      document.removeEventListener('fullscreenchange', onFsChange);
      window.removeEventListener('pointermove', wakeChrome);
      window.removeEventListener('pointerdown', wakeChrome);
      window.removeEventListener('wheel', wakeChrome);
      window.removeEventListener('touchstart', wakeChrome);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, []);

  const idleClass = isIdle ? ' nm-display-chrome--idle' : '';

  return (
    <>
      <div
        className={`nm-display-top-right nm-display-chrome${idleClass}`}
        onMouseEnter={() => {
          isHoveringChromeRef.current = true;
          setIsIdle(false);
        }}
        onMouseLeave={() => {
          isHoveringChromeRef.current = false;
        }}
      >
        <span className="nm-display-clock">{clockText}</span>
        <button
          type="button"
          onClick={toggleFullscreen}
          className="nm-display-fs-btn nm-focus"
          aria-label="Toggle fullscreen (F)"
          title="Toggle fullscreen (F)"
        >
          <FullscreenIcon active={isFullscreen} />
          <span>[F]</span>
        </button>
      </div>

      <div className={`nm-display-pill-anchor nm-display-chrome${idleClass}`}>
        <aside
          aria-label="Ambient Telemetry Summary"
          className="nm-display-pill"
          onMouseEnter={() => {
            isHoveringChromeRef.current = true;
            setIsIdle(false);
          }}
          onMouseLeave={() => {
            isHoveringChromeRef.current = false;
          }}
        >
          <div className="nm-display-brand">
            <span className={`nm-status-dot nm-status-dot--${status}`} aria-hidden="true" />
            <span className="nm-display-title">NETMON</span>
          </div>

          <span className="nm-display-sep" aria-hidden="true">·</span>
          <span className="nm-display-metric">{activeCount} SOCKETS</span>
          <span className="nm-display-sep" aria-hidden="true">·</span>
          <span className="nm-display-metric">{conduitCount} CONDUITS</span>
          <span className="nm-display-sep" aria-hidden="true">·</span>
          <span className="nm-display-rate">{formatByteRate(totalBytesPerSec)}</span>

          <button
            type="button"
            onClick={onToggleMode}
            className="nm-display-analyze-btn nm-focus"
            title="Switch to Analyze Mode (A / Space)"
          >
            [A] ANALYZE
          </button>
        </aside>
      </div>
    </>
  );
};

/**
 * Slim full-width top toolbar, solo/mute process filter strip, thermal legend, and inline
 * reconnect banner for Analyze Mode.
 */
export const TelemetryHeader: React.FC<TelemetryHeaderProps> = ({
  onToggleMode,
  status,
  wsUrl = 'ws://localhost:8080',
  onReconnectNow,
  daemonStatus,
  daemonFeedback,
  onRefreshDaemonStatus,
  onSetScanInterval,
  onTriggerOriginProbe,
  onSetServerFilter,
  onClearServerFilter,
  activeCount,
  conduitCount,
  totalBytesPerSec,
  availableProcesses,
  selectedProcess,
  onSelectProcess,
  mutedProcesses,
  onToggleMuteProcess,
  onClearMutedProcesses,
  isTrunked,
  onToggleTrunked,
  isSummaryOpen,
  onToggleSummary,
  hostLocation,
  onSetHostOverride,
}) => {
  const [isHostOpen, setIsHostOpen] = useState<boolean>(false);
  const [pinCity, setPinCity] = useState<string>(hostLocation.city ?? '');
  const [pinCountry, setPinCountry] = useState<string>(hostLocation.country ?? '');
  const [pinLat, setPinLat] = useState<string>(hostLocation.lat.toFixed(4));
  const [pinLng, setPinLng] = useState<string>(hostLocation.lng.toFixed(4));
  const [pinError, setPinError] = useState<string | null>(null);

  const [isDaemonOpen, setIsDaemonOpen] = useState<boolean>(false);
  const [srvProc, setSrvProc] = useState<string>('');
  const [srvMinRate, setSrvMinRate] = useState<string>('0');
  const [srvError, setSrvError] = useState<string | null>(null);

  const isOffline = status === 'disconnected';
  const hostPlace =
    [hostLocation.city, hostLocation.country].filter(Boolean).join(', ') || 'Resolving...';
  const exitPlace = [hostLocation.exitCity, hostLocation.exitCountry].filter(Boolean).join(', ');
  const mutedCount = mutedProcesses?.size ?? 0;

  const hasServerFilter = Boolean(
    daemonStatus && (daemonStatus.filter.process.length > 0 || daemonStatus.filter.minBytesPerSec > 0)
  );

  const openHostEditor = () => {
    setPinCity(hostLocation.city ?? '');
    setPinCountry(hostLocation.country ?? '');
    setPinLat(hostLocation.lat.toFixed(4));
    setPinLng(hostLocation.lng.toFixed(4));
    setPinError(null);
    setIsDaemonOpen(false);
    setIsHostOpen((prev) => !prev);
  };

  const openDaemonControl = () => {
    const nextOpen = !isDaemonOpen;
    if (nextOpen) {
      setIsHostOpen(false);
      setSrvProc(daemonStatus?.filter.process ?? '');
      setSrvMinRate(String(daemonStatus?.filter.minBytesPerSec ?? 0));
      setSrvError(null);
      onRefreshDaemonStatus?.();
    }
    setIsDaemonOpen(nextOpen);
  };

  const applyServerFilter = () => {
    const trimmedRate = srvMinRate.trim();
    const minRate = trimmedRate === '' ? 0 : Number(trimmedRate);
    if (!Number.isFinite(minRate) || minRate < 0) {
      setSrvError('Enter a non-negative bytes/sec threshold.');
      return;
    }
    setSrvError(null);
    onSetServerFilter?.({
      process: srvProc.trim(),
      minBytesPerSec: minRate,
      replay: true,
    });
  };

  const applyHostPin = () => {
    const lat = Number(pinLat);
    const lng = Number(pinLng);
    if (
      !Number.isFinite(lat) ||
      !Number.isFinite(lng) ||
      lat < -90 || lat > 90 ||
      lng < -180 || lng > 180 ||
      (lat === 0 && lng === 0)
    ) {
      setPinError('Enter valid lat (-90..90) and lng (-180..180), not (0, 0).');
      return;
    }
    onSetHostOverride?.({
      lat,
      lng,
      city: pinCity.trim() || undefined,
      country: pinCountry.trim() || undefined,
    });
    setPinError(null);
    setIsHostOpen(false);
  };

  return (
    <header className="nm-header">
      <div className="nm-toolbar-row">
        <div className="nm-brand-group">
          <div className="nm-brand">
            <BrandGlobeIcon offline={isOffline} />
            <span className="nm-wordmark">NETMON</span>
          </div>

          <div className="nm-v-divider" aria-hidden="true" />

          <div className="nm-host-anchor">
            <button
              type="button"
              onClick={openHostEditor}
              aria-expanded={isHostOpen}
              className={`nm-host-btn nm-focus${hostLocation.isPinned ? ' nm-host-btn--pinned' : ''}`}
              title="Click to pin physical host coordinates (useful when on a VPN)"
            >
              <span className="nm-host-kicker">HOST:</span>
              {hostLocation.isPinned && <span className="nm-host-pin-tag">PIN</span>}
              <span className={`nm-host-value${isOffline ? ' nm-host-value--dim' : ''}`}>
                {hostPlace}
                {` (${hostLocation.lat.toFixed(2)}°, ${hostLocation.lng.toFixed(2)}°)`}
                {hostLocation.isPinned && exitPlace ? ` · EXIT: ${exitPlace}` : ''}
                {hostLocation.publicIp ? ` · ${hostLocation.publicIp}` : ''}
              </span>
            </button>

            {isHostOpen && (
              <div className="nm-host-popover" role="dialog" aria-label="Host location override">
                <div className="nm-socket-card-top">
                  <span className="nm-kicker">HOST ORIGIN OVERRIDE</span>
                  <button
                    type="button"
                    onClick={() => setIsHostOpen(false)}
                    className="nm-btn nm-btn--icon nm-focus"
                    style={{ width: '22px', height: '22px' }}
                    aria-label="Close host editor"
                  >
                    <CloseIcon size={12} />
                  </button>
                </div>

                <div className="nm-host-presets">
                  {HOST_PRESETS.map((preset) => (
                    <button
                      key={preset.label}
                      type="button"
                      onClick={() => {
                        onSetHostOverride?.(preset.value);
                        setIsHostOpen(false);
                      }}
                      className="nm-btn nm-btn--xs nm-focus"
                    >
                      {preset.label}
                    </button>
                  ))}
                </div>

                <div className="nm-host-form-grid">
                  <label className="nm-host-field">
                    <span className="nm-meta-key">CITY</span>
                    <input
                      type="text"
                      value={pinCity}
                      onChange={(e) => setPinCity(e.target.value)}
                      className="nm-host-input"
                    />
                  </label>
                  <label className="nm-host-field">
                    <span className="nm-meta-key">COUNTRY</span>
                    <input
                      type="text"
                      value={pinCountry}
                      onChange={(e) => setPinCountry(e.target.value)}
                      className="nm-host-input"
                    />
                  </label>
                  <label className="nm-host-field">
                    <span className="nm-meta-key">LAT</span>
                    <input
                      type="text"
                      value={pinLat}
                      onChange={(e) => setPinLat(e.target.value)}
                      className="nm-host-input"
                    />
                  </label>
                  <label className="nm-host-field">
                    <span className="nm-meta-key">LNG</span>
                    <input
                      type="text"
                      value={pinLng}
                      onChange={(e) => setPinLng(e.target.value)}
                      className="nm-host-input"
                    />
                  </label>
                </div>

                {pinError && <div className="nm-ai-error">{pinError}</div>}

                <div className="nm-ai-actions">
                  <button
                    type="button"
                    onClick={applyHostPin}
                    className="nm-btn nm-btn--xs nm-btn--primary-solid nm-focus"
                  >
                    PIN LOCATION
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      onSetHostOverride?.(null);
                      setIsHostOpen(false);
                    }}
                    className="nm-btn nm-btn--xs nm-focus"
                  >
                    USE AUTO (IPINFO)
                  </button>
                </div>
              </div>
            )}
          </div>
        </div>

        <div className="nm-controls-group">
          <div className={`nm-status-pill nm-status-pill--${status}`}>
            <span className={`nm-status-dot nm-status-dot--${status}`} aria-hidden="true" />
            <span>{status}</span>
          </div>

          <div className="nm-kpi-group">
            <div className={`nm-kpi-pill${isOffline ? ' nm-kpi-pill--dim' : ''}`}>
              {activeCount} SOCKETS
            </div>
            <div className={`nm-kpi-pill${isOffline ? ' nm-kpi-pill--dim' : ''}`}>
              {conduitCount} {isTrunked ? 'TRUNKS' : 'ARCS'}
            </div>
            <div
              className={`nm-kpi-pill ${isOffline ? 'nm-kpi-pill--dim' : 'nm-kpi-pill--rate'}`}
            >
              {formatByteRate(totalBytesPerSec)} RATE
            </div>
          </div>

          <div
            className={`nm-segmented${isOffline ? ' nm-segmented--disabled' : ''}`}
            role="group"
            aria-label="Arc bundling mode"
          >
            <button
              type="button"
              disabled={isOffline}
              aria-pressed={isTrunked}
              onClick={() => {
                if (!isTrunked) onToggleTrunked();
              }}
              className={`nm-seg-btn nm-focus${isTrunked ? ' nm-seg-btn--active' : ''}`}
              title="Aggregate parallel sockets sharing destination coordinates"
            >
              TRUNKED
            </button>
            <button
              type="button"
              disabled={isOffline}
              aria-pressed={!isTrunked}
              onClick={() => {
                if (isTrunked) onToggleTrunked();
              }}
              className={`nm-seg-btn nm-focus${!isTrunked ? ' nm-seg-btn--active' : ''}`}
              title="Render individual arcs per socket"
            >
              EXPLODED
            </button>
          </div>

          <div className="nm-host-anchor">
            <button
              type="button"
              disabled={isOffline}
              aria-expanded={isDaemonOpen}
              onClick={openDaemonControl}
              className={`nm-btn nm-focus${isDaemonOpen || hasServerFilter ? ' nm-btn--active' : ''}`}
              title="Inspect daemon status, eBPF mode, scan interval, and server-side filters"
            >
              <span>DAEMON</span>
              {hasServerFilter && <span className="nm-daemon-dot" aria-label="Server filter active" />}
            </button>

            {isDaemonOpen && (
              <div className="nm-daemon-popover" role="dialog" aria-label="Daemon control">
                <div className="nm-socket-card-top">
                  <div className="nm-daemon-head-group">
                    <span className="nm-kicker">DAEMON CONTROL</span>
                    {daemonStatus && (
                      <span className="nm-daemon-ver">v{daemonStatus.version}</span>
                    )}
                  </div>
                  <button
                    type="button"
                    onClick={() => setIsDaemonOpen(false)}
                    className="nm-btn nm-btn--icon nm-focus"
                    style={{ width: '22px', height: '22px' }}
                    aria-label="Close daemon control"
                  >
                    <CloseIcon size={12} />
                  </button>
                </div>

                {daemonStatus ? (
                  <div className="nm-daemon-status-grid">
                    <div className="nm-stat-box">
                      <span className="nm-stat-label">CAPTURE</span>
                      <span
                        className={`nm-stat-value nm-daemon-mode${daemonStatus.ebpfActive ? ' nm-daemon-mode--ebpf' : ''}`}
                      >
                        {daemonStatus.ebpfActive ? 'eBPF + NETLINK' : 'NETLINK ONLY'}
                      </span>
                    </div>
                    <div className="nm-stat-box">
                      <span className="nm-stat-label">CLIENTS</span>
                      <span className="nm-stat-value">
                        {daemonStatus.clients.total} ({daemonStatus.clients.webSocket}W/{daemonStatus.clients.local}C)
                      </span>
                    </div>
                    <div className="nm-stat-box">
                      <span className="nm-stat-label">INTERVAL</span>
                      <span className="nm-stat-value" style={{ color: 'var(--nm-primary)' }}>
                        {daemonStatus.scanIntervalMs} ms
                      </span>
                    </div>
                    <div className="nm-stat-box">
                      <span className="nm-stat-label">IPC SOCK</span>
                      <span
                        className="nm-stat-value"
                        style={{
                          color: daemonStatus.localListening
                            ? 'var(--nm-success)'
                            : 'var(--nm-on-surface-variant)',
                        }}
                      >
                        {daemonStatus.localListening ? 'LISTENING' : 'DISABLED'}
                      </span>
                    </div>
                  </div>
                ) : (
                  <div className="nm-daemon-loading">Querying daemon status...</div>
                )}

                <div className="nm-daemon-section">
                  <span className="nm-meta-key">SCAN INTERVAL</span>
                  <div className="nm-host-presets">
                    {SCAN_INTERVAL_PRESETS.map((ms) => {
                      const active = daemonStatus?.scanIntervalMs === ms;
                      return (
                        <button
                          key={ms}
                          type="button"
                          onClick={() => onSetScanInterval?.(ms)}
                          className={`nm-btn nm-btn--xs nm-focus${active ? ' nm-btn--active' : ''}`}
                        >
                          {ms}ms
                        </button>
                      );
                    })}
                  </div>
                </div>

                <div className="nm-ai-actions">
                  <button
                    type="button"
                    onClick={() => onTriggerOriginProbe?.()}
                    className="nm-btn nm-btn--xs nm-btn--primary-text nm-focus"
                    title="Trigger immediate ipinfo.io host origin refresh"
                  >
                    PROBE ORIGIN
                  </button>
                  <button
                    type="button"
                    onClick={() => onRefreshDaemonStatus?.()}
                    className="nm-btn nm-btn--xs nm-focus"
                  >
                    REFRESH
                  </button>
                </div>

                <div className="nm-daemon-section">
                  <div className="nm-socket-card-top">
                    <span className="nm-meta-key">SERVER-SIDE FILTER (THIS TAB)</span>
                    {hasServerFilter && (
                      <span className="nm-host-pin-tag">ACTIVE</span>
                    )}
                  </div>
                  <div className="nm-host-form-grid">
                    <label className="nm-host-field">
                      <span className="nm-meta-key">PROCESS</span>
                      <input
                        type="text"
                        value={srvProc}
                        onChange={(e) => setSrvProc(e.target.value)}
                        placeholder="e.g. chrome"
                        className="nm-host-input"
                      />
                    </label>
                    <label className="nm-host-field">
                      <span className="nm-meta-key">MIN RATE (B/s)</span>
                      <input
                        type="text"
                        value={srvMinRate}
                        onChange={(e) => setSrvMinRate(e.target.value)}
                        placeholder="0"
                        className="nm-host-input"
                      />
                    </label>
                  </div>
                  {srvError && <div className="nm-ai-error">{srvError}</div>}
                  <div className="nm-ai-actions">
                    <button
                      type="button"
                      onClick={applyServerFilter}
                      className="nm-btn nm-btn--xs nm-btn--primary-solid nm-focus"
                    >
                      APPLY FILTER
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setSrvProc('');
                        setSrvMinRate('0');
                        setSrvError(null);
                        onClearServerFilter?.();
                      }}
                      className="nm-btn nm-btn--xs nm-focus"
                    >
                      CLEAR
                    </button>
                  </div>
                </div>

                {daemonFeedback && (
                  <div
                    className={`nm-daemon-feedback${daemonFeedback.ok ? ' nm-daemon-feedback--ok' : ' nm-daemon-feedback--err'}`}
                    role="status"
                  >
                    {daemonFeedback.text}
                  </div>
                )}
              </div>
            )}
          </div>

          {onToggleSummary && (
            <button
              type="button"
              onClick={onToggleSummary}
              aria-pressed={Boolean(isSummaryOpen)}
              className={`nm-btn nm-focus${isSummaryOpen ? ' nm-btn--active' : ''}`}
              title="Toggle Top Talkers, Anomalies & AI Analyst summary drawer"
            >
              SUMMARY
            </button>
          )}

          <button
            type="button"
            onClick={onToggleMode}
            className="nm-btn nm-btn--primary-text nm-focus"
            title="Switch to Display Mode (D / Space)"
          >
            [D] DISPLAY
          </button>
        </div>
      </div>

      <div className="nm-filter-strip">
        <div className="nm-filter-group">
          <span className="nm-filter-kicker">PROCESS:</span>
          <div className="nm-chip-list" role="group" aria-label="Solo or mute Linux processes">
            <button
              type="button"
              aria-pressed={selectedProcess === null}
              onClick={() => onSelectProcess(null)}
              className={`nm-solo-all nm-focus${selectedProcess === null ? ' nm-solo-all--active' : ''}`}
            >
              ALL
            </button>

            {availableProcesses.map((proc) => {
              const isSelected = selectedProcess === proc;
              const isMuted = Boolean(mutedProcesses?.has(proc));

              return (
                <div
                  key={proc}
                  className={`nm-proc-pill${isSelected ? ' nm-proc-pill--solo' : ''}${isMuted ? ' nm-proc-pill--muted' : ''}`}
                >
                  <button
                    type="button"
                    aria-pressed={isSelected}
                    onClick={() => onSelectProcess(isSelected ? null : proc)}
                    className="nm-proc-solo-btn nm-focus"
                    title={isSelected ? `Clear solo filter for ${proc}` : `Solo ${proc}`}
                  >
                    {proc}
                  </button>
                  {onToggleMuteProcess && (
                    <button
                      type="button"
                      aria-pressed={isMuted}
                      aria-label={isMuted ? `Show ${proc}` : `Hide ${proc}`}
                      title={isMuted ? `Unmute ${proc}` : `Mute ${proc}`}
                      onClick={() => onToggleMuteProcess(proc)}
                      className="nm-proc-mute-btn nm-focus"
                    >
                      <EyeIcon off={isMuted} />
                    </button>
                  )}
                </div>
              );
            })}

            {mutedCount > 0 && onClearMutedProcesses && (
              <button
                type="button"
                onClick={onClearMutedProcesses}
                className="nm-unmute-link nm-focus"
              >
                Show {mutedCount} hidden
              </button>
            )}
          </div>
        </div>

        <div className="nm-legend">
          <span className="nm-legend-item">
            <span className="nm-legend-dot" style={{ backgroundColor: 'var(--nm-primary)' }} />
            &lt;5%
          </span>
          <span className="nm-legend-item">
            <span className="nm-legend-dot" style={{ backgroundColor: 'var(--nm-amber)' }} />
            5–20%
          </span>
          <span className="nm-legend-item">
            <span className="nm-legend-dot" style={{ backgroundColor: 'var(--nm-rose)' }} />
            &gt;20%
          </span>
        </div>
      </div>

      {isOffline && (
        <div role="status" className="nm-reconnect-banner">
          <div className="nm-reconnect-text">
            <WifiOffIcon />
            <span>Daemon {wsUrl} unreachable — retrying in 2s...</span>
          </div>
          {onReconnectNow && (
            <button
              type="button"
              onClick={onReconnectNow}
              className="nm-btn nm-btn--amber-solid nm-focus"
            >
              RETRY NOW
            </button>
          )}
        </div>
      )}
    </header>
  );
};

/**
 * Right-side Analyze Mode tabbed drawer (`INSPECTOR | SUMMARY`), pairing deterministic
 * anomaly flags and socket inspection with on-demand local Ollama AI analysis.
 */
export const TelemetryInspectDrawer: React.FC<TelemetryInspectDrawerProps> = ({
  selection,
  connections,
  allConnections,
  hostLocation,
  recentEvents = [],
  historyEvents = [],
  status = 'connected',
  topTalkers,
  activeTab,
  onTabChange,
  onInspectConnection,
  onSoloProcess,
  onShowAllAtCity,
  onFocusCamera,
  onResetView,
  onClose,
}) => {
  const [internalTab, setInternalTab] = useState<DrawerTab>(selection ? 'inspector' : 'summary');
  const [nowMs, setNowMs] = useState<number>(() => Date.now());
  const [ollamaModel, setOllamaModel] = useState<string>(readStoredModel);
  const [isAiExpanded, setIsAiExpanded] = useState<boolean>(false);

  // Summary AI Analyst state
  const [aiText, setAiText] = useState<string>('');
  const [aiStreaming, setAiStreaming] = useState<boolean>(false);
  const [aiError, setAiError] = useState<string | null>(null);
  const [aiTokensPerSec, setAiTokensPerSec] = useState<number | undefined>(undefined);
  const [copiedNotice, setCopiedNotice] = useState<boolean>(false);

  // Per-socket EXPLAIN state
  const [socketExplain, setSocketExplain] = useState<SocketExplainState | null>(null);

  const summaryAbortRef = useRef<AbortController | null>(null);
  const socketAbortRef = useRef<AbortController | null>(null);

  const currentTab: DrawerTab = activeTab ?? internalTab;
  const setTab = (tab: DrawerTab) => {
    setInternalTab(tab);
    onTabChange?.(tab);
  };

  useEffect(() => {
    const timer = window.setInterval(() => {
      setNowMs(Date.now());
    }, 1000);
    return () => window.clearInterval(timer);
  }, []);

  useEffect(() => {
    return () => {
      summaryAbortRef.current?.abort();
      socketAbortRef.current?.abort();
    };
  }, []);

  const handleModelChange = (value: string) => {
    setOllamaModel(value);
    try {
      window.localStorage.setItem(OLLAMA_MODEL_STORAGE_KEY, value);
    } catch {
      // Ignore storage errors in private browsing
    }
  };

  // Compute deterministic snapshot & anomaly flags only while SUMMARY is visible
  const liveSnapshot = useMemo(() => {
    if (currentTab !== 'summary' || !allConnections) return null;
    return buildTelemetryAiSnapshot(
      allConnections,
      hostLocation ?? {},
      recentEvents,
      historyEvents,
      nowMs
    );
  }, [currentTab, allConnections, hostLocation, recentEvents, historyEvents, nowMs]);

  const handleAnalyzeSnapshot = async () => {
    if (aiStreaming) {
      summaryAbortRef.current?.abort();
      setAiStreaming(false);
      return;
    }

    const sourceMap = allConnections ?? new Map<string, TrackedConnection>();
    if (sourceMap.size === 0 && historyEvents.length === 0) {
      setAiError('No active sockets or 10m history to analyze yet.');
      return;
    }

    const snapshot = buildTelemetryAiSnapshot(
      sourceMap,
      hostLocation ?? {},
      recentEvents,
      historyEvents,
      nowMs
    );
    const { system, user } = buildSnapshotPrompt(snapshot);

    const controller = new AbortController();
    summaryAbortRef.current?.abort();
    summaryAbortRef.current = controller;

    setAiText('');
    setAiError(null);
    setAiTokensPerSec(undefined);
    setAiStreaming(true);

    try {
      const result = await streamOllamaChat({
        model: ollamaModel,
        systemPrompt: system,
        userPrompt: user,
        numPredict: 240,
        signal: controller.signal,
        onToken: (text) => setAiText(text),
      });
      setAiText(result.text);
      setAiTokensPerSec(result.tokensPerSec);
    } catch (err) {
      if (!(err instanceof OllamaAbortError)) {
        setAiError(err instanceof Error ? err.message : 'Ollama request failed.');
      }
    } finally {
      setAiStreaming(false);
    }
  };

  const handleAnomalyAction = (anom: TelemetryAnomaly) => {
    if (anom.kind === 'high-share' && anom.key.startsWith('proc:')) {
      const procKey = anom.key.slice(5);
      const matched = topTalkers?.processes.find((p) => p.key === procKey)?.label ?? procKey;
      onSoloProcess?.(matched);
      return;
    }
    if ((anom.kind === 'beaconing' || anom.kind === 'burst') && anom.process) {
      onSoloProcess?.(anom.process);
      return;
    }
    const targetConn = allConnections?.get(anom.key);
    if (targetConn) {
      setTab('inspector');
      onInspectConnection?.(targetConn);
    }
  };

  const handleCopySnapshot = async () => {
    const sourceMap = allConnections ?? new Map<string, TrackedConnection>();
    const snapshot = buildTelemetryAiSnapshot(sourceMap, hostLocation ?? {}, recentEvents);
    const text = formatSnapshotForClipboard(snapshot);
    try {
      await navigator.clipboard.writeText(text);
      setCopiedNotice(true);
      window.setTimeout(() => setCopiedNotice(false), 1800);
    } catch {
      setAiError('Clipboard write blocked by browser permissions.');
    }
  };

  const handleExplainSocket = async (conn: TrackedConnection) => {
    if (socketExplain?.socketKey === conn.key && socketExplain.isStreaming) {
      socketAbortRef.current?.abort();
      setSocketExplain((prev) => (prev ? { ...prev, isStreaming: false } : null));
      return;
    }

    const { system, user } = buildSocketExplainPrompt(conn);
    const controller = new AbortController();
    socketAbortRef.current?.abort();
    socketAbortRef.current = controller;

    setSocketExplain({
      socketKey: conn.key,
      text: '',
      isStreaming: true,
      error: null,
    });

    try {
      const result = await streamOllamaChat({
        model: ollamaModel,
        systemPrompt: system,
        userPrompt: user,
        numPredict: 200,
        signal: controller.signal,
        onToken: (text) =>
          setSocketExplain((prev) =>
            prev && prev.socketKey === conn.key ? { ...prev, text } : prev
          ),
      });
      setSocketExplain((prev) =>
        prev && prev.socketKey === conn.key
          ? {
              ...prev,
              text: result.text,
              isStreaming: false,
              tokensPerSec: result.tokensPerSec,
            }
          : prev
      );
    } catch (err) {
      if (err instanceof OllamaAbortError) {
        setSocketExplain((prev) =>
          prev && prev.socketKey === conn.key ? { ...prev, isStreaming: false } : prev
        );
      } else {
        setSocketExplain({
          socketKey: conn.key,
          text: '',
          isStreaming: false,
          error: err instanceof Error ? err.message : 'Ollama request failed.',
        });
      }
    }
  };

  const visibleConnections =
    selection && selection.socketKey
      ? connections.filter((c) => c.key === selection.socketKey)
      : connections;

  const activeSockets = visibleConnections.filter((c) => c.status === 'active').length;
  const totalBytes = visibleConnections.reduce((sum, c) => sum + c.bytes, 0);
  const totalRate = visibleConnections.reduce(
    (sum, c) => sum + (c.status === 'active' ? c.bytesPerSec : 0),
    0
  );

  const placeTitle = selection
    ? [selection.city || 'Unknown City', selection.country || '??'].filter(Boolean).join(', ')
    : 'No Active Target';

  const maxShare =
    topTalkers && topTalkers.totalBytesPerSec > 0
      ? Math.max(0.01, ...topTalkers.processes.map((p) => p.share))
      : 1;

  return (
    <aside
      aria-label="Destination Inspector and Top Talkers Summary"
      className={`nm-drawer${currentTab === 'summary' && isAiExpanded ? ' nm-drawer--expanded' : ''}`}
    >
      <div className="nm-drawer-tabs" role="tablist" aria-label="Drawer view">
        <button
          type="button"
          role="tab"
          aria-selected={currentTab === 'inspector'}
          onClick={() => setTab('inspector')}
          className={`nm-drawer-tab nm-focus${currentTab === 'inspector' ? ' nm-drawer-tab--active' : ''}`}
        >
          INSPECTOR
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={currentTab === 'summary'}
          onClick={() => setTab('summary')}
          className={`nm-drawer-tab nm-focus${currentTab === 'summary' ? ' nm-drawer-tab--active' : ''}`}
        >
          SUMMARY
        </button>
      </div>

      {currentTab === 'inspector' ? (
        selection ? (
          <>
            <div className="nm-drawer-head">
              <div className="nm-drawer-title-row">
                <div className="nm-drawer-title-group">
                  <span className="nm-kicker">
                    {selection.socketKey ? 'SOCKET INSPECTOR' : 'DESTINATION INSPECTOR'}
                  </span>
                  <h2 className="nm-drawer-title">{placeTitle}</h2>
                  <span className="nm-drawer-coords">
                    {selection.lat.toFixed(4)}°, {selection.lng.toFixed(4)}°
                  </span>
                </div>

                <div className="nm-drawer-actions">
                  <button
                    type="button"
                    onClick={onFocusCamera}
                    className="nm-btn nm-btn--primary-text nm-focus"
                    title="Zoom globe to this destination"
                  >
                    FOCUS
                  </button>
                  <button
                    type="button"
                    onClick={onResetView}
                    className="nm-btn nm-focus"
                    title="Reset camera to host station"
                  >
                    HOST
                  </button>
                  <button
                    type="button"
                    onClick={onClose}
                    className="nm-btn nm-btn--icon nm-focus"
                    aria-label="Close inspector (Esc)"
                    title="Close inspector (Esc)"
                  >
                    <CloseIcon />
                  </button>
                </div>
              </div>

              <div className="nm-stat-grid">
                <div className="nm-stat-box">
                  <span className="nm-stat-label">ACTIVE</span>
                  <span
                    className="nm-stat-value"
                    style={{
                      color: activeSockets > 0 ? 'var(--nm-success)' : 'var(--nm-on-surface-variant)',
                    }}
                  >
                    {activeSockets}
                  </span>
                </div>
                <div className="nm-stat-box">
                  <span className="nm-stat-label">TOTAL</span>
                  <span className="nm-stat-value">{formatByteCount(totalBytes)}</span>
                </div>
                <div className="nm-stat-box">
                  <span className="nm-stat-label">RATE</span>
                  <span className="nm-stat-value" style={{ color: 'var(--nm-primary)' }}>
                    {formatByteRate(totalRate)}
                  </span>
                </div>
              </div>

              {selection.socketKey && connections.length > visibleConnections.length && (
                <div className="nm-drawer-banner">
                  <span>
                    Showing 1 targeted socket ({connections.length} total at city)
                  </span>
                  <button
                    type="button"
                    onClick={onShowAllAtCity}
                    className="nm-btn nm-btn--primary-solid nm-focus"
                  >
                    SHOW ALL ({connections.length})
                  </button>
                </div>
              )}
            </div>

            <div className="nm-drawer-body nm-scroll">
              {visibleConnections.length === 0 ? (
                <div className="nm-drawer-empty">
                  <p style={{ margin: 0 }}>
                    All tracked sockets at this destination have closed and decayed.
                  </p>
                  {selection.socketKey && connections.length > 0 && (
                    <button
                      type="button"
                      onClick={onShowAllAtCity}
                      className="nm-btn nm-btn--primary-solid nm-focus"
                    >
                      VIEW {connections.length} REMAINING AT CITY
                    </button>
                  )}
                </div>
              ) : (
                visibleConnections.map((conn) => {
                  const asnTag = formatAsnLabel(conn.asn, conn.org);
                  const isActive = conn.status === 'active';
                  const portBadge = classifyPort(conn.destPort);
                  const procDisplay =
                    conn.rawProcess && conn.rawProcess !== conn.process
                      ? `${conn.process} (via ${conn.rawProcess})`
                      : conn.process || 'unknown';
                  const isThisExplaining =
                    socketExplain?.socketKey === conn.key && socketExplain.isStreaming;
                  const showExplainBox = socketExplain?.socketKey === conn.key;

                  return (
                    <article
                      key={conn.key}
                      className={`nm-socket-card${isActive ? '' : ' nm-socket-card--closing'}`}
                    >
                      <header className="nm-socket-card-top">
                        <span className="nm-socket-proc" title={procDisplay}>
                          {procDisplay}
                        </span>
                        <div className="nm-socket-actions">
                          <button
                            type="button"
                            onClick={() => void handleExplainSocket(conn)}
                            className={`nm-btn nm-btn--xs nm-focus${isThisExplaining ? ' nm-btn--amber-soft' : ' nm-btn--primary-text'}`}
                            title={`Explain socket with local Ollama (${ollamaModel})`}
                          >
                            {isThisExplaining ? 'STOP' : 'EXPLAIN'}
                          </button>
                          <span
                            className={`nm-state-badge${isActive ? ' nm-state-badge--active' : ' nm-state-badge--closing'}`}
                          >
                            {isActive ? conn.state || 'ESTABLISHED' : 'CLOSING'}
                          </span>
                        </div>
                      </header>

                      <div className="nm-meta-grid">
                        <span className="nm-meta-key">ENDPOINT</span>
                        <div className="nm-endpoint-wrap">
                          <span className="nm-meta-val nm-meta-val--selectable">
                            {conn.localIp}:{conn.localPort} → {conn.destIp}:{conn.destPort}
                          </span>
                          {portBadge && (
                            <span className={`nm-port-badge nm-port-badge--${portBadge.severity}`}>
                              {portBadge.label}
                            </span>
                          )}
                        </div>

                        <span className="nm-meta-key">PID</span>
                        <span className="nm-meta-val">
                          {conn.pid > 0 ? conn.pid : 'unattributed'}
                        </span>

                        <span className="nm-meta-key">ASN / ORG</span>
                        <span className="nm-meta-val nm-meta-val--selectable nm-meta-val--amber">
                          {asnTag}
                        </span>

                        <span className="nm-meta-key">TRAFFIC</span>
                        <span className={`nm-meta-val${isActive ? '' : ' nm-meta-val--muted'}`}>
                          ↑ {formatByteCount(conn.bytesSent)} · ↓{' '}
                          {formatByteCount(conn.bytesReceived)} ·{' '}
                          <span style={{ color: isActive ? 'var(--nm-primary)' : undefined }}>
                            {formatByteRate(conn.bytesPerSec)}
                          </span>
                        </span>

                        <span className="nm-meta-key">DURATION</span>
                        <span className="nm-meta-val nm-meta-val--muted">
                          {formatDuration(conn.timestamp, nowMs, conn.closedAt)}
                        </span>
                      </div>

                      {conn.cmdline && (
                        <div className="nm-cmdline-block">
                          <span className="nm-meta-key">CMDLINE</span>
                          <code className="nm-cmdline-code">{conn.cmdline}</code>
                        </div>
                      )}

                      {showExplainBox && socketExplain && (
                        <div className="nm-socket-explain">
                          <div className="nm-socket-explain-head">
                            <span className="nm-kicker">
                              LOCAL AI ({ollamaModel})
                            </span>
                            <div className="nm-socket-actions">
                              {socketExplain.text && !socketExplain.isStreaming && (
                                <CopyTextButton
                                  text={socketExplain.text}
                                  title="Copy socket explanation to clipboard"
                                />
                              )}
                              <button
                                type="button"
                                onClick={() => {
                                  socketAbortRef.current?.abort();
                                  setSocketExplain(null);
                                }}
                                className="nm-btn nm-btn--icon nm-focus"
                                style={{ width: '20px', height: '20px' }}
                                aria-label="Dismiss AI explanation"
                              >
                                <CloseIcon size={11} />
                              </button>
                            </div>
                          </div>

                          {socketExplain.error ? (
                            <div className="nm-ai-error">{socketExplain.error}</div>
                          ) : (
                            <AiFormattedText
                              text={socketExplain.text || 'Analyzing socket...'}
                              isStreaming={socketExplain.isStreaming}
                            />
                          )}

                          {socketExplain.tokensPerSec !== undefined && !socketExplain.isStreaming && (
                            <div className="nm-ai-meta">
                              <span>{socketExplain.tokensPerSec.toFixed(1)} tok/s</span>
                            </div>
                          )}
                        </div>
                      )}
                    </article>
                  );
                })
              )}
            </div>
          </>
        ) : (
          <>
            <div className="nm-drawer-head">
              <div className="nm-drawer-title-row">
                <div className="nm-drawer-title-group">
                  <span className="nm-kicker">DESTINATION INSPECTOR</span>
                  <h2 className="nm-drawer-title" style={{ color: 'var(--nm-on-surface-variant)' }}>
                    No Active Target
                  </h2>
                </div>
                <button
                  type="button"
                  onClick={onClose}
                  className="nm-btn nm-btn--icon nm-focus"
                  aria-label="Close drawer (Esc)"
                >
                  <CloseIcon />
                </button>
              </div>
              <div className="nm-stat-grid">
                <div className="nm-stat-box">
                  <span className="nm-stat-label">ACTIVE</span>
                  <span className="nm-stat-value" style={{ color: 'var(--nm-on-surface-variant)' }}>
                    0
                  </span>
                </div>
                <div className="nm-stat-box">
                  <span className="nm-stat-label">TOTAL</span>
                  <span className="nm-stat-value" style={{ color: 'var(--nm-on-surface-variant)' }}>
                    —
                  </span>
                </div>
                <div className="nm-stat-box">
                  <span className="nm-stat-label">RATE</span>
                  <span className="nm-stat-value" style={{ color: 'var(--nm-on-surface-variant)' }}>
                    —
                  </span>
                </div>
              </div>
            </div>
            <div className="nm-drawer-empty">
              {status === 'disconnected' && <CloudOffIcon />}
              <p style={{ margin: 0 }}>
                {status === 'disconnected'
                  ? 'Socket inspection is unavailable while the NETMON daemon is disconnected.'
                  : 'Click any arc, city marker, or stream row to inspect live socket details.'}
              </p>
            </div>
          </>
        )
      ) : (
        /* SUMMARY TAB: Local AI Analyst + Deterministic Anomalies + Top 5 Processes & ASNs */
        <>
          <div className="nm-drawer-head">
            <div className="nm-drawer-title-row">
              <div className="nm-drawer-title-group">
                <span className="nm-kicker">HOST TELEMETRY SUMMARY</span>
                <h2 className="nm-drawer-title">Analyst & Top Talkers</h2>
              </div>
              <button
                type="button"
                onClick={onClose}
                className="nm-btn nm-btn--icon nm-focus"
                aria-label="Close summary drawer (Esc)"
              >
                <CloseIcon />
              </button>
            </div>
          </div>

          <div className="nm-drawer-body nm-scroll">
            {/* Local AI Analyst Card */}
            <section className={`nm-ai-card${isAiExpanded ? ' nm-ai-card--expanded' : ''}`}>
              <div className="nm-ai-header">
                <span className="nm-kicker">AI ANALYST (OLLAMA LOCAL)</span>
                <div className="nm-ai-actions">
                  <label className="nm-ai-model-wrap">
                    <span className="nm-ai-model-label">MODEL</span>
                    <input
                      type="text"
                      value={ollamaModel}
                      onChange={(e) => handleModelChange(e.target.value)}
                      aria-label="Ollama model name"
                      className="nm-ai-model-input nm-focus"
                    />
                  </label>
                  <button
                    type="button"
                    onClick={() => setIsAiExpanded((prev) => !prev)}
                    className={`nm-btn nm-btn--xs nm-focus${isAiExpanded ? ' nm-btn--active' : ''}`}
                    title={isAiExpanded ? 'Shrink drawer to 380px' : 'Expand drawer to 540px for easier reading'}
                  >
                    {isAiExpanded ? '⤡ SHRINK' : '⤢ EXPAND'}
                  </button>
                </div>
              </div>

              {liveSnapshot && liveSnapshot.anomalies.length > 0 && (
                <div className="nm-ai-anomalies" aria-label="Detected heuristic signals">
                  {liveSnapshot.anomalies.slice(0, 4).map((anom) => {
                    const isProc =
                      anom.kind === 'high-share' ||
                      anom.kind === 'beaconing' ||
                      anom.kind === 'burst';
                    return (
                      <button
                        key={`${anom.kind}-${anom.key}`}
                        type="button"
                        onClick={() => handleAnomalyAction(anom)}
                        className="nm-ai-anomaly-btn nm-focus"
                        title={isProc ? 'Solo this process on the globe' : 'Inspect socket and focus globe'}
                      >
                        <span className="nm-ai-anomaly-main">
                          <span className={`nm-port-badge nm-port-badge--${anom.severity}`}>
                            {anom.label}
                          </span>
                          <span className="nm-ai-anomaly-detail">{anom.detail}</span>
                        </span>
                        <span className="nm-ai-anomaly-jump">
                          {isProc ? 'SOLO →' : 'INSPECT →'}
                        </span>
                      </button>
                    );
                  })}
                </div>
              )}

              <div className="nm-ai-actions">
                <button
                  type="button"
                  onClick={() => void handleAnalyzeSnapshot()}
                  className={`nm-btn nm-focus${aiStreaming ? ' nm-btn--amber-soft' : ' nm-btn--primary-solid'}`}
                >
                  {aiStreaming ? 'STOP' : 'ANALYZE SNAPSHOT'}
                </button>
                <button
                  type="button"
                  onClick={() => void handleCopySnapshot()}
                  className="nm-btn nm-focus"
                  title="Copy compact JSON snapshot + prompt to clipboard"
                >
                  {copiedNotice ? 'COPIED ✓' : 'COPY PROMPT'}
                </button>
              </div>

              {aiError && <div className="nm-ai-error">{aiError}</div>}

              {(aiText || aiStreaming) && (
                <AiFormattedText
                  text={aiText || 'Analyzing snapshot...'}
                  isStreaming={aiStreaming}
                />
              )}

              {aiText && !aiStreaming && (
                <div className="nm-ai-meta">
                  <span>
                    {ollamaModel}
                    {aiTokensPerSec !== undefined ? ` · ${aiTokensPerSec.toFixed(1)} tok/s` : ''}
                  </span>
                  <CopyTextButton
                    text={aiText}
                    title="Copy AI analysis to clipboard"
                  />
                </div>
              )}
            </section>

            {!topTalkers ||
            (topTalkers.processes.length === 0 && topTalkers.asns.length === 0) ? (
              <div className="nm-drawer-empty">
                <p style={{ margin: 0 }}>No active host traffic recorded yet.</p>
              </div>
            ) : (
              <>
                <section className="nm-summary-card">
                  <header className="nm-summary-head">
                    <span className="nm-kicker">TOP 5 PROCESSES · THROUGHPUT</span>
                    <span
                      className="nm-tabular"
                      style={{
                        fontFamily: 'var(--nm-font-mono)',
                        fontSize: '12px',
                        color: 'var(--nm-on-surface-variant)',
                      }}
                    >
                      {formatByteRate(topTalkers.totalBytesPerSec)}
                    </span>
                  </header>

                  <div className="nm-summary-list">
                    {topTalkers.processes.map((entry) => {
                      const color = getThermalAccent(entry.share);
                      const pct = entry.share * 100;
                      const barWidth = Math.max(2, Math.min(100, (entry.share / maxShare) * 100));
                      return (
                        <div key={entry.key} className="nm-summary-item">
                          <div className="nm-summary-row">
                            <span className="nm-summary-name" title={`${entry.label} (${entry.socketCount} sockets)`}>
                              {entry.label}
                            </span>
                            <span className="nm-summary-metric" style={{ color }}>
                              {formatByteRate(entry.bytesPerSec)} ({pct.toFixed(1)}%)
                            </span>
                          </div>
                          <div className="nm-bar-track">
                            <div
                              className="nm-bar-fill"
                              style={{ width: `${barWidth}%`, backgroundColor: color }}
                            />
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </section>

                <section className="nm-summary-card">
                  <header className="nm-summary-head">
                    <span className="nm-kicker">TOP 5 ASNs · TRAFFIC SHARE</span>
                    <span
                      className="nm-tabular"
                      style={{
                        fontFamily: 'var(--nm-font-mono)',
                        fontSize: '12px',
                        color: 'var(--nm-on-surface-variant)',
                      }}
                    >
                      {formatByteCount(topTalkers.totalBytes)}
                    </span>
                  </header>

                  <div className="nm-summary-list">
                    {topTalkers.asns.map((entry) => {
                      const color = getThermalAccent(entry.share);
                      const pct = entry.share * 100;
                      const barWidth = Math.max(2, Math.min(100, pct));
                      return (
                        <div key={entry.key} className="nm-summary-item">
                          <div className="nm-summary-row">
                            <span className="nm-summary-name" title={entry.label}>
                              {entry.label}
                            </span>
                            <span className="nm-summary-metric" style={{ color }}>
                              {pct.toFixed(1)}%
                            </span>
                          </div>
                          <div className="nm-bar-track">
                            <div
                              className="nm-bar-fill"
                              style={{ width: `${barWidth}%`, backgroundColor: color }}
                            />
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </section>
              </>
            )}
          </div>
        </>
      )}
    </aside>
  );
};

/**
 * Full-width collapsible bottom stream dock for Analyze Mode (expanded by default) with
 * sticky-header table layout, search filter, freeze-frame pause/resume buffer, port badges,
 * and disconnected empty state referencing `netmon-daemon-fc.service`.
 */
export const TelemetryStreamDock: React.FC<TelemetryStreamDockProps> = ({
  status = 'connected',
  wsUrl = 'ws://localhost:8080',
  onReconnectNow,
  selectedProcess,
  onClearProcessFilter,
  recentEvents,
  isPaused = false,
  pausedBufferedCount = 0,
  onTogglePause,
  selectedSocketKey,
  onSelectEvent,
}) => {
  const [searchQuery, setSearchQuery] = useState<string>('');
  const [isCollapsed, setIsCollapsed] = useState<boolean>(false);

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'l' || e.key === 'L') {
        setIsCollapsed((prev) => !prev);
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, []);

  const isOffline = status === 'disconnected';
  const normalizedQuery = searchQuery.trim().toLowerCase();

  const filteredEvents = recentEvents.filter((evt) => {
    if (selectedProcess && evt.process.toLowerCase() !== selectedProcess.toLowerCase()) {
      return false;
    }

    if (!normalizedQuery) return true;

    const asnTag = formatAsnLabel(evt.asn, evt.org).toLowerCase();
    const target = `${evt.destIp}:${evt.destPort}`.toLowerCase();
    const location = `${evt.city || ''} ${evt.country || ''}`.toLowerCase();

    return (
      evt.process.toLowerCase().includes(normalizedQuery) ||
      target.includes(normalizedQuery) ||
      location.includes(normalizedQuery) ||
      asnTag.includes(normalizedQuery)
    );
  });

  return (
    <section aria-label="Live Connection Stream" className="nm-dock">
      <div className={`nm-dock-bar${isCollapsed ? '' : ' nm-dock-bar--expanded'}`}>
        <div className="nm-dock-title-group">
          <span className="nm-dock-title">LIVE CONNECTION STREAM</span>
          <span className={`nm-count-badge${isOffline && recentEvents.length === 0 ? ' nm-count-badge--offline' : ''}`}>
            {filteredEvents.length}
          </span>

          {selectedProcess && (
            <span className="nm-filter-badge">
              <span>FILTER: {selectedProcess}</span>
              {onClearProcessFilter && (
                <button
                  type="button"
                  onClick={onClearProcessFilter}
                  className="nm-filter-badge-close nm-focus"
                  aria-label={`Clear process filter ${selectedProcess}`}
                >
                  <CloseIcon size={12} />
                </button>
              )}
            </span>
          )}
        </div>

        <div className="nm-dock-controls">
          {isPaused && (
            <span className="nm-buffered-badge">
              <span className="nm-buffered-dot" aria-hidden="true" />
              PAUSED · +{pausedBufferedCount} buffered
            </span>
          )}

          {onTogglePause && !isOffline && (
            <button
              type="button"
              onClick={onTogglePause}
              aria-pressed={isPaused}
              className={`nm-btn nm-focus${isPaused ? ' nm-btn--amber-soft' : ''}`}
              title={isPaused ? 'Resume live connection stream' : 'Pause stream feed without pausing globe'}
            >
              {isPaused ? <PlayIcon /> : <PauseIcon />}
              <span>{isPaused ? 'RESUME' : 'PAUSE'}</span>
            </button>
          )}

          <div className="nm-search-wrap">
            <span className="nm-search-icon">
              <SearchIcon />
            </span>
            <input
              type="text"
              disabled={isOffline && recentEvents.length === 0}
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder={isCollapsed ? 'Search...' : 'Search ASN / org / IP / city...'}
              aria-label="Filter connection stream by ASN, organization, IP, port, city, or process"
              className="nm-search-input"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="nm-search-clear nm-focus"
                aria-label="Clear search filter"
              >
                <CloseIcon size={13} />
              </button>
            )}
          </div>

          <button
            type="button"
            onClick={() => setIsCollapsed((prev) => !prev)}
            aria-expanded={!isCollapsed}
            className="nm-btn nm-focus"
            title="Toggle stream dock (L)"
          >
            {isCollapsed ? '▴ EXPAND [L]' : '▾ COLLAPSE [L]'}
          </button>
        </div>
      </div>

      {!isCollapsed &&
        (isOffline && recentEvents.length === 0 ? (
          <div className="nm-dock-empty">
            <div className="nm-dock-empty-title">
              <span className="nm-status-dot nm-status-dot--disconnected" aria-hidden="true" />
              <span>Waiting for telemetry daemon on {wsUrl}</span>
            </div>
            <p className="nm-dock-empty-sub">
              Verify <code>netmon-daemon-fc.service</code> is running or trigger a manual reconnect.
            </p>
            {onReconnectNow && (
              <button
                type="button"
                onClick={onReconnectNow}
                className="nm-btn nm-btn--primary-solid nm-focus"
                style={{ marginTop: '4px' }}
              >
                RETRY CONNECTION
              </button>
            )}
          </div>
        ) : filteredEvents.length === 0 ? (
          <div className="nm-dock-empty">
            <p className="nm-dock-empty-sub" style={{ fontStyle: 'italic' }}>
              {normalizedQuery
                ? `No recent events matching "${searchQuery.trim()}"...`
                : selectedProcess
                  ? `No recent events for "${selectedProcess}"...`
                  : 'Waiting for outbound host traffic...'}
            </p>
          </div>
        ) : (
          <div className="nm-table-wrap nm-scroll">
            <table className="nm-table">
              <thead>
                <tr>
                  <th scope="col">TIMESTAMP</th>
                  <th scope="col">PROCESS</th>
                  <th scope="col">DESTINATION</th>
                  <th scope="col">ASN / ORG</th>
                  <th scope="col" style={{ textAlign: 'right' }}>
                    LOCATION
                  </th>
                </tr>
              </thead>
              <tbody>
                {filteredEvents.map((evt) => {
                  const asnTag = formatAsnLabel(evt.asn, evt.org);
                  const isSelected = selectedSocketKey === evt.key;
                  const portBadge = classifyPort(evt.destPort);

                  return (
                    <tr
                      key={evt.key + evt.timestamp}
                      aria-selected={isSelected}
                      onClick={() => onSelectEvent?.(evt)}
                      className={`nm-stream-row${isSelected ? ' nm-stream-row--selected' : ''}`}
                      title="Inspect socket and focus globe"
                    >
                      <td className="nm-td-time">
                        {new Date(evt.timestamp).toLocaleTimeString()}
                      </td>
                      <td className="nm-td-proc">[{evt.process || 'unknown'}]</td>
                      <td className="nm-td-dest">
                        <span className="nm-dest-cell">
                          <span>
                            {evt.destIp}:{evt.destPort}
                          </span>
                          {portBadge && (
                            <span className={`nm-port-badge nm-port-badge--${portBadge.severity}`}>
                              {portBadge.label}
                            </span>
                          )}
                        </span>
                      </td>
                      <td className="nm-td-asn" title={asnTag}>
                        [{asnTag}]
                      </td>
                      <td className="nm-td-loc">
                        {evt.city ? `${evt.city}, ` : ''}
                        {evt.country || '??'}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        ))}
    </section>
  );
};
