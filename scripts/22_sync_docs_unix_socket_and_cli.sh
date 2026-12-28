#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
FENCE="$(printf '\140\140\140')"

echo "Updating ROADMAP.md, AI_ARCHITECTURE.md, and README.md..."

# ---------------------------------------------------------------------------
# 1. ROADMAP.md
# ---------------------------------------------------------------------------
printf '%s\n' \
'# Network Monitor — Roadmap' \
'' \
'**Last Update:** 2026-12-28 06:52 EST' \
'' \
'Dual-mode network monitoring tool combining a headless **C++20 / Qt6 daemon** on Fedora with a **React + TypeScript + WebGL (`globe.gl`)** frontend and a local **C++20 / Qt6 terminal CLI (`netmon-cli`)**.' \
'' \
'---' \
'' \
'## Completed' \
'' \
'### Environment & Tooling' \
'- [x] Fedora dev dependencies (`qt6-qtbase-devel`, `qt6-qtwebsockets-devel`, `libmaxminddb-devel`, `geolite2-city`, `geolite2-asn`, `cmake`, `ninja-build`, `gcc-c++`)' \
'- [x] CMake + Ninja build pipeline exporting `compile_commands.json` (auto-symlinked to daemon root)' \
'- [x] VS Code multi-root workspace (`network-monitor.code-workspace`) isolating `daemon/netmon-daemon` and `web`' \
'- [x] Numbered, reproducible generation scripts in `daemon/netmon-daemon/scripts/`, `web/scripts/`, and `scripts/`' \
'- [x] AI-friendly Doxygen (`daemon/netmon-daemon/src/`) and JSDoc (`web/src/`) documentation across all source files' \
'- [x] Comprehensive root `README.md` (Quick Start, UI controls, `netmon-cli`, architecture, CLI/`systemd`, local AI setup, protocol, tests, and troubleshooting)' \
'' \
'### Daemon (`daemon/netmon-daemon/`)' \
'- [x] `TelemetryServer`: non-blocking `QWebSocketServer` (`ws://0.0.0.0:8080`) + `QLocalServer` NDJSON IPC (`unix:///run/netmon/netmon.sock`)' \
'- [x] `ConnectionMonitor`: `/proc/net/tcp` scanner filtering loopback, link-local, multicast, RFC 1918, and CGNAT' \
'- [x] POSIX `::opendir`/`::readdir`/`::readlinkat` inode-to-PID resolution (immune to Qt `QDir::AllEntries` filtering of `S_IFSOCK` links across UIDs)' \
'- [x] `GeoResolver`: RAII memory-mapped `libmaxminddb` wrapper loading `GeoLite2-City.mmdb` and `GeoLite2-ASN.mmdb`' \
'- [x] Live `connection_open` (with `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `process`, `pid`, `state`), `traffic_update`, `connection_close`, `host_info`, and `heartbeat` events' \
'- [x] `netmon-cli`: standalone Unix Domain Socket CLI (`top`, `tail`, `snapshot`, `status`) with `CliTelemetryModel`' \
'' \
'### Frontend (`web/`)' \
'- [x] Vite + React + TypeScript scaffold with `globe.gl` and `three`' \
'- [x] Strict TypeScript telemetry schemas (`src/types/telemetry.ts`)' \
'- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect + manual `RETRY NOW`, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, process solo/mute filtering, host/VPN pin override (`netmon.hostOverride` / `?hostLat=&hostLng=`), and 10-minute rolling history ring' \
'- [x] `NetworkGlobe`: Dark Cyber NOC GeoJSON vector globe, solid continuous 3D arcs, variable stroke thickness, radar ripple rings, and Display Mode auto-rotation' \
'- [x] `TelemetryOverlay`: dual-mode HUD' \
'  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill, ambient top-right clock, `[F]` fullscreen toggle, and 4s inactivity auto-fade' \
'  - **Analyze Mode** (`A` / `Space` toggle): status/socket/trunk metrics, thermal legend, `TRUNKED | EXPLODED` segmented switch, solo/mute process pills, sticky-header `<table>` stream dock, and inline reconnect banner' \
'- [x] Custom Three.js exact-anchor tilted 3D arcs (`CubicBezierCurve3` + `TubeGeometry`, vertex-color gradients, in-place fade decay, frosted raycast hover tooltips, deterministic lanes, stepped heights, height-proportional tilt with tallest arc strictly vertical, and surface-clearance guarantee for long transoceanic routes)' \
'- [x] Cyber-NOC Console Shell design system (`Space Grotesk`, `Inter`, `JetBrains Mono` tabular numerals, `netmon.css` tokens, `ResizeObserver`-driven unoccluded globe pane, and collapsible stream dock via `L`)' \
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
'- [ ] Keep `ConnectionMonitor` polling interval tuned (e.g., 250–500ms) or transition to event-driven eBPF (`libbpf`) — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md) for RFC & tracepoint spec*' \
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
'- [x] Local privacy-first AI telemetry triage (`AI ANALYST` in `SUMMARY` + per-socket `EXPLAIN` via Ollama `qwen3:1.7b`, 10m rolling history beaconing/burst detection, clickable heuristic anomaly flags, expandable `380px ↔ 540px` drawer, formatted output, and `COPY` / `COPY PROMPT` export)' \
'' \
'### Display Mode UX' \
'- [x] Display Mode visual profile: thicker glowing conduits, higher arc altitude, stronger fades/atmosphere, and hidden city labels' \
'- [x] Smart pendulum camera sweep in Display Mode: oscillate around host city & active destination span (yields on mouse drag/wheel, resumes after 4.5s idle)' \
'- [x] Auto-fade minimalist pill after mouse inactivity' \
'- [x] Optional ambient clock & aggregate throughput readout' \
'- [x] Fullscreen toggle hotkey (`F`)' \
'' \
'### Daemon Service Enhancements' \
'- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)' \
'- [ ] Inbound WebSocket control messages for per-client subscriptions/filters — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*' \
'- [x] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers (`top`, `tail`, `snapshot`, `status`) — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*' \
'- [x] Graceful shutdown via POSIX `SIGINT`/`SIGTERM` handling' \
'- [x] Configurable port, scan interval, socket path, and DB paths via CLI flags (`--port`, `--interval`, `--socket`, `--city-db`, `--asn-db`) and `/etc/sysconfig/netmon-daemon-fc`' \
'' \
'---' \
'' \
'## Phase 3 — Production Hardening & LAN-Wide Visibility' \
'' \
'### Linux / Fedora Packaging' \
'- [x] `systemd` unit (`netmon-daemon-fc.service`: `Type=notify`, `$NOTIFY_SOCKET` `sd_notify`, `WatchdogSec=30s`, `RuntimeDirectory=netmon`, `DynamicUser=yes`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, `AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH`)' \
'- [ ] Optional TLS (`wss://`) and static asset serving for remote LAN viewing' \
'- [x] Unit tests: CTest (`ConnectionMonitorTest`, `GeoAndServerTest`, `CliModelTest`) and Vitest (23 tests across 3 suites: trunking/decay, triage/ports/mute/beaconing, and Ollama streaming client)' \
'' \
'### Whole-Network / Gateway Monitoring (Chromecast, TVs, IoT)' \
'- [ ] Support router/gateway ingestion (`nf_conntrack` on Linux router, NetFlow/IPFIX/sFlow, or SPAN/mirrored port)' \
'- [ ] Identify LAN client devices (hostnames/mDNS/DHCP leases) as distinct origin nodes instead of a single host' \
'- [ ] Filter toggle to view LAN-to-LAN streams (e.g., Chrome tab mirroring to Chromecast) separately from WAN egress' \
> "${REPO_DIR}/ROADMAP.md"

