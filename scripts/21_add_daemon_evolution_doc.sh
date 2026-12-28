#!/usr/bin/env bash
set -euo pipefail

if [[ ! -f "ROADMAP.md" ]]; then
  echo "Error: Run from the repository root containing ROADMAP.md." >&2
  exit 1
fi

mkdir -p docs

BT3=$(printf '\140\140\140')

# === Write docs/DAEMON_EVOLUTION.md ===
printf '%s\n' \
  '# Daemon & Kernel Telemetry Evolution RFC' \
  '' \
  '**Document Version:** 1.0.0' \
  '**Status:** Proposed Architecture' \
  '**Target Platform:** Fedora 44+ Linux (`x86_64`)' \
  '**Components:** `daemon/netmon-daemon/` (`netmon-daemon-fc`) & client interfaces' \
  '' \
  '---' \
  '' \
  '## Executive Summary' \
  '' \
  'Currently, `netmon-daemon-fc` monitors outbound public TCP traffic using a **1000ms Netlink polling loop** (`NETLINK_SOCK_DIAG` + `tcp_info`) with a `/proc/<pid>/fd/*` crawler for process attribution. WebSocket communication is **simplex broadcast** (`daemon -> clients`), requiring connected browser clients to ingest all events and perform all filtering locally.' \
  '' \
  'This document specifies the technical design for three major backend evolution milestones:' \
  '1. **Event-Driven eBPF (`libbpf`) Telemetry:** Capturing sub-second transient sockets and achieving zero-overhead kernel process attribution without `/proc` polling.' \
  '2. **Bi-Directional WebSocket Control Protocol:** Enabling dynamic client subscriptions, server-side filtering, and on-demand diagnostic triggers.' \
  '3. **Local Unix Domain Socket (`/run/netmon/netmon.sock`) & Headless CLI:** Decoupling telemetry observation from the WebGL browser UI for terminal workflows, scripting, and desktop status bars.' \
  '' \
  '---' \
  '' \
  '## 1. Sub-Second Connection Capture: Polling vs. Event-Driven eBPF' \
  '' \
  '### 1.1 The Polling Limitation' \
  'In modern operating systems, many outbound network operations are transient micro-bursts:' \
  '- Short CLI tool invocations (`curl`, `git fetch`, package queries)' \
  '- Telemetry pings, analytics beacons, and health checks' \
  '- DNS-over-HTTPS (DoH) lookups (port `443`)' \
  '' \
  'These transactions regularly perform a three-way TCP handshake, exchange a few kilobytes of payload, and initiate teardown within **50–250 milliseconds**.' \
  '' \
  'Under the current `1000ms` polling model:' \
  '- Sockets initialized and closed between poll intervals are **completely invisible**.' \
  '- Polling frequency can be lowered (e.g., `--interval 250`), but crawling `/proc/<pid>/fd` across hundreds of processes 4 times per second creates unnecessary CPU wakeups, context switches, and laptop battery drain.' \
  > "docs/DAEMON_EVOLUTION.md"

