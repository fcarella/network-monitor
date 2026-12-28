#!/usr/bin/env bash
set -euo pipefail

if [[ ! -f "AI_ARCHITECTURE.md" ]]; then
  echo "Error: Run from the repository root containing AI_ARCHITECTURE.md." >&2
  exit 1
fi

printf '%s\n' \
  '# Network Monitor — AI Architecture Guide' \
  '' \
  'Monorepo combining a headless **C++20 / Qt6 daemon** (`daemon/netmon-daemon/`) and a **React 19 + TypeScript + `globe.gl`/Three.js SPA** (`web/`). Targets Fedora 44+ Linux only.' \
  '' \
  '## 1. Module & Data Flow' \
  '' \
  '### Backend (`daemon/netmon-daemon/src/`, single-threaded Qt event loop)' \
  '' \
  '    main.cpp' \
  '     ├── GeoResolver          (RAII mmap wrapper: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)' \
  '     ├── TelemetryServer      (QWebSocketServer NonSecureMode on ws://0.0.0.0:8080)' \
  '     ├── HostOriginResolver   (60s HTTPS GET https://ipinfo.io/json -> GeoResolver fallback)' \
  '     │    └── hostOriginUpdated ──► TelemetryServer::broadcast(host_info)' \
  '     ├── ConnectionMonitor    (1000ms timer: NETLINK_SOCK_DIAG + tcp_info; /proc fallback)' \
  '     │    ├── outboundConnectionDetected ──► GeoResolver::lookup ──► broadcast(connection_open)' \
  '     │    ├── trafficUpdated             ──► broadcast(traffic_update batch)' \
  '     │    └── connectionClosed           ──► broadcast(connection_close)' \
  '     └── QTimer heartbeat     (5000ms; suppressed when clientCount() == 0) ──► broadcast(heartbeat)' \
  '' \
  '- **Daemon I/O:** Linux Netlink `NETLINK_SOCK_DIAG` (`AF_INET` + `AF_INET6`, `IPPROTO_TCP`, `INET_DIAG_INFO`); fallback `/proc/net/tcp` + `/proc/net/tcp6`; process attribution via POSIX `::opendir`/`::readdir`/`::readlinkat` on `/proc/<pid>/fd/*`, `/proc/<pid>/comm`, `/proc/<pid>/cmdline`, `/proc/<pid>/environ` (`FLATPAK_ID=`); HTTPS egress lookup (`ipinfo.io/json`); local MaxMind `.mmdb` mmap files. No disk persistence.' \
  '- **Process attribution:** Native binaries keep `comm`. Generic runtimes (`node`, `python*`, `java`, `ruby`, `perl`, `bun`, `deno`, `sh`, `bash`, `electron`) resolve via `FLATPAK_ID` suffix, `-jar`/`-m`, `/app/libexec/<app>/`, `node_modules/.bin/<tool>`, or parent dir for generic stems (`server`, `index`, `main`, `app`, `cli`, `run`, `start`, `entry`).' \
  '' \
  '### Frontend (`web/src/`, Vite SPA)' \
  '' \
  '    main.tsx ─► App.tsx (WS_URL = '\''ws://localhost:8080'\'')' \
  '     ├── useNetworkTelemetry      (WS client + 2s reconnect + manual reconnectNow, 80ms ticker, 3s decay,' \
  '     │    │                        2.5s rate expiry, 50-event ring + 200-cap pause buffer, traffic share,' \
  '     │    │                        solo/mute process filters, coordinate trunking, Top Talkers, inspect/focus)' \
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
  '- **Frontend I/O:** Inbound WebSocket `ws://localhost:8080`; runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`; optional on-demand `POST http://127.0.0.1:11434/api/chat` to local Ollama (`OLLAMA_ORIGINS` required for browser origin). Persists only `localStorage["netmon.ollamaModel"]` (no telemetry persistence).' \
  > "AI_ARCHITECTURE.md"