# ---------------------------------------------------------------------------
# 2. AI_ARCHITECTURE.md
# ---------------------------------------------------------------------------
printf '%s\n' \
'# Network Monitor — AI Architecture Guide' \
'' \
'Monorepo combining a headless **C++20 / Qt6 daemon** (`daemon/netmon-daemon/`), a local **Unix Domain Socket CLI (`netmon-cli`)**, and a **React 19 + TypeScript + `globe.gl`/Three.js SPA** (`web/`). Targets Fedora 44+ Linux only.' \
'' \
'## 1. Module & Data Flow' \
'' \
'### Backend (`daemon/netmon-daemon/src/`, single-threaded Qt event loop)' \
'' \
'    main.cpp' \
'     ├── GeoResolver          (RAII mmap wrapper: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)' \
'     ├── TelemetryServer      (QWebSocketServer NonSecureMode on ws://0.0.0.0:8080' \
'     │                         + QLocalServer NDJSON on unix:///run/netmon/netmon.sock)' \
'     ├── HostOriginResolver   (60s HTTPS GET https://ipinfo.io/json -> GeoResolver fallback)' \
'     │    └── hostOriginUpdated ──► TelemetryServer::broadcast(host_info)' \
'     ├── ConnectionMonitor    (1000ms timer: NETLINK_SOCK_DIAG + tcp_info; /proc fallback)' \
'     │    ├── outboundConnectionDetected ──► GeoResolver::lookup ──► broadcast(connection_open)' \
'     │    ├── trafficUpdated             ──► broadcast(traffic_update batch)' \
'     │    └── connectionClosed           ──► broadcast(connection_close)' \
'     └── QTimer heartbeat     (5000ms; suppressed when clientCount() == 0) ──► broadcast(heartbeat)' \
'' \
'    cli/main.cpp (netmon-cli)' \
'     └── CliTelemetryModel    (QLocalSocket client -> /run/netmon/netmon.sock)' \
'          ├── top             (live ANSI dashboard: host, Top Processes, active sockets)' \
'          ├── tail            (live stream of connection_open / close / --json lines)' \
'          ├── snapshot        (pre-aggregated TelemetryAiSnapshot JSON to stdout)' \
'          └── status          (single-line Waybar / tmux / i3 readout)' \
'' \
'- **Daemon I/O:** Linux Netlink `NETLINK_SOCK_DIAG` (`AF_INET` + `AF_INET6`, `IPPROTO_TCP`, `INET_DIAG_INFO`); fallback `/proc/net/tcp` + `/proc/net/tcp6`; process attribution via POSIX `::opendir`/`::readdir`/`::readlinkat` on `/proc/<pid>/fd/*`, `/proc/<pid>/comm`, `/proc/<pid>/cmdline`, `/proc/<pid>/environ` (`FLATPAK_ID=`); HTTPS egress lookup (`ipinfo.io/json`); local MaxMind `.mmdb` mmap files; `QLocalServer` Unix socket (`/run/netmon/netmon.sock`, `WorldAccessOption`, `RuntimeDirectory=netmon`). No disk persistence.' \
'- **Process attribution:** Native binaries keep `comm`. Generic runtimes (`node`, `python*`, `java`, `ruby`, `perl`, `bun`, `deno`, `sh`, `bash`, `electron`) resolve via `FLATPAK_ID` suffix, `-jar`/`-m`, `/app/libexec/<app>/`, `node_modules/.bin/<tool>`, or parent dir for generic stems (`server`, `index`, `main`, `app`, `cli`, `run`, `start`, `entry`).' \
'' \
'### Frontend (`web/src/`, Vite SPA)' \
'' \
'    main.tsx ─► App.tsx (WS_URL = '\''ws://localhost:8080'\'')' \
'     ├── useNetworkTelemetry      (WS client + 2s reconnect + manual reconnectNow, 80ms ticker, 3s decay,' \
'     │    │                        2.5s rate expiry, 50-event ring + 200-cap pause buffer, traffic share,' \
'     │    │                        solo/mute process filters, host/VPN pin override, 10m history ring,' \
'     │    │                        coordinate trunking, Top Talkers, inspect/focus)' \
'     │    ├── Slot 0: TelemetryHeader      (Analyze mode only; segmented toggle, solo/mute, reconnect banner)' \
'     │    ├── Slot 1: .nm-middle-row' \
'     │    │    ├── .nm-globe-pane          (NetworkGlobe ALWAYS mounted; custom Three.js arcs + corner badge' \
'     │    │    │                            + DisplayPill with ambient clock & [F] fullscreen in Display mode)' \
'     │    │    └── TelemetryInspectDrawer  (Analyze mode only; INSPECTOR | SUMMARY tabs, 380px ↔ 540px' \
'     │    │                                 expandable reader, AiFormattedText, local Ollama triage)' \
'     │    └── Slot 2: TelemetryStreamDock  (Analyze mode only; sticky table, pause/resume, [L] collapse)' \
'     ├── styles/netmon.css        (Cyber-NOC design system tokens, tabular-nums, scrollbars, animations)' \
'     └── utils/ollamaClient.ts    (On-demand streaming client for local Ollama /api/chat)' \
'' \
'- **Frontend I/O:** Inbound WebSocket `ws://localhost:8080`; runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`; optional on-demand `POST http://127.0.0.1:11434/api/chat` to local Ollama (`OLLAMA_ORIGINS` required for browser origin). Persists only UI preferences `localStorage["netmon.ollamaModel"]` and `localStorage["netmon.hostOverride"]` (no telemetry persistence).' \
'' \
'## 2. Public Interfaces & Protocol Contracts' \
'' \
'### WebSocket & Unix Domain Socket JSON Frames (`ws://0.0.0.0:8080` & `unix:///run/netmon/netmon.sock`)' \
'WebSocket sends text frames; the Unix Domain Socket sends identical compact UTF-8 JSON delimited by `\n` (NDJSON). All timestamps are ISO-8601 UTC with ms (`Qt::ISODateWithMs`). Canonical socket key: `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`). Inbound lines/frames emit `TelemetryServer::messageReceived` (no inbound control commands are handled yet).' \
'' \
'| `type` | Key fields | Trigger / Notes |' \
'|---|---|---|' \
'| `host_info` | `publicIp`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `isValid` | On origin change & unicast replayed on `clientSessionOpened` |' \
'| `connection_open` | `key`, `localIp`, `localPort`, `destIp`, `destPort`, `process`, `rawProcess`, `cmdline`, `pid`, `state`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `bytesSent`, `bytesReceived` | New `ESTABLISHED`/`SYN_SENT` public TCP socket; `cmdline` capped at 240 chars; active buffer replayed unicast on connect |' \
'| `traffic_update` | `samples: [{ key, bytesSent, bytesReceived, bytesPerSec }]` | Emitted only when `tcpi_bytes_acked` or `tcpi_bytes_received` advances; suppressed if `clientCount() == 0` |' \
'| `connection_close` | `key` | Socket absent from latest scan |' \
'| `heartbeat` | `timestamp` | Every 5000ms while `clientCount() > 0` |' \
'' \
'### Key C++ APIs (`daemon/netmon-daemon/src/`)' \
'- `ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr)`: `start()`, `stop()`, statics `normalizeAddress()`, `isPublicRoutable()`, `deriveProcessName()`.' \
'- `GeoResolver(cityDbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb", asnDbPath = "/usr/share/GeoIP/GeoLite2-ASN.mmdb")`: `isLoaded()`, `isAsnLoaded()`, `lookup(ip) const`. City & ASN degrade independently.' \
'- `HostOriginResolver(const GeoResolver &, int refreshIntervalMs = 60000, QObject *parent = nullptr)`: `start()`, `stop()`, `refreshNow()`, `currentOrigin()`. Note: `probeEndpoint(int)` is declared in `.h` but unimplemented.' \
'- `TelemetryServer(quint16 port = 8080, const QString &localSocketPath = QString(), QObject *parent = nullptr)` (+ 2-arg `(port, parent)` overload): `setLocalSocketPath()`, `localSocketPath()`, `isLocalListening()`, `start()`, `stop()`, `broadcast(QJsonObject|QString)`, `port()`, `clientCount()` (WS + local), `webSocketClientCount()`, `localClientCount()`, `sendToClient()`.' \
'- `CliTelemetryModel` (`src/cli/CliTelemetryModel.h`): `applyMessage()`, `expireStaleRates()`, `sortedSockets()`, `computeTopTalkers()`, `buildAiSnapshot()`, `classifyPort()`, `formatTailLine()`.' \
'' \
'### Key TypeScript Contracts & Controls (`web/src/`)' \
'- `types/telemetry.ts`: `AppMode` (`'\''analyze'\'' | '\''display'\''`), `TelemetryMessage` union, `TrackedConnection`, `GlobeArc`, `GlobePoint`, `HostInfoEvent`, `InspectionSelection`, `CameraFocusTarget`.' \
'- `useNetworkTelemetry({ wsUrl?, hostLat?, hostLng? })`: URL `?mode=display` starts in Display mode; hotkeys `D` (Display), `A` (Analyze), `Space` (toggle), `Esc` (close drawer), `L` (collapse/expand stream dock in `TelemetryStreamDock`), `F` (fullscreen toggle in `DisplayPill`). All hotkeys ignored inside `<input>`/`<textarea>`. Exposes `mutedProcesses` (`toggleMuteProcess`, `clearMutedProcesses`), `isStreamPaused` (`toggleStreamPaused`, `pausedBufferedCount`), `hostOverride` (`setHostOverride`), `historyEvents` (10m / 300-cap ring), `topTalkers`, `reconnectNow`, and `connections`.' \
'- `utils/telemetryModel.ts`:' \
'  - Thermal share formula: if `totalBytesPerSec > 0`, `0.8 * rateShare + 0.2 * byteShare`; else cumulative share; else `1 / totalSocketCount`. Tiers: `<5%` cyan, `5–20%` amber, `>20%` rose/white. Denominator spans all sockets (including solo-filtered and muted processes).' \
'  - Trunking groups sockets by `lat.toFixed(3),lng.toFixed(3)` (~110 m). Default `isTrunked = true`.' \
'  - `classifyPort(port)`: flags notable/non-standard TCP egress ports (`:6881–6889`/`:51413` `[P2P]`, `:8000/:8080/:8443/:8888` `[ALT-HTTP]`, `:21/:22/:23/:1080/:3128/:3389/:5900/:6667/:9050`).' \
'  - `computeTopTalkers(connections, limit = 5)`: ranks Top Processes & Top ASNs by weighted traffic share.' \
'  - `appendHistoryEvent()`, `detectBeaconingAndBursts()`, `buildTelemetryAiSnapshot()`, `buildSnapshotPrompt()`, `buildSocketExplainPrompt()`, `formatSnapshotForClipboard()`: 10-minute rolling history (`HISTORY_WINDOW_MS`, `MAX_HISTORY_RECORDS`), deterministic heuristic flagging (`beaconing`, `burst`, `port`, `upload-heavy`, `unattributed`, `high-share`), and ~400–700 token snapshots for local LLM triage.' \
'- `utils/ollamaClient.ts`: `streamOllamaChat()` (`DEFAULT_OLLAMA_URL = '\''http://127.0.0.1:11434'\''`, `DEFAULT_OLLAMA_MODEL = '\''qwen3:1.7b'\''`, `think: false`, `num_ctx: 2048`, `keep_alive: '\''2m'\''`, `OllamaAbortError`).' \
'- `components/AiFormattedText.tsx`: XSS-safe JSX renderer for streamed LLM output (headings, lists, bold, inline code, ASN/IP:port token highlighting; never uses `dangerouslySetInnerHTML`).' \
'' \
'## 3. Critical Invariants, Ownership, Concurrency & Workarounds' \
'' \
'- **Single-threaded daemon (no mutexes):** `TelemetryServer::m_clients`, `TelemetryServer::m_localClients`, `ConnectionMonitor::m_activeConnections`, etc., are unguarded; all signals/timers must stay on the `QCoreApplication` thread.' \
'- **Destruction order:** `GeoResolver` must outlive `HostOriginResolver` (declared earlier in `main.cpp`). `GeoResolver` deletes copy/move to prevent double `MMDB_close()`.' \
'- **Signal teardown:** `TelemetryServer::stop()` moves `m_clients` and `m_localClients` out via `std::exchange` and calls `disconnect()` before `close()`/`abort()`/`deleteLater()` to stop re-entrant mutation. In `netmon-cli`, `socket.isOpen()` guards `drainSocket()` and `socket.blockSignals(true)` precedes `abort()` on `SIGINT`/`SIGTERM`.' \
'- **Unix socket startup & permissions:** `TelemetryServer::startLocalServer()` probes any existing socket before calling `QLocalServer::removeServer()`, binds with `QLocalServer::WorldAccessOption` so local users can run `netmon-cli` when `netmon-daemon-fc` runs under `DynamicUser=yes`, and logs a non-fatal warning on unprivileged manual runs without `/run/netmon` write access (passing `--socket none` disables it explicitly).' \
'- **QJsonValue signedness:** Cast `quint32`/`quint64` (`asn`, `bytesSent`, `bytesReceived`) to `qint64` when building `QJsonObject`.' \
'- **POSIX & kernel workarounds (`ConnectionMonitor.cpp`):**' \
'  - Uses POSIX `::opendir`/`::readdir`/`::readlinkat` for `/proc/<pid>/fd/*`; Qt `QDir::Files`/`symLinkTarget()` mishandle virtual socket symlinks across UIDs.' \
'  - Defines `kTcpEstablished = 1`, `kTcpSynSent = 2` locally to avoid `<netinet/tcp.h>` vs `<linux/tcp.h>` conflicts.' \
'  - Copies `tcp_info` with `std::memcpy` bounded by `min(sizeof(info), RTA_PAYLOAD(attr))` + `offsetof` guards for older/shorter kernel structs.' \
'  - `FdGuard` RAII closes Netlink socket fds. Only `AF_INET` Netlink failure triggers `/proc/net/tcp{,6}` fallback (`AF_INET6` failure alone is tolerated). Fallback emits zero byte counters and no `traffic_update`.' \
'  - `/proc/net/tcp{,6}` parses little-endian 32-bit hex words (x86 layout).' \
'  - Public-route filter drops loopback, link-local, multicast, broadcast, `0.0.0.0/8`, RFC 1918, `100.64.0.0/10`, and non-`2000::/3` or `2001:db8::/32` IPv6. `::ffff:x.x.x.x` is normalized to IPv4.' \
'- **Null Island exclusion:** Both `GeoResolver::lookup()` and `deriveGlobeTelemetry()` reject `(0, 0)` coordinates.' \
'- **`HostOriginResolver` caveat:** Tracks active outbound/VPN exit IP via `ipinfo.io/json`; on `ipinfo.io/json` failure, falls back to hardcoded IP `149.88.105.95` via local `GeoResolver`.' \
'- **Stable WebGL mount (`App.tsx`):** `NetworkGlobe` remains mounted inside `.nm-globe-pane` (child 0 of Slot 1 `.nm-middle-row`) across mode switches and drawer open/close/resize (`380px ↔ 540px`) or React tears down the WebGL context. Its init `useEffect` intentionally runs once (`[]` deps); prop refs sync via `useEffect`.' \
'- **Custom Three.js arcs (`NetworkGlobe.tsx`):** Built-in `globe.gl` `arcsData([])` is disabled. Group `netmon-tilted-arcs` renders `CubicBezierCurve3` + `TubeGeometry` (`44×8`) with vertex-color gradients and `Raycaster` hover/click inspection (`escapeHtml()` required before `dangerouslySetInnerHTML`). Parallel arcs sharing `lat.toFixed(2),lng.toFixed(2)` sort by `arc.key`, step altitude, and tilt outward proportionally less with height (tallest arc strictly `0°`; max tilt `28°`/`38°`/`52°`). `buildTiltedCurve()` multiplies radial lift by `4/3` (compensating for cubic Bézier midpoint `0.75 * h`), adapts endpoint lerp (`0.06–0.28` by chord midpoint ratio), allows up to `2.80 * R` height, and enforces `>= 1.035 * R` across 7 sampled points so near-antipodal arcs never clip the globe.' \
'- **Render throttling:** Structural changes rebuild meshes; steady ticks update material opacity, vertex colors, and tooltips in-place at `120ms`. `labelsData` (Analyze only) and `ringsData` are gated by serialized key refs. `ResizeObserver` keeps canvas sized on dock or drawer toggle/resize.' \
'- **Display sweep:** Runs in `requestAnimationFrame` outside React state (`26s` period, `dt <= 0.1s`, longitude delta clamped `±90°`); yields on drag/wheel and resumes after `4.5s` idle.' \
'- **Vite interop, HMR & React Compiler lint:** `NetworkGlobe` handles `Globe.default || Globe` and call-vs-`new` instantiation. Keep hook call order unchanged in `useNetworkTelemetry.ts` (HMR mismatch needs `Ctrl+Shift+R`). Unmount clears `ws.onclose = null` before `ws.close()`, and `useNetworkTelemetry` avoids synchronous `setState` inside the mount `useEffect` (initial `status` is `'\''connecting'\''`; `reconnectNow()` sets `'\''connecting'\''` on retries) so `oxlint` reports 0 warnings.' \
'' \
'## 4. Build, Test, Run & Configuration' \
'' \
'### Fedora 44+ Dependencies' \
'`sudo dnf install qt6-qtbase-devel qt6-qtwebsockets-devel libmaxminddb-devel geolite2-city geolite2-asn cmake ninja-build gcc-c++ ollama`' \
'' \
'### Daemon & CLI (`daemon/netmon-daemon/`)' \
'- Build: `cmake -B build -G Ninja && cmake --build build` (`CMakeLists.txt` auto-symlinks `build/compile_commands.json` -> daemon root for `clangd`).' \
'- Test: `ctest --test-dir build --output-on-failure` (`ConnectionMonitorTest`, `GeoAndServerTest`, `CliModelTest`).' \
'- Install & Run: `sudo cmake --install build --prefix /usr/local` installs both `netmon-daemon-fc` and `netmon-cli`; `systemctl enable --now netmon-daemon-fc.service` binds `ws://0.0.0.0:8080` and `unix:///run/netmon/netmon.sock` (`RuntimeDirectory=netmon`). For unprivileged local testing, pass `--socket /tmp/netmon.sock` (or `--socket none`). Check port conflicts with `ss -tulpn | grep 8080`.' \
'- CLI usage: `netmon-cli status`, `netmon-cli tail`, `netmon-cli top`, `netmon-cli snapshot --pretty | jq .` (respects `--socket` and `$NETMON_SOCKET`).' \
'' \
'### Frontend (`web/`)' \
'- Dev: `npm run dev` (Vite `^8.4.5`, React `^19.3.1`, TS `~7.1.2`, `globe.gl` `^2.46.2`, `three` `^0.188.0`).' \
'- Build / Lint / Test / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint` — 0 warnings/errors), `npm test` (`vitest run --run` — 23 tests across 3 suites), `npm run preview`.' \
'' \
'### Key Config Files' \
'- `network-monitor.code-workspace` — multi-root VS Code workspace (`cmake.sourceDirectory`, `typescript.tsdk`).' \
'- `daemon/netmon-daemon/CMakeLists.txt`, `daemon/netmon-daemon/systemd/netmon-daemon-fc.service`.' \
'- `web/package.json`, `web/index.html` (Google Fonts: `Space Grotesk`, `Inter`, `JetBrains Mono`), `web/vite.config.ts`, `web/tsconfig.json`, `web/tsconfig.app.json` (`es2023`, `verbatimModuleSyntax`, `noUnusedLocals`, `noUnusedParameters`, `erasableSyntaxOnly`, `allowImportingTsExtensions`), `web/tsconfig.node.json`.' \
'- `ROADMAP.md` & `AI_ARCHITECTURE.md` — keep synced when shipping milestones.' \
> "${REPO_DIR}/AI_ARCHITECTURE.md"

