# Network Monitor

**Network Monitor** is a dual-mode real-time network telemetry visualizer and CLI suite for **Fedora 44+ Linux**. It pairs a headless C++20 / Qt6 daemon (`netmon-daemon-fc`)—capturing live dual-stack TCP sockets, kernel `tcp_info` throughput, process command lines, and MaxMind GeoIP/ASN metadata—with a local Unix Domain Socket CLI (`netmon-cli`), a React + TypeScript + WebGL (`globe.gl` / Three.js) Cyber-NOC frontend, and optional local AI triage via **Ollama**.

![Network Monitor 3D Globe](./netmon-daemon.png)

---

## Quick Start: Install & Run

### 1. Install Fedora Dependencies

```bash
sudo dnf install -y \
  qt6-qtbase-devel \
  qt6-qtwebsockets-devel \
  libmaxminddb-devel \
  geolite2-city \
  geolite2-asn \
  cmake \
  ninja-build \
  gcc-c++ \
  libbpf-devel \
  bpftool \
  clang \
  llvm \
  elfutils-libelf-devel \
  zlib-devel \
  nodejs \
  npm
```

### 2. Build, Install & Start the Daemon (`netmon-daemon-fc` & `netmon-cli`)

```bash
cd daemon/netmon-daemon
cmake -B build -G Ninja
cmake --build build
```

**Option A — Run as a hardened `systemd` service (recommended):**

```bash
sudo cmake --install build --prefix /usr/local
sudo restorecon -v /usr/local/bin/netmon-daemon-fc /usr/local/bin/netmon-cli
sudo install -m 0644 systemd/netmon-daemon-fc.service /etc/systemd/system/netmon-daemon-fc.service
sudo systemctl daemon-reload
sudo systemctl enable --now netmon-daemon-fc.service
```

Check service status and logs:

```bash
systemctl status netmon-daemon-fc.service --no-pager
journalctl -u netmon-daemon-fc.service -n 20 --no-pager
```

**Option B — Run directly in a terminal (for local testing):**

```bash
./build/netmon-daemon-fc --socket /tmp/netmon.sock
```

