#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/ConnectionMonitor.cpp"

if [[ ! -d "${DAEMON_DIR}/src" ]]; then
    echo "Error: source directory not found: ${DAEMON_DIR}/src" >&2
    exit 1
fi

echo "Updating ${TARGET_FILE}..."

cat <<'EOF_NETMON_CPP' > "${TARGET_FILE}"
/**
 * @file ConnectionMonitor.cpp
 * @brief Host TCP monitoring via Linux NETLINK_SOCK_DIAG (with /proc/net/tcp fallback)
 *        and POSIX ::readlink process attribution.
 */
#include "ConnectionMonitor.h"

#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTextStream>

#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <cstddef>
#include <cstring>
#include <linux/inet_diag.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <netinet/in.h>
#include <string_view>
#include <sys/socket.h>
#include <unistd.h>

namespace {

// Cap emitted cmdline strings to keep WebSocket telemetry frames bounded.
constexpr qsizetype kMaxCmdlineLength = 240;

// Linux TCP state constants (from net/tcp_states.h; avoids including <netinet/tcp.h> alongside <linux/tcp.h>).
constexpr quint32 kTcpEstablished = 1;
constexpr quint32 kTcpSynSent = 2;

struct FdGuard {
    int fd{-1};
    ~FdGuard()
    {
        if (fd >= 0) {
            ::close(fd);
        }
    }
    FdGuard(const FdGuard &) = delete;
    FdGuard &operator=(const FdGuard &) = delete;
};

bool isGenericRuntime(const QString &commLower)
{
    static const QSet<QString> kRuntimes = {
        QStringLiteral("node"),
        QStringLiteral("nodejs"),
        QStringLiteral("python"),
        QStringLiteral("python3"),
        QStringLiteral("java"),
        QStringLiteral("ruby"),
        QStringLiteral("perl"),
        QStringLiteral("bun"),
        QStringLiteral("deno"),
        QStringLiteral("sh"),
        QStringLiteral("bash"),
        QStringLiteral("electron"),
    };
    return kRuntimes.contains(commLower);
}

bool isGenericScriptStem(const QString &stemLower)
{
    static const QSet<QString> kStems = {
        QStringLiteral("server"),
        QStringLiteral("index"),
        QStringLiteral("main"),
        QStringLiteral("app"),
        QStringLiteral("cli"),
        QStringLiteral("run"),
        QStringLiteral("start"),
        QStringLiteral("entry"),
    };
    return kStems.contains(stemLower);
}

bool isGenericDirName(const QString &dirLower)
{
    static const QSet<QString> kDirs = {
        QString(),
        QStringLiteral("."),
        QStringLiteral("/"),
        QStringLiteral("src"),
        QStringLiteral("dist"),
        QStringLiteral("build"),
        QStringLiteral("out"),
        QStringLiteral("bin"),
        QStringLiteral("lib"),
        QStringLiteral("libexec"),
        QStringLiteral("app"),
        QStringLiteral("server"),
        QStringLiteral("usr"),
        QStringLiteral("opt"),
        QStringLiteral("share"),
    };
    return kDirs.contains(dirLower);
}

// Runtime flags that take a separate following argument which must not be mistaken for the target script.
bool flagConsumesNextArg(const QString &arg)
{
    static const QSet<QString> kValueFlags = {
        QStringLiteral("-r"),
        QStringLiteral("--require"),
        QStringLiteral("--import"),
        QStringLiteral("--loader"),
        QStringLiteral("-cp"),
        QStringLiteral("-classpath"),
        QStringLiteral("--class-path"),
        QStringLiteral("-D"),
        QStringLiteral("-c"),
        QStringLiteral("-e"),
        QStringLiteral("--eval"),
    };
    return kValueFlags.contains(arg);
}

QString stripKnownExtension(const QString &fileName)
{
    static const QStringList kExtensions = {
        QStringLiteral(".mjs"),
        QStringLiteral(".cjs"),
        QStringLiteral(".mts"),
        QStringLiteral(".cts"),
        QStringLiteral(".js"),
        QStringLiteral(".ts"),
        QStringLiteral(".py"),
        QStringLiteral(".jar"),
        QStringLiteral(".rb"),
        QStringLiteral(".pl"),
        QStringLiteral(".sh"),
    };

    for (const QString &ext : kExtensions) {
        if (fileName.endsWith(ext, Qt::CaseInsensitive) && fileName.size() > ext.size()) {
            return fileName.left(fileName.size() - ext.size());
        }
    }
    return fileName;
}

QString extractTargetLabel(const QString &target)
{
    // 1. Flatpak /app/libexec/<app>/...
    const QString libexecMarker = QStringLiteral("/app/libexec/");
    const qsizetype libexecIdx = target.indexOf(libexecMarker);
    if (libexecIdx != -1) {
        const QString tail = target.mid(libexecIdx + libexecMarker.size());
        const QString appName = tail.section(QLatin1Char('/'), 0, 0).trimmed();
        if (!appName.isEmpty()) {
            return appName.toLower();
        }
    }

    // 2. node_modules/.bin/<tool>
    const QString binMarker = QStringLiteral("node_modules/.bin/");
    const qsizetype binIdx = target.indexOf(binMarker);
    if (binIdx != -1) {
        const QString toolName = target.mid(binIdx + binMarker.size()).section(QLatin1Char('/'), 0, 0).trimmed();
        if (!toolName.isEmpty()) {
            return toolName.toLower();
        }
    }

    const QFileInfo info(target);
    const QString stem = stripKnownExtension(info.fileName()).trimmed();
    if (stem.isEmpty()) {
        return QString();
    }

    // 3. For generic script names (e.g. server.js, index.js), prefer parent directory name
    if (isGenericScriptStem(stem.toLower())) {
        const QString parentDir = info.dir().dirName().trimmed();
        if (!isGenericDirName(parentDir.toLower())) {
            return parentDir.toLower();
        }
    }

    return stem.toLower();
}

QString formatCmdline(const QStringList &args)
{
    QString joined = args.join(QLatin1Char(' ')).trimmed();
    if (joined.size() > kMaxCmdlineLength) {
        joined = joined.left(kMaxCmdlineLength - 3) + QStringLiteral("...");
    }
    return joined;
}

QString tcpStateToString(quint32 state)
{
    if (state == kTcpEstablished) {
        return QStringLiteral("ESTABLISHED");
    }
    if (state == kTcpSynSent) {
        return QStringLiteral("SYN_SENT");
    }
    return QStringLiteral("UNKNOWN");
}

} // namespace

