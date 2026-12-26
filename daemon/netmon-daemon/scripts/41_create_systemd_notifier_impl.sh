#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${DAEMON_DIR}/src/SystemdNotifier.cpp"
/**
 * @file SystemdNotifier.cpp
 * @brief Implementation of POSIX $NOTIFY_SOCKET datagram reporting for systemd Type=notify units.
 */
#include "SystemdNotifier.h"

#include <QtGlobal>
#include <algorithm>
#include <cstddef>
#include <cstring>
#include <limits>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

namespace {

struct FdGuard {
    int fd{-1};
    explicit FdGuard(int f = -1) noexcept : fd(f) {}
    ~FdGuard()
    {
        if (fd >= 0) {
            ::close(fd);
        }
    }
    FdGuard(const FdGuard &) = delete;
    FdGuard &operator=(const FdGuard &) = delete;
};

} // namespace

namespace SystemdNotifier {

bool notify(const QByteArray &state)
{
    if (state.isEmpty()) {
        return false;
    }

    const QByteArray socketPath = qgetenv("NOTIFY_SOCKET");
    if (socketPath.size() < 2) {
        return false;
    }

    if (socketPath.at(0) != '/' && socketPath.at(0) != '@') {
        return false;
    }

    sockaddr_un addr{};
    addr.sun_family = AF_UNIX;

    const std::size_t pathLen = static_cast<std::size_t>(socketPath.size());
    if (pathLen >= sizeof(addr.sun_path)) {
        return false;
    }

    std::memcpy(addr.sun_path, socketPath.constData(), pathLen);
    socklen_t addrLen = static_cast<socklen_t>(offsetof(sockaddr_un, sun_path) + pathLen);

    if (socketPath.at(0) == '@') {
        // Abstract Unix socket namespace uses a leading NUL byte without trailing NUL.
        addr.sun_path[0] = '\0';
    } else {
        addrLen += 1;
    }

    FdGuard sock{::socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0)};
    if (sock.fd < 0) {
        return false;
    }

    const ssize_t sent = ::sendto(
        sock.fd,
        state.constData(),
        static_cast<std::size_t>(state.size()),
        MSG_NOSIGNAL,
        reinterpret_cast<const sockaddr *>(&addr),
        addrLen
    );

    return sent == state.size();
}

bool notifyReady(const QString &status)
{
    QByteArray payload("READY=1\n");
    if (!status.isEmpty()) {
        payload.append("STATUS=");
        payload.append(status.toUtf8());
        payload.append('\n');
    }
    return notify(payload);
}

bool notifyWatchdog()
{
    return notify(QByteArrayLiteral("WATCHDOG=1\n"));
}

bool notifyStopping()
{
    return notify(QByteArrayLiteral("STOPPING=1\n"));
}

int watchdogIntervalMs()
{
    const QByteArray pidEnv = qgetenv("WATCHDOG_PID");
    if (!pidEnv.isEmpty()) {
        bool okPid = false;
        const qint64 targetPid = pidEnv.toLongLong(&okPid);
        if (!okPid || targetPid != static_cast<qint64>(::getpid())) {
            return 0;
        }
    }

    const QByteArray usecEnv = qgetenv("WATCHDOG_USEC");
    if (usecEnv.isEmpty()) {
        return 0;
    }

    bool okUsec = false;
    const quint64 usec = usecEnv.toULongLong(&okUsec);
    if (!okUsec || usec == 0) {
        return 0;
    }

    // Ping at half the watchdog timeout (minimum 100 ms) so event-loop jitter stays safe.
    const quint64 halfMs = std::max<quint64>(100, usec / 2000ULL);
    return static_cast<int>(std::min<quint64>(halfMs, static_cast<quint64>(std::numeric_limits<int>::max())));
}

} // namespace SystemdNotifier
EOF

echo "Created src/SystemdNotifier.cpp"