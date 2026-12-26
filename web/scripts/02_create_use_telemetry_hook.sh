#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src/hooks"
TARGET_FILE="${TARGET_DIR}/useNetworkTelemetry.ts"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
import { useState, useEffect, useRef, useMemo, useCallback } from 'react';
import type { 
  ConnectionOpenEvent, 
  TelemetryMessage, 
  GlobeArc, 
  GlobePoint 
} from '../types/telemetry';

// Color map assigning distinct visual signatures by process name
const PROCESS_COLORS: Record<string, [string, string]> = {
  chrome:  ['rgba(0, 220, 255, 0.8)', 'rgba(0, 100, 255, 0.9)'],
  firefox: ['rgba(255, 140, 0, 0.8)', 'rgba(255, 40, 0, 0.9)'],
  code:    ['rgba(0, 180, 255, 0.8)', 'rgba(100, 0, 255, 0.9)'],
  curl:    ['rgba(255, 215, 0, 0.9)', 'rgba(255, 80, 0, 0.9)'],
  default: ['rgba(50, 255, 150, 0.8)', 'rgba(0, 200, 100, 0.9)'],
};

interface UseNetworkTelemetryOptions {
  wsUrl?: string;
  // Default host coordinates (e.g., approximate local station coordinates)
  hostLat?: number;
  hostLng?: number;
}

export function useNetworkTelemetry({
  wsUrl = 'ws://localhost:8080',
  hostLat = 45.4215,
  hostLng = -75.6972,
}: UseNetworkTelemetryOptions = {}) {
  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [activeConnections, setActiveConnections] = useState<Map<string, ConnectionOpenEvent>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);

  const wsRef = useRef<WebSocket | null>(null);
  const reconnectTimeoutRef = useRef<number | null>(null);

  const connect = useCallback(() => {
    setStatus('connecting');
    const ws = new WebSocket(wsUrl);
    wsRef.current = ws;

    ws.onopen = () => {
      setStatus('connected');
    };

    ws.onclose = () => {
      setStatus('disconnected');
      // Auto-reconnect after 2 seconds
      reconnectTimeoutRef.current = window.setTimeout(() => {
        connect();
      }, 2000);
    };

    ws.onerror = () => {
      ws.close();
    };

    ws.onmessage = (event: MessageEvent<string>) => {
      try {
        const data = JSON.parse(event.data) as TelemetryMessage;

        if (data.type === 'connection_open') {
          setActiveConnections((prev) => {
            const next = new Map(prev);
            next.set(data.key, data);
            return next;
          });

          setRecentEvents((prev) => [data, ...prev.slice(0, 49)]);
        } else if (data.type === 'connection_close') {
          setActiveConnections((prev) => {
            if (!prev.has(data.key)) return prev;
            const next = new Map(prev);
            next.delete(data.key);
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
      if (reconnectTimeoutRef.current) {
        clearTimeout(reconnectTimeoutRef.current);
      }
      if (wsRef.current) {
        wsRef.current.onclose = null; // Prevent reconnect loop on component unmount
        wsRef.current.close();
      }
    };
  }, [connect]);

  // Compute 3D Arcs for active connections with valid coordinates
  const arcs = useMemo<GlobeArc[]>(() => {
    const list: GlobeArc[] = [];

    activeConnections.forEach((conn) => {
      if (conn.latitude === 0 && conn.longitude === 0) {
        return;
      }

      const procLower = conn.process.toLowerCase();
      const color = PROCESS_COLORS[procLower] || PROCESS_COLORS.default;

      list.push({
        key: conn.key,
        startLat: hostLat,
        startLng: hostLng,
        endLat: conn.latitude,
        endLng: conn.longitude,
        color,
        process: conn.process,
        destIp: conn.destIp,
        destPort: conn.destPort,
        city: conn.city,
        country: conn.country,
      });
    });

    return list;
  }, [activeConnections, hostLat, hostLng]);

  // Destination point pulses for each unique remote coordinate
  const points = useMemo<GlobePoint[]>(() => {
    return arcs.map((arc) => ({
      lat: arc.endLat,
      lng: arc.endLng,
      size: 0.25,
      color: arc.color[1],
      label: `${arc.process} -> ${arc.city || 'Unknown'}, ${arc.country} (${arc.destIp}:${arc.destPort})`,
    }));
  }, [arcs]);

  return {
    status,
    activeCount: activeConnections.size,
    recentEvents,
    arcs,
    points,
    hostLocation: { lat: hostLat, lng: hostLng },
  };
}
EOF

echo "Done. ${TARGET_FILE} created successfully."