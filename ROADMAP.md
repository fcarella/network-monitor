# Network Monitor — Roadmap

**Last Update:** 2026-12-29 13:11 EST

Dual-mode network monitoring tool combining a headless **C++20 / Qt6 daemon** on Fedora with a **React + TypeScript + WebGL (`globe.gl`)** frontend and a local **C++20 / Qt6 terminal CLI (`netmon-cli`)**.

---

## Completed

### Environment & Tooling
- [x] Fedora dev dependencies (`qt6-qtbase-devel`, `qt6-qtwebsockets-devel`, `libmaxminddb-devel`, `geolite2-city`, `geolite2-asn`, `cmake`, `ninja-build`, `gcc-c++`)
- [x] CMake + Ninja build pipeline exporting `compile_commands.json` (auto-symlinked to daemon root)
- [x] VS Code multi-root workspace (`network-monitor.code-workspace`) isolating `daemon/netmon-daemon` and `web`
- [x] Numbered, reproducible generation scripts in `daemon/netmon-daemon/scripts/`, `web/scripts/`, and `scripts/`
- [x] AI-friendly Doxygen (`daemon/netmon-daemon/src/`) and JSDoc (`web/src/`) documentation across all source files
- [x] Comprehensive root `README.md` (Quick Start, UI controls, `netmon-cli`, architecture, CLI/`systemd`, local AI setup, protocol, tests, and troubleshooting)