*(Note: running unprivileged without `systemd` capabilities only attributes processes owned by your user; other users' PIDs appear as `unknown`, and `/run/netmon/netmon.sock` requires `systemd` or a writable `--socket` path.)*

### 3. Use the Terminal CLI (`netmon-cli`)

Once `netmon-daemon-fc.service` is running, `netmon-cli` connects to `/run/netmon/netmon.sock` (override via `--socket <path>` or `NETMON_SOCKET`):

```bash
# One-line status readout (great for Waybar / tmux / i3 bars)
netmon-cli status

# Stream live outbound socket opens (server-side filtering via --process / --min-rate)
netmon-cli tail --process chrome --min-rate 10000

# Live interactive terminal dashboard (processes, sockets, rates, ASNs)
netmon-cli top

# Export the pre-aggregated TelemetryAiSnapshot JSON (pipeable to jq)
netmon-cli snapshot --pretty | jq .

# Query and control the running daemon live over IPC
netmon-cli daemon-status
netmon-cli daemon-status --pretty
netmon-cli set-interval 500
netmon-cli probe-origin
```

### 4. Start the Web UI

```bash
cd web
npm install
npm run dev
```

Open **`http://localhost:5173`** in your browser:
- **Analyze Mode (default):** `http://localhost:5173`
- **Display / Kiosk Mode:** `http://localhost:5173/?mode=display`

### 5. Optional: Local AI Telemetry Triage (Ollama)

For privacy-preserving on-device triage (`AI ANALYST` in `SUMMARY` and `EXPLAIN` on individual socket cards), install Fedora's native Ollama package and pull a compact CPU-friendly model (e.g., `qwen3:1.7b`, ~1.4 GB):

```bash
sudo dnf install -y ollama
sudo systemctl enable --now ollama
ollama pull qwen3:1.7b
```

Allow browser requests from the local Vite UI to `127.0.0.1:11434`:

```bash
sudo systemctl edit ollama
```

Add these lines, save, and run `sudo systemctl restart ollama`:

```ini
[Service]
Environment="OLLAMA_ORIGINS=http://localhost:5173,http://127.0.0.1:5173,http://localhost:4173"
```

*(Inference runs strictly on-demand with `think: false`, `num_ctx: 2048`, and `keep_alive: "2m"`. If Ollama is not running, **`COPY PROMPT`** lets you copy a compact JSON snapshot + prompt to any external AI.)*

---

## Screenshots & Demo

### Demo
![Network Monitor Demo](./demo.gif)

### Display Mode (Ambient Kiosk)
Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, ambient top-right local clock + `[F]` fullscreen toggle, and the minimalist frosted status pill (auto-fades after 4s of inactivity).

![Display Mode](./display-mode.png)

### Exploded Tilted 3D Arc Bundles
Parallel sockets sharing a destination fan out with deterministic lane sorting, stepped altitudes, height-proportional outward tilt (tallest arc strictly vertical), and surface-clearance guarantees across long transoceanic routes.

![Exploded Tilted 3D Arcs](./exploded.png)

### Socket Inspector Drawer & Click-to-Focus
Click any arc, city dot/label, stream row, or heuristic anomaly pill to zoom the camera and inspect live sockets (`PID`, `rawProcess`, full `CMDLINE`, ASN/org, sent/received bytes, live rate, duration, port risk tags, and per-socket `EXPLAIN`).

![Socket Inspector Drawer](./socket-inspector.png)

### Process Filtering & Thermal Traffic Grading
Solo-filter or mute/hide processes (`👁`) while keeping global traffic-share denominators intact (`<5%` cyan, `5–20%` amber, `>20%` rose/white).

![Process Filter & Thermal Grading](./process-filter.png)

---

## UI Modes, Controls & Hotkeys

| Key / Control | Action |
|---|---|
| **`A`** | Switch to **Analyze Mode** |
| **`D`** | Switch to **Display Mode** |
| **`Space`** | Toggle between **Analyze** and **Display** modes |
| **`F`** | Toggle **Fullscreen** in Display Mode |
| **`L`** | Collapse / expand the bottom **Live Connection Stream** dock |
| **`Esc`** | Close the right-side **Inspector / Summary** drawer |
| **`TRUNKED` \| `EXPLODED`** | Segmented switch to aggregate parallel sockets per city (~110 m) or fan them out as tilted 3D arcs |
| **Process Pills + `👁`** | Click a process name to solo-filter; click the eye icon to mute/hide noisy background processes |
| **`HOST:` Pin Override** | Click `HOST:` in the top bar (or pass `?hostLat=...&hostLng=...&hostCity=...`) to pin your physical city while keeping your active VPN exit visible |
| **`DAEMON` Control Popover** | View live daemon version, capture mode (`eBPF + NETLINK` vs `NETLINK ONLY`), connected `WS`/`CLI` clients, IPC status, live scan interval presets (`250–2000ms`), `PROBE ORIGIN`, and per-tab server-side filters (`process` / `minBytesPerSec`) |
| **`SUMMARY` & `AI ANALYST`** | Open the Top 5 Processes / Top 5 ASNs panel, 10m rolling beaconing/burst detection, clickable heuristic anomaly flags (`BEACON`, `BURST`, `UPLOAD >2× DOWN`, `UNATTRIBUTED PID`, notable ports like `:6881 [P2P]` / `:8080 [ALT-HTTP]`), expandable `⤢ EXPAND` reader (`380px ↔ 540px`), local Ollama streaming triage (`ANALYZE SNAPSHOT` / `EXPLAIN`), and `COPY` / `COPY PROMPT` buttons |
| **`PAUSE` / `RESUME`** | Freeze-frame the bottom stream table with a `+N buffered` counter without pausing the live 3D globe |
| **Click Arc / City / Stream Row** | Open the right-side **Inspector Drawer** (`PID`, `rawProcess`, full `cmdline`, ASN/org, live rate, duration) and zoom the camera (`FOCUS` / `HOST`) |
| **`RETRY NOW`** | Appears in the inline reconnect banner & offline stream dock when `ws://localhost:8080` is unreachable |

### Thermal Color Tiers

Arcs and landing points are graded by combined real-time throughput (`80%`) and cumulative bytes (`20%`) across all tracked sockets:
- **Cyan (`< 5%`):** Background / low-volume connections
- **Amber (`5% – 20%`):** Moderate transfers
- **Rose / White (`> 20%`):** Dominant active streams

---

## Architecture & Repository Layout

```text
Linux Kernel (NETLINK_SOCK_DIAG + tcp_info / eBPF tracepoint / /proc/<pid>/*)
   │
   ▼
netmon-daemon-fc (C++20 / Qt6 single-threaded event loop)
   ├── GeoResolver         (RAII mmap: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)
   ├── HostOriginResolver  (60s ipinfo.io/json exit probe -> GeoResolver fallback)
   ├── ConnectionMonitor   (IPv4/IPv6 Netlink + /proc fallback + ::opendir/::readlinkat)
   ├── EbpfMonitor         (CO-RE tracepoint/sock/inet_sock_set_state + bpf_ring_buffer)
   ├── SystemdNotifier     (POSIX $NOTIFY_SOCKET: READY=1, WATCHDOG=1, STOPPING=1)
   ├── StaticAssetServer   (optional http/https SPA server for --web-root)
   └── TelemetryServer     (ws(s)://0.0.0.0:8080 + unix:///run/netmon/netmon.sock + replay)
   │
   ├──► Unix Domain Socket NDJSON ──► netmon-cli (top | tail | snapshot | status | daemon-status)
   │
   └──► WebSocket JSON ──► React 19 + TypeScript SPA (web/)
         ├── useNetworkTelemetry (reconnect, 3s decay, 2.5s rate expiry, trunking, solo/mute, freeze buffer)
         ├── NetworkGlobe        (globe.gl + custom Three.js tilted TubeGeometry arcs & Display sweep)
         ├── TelemetryOverlay    (TelemetryHeader, TelemetryInspectDrawer, TelemetryStreamDock, DisplayPill)
         └── Local AI Triage     (telemetryModel.ts heuristics + ollamaClient.ts streaming + AiFormattedText)
```

```text
network-monitor/
├── daemon/netmon-daemon/       # C++20 / Qt6 daemon, CLI, eBPF & CTest suites
│   ├── bpf/                    # CO-RE eBPF program (netmon_sock.bpf.c) & shared ABI header
│   ├── src/                    # Daemon implementation & headers (incl. StaticAssetServer)
│   │   └── cli/                # netmon-cli & CliTelemetryModel
│   ├── tests/                  # QtTest suites (ConnectionMonitorTest, GeoAndServerTest, CliModelTest, EbpfMonitorTest, TlsAndStaticServerTest)
│   ├── systemd/                # Hardened netmon-daemon-fc.service unit
│   └── scripts/                # Numbered reproducible build/update scripts
├── web/                        # Vite + React + TypeScript + globe.gl SPA
│   ├── src/
│   │   ├── components/         # NetworkGlobe.tsx, TelemetryOverlay.tsx, AiFormattedText.tsx
│   │   ├── hooks/              # useNetworkTelemetry.ts
│   │   ├── styles/             # netmon.css (Cyber-NOC design system tokens)
│   │   ├── types/              # telemetry.ts
│   │   └── utils/              # telemetryModel.ts, telemetryModel.test.ts, telemetryTriage.test.ts, ollamaClient.ts, ollamaClient.test.ts
│   └── scripts/                # Numbered frontend generation scripts
├── docs/                       # Architectural RFCs (DAEMON_EVOLUTION.md)
├── scripts/                    # Root roadmap & documentation scripts
├── ROADMAP.md                  # Project milestones
├── AI_ARCHITECTURE.md          # Architectural & invariant reference
├── *.png                       # README screenshots
└── demo.gif                    # Demo animation
```

---

## Daemon Configuration & `systemd` Details

### CLI Flags (`netmon-daemon-fc`)

```text
netmon-daemon-fc [options]
  -p, --port <port>       WebSocket server listen port (1-65535, default: 8080)
  -i, --interval <ms>     Socket scan interval in ms (100-60000, default: 1000)
  -s, --socket <path>     Unix Domain Socket path ("none" to disable, default: /run/netmon/netmon.sock)
      --city-db <path>    Path to GeoLite2-City.mmdb (default: /usr/share/GeoIP/GeoLite2-City.mmdb)
      --asn-db <path>     Path to GeoLite2-ASN.mmdb  (default: /usr/share/GeoIP/GeoLite2-ASN.mmdb)
      --no-ebpf           Disable CO-RE eBPF tracepoint monitor and use Netlink polling only
      --tls-cert <path>   Path to PEM TLS certificate / fullchain (enables wss:// & https://)
      --tls-key <path>    Path to PEM TLS private key (RSA or EC; required with --tls-cert)
      --web-root <path>   Directory of built static frontend assets (e.g. web/dist) to serve
      --http-port <port>  Listen port for --web-root (default: 8443 with TLS, 8081 without)
  -h, --help              Show CLI help
  -v, --version           Show version
```

To customize flags under `systemd`, create `/etc/sysconfig/netmon-daemon-fc`:

```ini
NETMON_OPTS="--port 8080 --interval 500"
```

Then restart the service:

```bash
sudo systemctl restart netmon-daemon-fc.service
```

### `systemd` Hardening Model

`systemd/netmon-daemon-fc.service` runs as a non-root dynamic UID (`DynamicUser=yes`) with `Type=notify`, `WatchdogSec=30s`, `RuntimeDirectory=netmon` (`/run/netmon`), `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, and scoped ambient capabilities:
- `CAP_NET_ADMIN` — kernel Netlink diagnostics
- `CAP_SYS_PTRACE` & `CAP_DAC_READ_SEARCH` — cross-UID `/proc/<pid>/fd`, `cmdline`, and `environ` attribution so desktop apps (`chrome`, `firefox`, Flatpak `stremio`, `code`) resolve without running the daemon as `root`.
- `CAP_BPF` & `CAP_PERFMON` (plus `SystemCallFilter=@system-service bpf perf_event_open`) — CO-RE eBPF `tracepoint/sock/inet_sock_set_state` ring-buffer capture for sub-second outbound TCP connections.

### Remote LAN Viewing (`firewalld` + TLS `wss://`)

Local browser access (`ws://localhost:8080`) requires no firewall changes. To serve the built SPA (`web/dist`) directly over encrypted HTTPS + `wss://` to other LAN machines, open ports `8080/tcp` and `8443/tcp`:

```bash
sudo firewall-cmd --add-port=8080/tcp --permanent
sudo firewall-cmd --add-port=8443/tcp --permanent
sudo firewall-cmd --reload
```

Generate a local certificate (prefer `mkcert` for browser trust across devices, or `openssl` for quick self-signed testing) and pass `--tls-cert`, `--tls-key`, and `--web-root`. Under `systemd` (`DynamicUser=yes`), use a drop-in with `LoadCredential=` so the private key stays `0600 root:root` (`sudo systemctl edit netmon-daemon-fc.service`): add `LoadCredential=tls.crt:/etc/netmon/tls/server.crt`, `LoadCredential=tls.key:/etc/netmon/tls/server.key`, and pass `--tls-cert %d/tls.crt --tls-key %d/tls.key --web-root /opt/netmon/web` in `NETMON_OPTS`. The frontend auto-derives `wss://<host>:8080` from `window.location` (override via `?ws=` or `?wsPort=`). *(With a self-signed cert, visit `https://<host>:8080` once in the browser to accept the WebSocket cert, or install your `mkcert` root CA.)*

---

## Telemetry Protocol (WebSocket & Unix Socket NDJSON)

`netmon-daemon-fc` listens on `ws://0.0.0.0:8080` (or `wss://` with TLS) and `unix:///run/netmon/netmon.sock`, emitting UTC ISO-8601 JSON frames (line-delimited with `\n` on the Unix socket). Canonical socket keys use `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`).