ConnectionMonitor::ConnectionMonitor(int scanIntervalMs, QObject *parent)
    : QObject(parent),
      m_scanIntervalMs(scanIntervalMs),
      m_scanTimer(new QTimer(this))
{
    connect(m_scanTimer, &QTimer::timeout, this, &ConnectionMonitor::scanSockets);
}

ConnectionMonitor::~ConnectionMonitor()
{
    stop();
}

bool ConnectionMonitor::start()
{
    if (m_scanTimer->isActive()) {
        return true;
    }

    qInfo() << "Starting ConnectionMonitor with interval:" << m_scanIntervalMs << "ms";
    m_scanTimer->start(m_scanIntervalMs);
    scanSockets();
    return true;
}

void ConnectionMonitor::stop()
{
    if (m_scanTimer && m_scanTimer->isActive()) {
        m_scanTimer->stop();
        qInfo() << "ConnectionMonitor stopped.";
    }
}

bool ConnectionMonitor::isPublicRoutable(const QHostAddress &addr)
{
    if (addr.isNull() || addr.isLoopback() || addr.isLinkLocal() ||
        addr.isMulticast() || addr == QHostAddress::AnyIPv4) {
        return false;
    }

    // IPv4-only bitmask checks; IPv6 tables are not parsed yet.
    const quint32 ipv4 = addr.toIPv4Address();

    // 10.0.0.0/8
    if ((ipv4 & 0xFF000000) == 0x0A000000) return false;
    // 172.16.0.0/12
    if ((ipv4 & 0xFFF00000) == 0xAC100000) return false;
    // 192.168.0.0/16
    if ((ipv4 & 0xFFFF0000) == 0xC0A80000) return false;
    // 100.64.0.0/10 (Carrier-Grade NAT)
    if ((ipv4 & 0xFFC00000) == 0x64400000) return false;

    return true;
}

