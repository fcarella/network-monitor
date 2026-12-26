#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${DAEMON_DIR}/src/ConnectionMonitor.cpp"
/**
 * @file ConnectionMonitor.cpp
 * @brief Dual-stack (IPv4 + IPv6) host TCP monitoring via Linux NETLINK_SOCK_DIAG
 *        (with /proc/net/tcp and /proc/net/tcp6 fallback) and POSIX ::opendir/::readlinkat attribution.
 */
#include "ConnectionMonitor.h"

#include <QAbstractSocket>
#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTextStream>

#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <charconv>
#include <cstddef>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <linux/inet_diag.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <netinet/in.h>
#include <string_view>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

namespace {

// Cap emitted cmdline strings to keep WebSocket telemetry frames bounded.
constexpr qsizetype kMaxCmdlineLength = 240;

// Linux TCP state constants (from net/tcp_states.h; avoids including <netinet/tcp.h> alongside <linux/tcp.h>).
constexpr quint32 kTcpEstablished = 1;
constexpr quint32 kTcpSynSent = 2;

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

struct DirGuard {
    DIR *dir{nullptr};
    explicit DirGuard(const char *path) noexcept : dir(::opendir(path)) {}
    ~DirGuard()
    {
        if (dir != nullptr) {
            ::closedir(dir);
        }
    }
    DirGuard(const DirGuard &) = delete;
    DirGuard &operator=(const DirGuard &) = delete;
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

bool parseProcIpv4Hex(const QString &hex8, QHostAddress &outAddr)
{
    bool ok = false;
    const quint32 rawIp = hex8.toUInt(&ok, 16);
    if (!ok) {
        return false;
    }

    // /proc/net/tcp encodes IPv4 addresses in little-endian hex on x86; swap bytes for QHostAddress.
    const quint32 hostOrderIp = ((rawIp & 0xFFU) << 24) |
                                (((rawIp >> 8) & 0xFFU) << 16) |
                                (((rawIp >> 16) & 0xFFU) << 8) |
                                ((rawIp >> 24) & 0xFFU);
    outAddr = QHostAddress(hostOrderIp);
    return true;
}

bool parseProcIpv6Hex(const QString &hex32, QHostAddress &outAddr)
{
    if (hex32.size() != 32) {
        return false;
    }

    Q_IPV6ADDR v6{};
    // /proc/net/tcp6 prints four little-endian 32-bit hex words on x86; unswap each 4-byte word.
    for (int wordIdx = 0; wordIdx < 4; ++wordIdx) {
        bool ok = false;
        const quint32 word = hex32.mid(wordIdx * 8, 8).toUInt(&ok, 16);
        if (!ok) {
            return false;
        }
        v6.c[wordIdx * 4 + 0] = static_cast<quint8>(word & 0xFFU);
        v6.c[wordIdx * 4 + 1] = static_cast<quint8>((word >> 8) & 0xFFU);
        v6.c[wordIdx * 4 + 2] = static_cast<quint8>((word >> 16) & 0xFFU);
        v6.c[wordIdx * 4 + 3] = static_cast<quint8>((word >> 24) & 0xFFU);
    }

    outAddr = ConnectionMonitor::normalizeAddress(QHostAddress(v6));
    return true;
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

    qInfo() << "Starting ConnectionMonitor (Dual-Stack NETLINK_SOCK_DIAG + tcp_info) with interval:"
            << m_scanIntervalMs << "ms";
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

QHostAddress ConnectionMonitor::normalizeAddress(const QHostAddress &address)
{
    if (address.protocol() == QAbstractSocket::IPv6Protocol) {
        bool ok = false;
        const quint32 ipv4 = address.toIPv4Address(&ok);
        if (ok) {
            return QHostAddress(ipv4);
        }
    }
    return address;
}

bool ConnectionMonitor::isPublicRoutable(const QHostAddress &address)
{
    const QHostAddress addr = normalizeAddress(address);

    if (addr.isNull() || addr.isLoopback() || addr.isLinkLocal() ||
        addr.isMulticast() || addr.isBroadcast() ||
        addr == QHostAddress::AnyIPv4 || addr == QHostAddress::AnyIPv6) {
        return false;
    }

    if (addr.protocol() == QAbstractSocket::IPv4Protocol) {
        const quint32 ipv4 = addr.toIPv4Address();

        // 0.0.0.0/8 ("this network")
        if ((ipv4 & 0xFF000000U) == 0x00000000U) return false;
        // 10.0.0.0/8
        if ((ipv4 & 0xFF000000U) == 0x0A000000U) return false;
        // 172.16.0.0/12
        if ((ipv4 & 0xFFF00000U) == 0xAC100000U) return false;
        // 192.168.0.0/16
        if ((ipv4 & 0xFFFF0000U) == 0xC0A80000U) return false;
        // 100.64.0.0/10 (Carrier-Grade NAT)
        if ((ipv4 & 0xFFC00000U) == 0x64400000U) return false;

        return true;
    }

    if (addr.protocol() == QAbstractSocket::IPv6Protocol) {
        const Q_IPV6ADDR v6 = addr.toIPv6Address();

        // Require IANA Global Unicast (2000::/3); excludes ::/128, ::1, fc00::/7 ULA, fe80::/10, ff00::/8.
        if ((v6.c[0] & 0xE0U) != 0x20U) {
            return false;
        }

        // Exclude RFC 3849 documentation prefix (2001:db8::/32).
        if (v6.c[0] == 0x20U && v6.c[1] == 0x01U && v6.c[2] == 0x0DU && v6.c[3] == 0xB8U) {
            return false;
        }

        return true;
    }

    return false;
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
            qWarning() << "NETLINK_SOCK_DIAG unavailable; falling back to /proc/net/tcp{,6} (byte counters disabled).";
            m_netlinkFallbackWarned = true;
        }
        // Clear any partial records collected before a Netlink error.
        records.clear();
        const bool ok4 = parseTcpTable(QStringLiteral("/proc/net/tcp"), records);
        const bool ok6 = parseTcp6Table(QStringLiteral("/proc/net/tcp6"), records);
        if (!ok4 && !ok6) {
            return;
        }
    }

