#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/hooks/useNetworkTelemetry.ts"

echo "Updating ${TARGET_FILE} to handle host_info messages and dynamic host coordinates..."

TARGET_PATH="${TARGET_FILE}" python3 - << 'PYEOF'
import os
import sys
from pathlib import Path

path = Path(os.environ["TARGET_PATH"])
text = path.read_text(encoding="utf-8")

old_options = """interface UseNetworkTelemetryOptions {
  wsUrl?: string;
  hostLat?: number;
  hostLng?: number;
}"""

new_options = """interface UseNetworkTelemetryOptions {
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
}"""

old_state = """  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);"""

new_state = """  const [status, setStatus] = useState<'connecting' | 'connected' | 'disconnected'>('connecting');
  const [hostLocation, setHostLocation] = useState<HostLocationInfo>({
    lat: hostLat,
    lng: hostLng,
    isValid: false,
  });
  const [connections, setConnections] = useState<Map<string, TrackedConnection>>(new Map());
  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);"""

old_msg_handler = """        if (data.type === 'connection_open') {"""

new_msg_handler = """        if (data.type === 'host_info') {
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
        } else if (data.type === 'connection_open') {"""

old_return = """    return {
      arcs: arcList,
      points: pointList,
      liveSocketCount: liveSockets,
      totalBytesPerSec: totalHostRate,
    };
  }, [connections, selectedProcess, isTrunked, hostLat, hostLng]);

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
    hostLocation: { lat: hostLat, lng: hostLng },
  };"""

new_return = """    return {
      arcs: arcList,
      points: pointList,
      liveSocketCount: liveSockets,
      totalBytesPerSec: totalHostRate,
    };
  }, [connections, selectedProcess, isTrunked, hostLocation.lat, hostLocation.lng]);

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
  };"""

for old, new in [(old_options, new_options), (old_state, new_state), (old_msg_handler, new_msg_handler), (old_return, new_return)]:
    if old not in text:
        print(f"Error: expected block not found:\n{old}", file=sys.stderr)
        sys.exit(1)
    text = text.replace(old, new, 1)

path.write_text(text, encoding="utf-8")
print("Successfully updated useNetworkTelemetry.ts with dynamic host location state.")
PYEOF

echo "Done."