| Message `type` | Delivery | Purpose |
|---|---|---|
| `host_info` | Unicast on connect + broadcast on origin change | Host public/VPN exit IP, coordinates, city/country, and ASN |
| `connection_open` | Unicast replay on connect + broadcast on new socket | New `ESTABLISHED` / `SYN_SENT` public TCP socket with process, `cmdline`, GeoIP, ASN, and initial byte counters |
| `traffic_update` | Broadcast per scan (when bytes advance) | Batched `{ key, bytesSent, bytesReceived, bytesPerSec }` samples from `tcp_info` |
| `connection_close` | Broadcast on socket teardown | Canonical `key` of closed socket (triggers 3s fade-out in UI) |
| `heartbeat` | Broadcast every 5s (when >= 1 client attached) | Keepalive timestamp |
| `command_ack` | Unicast to requesting client | Confirms inbound control command (`cmd`, optional `requestId`, `ok: true`, optional `result`) |
| `command_error` | Unicast to requesting client | Reports invalid JSON, unknown command, or invalid parameters (`ok: false`, `error`) |

### Inbound Control Commands (WebSocket or Unix Socket NDJSON)

| Command `cmd` | `params` | Purpose |
|---|---|---|
| `set_filter` | `{ process?, excludeLocal?, minBytesPerSec?, replay? }` | Apply a per-client server-side filter (optionally replay matching active sockets) |
| `clear_filter` | `{ replay? }` | Clear the requesting client's server-side filter |
| `set_interval` | `{ scanIntervalMs }` (`100–60000`) | Dynamically update the daemon's socket scan interval |
| `probe_origin` | *(none)* | Trigger an immediate `HostOriginResolver` egress IP/GeoIP refresh |
| `get_status` | *(none)* | Return version, ports, socket path, scan interval, active sockets, `ebpfActive`, `tlsEnabled`, `httpPort`, `webRoot`, client counts, and caller filter |

