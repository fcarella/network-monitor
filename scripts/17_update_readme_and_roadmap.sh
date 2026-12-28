#!/usr/bin/env bash
set -euo pipefail

if [[ ! -f "README.md" || ! -f "ROADMAP.md" ]]; then
  echo "Error: Run from the repository root containing README.md and ROADMAP.md." >&2
  exit 1
fi

BT3=$(printf '\140\140\140')

# === Write README.md ===
printf '%s\n' \
  '# Network Monitor' \
  '' \
  '**Network Monitor** is a dual-mode real-time network telemetry visualizer for **Fedora 44+ Linux**. It pairs a headless C++20 / Qt6 daemon (`netmon-daemon-fc`)—capturing live dual-stack TCP sockets, kernel `tcp_info` throughput, process command lines, and MaxMind GeoIP/ASN metadata—with a React + TypeScript + WebGL (`globe.gl` / Three.js) Cyber-NOC frontend and optional local AI triage via **Ollama**.' \
  '' \
  '![Network Monitor 3D Globe](./netmon-daemon.png)' \
  '' \
  '---' \
  '' \
  '## Quick Start: Install & Run' \
  '' \
  '### 1. Install Fedora Dependencies' \
  '' \
  "${BT3}bash" \
  'sudo dnf install -y \' \
  '  qt6-qtbase-devel \' \
  '  qt6-qtwebsockets-devel \' \
  '  libmaxminddb-devel \' \
  '  geolite2-city \' \
  '  geolite2-asn \' \
  '  cmake \' \
  '  ninja-build \' \
  '  gcc-c++ \' \
  '  nodejs \' \
  '  npm' \
  "${BT3}" \
  '' \
  '### 2. Build, Install & Start the Daemon (`netmon-daemon-fc`)' \
  '' \
  "${BT3}bash" \
  'cd daemon/netmon-daemon' \
  'cmake -B build -G Ninja' \
  'cmake --build build' \
  "${BT3}" \
  '' \
  '**Option A — Run as a hardened `systemd` service (recommended):**' \
  '' \
  "${BT3}bash" \
  'sudo cmake --install build --prefix /usr/local' \
  'sudo restorecon -v /usr/local/bin/netmon-daemon-fc' \
  'sudo install -m 0644 systemd/netmon-daemon-fc.service /etc/systemd/system/netmon-daemon-fc.service' \
  'sudo systemctl daemon-reload' \
  'sudo systemctl enable --now netmon-daemon-fc.service' \
  "${BT3}" \
  '' \
  'Check service status and logs:' \
  '' \
  "${BT3}bash" \
  'systemctl status netmon-daemon-fc.service --no-pager' \
  'journalctl -u netmon-daemon-fc.service -n 20 --no-pager' \
  "${BT3}" \
  '' \
  '**Option B — Run directly in a terminal (for local testing):**' \
  '' \
  "${BT3}bash" \
  './build/netmon-daemon-fc' \
  "${BT3}" \
  '' \
  '*(Note: running unprivileged without `systemd` capabilities only attributes processes owned by your user; other users'\'' PIDs appear as `unknown`.)*' \
  > "README.md"

