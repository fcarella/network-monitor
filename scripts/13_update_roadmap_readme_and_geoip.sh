#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${REPO_ROOT}/ROADMAP.md"
# Network Monitor — Roadmap

**Last Update:** 2026-12-26 09:40 EST

Dual-mode network monitoring tool combining a headless **C++20 / Qt6 daemon** on Fedora with a **React + TypeScript + WebGL (`globe.gl`)** frontend.

---

## Completed

### Environment & Tooling
- [x] Fedora dev dependencies (`qt6-qtbase-devel`, `qt6-qtwebsockets-devel`, `libmaxminddb-devel`, `geolite2-city`, `geolite2-asn`, `cmake`, `ninja-build`, `gcc-c++`)
- [x] CMake + Ninja build pipeline exporting `compile_commands.json` (auto-symlinked to daemon root)
- [x] VS Code multi-root workspace (`network-monitor.code-workspace`) isolating `daemon/netmon-daemon` and `web`
- [x] Numbered, reproducible generation scripts in `daemon/netmon-daemon/scripts/` and `web/scripts/`
- [x] AI-friendly Doxygen (`daemon/netmon-daemon/src/`) and JSDoc (`web/src/`) documentation across all source files
- [x] Comprehensive root `README.md` (Quick Start, UI controls, architecture, CLI/`systemd`, protocol, tests, and troubleshooting)

