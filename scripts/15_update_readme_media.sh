#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${REPO_ROOT}/README.md"
# Network Monitor

**Network Monitor** is a dual-mode real-time network telemetry visualizer for **Fedora 44+ Linux**. It pairs a headless C++20 / Qt6 daemon (`netmon-daemon-fc`)—capturing live dual-stack TCP sockets, kernel `tcp_info` throughput, process command lines, and MaxMind GeoIP/ASN metadata—with a React + TypeScript + WebGL (`globe.gl` / Three.js) frontend.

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
  nodejs \
  npm
```

### 2. Build, Install & Start the Daemon (`netmon-daemon-fc`)

```bash
cd daemon/netmon-daemon
cmake -B build -G Ninja
cmake --build build
```

**Option A — Run as a hardened `systemd` service (recommended):**

```bash
sudo cmake --install build --prefix /usr/local
sudo restorecon -v /usr/local/bin/netmon-daemon-fc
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
./build/netmon-daemon-fc
```

*(Note: running unprivileged without `systemd` capabilities only attributes processes owned by your user; other users' PIDs appear as `unknown`.)*

### 3. Start the Web UI

```bash
cd web
npm install
npm run dev
```

Open **`http://localhost:5173`** in your browser:
- **Analyze Mode (default):** `http://localhost:5173`
- **Display / Kiosk Mode:** `http://localhost:5173/?mode=display`

---

## Screenshots & Demo

### Demo Video
- **[Watch Demo Video (`video-small.mp4`)](./video-small.mp4)**

### Display Mode (Ambient Kiosk)
Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, and the minimalist status pill.

![Display Mode](./display-mode.png)

### Exploded Tilted 3D Arc Bundles
Parallel sockets sharing a destination fan out with deterministic lane sorting, stepped altitudes, and height-proportional outward tilt (tallest arc strictly vertical).

![Exploded Tilted 3D Arcs](./exploded.png)

### Socket Inspector Drawer & Click-to-Focus
Click any arc, city dot/label, or stream row to zoom the camera and inspect live sockets (`PID`, `rawProcess`, full `CMDLINE`, ASN/org, sent/received bytes, live rate, and duration).

![Socket Inspector Drawer](./socket-inspector.png)

### Process Filtering & Thermal Traffic Grading
Solo-filter by process chip while keeping global traffic-share denominators intact (`<5%` cyan, `5–20%` amber, `>20%` rose/white).

![Process Filter & Thermal Grading](./process-filter.png)

---

## UI Modes, Controls & Hotkeys

| Key / Control | Action |
|---|---|
| **`A`** | Switch to **Analyze Mode** |
| **`D`** | Switch to **Display Mode** |
| **`Space`** | Toggle between **Analyze** and **Display** modes |
| **`L`** | Collapse / expand the bottom **Live Connection Stream** dock |
| **`Esc`** | Close the right-side **Socket Inspector** drawer |
| **`TRUNKED` / `EXPLODED`** | Aggregate parallel sockets per city (~110 m) or fan them out as tilted 3D arcs |
| **Process Chips** | Solo-filter globe conduits and stream rows by process (e.g. `chrome`, `stremio`, `code`) |
| **Click Arc / City / Stream Row** | Open the right-side **Inspector Drawer** (`PID`, `rawProcess`, full `cmdline`, ASN/org, live rate, duration) and zoom the camera (`FOCUS` / `HOST`) |

### Thermal Color Tiers

Arcs and landing points are graded by combined real-time throughput (`80%`) and cumulative bytes (`20%`) across all tracked sockets:
- **Cyan (`< 5%`):** Background / low-volume connections
- **Amber (`5% – 20%`):** Moderate transfers
- **Rose / White (`> 20%`):** Dominant active streams

---

## Architecture & Repository Layout

```text
Linux Kernel (NETLINK_SOCK_DIAG + tcp_info / /proc/<pid>/*)
   │
   ▼
netmon-daemon-fc (C++20 / Qt6 single-threaded event loop)
   ├── GeoResolver         (RAII mmap: GeoLite2-City.mmdb + GeoLite2-ASN.mmdb)
   ├── HostOriginResolver  (60s ipinfo.io/json exit probe -> GeoResolver fallback)
   ├── ConnectionMonitor   (IPv4/IPv6 Netlink + /proc fallback + ::opendir/::readlinkat)
   ├── SystemdNotifier     (POSIX $NOTIFY_SOCKET: READY=1, WATCHDOG=1, STOPPING=1)
   └── TelemetryServer     (ws://0.0.0.0:8080 + unicast active-socket replay)
   │
   ▼ WebSocket JSON
React 19 + TypeScript SPA (web/)
   ├── useNetworkTelemetry (reconnect, 3s decay, 2.5s rate expiry, trunking, filters)
   ├── NetworkGlobe        (globe.gl + custom Three.js tilted TubeGeometry arcs & Display sweep)
   └── TelemetryOverlay    (TelemetryHeader, TelemetryInspectDrawer, TelemetryStreamDock, DisplayPill)
```

