#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "Updating TelemetryServer.h, TelemetryServer.cpp, main.cpp, netmon-daemon-fc.service, and TestGeoAndServer.cpp..."

# ---------------------------------------------------------------------------
# 1. daemon/netmon-daemon/src/TelemetryServer.h
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file TelemetryServer.h' \
' * @brief Non-blocking WebSocket and Unix Domain Socket server broadcasting and' \
' *        unicasting JSON telemetry frames to browser and local CLI clients.' \
' */' \
'#pragma once' \
'' \
'#include <QByteArray>' \
'#include <QHash>' \
'#include <QJsonObject>' \
'#include <QLocalServer>' \
'#include <QLocalSocket>' \
'#include <QObject>' \
'#include <QString>' \
'#include <QWebSocket>' \
'#include <QWebSocketServer>' \
'#include <memory>' \
'' \
'/**' \
' * @brief Manages WebSocket (@c ws://) and local Unix Domain Socket (@c unix://) client' \
' *        sessions and distributes network telemetry events.' \
' *' \
' * WebSocket frames use @c QWebSocketServer::NonSecureMode bound to @c QHostAddress::Any.' \
' * Unix Domain Socket frames use compact line-delimited UTF-8 JSON (NDJSON).' \
' * Must be driven from a single Qt event-loop thread (@c m_clients and @c m_localClients' \
' * are not mutex-guarded). Client sockets are scheduled for deletion via @c deleteLater().' \
' */' \
'class TelemetryServer : public QObject' \
'{' \
'    Q_OBJECT' \
'' \
'public:' \
'    /** @brief Constructs a server configured to listen on WebSocket @p port when @c start() is called. */' \
'    explicit TelemetryServer(quint16 port = 8080, QObject *parent = nullptr);' \
'' \
'    /**' \
'     * @brief Constructs a server listening on WebSocket @p port and optional Unix Domain Socket @p localSocketPath.' \
'     */' \
'    explicit TelemetryServer(quint16 port,' \
'                             const QString &localSocketPath,' \
'                             QObject *parent = nullptr);' \
'    ~TelemetryServer() override;' \
'' \
'    /** @brief Sets or clears the Unix Domain Socket path prior to @c start(). */' \
'    void setLocalSocketPath(const QString &path);' \
'    /** @brief Returns the configured Unix Domain Socket path (empty if disabled). */' \
'    [[nodiscard]] QString localSocketPath() const { return m_localSocketPath; }' \
'' \
'    /** @brief Starts WebSocket listening (fatal on failure) and optional Unix socket listening. */' \
'    bool start();' \
'    /** @brief Closes listeners, removes the Unix socket file if bound, and disconnects all clients. */' \
'    void stop();' \
'' \
'    /** @brief Serializes @p payload as compact UTF-8 JSON and sends it to all valid clients (no-op if none). */' \
'    void broadcast(const QJsonObject &payload);' \
'    /** @brief Sends a pre-serialized text frame (and @c \\n-terminated line to local clients) to all clients. */' \
'    void broadcast(const QString &message);' \
'' \
'    /**' \
'     * @brief Serializes @p payload and sends it to a single tracked WebSocket or Unix socket session.' \
'     * @return True if @p clientId refers to a valid connected socket; false otherwise.' \
'     */' \
'    bool sendToClient(quint64 clientId, const QJsonObject &payload);' \
'    /**' \
'     * @brief Sends a pre-serialized text frame (or @c \\n-terminated line) to a single tracked session.' \
'     * @return True if @p clientId refers to a valid connected socket; false otherwise.' \
'     */' \
'    bool sendToClient(quint64 clientId, const QString &message);' \
'' \
'    /** @brief Returns the configured TCP listen port. */' \
'    [[nodiscard]] quint16 port() const { return m_port; }' \
'    /** @brief Returns true when the local Unix Domain Socket listener is active. */' \
'    [[nodiscard]] bool isLocalListening() const;' \
'    /** @brief Returns total connected clients across WebSocket and Unix Domain Socket transports. */' \
'    [[nodiscard]] int clientCount() const {' \
'        return static_cast<int>(m_clients.size() + m_localClients.size());' \
'    }' \
'    /** @brief Returns the current number of tracked WebSocket clients. */' \
'    [[nodiscard]] int webSocketClientCount() const { return static_cast<int>(m_clients.size()); }' \
'    /** @brief Returns the current number of tracked Unix Domain Socket clients. */' \
'    [[nodiscard]] int localClientCount() const { return static_cast<int>(m_localClients.size()); }' \
'' \
'signals:' \
'    void clientConnected(const QString &peerAddress);' \
'    /** @brief Emitted after a WebSocket or Unix socket session registers with @p clientId for unicast replay. */' \
'    void clientSessionOpened(quint64 clientId, const QString &peerAddress);' \
'    void clientDisconnected(const QString &peerAddress);' \
'    void messageReceived(const QString &peerAddress, const QString &message);' \
'' \
'private slots:' \
'    void onNewConnection();' \
'    void onTextMessageReceived(const QString &message);' \
'    void onClientDisconnected();' \
'    void onNewLocalConnection();' \
'    void onLocalReadyRead();' \
'    void onLocalClientDisconnected();' \
'' \
'private:' \
'    bool startLocalServer();' \
'' \
'    quint16 m_port;' \
'    QString m_localSocketPath;' \
'    quint64 m_nextClientId{1};' \
'    std::unique_ptr<QWebSocketServer> m_server;     ///< Parented to @c this; unique_ptr ensures deterministic teardown.' \
'    std::unique_ptr<QLocalServer> m_localServer;    ///< Optional Unix Domain Socket listener for local CLI tools.' \
'    QHash<quint64, QWebSocket *> m_clients;         ///< WebSocket clients keyed by opaque clientId.' \
'    QHash<quint64, QLocalSocket *> m_localClients;  ///< Unix socket clients keyed by opaque clientId.' \
'    QHash<quint64, QByteArray> m_localReadBuffers;  ///< Per-client NDJSON line assembly buffers.' \
'};' \
> "${DAEMON_DIR}/src/TelemetryServer.h"

