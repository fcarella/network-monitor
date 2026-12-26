#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/TelemetryOverlay.tsx"

mkdir -p "${TARGET_DIR}"

echo "Adding JSDoc documentation to ${TARGET_FILE}..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file TelemetryOverlay.tsx
 * @brief Dual-mode heads-up display (HUD) layered over `NetworkGlobe`: renders a minimalist
 *        status pill in Display Mode and full controls, filters, and live stream in Analyze Mode.
 */
import React, { useState } from 'react';
import type { AppMode, ConnectionOpenEvent } from '../types/telemetry';

/** Props accepted by `TelemetryOverlay`. */
interface TelemetryOverlayProps {
  mode: AppMode;
  onToggleMode: () => void;
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  conduitCount: number;
  availableProcesses: string[];
  selectedProcess: string | null;
  onSelectProcess: (process: string | null) => void;
  isTrunked: boolean;
  onToggleTrunked: () => void;
  recentEvents: ConnectionOpenEvent[];
  hostLocation: { lat: number; lng: number };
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

/**
 * Interactive telemetry HUD overlay.
 * Root containers set `pointerEvents: 'none'` so mouse drags and raycast hovers pass through
 * to the underlying WebGL canvas, while individual cards opt back into `pointerEvents: 'auto'`.
 */
export const TelemetryOverlay: React.FC<TelemetryOverlayProps> = ({
  mode,
  onToggleMode,
  status,
  activeCount,
  conduitCount,
  availableProcesses,
  selectedProcess,
  onSelectProcess,
  isTrunked,
  onToggleTrunked,
  recentEvents,
  hostLocation,
}) => {
  const [searchQuery, setSearchQuery] = useState<string>('');

  const statusColor = {
    connected: '#10b981',
    connecting: '#f59e0b',
    disconnected: '#ef4444',
  }[status];

  // Minimalist Ambient HUD for Display / Living Room Mode
  if (mode === 'display') {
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
  }

  // Filter live feed by selected process and optional search query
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
    <div style={styles.hudContainer}>
      {/* Top Header & Controls Card */}
      <div style={styles.headerCard}>
        <div style={styles.headerRow}>
          <div style={styles.titleGroup}>
            <span style={styles.appTitle}>NETMON // TELEMETRY</span>
            <span style={styles.stationLabel}>
              HOST: {hostLocation.lat.toFixed(2)}°, {hostLocation.lng.toFixed(2)}°
            </span>
          </div>

          <div style={styles.badgeGroup}>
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

            <div style={styles.metricCard}>
              <span style={styles.metricValue}>{activeCount}</span>
              <span style={styles.metricLabel}>SOCKETS</span>
            </div>

            <div style={styles.metricCard}>
              <span style={styles.metricValue}>{conduitCount}</span>
              <span style={styles.metricLabel}>{isTrunked ? 'TRUNKS' : 'ARCS'}</span>
            </div>
          </div>
        </div>

        {/* Mode & Trunking Controls */}
        <div style={styles.controlsRow}>
          <button
            type="button"
            onClick={onToggleMode}
            style={styles.actionButton}
            title="Switch to Display Mode (D / Space)"
          >
            [D] DISPLAY MODE
          </button>

          <button
            type="button"
            onClick={onToggleTrunked}
            style={{
              ...styles.actionButton,
              ...(isTrunked ? styles.actionButtonActive : {}),
            }}
            title="Aggregate parallel sockets sharing destination coordinates"
          >
            {isTrunked ? 'VIEW: TRUNKED' : 'VIEW: EXPLODED'}
          </button>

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

        {/* Process Solo Filter Bar */}
        <div style={styles.filterRow}>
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
      </div>

      {/* Bottom Live Stream Feed */}
      <div style={styles.feedCard}>
        <div style={styles.feedHeader}>
          <div style={styles.feedTitleRow}>
            <span>LIVE CONNECTION STREAM</span>
            {selectedProcess && (
              <span style={styles.feedFilterBadge}>FILTER: {selectedProcess}</span>
            )}
          </div>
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
        </div>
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
      </div>
    </div>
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
  },
  displayPill: {
    pointerEvents: 'auto',
    display: 'flex',
    alignItems: 'center',
    gap: '12px',
    backgroundColor: 'rgba(15, 23, 42, 0.5)',
    backdropFilter: 'blur(10px)',
    border: '1px solid rgba(56, 189, 248, 0.2)',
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
  hudContainer: {
    position: 'absolute',
    top: 0,
    left: 0,
    width: '100%',
    height: '100%',
    pointerEvents: 'none',
    display: 'flex',
    flexDirection: 'column',
    justifyContent: 'space-between',
    padding: '24px',
    boxSizing: 'border-box',
    fontFamily: 'monospace',
    color: '#e2e8f0',
  },
  headerCard: {
    pointerEvents: 'auto',
    backgroundColor: 'rgba(15, 23, 42, 0.78)',
    backdropFilter: 'blur(12px)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    borderRadius: '10px',
    padding: '16px 20px',
    width: 'fit-content',
    maxWidth: '720px',
  },
  headerRow: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '28px',
    flexWrap: 'wrap',
  },
  titleGroup: {
    display: 'flex',
    flexDirection: 'column',
    gap: '4px',
  },
  appTitle: {
    fontSize: '18px',
    fontWeight: 'bold',
    letterSpacing: '1.5px',
    color: '#38bdf8',
  },
  stationLabel: {
    fontSize: '11px',
    color: '#94a3b8',
    letterSpacing: '0.5px',
  },
  badgeGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
  },
  statusPill: {
    display: 'flex',
    alignItems: 'center',
    gap: '8px',
    backgroundColor: 'rgba(0, 0, 0, 0.4)',
    padding: '6px 12px',
    borderRadius: '20px',
    border: '1px solid rgba(255, 255, 255, 0.05)',
  },
  statusDot: {
    width: '8px',
    height: '8px',
    borderRadius: '50%',
  },
  statusText: {
    fontSize: '11px',
    fontWeight: 600,
  },
  metricCard: {
    display: 'flex',
    flexDirection: 'column',
    alignItems: 'center',
    backgroundColor: 'rgba(0, 0, 0, 0.4)',
    padding: '4px 12px',
    borderRadius: '8px',
    border: '1px solid rgba(255, 255, 255, 0.05)',
  },
  metricValue: {
    fontSize: '15px',
    fontWeight: 'bold',
    color: '#f8fafc',
  },
  metricLabel: {
    fontSize: '9px',
    color: '#64748b',
    letterSpacing: '0.5px',
  },
  controlsRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
    marginTop: '12px',
    paddingTop: '10px',
    borderTop: '1px solid rgba(255, 255, 255, 0.08)',
    flexWrap: 'wrap',
  },
  actionButton: {
    backgroundColor: 'rgba(0, 0, 0, 0.35)',
    border: '1px solid rgba(255, 255, 255, 0.16)',
    color: '#cbd5e1',
    borderRadius: '6px',
    padding: '5px 10px',
    fontSize: '11px',
    fontFamily: 'monospace',
    cursor: 'pointer',
    letterSpacing: '0.5px',
  },
  actionButtonActive: {
    backgroundColor: 'rgba(56, 189, 248, 0.18)',
    borderColor: 'rgba(56, 189, 248, 0.5)',
    color: '#7dd3fc',
  },
  thermalLegend: {
    display: 'flex',
    gap: '12px',
    marginLeft: 'auto',
    fontSize: '11px',
    color: '#cbd5e1',
  },
  legendItem: {
    display: 'flex',
    alignItems: 'center',
    gap: '5px',
  },
  legendDot: {
    width: '8px',
    height: '8px',
    borderRadius: '50%',
  },
  filterRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
    marginTop: '10px',
    flexWrap: 'wrap',
  },
  filterLabel: {
    fontSize: '10px',
    color: '#64748b',
    marginRight: '4px',
    letterSpacing: '0.5px',
  },
  filterChip: {
    backgroundColor: 'rgba(0, 0, 0, 0.3)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    color: '#94a3b8',
    borderRadius: '999px',
    padding: '3px 10px',
    fontSize: '10px',
    fontFamily: 'monospace',
    cursor: 'pointer',
  },
  filterChipActive: {
    backgroundColor: 'rgba(56, 189, 248, 0.22)',
    borderColor: '#38bdf8',
    color: '#f8fafc',
  },
  feedCard: {
    pointerEvents: 'auto',
    backgroundColor: 'rgba(15, 23, 42, 0.78)',
    backdropFilter: 'blur(12px)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    borderRadius: '10px',
    padding: '14px 18px',
    width: '680px',
    maxWidth: 'calc(100vw - 48px)',
    maxHeight: '240px',
    display: 'flex',
    flexDirection: 'column',
  },
  feedHeader: {
    display: 'flex',
    justifyContent: 'space-between',
    alignItems: 'center',
    gap: '12px',
    fontSize: '11px',
    fontWeight: 'bold',
    color: '#94a3b8',
    letterSpacing: '1px',
    marginBottom: '8px',
    flexWrap: 'wrap',
  },
  feedTitleRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
  },
  feedFilterBadge: {
    fontSize: '10px',
    color: '#38bdf8',
    fontWeight: 'normal',
  },
  searchGroup: {
    display: 'flex',
    alignItems: 'center',
    gap: '4px',
  },
  searchInput: {
    backgroundColor: 'rgba(0, 0, 0, 0.45)',
    border: '1px solid rgba(255, 255, 255, 0.15)',
    borderRadius: '6px',
    color: '#f8fafc',
    fontFamily: 'monospace',
    fontSize: '11px',
    padding: '4px 8px',
    width: '210px',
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
  feedScroll: {
    overflowY: 'auto',
    display: 'flex',
    flexDirection: 'column',
    gap: '4px',
  },
  feedRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
    fontSize: '11px',
    padding: '3px 0',
    borderBottom: '1px solid rgba(255, 255, 255, 0.03)',
    whiteSpace: 'nowrap',
  },
  feedTime: {
    color: '#64748b',
    flexShrink: 0,
  },
  feedProcess: {
    color: '#38bdf8',
    fontWeight: 600,
    flexShrink: 0,
  },
  feedTarget: {
    color: '#f8fafc',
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

echo "Done. ${TARGET_FILE} updated (comments only; no logic or signature changes)."