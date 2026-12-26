#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/TelemetryOverlay.tsx"

mkdir -p "${TARGET_DIR}"

echo "Refactoring ${TARGET_FILE} into Option A Console Shell components..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file TelemetryOverlay.tsx
 * @brief Console Shell HUD components for Analyze Mode (`TelemetryHeader`, `TelemetryStreamDock`)
 *        and the minimalist floating `DisplayPill` used in Display Mode.
 */
import React, { useEffect, useState } from 'react';
import type { ConnectionOpenEvent } from '../types/telemetry';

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

/** Props accepted by `TelemetryStreamDock`. */
export interface TelemetryStreamDockProps {
  selectedProcess: string | null;
  recentEvents: ConnectionOpenEvent[];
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

/** Formats optional GeoLite2-ASN fields into a compact `AS<num> <org>` tag for stream rows. */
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

/** Formats instantaneous byte throughput into `B/s`, `KB/s`, `MB/s`, or `GB/s`. */
function formatByteRate(bytesPerSec: number): string {
  if (bytesPerSec < 1024) return `${Math.round(bytesPerSec)} B/s`;
  if (bytesPerSec < 1024 * 1024) return `${(bytesPerSec / 1024).toFixed(1)} KB/s`;
  if (bytesPerSec < 1024 * 1024 * 1024) return `${(bytesPerSec / (1024 * 1024)).toFixed(2)} MB/s`;
  return `${(bytesPerSec / (1024 * 1024 * 1024)).toFixed(2)} GB/s`;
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
 * Full-width collapsible bottom stream dock for Analyze Mode (expanded by default).
 * Toggle via button click or the `L` hotkey (ignored while typing in an input field).
 */
export const TelemetryStreamDock: React.FC<TelemetryStreamDockProps> = ({
  selectedProcess,
  recentEvents,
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
              return (
                <div key={evt.key + evt.timestamp} style={styles.feedRow}>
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
                </div>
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
  feedRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    fontSize: '11px',
    padding: '3px 4px',
    borderBottom: '1px solid rgba(255, 255, 255, 0.03)',
    whiteSpace: 'nowrap',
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
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."