# ---------------------------------------------------------------------------
# 2. daemon/netmon-daemon/src/TelemetryServer.cpp
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file TelemetryServer.cpp' \
' * @brief Implementation of TelemetryServer. See TelemetryServer.h for API and threading contracts.' \
' */' \
'#include "TelemetryServer.h"' \
'' \
'#include <QDebug>' \
'#include <QDir>' \
'#include <QFileInfo>' \
'#include <QHostAddress>' \
'#include <QJsonDocument>' \
'#include <QVariant>' \
'#include <utility>' \
'' \
'TelemetryServer::TelemetryServer(quint16 port, QObject *parent)' \
'    : TelemetryServer(port, QString(), parent)' \
'{' \
'}' \
'' \
'TelemetryServer::TelemetryServer(quint16 port, const QString &localSocketPath, QObject *parent)' \
'    : QObject(parent),' \
'      m_port(port),' \
'      m_localSocketPath(localSocketPath.trimmed()),' \
'      m_server(std::make_unique<QWebSocketServer>(' \
'          QStringLiteral("Netmon Telemetry Server"),' \
'          QWebSocketServer::NonSecureMode,' \
'          this)),' \
'      m_localServer(std::make_unique<QLocalServer>(this))' \
'{' \
'    connect(m_server.get(), &QWebSocketServer::newConnection,' \
'            this, &TelemetryServer::onNewConnection);' \
'    connect(m_localServer.get(), &QLocalServer::newConnection,' \
'            this, &TelemetryServer::onNewLocalConnection);' \
'}' \
'' \
'TelemetryServer::~TelemetryServer()' \
'{' \
'    stop();' \
'}' \
'' \
'void TelemetryServer::setLocalSocketPath(const QString &path)' \
'{' \
'    m_localSocketPath = path.trimmed();' \
'}' \
'' \
'bool TelemetryServer::isLocalListening() const' \
'{' \
'    return m_localServer && m_localServer->isListening();' \
'}' \
'' \
'bool TelemetryServer::start()' \
'{' \
'    if (!m_server->listen(QHostAddress::Any, m_port)) {' \
'        qCritical() << "TelemetryServer failed to bind on port" << m_port' \
'                    << ":" << m_server->errorString();' \
'        return false;' \
'    }' \
'' \
'    qInfo() << "TelemetryServer listening on ws://0.0.0.0:" << m_port;' \
'' \
'    if (!m_localSocketPath.isEmpty()) {' \
'        startLocalServer();' \
'    }' \
'' \
'    return true;' \
'}' \
'' \
'bool TelemetryServer::startLocalServer()' \
'{' \
'    if (!m_localServer || m_localSocketPath.isEmpty()) {' \
'        return false;' \
'    }' \
'' \
'    const QFileInfo sockInfo(m_localSocketPath);' \
'    QDir parentDir = sockInfo.dir();' \
'    if (!parentDir.exists() && !parentDir.mkpath(QStringLiteral("."))) {' \
'        qWarning() << "TelemetryServer could not create Unix socket directory"' \
'                   << parentDir.absolutePath() << "- continuing with WebSocket only.";' \
'        return false;' \
'    }' \
'' \
'    // Probe before unlinking so a live daemon socket is not clobbered; stale sockets are removed.' \
'    if (QFileInfo::exists(m_localSocketPath)) {' \
'        QLocalSocket probe;' \
'        probe.connectToServer(m_localSocketPath);' \
'        if (probe.waitForConnected(150)) {' \
'            probe.disconnectFromServer();' \
'            qWarning() << "TelemetryServer Unix socket already in use at" << m_localSocketPath' \
'                       << "- continuing with WebSocket only.";' \
'            return false;' \
'        }' \
'        QLocalServer::removeServer(m_localSocketPath);' \
'    }' \
'' \
'    m_localServer->setSocketOptions(QLocalServer::WorldAccessOption);' \
'    if (!m_localServer->listen(m_localSocketPath)) {' \
'        qWarning() << "TelemetryServer failed to listen on Unix socket" << m_localSocketPath' \
'                   << ":" << m_localServer->errorString()' \
'                   << "- continuing with WebSocket only.";' \
'        return false;' \
'    }' \
'' \
'    qInfo() << "TelemetryServer listening on unix://" << m_localSocketPath;' \
'    return true;' \
'}' \
'' \
'void TelemetryServer::stop()' \
'{' \
'    if (m_server && m_server->isListening()) {' \
'        m_server->close();' \
'    }' \
'' \
'    if (m_localServer && m_localServer->isListening()) {' \
'        m_localServer->close();' \
'        if (!m_localSocketPath.isEmpty()) {' \
'            QLocalServer::removeServer(m_localSocketPath);' \
'        }' \
'    }' \
'' \
'    // Move out before disconnect/close so disconnect handlers cannot re-enter and mutate maps.' \
'    const auto clients = std::exchange(m_clients, {});' \
'    for (QWebSocket *client : clients) {' \
'        if (client) {' \
'            client->disconnect();' \
'            client->close();' \
'            client->deleteLater();' \
'        }' \
'    }' \
'' \
'    m_localReadBuffers.clear();' \
'    const auto localClients = std::exchange(m_localClients, {});' \
'    for (QLocalSocket *localClient : localClients) {' \
'        if (localClient) {' \
'            localClient->disconnect();' \
'            localClient->abort();' \
'            localClient->deleteLater();' \
'        }' \
'    }' \
'}' \
'' \
'void TelemetryServer::broadcast(const QJsonObject &payload)' \
'{' \
'    // Avoid JSON serialization work when no WebSocket or Unix socket clients are connected.' \
'    if (m_clients.isEmpty() && m_localClients.isEmpty()) {' \
'        return;' \
'    }' \
'' \
'    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);' \
'    const QString textPayload = QString::fromUtf8(data);' \
'' \
'    broadcast(textPayload);' \
'}' \
'' \
'void TelemetryServer::broadcast(const QString &message)' \
'{' \
'    for (QWebSocket *client : std::as_const(m_clients)) {' \
'        if (client && client->isValid()) {' \
'            client->sendTextMessage(message);' \
'        }' \
'    }' \
'' \
'    if (!m_localClients.isEmpty()) {' \
'        QByteArray linePayload = message.toUtf8();' \
'        if (!linePayload.endsWith('\''\n'\'')) {' \
'            linePayload.append('\''\n'\'');' \
'        }' \
'        for (QLocalSocket *localClient : std::as_const(m_localClients)) {' \
'            if (localClient && localClient->state() == QLocalSocket::ConnectedState) {' \
'                localClient->write(linePayload);' \
'            }' \
'        }' \
'    }' \
'}' \
'' \
'bool TelemetryServer::sendToClient(quint64 clientId, const QJsonObject &payload)' \
'{' \
'    if (!m_clients.contains(clientId) && !m_localClients.contains(clientId)) {' \
'        return false;' \
'    }' \
'' \
'    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);' \
'    return sendToClient(clientId, QString::fromUtf8(data));' \
'}' \
'' \
'bool TelemetryServer::sendToClient(quint64 clientId, const QString &message)' \
'{' \
'    if (QWebSocket *client = m_clients.value(clientId, nullptr)) {' \
'        if (!client->isValid()) {' \
'            return false;' \
'        }' \
'        client->sendTextMessage(message);' \
'        return true;' \
'    }' \
'' \
'    if (QLocalSocket *localClient = m_localClients.value(clientId, nullptr)) {' \
'        if (localClient->state() != QLocalSocket::ConnectedState) {' \
'            return false;' \
'        }' \
'        QByteArray linePayload = message.toUtf8();' \
'        if (!linePayload.endsWith('\''\n'\'')) {' \
'            linePayload.append('\''\n'\'');' \
'        }' \
'        localClient->write(linePayload);' \
'        return true;' \
'    }' \
'' \
'    return false;' \
'}' \
'' \
'void TelemetryServer::onNewConnection()' \
'{' \
'    QWebSocket *clientSocket = m_server->nextPendingConnection();' \
'    if (!clientSocket) {' \
'        return;' \
'    }' \
'' \
'    const quint64 clientId = m_nextClientId++;' \
'    const QString peerAddr = clientSocket->peerAddress().toString();' \
'    const quint16 peerPort = clientSocket->peerPort();' \
'' \
'    clientSocket->setProperty("netmonClientId", QVariant::fromValue(clientId));' \
'    m_clients.insert(clientId, clientSocket);' \
'' \
'    connect(clientSocket, &QWebSocket::textMessageReceived,' \
'            this, &TelemetryServer::onTextMessageReceived);' \
'    connect(clientSocket, &QWebSocket::disconnected,' \
'            this, &TelemetryServer::onClientDisconnected);' \
'' \
'    qInfo() << "Client" << clientId << "connected from"' \
'            << QStringLiteral("%1:%2").arg(peerAddr).arg(peerPort)' \
'            << "| Total clients:" << clientCount();' \
'' \
'    emit clientConnected(peerAddr);' \
'    emit clientSessionOpened(clientId, peerAddr);' \
'}' \
'' \
'void TelemetryServer::onTextMessageReceived(const QString &message)' \
'{' \
'    auto *clientSocket = qobject_cast<QWebSocket *>(sender());' \
'    const QString peerAddr = clientSocket ? clientSocket->peerAddress().toString() : QStringLiteral("unknown");' \
'' \
'    qDebug() << "Message from" << peerAddr << ":" << message;' \
'    emit messageReceived(peerAddr, message);' \
'}' \
'' \
'void TelemetryServer::onClientDisconnected()' \
'{' \
'    // Relies on Qt signal dispatch staying on the server'\''s thread.' \
'    auto *clientSocket = qobject_cast<QWebSocket *>(sender());' \
'    if (!clientSocket) {' \
'        return;' \
'    }' \
'' \
'    const quint64 clientId = clientSocket->property("netmonClientId").toULongLong();' \
'    const QString peerAddr = clientSocket->peerAddress().toString();' \
'' \
'    if (clientId != 0) {' \
'        m_clients.remove(clientId);' \
'    }' \
'    clientSocket->deleteLater();' \
'' \
'    qInfo() << "Client" << clientId << "disconnected:" << peerAddr' \
'            << "| Remaining clients:" << clientCount();' \
'' \
'    emit clientDisconnected(peerAddr);' \
'}' \
'' \
'void TelemetryServer::onNewLocalConnection()' \
'{' \
'    while (m_localServer && m_localServer->hasPendingConnections()) {' \
'        QLocalSocket *localSocket = m_localServer->nextPendingConnection();' \
'        if (!localSocket) {' \
'            continue;' \
'        }' \
'' \
'        const quint64 clientId = m_nextClientId++;' \
'        const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);' \
'' \
'        localSocket->setProperty("netmonClientId", QVariant::fromValue(clientId));' \
'        m_localClients.insert(clientId, localSocket);' \
'' \
'        connect(localSocket, &QLocalSocket::readyRead,' \
'                this, &TelemetryServer::onLocalReadyRead);' \
'        connect(localSocket, &QLocalSocket::disconnected,' \
'                this, &TelemetryServer::onLocalClientDisconnected);' \
'' \
'        qInfo() << "Local client" << clientId << "connected on" << m_localSocketPath' \
'                << "| Total clients:" << clientCount();' \
'' \
'        emit clientConnected(peerAddr);' \
'        emit clientSessionOpened(clientId, peerAddr);' \
'    }' \
'}' \
'' \
'void TelemetryServer::onLocalReadyRead()' \
'{' \
'    auto *localSocket = qobject_cast<QLocalSocket *>(sender());' \
'    if (!localSocket) {' \
'        return;' \
'    }' \
'' \
'    const quint64 clientId = localSocket->property("netmonClientId").toULongLong();' \
'    if (clientId == 0) {' \
'        return;' \
'    }' \
'' \
'    QByteArray &buffer = m_localReadBuffers[clientId];' \
'    buffer.append(localSocket->readAll());' \
'' \
'    constexpr qsizetype kMaxLineBytes = 64 * 1024;' \
'    if (buffer.size() > kMaxLineBytes && !buffer.contains('\''\n'\'')) {' \
'        qWarning() << "Dropping oversized unterminated message from local client" << clientId;' \
'        buffer.clear();' \
'        localSocket->disconnectFromServer();' \
'        return;' \
'    }' \
'' \
'    qsizetype newlineIdx = -1;' \
'    while ((newlineIdx = buffer.indexOf('\''\n'\'')) != -1) {' \
'        const QByteArray line = buffer.left(newlineIdx).trimmed();' \
'        buffer.remove(0, newlineIdx + 1);' \
'        if (!line.isEmpty()) {' \
'            const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);' \
'            const QString msg = QString::fromUtf8(line);' \
'            qDebug() << "Message from" << peerAddr << ":" << msg;' \
'            emit messageReceived(peerAddr, msg);' \
'        }' \
'    }' \
'}' \
'' \
'void TelemetryServer::onLocalClientDisconnected()' \
'{' \
'    auto *localSocket = qobject_cast<QLocalSocket *>(sender());' \
'    if (!localSocket) {' \
'        return;' \
'    }' \
'' \
'    const quint64 clientId = localSocket->property("netmonClientId").toULongLong();' \
'    const QString peerAddr = QStringLiteral("unix:%1").arg(clientId);' \
'' \
'    if (clientId != 0) {' \
'        m_localClients.remove(clientId);' \
'        m_localReadBuffers.remove(clientId);' \
'    }' \
'    localSocket->deleteLater();' \
'' \
'    qInfo() << "Local client" << clientId << "disconnected"' \
'            << "| Remaining clients:" << clientCount();' \
'' \
'    emit clientDisconnected(peerAddr);' \
'}' \
> "${DAEMON_DIR}/src/TelemetryServer.cpp"