    reconcileRecords(records, QDateTime::currentMSecsSinceEpoch());
}

bool ConnectionMonitor::queryNetlinkTcp(QList<RawSocketRecord> &outRecords) const
{
    // IPv4 Netlink failure triggers /proc fallback; AF_INET6 failure alone is tolerated when IPv6 is disabled.
    if (!queryNetlinkFamily(AF_INET, outRecords)) {
        return false;
    }

    (void)queryNetlinkFamily(AF_INET6, outRecords);
    return true;
}

bool ConnectionMonitor::queryNetlinkFamily(quint8 family, QList<RawSocketRecord> &outRecords) const
{
    FdGuard sock{::socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_SOCK_DIAG)};
    if (sock.fd < 0) {
        return false;
    }

    struct timeval timeout{};
    timeout.tv_sec = 0;
    timeout.tv_usec = 500000;
    ::setsockopt(sock.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));

    struct {
        nlmsghdr nlh;
        inet_diag_req_v2 req;
    } request{};

    request.nlh.nlmsg_len = sizeof(request);
    request.nlh.nlmsg_type = SOCK_DIAG_BY_FAMILY;
    request.nlh.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    request.req.sdiag_family = family;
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
            if (diag->idiag_family != family) {
                continue;
            }

            if (diag->idiag_state != kTcpEstablished && diag->idiag_state != kTcpSynSent) {
                continue;
            }

            QHostAddress localAddr;
            QHostAddress remoteAddr;

            // Netlink inet_diag_sockid fields are in network byte order.
            if (diag->idiag_family == AF_INET) {
                localAddr = QHostAddress(ntohl(diag->id.idiag_src[0]));
                remoteAddr = QHostAddress(ntohl(diag->id.idiag_dst[0]));
            } else if (diag->idiag_family == AF_INET6) {
                Q_IPV6ADDR src6{};
                Q_IPV6ADDR dst6{};
                std::memcpy(src6.c, diag->id.idiag_src, sizeof(src6.c));
                std::memcpy(dst6.c, diag->id.idiag_dst, sizeof(dst6.c));
                localAddr = normalizeAddress(QHostAddress(src6));
                remoteAddr = normalizeAddress(QHostAddress(dst6));
            } else {
                continue;
            }

            if (!isPublicRoutable(remoteAddr)) {
                continue;
            }

            RawSocketRecord rec;
            rec.localAddr = localAddr;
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
        if (stateHex != QStringLiteral("01") && stateHex != QStringLiteral("02")) {
            continue;
        }

        const QStringList remParts = tokens[2].split(QLatin1Char(':'));
        const QStringList localParts = tokens[1].split(QLatin1Char(':'));
        if (remParts.size() != 2 || localParts.size() != 2) {
            continue;
        }

        QHostAddress remoteAddr;
        QHostAddress localAddr;
        if (!parseProcIpv4Hex(remParts[0], remoteAddr) || !parseProcIpv4Hex(localParts[0], localAddr)) {
            continue;
        }

        if (!isPublicRoutable(remoteAddr)) {
            continue;
        }

        bool okPortRem = false;
        bool okPortLoc = false;
        bool okInode = false;
        const quint16 remPort = static_cast<quint16>(remParts[1].toUShort(&okPortRem, 16));
        const quint16 localPort = static_cast<quint16>(localParts[1].toUShort(&okPortLoc, 16));
        const quint64 inode = tokens[9].toULongLong(&okInode);
        if (!okPortRem || !okPortLoc || !okInode) {
            continue;
        }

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

