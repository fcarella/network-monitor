#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/App.tsx"

echo "Updating ${TARGET_FILE} to pass totalBytesPerSec into TelemetryOverlay..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file App.tsx
 * @brief Root application shell wiring `useNetworkTelemetry` to the 3D `NetworkGlobe`
 *        viewport and the dual-mode `TelemetryOverlay` HUD.
 */
import { useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import { TelemetryOverlay } from './components/TelemetryOverlay';

/**
 * Top-level component hosting the full-viewport WebGL canvas and stacked HUD overlay
 * over a single `ws://localhost:8080` telemetry subscription.
 */
export function App() {
  const {
    mode,
    toggleMode,
    selectedProcess,
    setSelectedProcess,
    availableProcesses,
    isTrunked,
    setIsTrunked,
    status,
    activeCount,
    conduitCount,
    totalBytesPerSec,
    recentEvents,
    arcs,
    points,
    hostLocation,
  } = useNetworkTelemetry({
    wsUrl: 'ws://localhost:8080',
  });

  return (
    <main style={{ position: 'relative', width: '100vw', height: '100vh', overflow: 'hidden' }}>
      <NetworkGlobe
        mode={mode}
        arcs={arcs}
        points={points}
        hostLocation={hostLocation}
      />
      <TelemetryOverlay
        mode={mode}
        onToggleMode={toggleMode}
        status={status}
        activeCount={activeCount}
        conduitCount={conduitCount}
        totalBytesPerSec={totalBytesPerSec}
        availableProcesses={availableProcesses}
        selectedProcess={selectedProcess}
        onSelectProcess={setSelectedProcess}
        isTrunked={isTrunked}
        onToggleTrunked={() => setIsTrunked((prev) => !prev)}
        recentEvents={recentEvents}
        hostLocation={hostLocation}
      />
    </main>
  );
}

export default App;
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."