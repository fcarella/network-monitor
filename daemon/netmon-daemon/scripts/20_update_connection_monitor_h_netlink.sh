#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/ConnectionMonitor.h"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with Netlink tcp_info traffic metrics..."

cat << 'INNER_EOF' > "${TARGET_FILE}"
#pragma once

#include <QHash>
#include <QHostAddress>
#include <QList>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QTimer>

struct ProcessInfo {
    qint64 pid{-1};
    QString name;      // Friendly display label (e.g., "stremio", "vite", "chrome")
    QString rawName;   // Raw /proc/<pid>/comm (e.g., "node", "python3")
    QString cmdline;   // Sanitized, truncated /proc/<pid>/cmdline
};

struct HostConnection {
    QString localIp;
    quint16 localPort{0};
    QString remoteIp;
    quint16 remotePort{0};
    QString state;
    QString processName;     // Smart display label
    QString rawProcess;      // Raw /proc/<pid>/comm
    QString cmdline;         // Sanitized command line
    qint64 pid{-1};
    quint64 bytesSent{0};     // tcp_info.tcpi_bytes_acked
    quint64 bytesReceived{0}; // tcp_info.tcpi_bytes_received

    [[nodiscard]] QString key() const {
        return QStringLiteral("%1:%2->%3:%4")
            .arg(localIp)
            .arg(localPort)
            .arg(remoteIp)
            .arg(remotePort);
    }
};

struct SocketTrafficSample {
    QString key;
    quint64 bytesSent{0};
    quint64 bytesReceived{0};
    double bytesPerSec{0.0};
};

/**
 * @brief Monitors host TCP sockets via Linux NETLINK_SOCK_DIAG (with /proc/net/tcp fallback),
 * filters routable outbound connections, resolves owning processes, and reports real byte counters.
 */
class ConnectionMonitor : public QObject
{
    Q_OBJECT

public:
    explicit ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr);
    ~ConnectionMonitor() override;

    bool start();
    void stop();

    [[nodiscard]] static bool isPublicRoutable(const QHostAddress &address);

    /**
     * @brief Derives a meaningful application label from comm, cmdline args, and optional Flatpak ID.
     */
    [[nodiscard]] static QString deriveProcessName(
        const QString &comm,
        const QStringList &args,
        const QString &flatpakId = QString()
    );

signals:
    void outboundConnectionDetected(const HostConnection &connection);
    void trafficUpdated(const QList<SocketTrafficSample> &samples);
    void connectionClosed(const QString &connectionKey);

private slots:
    void scanSockets();

private:
    struct TrackedSocketState {
        quint64 bytesSent{0};
        quint64 bytesReceived{0};
        qint64 lastSampleMs{0};
    };

    struct RawSocketRecord {
        QHostAddress localAddr;
        quint16 localPort{0};
        QHostAddress remoteAddr;
        quint16 remotePort{0};
        QString state;
        quint64 inode{0};
        quint64 bytesSent{0};
        quint64 bytesReceived{0};
    };

    [[nodiscard]] bool queryNetlinkTcp(QList<RawSocketRecord> &outRecords) const;
    [[nodiscard]] bool parseTcpTable(const QString &filePath, QList<RawSocketRecord> &outRecords) const;
    void reconcileRecords(const QList<RawSocketRecord> &records, qint64 nowMs);

    [[nodiscard]] static ProcessInfo resolveProcessForInode(quint64 inode);
    [[nodiscard]] static QStringList readCmdlineArgs(const QString &pidStr);
    [[nodiscard]] static QString readFlatpakId(const QString &pidStr);

    int m_scanIntervalMs;
    QTimer *m_scanTimer{nullptr};
    QHash<QString, TrackedSocketState> m_activeConnections;
    bool m_netlinkFallbackWarned{false};
};
INNER_EOF

echo "Done. ${TARGET_FILE} updated successfully."
