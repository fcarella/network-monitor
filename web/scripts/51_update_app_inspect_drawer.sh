#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${WEB_DIR}/src/App.tsx"
/**
 * @file App.tsx
 * @brief Root application shell arranging the Console Shell (Analyze Mode) and full-bleed
 *        viewport (Display Mode) while keeping `NetworkGlobe` mounted at a stable fiber slot.
 */
import { makeCoordKey, useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import {
  DisplayPill,
  TelemetryHeader,
  TelemetryInspectDrawer,
  TelemetryStreamDock,
} from './components/TelemetryOverlay';

/**
 * Top-level component wiring `useNetworkTelemetry` to `NetworkGlobe` and mode-specific chrome.
 * Keeping the globe pane permanently inside child 0 of Slot 1 prevents WebGL teardown on
 * mode toggles or inspection drawer open/close.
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
    selectedInspection,
    inspectedConnections,
    cameraFocusTarget,
    inspectTarget,
    showAllAtInspectedCity,
    clearInspection,
    focusCoordinates,
    resetCameraToHost,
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

      {/* Slot 1: Middle flex row holding stable globe viewport + optional right-side inspect drawer */}
      <div
        style={{
          flex: 1,
          minHeight: 0,
          display: 'flex',
          flexDirection: 'row',
          overflow: 'hidden',
        }}
      >
        <div
          style={{
            flex: 1,
            minWidth: 0,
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
            cameraFocusTarget={cameraFocusTarget}
            onInspectTarget={(selection) => inspectTarget(selection, true)}
            onFocusHost={resetCameraToHost}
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

        {mode === 'analyze' && selectedInspection && (
          <TelemetryInspectDrawer
            selection={selectedInspection}
            connections={inspectedConnections}
            onShowAllAtCity={showAllAtInspectedCity}
            onFocusCamera={() =>
              focusCoordinates(selectedInspection.lat, selectedInspection.lng, 1.25)
            }
            onResetView={resetCameraToHost}
            onClose={clearInspection}
          />
        )}
      </div>

      {/* Slot 2: Analyze Mode collapsible bottom stream dock (expanded by default) */}
      {mode === 'analyze' && (
        <TelemetryStreamDock
          selectedProcess={selectedProcess}
          recentEvents={recentEvents}
          selectedSocketKey={selectedInspection?.socketKey}
          onSelectEvent={(evt) =>
            inspectTarget(
              {
                coordKey: makeCoordKey(evt.latitude, evt.longitude),
                socketKey: evt.key,
                lat: evt.latitude,
                lng: evt.longitude,
                city: evt.city,
                country: evt.country,
              },
              true
            )
          }
        />
      )}
    </main>
  );
}

export default App;
EOF

echo "Updated src/App.tsx"