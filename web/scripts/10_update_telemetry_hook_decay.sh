#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/hooks"
TARGET_FILE="${TARGET_DIR}/useNetworkTelemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with decay loop and dynamic traffic weighting..."

cat << 'EOF' > "${TARGET_FILE}"
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type { 
  ConnectionOpenEvent, 
  TelemetryMessage, 
  TrackedConnection,
  GlobeArc, 
  GlobePoint 
} from '../types/telemetry';

const FADE_DURATION_MS = 3000; // Time taken to fully fade away after disconnect
const TICK_INTERVAL_MS = 80;   // Decay and traffic smoothing tick (~12 fps)

interface UseNetworkTelemetryOptions {
  wsUrl?: string;
  hostLat?: number;
  hostLng?: number;
}

// Thermal luminance spectrum mapping traffic percentage and alpha decay
function getThermalColor(share: number, opacity: number): [string, string] {
  // Low traffic (< 5%): Cool Cyan / Sky
  if (share < 0.05) {
    return [
      `rgba(14, 165, 233, ${(0.55 * opacity).toFixed(3)})`,
      `rgba(56, 189, 248, ${(0.80 * opacity).toFixed(3)})`,
    ];
  }
  // Medium traffic (5% - 20%): Electric Amber / Gold
  if (share < 0.20) {
    return [
      `rgba(245, 158, 11, ${(0.80 * opacity).toFixed(3)})`,
      `rgba(251, 191, 36, ${(0.95 * opacity).toFixed(3)})`,
    ];
  }
  // High traffic (> 20%): Hot Neon Magenta with blazing core
  return [
    `rgba(244, 63, 94, ${(0.95 * opacity).toFixed(3)})`,
    `rgba(255, 255, 255, ${(1.00 * opacity).toFixed(3)})`,
  ];
}

// Dynamic stroke calculation: 0.8px baseline to 4.5px for bandwidth hogs
function getStrokeWidth(share: number): number {
  return Number((0.8 + Math.min(share * 8, 1) * 3.7).toFixed(2));
}

export function useNetworkTelemetry({
  wsUrl = 'ws://localhost:8080',
  hostLat = 45.4215,
  hostLng = -75.6972,
}: UseNetworkTelemetryOptions = {}) {
  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);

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

          setRecentEvents((prev) => [data, ...prev.slice(0, 49)]);
        } else if (data.type === 'connection_close') {
          // Transition to decaying state rather than deleting immediately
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
            // Active connection: simulate steady throughput growth while open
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

  // 3. Compute Traffic Percentages and 3D Arcs
  const { arcs, points, activeCount } = useMemo(() => {
    const arcList: GlobeArc[] = [];
    const pointList: GlobePoint[] = [];

    // Calculate total bytes across all live & decaying connections
    let totalBytes = 0;
    let liveCount = 0;

    connections.forEach((conn) => {
      totalBytes += conn.bytes;
      if (conn.status === 'active') liveCount++;
    });

    connections.forEach((conn) => {
      if ((conn.latitude === 0 && conn.longitude === 0) || conn.opacity <= 0.02) {
        return;
      }

      const trafficShare = totalBytes > 0 ? (conn.bytes / totalBytes) : 0;
      const stroke = getStrokeWidth(trafficShare);
      const color = getThermalColor(trafficShare, conn.opacity);
      const isDecaying = conn.status === 'decaying';

      arcList.push({
        key: conn.key,
        startLat: hostLat,
        startLng: hostLng,
        endLat: conn.latitude,
        endLng: conn.longitude,
        color,
        stroke,
        process: conn.process,
        destIp: conn.destIp,
        destPort: conn.destPort,
        city: conn.city,
        country: conn.country,
        trafficShare,
        isDecaying,
      });

      pointList.push({
        lat: conn.latitude,
        lng: conn.longitude,
        size: Math.min(0.8, 0.3 + stroke * 0.1),
        color: color[1],
        opacity: conn.opacity,
        label: `<b>[${conn.process}]</b> ${conn.city || 'Unknown'}, ${conn.country}<br/>
                IP: ${conn.destIp}:${conn.destPort}<br/>
                Share: ${(trafficShare * 100).toFixed(1)}% ${isDecaying ? '<i>(Terminating...)</i>' : ''}`,
      });
    });

    return { arcs: arcList, points: pointList, activeCount: liveCount };
  }, [connections, hostLat, hostLng]);

  return {
    status,
    activeCount,
    recentEvents,
    arcs,
    points,
    hostLocation: { lat: hostLat, lng: hostLng },
  };
}
EOF

echo "Done. ${TARGET_FILE} updated successfully."