### Daemon (`daemon/netmon-daemon/`)
- [x] `TelemetryServer`: non-blocking `QWebSocketServer` on port `8080` broadcasting JSON frames
- [x] `ConnectionMonitor`: `/proc/net/tcp` scanner filtering loopback, link-local, multicast, RFC 1918, and CGNAT
- [x] POSIX `::opendir`/`::readdir`/`::readlinkat` inode-to-PID resolution (immune to Qt `QDir::AllEntries` filtering of `S_IFSOCK` links across UIDs)
- [x] `GeoResolver`: RAII memory-mapped `libmaxminddb` wrapper loading `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb`
- [x] Live `connection_open` (with `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `process`, `pid`, `state`), `connection_close`, and `heartbeat` events

### Frontend (`web/`)
- [x] Vite + React + TypeScript scaffold with `globe.gl` and `three`
- [x] Strict TypeScript telemetry schemas (`src/types/telemetry.ts`)
- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, and process solo filtering
- [x] `NetworkGlobe`: Dark Cyber NOC GeoJSON vector globe, solid continuous 3D arcs, variable stroke thickness, radar ripple rings, and Display Mode auto-rotation
- [x] `TelemetryOverlay`: dual-mode HUD
  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill for living room / kiosk screens
  - **Analyze Mode** (`A` / `Space` toggle): status/socket/trunk metrics, thermal legend, `TRUNKED`/`EXPLODED` toggle, process filter chips, and live connection stream
- [x] Custom Three.js exact-anchor tilted 3D arcs (`CubicBezierCurve3` + `TubeGeometry`, vertex-color gradients, in-place fade decay, raycast hover tooltips, deterministic lanes, stepped heights, height-proportional tilt with tallest arc strictly vertical)
- [x] Option A Console Shell layout in Analyze Mode: slim top toolbar + process strip, `ResizeObserver`-driven unoccluded globe pane (stable fiber slot prevents WebGL teardown on mode switch), and collapsible full-width bottom stream dock (`L` hotkey, expanded by default)

---

## Up Next (Phase 1 — Host Telemetry Polish)

### ASN & Organization Integration (Frontend)
- [x] Add `asn` and `org` fields to `src/types/telemetry.ts` and `GlobeArc` / `GlobePoint` (plus trunked `orgs[]`)
- [x] Display `[AS<num> <org>]` tags in globe hover tooltips (arc/point/label) and the Analyze Mode live stream
- [x] Add live search filtering (ASN, org, IP, port, city, process) in Analyze Mode
- [x] Scale `globe.gl` arc stroke to angular degrees (`0.20°–1.10°`), add persistent city labels, and decouple layer rebuilds from 80ms ticks

### Smarter Process Attribution (Daemon)
- [x] Read `/proc/<pid>/cmdline` (and Flatpak context via `/proc/<pid>/environ` `FLATPAK_ID`) in `ConnectionMonitor`
- [x] Surface meaningful app names instead of generic runtime binaries (e.g., `node /app/libexec/stremio/server.js` -> `stremio`, `vite`, etc.)
- [x] Preserve raw `pid`, `rawProcess`, and truncated `cmdline` in `connection_open` JSON payloads

### Real Kernel Throughput Metrics (Daemon -> Frontend)
- [x] Replace simulated frontend byte growth with real socket counters via Linux Netlink `NETLINK_SOCK_DIAG` / `tcp_info` (`tcpi_bytes_acked`, `tcpi_bytes_received`) with `/proc/net/tcp` fallback
- [x] Emit periodic batched `traffic_update` frames with `bytesSent`, `bytesReceived`, and `bytesPerSec` for active sockets
- [x] Drive arc stroke width, thermal color, tooltips, and live `THROUGHPUT` readouts from real Netlink throughput (with 2.5s idle-rate expiration)
- [ ] Keep `ConnectionMonitor` polling interval tuned (e.g., 250–500ms) or transition to event-driven eBPF (`libbpf`)

### Coverage & Accuracy
- [x] Dual-stack IPv6 monitoring via `AF_INET6` Netlink `SOCK_DIAG` (and `/proc/net/tcp6` fallback), IPv4-mapped normalization (`::ffff:x.x.x.x`), bracketed `[ip]:port` keys, and global unicast (`2000::/3`) filtering
- [x] Auto-detect host origin coordinates via `HostOriginResolver` (live `ipinfo.io/json` with local MaxMind fallback, 60s refresh, `host_info` replay on client connect, dynamic arc/pin/HUD anchoring without WebGL teardown)
- [x] Document MaxMind database updates (`geoipupdate`) in `README.md` to reduce `[Unknown ASN]` and stale city mappings on reassigned blocks
- [ ] Surface non-standard / high-risk port highlights (e.g., `6881` P2P/BitTorrent, atypical egress ports)

---

## Phase 2 — UX & Multi-Client Capabilities

### Analyze Mode UX
- [x] Click-to-inspect arc/city side drawer (IPs, ports, PIDs, full `cmdline`, ASN/org, active socket count, duration)
- [x] Click-to-focus camera zoom on selected destination
- [ ] Pause / freeze-frame live stream toggle
- [ ] Process mute/hide toggle (in addition to solo)
- [ ] Top talkers / top ASNs summary panel

### Display Mode UX
- [x] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden city labels
- [x] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag/wheel, resumes after 4.5s idle)
- [ ] Auto-fade minimalist pill after mouse inactivity
- [ ] Optional ambient clock & aggregate throughput readout
- [ ] Fullscreen toggle hotkey (`F`)

### Daemon Service Enhancements
- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)
- [ ] Inbound WebSocket control messages for per-client subscriptions/filters
- [ ] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers
- [x] Graceful shutdown via POSIX `SIGINT`/`SIGTERM` handling
- [x] Configurable port, scan interval, and DB paths via CLI flags (`--port`, `--interval`, `--city-db`, `--asn-db`) and `/etc/sysconfig/netmon-daemon-fc`

---

## Phase 3 — Production Hardening & LAN-Wide Visibility

### Linux / Fedora Packaging
- [x] `systemd` unit (`netmon-daemon-fc.service`: `Type=notify`, `$NOTIFY_SOCKET` `sd_notify`, `WatchdogSec=30s`, `DynamicUser=yes`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, `AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH`)
- [ ] Optional TLS (`wss://`) and static asset serving for remote LAN viewing
- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (frontend trunking/decay logic)

### Whole-Network / Gateway Monitoring (Chromecast, TVs, IoT)
- [ ] Support router/gateway ingestion (`nf_conntrack` on Linux router, NetFlow/IPFIX/sFlow, or SPAN/mirrored port)
- [ ] Identify LAN client devices (hostnames/mDNS/DHCP leases) as distinct origin nodes instead of a single host
- [ ] Filter toggle to view LAN-to-LAN streams (e.g., Chrome tab mirroring to Chromecast) separately from WAN egress
EOF

echo "Updated ROADMAP.md (README.md & geoipupdate docs)."