printf '%s\n' \
  '' \
  '## 2. Public Interfaces & Protocol Contracts' \
  '' \
  '### WebSocket JSON Frames (Daemon -> Browser, `ws://0.0.0.0:8080`)' \
  'All timestamps are ISO-8601 UTC with ms (`Qt::ISODateWithMs`). Canonical socket key: `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`). No inbound WS commands are handled yet (`TelemetryServer::messageReceived` is unused).' \
  '' \
  '| `type` | Key fields | Trigger / Notes |' \
  '|---|---|---|' \
  '| `host_info` | `publicIp`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `isValid` | On origin change & unicast replayed on `clientConnected` |' \
  '| `connection_open` | `key`, `localIp`, `localPort`, `destIp`, `destPort`, `process`, `rawProcess`, `cmdline`, `pid`, `state`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `bytesSent`, `bytesReceived` | New `ESTABLISHED`/`SYN_SENT` public TCP socket; `cmdline` capped at 240 chars; active buffer replayed unicast on connect |' \
  '| `traffic_update` | `samples: [{ key, bytesSent, bytesReceived, bytesPerSec }]` | Emitted only when `tcpi_bytes_acked` or `tcpi_bytes_received` advances; suppressed if 0 clients |' \
  '| `connection_close` | `key` | Socket absent from latest scan |' \
  '| `heartbeat` | `timestamp` | Every 5000ms while `clientCount() > 0` |' \
  '' \
  '### Key C++ APIs (`daemon/netmon-daemon/src/`)' \
  '- `ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr)`: `start()`, `stop()`, statics `normalizeAddress()`, `isPublicRoutable()`, `deriveProcessName()`.' \
  '- `GeoResolver(cityDbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb", asnDbPath = "/usr/share/GeoIP/GeoLite2-ASN.mmdb")`: `isLoaded()`, `isAsnLoaded()`, `lookup(ip) const`. City & ASN degrade independently.' \
  '- `HostOriginResolver(const GeoResolver &, int refreshIntervalMs = 60000, QObject *parent = nullptr)`: `start()`, `stop()`, `refreshNow()`, `currentOrigin()`. Note: `probeEndpoint(int)` is declared in `.h` but unimplemented.' \
  '- `TelemetryServer(quint16 port = 8080, QObject *parent = nullptr)`: `start()`, `stop()`, `broadcast(QJsonObject|QString)`, `port()`, `clientCount()`, `sendToClient()`.' \
  '' \
  '### Key TypeScript Contracts & Controls (`web/src/`)' \
  '- `types/telemetry.ts`: `AppMode` (`'\''analyze'\'' | '\''display'\''`), `TelemetryMessage` union, `TrackedConnection`, `GlobeArc`, `GlobePoint`, `HostInfoEvent`, `InspectionSelection`, `CameraFocusTarget`.' \
  '- `useNetworkTelemetry({ wsUrl?, hostLat?, hostLng? })`: URL `?mode=display` starts in Display mode; hotkeys `D` (Display), `A` (Analyze), `Space` (toggle), `Esc` (close drawer), `L` (collapse/expand stream dock in `TelemetryStreamDock`), `F` (fullscreen toggle in `DisplayPill`). All hotkeys ignored inside `<input>`/`<textarea>`. Exposes `mutedProcesses` (`toggleMuteProcess`, `clearMutedProcesses`), `isStreamPaused` (`toggleStreamPaused`, `pausedBufferedCount`), `topTalkers`, `reconnectNow`, and `connections`.' \
  '- `utils/telemetryModel.ts`:' \
  '  - Thermal share formula: if `totalBytesPerSec > 0`, `0.8 * rateShare + 0.2 * byteShare`; else cumulative share; else `1 / totalSocketCount`. Tiers: `<5%` cyan, `5–20%` amber, `>20%` rose/white. Denominator spans all sockets (including solo-filtered and muted processes).' \
  '  - Trunking groups sockets by `lat.toFixed(3),lng.toFixed(3)` (~110 m). Default `isTrunked = true`.' \
  '  - `classifyPort(port)`: flags notable/non-standard TCP egress ports (`:6881–6889`/`:51413` `[P2P]`, `:8000/:8080/:8443/:8888` `[ALT-HTTP]`, `:21/:22/:23/:1080/:3128/:3389/:5900/:6667/:9050`).' \
  '  - `computeTopTalkers(connections, limit = 5)`: ranks Top Processes & Top ASNs by weighted traffic share.' \
  '  - `buildTelemetryAiSnapshot()`, `buildSnapshotPrompt()`, `buildSocketExplainPrompt()`, `formatSnapshotForClipboard()`: deterministic heuristic flagging (`port`, `upload-heavy`, `unattributed`, `high-share`) + ~400–700 token snapshots for local LLM triage.' \
  '- `utils/ollamaClient.ts`: `streamOllamaChat()` (`DEFAULT_OLLAMA_URL = '\''http://127.0.0.1:11434'\''`, `DEFAULT_OLLAMA_MODEL = '\''qwen3:1.7b'\''`, `think: false`, `num_ctx: 2048`, `keep_alive: '\''2m'\''`, `OllamaAbortError`).' \
  '- `components/AiFormattedText.tsx`: XSS-safe JSX renderer for streamed LLM output (headings, lists, bold, inline code, ASN/IP:port token highlighting; never uses `dangerouslySetInnerHTML`).' \
  >> "AI_ARCHITECTURE.md"