# ---------------------------------------------------------------------------
# 3. README.md
# ---------------------------------------------------------------------------
printf '%s\n' \
'# Network Monitor' \
'' \
'**Network Monitor** is a dual-mode real-time network telemetry visualizer and CLI suite for **Fedora 44+ Linux**. It pairs a headless C++20 / Qt6 daemon (`netmon-daemon-fc`)—capturing live dual-stack TCP sockets, kernel `tcp_info` throughput, process command lines, and MaxMind GeoIP/ASN metadata—with a local Unix Domain Socket CLI (`netmon-cli`), a React + TypeScript + WebGL (`globe.gl` / Three.js) Cyber-NOC frontend, and optional local AI triage via **Ollama**.' \
'' \
'![Network Monitor 3D Globe](./netmon-daemon.png)' \
'' \
'---' \
'' \
'## Quick Start: Install & Run' \
'' \
'### 1. Install Fedora Dependencies' \
'' \
"${FENCE}bash" \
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
"${FENCE}" \
'' \
'### 2. Build, Install & Start the Daemon (`netmon-daemon-fc` & `netmon-cli`)' \
'' \
"${FENCE}bash" \
'cd daemon/netmon-daemon' \
'cmake -B build -G Ninja' \
'cmake --build build' \
"${FENCE}" \
'' \
'**Option A — Run as a hardened `systemd` service (recommended):**' \
'' \
"${FENCE}bash" \
'sudo cmake --install build --prefix /usr/local' \
'sudo restorecon -v /usr/local/bin/netmon-daemon-fc /usr/local/bin/netmon-cli' \
'sudo install -m 0644 systemd/netmon-daemon-fc.service /etc/systemd/system/netmon-daemon-fc.service' \
'sudo systemctl daemon-reload' \
'sudo systemctl enable --now netmon-daemon-fc.service' \
"${FENCE}" \
'' \
'Check service status and logs:' \
'' \
"${FENCE}bash" \
'systemctl status netmon-daemon-fc.service --no-pager' \
'journalctl -u netmon-daemon-fc.service -n 20 --no-pager' \
"${FENCE}" \
'' \
'**Option B — Run directly in a terminal (for local testing):**' \
'' \
"${FENCE}bash" \
'./build/netmon-daemon-fc --socket /tmp/netmon.sock' \
"${FENCE}" \
'' \
'*(Note: running unprivileged without `systemd` capabilities only attributes processes owned by your user; other users'\'' PIDs appear as `unknown`, and `/run/netmon/netmon.sock` requires `systemd` or a writable `--socket` path.)*' \
'' \
'### 3. Use the Terminal CLI (`netmon-cli`)' \
'' \
'Once `netmon-daemon-fc.service` is running, `netmon-cli` connects to `/run/netmon/netmon.sock` (override via `--socket <path>` or `NETMON_SOCKET`):' \
'' \
"${FENCE}bash" \
'# One-line status readout (great for Waybar / tmux / i3 bars)' \
'netmon-cli status' \
'' \
'# Stream live outbound socket opens (supports --process <name>, --closes, --json)' \
'netmon-cli tail' \
'' \
'# Live interactive terminal dashboard (processes, sockets, rates, ASNs)' \
'netmon-cli top' \
'' \
'# Export the pre-aggregated TelemetryAiSnapshot JSON (pipeable to jq)' \
'netmon-cli snapshot --pretty | jq .' \
"${FENCE}" \
'' \
'### 4. Start the Web UI' \
'' \
"${FENCE}bash" \
'cd web' \
'npm install' \
'npm run dev' \
"${FENCE}" \
'' \
'Open **`http://localhost:5173`** in your browser:' \
'- **Analyze Mode (default):** `http://localhost:5173`' \
'- **Display / Kiosk Mode:** `http://localhost:5173/?mode=display`' \
'' \
'### 5. Optional: Local AI Telemetry Triage (Ollama)' \
'' \
'For privacy-preserving on-device triage (`AI ANALYST` in `SUMMARY` and `EXPLAIN` on individual socket cards), install Fedora'\''s native Ollama package and pull a compact CPU-friendly model (e.g., `qwen3:1.7b`, ~1.4 GB):' \
'' \
"${FENCE}bash" \
'sudo dnf install -y ollama' \
'sudo systemctl enable --now ollama' \
'ollama pull qwen3:1.7b' \
"${FENCE}" \
'' \
'Allow browser requests from the local Vite UI to `127.0.0.1:11434`:' \
'' \
"${FENCE}bash" \
'sudo systemctl edit ollama' \
"${FENCE}" \
'' \
'Add these lines, save, and run `sudo systemctl restart ollama`:' \
'' \
"${FENCE}ini" \
'[Service]' \
'Environment="OLLAMA_ORIGINS=http://localhost:5173,http://127.0.0.1:5173,http://localhost:4173"' \
"${FENCE}" \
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
'Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, ambient top-right local clock + `[F]` fullscreen toggle, and the minimalist frosted status pill (auto-fades after 4s of inactivity).' \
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
'| **`HOST:` Pin Override** | Click `HOST:` in the top bar (or pass `?hostLat=...&hostLng=...&hostCity=...`) to pin your physical city while keeping your active VPN exit visible |' \
'| **`SUMMARY` & `AI ANALYST`** | Open the Top 5 Processes / Top 5 ASNs panel, 10m rolling beaconing/burst detection, clickable heuristic anomaly flags (`BEACON`, `BURST`, `UPLOAD >2× DOWN`, `UNATTRIBUTED PID`, notable ports like `:6881 [P2P]` / `:8080 [ALT-HTTP]`), expandable `⤢ EXPAND` reader (`380px ↔ 540px`), local Ollama streaming triage (`ANALYZE SNAPSHOT` / `EXPLAIN`), and `COPY` / `COPY PROMPT` buttons |' \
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
"${FENCE}text" \
'Linux Kernel (NETLINK_SOCK_DIAG + tcp_info / /proc/<pid>/*)' \
'   │' \
'   ▼' \
'netmon-daemon-fc (C++20 / Qt6 single-threaded event loop)' \
'   ├── GeoResolver         (RAII mmap: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)' \
'   ├── HostOriginResolver  (60s ipinfo.io/json exit probe -> GeoResolver fallback)' \
'   ├── ConnectionMonitor   (IPv4/IPv6 Netlink + /proc fallback + ::opendir/::readlinkat)' \
'   ├── SystemdNotifier     (POSIX $NOTIFY_SOCKET: READY=1, WATCHDOG=1, STOPPING=1)' \
'   └── TelemetryServer     (ws://0.0.0.0:8080 + unix:///run/netmon/netmon.sock + replay)' \
'   │' \
'   ├──► Unix Domain Socket NDJSON ──► netmon-cli (top | tail | snapshot | status)' \
'   │' \
'   └──► WebSocket JSON ──► React 19 + TypeScript SPA (web/)' \
'         ├── useNetworkTelemetry (reconnect, 3s decay, 2.5s rate expiry, trunking, solo/mute, freeze buffer)' \
'         ├── NetworkGlobe        (globe.gl + custom Three.js tilted TubeGeometry arcs & Display sweep)' \
'         ├── TelemetryOverlay    (TelemetryHeader, TelemetryInspectDrawer, TelemetryStreamDock, DisplayPill)' \
'         └── Local AI Triage     (telemetryModel.ts heuristics + ollamaClient.ts streaming + AiFormattedText)' \
"${FENCE}" \
'' \
"${FENCE}text" \
'network-monitor/' \
'├── daemon/netmon-daemon/       # C++20 / Qt6 daemon, CLI & CTest suites' \
'│   ├── src/                    # Daemon implementation & headers' \
'│   │   └── cli/                # netmon-cli & CliTelemetryModel' \
'│   ├── tests/                  # QtTest suites (ConnectionMonitorTest, GeoAndServerTest, CliModelTest)' \
'│   ├── systemd/                # Hardened netmon-daemon-fc.service unit' \
'│   └── scripts/                # Numbered reproducible build/update scripts' \
'├── web/                        # Vite + React + TypeScript + globe.gl SPA' \
'│   ├── src/' \
'│   │   ├── components/         # NetworkGlobe.tsx, TelemetryOverlay.tsx, AiFormattedText.tsx' \
'│   │   ├── hooks/              # useNetworkTelemetry.ts' \
'│   │   ├── styles/             # netmon.css (Cyber-NOC design system tokens)' \
'│   │   ├── types/              # telemetry.ts' \
'│   │   └── utils/              # telemetryModel.ts, telemetryModel.test.ts, telemetryTriage.test.ts, ollamaClient.ts, ollamaClient.test.ts' \
'│   └── scripts/                # Numbered frontend generation scripts' \
'├── docs/                       # Architectural RFCs (DAEMON_EVOLUTION.md)' \
'├── scripts/                    # Root roadmap & documentation scripts' \
'├── ROADMAP.md                  # Project milestones' \
'├── AI_ARCHITECTURE.md          # Architectural & invariant reference' \
'├── *.png                       # README screenshots' \
'└── demo.gif                    # Demo animation' \
"${FENCE}" \
'' \
'---' \
'' \
'## Daemon Configuration & `systemd` Details' \
'' \
'### CLI Flags (`netmon-daemon-fc`)' \
'' \
"${FENCE}text" \
'netmon-daemon-fc [options]' \
'  -p, --port <port>       WebSocket server listen port (1-65535, default: 8080)' \
'  -i, --interval <ms>     Socket scan interval in ms (100-60000, default: 1000)' \
'  -s, --socket <path>     Unix Domain Socket path ("none" to disable, default: /run/netmon/netmon.sock)' \
'      --city-db <path>    Path to GeoLite2-City.mmdb (default: /usr/share/GeoIP/GeoLite2-City.mmdb)' \
'      --asn-db <path>     Path to GeoLite2-ASN.mmdb  (default: /usr/share/GeoIP/GeoLite2-ASN.mmdb)' \
'  -h, --help              Show CLI help' \
'  -v, --version           Show version' \
"${FENCE}" \
'' \
'To customize flags under `systemd`, create `/etc/sysconfig/netmon-daemon-fc`:' \
'' \
"${FENCE}ini" \
'NETMON_OPTS="--port 8080 --interval 500"' \
"${FENCE}" \
'' \
'Then restart the service:' \
'' \
"${FENCE}bash" \
'sudo systemctl restart netmon-daemon-fc.service' \
"${FENCE}" \
'' \
'### `systemd` Hardening Model' \
'' \
'`systemd/netmon-daemon-fc.service` runs as a non-root dynamic UID (`DynamicUser=yes`) with `Type=notify`, `WatchdogSec=30s`, `RuntimeDirectory=netmon` (`/run/netmon`), `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, and scoped ambient capabilities:' \
'- `CAP_NET_ADMIN` — kernel Netlink diagnostics' \
'- `CAP_SYS_PTRACE` & `CAP_DAC_READ_SEARCH` — cross-UID `/proc/<pid>/fd`, `cmdline`, and `environ` attribution so desktop apps (`chrome`, `firefox`, Flatpak `stremio`, `code`) resolve without running the daemon as `root`.' \
'' \
'### Remote LAN Viewing (`firewalld`)' \
'' \
'Local browser access (`ws://localhost:8080`) requires no firewall changes. To view telemetry from another machine on your LAN, open port `8080/tcp` and build/serve the frontend with your host IP:' \
'' \
"${FENCE}bash" \
'sudo firewall-cmd --add-port=8080/tcp --permanent' \
'sudo firewall-cmd --reload' \
"${FENCE}" \
'' \
'---' \
'' \
'## Telemetry Protocol (WebSocket & Unix Socket NDJSON)' \
'' \
'`netmon-daemon-fc` listens on `ws://0.0.0.0:8080` and `unix:///run/netmon/netmon.sock`, emitting UTC ISO-8601 JSON frames (line-delimited with `\n` on the Unix socket). Canonical socket keys use `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`).' \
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
"${FENCE}bash" \
'cd daemon/netmon-daemon' \
'cmake -B build -G Ninja' \
'cmake --build build' \
'ctest --test-dir build --output-on-failure' \
"${FENCE}" \
'' \
'Suites:' \
'- `ConnectionMonitorTest`: IPv4/IPv6 normalization, public-route filtering, smart process attribution, `/proc/net/tcp{,6}` fixture parsing, and socket reconciliation signals.' \
'- `GeoAndServerTest`: MaxMind missing-DB degradation, system `.mmdb` lookup, and `TelemetryServer` unicast/broadcast WebSocket + Unix Domain Socket session lifecycle.' \
'- `CliModelTest`: `netmon-cli` port classification, tail line formatting, NDJSON ingestion, weighted Top Talkers ranking, and `TelemetryAiSnapshot` generation.' \
'' \
'### Frontend (`Vitest` + `oxlint` + TypeScript)' \
'' \
"${FENCE}bash" \
'cd web' \
'npm test' \
'npm run lint' \
'npm run build' \
"${FENCE}" \
'' \
'---' \
'' \
'## MaxMind GeoIP Maintenance (`geoipupdate`)' \
'' \
'Fedora'\''s `geolite2-city` and `geolite2-asn` RPM packages update periodically, which can leave newly reassigned IP blocks showing `[Unknown ASN]` or outdated cities. For fresher `.mmdb` databases:' \
'' \
'1. Install `geoipupdate` and configure a free MaxMind account key in `/etc/GeoIP.conf`:' \
"   ${FENCE}bash" \
'   sudo dnf install -y geoipupdate' \
"   ${FENCE}" \
'2. Enable the weekly timer and restart `netmon-daemon-fc` to reload the memory-mapped databases:' \
"   ${FENCE}bash" \
'   sudo systemctl enable --now geoipupdate.timer' \
'   sudo systemctl restart netmon-daemon-fc.service' \
"   ${FENCE}" \
'' \
'---' \
'' \
'## Troubleshooting' \
'' \
'- **Port `8080` already in use:** Check existing listeners with `ss -tulpn | grep 8080`. Stop any manual `./netmon-daemon-fc` process before starting `netmon-daemon-fc.service`, or pass `--port <n>`.' \
'- **`netmon-cli` cannot connect to `/run/netmon/netmon.sock`:** Ensure `netmon-daemon-fc.service` is active (`systemctl status netmon-daemon-fc.service`). If running the daemon manually without `systemd`, start it with `--socket /tmp/netmon.sock` and pass `--socket /tmp/netmon.sock` (or `NETMON_SOCKET=/tmp/netmon.sock`) to `netmon-cli`.' \
'- **Browser or CLI shows `0 B/s` during web browsing:** `ConnectionMonitor` tracks `IPPROTO_TCP` sockets (`NETLINK_SOCK_DIAG`). Persistent idle HTTPS sockets sit at `0 B/s`, and HTTP/3 (QUIC) uses UDP. Note that `netmon-cli status` defaults to `--wait 300` ms (fast replay snapshot); pass `--wait 1100` to include a full 1s `traffic_update` sample. Verify live TCP throughput with:' \
"  ${FENCE}bash" \
'  curl -o /dev/null https://speed.cloudflare.com/__down?bytes=25000000' \
"  ${FENCE}" \
'- **Unexpected `HOST` location (e.g., VPN exit):** `HostOriginResolver` probes `https://ipinfo.io/json` every 60s, so `HOST` follows your active VPN exit IP; if `ipinfo.io` fails during startup, it temporarily falls back to a hardcoded IP (`149.88.105.95`) until the next successful 60s probe.' \
'- **`AI ANALYST` / `EXPLAIN` cannot reach Ollama:** Verify `systemctl is-active ollama`, confirm `qwen3:1.7b` (or your selected model) is pulled via `ollama list`, and ensure `OLLAMA_ORIGINS` is set for `http://localhost:5173`.' \
'- **Vite HMR React hook-order error:** Hard-refresh the browser tab with **`Ctrl + Shift + R`** after hook refactors.' \
'- **Process names show `unknown` when running manually:** Start the `systemd` unit (`netmon-daemon-fc.service`) so `CAP_SYS_PTRACE` and `CAP_DAC_READ_SEARCH` are active across UIDs.' \
> "${REPO_DIR}/README.md"

echo "Done syncing ROADMAP.md, AI_ARCHITECTURE.md, and README.md."