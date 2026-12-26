#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_SRC="${SCRIPT_DIR}/../src"

echo "Updating App.tsx and resetting CSS..."

# 1. Update App.tsx
cat << 'EOF' > "${WEB_SRC}/App.tsx"
import React from 'react';
import { useNetworkTelemetry } from './hooks/useNetworkTelemetry';
import { NetworkGlobe } from './components/NetworkGlobe';
import { TelemetryOverlay } from './components/TelemetryOverlay';

export function App() {
  const { status, activeCount, recentEvents, arcs, points, hostLocation } =
    useNetworkTelemetry({
      wsUrl: 'ws://localhost:8080',
    });

  return (
    <main style={{ position: 'relative', width: '100vw', height: '100vh', overflow: 'hidden' }}>
      <NetworkGlobe
        arcs={arcs}
        points={points}
        hostLocation={hostLocation}
      />
      <TelemetryOverlay
        status={status}
        activeCount={activeCount}
        recentEvents={recentEvents}
        hostLocation={hostLocation}
      />
    </main>
  );
}

export default App;
EOF

# 2. Reset index.css to full-bleed dark viewport
cat << 'EOF' > "${WEB_SRC}/index.css"
* {
  margin: 0;
  padding: 0;
  box-sizing: border-box;
}

html, body, #root {
  width: 100%;
  height: 100%;
  overflow: hidden;
  background-color: #000000;
  color: #ffffff;
  user-select: none;
}
EOF

# 3. Clear App.css
cat << 'EOF' > "${WEB_SRC}/App.css"
/* Cleared: Styles managed by index.css and HUD overlay */
EOF

echo "Done. App.tsx and CSS updated successfully."