QString ConnectionMonitor::deriveProcessName(
    const QString &comm,
    const QStringList &args,
    const QString &flatpakId)
{
    const QString commTrimmed = comm.trimmed();
    const QString commLower = commTrimmed.toLower();

    // Non-runtime native binaries keep their comm name (chrome, code, curl, firefox, etc.)
    if (!commLower.isEmpty() && !isGenericRuntime(commLower)) {
        return commTrimmed;
    }

    // Prefer Flatpak app ID when running a generic runtime inside a Flatpak sandbox
    if (!flatpakId.isEmpty()) {
        const QString lastSegment = flatpakId.section(QLatin1Char('.'), -1).trimmed();
        if (!lastSegment.isEmpty()) {
            return lastSegment.toLower();
        }
    }

    // Inspect cmdline arguments for target script, jar, or module
    for (qsizetype i = 1; i < args.size(); ++i) {
        const QString &arg = args[i];
        if (arg.isEmpty()) {
            continue;
        }

        if (arg == QStringLiteral("-jar") || arg == QStringLiteral("-m")) {
            if (i + 1 < args.size() && !args[i + 1].isEmpty()) {
                const QString label = (arg == QStringLiteral("-m"))
                    ? args[i + 1].trimmed().toLower()
                    : extractTargetLabel(args[i + 1]);
                if (!label.isEmpty()) {
                    return label;
                }
            }
            continue;
        }

        if (flagConsumesNextArg(arg)) {
            ++i;
            continue;
        }

        if (arg.startsWith(QLatin1Char('-'))) {
            continue;
        }

        const QString label = extractTargetLabel(arg);
        if (!label.isEmpty()) {
            return label;
        }
    }

    return commTrimmed.isEmpty() ? QStringLiteral("unknown") : commTrimmed;
}

void ConnectionMonitor::scanSockets()
{
    QList<RawSocketRecord> records;
    if (!queryNetlinkTcp(records)) {
        if (!m_netlinkFallbackWarned) {
            qWarning() << "NETLINK_SOCK_DIAG unavailable; falling back to /proc/net/tcp (byte counters disabled).";
            m_netlinkFallbackWarned = true;
        }
        // Clear any partial records collected before a Netlink error.
        records.clear();
        if (!parseTcpTable(QStringLiteral("/proc/net/tcp"), records)) {
            return;
        }
    }

    reconcileRecords(records, QDateTime::currentMSecsSinceEpoch());
}

