#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/TelemetryServer.cpp"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#include "TelemetryServer.h"

#include <QJsonDocument>
#include <QDebug>
#include <QHostAddress>

TelemetryServer::TelemetryServer(quint16 port, QObject *parent)
    : QObject(parent),
      m_port(port),
      m_server(std::make_unique<QWebSocketServer>(
          QStringLiteral("Netmon Telemetry Server"),
          QWebSocketServer::NonSecureMode,
          this))
{
}

TelemetryServer::~TelemetryServer()
{
    stop();
}

bool TelemetryServer::start()
{
    if (!m_server->listen(QHostAddress::Any, m_port)) {
        qCritical() << "TelemetryServer failed to bind on port" << m_port
                    << ":" << m_server->errorString();
        return false;
    }

    connect(m_server.get(), &QWebSocketServer::newConnection,
            this, &TelemetryServer::onNewConnection);

    qInfo() << "TelemetryServer listening on ws://0.0.0.0:" << m_port;
    return true;
}

void TelemetryServer::stop()
{
    if (m_server && m_server->isListening()) {
        m_server->close();
    }

    for (QWebSocket *client : m_clients) {
        if (client) {
            client->disconnect();
            client->close();
            client->deleteLater();
        }
    }
    m_clients.clear();
}

void TelemetryServer::broadcast(const QJsonObject &payload)
{
    if (m_clients.isEmpty()) {
        return;
    }

    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    const QString textPayload = QString::fromUtf8(data);

    broadcast(textPayload);
}

void TelemetryServer::broadcast(const QString &message)
{
    for (QWebSocket *client : m_clients) {
        if (client && client->isValid()) {
            client->sendTextMessage(message);
        }
    }
}

void TelemetryServer::onNewConnection()
{
    QWebSocket *clientSocket = m_server->nextPendingConnection();
    if (!clientSocket) {
        return;
    }

    const QString peerAddr = clientSocket->peerAddress().toString();
    const quint16 peerPort = clientSocket->peerPort();

    m_clients.append(clientSocket);

    connect(clientSocket, &QWebSocket::textMessageReceived,
            this, &TelemetryServer::onTextMessageReceived);
    connect(clientSocket, &QWebSocket::disconnected,
            this, &TelemetryServer::onClientDisconnected);

    qInfo() << "Client connected from" << QString("%1:%2").arg(peerAddr).arg(peerPort)
            << "| Total clients:" << m_clients.size();

    emit clientConnected(peerAddr);
}

void TelemetryServer::onTextMessageReceived(const QString &message)
{
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    const QString peerAddr = clientSocket ? clientSocket->peerAddress().toString() : QStringLiteral("unknown");

    qDebug() << "Message from" << peerAddr << ":" << message;
    emit messageReceived(peerAddr, message);
}

void TelemetryServer::onClientDisconnected()
{
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    if (!clientSocket) {
        return;
    }

    const QString peerAddr = clientSocket->peerAddress().toString();
    m_clients.removeAll(clientSocket);
    clientSocket->deleteLater();

    qInfo() << "Client disconnected:" << peerAddr
            << "| Remaining clients:" << m_clients.size();

    emit clientDisconnected(peerAddr);
}
EOF

echo "Done. ${TARGET_FILE} created successfully."