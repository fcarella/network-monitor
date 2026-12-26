#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/components"
TARGET_FILE="${TARGET_DIR}/TelemetryOverlay.tsx"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
import React from 'react';
import type { ConnectionOpenEvent } from '../types/telemetry';

interface TelemetryOverlayProps {
  status: 'connecting' | 'connected' | 'disconnected';
  activeCount: number;
  recentEvents: ConnectionOpenEvent[];
  hostLocation: { lat: number; lng: number };
}

export const TelemetryOverlay: React.FC<TelemetryOverlayProps> = ({
  status,
  activeCount,
  recentEvents,
  hostLocation,
}) => {
  const statusColor = {
    connected: '#10b981',    // Emerald
    connecting: '#f59e0b',   // Amber
    disconnected: '#ef4444', // Red
  }[status];

  return (
    <div style={styles.hudContainer}>
      {/* Top Header Card */}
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
              <span style={styles.metricLabel}>ACTIVE FLOWS</span>
            </div>
          </div>
        </div>

        {/* Legend */}
        <div style={styles.legendRow}>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#00dcff' }} /> Chrome
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#ff8c00' }} /> Firefox
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#00b4ff' }} /> VS Code
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#ffd700' }} /> cURL
          </span>
          <span style={styles.legendItem}>
            <span style={{ ...styles.legendDot, backgroundColor: '#32ff96' }} /> Other
          </span>
        </div>
      </div>

      {/* Bottom Activity Feed */}
      <div style={styles.feedCard}>
        <div style={styles.feedHeader}>LIVE CONNECTION STREAM</div>
        <div style={styles.feedScroll}>
          {recentEvents.length === 0 ? (
            <div style={styles.emptyMessage}>Waiting for outbound host traffic...</div>
          ) : (
            recentEvents.map((evt) => (
              <div key={evt.key + evt.timestamp} style={styles.feedRow}>
                <span style={styles.feedTime}>
                  {new Date(evt.timestamp).toLocaleTimeString()}
                </span>
                <span style={styles.feedProcess}>[{evt.process || 'unknown'}]</span>
                <span style={styles.feedTarget}>
                  {evt.destIp}:{evt.destPort}
                </span>
                <span style={styles.feedLocation}>
                  {evt.city ? `${evt.city}, ` : ''}{evt.country || '??'}
                </span>
              </div>
            ))
          )}
        </div>
      </div>
    </div>
  );
};

const styles: Record<string, React.CSSProperties> = {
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
    backgroundColor: 'rgba(15, 23, 42, 0.75)',
    backdropFilter: 'blur(12px)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    borderRadius: '10px',
    padding: '16px 20px',
    width: 'fit-content',
    maxWidth: '650px',
  },
  headerRow: {
    display: 'flex',
    alignItems: 'center',
    gap: '32px',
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
    gap: '12px',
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
    padding: '4px 14px',
    borderRadius: '8px',
    border: '1px solid rgba(255, 255, 255, 0.05)',
  },
  metricValue: {
    fontSize: '16px',
    fontWeight: 'bold',
    color: '#f8fafc',
  },
  metricLabel: {
    fontSize: '9px',
    color: '#64748b',
    letterSpacing: '0.5px',
  },
  legendRow: {
    display: 'flex',
    gap: '16px',
    marginTop: '12px',
    paddingTop: '10px',
    borderTop: '1px solid rgba(255, 255, 255, 0.08)',
    fontSize: '11px',
    color: '#cbd5e1',
  },
  legendItem: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
  },
  legendDot: {
    width: '8px',
    height: '8px',
    borderRadius: '50%',
  },
  feedCard: {
    pointerEvents: 'auto',
    backgroundColor: 'rgba(15, 23, 42, 0.75)',
    backdropFilter: 'blur(12px)',
    border: '1px solid rgba(255, 255, 255, 0.1)',
    borderRadius: '10px',
    padding: '14px 18px',
    width: '480px',
    maxHeight: '220px',
    display: 'flex',
    flexDirection: 'column',
  },
  feedHeader: {
    fontSize: '11px',
    fontWeight: 'bold',
    color: '#94a3b8',
    letterSpacing: '1px',
    marginBottom: '8px',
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
  },
  feedTime: {
    color: '#64748b',
  },
  feedProcess: {
    color: '#38bdf8',
    fontWeight: 600,
  },
  feedTarget: {
    color: '#f8fafc',
  },
  feedLocation: {
    marginLeft: 'auto',
    color: '#a855f7',
  },
  emptyMessage: {
    fontSize: '12px',
    color: '#64748b',
    fontStyle: 'italic',
    padding: '12px 0',
  },
};
EOF

echo "Done. ${TARGET_FILE} created successfully."