# ---------------------------------------------------------------------------
# 3. daemon/netmon-daemon/src/main.cpp
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file main.cpp' \
' * @brief Entry point wiring CLI configuration, GeoResolver, HostOriginResolver, TelemetryServer,' \
' *        ConnectionMonitor, active-socket replay, systemd readiness/watchdog, and SIGINT/SIGTERM shutdown.' \
' *' \
' * Emits WebSocket and Unix Domain Socket JSON frames of type @c host_info, @c connection_open,' \
' * @c traffic_update, @c connection_close, and @c heartbeat. All timers and callbacks run on' \
' * the single @c QCoreApplication event loop.' \
' */' \
'#include <QCommandLineOption>' \
'#include <QCommandLineParser>' \
'#include <QCoreApplication>' \
'#include <QDateTime>' \
'#include <QDebug>' \
'#include <QHash>' \
'#include <QJsonArray>' \
'#include <QJsonObject>' \
'#include <QSocketNotifier>' \
'#include <QTimer>' \
'' \
'#include <algorithm>' \
'#include <cerrno>' \
'#include <csignal>' \
'#include <memory>' \
'#include <sys/socket.h>' \
'#include <unistd.h>' \
'' \
'#include "ConnectionMonitor.h"' \
'#include "GeoResolver.h"' \
'#include "HostOriginResolver.h"' \
'#include "SystemdNotifier.h"' \
'#include "TelemetryServer.h"' \
'' \
'namespace {' \
'' \
'// Self-pipe socketpair bridging async-signal-safe POSIX signal delivery into Qt'\''s event loop.' \
'int g_signalFds[2] = {-1, -1};' \
'' \
'struct SignalPipeGuard {' \
'    ~SignalPipeGuard()' \
'    {' \
'        if (g_signalFds[0] >= 0) {' \
'            ::close(g_signalFds[0]);' \
'            g_signalFds[0] = -1;' \
'        }' \
'        if (g_signalFds[1] >= 0) {' \
'            ::close(g_signalFds[1]);' \
'            g_signalFds[1] = -1;' \
'        }' \
'    }' \
'};' \
'' \
'void handleUnixSignal(int sig)' \
'{' \
'    const int savedErrno = errno;' \
'    if (g_signalFds[0] >= 0) {' \
'        const auto byte = static_cast<unsigned char>(sig);' \
'        if (::write(g_signalFds[0], &byte, sizeof(byte)) < 0) {' \
'            // Non-blocking best-effort wakeup inside async-signal context.' \
'        }' \
'    }' \
'    errno = savedErrno;' \
'}' \
'' \
'bool installSignalHandlers()' \
'{' \
'    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, g_signalFds) != 0) {' \
'        return false;' \
'    }' \
'' \
'    struct sigaction sa{};' \
'    sa.sa_handler = handleUnixSignal;' \
'    sigemptyset(&sa.sa_mask);' \
'    sa.sa_flags = SA_RESTART;' \
'' \
'    if (::sigaction(SIGINT, &sa, nullptr) != 0 || ::sigaction(SIGTERM, &sa, nullptr) != 0) {' \
'        return false;' \
'    }' \
'' \
'    return true;' \
'}' \
'' \
'} // namespace' \
'' \
'int main(int argc, char *argv[])' \
'{' \
'    // Declared before QCoreApplication so fds outlive QSocketNotifier destruction on exit.' \
'    SignalPipeGuard signalPipeGuard;' \
'    const bool signalsInstalled = installSignalHandlers();' \
'' \
'    QCoreApplication app(argc, argv);' \
'    app.setApplicationName(QStringLiteral("netmon-daemon-fc"));' \
'    app.setApplicationVersion(QStringLiteral("0.6.0"));' \
'' \
'    QCommandLineParser parser;' \
'    parser.setApplicationDescription(' \
'        QStringLiteral("Dual-stack Linux TCP socket and GeoIP telemetry WebSocket + Unix socket daemon.")' \
'    );' \
'    parser.addHelpOption();' \
'    parser.addVersionOption();' \
'' \
'    const QCommandLineOption portOpt(' \
'        {QStringLiteral("p"), QStringLiteral("port")},' \
'        QStringLiteral("WebSocket server listen port (1-65535)."),' \
'        QStringLiteral("port"),' \
'        QStringLiteral("8080")' \
'    );' \
'    const QCommandLineOption intervalOpt(' \
'        {QStringLiteral("i"), QStringLiteral("interval")},' \
'        QStringLiteral("Socket scan interval in milliseconds (100-60000)."),' \
'        QStringLiteral("ms"),' \
'        QStringLiteral("1000")' \
'    );' \
'    const QCommandLineOption socketOpt(' \
'        {QStringLiteral("s"), QStringLiteral("socket")},' \
'        QStringLiteral("Unix Domain Socket path for local CLI tools (\"none\" to disable)."),' \
'        QStringLiteral("path"),' \
'        QStringLiteral("/run/netmon/netmon.sock")' \
'    );' \
'    const QCommandLineOption cityDbOpt(' \
'        QStringLiteral("city-db"),' \
'        QStringLiteral("Filesystem path to MaxMind GeoLite2-City.mmdb."),' \
'        QStringLiteral("path"),' \
'        QStringLiteral("/usr/share/GeoIP/GeoLite2-City.mmdb")' \
'    );' \
'    const QCommandLineOption asnDbOpt(' \
'        QStringLiteral("asn-db"),' \
'        QStringLiteral("Filesystem path to MaxMind GeoLite2-ASN.mmdb."),' \
'        QStringLiteral("path"),' \
'        QStringLiteral("/usr/share/GeoIP/GeoLite2-ASN.mmdb")' \
'    );' \
'' \
'    parser.addOption(portOpt);' \
'    parser.addOption(intervalOpt);' \
'    parser.addOption(socketOpt);' \
'    parser.addOption(cityDbOpt);' \
'    parser.addOption(asnDbOpt);' \
'    parser.process(app);' \
'' \
'    bool okPort = false;' \
'    const uint parsedPort = parser.value(portOpt).toUInt(&okPort);' \
'    if (!okPort || parsedPort == 0 || parsedPort > 65535) {' \
'        qCritical() << "Invalid --port value:" << parser.value(portOpt) << "(expected 1-65535)";' \
'        return 1;' \
'    }' \
'' \
'    bool okInterval = false;' \
'    const int scanIntervalMs = parser.value(intervalOpt).toInt(&okInterval);' \
'    if (!okInterval || scanIntervalMs < 100 || scanIntervalMs > 60000) {' \
'        qCritical() << "Invalid --interval value:" << parser.value(intervalOpt)' \
'                    << "(expected 100-60000 ms)";' \
'        return 1;' \
'    }' \
'' \
'    const quint16 wsPort = static_cast<quint16>(parsedPort);' \
'    QString socketPath = parser.value(socketOpt).trimmed();' \
'    if (socketPath.compare(QStringLiteral("none"), Qt::CaseInsensitive) == 0) {' \
'        socketPath.clear();' \
'    }' \
'    const QString cityDbPath = parser.value(cityDbOpt);' \
'    const QString asnDbPath = parser.value(asnDbOpt);' \
'' \
'    qInfo() << "==========================================";' \
'    qInfo() << " Starting netmon-daemon-fc (Dual-Stack + Host Geo)";' \
'    qInfo() << "==========================================";' \
'' \
'    if (!signalsInstalled) {' \
'        qWarning() << "Warning: Failed to install SIGINT/SIGTERM socketpair handler; using default termination.";' \
'    }' \
'' \
'    // 1. Initialize GeoIP + ASN Engine (degrades gracefully if either .mmdb file is unavailable)' \
'    GeoResolver geoResolver(cityDbPath.toStdString(), asnDbPath.toStdString());' \
'    if (!geoResolver.isLoaded()) {' \
'        qWarning() << "Warning: GeoIP City database unavailable. Coordinates will be null.";' \
'    }' \
'    if (!geoResolver.isAsnLoaded()) {' \
'        qWarning() << "Warning: GeoIP ASN database unavailable. Org tags will be empty.";' \
'    }' \
'' \
'    // 2. Start Telemetry Server (WebSocket bind failure is fatal; Unix socket warns on unprivileged runs)' \
'    TelemetryServer server(wsPort, socketPath, &app);' \
'    if (!server.start()) {' \
'        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;' \
'        return 1;' \
'    }' \
'' \
'    // 3. Initialize Host Origin Resolver (60s refresh; declared after geoResolver so it destructs first)' \
'    HostOriginResolver hostResolver(geoResolver, 60000, &app);' \
'' \
'    // Live snapshot of open connection_open payloads keyed by HostConnection::key() for client replay.' \
'    QHash<QString, QJsonObject> activePackets;' \
'' \
'    const auto buildHostInfoPacket = [](const HostOriginInfo &origin) -> QJsonObject {' \
'        QJsonObject packet;' \
'        packet[QStringLiteral("type")] = QStringLiteral("host_info");' \
'        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);' \
'        packet[QStringLiteral("publicIp")] = origin.publicIp;' \
'        packet[QStringLiteral("latitude")] = origin.location.latitude;' \
'        packet[QStringLiteral("longitude")] = origin.location.longitude;' \
'        packet[QStringLiteral("city")] = origin.location.city;' \
'        packet[QStringLiteral("country")] = origin.location.country;' \
'        packet[QStringLiteral("asn")] = static_cast<qint64>(origin.location.asn);' \
'        packet[QStringLiteral("org")] = origin.location.org;' \
'        packet[QStringLiteral("isValid")] = origin.isValid;' \
'        return packet;' \
'    };' \
'' \
'    QObject::connect(&hostResolver, &HostOriginResolver::hostOriginUpdated,' \
'                     [&server, &buildHostInfoPacket](const HostOriginInfo &origin) {' \
'        const QString asnLabel = (origin.location.asn > 0)' \
'            ? QStringLiteral("AS%1 %2").arg(origin.location.asn).arg(origin.location.org)' \
'            : QStringLiteral("Unknown ASN");' \
'' \
'        qInfo().noquote() << QString("[HOST ORIGIN] %1 -> %2, %3 (%4, %5) [%6]")' \
'            .arg(origin.publicIp)' \
'            .arg(origin.location.city.isEmpty() ? QStringLiteral("Unknown City") : origin.location.city)' \
'            .arg(origin.location.country.isEmpty() ? QStringLiteral("??") : origin.location.country)' \
'            .arg(origin.location.latitude, 0, '\''f'\'', 4)' \
'            .arg(origin.location.longitude, 0, '\''f'\'', 4)' \
'            .arg(asnLabel);' \
'' \
'        server.broadcast(buildHostInfoPacket(origin));' \
'    });' \
'' \
'    // Unicast host origin and all currently active sockets to newly connected WebSocket or Unix clients.' \
'    QObject::connect(&server, &TelemetryServer::clientSessionOpened,' \
'                     [&server, &hostResolver, &activePackets, &buildHostInfoPacket](quint64 clientId, const QString &) {' \
'        const HostOriginInfo &origin = hostResolver.currentOrigin();' \
'        if (origin.isValid) {' \
'            server.sendToClient(clientId, buildHostInfoPacket(origin));' \
'        }' \
'' \
'        if (!activePackets.isEmpty()) {' \
'            QList<QJsonObject> replay = activePackets.values();' \
'            // Sort chronologically so frontend recentEvents preserves newest-first ordering.' \
'            std::sort(replay.begin(), replay.end(), [](const QJsonObject &a, const QJsonObject &b) {' \
'                return a.value(QStringLiteral("timestamp")).toString() <' \
'                       b.value(QStringLiteral("timestamp")).toString();' \
'            });' \
'' \
'            for (const QJsonObject &packet : replay) {' \
'                server.sendToClient(clientId, packet);' \
'            }' \
'' \
'            qInfo() << "Replayed" << replay.size() << "active sockets to client" << clientId;' \
'        }' \
'    });' \
'' \
'    // 4. Initialize Host Connection Monitor' \
'    ConnectionMonitor monitor(scanIntervalMs, &app);' \
'' \
'    // Reference captures remain valid for the entire app.exec() loop because all objects live on main().' \
'    // Event: New outbound external connection detected' \
'    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,' \
'                     [&server, &geoResolver, &activePackets](const HostConnection &conn) {' \
'        const GeoLocation loc = geoResolver.lookup(conn.remoteIp);' \
'' \
'        QJsonObject packet;' \
'        packet[QStringLiteral("type")] = QStringLiteral("connection_open");' \
'        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);' \
'        packet[QStringLiteral("key")] = conn.key();' \
'        packet[QStringLiteral("localIp")] = conn.localIp;' \
'        packet[QStringLiteral("localPort")] = conn.localPort;' \
'        packet[QStringLiteral("destIp")] = conn.remoteIp;' \
'        packet[QStringLiteral("destPort")] = conn.remotePort;' \
'        packet[QStringLiteral("process")] = conn.processName;' \
'        packet[QStringLiteral("rawProcess")] = conn.rawProcess;' \
'        packet[QStringLiteral("cmdline")] = conn.cmdline;' \
'        packet[QStringLiteral("pid")] = conn.pid;' \
'        packet[QStringLiteral("state")] = conn.state;' \
'        packet[QStringLiteral("latitude")] = loc.latitude;' \
'        packet[QStringLiteral("longitude")] = loc.longitude;' \
'        packet[QStringLiteral("city")] = loc.city;' \
'        packet[QStringLiteral("country")] = loc.country;' \
'        // Cast unsigned integers to qint64 because QJsonValue has no unsigned integer overload.' \
'        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);' \
'        packet[QStringLiteral("org")] = loc.org;' \
'        packet[QStringLiteral("bytesSent")] = static_cast<qint64>(conn.bytesSent);' \
'        packet[QStringLiteral("bytesReceived")] = static_cast<qint64>(conn.bytesReceived);' \
'' \
'        activePackets.insert(conn.key(), packet);' \
'' \
'        const QString procLabel = (!conn.rawProcess.isEmpty() && conn.rawProcess != conn.processName)' \
'            ? QStringLiteral("%1 (via %2)").arg(conn.processName, conn.rawProcess)' \
'            : conn.processName;' \
'' \
'        const QString asnLabel = (loc.asn > 0)' \
'            ? QStringLiteral("AS%1 %2").arg(loc.asn).arg(loc.org)' \
'            : QStringLiteral("Unknown ASN");' \
'' \
'        qInfo().noquote() << QString("[%1] %2 -> %3:%4 (%5, %6) [%7]")' \
'            .arg(procLabel)' \
'            .arg(conn.localPort)' \
'            .arg(conn.remoteIp)' \
'            .arg(conn.remotePort)' \
'            .arg(loc.city.isEmpty() ? QStringLiteral("Unknown City") : loc.city)' \
'            .arg(loc.country.isEmpty() ? QStringLiteral("??") : loc.country)' \
'            .arg(asnLabel);' \
'' \
'        server.broadcast(packet);' \
'    });' \
'' \
'    // Event: Batched real kernel byte counters and throughput rates for active sockets' \
'    QObject::connect(&monitor, &ConnectionMonitor::trafficUpdated,' \
'                     [&server, &activePackets](const QList<SocketTrafficSample> &samples) {' \
'        if (samples.isEmpty()) {' \
'            return;' \
'        }' \
'' \
'        // Keep replay counters fresh even while zero frontend clients are connected.' \
'        for (const SocketTrafficSample &sample : samples) {' \
'            auto it = activePackets.find(sample.key);' \
'            if (it != activePackets.end()) {' \
'                it.value()[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);' \
'                it.value()[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);' \
'            }' \
'        }' \
'' \
'        if (server.clientCount() == 0) {' \
'            return;' \
'        }' \
'' \
'        QJsonArray items;' \
'        for (const SocketTrafficSample &sample : samples) {' \
'            QJsonObject entry;' \
'            entry[QStringLiteral("key")] = sample.key;' \
'            entry[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);' \
'            entry[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);' \
'            entry[QStringLiteral("bytesPerSec")] = sample.bytesPerSec;' \
'            items.append(entry);' \
'        }' \
'' \
'        QJsonObject packet;' \
'        packet[QStringLiteral("type")] = QStringLiteral("traffic_update");' \
'        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);' \
'        packet[QStringLiteral("samples")] = items;' \
'' \
'        server.broadcast(packet);' \
'    });' \
'' \
'    // Event: Connection terminated / closed' \
'    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,' \
'                     [&server, &activePackets](const QString &connectionKey) {' \
'        activePackets.remove(connectionKey);' \
'' \
'        QJsonObject packet;' \
'        packet[QStringLiteral("type")] = QStringLiteral("connection_close");' \
'        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);' \
'        packet[QStringLiteral("key")] = connectionKey;' \
'' \
'        server.broadcast(packet);' \
'    });' \
'' \
'    // 5. Periodic heartbeat (suppressed when no WebSocket or Unix socket clients are attached)' \
'    QTimer heartbeatTimer;' \
'    QObject::connect(&heartbeatTimer, &QTimer::timeout, [&server]() {' \
'        if (server.clientCount() > 0) {' \
'            QJsonObject ping;' \
'            ping[QStringLiteral("type")] = QStringLiteral("heartbeat");' \
'            ping[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);' \
'            server.broadcast(ping);' \
'        }' \
'    });' \
'    heartbeatTimer.start(5000);' \
'' \
'    // 6. Optional systemd watchdog timer when WatchdogSec is configured' \
'    QTimer watchdogTimer;' \
'    const int watchdogMs = SystemdNotifier::watchdogIntervalMs();' \
'    if (watchdogMs > 0) {' \
'        QObject::connect(&watchdogTimer, &QTimer::timeout, []() {' \
'            SystemdNotifier::notifyWatchdog();' \
'        });' \
'        watchdogTimer.start(watchdogMs);' \
'        qInfo() << "Systemd watchdog enabled with ping interval:" << watchdogMs << "ms";' \
'    }' \
'' \
'    // 7. Graceful shutdown on SIGINT / SIGTERM via Qt event loop' \
'    std::unique_ptr<QSocketNotifier> signalNotifier;' \
'    if (signalsInstalled) {' \
'        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);' \
'        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app,' \
'                         [&app, &signalNotifier, &watchdogTimer, &heartbeatTimer, &monitor, &hostResolver, &server]() {' \
'            signalNotifier->setEnabled(false);' \
'' \
'            unsigned char sigByte = 0;' \
'            while (::read(g_signalFds[1], &sigByte, sizeof(sigByte)) > 0) {' \
'            }' \
'' \
'            qInfo() << "Received signal" << static_cast<int>(sigByte)' \
'                    << "- shutting down netmon-daemon-fc gracefully...";' \
'' \
'            SystemdNotifier::notifyStopping();' \
'            watchdogTimer.stop();' \
'            heartbeatTimer.stop();' \
'            monitor.stop();' \
'            hostResolver.stop();' \
'            server.stop();' \
'            app.quit();' \
'        });' \
'    }' \
'' \
'    hostResolver.start();' \
'    monitor.start();' \
'' \
'    const QString readyDetail = server.isLocalListening()' \
'        ? QStringLiteral("Listening on ws://0.0.0.0:%1 and unix://%2").arg(wsPort).arg(socketPath)' \
'        : QStringLiteral("Listening on ws://0.0.0.0:%1").arg(wsPort);' \
'    SystemdNotifier::notifyReady(readyDetail);' \
'' \
'    return app.exec();' \
'}' \
> "${DAEMON_DIR}/src/main.cpp"