printf '%s\n' \
  '' \
  '### 1.2 Event-Driven Architecture with eBPF (`libbpf`)' \
  'By compiling a lightweight BPF program using **CO-RE (Compile Once - Run Everywhere)** against `vmlinux.h` and attaching it to the Linux kernel socket state tracepoints, connection lifecycle events are pushed instantly to user space with zero polling.' \
  '' \
  '#### Kernel Hook Points' \
  '- `tracepoint/sock/inet_sock_set_state` (or `fentry/tcp_set_state` on kernel 6.x+)' \
  '- Captures state transitions:' \
  '  - `TCP_SYN_SENT` -> connection initiated' \
  '  - `TCP_ESTABLISHED` -> connection confirmed open' \
  '  - `TCP_CLOSE` -> socket destroyed' \
  '' \
  '#### In-Kernel Process Attribution' \
  'In the current daemon, attributing a socket inode to a PID requires iterating `/proc/<pid>/fd/*` across user processes. In an eBPF tracepoint, process attribution is atomic and instantaneous:' \
  '' \
  "${BT3}c" \
  '// BPF program context inside the Linux kernel' \
  'SEC("tracepoint/sock/inet_sock_set_state")' \
  'int handle_sock_state(struct trace_event_raw_inet_sock_set_state *ctx) {' \
  '    if (ctx->protocol != IPPROTO_TCP) return 0;' \
  '' \
  '    u64 pid_tgid = bpf_get_current_pid_tgid();' \
  '    u32 pid = pid_tgid >> 32;' \
  '' \
  '    struct conn_event_t *evt = bpf_ringbuf_reserve(&events_ring, sizeof(*evt), 0);' \
  '    if (!evt) return 0;' \
  '' \
  '    evt->pid = pid;' \
  '    evt->oldstate = ctx->oldstate;' \
  '    evt->newstate = ctx->newstate;' \
  '    evt->sport = ctx->sport;' \
  '    evt->dport = ctx->dport;' \
  '    bpf_get_current_comm(&evt->comm, sizeof(evt->comm));' \
  '' \
  '    bpf_ringbuf_submit(evt, 0);' \
  '    return 0;' \
  '}' \
  "${BT3}" \
  '' \
  '#### User-Space Ingestion' \
  '- `netmon-daemon` uses `libbpf` to load and attach the program.' \
  '- Events arrive through a lock-free `bpf_ring_buffer`.' \
  '- A `QSocketNotifier` monitoring the BPF ring buffer fd integrates with the Qt event loop in `main.cpp`, waking up only when network state transitions occur.' \
  '- **Result:** 100% connection visibility, 0% idle CPU usage, and zero `/proc` crawling.' \
  >> "docs/DAEMON_EVOLUTION.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## 2. Bi-Directional WebSocket Control Protocol' \
  '' \
  '### 2.1 Current Architecture' \
  '`TelemetryServer` currently uses `QWebSocketServer` purely in broadcast mode. Incoming frames received via `TelemetryServer::messageReceived` are ignored.' \
  '' \
  '### 2.2 Inbound Control Command Schema' \
  'Clients can send structured JSON command frames to customize their session:' \
  '' \
  "${BT3}json" \
  '{' \
  '  "cmd": "set_filter",' \
  '  "requestId": 12,' \
  '  "params": {' \
  '    "process": "stremio",' \
  '    "excludeLocal": true,' \
  '    "minBytesPerSec": 50000' \
  '  }' \
  '}' \
  "${BT3}" \
  '' \
  "${BT3}json" \
  '{' \
  '  "cmd": "set_interval",' \
  '  "requestId": 13,' \
  '  "params": {' \
  '    "scanIntervalMs": 500' \
  '  }' \
  '}' \
  "${BT3}" \
  '' \
  "${BT3}json" \
  '{' \
  '  "cmd": "probe_origin",' \
  '  "requestId": 14' \
  '}' \
  "${BT3}" \
  '' \
  '### 2.3 Daemon Processing & Server-Side Filtering' \
  '1. **Per-Client Subscriptions:** Instead of calling `broadcast()` blindly to all clients in `m_clients`, the daemon stores a per-client filter descriptor.' \
  '2. **Bandwidth Optimization for Remote / Mobile Clients:** On low-power screens or remote LAN links, server-side filtering prevents transmitting noisy background CDN ticks, lowering client CPU and memory footprint.' \
  '3. **Session Control:** Allows UI components to command the daemon dynamically without restarting systemd services.' \
  >> "docs/DAEMON_EVOLUTION.md"