printf '%s\n' \
  '' \
  '### 3. Start the Web UI' \
  '' \
  "${BT3}bash" \
  'cd web' \
  'npm install' \
  'npm run dev' \
  "${BT3}" \
  '' \
  'Open **`http://localhost:5173`** in your browser:' \
  '- **Analyze Mode (default):** `http://localhost:5173`' \
  '- **Display / Kiosk Mode:** `http://localhost:5173/?mode=display`' \
  '' \
  '### 4. Optional: Local AI Telemetry Triage (Ollama)' \
  '' \
  'For privacy-preserving on-device triage (`AI ANALYST` in `SUMMARY` and `EXPLAIN` on individual socket cards), install Fedora'\''s native Ollama package and pull a compact CPU-friendly model (e.g., `qwen3:1.7b`, ~1.4 GB):' \
  '' \
  "${BT3}bash" \
  'sudo dnf install -y ollama' \
  'sudo systemctl enable --now ollama' \
  'ollama pull qwen3:1.7b' \
  "${BT3}" \
  '' \
  'Allow browser requests from the local Vite UI to `127.0.0.1:11434`:' \
  '' \
  "${BT3}bash" \
  'sudo systemctl edit ollama' \
  "${BT3}" \
  '' \
  'Add these lines, save, and run `sudo systemctl restart ollama`:' \
  '' \
  "${BT3}ini" \
  '[Service]' \
  'Environment="OLLAMA_ORIGINS=http://localhost:5173,http://127.0.0.1:5173,http://localhost:4173"' \
  "${BT3}" \
  '' \
  '*(Inference runs strictly on-demand with `think: false`, `num_ctx: 2048`, and `keep_alive: "2m"`. If Ollama is not running, **`COPY PROMPT`** lets you copy a compact JSON snapshot + prompt to any external AI.)*' \
  '' \
  '---' \
  '' \
  '## Screenshots & Demo' \
  '' \
  '### Demo' \
  '![Network Monitor Demo](./demo.gif)' \
  '' \
  '### Display Mode (Ambient Kiosk)' \
  'Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, ambient top-right local clock + `[F]` fullscreen toggle, and the minimalist frosted status pill.' \
  '' \
  '![Display Mode](./display-mode.png)' \
  '' \
  '### Exploded Tilted 3D Arc Bundles' \
  'Parallel sockets sharing a destination fan out with deterministic lane sorting, stepped altitudes, height-proportional outward tilt (tallest arc strictly vertical), and surface-clearance guarantees across long transoceanic routes.' \
  '' \
  '![Exploded Tilted 3D Arcs](./exploded.png)' \
  '' \
  '### Socket Inspector Drawer & Click-to-Focus' \
  'Click any arc, city dot/label, stream row, or heuristic anomaly pill to zoom the camera and inspect live sockets (`PID`, `rawProcess`, full `CMDLINE`, ASN/org, sent/received bytes, live rate, duration, port risk tags, and per-socket `EXPLAIN`).' \
  '' \
  '![Socket Inspector Drawer](./socket-inspector.png)' \
  '' \
  '### Process Filtering & Thermal Traffic Grading' \
  'Solo-filter or mute/hide processes (`👁`) while keeping global traffic-share denominators intact (`<5%` cyan, `5–20%` amber, `>20%` rose/white).' \
  '' \
  '![Process Filter & Thermal Grading](./process-filter.png)' \
  >> "README.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## UI Modes, Controls & Hotkeys' \
  '' \
  '| Key / Control | Action |' \
  '|---|---|' \
  '| **`A`** | Switch to **Analyze Mode** |' \
  '| **`D`** | Switch to **Display Mode** |' \
  '| **`Space`** | Toggle between **Analyze** and **Display** modes |' \
  '| **`F`** | Toggle **Fullscreen** in Display Mode |' \
  '| **`L`** | Collapse / expand the bottom **Live Connection Stream** dock |' \
  '| **`Esc`** | Close the right-side **Inspector / Summary** drawer |' \
  '| **`TRUNKED` \| `EXPLODED`** | Segmented switch to aggregate parallel sockets per city (~110 m) or fan them out as tilted 3D arcs |' \
  '| **Process Pills + `👁`** | Click a process name to solo-filter; click the eye icon to mute/hide noisy background processes |' \
  '| **`SUMMARY` & `AI ANALYST`** | Open the Top 5 Processes / Top 5 ASNs panel, clickable heuristic anomaly flags (`UPLOAD >2× DOWN`, `UNATTRIBUTED PID`, notable ports like `:6881 [P2P]` / `:8080 [ALT-HTTP]`), expandable `⤢ EXPAND` reader (`380px ↔ 540px`), local Ollama streaming triage (`ANALYZE SNAPSHOT` / `EXPLAIN`), and `COPY` / `COPY PROMPT` buttons |' \
  '| **`PAUSE` / `RESUME`** | Freeze-frame the bottom stream table with a `+N buffered` counter without pausing the live 3D globe |' \
  '| **Click Arc / City / Stream Row** | Open the right-side **Inspector Drawer** (`PID`, `rawProcess`, full `cmdline`, ASN/org, live rate, duration) and zoom the camera (`FOCUS` / `HOST`) |' \
  '| **`RETRY NOW`** | Appears in the inline reconnect banner & offline stream dock when `ws://localhost:8080` is unreachable |' \
  '' \
  '### Thermal Color Tiers' \
  '' \
  'Arcs and landing points are graded by combined real-time throughput (`80%`) and cumulative bytes (`20%`) across all tracked sockets:' \
  '- **Cyan (`< 5%`):** Background / low-volume connections' \
  '- **Amber (`5% – 20%`):** Moderate transfers' \
  '- **Rose / White (`> 20%`):** Dominant active streams' \
  '' \
  '---' \
  '' \
  '## Architecture & Repository Layout' \
  '' \
  "${BT3}text" \
  'Linux Kernel (NETLINK_SOCK_DIAG + tcp_info / /proc/<pid>/*)' \
  '   │' \
  '   ▼' \
  'netmon-daemon-fc (C++20 / Qt6 single-threaded event loop)' \
  '   ├── GeoResolver         (RAII mmap: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)' \
  '   ├── HostOriginResolver  (60s ipinfo.io/json exit probe -> GeoResolver fallback)' \
  '   ├── ConnectionMonitor   (IPv4/IPv6 Netlink + /proc fallback + ::opendir/::readlinkat)' \
  '   ├── SystemdNotifier     (POSIX $NOTIFY_SOCKET: READY=1, WATCHDOG=1, STOPPING=1)' \
  '   └── TelemetryServer     (ws://0.0.0.0:8080 + unicast active-socket replay)' \
  '   │' \
  '   ▼ WebSocket JSON' \
  'React 19 + TypeScript SPA (web/)' \
  '   ├── useNetworkTelemetry (reconnect, 3s decay, 2.5s rate expiry, trunking, solo/mute, freeze buffer)' \
  '   ├── NetworkGlobe        (globe.gl + custom Three.js tilted TubeGeometry arcs & Display sweep)' \
  '   ├── TelemetryOverlay    (TelemetryHeader, TelemetryInspectDrawer, TelemetryStreamDock, DisplayPill)' \
  '   └── Local AI Triage     (telemetryModel.ts heuristics + ollamaClient.ts streaming + AiFormattedText)' \
  "${BT3}" \
  '' \
  "${BT3}text" \
  'network-monitor/' \
  '├── daemon/netmon-daemon/       # C++20 / Qt6 daemon & CTest suites' \
  '│   ├── src/                    # Daemon implementation & headers' \
  '│   ├── tests/                  # QtTest suites (ConnectionMonitorTest, GeoAndServerTest)' \
  '│   ├── systemd/                # Hardened netmon-daemon-fc.service unit' \
  '│   └── scripts/                # Numbered reproducible build/update scripts' \
  '├── web/                        # Vite + React + TypeScript + globe.gl SPA' \
  '│   ├── src/' \
  '│   │   ├── components/         # NetworkGlobe.tsx, TelemetryOverlay.tsx, AiFormattedText.tsx' \
  '│   │   ├── hooks/              # useNetworkTelemetry.ts' \
  '│   │   ├── styles/             # netmon.css (Cyber-NOC design system tokens)' \
  '│   │   ├── types/              # telemetry.ts' \
  '│   │   └── utils/              # telemetryModel.ts, telemetryModel.test.ts, ollamaClient.ts' \
  '│   └── scripts/                # Numbered frontend generation scripts' \
  '├── scripts/                    # Root roadmap & documentation scripts' \
  '├── ROADMAP.md                  # Project milestones' \
  '├── AI_ARCHITECTURE.md          # Architectural & invariant reference' \
  '├── *.png                       # README screenshots' \
  '└── demo.gif                    # Demo animation' \
  "${BT3}" \
  >> "README.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## Daemon Configuration & `systemd` Details' \
  '' \
  '### CLI Flags' \
  '' \
  "${BT3}text" \
  'netmon-daemon-fc [options]' \
  '  -p, --port <port>       WebSocket server listen port (1-65535, default: 8080)' \
  '  -i, --interval <ms>     Socket scan interval in ms (100-60000, default: 1000)' \
  '  --city-db <path>        Path to GeoLite2-City.mmdb (default: /usr/share/GeoIP/GeoLite2-City.mmdb)' \
  '  --asn-db <path>         Path to GeoLite2-ASN.mmdb  (default: /usr/share/GeoIP/GeoLite2-ASN.mmdb)' \
  '  -h, --help              Show CLI help' \
  '  -v, --version           Show version' \
  "${BT3}" \
  '' \
  'To customize flags under `systemd`, create `/etc/sysconfig/netmon-daemon-fc`:' \
  '' \
  "${BT3}ini" \
  'NETMON_OPTS="--port 8080 --interval 500"' \
  "${BT3}" \
  '' \
  'Then restart the service:' \
  '' \
  "${BT3}bash" \
  'sudo systemctl restart netmon-daemon-fc.service' \
  "${BT3}" \
  '' \
  '### `systemd` Hardening Model' \
  '' \
  '`systemd/netmon-daemon-fc.service` runs as a non-root dynamic UID (`DynamicUser=yes`) with `Type=notify`, `WatchdogSec=30s`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, and scoped ambient capabilities:' \
  '- `CAP_NET_ADMIN` — kernel Netlink diagnostics' \
  '- `CAP_SYS_PTRACE` & `CAP_DAC_READ_SEARCH` — cross-UID `/proc/<pid>/fd`, `cmdline`, and `environ` attribution so desktop apps (`chrome`, `firefox`, Flatpak `stremio`, `code`) resolve without running the daemon as `root`.' \
  '' \
  '### Remote LAN Viewing (`firewalld`)' \
  '' \
  'Local browser access (`ws://localhost:8080`) requires no firewall changes. To view telemetry from another machine on your LAN, open port `8080/tcp` and build/serve the frontend with your host IP:' \
  '' \
  "${BT3}bash" \
  'sudo firewall-cmd --add-port=8080/tcp --permanent' \
  'sudo firewall-cmd --reload' \
  "${BT3}" \
  '' \
  '---' \
  '' \
  '## WebSocket Telemetry Protocol' \
  '' \
  '`netmon-daemon-fc` listens on `ws://0.0.0.0:8080` and broadcasts UTC ISO-8601 JSON frames. Canonical socket keys use `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`).' \
  '' \
  '| Message `type` | Delivery | Purpose |' \
  '|---|---|---|' \
  '| `host_info` | Unicast on connect + broadcast on origin change | Host public/VPN exit IP, coordinates, city/country, and ASN |' \
  '| `connection_open` | Unicast replay on connect + broadcast on new socket | New `ESTABLISHED` / `SYN_SENT` public TCP socket with process, `cmdline`, GeoIP, ASN, and initial byte counters |' \
  '| `traffic_update` | Broadcast per scan (when bytes advance) | Batched `{ key, bytesSent, bytesReceived, bytesPerSec }` samples from `tcp_info` |' \
  '| `connection_close` | Broadcast on socket teardown | Canonical `key` of closed socket (triggers 3s fade-out in UI) |' \
  '| `heartbeat` | Broadcast every 5s (when >= 1 client attached) | Keepalive timestamp |' \
  '' \
  '---' \
  '' \
  '## Testing & Quality Checks' \
  '' \
  '### Backend (`CTest` / `Qt6::Test`)' \
  '' \
  "${BT3}bash" \
  'cd daemon/netmon-daemon' \
  'cmake -B build -G Ninja' \
  'cmake --build build' \
  'ctest --test-dir build --output-on-failure' \
  "${BT3}" \
  '' \
  'Suites:' \
  '- `ConnectionMonitorTest`: IPv4/IPv6 normalization, public-route filtering, smart process attribution, `/proc/net/tcp{,6}` fixture parsing, and socket reconciliation signals.' \
  '- `GeoAndServerTest`: MaxMind missing-DB degradation, system `.mmdb` lookup, and `TelemetryServer` unicast/broadcast session lifecycle.' \
  '' \
  '### Frontend (`Vitest` + `oxlint` + TypeScript)' \
  '' \
  "${BT3}bash" \
  'cd web' \
  'npm test' \
  'npm run lint' \
  'npm run build' \
  "${BT3}" \
  >> "README.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## MaxMind GeoIP Maintenance (`geoipupdate`)' \
  '' \
  'Fedora'\''s `geolite2-city` and `geolite2-asn` RPM packages update periodically, which can leave newly reassigned IP blocks showing `[Unknown ASN]` or outdated cities. For fresher `.mmdb` databases:' \
  '' \
  '1. Install `geoipupdate` and configure a free MaxMind account key in `/etc/GeoIP.conf`:' \
  "   ${BT3}bash" \
  '   sudo dnf install -y geoipupdate' \
  "   ${BT3}" \
  '2. Enable the weekly timer and restart `netmon-daemon-fc` to reload the memory-mapped databases:' \
  "   ${BT3}bash" \
  '   sudo systemctl enable --now geoipupdate.timer' \
  '   sudo systemctl restart netmon-daemon-fc.service' \
  "   ${BT3}" \
  '' \
  '---' \
  '' \
  '## Troubleshooting' \
  '' \
  '- **Port `8080` already in use:** Check existing listeners with `ss -tulpn | grep 8080`. Stop any manual `./netmon-daemon-fc` process before starting `netmon-daemon-fc.service`, or pass `--port <n>`.' \
  '- **Browser shows `0 B/s` during web browsing:** `ConnectionMonitor` tracks `IPPROTO_TCP` sockets (`NETLINK_SOCK_DIAG`). Persistent idle HTTPS sockets sit at `0 B/s`, and HTTP/3 (QUIC) uses UDP. Verify live TCP throughput with:' \
  "  ${BT3}bash" \
  '  curl -o /dev/null https://speed.cloudflare.com/__down?bytes=25000000' \
  "  ${BT3}" \
  '- **Unexpected `HOST` location (e.g., VPN exit or Israel):** `HostOriginResolver` probes `https://ipinfo.io/json` every 60s, so `HOST` follows your active VPN exit IP; if `ipinfo.io` fails during startup, it temporarily falls back to a hardcoded IP (`149.88.105.95`) until the next successful 60s probe.' \
  '- **`AI ANALYST` / `EXPLAIN` cannot reach Ollama:** Verify `systemctl is-active ollama`, confirm `qwen3:1.7b` (or your selected model) is pulled via `ollama list`, and ensure `OLLAMA_ORIGINS` is set for `http://localhost:5173`.' \
  '- **Vite HMR React hook-order error:** Hard-refresh the browser tab with **`Ctrl + Shift + R`** after hook refactors.' \
  '- **Process names show `unknown` when running manually:** Start the `systemd` unit (`netmon-daemon-fc.service`) so `CAP_SYS_PTRACE` and `CAP_DAC_READ_SEARCH` are active across UIDs.' \
  >> "README.md"