bool ConnectionMonitor::queryNetlinkTcp(QList<RawSocketRecord> &outRecords) const
{
    FdGuard sock{::socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_SOCK_DIAG)};
    if (sock.fd < 0) {
        return false;
    }

    struct {
        nlmsghdr nlh;
        inet_diag_req_v2 req;
    } request{};

    request.nlh.nlmsg_len = sizeof(request);
    request.nlh.nlmsg_type = SOCK_DIAG_BY_FAMILY;
    request.nlh.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    request.req.sdiag_family = AF_INET;
    request.req.sdiag_protocol = IPPROTO_TCP;
    request.req.idiag_ext = (1U << (INET_DIAG_INFO - 1));
    request.req.idiag_states = (1U << kTcpEstablished) | (1U << kTcpSynSent);

    sockaddr_nl kernelAddr{};
    kernelAddr.nl_family = AF_NETLINK;

    const ssize_t sent = ::sendto(
        sock.fd,
        &request,
        sizeof(request),
        0,
        reinterpret_cast<const sockaddr *>(&kernelAddr),
        sizeof(kernelAddr)
    );
    if (sent != static_cast<ssize_t>(sizeof(request))) {
        return false;
    }

    alignas(nlmsghdr) char buffer[16384];

    for (;;) {
        const ssize_t received = ::recv(sock.fd, buffer, sizeof(buffer), 0);
        if (received < 0) {
            if (errno == EINTR) {
                continue;
            }
            return false;
        }
        if (received == 0) {
            break;
        }

        int remaining = static_cast<int>(received);
        for (const auto *nlh = reinterpret_cast<const nlmsghdr *>(buffer);
             NLMSG_OK(nlh, remaining);
             nlh = NLMSG_NEXT(nlh, remaining)) {
            if (nlh->nlmsg_type == NLMSG_DONE) {
                return true;
            }

            if (nlh->nlmsg_type == NLMSG_ERROR) {
                if (nlh->nlmsg_len < NLMSG_LENGTH(sizeof(nlmsgerr))) {
                    return false;
                }
                const auto *err = static_cast<const nlmsgerr *>(NLMSG_DATA(nlh));
                if (err->error == 0) {
                    continue; // ACK message
                }
                return false;
            }

            if (nlh->nlmsg_len < NLMSG_LENGTH(sizeof(inet_diag_msg))) {
                continue;
            }

            const auto *diag = static_cast<const inet_diag_msg *>(NLMSG_DATA(nlh));
            if (diag->idiag_family != AF_INET) {
                continue;
            }

            // Netlink inet_diag_sockid fields are in network byte order.
            const QHostAddress remoteAddr(ntohl(diag->id.idiag_dst[0]));
            if (!isPublicRoutable(remoteAddr)) {
                continue;
            }

            if (diag->idiag_state != kTcpEstablished && diag->idiag_state != kTcpSynSent) {
                continue;
            }

            RawSocketRecord rec;
            rec.localAddr = QHostAddress(ntohl(diag->id.idiag_src[0]));
            rec.localPort = ntohs(diag->id.idiag_sport);
            rec.remoteAddr = remoteAddr;
            rec.remotePort = ntohs(diag->id.idiag_dport);
            rec.state = tcpStateToString(diag->idiag_state);
            rec.inode = diag->idiag_inode;

            const auto *attrBase = reinterpret_cast<const char *>(diag) + NLMSG_ALIGN(sizeof(inet_diag_msg));
            int attrLen = static_cast<int>(nlh->nlmsg_len - NLMSG_LENGTH(sizeof(inet_diag_msg)));

            for (const auto *attr = reinterpret_cast<const rtattr *>(attrBase);
                 RTA_OK(attr, attrLen);
                 attr = RTA_NEXT(attr, attrLen)) {
                if (attr->rta_type != INET_DIAG_INFO) {
                    continue;
                }

                // Kernel tcp_info may be shorter than compile-time headers; memcpy avoids UB and OOB reads.
                tcp_info info{};
                const std::size_t payloadLen = static_cast<std::size_t>(RTA_PAYLOAD(attr));
                const std::size_t copyLen = std::min(sizeof(info), payloadLen);
                std::memcpy(&info, RTA_DATA(attr), copyLen);

                if (payloadLen >= offsetof(tcp_info, tcpi_bytes_acked) + sizeof(info.tcpi_bytes_acked)) {
                    rec.bytesSent = static_cast<quint64>(info.tcpi_bytes_acked);
                }
                if (payloadLen >= offsetof(tcp_info, tcpi_bytes_received) + sizeof(info.tcpi_bytes_received)) {
                    rec.bytesReceived = static_cast<quint64>(info.tcpi_bytes_received);
                }
            }

            outRecords.append(rec);
        }
    }

    return true;
}