printf '%s\n' \
  '' \
  '## 3. Critical Invariants, Ownership, Concurrency & Workarounds' \
  '' \
  '- **Single-threaded daemon (no mutexes):** `TelemetryServer::m_clients`, `ConnectionMonitor::m_activeConnections`, etc., are unguarded; all signals/timers must stay on the `QCoreApplication` thread.' \
  '- **Destruction order:** `GeoResolver` must outlive `HostOriginResolver` (declared earlier in `main.cpp`). `GeoResolver` deletes copy/move to prevent double `MMDB_close()`.' \
  '- **Signal teardown:** `TelemetryServer::stop()` calls `client->disconnect()` before `close()`/`deleteLater()` to stop re-entrant mutation of `m_clients`.' \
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
  >> "AI_ARCHITECTURE.md"

printf '%s\n' \
  '' \
  '## 4. Build, Test, Run & Configuration' \
  '' \
  '### Fedora 44+ Dependencies' \
  '`sudo dnf install qt6-qtbase-devel qt6-qtwebsockets-devel libmaxminddb-devel geolite2-city geolite2-asn cmake ninja-build gcc-c++ ollama`' \
  '' \
  '### Daemon (`daemon/netmon-daemon/`)' \
  '- Build: `cmake -B build -G Ninja && cmake --build build` (`CMakeLists.txt` auto-symlinks `build/compile_commands.json` -> daemon root for `clangd`).' \
  '- Test: `ctest --test-dir build --output-on-failure` (`ConnectionMonitorTest`, `GeoAndServerTest`).' \
  '- Run: `./build/netmon-daemon-fc` or `systemctl enable --now netmon-daemon-fc.service` (binds `0.0.0.0:8080`; check conflicts with `ss -tulpn | grep 8080`). Non-owned PIDs under `/proc/<pid>/fd` silently fail without privileges/capabilities (reports `unknown`).' \
  '' \
  '### Frontend (`web/`)' \
  '- Dev: `npm run dev` (Vite `^8.4.5`, React `^19.3.1`, TS `~7.1.2`, `globe.gl` `^2.46.2`, `three` `^0.188.0`).' \
  '- Build / Lint / Test / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint` — 0 warnings/errors), `npm test` (`vitest run --run`), `npm run preview`.' \
  '' \
  '### Key Config Files' \
  '- `network-monitor.code-workspace` — multi-root VS Code workspace (`cmake.sourceDirectory`, `typescript.tsdk`).' \
  '- `daemon/netmon-daemon/CMakeLists.txt`, `daemon/netmon-daemon/systemd/netmon-daemon-fc.service`.' \
  '- `web/package.json`, `web/index.html` (Google Fonts: `Space Grotesk`, `Inter`, `JetBrains Mono`), `web/vite.config.ts`, `web/tsconfig.json`, `web/tsconfig.app.json` (`es2023`, `verbatimModuleSyntax`, `noUnusedLocals`, `noUnusedParameters`, `erasableSyntaxOnly`, `allowImportingTsExtensions`), `web/tsconfig.node.json`.' \
  '- `ROADMAP.md` & `AI_ARCHITECTURE.md` — keep synced when shipping milestones.' \
  >> "AI_ARCHITECTURE.md"

echo "Updated AI_ARCHITECTURE.md"