# === Write ROADMAP.md ===
printf '%s\n' \
  '# Network Monitor — Roadmap' \
  '' \
  '**Last Update:** 2026-12-27 14:24 EST' \
  '' \
  'Dual-mode network monitoring tool combining a headless **C++20 / Qt6 daemon** on Fedora with a **React + TypeScript + WebGL (`globe.gl`)** frontend.' \
  '' \
  '---' \
  '' \
  '## Completed' \
  '' \
  '### Environment & Tooling' \
  '- [x] Fedora dev dependencies (`qt6-qtbase-devel`, `qt6-qtwebsockets-devel`, `libmaxminddb-devel`, `geolite2-city`, `geolite2-asn`, `cmake`, `ninja-build`, `gcc-c++`)' \
  '- [x] CMake + Ninja build pipeline exporting `compile_commands.json` (auto-symlinked to daemon root)' \
  '- [x] VS Code multi-root workspace (`network-monitor.code-workspace`) isolating `daemon/netmon-daemon` and `web`' \
  '- [x] Numbered, reproducible generation scripts in `daemon/netmon-daemon/scripts/` and `web/scripts/`' \
  '- [x] AI-friendly Doxygen (`daemon/netmon-daemon/src/`) and JSDoc (`web/src/`) documentation across all source files' \
  '- [x] Comprehensive root `README.md` (Quick Start, UI controls, architecture, CLI/`systemd`, local AI setup, protocol, tests, and troubleshooting)' \
  '' \
  '### Daemon (`daemon/netmon-daemon/`)' \
  '- [x] `TelemetryServer`: non-blocking `QWebSocketServer` on port `8080` broadcasting JSON frames' \
  '- [x] `ConnectionMonitor`: `/proc/net/tcp` scanner filtering loopback, link-local, multicast, RFC 1918, and CGNAT' \
  '- [x] POSIX `::opendir`/`::readdir`/`::readlinkat` inode-to-PID resolution (immune to Qt `QDir::AllEntries` filtering of `S_IFSOCK` links across UIDs)' \
  '- [x] `GeoResolver`: RAII memory-mapped `libmaxminddb` wrapper loading `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb`' \
  '- [x] Live `connection_open` (with `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `process`, `pid`, `state`), `connection_close`, and `heartbeat` events' \
  '' \
  '### Frontend (`web/`)' \
  '- [x] Vite + React + TypeScript scaffold with `globe.gl` and `three`' \
  '- [x] Strict TypeScript telemetry schemas (`src/types/telemetry.ts`)' \
  '- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect + manual `RETRY NOW`, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, and process solo/mute filtering' \
  '- [x] `NetworkGlobe`: Dark Cyber NOC GeoJSON vector globe, solid continuous 3D arcs, variable stroke thickness, radar ripple rings, and Display Mode auto-rotation' \
  '- [x] `TelemetryOverlay`: dual-mode HUD' \
  '  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill, ambient top-right clock, and `[F]` fullscreen toggle' \
  '  - **Analyze Mode** (`A` / `Space` toggle): status/socket/trunk metrics, thermal legend, `TRUNKED | EXPLODED` segmented switch, solo/mute process pills, sticky-header `<table>` stream dock, and inline reconnect banner' \
  '- [x] Custom Three.js exact-anchor tilted 3D arcs (`CubicBezierCurve3` + `TubeGeometry`, vertex-color gradients, in-place fade decay, frosted raycast hover tooltips, deterministic lanes, stepped heights, height-proportional tilt with tallest arc strictly vertical, and surface-clearance guarantee for long transoceanic routes)' \
  '- [x] Cyber-NOC Console Shell design system (`Space Grotesk`, `Inter`, `JetBrains Mono` tabular numerals, `netmon.css` tokens, `ResizeObserver`-driven unoccluded globe pane, and collapsible stream dock via `L`)' \
  > "ROADMAP.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## Up Next (Phase 1 — Host Telemetry Polish)' \
  '' \
  '### ASN & Organization Integration (Frontend)' \
  '- [x] Add `asn` and `org` fields to `src/types/telemetry.ts` and `GlobeArc` / `GlobePoint` (plus trunked `orgs[]`)' \
  '- [x] Display `[AS<num> <org>]` tags in globe hover tooltips (arc/point/label) and the Analyze Mode live stream' \
  '- [x] Add live search filtering (ASN, org, IP, port, city, process) in Analyze Mode' \
  '- [x] Scale `globe.gl` arc stroke to angular degrees (`0.20°–1.10°`), add persistent city labels, and decouple layer rebuilds from 80ms ticks' \
  '' \
  '### Smarter Process Attribution (Daemon)' \
  '- [x] Read `/proc/<pid>/cmdline` (and Flatpak context via `/proc/<pid>/environ` `FLATPAK_ID`) in `ConnectionMonitor`' \
  '- [x] Surface meaningful app names instead of generic runtime binaries (e.g., `node /app/libexec/stremio/server.js` -> `stremio`, `vite`, etc.)' \
  '- [x] Preserve raw `pid`, `rawProcess`, and truncated `cmdline` in `connection_open` JSON payloads' \
  '' \
  '### Real Kernel Throughput Metrics (Daemon -> Frontend)' \
  '- [x] Replace simulated frontend byte growth with real socket counters via Linux Netlink `NETLINK_SOCK_DIAG` / `tcp_info` (`tcpi_bytes_acked`, `tcpi_bytes_received`) with `/proc/net/tcp` fallback' \
  '- [x] Emit periodic batched `traffic_update` frames with `bytesSent`, `bytesReceived`, and `bytesPerSec` for active sockets' \
  '- [x] Drive arc stroke width, thermal color, tooltips, and live `THROUGHPUT` readouts from real Netlink throughput (with 2.5s idle-rate expiration)' \
  '- [ ] Keep `ConnectionMonitor` polling interval tuned (e.g., 250–500ms) or transition to event-driven eBPF (`libbpf`)' \
  '' \
  '### Coverage & Accuracy' \
  '- [x] Dual-stack IPv6 monitoring via `AF_INET6` Netlink `SOCK_DIAG` (and `/proc/net/tcp6` fallback), IPv4-mapped normalization (`::ffff:x.x.x.x`), bracketed `[ip]:port` keys, and global unicast (`2000::/3`) filtering' \
  '- [x] Auto-detect host origin coordinates via `HostOriginResolver` (live `ipinfo.io/json` with local MaxMind fallback, 60s refresh, `host_info` replay on client connect, dynamic arc/pin/HUD anchoring without WebGL teardown)' \
  '- [x] Document MaxMind database updates (`geoipupdate`) in `README.md` to reduce `[Unknown ASN]` and stale city mappings on reassigned blocks' \
  '- [x] Surface non-standard / high-risk port highlights (e.g., `6881` P2P/BitTorrent, `:8080 [ALT-HTTP]`, atypical egress ports via `classifyPort()`)' \
  '' \
  '---' \
  '' \
  '## Phase 2 — UX & Multi-Client Capabilities' \
  '' \
  '### Analyze Mode UX' \
  '- [x] Click-to-inspect arc/city side drawer (IPs, ports, PIDs, full `cmdline`, ASN/org, active socket count, duration)' \
  '- [x] Click-to-focus camera zoom on selected destination' \
  '- [x] Pause / freeze-frame live stream toggle (with `+N buffered` counter)' \
  '- [x] Process mute/hide toggle (in addition to solo)' \
  '- [x] Top talkers / top ASNs summary panel (`SUMMARY` drawer tab)' \
  '- [x] Local privacy-first AI telemetry triage (`AI ANALYST` in `SUMMARY` + per-socket `EXPLAIN` via Ollama `qwen3:1.7b`, clickable heuristic anomaly flags, expandable `380px ↔ 540px` drawer, formatted output, and `COPY` / `COPY PROMPT` export)' \
  '' \
  '### Display Mode UX' \
  '- [x] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden city labels' \
  '- [x] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag/wheel, resumes after 4.5s idle)' \
  '- [ ] Auto-fade minimalist pill after mouse inactivity' \
  '- [x] Optional ambient clock & aggregate throughput readout' \
  '- [x] Fullscreen toggle hotkey (`F`)' \
  '' \
  '### Daemon Service Enhancements' \
  '- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)' \
  '- [ ] Inbound WebSocket control messages for per-client subscriptions/filters' \
  '- [ ] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers' \
  '- [x] Graceful shutdown via POSIX `SIGINT`/`SIGTERM` handling' \
  '- [x] Configurable port, scan interval, and DB paths via CLI flags (`--port`, `--interval`, `--city-db`, `--asn-db`) and `/etc/sysconfig/netmon-daemon-fc`' \
  '' \
  '---' \
  '' \
  '## Phase 3 — Production Hardening & LAN-Wide Visibility' \
  '' \
  '### Linux / Fedora Packaging' \
  '- [x] `systemd` unit (`netmon-daemon-fc.service`: `Type=notify`, `$NOTIFY_SOCKET` `sd_notify`, `WatchdogSec=30s`, `DynamicUser=yes`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, `AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH`)' \
  '- [ ] Optional TLS (`wss://`) and static asset serving for remote LAN viewing' \
  '- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (frontend trunking/decay logic)' \
  '' \
  '### Whole-Network / Gateway Monitoring (Chromecast, TVs, IoT)' \
  '- [ ] Support router/gateway ingestion (`nf_conntrack` on Linux router, NetFlow/IPFIX/sFlow, or SPAN/mirrored port)' \
  '- [ ] Identify LAN client devices (hostnames/mDNS/DHCP leases) as distinct origin nodes instead of a single host' \
  '- [ ] Filter toggle to view LAN-to-LAN streams (e.g., Chrome tab mirroring to Chromecast) separately from WAN egress' \
  >> "ROADMAP.md"

echo "Updated README.md and ROADMAP.md"