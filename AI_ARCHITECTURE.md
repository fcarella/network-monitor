# Network Monitor — AI Architecture Guide

Monorepo combining a headless **C++20 / Qt6 daemon** (`daemon/netmon-daemon/`), a local **Unix Domain Socket CLI (`netmon-cli`)**, and a **React 19 + TypeScript + `globe.gl`/Three.js SPA** (`web/`). Targets Fedora 44+ Linux only.

## 1. Module & Data Flow

### Backend (`daemon/netmon-daemon/src/`, single-threaded Qt event loop)

    main.cpp
     ├── GeoResolver          (RAII mmap wrapper: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)
     ├── TelemetryServer      (QWebSocketServer ws:// or wss:// on 0.0.0.0:8080
     │                         + QLocalServer NDJSON on unix:///run/netmon/netmon.sock)
     ├── StaticAssetServer    (optional HTTP/HTTPS SPA server for --web-root on --http-port,
     │                         default 8443 w/ TLS or 8081 plaintext; GET/HEAD only, canonical-path jailed)
     ├── HostOriginResolver   (60s HTTPS GET https://ipinfo.io/json -> GeoResolver fallback)
     │    └── hostOriginUpdated ──► TelemetryServer::broadcast(host_info)
     ├── ConnectionMonitor    (1000ms timer: NETLINK_SOCK_DIAG + tcp_info; /proc fallback)
     │    ├── outboundConnectionDetected ──► GeoResolver::lookup ──► broadcast(connection_open)
     │    ├── trafficUpdated             ──► broadcast(traffic_update batch)
     │    └── connectionClosed           ──► broadcast(connection_close)
     ├── EbpfMonitor          (CO-RE tracepoint/sock/inet_sock_set_state + bpf_ring_buffer + QSocketNotifier)
     │    └── socketEventDetected        ──► instant connection_open / close (deduped via activePackets)
     └── QTimer heartbeat     (5000ms; suppressed when clientCount() == 0) ──► broadcast(heartbeat)

    cli/main.cpp (netmon-cli)
     └── CliTelemetryModel    (QLocalSocket client -> /run/netmon/netmon.sock; --process/--min-rate -> set_filter)
          ├── top             (live ANSI dashboard: host, Top Processes, active sockets)
          ├── tail            (live stream of connection_open / close / --json lines)
          ├── snapshot        (pre-aggregated TelemetryAiSnapshot JSON to stdout)
          ├── status          (single-line Waybar / tmux / i3 readout)
          ├── daemon-status   (get_status control command, incl. ebpfActive / capture mode)
          ├── set-interval    (set_interval control command, 100-60000 ms)
          └── probe-origin    (probe_origin control command)

- **Daemon I/O:** Linux Netlink `NETLINK_SOCK_DIAG` (`AF_INET` + `AF_INET6`, `IPPROTO_TCP`, `INET_DIAG_INFO`); fallback `/proc/net/tcp` + `/proc/net/tcp6`; CO-RE eBPF `tracepoint/sock/inet_sock_set_state` + `BPF_MAP_TYPE_RINGBUF`; process attribution via POSIX `::opendir`/`::readdir`/`::readlinkat` on `/proc/<pid>/fd/*`, `/proc/<pid>/comm`, `/proc/<pid>/cmdline`, `/proc/<pid>/environ` (`FLATPAK_ID=`); HTTPS egress lookup (`ipinfo.io/json`); local MaxMind `.mmdb` mmap files; `QLocalServer` Unix socket (`/run/netmon/netmon.sock`, `WorldAccessOption`, `RuntimeDirectory=netmon`); optional PEM TLS (`wss://` / `https://`) + static SPA files (`--web-root`). No disk telemetry persistence.
- **Process attribution:** Native binaries keep `comm`. Generic runtimes (`node`, `python*`, `java`, `ruby`, `perl`, `bun`, `deno`, `sh`, `bash`, `electron`) resolve via `FLATPAK_ID` suffix, `-jar`/`-m`, `/app/libexec/<app>/`, `node_modules/.bin/<tool>`, or parent dir for generic stems (`server`, `index`, `main`, `app`, `cli`, `run`, `start`, `entry`).

### Frontend (`web/src/`, Vite SPA)

    main.tsx ─► App.tsx (resolveWsUrl(): ?ws= > Vite dev localhost:8080 > page scheme/host:?wsPort=8080)
     ├── useNetworkTelemetry      (WS client + 2s reconnect + manual reconnectNow, 80ms ticker, 3s decay,
     │    │                        2.5s rate expiry, 50-event ring + 200-cap pause buffer, traffic share,
     │    │                        solo/mute process filters, host/VPN pin override, 10m history ring,
     │    │                        coordinate trunking, Top Talkers, inspect/focus)
     │    ├── Slot 0: TelemetryHeader      (Analyze mode only; segmented toggle, DAEMON popover, solo/mute, reconnect banner)
     │    ├── Slot 1: .nm-middle-row
     │    │    ├── .nm-globe-pane          (NetworkGlobe ALWAYS mounted; custom Three.js arcs + dynamic eBPF/Netlink badge
     │    │    │                            + DisplayPill with ambient clock & [F] fullscreen in Display mode)
     │    │    └── TelemetryInspectDrawer  (Analyze mode only; INSPECTOR | SUMMARY tabs, 380px ↔ 540px
     │    │                                 expandable reader, AiFormattedText, local Ollama triage)
     │    └── Slot 2: TelemetryStreamDock  (Analyze mode only; sticky table, pause/resume, [L] collapse)
     ├── styles/netmon.css        (Cyber-NOC design system tokens, tabular-nums, scrollbars, animations)
     └── utils/ollamaClient.ts    (On-demand streaming client for local Ollama /api/chat)

- **Frontend I/O:** Inbound WebSocket (`ws://` or `wss://` via `resolveWsUrl()`); runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`; optional on-demand `POST http://127.0.0.1:11434/api/chat` to local Ollama (`OLLAMA_ORIGINS` required for browser origin). Persists only UI preferences `localStorage["netmon.ollamaModel"]` and `localStorage["netmon.hostOverride"]` (no telemetry persistence).

## 2. Public Interfaces & Protocol Contracts

### WebSocket & Unix Domain Socket JSON Frames (`ws(s)://0.0.0.0:8080` & `unix:///run/netmon/netmon.sock`)
WebSocket sends text frames; the Unix Domain Socket sends identical compact UTF-8 JSON delimited by `\n` (NDJSON). All timestamps are ISO-8601 UTC with ms (`Qt::ISODateWithMs`). Canonical socket key: `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`). Inbound JSON commands (`set_filter`, `clear_filter`, `set_interval`, `probe_origin`, `get_status`) emit `TelemetryServer::clientMessageReceived(clientId, peerAddress, message)` and receive unicast `command_ack` or `command_error` replies preserving any `requestId`.

| `type` | Key fields | Trigger / Notes |
|---|---|---|
| `host_info` | `publicIp`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `isValid` | On origin change & unicast replayed on `clientSessionOpened` |
| `connection_open` | `key`, `localIp`, `localPort`, `destIp`, `destPort`, `process`, `rawProcess`, `cmdline`, `pid`, `state`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `bytesSent`, `bytesReceived` | New `ESTABLISHED`/`SYN_SENT` public TCP socket; `cmdline` capped at 240 chars; filtered per client `ClientFilter::process`; active buffer replayed unicast on connect |
| `traffic_update` | `samples: [{ key, bytesSent, bytesReceived, bytesPerSec }]` | Emitted only when `tcpi_bytes_acked` or `tcpi_bytes_received` advances; filtered per client (`process` + `minBytesPerSec`); suppressed if `clientCount() == 0` |
| `connection_close` | `key` | Socket absent from latest scan or closed in eBPF; filtered per client `ClientFilter::process` (ignores `minBytesPerSec`) |
| `heartbeat` | `timestamp` | Every 5000ms while `clientCount() > 0` |
| `command_ack` | `cmd`, `requestId?`, `ok: true`, `result?` | Unicast reply to valid inbound control command (`get_status` includes `ebpfActive`, `tlsEnabled`, `httpPort`, `webRoot`) |
| `command_error` | `cmd?`, `requestId?`, `ok: false`, `error` | Unicast reply to malformed or invalid inbound control command |

### Key C++ APIs (`daemon/netmon-daemon/src/`)
- `ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr)`: `start()`, `stop()`, `scanIntervalMs()`, `setScanIntervalMs(int)` (clamped `100–60000` ms, reschedules active timer immediately), statics `normalizeAddress()`, `isPublicRoutable()`, `deriveProcessName()`.
- `EbpfMonitor(QObject *parent = nullptr)`: `start()`, `stop()`, `isRunning()`, `lastError()`, static `parseRawEvent(const netmon_sock_event &)`. Consumes `bpf/netmon_sock.bpf.c` via build-time `netmon_sock.skel.h`; gracefully returns `false` without `CAP_BPF`.
- `GeoResolver(cityDbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb", asnDbPath = "/usr/share/GeoIP/GeoLite2-ASN.mmdb")`: `isLoaded()`, `isAsnLoaded()`, `lookup(ip) const`. City & ASN degrade independently.
- `HostOriginResolver(const GeoResolver &, int refreshIntervalMs = 60000, QObject *parent = nullptr)`: `start()`, `stop()`, `refreshNow()`, `currentOrigin()`. Note: `probeEndpoint(int)` is declared in `.h` but unimplemented.
- `TelemetryServer(quint16 port = 8080, const QString &localSocketPath = QString(), QObject *parent = nullptr)` (+ 2-arg `(port, parent)` overload): `setLocalSocketPath()`, `localSocketPath()`, `setTlsConfig(const TlsConfig &)`, `isTlsEnabled()`, `wsScheme()`, `isLocalListening()`, `start()`, `stop()`, `broadcast(QJsonObject|QString)`, `setClientFilter()`, `clearClientFilter()`, `clientFilter()`, `matchesConnectionFilter()`, `clientIds()`, `port()`, `clientCount()` (WS + local), `webSocketClientCount()`, `localClientCount()`, `sendToClient()`, signals `clientMessageReceived` & `messageReceived`. Shares `TlsConfig::loadSslConfiguration()` (RSA/EC PEM, TLSv1.2+, fail-closed).
- `StaticAssetServer(QObject *parent = nullptr)`: `configure(port, webRoot, tlsConfig)`, `start()`, `stop()`, `isListening()`, `isTlsEnabled()`, `port()`, `webRoot()`, `scheme()`, static `mimeTypeForPath()`. Blocks `..`, `%2e%2e`, `\0`, `\\`, and escaping symlinks; 16 KiB header cap; 5s idle timeout; security headers (`nosniff`, `DENY`, `no-referrer`).
- `CliTelemetryModel` (`src/cli/CliTelemetryModel.h`): `applyMessage()`, `expireStaleRates()`, `sortedSockets()`, `computeTopTalkers()`, `buildAiSnapshot()`, `classifyPort()`, `formatTailLine()`.

### Key TypeScript Contracts & Controls (`web/src/`)
- `types/telemetry.ts`: `AppMode` (`'analyze' | 'display'`), `TelemetryMessage` union (incl. `CommandAckEvent`, `CommandErrorEvent`), `DaemonFilter`, `DaemonStatusResult`, `TrackedConnection`, `GlobeArc`, `GlobePoint`, `HostInfoEvent`, `InspectionSelection`, `CameraFocusTarget`.
- `useNetworkTelemetry({ wsUrl?, hostLat?, hostLng? })`: URL `?mode=display` starts in Display mode; auto-queries `get_status` on connect; hotkeys `D` (Display), `A` (Analyze), `Space` (toggle), `Esc` (close drawer), `L` (collapse/expand stream dock in `TelemetryStreamDock`), `F` (fullscreen toggle in `DisplayPill`). All hotkeys ignored inside `<input>`/`<textarea>`. Exposes `daemonStatus`, `daemonFeedback`, `refreshDaemonStatus`, `setDaemonScanInterval`, `triggerOriginProbe`, `setServerFilter`, `clearServerFilter`, `mutedProcesses` (`toggleMuteProcess`, `clearMutedProcesses`), `isStreamPaused` (`toggleStreamPaused`, `pausedBufferedCount`), `hostOverride` (`setHostOverride`), `historyEvents` (10m / 300-cap ring), `topTalkers`, `reconnectNow`, and `connections`.
- `utils/telemetryModel.ts`:
  - Thermal share formula: if `totalBytesPerSec > 0`, `0.8 * rateShare + 0.2 * byteShare`; else cumulative share; else `1 / totalSocketCount`. Tiers: `<5%` cyan, `5–20%` amber, `>20%` rose/white. Denominator spans all sockets (including solo-filtered and muted processes).
  - Trunking groups sockets by `lat.toFixed(3),lng.toFixed(3)` (~110 m). Default `isTrunked = true`.
  - `classifyPort(port)`: flags notable/non-standard TCP egress ports (`:6881–6889`/`:51413` `[P2P]`, `:8000/:8080/:8443/:8888` `[ALT-HTTP]`, `:21/:22/:23/:1080/:3128/:3389/:5900/:6667/:9050`).
  - `computeTopTalkers(connections, limit = 5)`: ranks Top Processes & Top ASNs by weighted traffic share.
  - `appendHistoryEvent()`, `detectBeaconingAndBursts()`, `buildTelemetryAiSnapshot()`, `buildSnapshotPrompt()`, `buildSocketExplainPrompt()`, `formatSnapshotForClipboard()`: 10-minute rolling history (`HISTORY_WINDOW_MS`, `MAX_HISTORY_RECORDS`), deterministic heuristic flagging (`beaconing`, `burst`, `port`, `upload-heavy`, `unattributed`, `high-share`), and ~400–700 token snapshots for local LLM triage.
- `utils/ollamaClient.ts`: `streamOllamaChat()` (`DEFAULT_OLLAMA_URL = 'http://127.0.0.1:11434'`, `DEFAULT_OLLAMA_MODEL = 'qwen3:1.7b'`, `think: false`, `num_ctx: 2048`, `keep_alive: '2m'`, `OllamaAbortError`).
- `components/AiFormattedText.tsx`: XSS-safe JSX renderer for streamed LLM output (headings, lists, bold, inline code, ASN/IP:port token highlighting; never uses `dangerouslySetInnerHTML`).

## 3. Critical Invariants, Ownership, Concurrency & Workarounds

- **Single-threaded daemon (no mutexes):** `TelemetryServer::m_clients`, `TelemetryServer::m_localClients`, `TelemetryServer::m_clientFilters`, `ConnectionMonitor::m_activeConnections`, etc., are unguarded; all signals/timers must stay on the `QCoreApplication` thread. `m_clientFilters` entries are removed on client disconnect and cleared in `stop()`.
- **Destruction order:** `GeoResolver` must outlive `HostOriginResolver` (declared earlier in `main.cpp`). `GeoResolver` deletes copy/move to prevent double `MMDB_close()`.
- **Signal teardown:** `TelemetryServer::stop()` moves `m_clients` and `m_localClients` out via `std::exchange` and calls `disconnect()` before `close()`/`abort()`/`deleteLater()` to stop re-entrant mutation. In `netmon-cli`, `socket.isOpen()` guards `drainSocket()` and `socket.blockSignals(true)` precedes `abort()` on `SIGINT`/`SIGTERM`.
- **eBPF ownership, softirq attribution & ephemeral port guard:** `bpf/netmon_sock.bpf.c` records `skaddr -> { pid, comm }` in `inflight_socks` during `TCP_SYN_SENT` (process context), suppresses ring-buffer emission when `ctx->sport == 0` (ephemeral port not yet assigned, avoiding `:0` ghost entries), carries the saved owner to `TCP_ESTABLISHED` (softirq), and deletes on `TCP_CLOSE`. In `EbpfMonitor`, destruction order is strictly `m_notifier -> m_ringBuf -> m_skel`. `CMakeLists.txt` compiles `vmlinux.h` with `-isystem` so clang 22 ignores forward-declaration warnings in generated kernel 7.3 BTF headers.
- **TLS fail-closed & Qt event-loop tests:** Passing only `--tls-cert` or only `--tls-key`, or unreadable/invalid PEM files, fails `start()` instead of falling back to plaintext. Single-threaded Qt tests for `StaticAssetServer` must use `QEventLoop` rather than blocking `waitForReadyRead()`/`waitForEncrypted()`.
- **Unix socket startup & permissions:** `TelemetryServer::startLocalServer()` probes any existing socket before calling `QLocalServer::removeServer()`, binds with `QLocalServer::WorldAccessOption` so local users can run `netmon-cli` when `netmon-daemon-fc` runs under `DynamicUser=yes`, and logs a non-fatal warning on unprivileged manual runs without `/run/netmon` write access (passing `--socket none` disables it explicitly).
- **QJsonValue signedness:** Cast `quint32`/`quint64` (`asn`, `bytesSent`, `bytesReceived`) to `qint64` when building `QJsonObject`.
- **POSIX & kernel workarounds (`ConnectionMonitor.cpp`):**
  - Uses POSIX `::opendir`/`::readdir`/`::readlinkat` for `/proc/<pid>/fd/*`; Qt `QDir::Files`/`symLinkTarget()` mishandle virtual socket symlinks across UIDs.
  - Defines `kTcpEstablished = 1`, `kTcpSynSent = 2` locally to avoid `<netinet/tcp.h>` vs `<linux/tcp.h>` conflicts.
  - Copies `tcp_info` with `std::memcpy` bounded by `min(sizeof(info), RTA_PAYLOAD(attr))` + `offsetof` guards for older/shorter kernel structs.
  - `FdGuard` RAII closes Netlink socket fds. Only `AF_INET` Netlink failure triggers `/proc/net/tcp{,6}` fallback (`AF_INET6` failure alone is tolerated). Fallback emits zero byte counters and no `traffic_update`.
  - `/proc/net/tcp{,6}` parses little-endian 32-bit hex words (x86 layout).
  - Public-route filter drops loopback, link-local, multicast, broadcast, `0.0.0.0/8`, RFC 1918, `100.64.0.0/10`, and non-`2000::/3` or `2001:db8::/32` IPv6. `::ffff:x.x.x.x` is normalized to IPv4.
- **Null Island exclusion:** Both `GeoResolver::lookup()` and `deriveGlobeTelemetry()` reject `(0, 0)` coordinates.
- **`HostOriginResolver` caveat:** Tracks active outbound/VPN exit IP via `ipinfo.io/json`; on `ipinfo.io/json` failure, falls back to hardcoded IP `149.88.105.95` via local `GeoResolver`.
- **Stable WebGL mount (`App.tsx`):** `NetworkGlobe` remains mounted inside `.nm-globe-pane` (child 0 of Slot 1 `.nm-middle-row`) across mode switches and drawer open/close/resize (`380px ↔ 540px`) or React tears down the WebGL context. Its init `useEffect` intentionally runs once (`[]` deps); prop refs sync via `useEffect`.
- **Custom Three.js arcs (`NetworkGlobe.tsx`):** Built-in `globe.gl` `arcsData([])` is disabled. Group `netmon-tilted-arcs` renders `CubicBezierCurve3` + `TubeGeometry` (`44×8`) with vertex-color gradients and `Raycaster` hover/click inspection (`escapeHtml()` required before `dangerouslySetInnerHTML`). Parallel arcs sharing `lat.toFixed(2),lng.toFixed(2)` sort by `arc.key`, step altitude, and tilt outward proportionally less with height (tallest arc strictly `0°`; max tilt `28°`/`38°`/`52°`). `buildTiltedCurve()` multiplies radial lift by `4/3` (compensating for cubic Bézier midpoint `0.75 * h`), adapts endpoint lerp (`0.06–0.28` by chord midpoint ratio), allows up to `2.80 * R` height, and enforces `>= 1.035 * R` across 7 sampled points so near-antipodal arcs never clip the globe.
- **Render throttling:** Structural changes rebuild meshes; steady ticks update material opacity, vertex colors, and tooltips in-place at `120ms`. `labelsData` (Analyze only) and `ringsData` are gated by serialized key refs. `ResizeObserver` keeps canvas sized on dock or drawer toggle/resize.
- **Display sweep:** Runs in `requestAnimationFrame` outside React state (`26s` period, `dt <= 0.1s`, longitude delta clamped `±90°`); yields on drag/wheel and resumes after `4.5s` idle.
- **Vite interop, HMR & React Compiler lint:** `NetworkGlobe` handles `Globe.default || Globe` and call-vs-`new` instantiation. Keep hook call order unchanged in `useNetworkTelemetry.ts` (HMR mismatch needs `Ctrl+Shift+R`). Unmount clears `ws.onclose = null` before `ws.close()`, and `useNetworkTelemetry` avoids synchronous `setState` inside the mount `useEffect` (initial `status` is `'connecting'`; `reconnectNow()` sets `'connecting'` on retries) so `oxlint` reports 0 warnings.

## 4. Build, Test, Run & Configuration

### Fedora 44+ Dependencies
`sudo dnf install qt6-qtbase-devel qt6-qtwebsockets-devel libmaxminddb-devel geolite2-city geolite2-asn libbpf-devel bpftool clang llvm elfutils-libelf-devel zlib-devel cmake ninja-build gcc-c++ ollama`

### Daemon & CLI (`daemon/netmon-daemon/`)
- Build: `cmake -B build -G Ninja && cmake --build build` (`CMakeLists.txt` auto-symlinks `build/compile_commands.json` -> daemon root for `clangd`).
- Test: `ctest --test-dir build --output-on-failure` (`ConnectionMonitorTest`, `GeoAndServerTest`, `CliModelTest`, `EbpfMonitorTest`, `TlsAndStaticServerTest`).
- Install & Run: `sudo cmake --install build --prefix /usr/local` installs both `netmon-daemon-fc` and `netmon-cli`; `systemctl enable --now netmon-daemon-fc.service` binds `ws://0.0.0.0:8080` (or `wss://` with `--tls-cert`/`--tls-key`) and `unix:///run/netmon/netmon.sock` (`RuntimeDirectory=netmon`), plus optional `--web-root <dir>` on `--http-port` (default `8443` w/ TLS, `8081` plaintext). For unprivileged local testing, pass `--socket /tmp/netmon.sock` (or `--socket none`) and `--no-ebpf` if desired. Check port conflicts with `ss -tulpn | grep 8080`.
- CLI usage: `netmon-cli status`, `netmon-cli tail [--process <name>] [--min-rate <B/s>]`, `netmon-cli top [--process <name>] [--min-rate <B/s>]`, `netmon-cli snapshot --pretty | jq .`, `netmon-cli daemon-status [--pretty]`, `netmon-cli set-interval <ms>`, `netmon-cli probe-origin` (respects `--socket` and `$NETMON_SOCKET`).

### Frontend (`web/`)
- Dev: `npm run dev` (Vite `^8.4.5`, React `^19.3.1`, TS `~7.1.2`, `globe.gl` `^2.46.2`, `three` `^0.188.0`).
- Build / Lint / Test / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint` — 0 warnings/errors), `npm test` (`vitest run --run` — 23 tests across 3 suites), `npm run preview`.

### Key Config Files
- `network-monitor.code-workspace` — multi-root VS Code workspace (`cmake.sourceDirectory`, `typescript.tsdk`).
- `daemon/netmon-daemon/CMakeLists.txt`, `daemon/netmon-daemon/systemd/netmon-daemon-fc.service`.
- `web/package.json`, `web/index.html` (Google Fonts: `Space Grotesk`, `Inter`, `JetBrains Mono`), `web/vite.config.ts`, `web/tsconfig.json`, `web/tsconfig.app.json` (`es2023`, `verbatimModuleSyntax`, `noUnusedLocals`, `noUnusedParameters`, `erasableSyntaxOnly`, `allowImportingTsExtensions`), `web/tsconfig.node.json`.
- `ROADMAP.md` & `AI_ARCHITECTURE.md` — keep synced when shipping milestones.
