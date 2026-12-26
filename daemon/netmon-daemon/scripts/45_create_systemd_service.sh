#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

mkdir -p "${DAEMON_DIR}/systemd"

cat << 'EOF' > "${DAEMON_DIR}/systemd/netmon-daemon-fc.service"
[Unit]
Description=Netmon Telemetry WebSocket Daemon (netmon-daemon-fc)
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
NotifyAccess=main
Environment=NETMON_OPTS=
EnvironmentFile=-/etc/sysconfig/netmon-daemon-fc
ExecStart=/usr/local/bin/netmon-daemon-fc $NETMON_OPTS
Restart=on-failure
RestartSec=3s
WatchdogSec=30s
TimeoutStopSec=10s

# Non-root dynamic UID with scoped capabilities for Netlink SOCK_DIAG and cross-UID /proc/<pid>/fd attribution
DynamicUser=yes
AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
CapabilityBoundingSet=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
NoNewPrivileges=true

# Filesystem & kernel sandboxing (keep /proc visible for ::readlink attribution)
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=true
ReadOnlyPaths=-/usr/share/GeoIP
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
ProtectClock=true
ProtectHostname=true
LockPersonality=true
RestrictRealtime=true
RestrictSUIDSGID=true
RestrictNamespaces=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_NETLINK AF_UNIX
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM

[Install]
WantedBy=multi-user.target
EOF

echo "Created systemd/netmon-daemon-fc.service"