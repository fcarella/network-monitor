#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${WEB_DIR}/src/components/TelemetryOverlay.tsx"
/**
 * @file TelemetryOverlay.tsx
 * @brief Console Shell HUD components for Analyze Mode (`TelemetryHeader`, `TelemetryInspectDrawer`,
 *        `TelemetryStreamDock`) and the minimalist floating `DisplayPill` used in Display Mode.
 */
import React, { useEffect, useState } from 'react';
import type {
  ConnectionOpenEvent,
  InspectionSelection,
  TrackedConnection,
} from '../types/telemetry';

/** Host geolocation summary displayed in the Analyze Mode top bar. */
export interface HostDisplayLocation {
  lat: number;
  lng: number;
  city?: string;
  country?: string;
  publicIp?: string;
  isValid?: boolean;
}

/** Props accepted by `TelemetryHeader`. */
export interface TelemetryHeaderProps {
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  conduitCount: number;
  totalBytesPerSec: number;
  availableProcesses: string[];
  selectedProcess: string | null;
  onSelectProcess: (process: string | null) => void;
  isTrunked: boolean;
  onToggleTrunked: () => void;
  hostLocation: HostDisplayLocation;
}

/** Props accepted by `TelemetryInspectDrawer`. */
export interface TelemetryInspectDrawerProps {
  selection: InspectionSelection;
  connections: TrackedConnection[];
  onShowAllAtCity: () => void;
  onFocusCamera: () => void;
  onResetView: () => void;
  onClose: () => void;
}