printf '%s\n' \
  '' \
  '---' \
  '' \
  '## 3. Local Unix Domain Socket (`/run/netmon/netmon.sock`) & CLI' \
  '' \
  '### 3.1 Motivation' \
  'Observability should not require opening a WebGL browser window. Terminal-based operators, SSH sessions, and desktop status bars need lightweight access to network telemetry.' \
  '' \
  '### 3.2 IPC Design' \
  '- `TelemetryServer` initializes a `QLocalServer` bound to `/run/netmon/netmon.sock` (mode `0660`, owned by `netmon` group).' \
  '- Uses the identical line-delimited or framed JSON protocol as the WebSocket server.' \
  '' \
  '### 3.3 CLI Consumer: `netmon-cli`' \
  'A lightweight utility packaged alongside the daemon:' \
  '- **`netmon-cli top`:** An interactive terminal dashboard displaying ranked processes, active sockets, throughput rates, and ASNs.' \
  '- **`netmon-cli tail`:** Stream line-delimited `connection_open` events to `stdout` with process names and GeoIP/ASN tags:' \
  '' \
  "${BT3}text" \
  '16:42:01 [stremio:18432] 192.168.1.24:51842 -> 104.21.48.12:6881 (Frankfurt, DE - AS13335 Cloudflare) [P2P]' \
  "${BT3}" \
  '' \
  '- **`netmon-cli snapshot`:** Output the exact pre-aggregated JSON snapshot used by the AI Analyst directly to `stdout`, allowing piping into `jq`, local shell scripts, or cron health alerts.' \
  '- **Status Bar Integration:** Shell commands can query the socket for instant throughput readouts in Waybar, tmux status, or i3/Sway bars.' \
  '' \
  '---' \
  '' \
  '## 4. Implementation Phasing & Prerequisites' \
  '' \
  '| Phase | Milestone | Fedora Dependencies | Privileges Required |' \
  '|---|---|---|---|' \
  '| **Phase 2.1** | Unix Domain Socket (`/run/netmon/netmon.sock`) | None (built into Qt Core/Network `QLocalServer`) | Local user in `netmon` group or root |' \
  '| **Phase 2.2** | Inbound WebSocket Command Handling | None (built into `QWebSocketServer`) | None |' \
  '| **Phase 2.3** | `netmon-cli` Terminal Tool | `ncurses-devel` (optional for top view) | Access to `/run/netmon/netmon.sock` |' \
  '| **Phase 3.1** | eBPF Kernel Telemetry (`libbpf`) | `libbpf-devel`, `bpftool`, `clang`, `llvm` | `CAP_BPF` or `CAP_SYS_ADMIN` in `systemd` unit |' \
  >> "docs/DAEMON_EVOLUTION.md"

echo "Created docs/DAEMON_EVOLUTION.md"

# === Update ROADMAP.md ===
python3 - "ROADMAP.md" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    rm = f.read()

old_ebpf = "- [ ] Keep `ConnectionMonitor` polling interval tuned (e.g., 250–500ms) or transition to event-driven eBPF (`libbpf`)"
new_ebpf = "- [ ] Keep `ConnectionMonitor` polling interval tuned (e.g., 250–500ms) or transition to event-driven eBPF (`libbpf`) — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md) for RFC & tracepoint spec*"

if old_ebpf in rm:
    rm = rm.replace(old_ebpf, new_ebpf, 1)

old_daemon_enh = """### Daemon Service Enhancements
- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)
- [ ] Inbound WebSocket control messages for per-client subscriptions/filters
- [ ] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers"""

new_daemon_enh = """### Daemon Service Enhancements
- [x] In-memory active-socket replay buffer unicast to newly connected clients (no empty globe on page open)
- [ ] Inbound WebSocket control messages for per-client subscriptions/filters — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*
- [ ] Unix Domain Socket (`/run/netmon/netmon.sock`) for local CLI consumers (`top`, `tail`, `snapshot`) — *see [DAEMON_EVOLUTION.md](docs/DAEMON_EVOLUTION.md)*"""

if old_daemon_enh in rm:
    rm = rm.replace(old_daemon_enh, new_daemon_enh, 1)

with open(path, "w", encoding="utf-8") as f:
    f.write(rm)
print(f"Updated {path} with links to docs/DAEMON_EVOLUTION.md")
PY