```text
network-monitor/
├── daemon/netmon-daemon/       # C++20 / Qt6 daemon & CTest suites
│   ├── src/                    # Daemon implementation & headers
│   ├── tests/                  # QtTest suites (ConnectionMonitorTest, GeoAndServerTest)
│   ├── systemd/                # Hardened netmon-daemon-fc.service unit
│   └── scripts/                # Numbered reproducible build/update scripts
├── web/                        # Vite + React + TypeScript + globe.gl SPA
│   ├── src/
│   │   ├── components/         # NetworkGlobe.tsx, TelemetryOverlay.tsx
│   │   ├── hooks/              # useNetworkTelemetry.ts
│   │   ├── types/              # telemetry.ts
│   │   └── utils/              # telemetryModel.ts & telemetryModel.test.ts
│   └── scripts/                # Numbered frontend generation scripts
├── scripts/                    # Root roadmap & documentation scripts
├── ROADMAP.md                  # Project milestones
├── AI_ARCHITECTURE.md          # Architectural & invariant reference
├── *.png                       # README screenshots
└── video-small.mp4             # Demo recording
```

---

## Daemon Configuration & `systemd` Details

### CLI Flags

```text
netmon-daemon-fc [options]
  -p, --port <port>       WebSocket server listen port (1-65535, default: 8080)
  -i, --interval <ms>     Socket scan interval in ms (100-60000, default: 1000)
  --city-db <path>        Path to GeoLite2-City.mmdb (default: /usr/share/GeoIP/GeoLite2-City.mmdb)
  --asn-db <path>         Path to GeoLite2-ASN.mmdb  (default: /usr/share/GeoIP/GeoLite2-ASN.mmdb)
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

`systemd/netmon-daemon-fc.service` runs as a non-root dynamic UID (`DynamicUser=yes`) with `Type=notify`, `WatchdogSec=30s`, `ProtectSystem=strict`, `ProtectHome=true`, `NoNewPrivileges=true`, and scoped ambient capabilities:
- `CAP_NET_ADMIN` — kernel Netlink diagnostics
- `CAP_SYS_PTRACE` & `CAP_DAC_READ_SEARCH` — cross-UID `/proc/<pid>/fd`, `cmdline`, and `environ` attribution so desktop apps (`chrome`, `firefox`, Flatpak `stremio`, `code`) resolve without running the daemon as `root`.

### Remote LAN Viewing (`firewalld`)

Local browser access (`ws://localhost:8080`) requires no firewall changes. To view telemetry from another machine on your LAN, open port `8080/tcp` and build/serve the frontend with your host IP:

```bash
sudo firewall-cmd --add-port=8080/tcp --permanent
sudo firewall-cmd --reload
```

---

## WebSocket Telemetry Protocol

`netmon-daemon-fc` listens on `ws://0.0.0.0:8080` and broadcasts UTC ISO-8601 JSON frames. Canonical socket keys use `<localIp>:<localPort>-><remoteIp>:<remotePort>` with IPv6 bracketed (`[ip]:port`).

| Message `type` | Delivery | Purpose |
|---|---|---|
| `host_info` | Unicast on connect + broadcast on origin change | Host public/VPN exit IP, coordinates, city/country, and ASN |
| `connection_open` | Unicast replay on connect + broadcast on new socket | New `ESTABLISHED` / `SYN_SENT` public TCP socket with process, `cmdline`, GeoIP, ASN, and initial byte counters |
| `traffic_update` | Broadcast per scan (when bytes advance) | Batched `{ key, bytesSent, bytesReceived, bytesPerSec }` samples from `tcp_info` |
| `connection_close` | Broadcast on socket teardown | Canonical `key` of closed socket (triggers 3s fade-out in UI) |
| `heartbeat` | Broadcast every 5s (when >= 1 client attached) | Keepalive timestamp |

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
- `GeoAndServerTest`: MaxMind missing-DB degradation, system `.mmdb` lookup, and `TelemetryServer` unicast/broadcast session lifecycle.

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
- **Browser shows `0 B/s` during web browsing:** `ConnectionMonitor` tracks `IPPROTO_TCP` sockets (`NETLINK_SOCK_DIAG`). Persistent idle HTTPS sockets sit at `0 B/s`, and HTTP/3 (QUIC) uses UDP. Verify live TCP throughput with:
  ```bash
  curl -o /dev/null https://speed.cloudflare.com/__down?bytes=25000000
  ```
- **Vite HMR React hook-order error:** Hard-refresh the browser tab with **`Ctrl + Shift + R`** after hook refactors.
- **Process names show `unknown` when running manually:** Start the `systemd` unit (`netmon-daemon-fc.service`) so `CAP_SYS_PTRACE` and `CAP_DAC_READ_SEARCH` are active across UIDs.
EOF

echo "Updated README.md with screenshots and video-small.mp4 link."