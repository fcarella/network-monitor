#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/ConnectionMonitor.cpp"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with smart cmdline and Flatpak attribution..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
#include "ConnectionMonitor.h"

#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTextStream>
#include <string_view>
#include <unistd.h>

namespace {

constexpr qsizetype kMaxCmdlineLength = 240;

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
    parseTcpTable(QStringLiteral("/proc/net/tcp"));
}

void ConnectionMonitor::parseTcpTable(const QString &filePath)
{
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return;
    }

    QTextStream in(&file);
    in.readLine(); // Skip column header row

    QSet<QString> currentIterationKeys;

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

        HostConnection conn;
        conn.localIp = localAddr.toString();
        conn.localPort = localPort;
        conn.remoteIp = remoteAddr.toString();
        conn.remotePort = remPort;
        conn.state = (stateHex == QStringLiteral("01"))
            ? QStringLiteral("ESTABLISHED")
            : QStringLiteral("SYN_SENT");

        const QString connKey = conn.key();
        currentIterationKeys.insert(connKey);

        if (!m_activeConnections.contains(connKey)) {
            const ProcessInfo proc = resolveProcessForInode(inode);
            conn.pid = proc.pid;
            conn.processName = proc.name;
            conn.rawProcess = proc.rawName;
            conn.cmdline = proc.cmdline;

            emit outboundConnectionDetected(conn);
        }
    }

    for (const QString &priorKey : m_activeConnections) {
        if (!currentIterationKeys.contains(priorKey)) {
            emit connectionClosed(priorKey);
        }
    }

    m_activeConnections = std::move(currentIterationKeys);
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
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."
