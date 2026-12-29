/**
 * @file App.tsx
 * @brief Root application shell arranging the NETMON Cyber-NOC Console Shell (Analyze Mode)
 *        and full-bleed viewport (Display Mode) while keeping `NetworkGlobe` mounted at a
 *        stable fiber slot to prevent WebGL teardown.
 */
import { useEffect, useState } from 'react';
import { makeCoordKey, useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import {
  DisplayPill,
  TelemetryHeader,
  TelemetryInspectDrawer,
  TelemetryStreamDock,
  type DrawerTab,
} from './components/TelemetryOverlay';

const WS_URL = 'ws://localhost:8080';

/**
 * Top-level component wiring `useNetworkTelemetry` to `NetworkGlobe` and mode-specific chrome.
 * Keeping the globe pane permanently inside child 0 of Slot 1 prevents WebGL teardown on
 * mode toggles or inspection/summary drawer open/close.
 */
export function App() {
  const {
    mode,
    toggleMode,
    selectedProcess,
    setSelectedProcess,
    mutedProcesses,
    toggleMuteProcess,
    clearMutedProcesses,
    availableProcesses,
    isTrunked,
    setIsTrunked,
    status,
    reconnectNow,
    daemonStatus,
    daemonFeedback,
    refreshDaemonStatus,
    setDaemonScanInterval,
    triggerOriginProbe,
    setServerFilter,
    clearServerFilter,
    activeCount,
    conduitCount,
    totalBytesPerSec,
    recentEvents,
    historyEvents,
    isStreamPaused,
    pausedBufferedCount,
    toggleStreamPaused,
    connections,
    topTalkers,
    arcs,
    points,
    hostLocation,
    setHostOverride,
    selectedInspection,
    inspectedConnections,
    cameraFocusTarget,
    inspectTarget,
    showAllAtInspectedCity,
    clearInspection,
    focusCoordinates,
    resetCameraToHost,
  } = useNetworkTelemetry({
    wsUrl: WS_URL,
  });

  const [isSummaryOpen, setIsSummaryOpen] = useState<boolean>(false);
  const [drawerTab, setDrawerTab] = useState<DrawerTab>('inspector');

  const isDrawerOpen = selectedInspection !== null || isSummaryOpen;

  // Close the Summary drawer via Esc just like the Inspector drawer.
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (e.key === 'Escape') {
        setIsSummaryOpen(false);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, []);

  const handleInspectTarget = (selection: NonNullable<typeof selectedInspection>) => {
    setDrawerTab('inspector');
    setIsSummaryOpen(false);
    inspectTarget(selection, true);
  };

  const handleToggleSummary = () => {
    if (isDrawerOpen && drawerTab === 'summary') {
      setIsSummaryOpen(false);
      clearInspection();
    } else {
      setDrawerTab('summary');
      setIsSummaryOpen(true);
    }
  };

  const handleCloseDrawer = () => {
    setIsSummaryOpen(false);
    clearInspection();
  };

  const cornerBadgeText =
    status === 'disconnected'
      ? 'TELEMETRY LINK OFFLINE'
      : daemonStatus?.ebpfActive
        ? 'WEBGL · eBPF + NETLINK'
        : 'WEBGL · NETLINK';

  return (
    <main className="nm-shell">
      {/* Slot 0: Analyze Mode top toolbar, solo/mute process strip & reconnect banner */}
      {mode === 'analyze' && (
        <TelemetryHeader
          onToggleMode={toggleMode}
          status={status}
          wsUrl={WS_URL}
          onReconnectNow={reconnectNow}
          daemonStatus={daemonStatus}
          daemonFeedback={daemonFeedback}
          onRefreshDaemonStatus={refreshDaemonStatus}
          onSetScanInterval={setDaemonScanInterval}
          onTriggerOriginProbe={triggerOriginProbe}
          onSetServerFilter={setServerFilter}
          onClearServerFilter={() => clearServerFilter(true)}
          activeCount={activeCount}
          conduitCount={conduitCount}
          totalBytesPerSec={totalBytesPerSec}
          availableProcesses={availableProcesses}
          selectedProcess={selectedProcess}
          onSelectProcess={setSelectedProcess}
          mutedProcesses={mutedProcesses}
          onToggleMuteProcess={toggleMuteProcess}
          onClearMutedProcesses={clearMutedProcesses}
          isTrunked={isTrunked}
          onToggleTrunked={() => setIsTrunked((prev) => !prev)}
          isSummaryOpen={isDrawerOpen && drawerTab === 'summary'}
          onToggleSummary={handleToggleSummary}
          hostLocation={hostLocation}
          onSetHostOverride={setHostOverride}
        />
      )}

      {/* Slot 1: Middle flex row holding stable globe viewport + optional right-side drawer */}
      <div className="nm-middle-row">
        <div className="nm-globe-pane">
          <NetworkGlobe
            mode={mode}
            arcs={arcs}
            points={points}
            hostLocation={hostLocation}
            cameraFocusTarget={cameraFocusTarget}
            onInspectTarget={handleInspectTarget}
            onFocusHost={resetCameraToHost}
          />

          {mode === 'analyze' && (
            <div
              className={`nm-globe-corner-badge${status === 'disconnected' ? ' nm-globe-corner-badge--offline' : ''}`}
            >
              {cornerBadgeText}
            </div>
          )}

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

        {mode === 'analyze' && isDrawerOpen && (
          <TelemetryInspectDrawer
            selection={selectedInspection}
            connections={inspectedConnections}
            allConnections={connections}
            hostLocation={hostLocation}
            recentEvents={recentEvents}
            historyEvents={historyEvents}
            status={status}
            topTalkers={topTalkers}
            activeTab={drawerTab}
            onTabChange={setDrawerTab}
            onInspectConnection={(conn) =>
              handleInspectTarget({
                coordKey: makeCoordKey(conn.latitude, conn.longitude),
                socketKey: conn.key,
                lat: conn.latitude,
                lng: conn.longitude,
                city: conn.city,
                country: conn.country,
              })
            }
            onSoloProcess={(proc) => setSelectedProcess(proc)}
            onShowAllAtCity={showAllAtInspectedCity}
            onFocusCamera={() => {
              if (selectedInspection) {
                focusCoordinates(selectedInspection.lat, selectedInspection.lng, 1.25);
              }
            }}
            onResetView={resetCameraToHost}
            onClose={handleCloseDrawer}
          />
        )}
      </div>

      {/* Slot 2: Analyze Mode collapsible bottom stream dock (expanded by default) */}
      {mode === 'analyze' && (
        <TelemetryStreamDock
          status={status}
          wsUrl={WS_URL}
          onReconnectNow={reconnectNow}
          selectedProcess={selectedProcess}
          onClearProcessFilter={() => setSelectedProcess(null)}
          recentEvents={recentEvents}
          isPaused={isStreamPaused}
          pausedBufferedCount={pausedBufferedCount}
          onTogglePause={toggleStreamPaused}
          selectedSocketKey={selectedInspection?.socketKey}
          onSelectEvent={(evt) =>
            handleInspectTarget({
              coordKey: makeCoordKey(evt.latitude, evt.longitude),
              socketKey: evt.key,
              lat: evt.latitude,
              lng: evt.longitude,
              city: evt.city,
              country: evt.country,
            })
          }
        />
      )}
    </main>
  );
}

export default App;
