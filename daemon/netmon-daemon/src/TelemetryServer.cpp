/**
 * @file TelemetryServer.cpp
 * @brief Implementation of TelemetryServer. See TelemetryServer.h for API and threading contracts.
 */
#include "TelemetryServer.h"

#include <QDebug>
#include <QDir>
#include <QFileInfo>
#include <QHostAddress>
#include <QJsonDocument>
#include <QVariant>
#include <utility>

TelemetryServer::TelemetryServer(quint16 port, QObject *parent)
    : TelemetryServer(port, QString(), parent)
{
}

TelemetryServer::TelemetryServer(quint16 port, const QString &localSocketPath, QObject *parent)
    : QObject(parent),
      m_port(port),
      m_localSocketPath(localSocketPath.trimmed()),
      m_server(std::make_unique<QWebSocketServer>(
          QStringLiteral("Netmon Telemetry Server"),
          QWebSocketServer::NonSecureMode,
          this)),
      m_localServer(std::make_unique<QLocalServer>(this))
{
    connect(m_server.get(), &QWebSocketServer::newConnection,
            this, &TelemetryServer::onNewConnection);
    connect(m_localServer.get(), &QLocalServer::newConnection,
            this, &TelemetryServer::onNewLocalConnection);
}

TelemetryServer::~TelemetryServer()
{
    stop();
}

void TelemetryServer::setLocalSocketPath(const QString &path)
{
    m_localSocketPath = path.trimmed();
}

bool TelemetryServer::isLocalListening() const
{
    return m_localServer && m_localServer->isListening();
}

bool TelemetryServer::start()
{
    if (!m_server->listen(QHostAddress::Any, m_port)) {
        qCritical() << "TelemetryServer failed to bind on port" << m_port
                    << ":" << m_server->errorString();
        return false;
    }

    qInfo() << "TelemetryServer listening on ws://0.0.0.0:" << m_port;

    if (!m_localSocketPath.isEmpty()) {
        startLocalServer();
    }

    return true;
}

bool TelemetryServer::startLocalServer()
{
    if (!m_localServer || m_localSocketPath.isEmpty()) {
        return false;
    }

    const QFileInfo sockInfo(m_localSocketPath);
    QDir parentDir = sockInfo.dir();
    if (!parentDir.exists() && !parentDir.mkpath(QStringLiteral("."))) {
        qWarning() << "TelemetryServer could not create Unix socket directory"
                   << parentDir.absolutePath() << "- continuing with WebSocket only.";
        return false;
    }

    // Probe before unlinking so a live daemon socket is not clobbered; stale sockets are removed.
    if (QFileInfo::exists(m_localSocketPath)) {
        QLocalSocket probe;
        probe.connectToServer(m_localSocketPath);
        if (probe.waitForConnected(150)) {
            probe.disconnectFromServer();
            qWarning() << "TelemetryServer Unix socket already in use at" << m_localSocketPath
                       << "- continuing with WebSocket only.";
            return false;
        }
        QLocalServer::removeServer(m_localSocketPath);
    }

    m_localServer->setSocketOptions(QLocalServer::WorldAccessOption);
    if (!m_localServer->listen(m_localSocketPath)) {
        qWarning() << "TelemetryServer failed to listen on Unix socket" << m_localSocketPath
                   << ":" << m_localServer->errorString()
                   << "- continuing with WebSocket only.";
        return false;
    }

    qInfo() << "TelemetryServer listening on unix://" << m_localSocketPath;
    return true;
}

void TelemetryServer::stop()
{
    if (m_server && m_server->isListening()) {
        m_server->close();
    }

    if (m_localServer && m_localServer->isListening()) {
        m_localServer->close();
        if (!m_localSocketPath.isEmpty()) {
            QLocalServer::removeServer(m_localSocketPath);
        }
    }

    m_clientFilters.clear();

    // Move out before disconnect/close so disconnect handlers cannot re-enter and mutate maps.
    const auto clients = std::exchange(m_clients, {});
    for (QWebSocket *client : clients) {
        if (client) {
            client->disconnect();
            client->close();
            client->deleteLater();
        }
    }

    m_localReadBuffers.clear();
    const auto localClients = std::exchange(m_localClients, {});
    for (QLocalSocket *localClient : localClients) {
        if (localClient) {
            localClient->disconnect();
            localClient->abort();
            localClient->deleteLater();
        }
    }
}