/** Props accepted by `TelemetryStreamDock`. */
export interface TelemetryStreamDockProps {
  selectedProcess: string | null;
  recentEvents: ConnectionOpenEvent[];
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

/** Maps WebSocket connection status to its indicator color. */
function getStatusColor(status: 'connecting' | 'connected' | 'disconnected'): string {
  return {
    connected: '#10b981',
    connecting: '#f59e0b',
    disconnected: '#ef4444',
  }[status];
}

/** Formats optional GeoLite2-ASN fields into a compact `AS<num> <org>` tag for stream rows and drawers. */
function formatAsnTag(asn?: number, org?: string): string {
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

/** Formats instantaneous byte throughput into `B/s`, `KB/s`, `MB/s`, or `GB/s`. */
function formatByteRate(bytesPerSec: number): string {
  return `${formatByteCount(bytesPerSec)}/s`;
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

/** Minimalist floating status pill rendered over the full-bleed globe in Display Mode. */
export const DisplayPill: React.FC<DisplayPillProps> = ({
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  totalBytesPerSec,
}) => {
  const statusColor = getStatusColor(status);

  return (
    <div style={styles.displayHudContainer}>
      <div style={styles.displayPill}>
        <span
          style={{
            ...styles.statusDot,
            backgroundColor: statusColor,
            boxShadow: `0 0 10px ${statusColor}`,
          }}
        />
        <span style={styles.displayTitle}>NETMON</span>
        <span style={styles.displayDivider}>|</span>
        <span style={styles.displayMetric}>{activeCount} SOCKETS</span>
        <span style={styles.displayDivider}>|</span>
        <span style={styles.displayMetric}>{conduitCount} CONDUITS</span>
        <span style={styles.displayDivider}>|</span>
        <span style={styles.displayRate}>{formatByteRate(totalBytesPerSec)}</span>
        <button
          type="button"
          onClick={onToggleMode}
          style={styles.displayModeButton}
          title="Switch to Analyze Mode (A / Space)"
        >
          [A] ANALYZE
        </button>
      </div>
    </div>
  );
};

/**
 * Slim full-width top toolbar and process filter strip for Analyze Mode.
 * Occupies its own flex row above the globe canvas so it never occludes map content.
 */
export const TelemetryHeader: React.FC<TelemetryHeaderProps> = ({
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  totalBytesPerSec,
  availableProcesses,
  selectedProcess,
  onSelectProcess,
  isTrunked,
  onToggleTrunked,
  hostLocation,
}) => {
  const statusColor = getStatusColor(status);
  const hostPlace = [hostLocation.city, hostLocation.country].filter(Boolean).join(', ') || 'Resolving...';

  return (
    <header style={styles.topShell}>
      {/* Primary Toolbar Row */}
      <div style={styles.toolbarRow}>
        <div style={styles.brandGroup}>
          <span style={styles.appTitle}>NETMON</span>
          <span style={styles.headerDivider}>|</span>
          <span style={styles.stationLabel}>
            HOST: {hostPlace}
            {hostLocation.publicIp ? ` · ${hostLocation.publicIp}` : ''}
            {` (${hostLocation.lat.toFixed(2)}°, ${hostLocation.lng.toFixed(2)}°)`}
          </span>
        </div>

        <div style={styles.metricsGroup}>
          <div style={styles.statusPill}>
            <span
              style={{
                ...styles.statusDot,
                backgroundColor: statusColor,
                boxShadow: `0 0 8px ${statusColor}`,
              }}
            />
            <span style={styles.statusText}>{status.toUpperCase()}</span>
          </div>

          <div style={styles.inlineMetric}>
            <span style={styles.metricValue}>{activeCount}</span>
            <span style={styles.metricLabel}>SOCKETS</span>
          </div>

          <div style={styles.inlineMetric}>
            <span style={styles.metricValue}>{conduitCount}</span>
            <span style={styles.metricLabel}>{isTrunked ? 'TRUNKS' : 'ARCS'}</span>
          </div>

          <div style={styles.inlineMetric}>
            <span style={{ ...styles.metricValue, color: '#38bdf8' }}>
              {formatByteRate(totalBytesPerSec)}
            </span>
            <span style={styles.metricLabel}>RATE</span>
          </div>

          <button
            type="button"
            onClick={onToggleTrunked}
            style={{
              ...styles.actionButton,
              ...(isTrunked ? styles.actionButtonActive : {}),
            }}
            title="Aggregate parallel sockets sharing destination coordinates"
          >
            {isTrunked ? 'TRUNKED' : 'EXPLODED'}
          </button>

          <button
            type="button"
            onClick={onToggleMode}
            style={styles.actionButton}
            title="Switch to Display Mode (D / Space)"
          >
            [D] DISPLAY
          </button>
        </div>
      </div>

      {/* Secondary Process Filter & Thermal Legend Strip */}
      <div style={styles.filterStrip}>
        <div style={styles.filterChipsGroup}>
          <span style={styles.filterLabel}>PROCESS:</span>
          <button
            type="button"
            onClick={() => onSelectProcess(null)}
            style={{
              ...styles.filterChip,
              ...(selectedProcess === null ? styles.filterChipActive : {}),
            }}
          >
            ALL
          </button>
          {availableProcesses.map((proc) => {
            const isSelected = selectedProcess === proc;
            return (
              <button
                key={proc}
                type="button"
                onClick={() => onSelectProcess(isSelected ? null : proc)}
                style={{
                  ...styles.filterChip,
                  ...(isSelected ? styles.filterChipActive : {}),
                }}
              >
                {proc}
              </button>
            );
          })}
        </div>

        <div style={styles.thermalLegend}>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#38bdf8' }} /> &lt;5%
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#fbbf24' }} /> 5–20%
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#f43f5e' }} /> &gt;20%
          </span>
        </div>
      </div>
    </header>
  );
};

/**
 * Right-side Analyze Mode inspection drawer mounted beside the globe canvas inside the middle
 * flex row, exposing PID, raw runtime, full cmdline, ASN/org, byte totals, and live duration.
 */
export const TelemetryInspectDrawer: React.FC<TelemetryInspectDrawerProps> = ({
  selection,
  connections,
  onShowAllAtCity,
  onFocusCamera,
  onResetView,
  onClose,
}) => {
  const [nowMs, setNowMs] = useState<number>(() => Date.now());

  // Tick once per second only while the drawer is open so socket duration stays current.
  useEffect(() => {
    const timer = window.setInterval(() => {
      setNowMs(Date.now());
    }, 1000);
    return () => window.clearInterval(timer);
  }, []);

  const visibleConnections = selection.socketKey
    ? connections.filter((c) => c.key === selection.socketKey)
    : connections;

  const activeSockets = visibleConnections.filter((c) => c.status === 'active').length;
  const totalBytes = visibleConnections.reduce((sum, c) => sum + c.bytes, 0);
  const totalRate = visibleConnections.reduce(
    (sum, c) => sum + (c.status === 'active' ? c.bytesPerSec : 0),
    0
  );

  const placeTitle = [selection.city || 'Unknown City', selection.country || '??']
    .filter(Boolean)
    .join(', ');

  return (
    <aside
      aria-label="Destination socket inspector"
      style={styles.drawerShell}
    >
      <div style={styles.drawerHeader}>
        <div style={styles.drawerTitleGroup}>
          <span style={styles.drawerKicker}>
            {selection.socketKey ? 'SOCKET INSPECTOR' : 'DESTINATION INSPECTOR'}
          </span>
          <h2 style={styles.drawerTitle}>{placeTitle}</h2>
          <span style={styles.drawerCoords}>
            {selection.lat.toFixed(4)}°, {selection.lng.toFixed(4)}°
          </span>
        </div>

        <div style={styles.drawerActionGroup}>
          <button
            type="button"
            onClick={onFocusCamera}
            style={styles.drawerButton}
            title="Zoom globe to this destination"
          >
            FOCUS
          </button>
          <button
            type="button"
            onClick={onResetView}
            style={styles.drawerButton}
            title="Reset camera to host station"
          >
            HOST
          </button>
          <button
            type="button"
            onClick={onClose}
            style={styles.drawerCloseButton}
            aria-label="Close inspector (Esc)"
            title="Close inspector (Esc)"
          >
            ×
          </button>
        </div>
      </div>

      {/* Aggregate summary strip */}
      <div style={styles.drawerSummaryRow}>
        <div style={styles.drawerStatBox}>
          <span style={styles.drawerStatValue}>{activeSockets}</span>
          <span style={styles.drawerStatLabel}>ACTIVE</span>
        </div>
        <div style={styles.drawerStatBox}>
          <span style={styles.drawerStatValue}>{formatByteCount(totalBytes)}</span>
          <span style={styles.drawerStatLabel}>TOTAL</span>
        </div>
        <div style={styles.drawerStatBox}>
          <span style={{ ...styles.drawerStatValue, color: '#38bdf8' }}>
            {formatByteRate(totalRate)}
          </span>
          <span style={styles.drawerStatLabel}>RATE</span>
        </div>
      </div>

      {selection.socketKey && connections.length > visibleConnections.length && (
        <div style={styles.drawerBanner}>
          <span>Showing 1 targeted socket ({connections.length} total at city)</span>
          <button
            type="button"
            onClick={onShowAllAtCity}
            style={styles.drawerBannerButton}
          >
            SHOW ALL ({connections.length})
          </button>
        </div>
      )}

      <div style={styles.drawerBody}>
        {visibleConnections.length === 0 ? (
          <div style={styles.drawerEmpty}>
            All tracked sockets at this destination have closed and decayed.
            {selection.socketKey && connections.length > 0 && (
              <button
                type="button"
                onClick={onShowAllAtCity}
                style={{ ...styles.drawerBannerButton, marginTop: '10px' }}
              >
                VIEW {connections.length} REMAINING AT CITY
              </button>
            )}
          </div>
        ) : (
          visibleConnections.map((conn) => {
            const asnTag = formatAsnTag(conn.asn, conn.org);
            const isActive = conn.status === 'active';
            const procDisplay =
              conn.rawProcess && conn.rawProcess !== conn.process
                ? `${conn.process} (via ${conn.rawProcess})`
                : conn.process || 'unknown';

            return (
              <div
                key={conn.key}
                style={{
                  ...styles.socketCard,
                  opacity: isActive ? 1 : 0.65,
                  borderColor: isActive
                    ? 'rgba(56, 189, 248, 0.22)'
                    : 'rgba(244, 63, 94, 0.28)',
                }}
              >
                <div style={styles.socketCardTop}>
                  <span style={styles.socketProcess}>{procDisplay}</span>
                  <span
                    style={{
                      ...styles.socketStateBadge,
                      color: isActive ? '#34d399' : '#fb7185',
                      borderColor: isActive
                        ? 'rgba(52, 211, 153, 0.35)'
                        : 'rgba(251, 113, 133, 0.35)',
                    }}
                  >
                    {isActive ? conn.state || 'ESTABLISHED' : 'CLOSING'}
                  </span>
                </div>

                <div style={styles.socketMetaGrid}>
                  <span style={styles.metaKey}>ENDPOINT</span>
                  <span style={styles.metaSelectable}>
                    {conn.localIp}:{conn.localPort} → {conn.destIp}:{conn.destPort}
                  </span>

                  <span style={styles.metaKey}>PID</span>
                  <span style={styles.metaValue}>{conn.pid > 0 ? conn.pid : 'unattributed'}</span>

                  <span style={styles.metaKey}>ASN / ORG</span>
                  <span style={{ ...styles.metaSelectable, color: '#fbbf24' }}>{asnTag}</span>

                  <span style={styles.metaKey}>TRAFFIC</span>
                  <span style={styles.metaValue}>
                    ↑ {formatByteCount(conn.bytesSent)} · ↓ {formatByteCount(conn.bytesReceived)} ·{' '}
                    <span style={{ color: '#38bdf8' }}>{formatByteRate(conn.bytesPerSec)}</span>
                  </span>

                  <span style={styles.metaKey}>DURATION</span>
                  <span style={styles.metaValue}>
                    {formatDuration(conn.timestamp, nowMs, conn.closedAt)}
                  </span>
                </div>

                {conn.cmdline && (
                  <div style={styles.cmdlineBlock}>
                    <span style={styles.metaKey}>CMDLINE</span>
                    <code style={styles.cmdlineCode}>{conn.cmdline}</code>
                  </div>
                )}
              </div>
            );
          })
        )}
      </div>
    </aside>
  );
};

/**
 * Full-width collapsible bottom stream dock for Analyze Mode (expanded by default).
 * Toggle via button click or the `L` hotkey (ignored while typing in an input field).
 */
export const TelemetryStreamDock: React.FC<TelemetryStreamDockProps> = ({
  selectedProcess,
  recentEvents,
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

  const normalizedQuery = searchQuery.trim().toLowerCase();
  const filteredEvents = recentEvents.filter((evt) => {
    if (selectedProcess && evt.process.toLowerCase() !== selectedProcess.toLowerCase()) {
      return false;
    }

    if (!normalizedQuery) {
      return true;
    }

    const asnTag = formatAsnTag(evt.asn, evt.org).toLowerCase();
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
    <section
      aria-label="Live connection stream"
      style={styles.dockContainer}
    >
      <div style={styles.dockHeader}>
        <div style={styles.feedTitleRow}>
          <span style={styles.dockTitle}>LIVE CONNECTION STREAM</span>
          <span style={styles.countBadge}>{filteredEvents.length}</span>
          {selectedProcess && (
            <span style={styles.feedFilterBadge}>FILTER: {selectedProcess}</span>
          )}
        </div>

        <div style={styles.dockControls}>
          <div style={styles.searchGroup}>
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Search ASN / org / IP / city..."
              aria-label="Filter connection stream by ASN, organization, IP, port, city, or process"
              style={styles.searchInput}
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                style={styles.clearSearchButton}
                aria-label="Clear search filter"
              >
                ×
              </button>
            )}
          </div>

          <button
            type="button"
            onClick={() => setIsCollapsed((prev) => !prev)}
            style={styles.collapseButton}
            aria-expanded={!isCollapsed}
            title="Toggle stream dock (L)"
          >
            {isCollapsed ? '▴ EXPAND [L]' : '▾ COLLAPSE [L]'}
          </button>
        </div>
      </div>

      {!isCollapsed && (
        <div style={styles.feedScroll}>
          {filteredEvents.length === 0 ? (
            <div style={styles.emptyMessage}>
              {normalizedQuery
                ? `No recent events matching "${searchQuery.trim()}"...`
                : selectedProcess
                  ? `No recent events for "${selectedProcess}"...`
                  : 'Waiting for outbound host traffic...'}
            </div>
          ) : (
            filteredEvents.map((evt) => {
              const asnTag = formatAsnTag(evt.asn, evt.org);
              const isSelected = selectedSocketKey === evt.key;
              return (
                <button
                  key={evt.key + evt.timestamp}
                  type="button"
                  onClick={() => onSelectEvent?.(evt)}
                  style={{
                    ...styles.feedRowButton,
                    ...(isSelected ? styles.feedRowSelected : {}),
                  }}
                  title="Inspect socket and focus globe"
                >
                  <span style={styles.feedTime}>
                    {new Date(evt.timestamp).toLocaleTimeString()}
                  </span>
                  <span style={styles.feedProcess}>[{evt.process || 'unknown'}]</span>
                  <span style={styles.feedTarget}>
                    {evt.destIp}:{evt.destPort}
                  </span>
                  <span style={styles.feedAsn} title={asnTag}>
                    [{asnTag}]
                  </span>
                  <span style={styles.feedLocation}>
                    {evt.city ? `${evt.city}, ` : ''}
                    {evt.country || '??'}
                  </span>
                </button>
              );
            })
          )}
        </div>
      )}
    </section>
  );
};

const styles: Record<string, React.CSSProperties> = {
  displayHudContainer: {
    position: 'absolute',
    bottom: '24px',
    left: '24px',
    pointerEvents: 'none',
    fontFamily: 'monospace',
    color: '#e2e8f0',
    zIndex: 20,
  },
  displayPill: {
    pointerEvents: 'auto',
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    backgroundColor: 'rgba(15, 23, 42, 0.55)',
    backdropFilter: 'blur(10px)',
    border: '1px solid rgba(56, 189, 248, 0.22)',
    borderRadius: '999px',
    padding: '8px 16px',
    fontSize: '11px',
    letterSpacing: '1px',
  },
  displayTitle: {
    color: '#38bdf8',
    fontWeight: 'bold',
  },
  displayDivider: {
    color: 'rgba(255, 255, 255, 0.15)',
  },
  displayMetric: {
    color: '#cbd5e1',
  },
  displayRate: {
    color: '#38bdf8',
    fontWeight: 'bold',
  },
  displayModeButton: {
    marginLeft: '4px',
    backgroundColor: 'rgba(56, 189, 248, 0.12)',
    border: '1px solid rgba(56, 189, 248, 0.35)',
    color: '#7dd3fc',
    borderRadius: '999px',
    padding: '3px 10px',
    fontSize: '10px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    letterSpacing: '0.5px',
  },
  topShell: {
    flexShrink: 0,
    backgroundColor: 'rgba(10, 15, 28, 0.96)',
    borderBottom: '1px solid rgba(56, 189, 248, 0.18)',
    fontFamily: 'monospace',
    color: '#e2e8f0',
    zIndex: 20,
  },
  toolbarRow: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '16px',
    padding: '8px 16px',
    minHeight: '44px',
    boxSizing: 'border-box',
    flexWrap: 'wrap',
  },
  brandGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
    minWidth: 0,
  },
  appTitle: {
    fontSize: '14px',
    fontWeight: 'bold',
    letterSpacing: '1.5px',
    color: '#38bdf8',
    flexShrink: 0,
  },
  headerDivider: {
    color: 'rgba(255, 255, 255, 0.15)',
  },
  stationLabel: {
    fontSize: '11px',
    color: '#94a3b8',
    whiteSpace: 'nowrap',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
  },
  metricsGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    flexWrap: 'wrap',
  },
  statusPill: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
    backgroundColor: 'rgba(0, 0, 0, 0.4)',
    padding: '4px 10px',
    borderRadius: '999px',
    border: '1px solid rgba(255, 255, 255, 0.08)',
  },
  statusDot: {
    width: '7px',
    height: '7px',
    borderRadius: '50%',
  },
  statusText: {
    fontSize: '10px',
    fontWeight: 600,
    letterSpacing: '0.5px',
  },
  inlineMetric: {
    display: 'flex',
    alignItems: 'baseline',
    gap: '5px',
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    padding: '4px 9px',
    borderRadius: '6px',
    border: '1px solid rgba(255, 255, 255, 0.06)',
  },
  metricValue: {
    fontSize: '12px',
    fontWeight: 'bold',
    color: '#f8fafc',
  },
  metricLabel: {
    fontSize: '9px',
    color: '#64748b',
    letterSpacing: '0.5px',
  },
  actionButton: {
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.16)',
    color: '#cbd5e1',
    borderRadius: '6px',
    padding: '4px 10px',
    fontSize: '10px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    letterSpacing: '0.5px',
  },
  actionButtonActive: {
    backgroundColor: 'rgba(56, 189, 248, 0.18)',
    borderColor: 'rgba(56, 189, 248, 0.5)',
    color: '#7dd3fc',
  },
  filterStrip: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '12px',
    padding: '5px 16px',
    borderTop: '1px solid rgba(255, 255, 255, 0.06)',
    backgroundColor: 'rgba(5, 11, 24, 0.9)',
    minHeight: '32px',
    boxSizing: 'border-box',
    flexWrap: 'wrap',
  },
  filterChipsGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
    flexWrap: 'wrap',
    minWidth: 0,
  },
  filterLabel: {
    fontSize: '10px',
    color: '#64748b',
    marginRight: '2px',
    letterSpacing: '0.5px',
  },
  filterChip: {
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    color: '#94a3b8',
    borderRadius: '999px',
    padding: '2px 9px',
    fontSize: '10px',
    fontFamily: 'monospace',
    cursor: 'pointer',
  },
  filterChipActive: {
    backgroundColor: 'rgba(56, 189, 248, 0.22)',
    borderColor: '#38bdf8',
    color: '#f8fafc',
  },
  thermalLegend: {
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    fontSize: '10px',
    color: '#cbd5e1',
    flexShrink: 0,
  },
  legendItem: {
    display: 'flex',
    alignItems: 'center',
    gap: '5px',
  },
  legendDot: {
    width: '7px',
    height: '7px',
    borderRadius: '50%',
  },
  drawerShell: {
    width: '380px',
    maxWidth: '45vw',
    flexShrink: 0,
    backgroundColor: 'rgba(10, 15, 28, 0.97)',
    borderLeft: '1px solid rgba(56, 189, 248, 0.24)',
    fontFamily: 'monospace',
    color: '#e2e8f0',
    display: 'flex',
    flexDirection: 'column',
    minHeight: 0,
    zIndex: 15,
  },
  drawerHeader: {
    display: 'flex',
    alignItems: 'flex-start',
    justifyContent: 'space-between',
    gap: '10px',
    padding: '12px 14px',
    borderBottom: '1px solid rgba(255, 255, 255, 0.08)',
  },
  drawerTitleGroup: {
    display: 'flex',
    flexDirection: 'column',
    gap: '2px',
    minWidth: 0,
  },
  drawerKicker: {
    fontSize: '9px',
    color: '#38bdf8',
    letterSpacing: '1px',
    fontWeight: 'bold',
  },
  drawerTitle: {
    fontSize: '14px',
    fontWeight: 'bold',
    color: '#f8fafc',
    margin: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  },
  drawerCoords: {
    fontSize: '10px',
    color: '#64748b',
  },
  drawerActionGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
    flexShrink: 0,
  },
  drawerButton: {
    backgroundColor: 'rgba(56, 189, 248, 0.12)',
    border: '1px solid rgba(56, 189, 248, 0.35)',
    color: '#7dd3fc',
    borderRadius: '4px',
    padding: '3px 7px',
    fontSize: '9px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    letterSpacing: '0.5px',
  },
  drawerCloseButton: {
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.16)',
    color: '#cbd5e1',
    borderRadius: '4px',
    padding: '1px 7px',
    fontSize: '13px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    lineHeight: 1.2,
  },
  drawerSummaryRow: {
    display: 'grid',
    gridTemplateColumns: 'repeat(3, minmax(0, 1fr))',
    gap: '8px',
    padding: '10px 14px',
    borderBottom: '1px solid rgba(255, 255, 255, 0.06)',
    backgroundColor: 'rgba(5, 11, 24, 0.75)',
  },
  drawerStatBox: {
    display: 'flex',
    flexDirection: 'column',
    gap: '2px',
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.06)',
    borderRadius: '5px',
    padding: '6px 8px',
  },
  drawerStatValue: {
    fontSize: '12px',
    fontWeight: 'bold',
    color: '#f8fafc',
  },
  drawerStatLabel: {
    fontSize: '9px',
    color: '#64748b',
    letterSpacing: '0.5px',
  },
  drawerBanner: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '8px',
    padding: '7px 14px',
    fontSize: '10px',
    color: '#cbd5e1',
    backgroundColor: 'rgba(56, 189, 248, 0.09)',
    borderBottom: '1px solid rgba(56, 189, 248, 0.2)',
  },
  drawerBannerButton: {
    backgroundColor: 'rgba(56, 189, 248, 0.18)',
    border: '1px solid rgba(56, 189, 248, 0.45)',
    color: '#f8fafc',
    borderRadius: '4px',
    padding: '2px 7px',
    fontSize: '9px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    flexShrink: 0,
  },
  drawerBody: {
    flex: 1,
    minHeight: 0,
    overflowY: 'auto',
    padding: '10px 14px',
    display: 'flex',
    flexDirection: 'column',
    gap: '10px',
  },
  drawerEmpty: {
    fontSize: '11px',
    color: '#64748b',
    fontStyle: 'italic',
    padding: '12px 4px',
    display: 'flex',
    flexDirection: 'column',
    alignItems: 'flex-start',
  },
  socketCard: {
    backgroundColor: 'rgba(15, 23, 42, 0.72)',
    border: '1px solid rgba(56, 189, 248, 0.22)',
    borderRadius: '6px',
    padding: '9px 10px',
    display: 'flex',
    flexDirection: 'column',
    gap: '7px',
  },
  socketCardTop: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '8px',
  },
  socketProcess: {
    fontSize: '12px',
    fontWeight: 'bold',
    color: '#38bdf8',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  },
  socketStateBadge: {
    fontSize: '9px',
    border: '1px solid',
    borderRadius: '999px',
    padding: '1px 6px',
    flexShrink: 0,
  },
  socketMetaGrid: {
    display: 'grid',
    gridTemplateColumns: '68px minmax(0, 1fr)',
    rowGap: '4px',
    columnGap: '8px',
    fontSize: '10px',
    alignItems: 'baseline',
  },
  metaKey: {
    color: '#64748b',
    fontSize: '9px',
    letterSpacing: '0.4px',
  },
  metaValue: {
    color: '#e2e8f0',
    wordBreak: 'break-word',
  },
  metaSelectable: {
    color: '#f8fafc',
    wordBreak: 'break-all',
    userSelect: 'text',
  },
  cmdlineBlock: {
    display: 'flex',
    flexDirection: 'column',
    gap: '3px',
    marginTop: '2px',
    paddingTop: '6px',
    borderTop: '1px solid rgba(255, 255, 255, 0.06)',
  },
  cmdlineCode: {
    fontSize: '10px',
    color: '#cbd5e1',
    backgroundColor: 'rgba(2, 6, 23, 0.75)',
    border: '1px solid rgba(255, 255, 255, 0.08)',
    borderRadius: '4px',
    padding: '5px 7px',
    wordBreak: 'break-all',
    whiteSpace: 'pre-wrap',
    userSelect: 'text',
  },
  dockContainer: {
    flexShrink: 0,
    backgroundColor: 'rgba(10, 15, 28, 0.96)',
    borderTop: '1px solid rgba(56, 189, 248, 0.18)',
    fontFamily: 'monospace',
    color: '#e2e8f0',
    display: 'flex',
    flexDirection: 'column',
    zIndex: 20,
  },
  dockHeader: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '12px',
    padding: '6px 16px',
    minHeight: '34px',
    boxSizing: 'border-box',
    flexWrap: 'wrap',
  },
  feedTitleRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '8px',
  },
  dockTitle: {
    fontSize: '10px',
    fontWeight: 'bold',
    color: '#94a3b8',
    letterSpacing: '1px',
  },
  countBadge: {
    fontSize: '10px',
    color: '#cbd5e1',
    backgroundColor: 'rgba(255, 255, 255, 0.08)',
    borderRadius: '999px',
    padding: '1px 7px',
  },
  feedFilterBadge: {
    fontSize: '10px',
    color: '#38bdf8',
  },
  dockControls: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
  },
  searchGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '4px',
  },
  searchInput: {
    backgroundColor: 'rgba(0, 0, 0, 0.45)',
    border: '1px solid rgba(255, 255, 255, 0.15)',
    borderRadius: '5px',
    color: '#f8fafc',
    fontFamily: 'monospace',
    fontSize: '11px',
    padding: '3px 8px',
    width: '230px',
    outline: 'none',
  },
  clearSearchButton: {
    backgroundColor: 'transparent',
    border: 'none',
    color: '#94a3b8',
    fontFamily: 'monospace',
    fontSize: '14px',
    cursor: 'pointer',
    padding: '0 4px',
  },
  collapseButton: {
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.14)',
    color: '#94a3b8',
    borderRadius: '5px',
    padding: '3px 8px',
    fontSize: '10px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    letterSpacing: '0.4px',
  },
  feedScroll: {
    height: '168px',
    overflowY: 'auto',
    padding: '4px 16px 8px 16px',
    borderTop: '1px solid rgba(255, 255, 255, 0.05)',
    display: 'flex',
    flexDirection: 'column',
    gap: '2px',
  },
  feedRowButton: {
    width: '100%',
    backgroundColor: 'transparent',
    border: 'none',
    borderBottom: '1px solid rgba(255, 255, 255, 0.03)',
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    fontSize: '11px',
    fontFamily: 'monospace',
    textAlign: 'left',
    padding: '3px 4px',
    whiteSpace: 'nowrap',
    cursor: 'pointer',
  },
  feedRowSelected: {
    backgroundColor: 'rgba(56, 189, 248, 0.12)',
    borderRadius: '4px',
  },
  feedTime: {
    color: '#64748b',
    width: '84px',
    flexShrink: 0,
  },
  feedProcess: {
    color: '#38bdf8',
    fontWeight: 600,
    width: '120px',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    flexShrink: 0,
  },
  feedTarget: {
    color: '#f8fafc',
    width: '210px',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    flexShrink: 0,
  },
  feedAsn: {
    color: '#fbbf24',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    minWidth: 0,
    flex: 1,
  },
  feedLocation: {
    marginLeft: 'auto',
    color: '#a855f7',
    width: '170px',
    textAlign: 'right',
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    flexShrink: 0,
  },
  emptyMessage: {
    fontSize: '12px',
    color: '#64748b',
    fontStyle: 'italic',
    padding: '12px 0',
  },
};
EOF

echo "Updated src/components/TelemetryOverlay.tsx"