#!/usr/bin/env bash
set -euo pipefail

# Determine repository root relative to script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"

mkdir -p "${TARGET_DIR}"

TARGET_FILE="${TARGET_DIR}/TelemetryServer.h"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#pragma once

#include <QObject>
#include <QWebSocketServer>
#include <QWebSocket>
#include <QList>
#include <QJsonObject>
#include <memory>

/**
 * @brief TelemetryServer handles WebSocket connections from frontend clients
 * and broadcasts real-time network telemetry events.
 */
class TelemetryServer : public QObject
{
    Q_OBJECT

public:
    explicit TelemetryServer(quint16 port = 8080, QObject *parent = nullptr);
    ~TelemetryServer() override;

    bool start();
    void stop();

    void broadcast(const QJsonObject &payload);
    void broadcast(const QString &message);

    [[nodiscard]] quint16 port() const { return m_port; }
    [[nodiscard]] int clientCount() const { return m_clients.size(); }

signals:
    void clientConnected(const QString &peerAddress);
    void clientDisconnected(const QString &peerAddress);
    void messageReceived(const QString &peerAddress, const QString &message);

private slots:
    void onNewConnection();
    void onTextMessageReceived(const QString &message);
    void onClientDisconnected();

private:
    quint16 m_port;
    std::unique_ptr<QWebSocketServer> m_server;
    QList<QWebSocket *> m_clients;
};
EOF

echo "Done. ${TARGET_FILE} created successfully."