# ---------------------------------------------------------------------------
# 4. daemon/netmon-daemon/systemd/netmon-daemon-fc.service
# ---------------------------------------------------------------------------
printf '%s\n' \
'[Unit]' \
'Description=Netmon Telemetry WebSocket & IPC Daemon (netmon-daemon-fc)' \
'After=network-online.target' \
'Wants=network-online.target' \
'' \
'[Service]' \
'Type=notify' \
'NotifyAccess=main' \
'Environment=NETMON_OPTS=' \
'EnvironmentFile=-/etc/sysconfig/netmon-daemon-fc' \
'ExecStart=/usr/local/bin/netmon-daemon-fc $NETMON_OPTS' \
'Restart=on-failure' \
'RestartSec=3s' \
'WatchdogSec=30s' \
'TimeoutStopSec=10s' \
'' \
'# Create /run/netmon owned by the dynamic UID so netmon-daemon-fc can bind /run/netmon/netmon.sock' \
'RuntimeDirectory=netmon' \
'RuntimeDirectoryMode=0755' \
'' \
'# Non-root dynamic UID with scoped capabilities for Netlink SOCK_DIAG and cross-UID /proc/<pid>/fd attribution' \
'DynamicUser=yes' \
'AmbientCapabilities=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH' \
'CapabilityBoundingSet=CAP_NET_ADMIN CAP_SYS_PTRACE CAP_DAC_READ_SEARCH' \
'NoNewPrivileges=true' \
'' \
'# Filesystem & kernel sandboxing (keep /proc visible for ::readlink attribution)' \
'ProtectSystem=strict' \
'ProtectHome=true' \
'PrivateTmp=true' \
'PrivateDevices=true' \
'ReadOnlyPaths=-/usr/share/GeoIP' \
'ProtectKernelTunables=true' \
'ProtectKernelModules=true' \
'ProtectControlGroups=true' \
'ProtectClock=true' \
'ProtectHostname=true' \
'LockPersonality=true' \
'RestrictRealtime=true' \
'RestrictSUIDSGID=true' \
'RestrictNamespaces=true' \
'RestrictAddressFamilies=AF_INET AF_INET6 AF_NETLINK AF_UNIX' \
'SystemCallFilter=@system-service' \
'SystemCallErrorNumber=EPERM' \
'' \
'[Install]' \
'WantedBy=multi-user.target' \
> "${DAEMON_DIR}/systemd/netmon-daemon-fc.service"