bool ConnectionMonitor::parseTcpTable(const QString &filePath, QList<RawSocketRecord> &outRecords) const
{
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return false;
    }

    QTextStream in(&file);
    in.readLine(); // Skip column header row

    while (!in.atEnd()) {
        const QString line = in.readLine().trimmed();
        const QStringList tokens = line.split(QLatin1Char(' '), Qt::SkipEmptyParts);

        if (tokens.size() < 10) {
            continue;
        }

        const QString stateHex = tokens[3];
        // 01 = TCP_ESTABLISHED, 02 = TCP_SYN_SENT
        if (stateHex != QStringLiteral("01") && stateHex != QStringLiteral("02")) {
            continue;
        }

        // 1. Remote IP & Port
        const QStringList remParts = tokens[2].split(QLatin1Char(':'));
        if (remParts.size() != 2) continue;

        bool ok = false;
        const quint32 rawRemIp = remParts[0].toUInt(&ok, 16);
        const quint16 remPort = static_cast<quint16>(remParts[1].toUShort(&ok, 16));

        // /proc/net/tcp encodes IPv4 addresses in little-endian hex on x86; swap bytes for QHostAddress.
        const quint32 hostOrderIp = ((rawRemIp & 0xFF) << 24) |
                                    (((rawRemIp >> 8) & 0xFF) << 16) |
                                    (((rawRemIp >> 16) & 0xFF) << 8) |
                                    ((rawRemIp >> 24) & 0xFF);

        const QHostAddress remoteAddr(hostOrderIp);
        if (!isPublicRoutable(remoteAddr)) {
            continue;
        }

        // 2. Local IP & Port
        const QStringList localParts = tokens[1].split(QLatin1Char(':'));
        if (localParts.size() != 2) continue;

        const quint32 rawLocIp = localParts[0].toUInt(&ok, 16);
        const quint16 localPort = static_cast<quint16>(localParts[1].toUShort(&ok, 16));
        const quint32 hostOrderLocIp = ((rawLocIp & 0xFF) << 24) |
                                       (((rawLocIp >> 8) & 0xFF) << 16) |
                                       (((rawLocIp >> 16) & 0xFF) << 8) |
                                       ((rawLocIp >> 24) & 0xFF);
        const QHostAddress localAddr(hostOrderLocIp);

        // 3. Socket Inode
        const quint64 inode = tokens[9].toULongLong(&ok);

        RawSocketRecord rec;
        rec.localAddr = localAddr;
        rec.localPort = localPort;
        rec.remoteAddr = remoteAddr;
        rec.remotePort = remPort;
        rec.state = (stateHex == QStringLiteral("01"))
            ? QStringLiteral("ESTABLISHED")
            : QStringLiteral("SYN_SENT");
        rec.inode = inode;
        outRecords.append(rec);
    }

    return true;
}

void ConnectionMonitor::reconcileRecords(const QList<RawSocketRecord> &records, qint64 nowMs)
{
    QSet<QString> currentIterationKeys;
    QList<SocketTrafficSample> trafficSamples;

    for (const RawSocketRecord &rec : records) {
        HostConnection conn;
        conn.localIp = rec.localAddr.toString();
        conn.localPort = rec.localPort;
        conn.remoteIp = rec.remoteAddr.toString();
        conn.remotePort = rec.remotePort;
        conn.state = rec.state;
        conn.bytesSent = rec.bytesSent;
        conn.bytesReceived = rec.bytesReceived;

        const QString connKey = conn.key();
        if (currentIterationKeys.contains(connKey)) {
            continue;
        }
        currentIterationKeys.insert(connKey);

        auto existing = m_activeConnections.find(connKey);
        if (existing == m_activeConnections.end()) {
            const ProcessInfo proc = resolveProcessForInode(rec.inode);
            conn.pid = proc.pid;
            conn.processName = proc.name;
            conn.rawProcess = proc.rawName;
            conn.cmdline = proc.cmdline;

            m_activeConnections.insert(connKey, TrackedSocketState{
                rec.bytesSent,
                rec.bytesReceived,
                nowMs,
            });

            emit outboundConnectionDetected(conn);
        } else {
            TrackedSocketState &prev = existing.value();
            const quint64 deltaSent = (rec.bytesSent >= prev.bytesSent) ? (rec.bytesSent - prev.bytesSent) : 0;
            const quint64 deltaRecv = (rec.bytesReceived >= prev.bytesReceived) ? (rec.bytesReceived - prev.bytesReceived) : 0;
            const qint64 elapsedMs = nowMs - prev.lastSampleMs;

            prev.bytesSent = rec.bytesSent;
            prev.bytesReceived = rec.bytesReceived;
            prev.lastSampleMs = nowMs;

            if (deltaSent > 0 || deltaRecv > 0) {
                SocketTrafficSample sample;
                sample.key = connKey;
                sample.bytesSent = rec.bytesSent;
                sample.bytesReceived = rec.bytesReceived;
                sample.bytesPerSec = (elapsedMs > 0)
                    ? (static_cast<double>(deltaSent + deltaRecv) * 1000.0 / static_cast<double>(elapsedMs))
                    : 0.0;
                trafficSamples.append(sample);
            }
        }
    }

    if (!trafficSamples.isEmpty()) {
        emit trafficUpdated(trafficSamples);
    }

    for (auto it = m_activeConnections.begin(); it != m_activeConnections.end(); ) {
        if (!currentIterationKeys.contains(it.key())) {
            const QString closedKey = it.key();
            it = m_activeConnections.erase(it);
            emit connectionClosed(closedKey);
        } else {
            ++it;
        }
    }
}

