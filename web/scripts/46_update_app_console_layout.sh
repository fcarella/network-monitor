#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/App.tsx"

echo "Updating ${TARGET_FILE} to Option A flex-column Console Shell..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
/**
 * @file App.tsx
 * @brief Root application shell arranging the Console Shell (Analyze Mode) and full-bleed
 *        viewport (Display Mode) while keeping `NetworkGlobe` mounted at a stable fiber slot.
 */
import { useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import {
  DisplayPill,
  TelemetryHeader,
  TelemetryStreamDock,
} from './components/TelemetryOverlay';

/**
 * Top-level component wiring `useNetworkTelemetry` to `NetworkGlobe` and mode-specific chrome.
 * Keeping the globe pane permanently at child index 1 prevents WebGL teardown on mode toggles.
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
    <main
      style={{
        display: 'flex',
        flexDirection: 'column',
        width: '100vw',
        height: '100vh',
        overflow: 'hidden',
        backgroundColor: '#030712',
      }}
    >
      {/* Slot 0: Analyze Mode top toolbar & process filter strip */}
      {mode === 'analyze' && (
        <TelemetryHeader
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
          hostLocation={hostLocation}
        />
      )}

      {/* Slot 1: Stable globe pane (unoccluded flex-1 box in Analyze Mode, full viewport in Display Mode) */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          position: 'relative',
          overflow: 'hidden',
        }}
      >
        <NetworkGlobe
          mode={mode}
          arcs={arcs}
          points={points}
          hostLocation={hostLocation}
        />
        {mode === 'display' && (
          <DisplayPill
            onToggleMode={toggleMode}
            status={status}
            activeCount={activeCount}
            conduitCount={conduitCount}
            totalBytesPerSec={totalBytesPerSec}
          />
        )}
      </div>

      {/* Slot 2: Analyze Mode collapsible bottom stream dock (expanded by default) */}
      {mode === 'analyze' && (
        <TelemetryStreamDock
          selectedProcess={selectedProcess}
          recentEvents={recentEvents}
        />
      )}
    </main>
  );
}

export default App;
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."