# ---------------------------------------------------------------------------
# 5. daemon/netmon-daemon/tests/TestGeoAndServer.cpp
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file TestGeoAndServer.cpp' \
' * @brief QtTest unit suite covering GeoResolver graceful degradation / system DB lookup' \
' *        and TelemetryServer unicast/broadcast WebSocket + Unix Domain Socket behavior.' \
' */' \
'#include <QAbstractSocket>' \
'#include <QFileInfo>' \
'#include <QJsonDocument>' \
'#include <QJsonObject>' \
'#include <QList>' \
'#include <QLocalSocket>' \
'#include <QObject>' \
'#include <QSignalSpy>' \
'#include <QStringList>' \
'#include <QTcpServer>' \
'#include <QTemporaryDir>' \
'#include <QUrl>' \
'#include <QWebSocket>' \
'#include <QtTest>' \
'' \
'#include "GeoResolver.h"' \
'#include "TelemetryServer.h"' \
'' \
'namespace {' \
'' \
'quint16 allocateEphemeralPort()' \
'{' \
'    QTcpServer probe;' \
'    if (!probe.listen(QHostAddress::LocalHost, 0)) {' \
'        return 0;' \
'    }' \
'    const quint16 port = probe.serverPort();' \
'    probe.close();' \
'    return port;' \
'}' \
'' \
'} // namespace' \
'' \
'class GeoAndServerTest : public QObject' \
'{' \
'    Q_OBJECT' \
'' \
'private slots:' \
'    void testGeoResolverMissingDatabases();' \
'    void testGeoResolverSystemDatabasesIfPresent();' \
'    void testTelemetryServerUnicastAndBroadcast();' \
'    void testTelemetryServerUnixSocketUnicastAndBroadcast();' \
'};' \
'' \
'void GeoAndServerTest::testGeoResolverMissingDatabases()' \
'{' \
'    GeoResolver resolver("/nonexistent/GeoLite2-City.mmdb", "/nonexistent/GeoLite2-ASN.mmdb");' \
'    QVERIFY(!resolver.isLoaded());' \
'    QVERIFY(!resolver.isAsnLoaded());' \
'' \
'    const GeoLocation missingIp = resolver.lookup(QStringLiteral("8.8.8.8"));' \
'    QVERIFY(!missingIp.isValid);' \
'    QCOMPARE(missingIp.asn, quint32{0});' \
'    QVERIFY(missingIp.city.isEmpty());' \
'' \
'    const GeoLocation emptyIp = resolver.lookup(QString());' \
'    QVERIFY(!emptyIp.isValid);' \
'}' \
'' \
'void GeoAndServerTest::testGeoResolverSystemDatabasesIfPresent()' \
'{' \
'    const QString cityPath = QStringLiteral("/usr/share/GeoIP/GeoLite2-City.mmdb");' \
'    const QString asnPath = QStringLiteral("/usr/share/GeoIP/GeoLite2-ASN.mmdb");' \
'' \
'    if (!QFileInfo::exists(cityPath) || !QFileInfo::exists(asnPath)) {' \
'        QSKIP("System GeoLite2 .mmdb files not installed under /usr/share/GeoIP");' \
'    }' \
'' \
'    GeoResolver resolver;' \
'    QVERIFY(resolver.isLoaded());' \
'    QVERIFY(resolver.isAsnLoaded());' \
'' \
'    const GeoLocation dnsLoc = resolver.lookup(QStringLiteral("8.8.8.8"));' \
'    QVERIFY(dnsLoc.isValid);' \
'    QVERIFY(dnsLoc.latitude != 0.0 || dnsLoc.longitude != 0.0);' \
'    QVERIFY(!dnsLoc.country.isEmpty());' \
'    QVERIFY(dnsLoc.asn > 0);' \
'    QVERIFY(!dnsLoc.org.isEmpty());' \
'}' \
'' \
'void GeoAndServerTest::testTelemetryServerUnicastAndBroadcast()' \
'{' \
'    const quint16 testPort = allocateEphemeralPort();' \
'    QVERIFY(testPort != 0);' \
'' \
'    TelemetryServer server(testPort);' \
'    QVERIFY(server.start());' \
'    QVERIFY(!server.isLocalListening());' \
'    QCOMPARE(server.clientCount(), 0);' \
'' \
'    QList<quint64> openedIds;' \
'    QObject::connect(&server, &TelemetryServer::clientSessionOpened,' \
'                     [&openedIds](quint64 id, const QString &) { openedIds.append(id); });' \
'' \
'    QWebSocket client1;' \
'    QWebSocket client2;' \
'    QStringList msgs1;' \
'    QStringList msgs2;' \
'' \
'    QObject::connect(&client1, &QWebSocket::textMessageReceived,' \
'                     [&msgs1](const QString &msg) { msgs1.append(msg); });' \
'    QObject::connect(&client2, &QWebSocket::textMessageReceived,' \
'                     [&msgs2](const QString &msg) { msgs2.append(msg); });' \
'' \
'    const QUrl url(QStringLiteral("ws://127.0.0.1:%1").arg(testPort));' \
'    client1.open(url);' \
'    QTRY_COMPARE(openedIds.size(), 1);' \
'    QCOMPARE(server.clientCount(), 1);' \
'' \
'    client2.open(url);' \
'    QTRY_COMPARE(openedIds.size(), 2);' \
'    QCOMPARE(server.clientCount(), 2);' \
'' \
'    // Unicast should only reach client1.' \
'    QJsonObject unicastPayload;' \
'    unicastPayload[QStringLiteral("type")] = QStringLiteral("host_info");' \
'    unicastPayload[QStringLiteral("tag")] = QStringLiteral("only-client-1");' \
'    QVERIFY(server.sendToClient(openedIds[0], unicastPayload));' \
'    QVERIFY(!server.sendToClient(999999ULL, unicastPayload));' \
'' \
'    QTRY_COMPARE(msgs1.size(), 1);' \
'    QTest::qWait(50);' \
'    QCOMPARE(msgs2.size(), 0);' \
'' \
'    const QJsonObject parsed1 = QJsonDocument::fromJson(msgs1[0].toUtf8()).object();' \
'    QCOMPARE(parsed1.value(QStringLiteral("tag")).toString(), QStringLiteral("only-client-1"));' \
'' \
'    // Broadcast should reach both clients.' \
'    QJsonObject broadcastPayload;' \
'    broadcastPayload[QStringLiteral("type")] = QStringLiteral("heartbeat");' \
'    server.broadcast(broadcastPayload);' \
'' \
'    QTRY_COMPARE(msgs1.size(), 2);' \
'    QTRY_COMPARE(msgs2.size(), 1);' \
'' \
'    server.stop();' \
'    QCOMPARE(server.clientCount(), 0);' \
'    QTRY_COMPARE(client1.state(), QAbstractSocket::UnconnectedState);' \
'    QTRY_COMPARE(client2.state(), QAbstractSocket::UnconnectedState);' \
'}' \
'' \
'void GeoAndServerTest::testTelemetryServerUnixSocketUnicastAndBroadcast()' \
'{' \
'    const quint16 testPort = allocateEphemeralPort();' \
'    QVERIFY(testPort != 0);' \
'' \
'    QTemporaryDir tempDir;' \
'    QVERIFY(tempDir.isValid());' \
'    const QString sockPath = tempDir.filePath(QStringLiteral("netmon.sock"));' \
'' \
'    TelemetryServer server(testPort, sockPath);' \
'    QVERIFY(server.start());' \
'    QVERIFY(server.isLocalListening());' \
'    QCOMPARE(server.clientCount(), 0);' \
'' \
'    QList<quint64> openedIds;' \
'    QObject::connect(&server, &TelemetryServer::clientSessionOpened,' \
'                     [&openedIds](quint64 id, const QString &) { openedIds.append(id); });' \
'' \
'    QSignalSpy msgSpy(&server, &TelemetryServer::messageReceived);' \
'' \
'    QLocalSocket localClient;' \
'    QByteArray localBuffer;' \
'    QStringList localLines;' \
'    QObject::connect(&localClient, &QLocalSocket::readyRead, [&localClient, &localBuffer, &localLines]() {' \
'        localBuffer.append(localClient.readAll());' \
'        qsizetype idx = -1;' \
'        while ((idx = localBuffer.indexOf('\''\n'\'')) != -1) {' \
'            const QByteArray line = localBuffer.left(idx).trimmed();' \
'            localBuffer.remove(0, idx + 1);' \
'            if (!line.isEmpty()) {' \
'                localLines.append(QString::fromUtf8(line));' \
'            }' \
'        }' \
'    });' \
'' \
'    QWebSocket wsClient;' \
'    QStringList wsMessages;' \
'    QObject::connect(&wsClient, &QWebSocket::textMessageReceived,' \
'                     [&wsMessages](const QString &msg) { wsMessages.append(msg); });' \
'' \
'    localClient.connectToServer(sockPath);' \
'    QTRY_COMPARE(openedIds.size(), 1);' \
'    QCOMPARE(server.localClientCount(), 1);' \
'    QCOMPARE(server.clientCount(), 1);' \
'' \
'    wsClient.open(QUrl(QStringLiteral("ws://127.0.0.1:%1").arg(testPort)));' \
'    QTRY_COMPARE(openedIds.size(), 2);' \
'    QCOMPARE(server.webSocketClientCount(), 1);' \
'    QCOMPARE(server.clientCount(), 2);' \
'' \
'    // Unicast to the Unix socket client only.' \
'    QJsonObject unicastPayload;' \
'    unicastPayload[QStringLiteral("type")] = QStringLiteral("host_info");' \
'    unicastPayload[QStringLiteral("tag")] = QStringLiteral("only-local");' \
'    QVERIFY(server.sendToClient(openedIds[0], unicastPayload));' \
'' \
'    QTRY_COMPARE(localLines.size(), 1);' \
'    QTest::qWait(50);' \
'    QCOMPARE(wsMessages.size(), 0);' \
'' \
'    const QJsonObject parsedLocal = QJsonDocument::fromJson(localLines[0].toUtf8()).object();' \
'    QCOMPARE(parsedLocal.value(QStringLiteral("tag")).toString(), QStringLiteral("only-local"));' \
'' \
'    // Broadcast reaches both Unix socket and WebSocket clients.' \
'    QJsonObject broadcastPayload;' \
'    broadcastPayload[QStringLiteral("type")] = QStringLiteral("heartbeat");' \
'    server.broadcast(broadcastPayload);' \
'' \
'    QTRY_COMPARE(localLines.size(), 2);' \
'    QTRY_COMPARE(wsMessages.size(), 1);' \
'' \
'    // Inbound NDJSON line from local client triggers messageReceived.' \
'    localClient.write(QByteArrayLiteral("{\"cmd\":\"ping\"}\n"));' \
'    localClient.flush();' \
'    QTRY_COMPARE(msgSpy.count(), 1);' \
'    QCOMPARE(msgSpy.at(0).at(1).toString(), QStringLiteral("{\"cmd\":\"ping\"}"));' \
'' \
'    server.stop();' \
'    QCOMPARE(server.clientCount(), 0);' \
'    QVERIFY(!server.isLocalListening());' \
'    QVERIFY(!QFileInfo::exists(sockPath));' \
'}' \
'' \
'QTEST_MAIN(GeoAndServerTest)' \
'#include "TestGeoAndServer.moc"' \
> "${DAEMON_DIR}/tests/TestGeoAndServer.cpp"

echo "Done updating daemon Unix Domain Socket support."