void TelemetryServer::broadcast(const QJsonObject &payload)
{
    // Avoid JSON serialization work when no WebSocket or Unix socket clients are connected.
    if (m_clients.isEmpty() && m_localClients.isEmpty()) {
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

    if (!m_localClients.isEmpty()) {
        QByteArray linePayload = message.toUtf8();
        if (!linePayload.endsWith('\n')) {
            linePayload.append('\n');
        }
        for (QLocalSocket *localClient : std::as_const(m_localClients)) {
            if (localClient && localClient->state() == QLocalSocket::ConnectedState) {
                localClient->write(linePayload);
            }
        }
    }
}

bool TelemetryServer::sendToClient(quint64 clientId, const QJsonObject &payload)
{
    if (!m_clients.contains(clientId) && !m_localClients.contains(clientId)) {
        return false;
    }

    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    return sendToClient(clientId, QString::fromUtf8(data));
}

bool TelemetryServer::sendToClient(quint64 clientId, const QString &message)
{
    if (QWebSocket *client = m_clients.value(clientId, nullptr)) {
        if (!client->isValid()) {
            return false;
        }
        client->sendTextMessage(message);
        return true;
    }

    if (QLocalSocket *localClient = m_localClients.value(clientId, nullptr)) {
        if (localClient->state() != QLocalSocket::ConnectedState) {
            return false;
        }
        QByteArray linePayload = message.toUtf8();
        if (!linePayload.endsWith('\n')) {
            linePayload.append('\n');
        }
        localClient->write(linePayload);
        return true;
    }

    return false;
}

void TelemetryServer::setClientFilter(quint64 clientId, const ClientFilter &filter)
{
    if (!m_clients.contains(clientId) && !m_localClients.contains(clientId)) {
        return;
    }

    if (!filter.isActive()) {
        m_clientFilters.remove(clientId);
        return;
    }

    m_clientFilters.insert(clientId, filter);
}

void TelemetryServer::clearClientFilter(quint64 clientId)
{
    m_clientFilters.remove(clientId);
}

ClientFilter TelemetryServer::clientFilter(quint64 clientId) const
{
    return m_clientFilters.value(clientId);
}

bool TelemetryServer::matchesConnectionFilter(const QJsonObject &connectionPacket,
                                              const ClientFilter &filter)
{
    if (filter.process.isEmpty()) {
        return true;
    }

    const QString proc = connectionPacket.value(QStringLiteral("process")).toString();
    const QString rawProc = connectionPacket.value(QStringLiteral("rawProcess")).toString();
    return proc.contains(filter.process, Qt::CaseInsensitive) ||
           rawProc.contains(filter.process, Qt::CaseInsensitive);
}

QList<quint64> TelemetryServer::clientIds() const
{
    QList<quint64> ids;
    ids.reserve(m_clients.size() + m_localClients.size());
    for (auto it = m_clients.constBegin(); it != m_clients.constEnd(); ++it) {
        ids.append(it.key());
    }
    for (auto it = m_localClients.constBegin(); it != m_localClients.constEnd(); ++it) {
        ids.append(it.key());
    }
    return ids;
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
            << "| Total clients:" << clientCount();

    emit clientConnected(peerAddr);
    emit clientSessionOpened(clientId, peerAddr);
}

void TelemetryServer::onTextMessageReceived(const QString &message)
{
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    const quint64 clientId = clientSocket ? clientSocket->property("netmonClientId").toULongLong() : 0ULL;
    const QString peerAddr = clientSocket ? clientSocket->peerAddress().toString() : QStringLiteral("unknown");

    qDebug() << "Message from" << peerAddr << "(id" << clientId << "):" << message;
    emit messageReceived(peerAddr, message);
    if (clientId != 0) {
        emit clientMessageReceived(clientId, peerAddr, message);
    }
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
        m_clientFilters.remove(clientId);
    }
    clientSocket->deleteLater();

    qInfo() << "Client" << clientId << "disconnected:" << peerAddr
            << "| Remaining clients:" << clientCount();

    emit clientDisconnected(peerAddr);
}

void TelemetryServer::onNewLocalConnection()
{
    while (m_localServer && m_localServer->hasPendingConnections()) {
        QLocalSocket *localSocket = m_localServer->nextPendingConnection();
        if (!localSocket) {
            continue;
        }

        const quint64 clientId = m_nextClientId++;
        const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);

        localSocket->setProperty("netmonClientId", QVariant::fromValue(clientId));
        m_localClients.insert(clientId, localSocket);

        connect(localSocket, &QLocalSocket::readyRead,
                this, &TelemetryServer::onLocalReadyRead);
        connect(localSocket, &QLocalSocket::disconnected,
                this, &TelemetryServer::onLocalClientDisconnected);

        qInfo() << "Local client" << clientId << "connected on" << m_localSocketPath
                << "| Total clients:" << clientCount();

        emit clientConnected(peerAddr);
        emit clientSessionOpened(clientId, peerAddr);
    }
}

void TelemetryServer::onLocalReadyRead()
{
    auto *localSocket = qobject_cast<QLocalSocket *>(sender());
    if (!localSocket) {
        return;
    }

    const quint64 clientId = localSocket->property("netmonClientId").toULongLong();
    if (clientId == 0) {
        return;
    }

    QByteArray &buffer = m_localReadBuffers[clientId];
    buffer.append(localSocket->readAll());

    constexpr qsizetype kMaxLineBytes = 64 * 1024;
    if (buffer.size() > kMaxLineBytes && !buffer.contains('\n')) {
        qWarning() << "Dropping oversized unterminated message from local client" << clientId;
        buffer.clear();
        localSocket->disconnectFromServer();
        return;
    }

    qsizetype newlineIdx = -1;
    while ((newlineIdx = buffer.indexOf('\n')) != -1) {
        const QByteArray line = buffer.left(newlineIdx).trimmed();
        buffer.remove(0, newlineIdx + 1);
        if (!line.isEmpty()) {
            const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);
            const QString msg = QString::fromUtf8(line);
            qDebug() << "Message from" << peerAddr << ":" << msg;
            emit messageReceived(peerAddr, msg);
            emit clientMessageReceived(clientId, peerAddr, msg);
        }
    }
}

void TelemetryServer::onLocalClientDisconnected()
{
    auto *localSocket = qobject_cast<QLocalSocket *>(sender());
    if (!localSocket) {
        return;
    }

    const quint64 clientId = localSocket->property("netmonClientId").toULongLong();
    const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);

    if (clientId != 0) {
        m_localClients.remove(clientId);
        m_localReadBuffers.remove(clientId);
        m_clientFilters.remove(clientId);
    }
    localSocket->deleteLater();

    qInfo() << "Local client" << clientId << "disconnected"
            << "| Remaining clients:" << clientCount();

    emit clientDisconnected(peerAddr);
}