### Daemon (`daemon/netmon-daemon/`)
- [x] `TelemetryServer`: non-blocking `QWebSocketServer` (`ws://` or `wss://` on `0.0.0.0:8080`) + `QLocalServer` NDJSON IPC (`unix:///run/netmon/netmon.sock`) with per-client `ClientFilter` subscriptions
- [x] `ConnectionMonitor`: `/proc/net/tcp` scanner filtering loopback, link-local, multicast, RFC 1918, and CGNAT
- [x] POSIX `::opendir`/`::readdir`/`::readlinkat` inode-to-PID resolution (immune to Qt `QDir::AllEntries` filtering of `S_IFSOCK` links across UIDs)
- [x] `GeoResolver`: RAII memory-mapped `libmaxminddb` wrapper loading `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb`
- [x] Live `connection_open` (with `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `process`, `pid`, `state`), `traffic_update`, `connection_close`, `host_info`, `heartbeat`, `command_ack`, and `command_error` events
- [x] `netmon-cli`: standalone Unix Domain Socket CLI (`top`, `tail`, `snapshot`, `status`, `daemon-status`, `set-interval`, `probe-origin`, `--min-rate`) with `CliTelemetryModel`

### Frontend (`web/`)
- [x] Vite + React + TypeScript scaffold with `globe.gl` and `three`
- [x] Strict TypeScript telemetry schemas (`src/types/telemetry.ts`)
- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect + manual `RETRY NOW`, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, process solo/mute filtering, host/VPN pin override (`netmon.hostOverride` / `?hostLat=&hostLng=`), and 10-minute rolling history ring
- [x] `NetworkGlobe`: Dark Cyber NOC GeoJSON vector globe, solid continuous 3D arcs, variable stroke thickness, radar ripple rings, and Display Mode auto-rotation
- [x] `TelemetryOverlay`: dual-mode HUD
  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill, ambient top-right clock, `[F]` fullscreen toggle, and 4s inactivity auto-fade
  - **Analyze Mode** (`A` / `Space` toggle): status/socket/trunk metrics, thermal legend, `TRUNKED | EXPLODED` segmented switch, solo/mute process pills, sticky-header `<table>` stream dock, and inline reconnect banner
- [x] Custom Three.js exact-anchor tilted 3D arcs (`CubicBezierCurve3` + `TubeGeometry`, vertex-color gradients, in-place fade decay, frosted raycast hover tooltips, deterministic lanes, stepped heights, height-proportional tilt with tallest arc strictly vertical, and surface-clearance guarantee for long transoceanic routes)
- [x] Cyber-NOC Console Shell design system (`Space Grotesk`, `Inter`, `JetBrains Mono` tabular numerals, `netmon.css` tokens, `ResizeObserver`-driven unoccluded globe pane, and collapsible stream dock via `L`)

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
- [x] Event-driven CO-RE eBPF (`libbpf` + `tracepoint/sock/inet_sock_set_state` + `bpf_ring_buffer`) via `EbpfMonitor` with `inflight_socks` owner attribution, `sport == 0` guard, `--no-ebpf` fallback, and Netlink `tcp_info` throughput pairing

### Coverage & Accuracy
- [x] Dual-stack IPv6 monitoring via `AF_INET6` Netlink `SOCK_DIAG` (and `/proc/net/tcp6` fallback), IPv4-mapped normalization (`::ffff:x.x.x.x`), bracketed `[ip]:port` keys, and global unicast (`2000::/3`) filtering
- [x] Auto-detect host origin coordinates via `HostOriginResolver` (live `ipinfo.io/json` with local MaxMind fallback, 60s refresh, `host_info` replay on client connect, dynamic arc/pin/HUD anchoring without WebGL teardown)
- [x] Document MaxMind database updates (`geoipupdate`) in `README.md` to reduce `[Unknown ASN]` and stale city mappings on reassigned blocks
- [x] Surface non-standard / high-risk port highlights (e.g., `6881` P2P/BitTorrent, `:8080 [ALT-HTTP]`, atypical egress ports via `classifyPort()`)

---

## Phase 2 — UX & Multi-Client Capabilities

### Analyze Mode UX
- [x] Click-to-inspect arc/city side drawer (IPs, ports, PIDs, full `cmdline`, ASN/org, active socket count, duration)
- [x] Click-to-focus camera zoom on selected destination
- [x] Pause / freeze-frame live stream toggle (with `+N buffered` counter)
- [x] Process mute/hide toggle (in addition to solo)
- [x] Top talkers / top ASNs summary panel (`SUMMARY` drawer tab)
- [x] Local privacy-first AI telemetry triage (`AI ANALYST` in `SUMMARY` + per-socket `EXPLAIN` via Ollama `qwen3:1.7b`, 10m rolling history beaconing/burst detection, clickable heuristic anomaly flags, expandable `380px ↔ 540px` drawer, formatted output, and `COPY` / `COPY PROMPT` export)

### Display Mode UX
- [x] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden city labels
- [x] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag/wheel, resumes after 4.5s idle)
- [x] Auto-fade minimalist pill after mouse inactivity
- [x] Optional ambient clock & aggregate throughput readout
- [x] Fullscreen toggle hotkey (`F`)

### Daemon Service Enhancements
- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)
- [x] Inbound WebSocket & IPC control messages (`set_filter`, `clear_filter`, `set_interval`, `probe_origin`, `get_status`) with per-client server-side filtering, `command_ack` / `command_error` replies, and React `DAEMON` control popover — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*
- [x] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers (`top`, `tail`, `snapshot`, `status`) — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*
- [x] Graceful shutdown via POSIX `SIGINT`/`SIGTERM` handling
- [x] Configurable port, scan interval, socket path, and DB paths via CLI flags (`--port`, `--interval`, `--socket`, `--city-db`, `--asn-db`) and `/etc/sysconfig/netmon-daemon-fc`
- [x] Optional `--no-ebpf`, `--tls-cert`, `--tls-key`, `--web-root`, and `--http-port` CLI flags

---

## Phase 3 — Production Hardening & LAN-Wide Visibility

### Linux / Fedora Packaging
- [x] `systemd` unit (`netmon-daemon-fc.service`: `Type=notify`, `$NOTIFY_SOCKET` `sd_notify`, `WatchdogSec=30s`, `RuntimeDirectory=netmon`, `DynamicUser=yes`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, `AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH CAP_BPF CAP_PERFMON`, `SystemCallFilter=@system-service bpf perf_event_open`)
- [x] Optional TLS (`wss://` / `https://`) and static SPA serving (`StaticAssetServer`) for remote LAN viewing
- [x] Unit tests: CTest (`ConnectionMonitorTest`, `GeoAndServerTest`, `CliModelTest`, `EbpfMonitorTest`, `TlsAndStaticServerTest`) and Vitest (23 tests across 3 suites: trunking/decay, triage/ports/mute/beaconing, and Ollama streaming client)

### Whole-Network / Gateway Monitoring (Chromecast, TVs, IoT)
- [ ] Support router/gateway ingestion (`nf_conntrack` on Linux router, NetFlow/IPFIX/sFlow, or SPAN/mirrored port)
- [ ] Identify LAN client devices (hostnames/mDNS/DHCP leases) as distinct origin nodes instead of a single host
- [ ] Filter toggle to view LAN-to-LAN streams (e.g., Chrome tab mirroring to Chromecast) separately from WAN egress