bool ConnectionMonitor::parseTcp6Table(const QString &filePath, QList<RawSocketRecord> &outRecords) const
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
        if (stateHex != QStringLiteral("01") && stateHex != QStringLiteral("02")) {
            continue;
        }

        const QStringList remParts = tokens[2].split(QLatin1Char(':'));
        const QStringList localParts = tokens[1].split(QLatin1Char(':'));
        if (remParts.size() != 2 || localParts.size() != 2) {
            continue;
        }

        QHostAddress remoteAddr;
        QHostAddress localAddr;
        if (!parseProcIpv6Hex(remParts[0], remoteAddr) || !parseProcIpv6Hex(localParts[0], localAddr)) {
            continue;
        }

        if (!isPublicRoutable(remoteAddr)) {
            continue;
        }

        bool okPortRem = false;
        bool okPortLoc = false;
        bool okInode = false;
        const quint16 remPort = static_cast<quint16>(remParts[1].toUShort(&okPortRem, 16));
        const quint16 localPort = static_cast<quint16>(localParts[1].toUShort(&okPortLoc, 16));
        const quint64 inode = tokens[9].toULongLong(&okInode);
        if (!okPortRem || !okPortLoc || !okInode) {
            continue;
        }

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

    DirGuard procDir("/proc");
    if (procDir.dir == nullptr) {
        info.name = QStringLiteral("unknown");
        info.rawName = info.name;
        return info;
    }

    char linkBuf[256];

    // Use POSIX ::opendir/::readdir/::readlinkat instead of QDir::entryList because QDir::AllEntries
    // filters out S_IFSOCK virtual socket links and invokes stat() checks across UIDs.
    while (const dirent *pidEntry = ::readdir(procDir.dir)) {
        const std::string_view pidName(pidEntry->d_name);
        qint64 pid = 0;
        const auto [ptr, ec] = std::from_chars(pidName.data(), pidName.data() + pidName.size(), pid);
        if (ec != std::errc{} || ptr != pidName.data() + pidName.size() || pid <= 0) {
            continue;
        }

        const QByteArray fdPath = QByteArrayLiteral("/proc/") + pidEntry->d_name + QByteArrayLiteral("/fd");
        DirGuard fdDir(fdPath.constData());
        if (fdDir.dir == nullptr) {
            continue;
        }

        const int fdDirFd = ::dirfd(fdDir.dir);
        while (const dirent *fdEntry = ::readdir(fdDir.dir)) {
            if (fdEntry->d_name[0] == '.') {
                continue;
            }

            const ssize_t len = ::readlinkat(fdDirFd, fdEntry->d_name, linkBuf, sizeof(linkBuf) - 1);
            if (len > 0) {
                linkBuf[len] = '\0';
                if (std::string_view(linkBuf, static_cast<size_t>(len)) == targetView) {
                    info.pid = pid;
                    const QString pidStr = QString::fromLatin1(pidEntry->d_name);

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
EOF

echo "Updated src/ConnectionMonitor.cpp to use POSIX ::opendir/::readdir/::readlinkat."