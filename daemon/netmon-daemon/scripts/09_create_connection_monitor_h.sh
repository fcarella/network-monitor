#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/ConnectionMonitor.h"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#pragma once

#include <QObject>
#include <QTimer>
#include <QString>
#include <QSet>
#include <QList>
#include <QHostAddress>

struct HostConnection {
    QString localIp;
    quint16 localPort{0};
    QString remoteIp;
    quint16 remotePort{0};
    QString state;
    QString processName;
    qint64 pid{-1};

    [[nodiscard]] QString key() const {
        return QStringLiteral("%1:%2->%3:%4")
            .arg(localIp)
            .arg(localPort)
            .arg(remoteIp)
            .arg(remotePort);
    }
};

/**
 * @brief Monitors host network sockets, isolates routable outbound connections,
 * and emits events when new remote destinations are contacted.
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

signals:
    void outboundConnectionDetected(const HostConnection &connection);
    void connectionClosed(const QString &connectionKey);

private slots:
    void scanSockets();

private:
    void parseTcpTable(const QString &filePath);
    static QString resolveProcessForInode(quint64 inode, qint64 &outPid);

    int m_scanIntervalMs;
    QTimer *m_scanTimer{nullptr};
    QSet<QString> m_activeConnections;
};
EOF

echo "Done. ${TARGET_FILE} created successfully."