---

## Testing & Quality Checks

### Backend (`CTest` / `Qt6::Test`)

```bash
cd daemon/netmon-daemon
cmake -B build -G Ninja
cmake --build build
ctest --test-dir build --output-on-failure
```

Suites:
- `ConnectionMonitorTest`: IPv4/IPv6 normalization, public-route filtering, smart process attribution, `/proc/net/tcp{,6}` fixture parsing, and socket reconciliation signals.
- `GeoAndServerTest`: MaxMind missing-DB degradation, system `.mmdb` lookup, `TelemetryServer` unicast/broadcast WebSocket + Unix Domain Socket session lifecycle, per-client `ClientFilter` storage/matching/cleanup, `clientMessageReceived`, and `ConnectionMonitor::setScanIntervalMs` clamping.
- `CliModelTest`: `netmon-cli` port classification, tail line formatting, NDJSON ingestion, weighted Top Talkers ranking, and `TelemetryAiSnapshot` generation.
- `EbpfMonitorTest`: raw BPF ring-buffer event parsing, IPv4/IPv6 normalization, public-route filtering, and canonical key formatting.
- `TlsAndStaticServerTest`: `wss://` TLS mode, fail-closed invalid TLS config, HTTP/HTTPS static asset serving, SPA fallback, MIME/cache/security headers, traversal blocks, and `405` rejection.