QStringList ConnectionMonitor::readCmdlineArgs(const QString &pidStr)
{
    QFile cmdFile(QStringLiteral("/proc/%1/cmdline").arg(pidStr));
    if (!cmdFile.open(QIODevice::ReadOnly)) {
        return {};
    }

    const QByteArray raw = cmdFile.readAll();
    if (raw.isEmpty()) {
        return {};
    }

    QStringList args;
    // /proc/<pid>/cmdline entries are NUL-separated.
    const QList<QByteArray> parts = raw.split('\0');
    args.reserve(parts.size());
    for (const QByteArray &part : parts) {
        if (!part.isEmpty()) {
            args.append(QString::fromUtf8(part));
        }
    }
    return args;
}

QString ConnectionMonitor::readFlatpakId(const QString &pidStr)
{
    QFile envFile(QStringLiteral("/proc/%1/environ").arg(pidStr));
    if (!envFile.open(QIODevice::ReadOnly)) {
        return {};
    }

    const QByteArray raw = envFile.readAll();
    constexpr std::string_view kPrefix = "FLATPAK_ID=";

    // /proc/<pid>/environ entries are NUL-separated KEY=VALUE pairs; unreadable for non-owned PIDs.
    const QList<QByteArray> entries = raw.split('\0');
    for (const QByteArray &entry : entries) {
        if (entry.startsWith(kPrefix.data())) {
            return QString::fromUtf8(entry.mid(static_cast<qsizetype>(kPrefix.size()))).trimmed();
        }
    }
    return {};
}

ProcessInfo ConnectionMonitor::resolveProcessForInode(quint64 inode)
{
    ProcessInfo info;
    if (inode == 0) {
        info.name = QStringLiteral("kernel");
        info.rawName = info.name;
        return info;
    }

    const QByteArray targetSocketBytes = QStringLiteral("socket:[%1]").arg(inode).toLatin1();
    const std::string_view targetView(targetSocketBytes.constData(), static_cast<size_t>(targetSocketBytes.size()));

    const QDir procDir(QStringLiteral("/proc"));
    const QStringList pids = procDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot);

    char linkBuf[256];

    // Linear scan over /proc/<pid>/fd; other users' fd directories fail silently without privileges.
    for (const QString &pidStr : pids) {
        bool isNumber = false;
        const qint64 pid = pidStr.toLongLong(&isNumber);
        if (!isNumber) {
            continue;
        }

        const QString fdPath = QStringLiteral("/proc/%1/fd").arg(pidStr);
        const QDir fdDir(fdPath);
        const QStringList fds = fdDir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot);

        for (const QString &fd : fds) {
            const QByteArray linkPath = QStringLiteral("%1/%2").arg(fdPath, fd).toLatin1();

            // Workaround: use POSIX ::readlink because Qt QDir::Files / symLinkTarget()
            // mishandle virtual socket symlinks under /proc/<pid>/fd/.
            const ssize_t len = ::readlink(linkPath.constData(), linkBuf, sizeof(linkBuf) - 1);
            if (len > 0) {
                linkBuf[len] = '\0';
                if (std::string_view(linkBuf, static_cast<size_t>(len)) == targetView) {
                    info.pid = pid;

                    QFile commFile(QStringLiteral("/proc/%1/comm").arg(pidStr));
                    if (commFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
                        info.rawName = QString::fromUtf8(commFile.readAll()).trimmed();
                    } else {
                        info.rawName = QStringLiteral("pid:") + pidStr;
                    }

                    const QStringList args = readCmdlineArgs(pidStr);
                    const QString flatpakId = readFlatpakId(pidStr);
                    info.cmdline = formatCmdline(args);
                    info.name = deriveProcessName(info.rawName, args, flatpakId);
                    return info;
                }
            }
        }
    }

    info.name = QStringLiteral("unknown");
    info.rawName = info.name;
    return info;
}
EOF_NETMON_CPP

echo "Done. Rebuild with: cmake --build \"${DAEMON_DIR}/builds/Qt-6.11.2-linux-g++-x86_64_from_PATH/Debug\""