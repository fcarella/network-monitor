#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/App.tsx"

echo "Updating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
import { useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import { TelemetryOverlay } from './components/TelemetryOverlay';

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
EOF

echo "Done. ${TARGET_FILE} updated successfully."