### Frontend (`Vitest` + `oxlint` + TypeScript)

```bash
cd web
npm test
npm run lint
npm run build
```

---

## MaxMind GeoIP Maintenance (`geoipupdate`)

Fedora's `geolite2-city` and `geolite2-asn` RPM packages update periodically, which can leave newly reassigned IP blocks showing `[Unknown ASN]` or outdated cities. For fresher `.mmdb` databases:

1. Install `geoipupdate` and configure a free MaxMind account key in `/etc/GeoIP.conf`:
   ```bash
   sudo dnf install -y geoipupdate
   ```
2. Enable the weekly timer and restart `netmon-daemon-fc` to reload the memory-mapped databases:
   ```bash
   sudo systemctl enable --now geoipupdate.timer
   sudo systemctl restart netmon-daemon-fc.service
   ```

---

## Troubleshooting

- **Port `8080` already in use:** Check existing listeners with `ss -tulpn | grep 8080`. Stop any manual `./netmon-daemon-fc` process before starting `netmon-daemon-fc.service`, or pass `--port <n>`.
- **`netmon-cli` cannot connect to `/run/netmon/netmon.sock`:** Ensure `netmon-daemon-fc.service` is active (`systemctl status netmon-daemon-fc.service`). If running the daemon manually without `systemd`, start it with `--socket /tmp/netmon.sock` and pass `--socket /tmp/netmon.sock` (or `NETMON_SOCKET=/tmp/netmon.sock`) to `netmon-cli`.
- **Browser or CLI shows `0 B/s` during web browsing:** `ConnectionMonitor` tracks `IPPROTO_TCP` sockets (`NETLINK_SOCK_DIAG`). Persistent idle HTTPS sockets sit at `0 B/s`, and HTTP/3 (QUIC) uses UDP. Note that `netmon-cli status` defaults to `--wait 300` ms (fast replay snapshot); pass `--wait 1100` to include a full 1s `traffic_update` sample. Verify live TCP throughput with:
  ```bash
  curl -o /dev/null https://speed.cloudflare.com/__down?bytes=25000000
  ```
- **Unexpected `HOST` location (e.g., VPN exit):** `HostOriginResolver` probes `https://ipinfo.io/json` every 60s, so `HOST` follows your active VPN exit IP; if `ipinfo.io` fails during startup, it temporarily falls back to a hardcoded IP (`149.88.105.95`) until the next successful 60s probe.
- **`AI ANALYST` / `EXPLAIN` cannot reach Ollama:** Verify `systemctl is-active ollama`, confirm `qwen3:1.7b` (or your selected model) is pulled via `ollama list`, and ensure `OLLAMA_ORIGINS` is set for `http://localhost:5173`.
- **Vite HMR React hook-order error:** Hard-refresh the browser tab with **`Ctrl + Shift + R`** after hook refactors.
- **Process names show `unknown` when running manually:** Start the `systemd` unit (`netmon-daemon-fc.service`) so `CAP_SYS_PTRACE` and `CAP_DAC_READ_SEARCH` are active across UIDs.
