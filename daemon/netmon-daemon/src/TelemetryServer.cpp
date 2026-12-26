/**
 * @file TelemetryServer.cpp
 * @brief Implementation of TelemetryServer. See TelemetryServer.h for API and threading contracts.
 */
#include "TelemetryServer.h"

#include <QDebug>
#include <QHostAddress>
#include <QJsonDocument>
#include <QVariant>
#include <utility>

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

    // Move out before disconnect/close so onClientDisconnected() cannot re-enter and mutate m_clients.
    const auto clients = std::exchange(m_clients, {});
    for (QWebSocket *client : clients) {
        if (client) {
            client->disconnect();
            client->close();
            client->deleteLater();
        }
    }
}

void TelemetryServer::broadcast(const QJsonObject &payload)
{
    // Avoid JSON serialization work when no frontend clients are connected.
    if (m_clients.isEmpty()) {
        return;
    }

    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    const QString textPayload = QString::fromUtf8(data);

    broadcast(textPayload);
}

void TelemetryServer::broadcast(const QString &message)
{
    for (QWebSocket *client : std::as_const(m_clients)) {
        if (client && client->isValid()) {
            client->sendTextMessage(message);
        }
    }
}

bool TelemetryServer::sendToClient(quint64 clientId, const QJsonObject &payload)
{
    QWebSocket *client = m_clients.value(clientId, nullptr);
    if (!client || !client->isValid()) {
        return false;
    }

    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    client->sendTextMessage(QString::fromUtf8(data));
    return true;
}

bool TelemetryServer::sendToClient(quint64 clientId, const QString &message)
{
    QWebSocket *client = m_clients.value(clientId, nullptr);
    if (!client || !client->isValid()) {
        return false;
    }

    client->sendTextMessage(message);
    return true;
}

void TelemetryServer::onNewConnection()
{
    QWebSocket *clientSocket = m_server->nextPendingConnection();
    if (!clientSocket) {
        return;
    }

    const quint64 clientId = m_nextClientId++;
    const QString peerAddr = clientSocket->peerAddress().toString();
    const quint16 peerPort = clientSocket->peerPort();

    clientSocket->setProperty("netmonClientId", QVariant::fromValue(clientId));
    m_clients.insert(clientId, clientSocket);

    connect(clientSocket, &QWebSocket::textMessageReceived,
            this, &TelemetryServer::onTextMessageReceived);
    connect(clientSocket, &QWebSocket::disconnected,
            this, &TelemetryServer::onClientDisconnected);

    qInfo() << "Client" << clientId << "connected from"
            << QStringLiteral("%1:%2").arg(peerAddr).arg(peerPort)
            << "| Total clients:" << m_clients.size();

    emit clientConnected(peerAddr);
    emit clientSessionOpened(clientId, peerAddr);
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
    // Relies on Qt signal dispatch staying on the server's thread.
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    if (!clientSocket) {
        return;
    }

    const quint64 clientId = clientSocket->property("netmonClientId").toULongLong();
    const QString peerAddr = clientSocket->peerAddress().toString();

    if (clientId != 0) {
        m_clients.remove(clientId);
    }
    clientSocket->deleteLater();

    qInfo() << "Client" << clientId << "disconnected:" << peerAddr
            << "| Remaining clients:" << m_clients.size();

    emit clientDisconnected(peerAddr);
}
