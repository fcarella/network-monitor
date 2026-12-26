#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${DAEMON_DIR}/src/SystemdNotifier.h"
/**
 * @file SystemdNotifier.h
 * @brief Lightweight POSIX @c $NOTIFY_SOCKET wrapper implementing @c sd_notify readiness,
 *        watchdog keepalives, and shutdown notifications without linking @c libsystemd.
 */
#pragma once

#include <QByteArray>
#include <QString>
#include <QtGlobal>

/**
 * @brief Stateless helpers for communicating with @c systemd under @c Type=notify units.
 *
 * All functions become silent no-ops when @c NOTIFY_SOCKET is unset (manual terminal or CTest runs).
 */
namespace SystemdNotifier {

/**
 * @brief Sends a raw @c key=value payload to @c $NOTIFY_SOCKET over @c AF_UNIX @c SOCK_DGRAM.
 * @return True if @c NOTIFY_SOCKET is configured and the datagram was accepted by the kernel.
 */
bool notify(const QByteArray &state);

/** @brief Signals @c READY=1 (with an optional @c STATUS= line) once startup listeners are bound. */
bool notifyReady(const QString &status = QString());

/** @brief Signals @c WATCHDOG=1 keepalive to reset the unit's @c WatchdogSec timer. */
bool notifyWatchdog();

/** @brief Signals @c STOPPING=1 before draining connections on @c SIGINT / @c SIGTERM. */
bool notifyStopping();

/**
 * @brief Computes half the configured @c WATCHDOG_USEC interval in milliseconds.
 * @return Recommended ping interval in ms (>= 100), or 0 if watchdog is disabled or PID-mismatched.
 */
[[nodiscard]] int watchdogIntervalMs();

} // namespace SystemdNotifier
EOF

echo "Created src/SystemdNotifier.h"