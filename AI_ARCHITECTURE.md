# Network Monitor — AI Architecture Guide

Monorepo combining a headless **C++20 / Qt6 daemon** (`daemon/netmon-daemon/`) and a **React 19 + TypeScript + `globe.gl`/Three.js SPA** (`web/`). Targets Fedora 44+ Linux only.

## 1. Module & Data Flow

### Backend (`daemon/netmon-daemon/src/`, single-threaded Qt event loop)

    main.cpp
     ├── GeoResolver          (RAII mmap wrapper: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)
     ├── TelemetryServer      (QWebSocketServer NonSecureMode on ws://0.0.0.0:8080)
     ├── HostOriginResolver   (60s HTTPS GET https://ipinfo.io/json -> GeoResolver fallback)
     │    └── hostOriginUpdated ──► TelemetryServer::broadcast(host_info)
     ├── ConnectionMonitor    (1000ms timer: NETLINK_SOCK_DIAG + tcp_info; /proc fallback)
     │    ├── outboundConnectionDetected ──► GeoResolver::lookup ──► broadcast(connection_open)
     │    ├── trafficUpdated             ──► broadcast(traffic_update batch)
     │    └── connectionClosed           ──► broadcast(connection_close)
     └── QTimer heartbeat     (5000ms; suppressed when clientCount() == 0) ──► broadcast(heartbeat)

- **Daemon I/O:** Linux Netlink `NETLINK_SOCK_DIAG` (`AF_INET` + `AF_INET6`, `IPPROTO_TCP`, `INET_DIAG_INFO`); fallback `/proc/net/tcp` + `/proc/net/tcp6`; process attribution via `/proc/<pid>/fd/*`, `/proc/<pid>/comm`, `/proc/<pid>/cmdline`, `/proc/<pid>/environ` (`FLATPAK_ID=`); HTTPS egress lookup (`ipinfo.io/json`); local MaxMind `.mmdb` mmap files. No disk persistence.
- **Process attribution:** Native binaries keep `comm`. Generic runtimes (`node`, `python*`, `java`, `ruby`, `perl`, `bun`, `deno`, `sh`, `bash`, `electron`) resolve via `FLATPAK_ID` suffix, `-jar`/`-m`, `/app/libexec/<app>/`, `node_modules/.bin/<tool>`, or parent dir for generic stems (`server`, `index`, `main`, `app`, `cli`, `run`, `start`, `entry`).

### Frontend (`web/src/`, Vite SPA)

    main.tsx ─► App.tsx (wsUrl hardcoded to 'ws://localhost:8080')
     ├── useNetworkTelemetry  (WS client + 2s reconnect, 80ms ticker, 3s decay, 2.5s rate expiry,
     │    │                    50-event ring, traffic share, process filter, coordinate trunking)
     │    ├── Slot 0: TelemetryHeader      (Analyze mode only)
     │    ├── Slot 1: NetworkGlobe         (ALWAYS mounted at child index 1; custom Three.js arcs)
     │    │           + DisplayPill        (Display mode only)
     │    └── Slot 2: TelemetryStreamDock  (Analyze mode only; collapsible via [L], expanded default)

- **Frontend I/O:** Inbound WebSocket `ws://localhost:8080`; runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`. No local storage or persistence.

## 2. Public Interfaces & Protocol Contracts

### WebSocket JSON Frames (Daemon -> Browser, `ws://0.0.0.0:8080`)
All timestamps are ISO-8601 UTC with ms (`Qt::ISODateWithMs`). Canonical socket key: `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`). No inbound WS commands are handled yet (`TelemetryServer::messageReceived` is unused).

| `type` | Key fields | Trigger / Notes |
|---|---|---|
| `host_info` | `publicIp`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `isValid` | On origin change & replayed on `clientConnected` (currently broadcast to all clients) |
| `connection_open` | `key`, `localIp`, `localPort`, `destIp`, `destPort`, `process`, `rawProcess`, `cmdline`, `pid`, `state`, `latitude`, `longitude`, `city`, `country`, `asn`, `org`, `bytesSent`, `bytesReceived` | New `ESTABLISHED`/`SYN_SENT` public TCP socket; `cmdline` capped at 240 chars |
| `traffic_update` | `samples: [{ key, bytesSent, bytesReceived, bytesPerSec }]` | Emitted only when `tcpi_bytes_acked` or `tcpi_bytes_received` advances; suppressed if 0 clients |
| `connection_close` | `key` | Socket absent from latest scan |
| `heartbeat` | `timestamp` | Every 5000ms while `clientCount() > 0` |

### Key C++ APIs (`daemon/netmon-daemon/src/`)
- `ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr)`: `start()`, `stop()`, statics `normalizeAddress()`, `isPublicRoutable()`, `deriveProcessName()`.
- `GeoResolver(cityDbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb", asnDbPath = "/usr/share/GeoIP/GeoLite2-ASN.mmdb")`: `isLoaded()`, `isAsnLoaded()`, `lookup(ip) const`. City & ASN degrade independently.
- `HostOriginResolver(const GeoResolver &, int refreshIntervalMs = 60000, QObject *parent = nullptr)`: `start()`, `stop()`, `refreshNow()`, `currentOrigin()`. Note: `probeEndpoint(int)` is declared in `.h` but unimplemented.
- `TelemetryServer(quint16 port = 8080, QObject *parent = nullptr)`: `start()`, `stop()`, `broadcast(QJsonObject|QString)`, `port()`, `clientCount()`.

### Key TypeScript Contracts & Controls (`web/src/`)
- `types/telemetry.ts`: `AppMode` (`'analyze' | 'display'`), `TelemetryMessage` union, `TrackedConnection`, `GlobeArc`, `GlobePoint`.
- `useNetworkTelemetry({ wsUrl?, hostLat?, hostLng? })`: URL `?mode=display` starts in Display mode; hotkeys `D` (Display), `A` (Analyze), `Space` (toggle), `L` (collapse/expand stream dock in `TelemetryStreamDock`). All hotkeys ignored inside `<input>`/`<textarea>`.
- Thermal share formula: if `totalBytesPerSec > 0`, `0.8 * rateShare + 0.2 * byteShare`; else cumulative share; else `1 / totalSocketCount`. Tiers: `<5%` cyan, `5–20%` amber, `>20%` rose/white. Denominator spans all sockets (including filtered-out processes).
- Trunking groups sockets by `lat.toFixed(3),lng.toFixed(3)` (~110 m). Default `isTrunked = true`.

## 3. Critical Invariants, Ownership, Concurrency & Workarounds

- **Single-threaded daemon (no mutexes):** `TelemetryServer::m_clients`, `ConnectionMonitor::m_activeConnections`, etc., are unguarded; all signals/timers must stay on the `QCoreApplication` thread.
- **Destruction order:** `GeoResolver` must outlive `HostOriginResolver` (declared earlier in `main.cpp`). `GeoResolver` deletes copy/move to prevent double `MMDB_close()`.
- **Signal teardown:** `TelemetryServer::stop()` calls `client->disconnect()` before `close()`/`deleteLater()` to stop re-entrant mutation of `m_clients`.
- **QJsonValue signedness:** Cast `quint32`/`quint64` (`asn`, `bytesSent`, `bytesReceived`) to `qint64` when building `QJsonObject`.
- **POSIX & kernel workarounds (`ConnectionMonitor.cpp`):**
  - Uses POSIX `::readlink()` for `/proc/<pid>/fd/*`; Qt `QDir::Files`/`symLinkTarget()` mishandle virtual socket symlinks.
  - Defines `kTcpEstablished = 1`, `kTcpSynSent = 2` locally to avoid `<netinet/tcp.h>` vs `<linux/tcp.h>` conflicts.
  - Copies `tcp_info` with `std::memcpy` bounded by `min(sizeof(info), RTA_PAYLOAD(attr))` + `offsetof` guards for older/shorter kernel structs.
  - `FdGuard` RAII closes Netlink socket fds. Only `AF_INET` Netlink failure triggers `/proc/net/tcp{,6}` fallback (`AF_INET6` failure alone is tolerated). Fallback emits zero byte counters and no `traffic_update`.
  - `/proc/net/tcp{,6}` parses little-endian 32-bit hex words (x86 layout).
  - Public-route filter drops loopback, link-local, multicast, broadcast, `0.0.0.0/8`, RFC 1918, `100.64.0.0/10`, and non-`2000::/3` or `2001:db8::/32` IPv6. `::ffff:x.x.x.x` is normalized to IPv4.
- **Null Island exclusion:** Both `GeoResolver::lookup()` and `useNetworkTelemetry` reject `(0, 0)` coordinates.
- **`HostOriginResolver` caveat:** On `ipinfo.io/json` failure, falls back to hardcoded IP `149.88.105.95` via local `GeoResolver`.
- **Known frontend bug (`useNetworkTelemetry.ts`):** `arcList` sets `startLat: hostLat, startLng: hostLng` (defaults `45.4215, -75.6972`) instead of `hostLocation.lat, hostLocation.lng`, even though `hostLocation` is in the `useMemo` dependency array.
- **Stable WebGL mount (`App.tsx`):** `NetworkGlobe` must remain at JSX child index `1` across mode switches or React tears down the WebGL context. Its init `useEffect` intentionally runs once (`[]` deps).
- **Custom Three.js arcs (`NetworkGlobe.tsx`):** Built-in `globe.gl` `arcsData([])` is disabled. Group `netmon-tilted-arcs` renders `CubicBezierCurve3` + `TubeGeometry` (`44×8`) with vertex-color gradients and `Raycaster` hover tooltips (`escapeHtml()` required before `dangerouslySetInnerHTML`). Parallel arcs sharing `lat.toFixed(2),lng.toFixed(2)` sort by `arc.key`, step altitude, and tilt outward proportionally less with height (tallest arc strictly `0°`; max tilt `28°`/`38°`/`52°`).
- **Render throttling:** Structural changes rebuild meshes; steady ticks update material opacity, vertex colors, and tooltips in-place at `120ms`. `labelsData` (Analyze only) and `ringsData` are gated by serialized key refs. `ResizeObserver` keeps canvas sized on dock toggle.
- **Display sweep:** Runs in `requestAnimationFrame` outside React state (`26s` period, `dt <= 0.1s`, longitude delta clamped `±90°`); yields on drag/wheel and resumes after `4.5s` idle.
- **Vite interop & HMR:** `NetworkGlobe` handles `Globe.default || Globe` and call-vs-`new` instantiation. Keep hook call order unchanged in `useNetworkTelemetry.ts` (HMR mismatch needs `Ctrl+Shift+R`). Unmount clears `ws.onclose = null` before `ws.close()`.

## 4. Build, Test, Run & Configuration

### Fedora 44+ Dependencies
`sudo dnf install qt6-qtbase-devel qt6-qtwebsockets-devel libmaxminddb-devel geolite2-city geolite2-asn cmake ninja-build gcc-c++`

### Daemon (`daemon/netmon-daemon/`)
- Build: `cmake -B build -G Ninja && cmake --build build` (`CMakeLists.txt` auto-symlinks `build/compile_commands.json` -> daemon root for `clangd`).
- Run: `./build/netmon-daemon` (binds `0.0.0.0:8080`; check conflicts with `ss -tulpn | grep 8080`). Non-owned PIDs under `/proc/<pid>/fd` silently fail without privileges (reports `unknown`).

### Frontend (`web/`)
- Dev: `npm run dev` (Vite `^8.4.5`, React `^19.3.1`, TS `~7.1.2`, `globe.gl` `^2.46.2`, `three` `^0.188.0`).
- Build / Lint / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint`), `npm run preview`.

### Tests
No automated tests exist yet (CTest and Vitest are planned in `ROADMAP.md` Phase 3).

### Key Config Files
- `network-monitor.code-workspace` — multi-root VS Code workspace (`cmake.sourceDirectory`, `typescript.tsdk`).
- `daemon/netmon-daemon/CMakeLists.txt` — C++20, Qt6 Core/Network/WebSockets, `pkg-config libmaxminddb`.
- `web/package.json`, `web/vite.config.ts`, `web/tsconfig.json`, `web/tsconfig.app.json` (`es2023`, `verbatimModuleSyntax`, `noUnusedLocals`, `noUnusedParameters`, `erasableSyntaxOnly`, `allowImportingTsExtensions`), `web/tsconfig.node.json`.
- `ROADMAP.md` — keep `**Last Update:**` timestamp current when shipping milestones.