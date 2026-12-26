#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/ConnectionMonitor.cpp"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#include "ConnectionMonitor.h"

#include <QFile>
#include <QTextStream>
#include <QDir>
#include <QFileInfo>
#include <QDebug>
#include <unistd.h>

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
    // Initial immediate scan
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
    if (addr.isNull() || addr.isLoopback() || addr.isLinkLocal() || addr.isMulticast() || addr == QHostAddress::AnyIPv4) {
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

void ConnectionMonitor::scanSockets()
{
    parseTcpTable(QStringLiteral("/proc/net/tcp"));
}

void ConnectionMonitor::parseTcpTable(const QString &filePath)
{
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        qWarning() << "Unable to read" << filePath;
        return;
    }

    QTextStream in(&file);
    QString header = in.readLine(); // Skip column header row

    QSet<QString> currentIterationKeys;

    while (!in.atEnd()) {
        const QString line = in.readLine().trimmed();
        const QStringList tokens = line.split(QLatin1Char(' '), Qt::SkipEmptyParts);

        // /proc/net/tcp columns:
        // [0] sl, [1] local_address, [2] rem_address, [3] st, ..., [9] inode
        if (tokens.size() < 10) {
            continue;
        }

        const QString stateHex = tokens[3];
        // 01 = TCP_ESTABLISHED, 02 = TCP_SYN_SENT
        if (stateHex != QStringLiteral("01") && stateHex != QStringLiteral("02")) {
            continue;
        }

        // 1. Parse Remote IP & Port
        const QStringList remParts = tokens[2].split(QLatin1Char(':'));
        if (remParts.size() != 2) continue;

        bool ok = false;
        const quint32 rawRemIp = remParts[0].toUInt(&ok, 16);
        const quint16 remPort = static_cast<quint16>(remParts[1].toUShort(&ok, 16));

        // Kernel stores IPv4 in little-endian order; reconstruct big-endian host order
        const quint32 hostOrderIp = ((rawRemIp & 0xFF) << 24) |
                                    (((rawRemIp >> 8) & 0xFF) << 16) |
                                    (((rawRemIp >> 16) & 0xFF) << 8) |
                                    ((rawRemIp >> 24) & 0xFF);

        const QHostAddress remoteAddr(hostOrderIp);

        // Filter: Keep only outbound public/routable connections
        if (!isPublicRoutable(remoteAddr)) {
            continue;
        }

        // 2. Parse Local IP & Port
        const QStringList localParts = tokens[1].split(QLatin1Char(':'));
        const quint32 rawLocIp = localParts[0].toUInt(&ok, 16);
        const quint16 localPort = static_cast<quint16>(localParts[1].toUShort(&ok, 16));
        const quint32 hostOrderLocIp = ((rawLocIp & 0xFF) << 24) |
                                       (((rawLocIp >> 8) & 0xFF) << 16) |
                                       (((rawLocIp >> 16) & 0xFF) << 8) |
                                       ((rawLocIp >> 24) & 0xFF);
        const QHostAddress localAddr(hostOrderLocIp);

        // 3. Parse Inode
        const quint64 inode = tokens[9].toULongLong(&ok);

        HostConnection conn;
        conn.localIp = localAddr.toString();
        conn.localPort = localPort;
        conn.remoteIp = remoteAddr.toString();
        conn.remotePort = remPort;
        conn.state = (stateHex == QStringLiteral("01")) ? QStringLiteral("ESTABLISHED") : QStringLiteral("SYN_SENT");

        const QString connKey = conn.key();
        currentIterationKeys.insert(connKey);

        // If this is a newly discovered connection, resolve the owning PID/process
        if (!m_activeConnections.contains(connKey)) {
            qint64 pid = -1;
            conn.processName = resolveProcessForInode(inode, pid);
            conn.pid = pid;

            emit outboundConnectionDetected(conn);
        }
    }

    // Detect terminated connections
    for (const QString &priorKey : m_activeConnections) {
        if (!currentIterationKeys.contains(priorKey)) {
            emit connectionClosed(priorKey);
        }
    }

    m_activeConnections = std::move(currentIterationKeys);
}

QString ConnectionMonitor::resolveProcessForInode(quint64 inode, qint64 &outPid)
{
    outPid = -1;
    if (inode == 0) {
        return QStringLiteral("kernel/unknown");
    }

    const QString targetSocketStr = QStringLiteral("socket:[%1]").arg(inode);
    const QDir procDir(QStringLiteral("/proc"));
    const QStringList pids = procDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot);

    for (const QString &pidStr : pids) {
        bool isNumber = false;
        const qint64 pid = pidStr.toLongLong(&isNumber);
        if (!isNumber) {
            continue;
        }

        const QString fdPath = QStringLiteral("/proc/%1/fd").arg(pidStr);
        const QDir fdDir(fdPath);
        const QStringList fds = fdDir.entryList(QDir::Files | QDir::System);

        for (const QString &fd : fds) {
            const QString linkPath = QStringLiteral("%1/%2").arg(fdPath, fd);
            const QString target = QFile::symLinkTarget(linkPath);

            if (target == targetSocketStr) {
                outPid = pid;

                // Read process name from /proc/[pid]/comm
                QFile commFile(QStringLiteral("/proc/%1/comm").arg(pidStr));
                if (commFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
                    return QString::fromUtf8(commFile.readAll()).trimmed();
                }
                return QStringLiteral("pid:") + pidStr;
            }
        }
    }

    return QStringLiteral("unknown");
}
EOF

echo "Done. ${TARGET_FILE} created successfully."