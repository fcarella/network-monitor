#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${DAEMON_DIR}/src/TelemetryServer.h"
/**
 * @file TelemetryServer.h
 * @brief Non-blocking WebSocket server broadcasting and unicasting JSON telemetry frames to clients.
 */
#pragma once

#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QWebSocket>
#include <QWebSocketServer>
#include <memory>

/**
 * @brief Manages client WebSocket sessions and sends network telemetry events.
 *
 * Uses @c QWebSocketServer::NonSecureMode (@c ws://) bound to @c QHostAddress::Any.
 * Must be driven from a single Qt event-loop thread (@c m_clients is not mutex-guarded).
 * Client sockets returned by @c nextPendingConnection() are owned here and scheduled
 * for deletion via @c deleteLater() on disconnect or @c stop().
 */
class TelemetryServer : public QObject
{
    Q_OBJECT

public:
    /** @brief Constructs a server configured to listen on @p port when @c start() is called. */
    explicit TelemetryServer(quint16 port = 8080, QObject *parent = nullptr);
    ~TelemetryServer() override;

    /** @brief Starts listening on @c 0.0.0.0:<port>; returns false if bind fails. */
    bool start();
    /** @brief Closes the listening socket and disconnects/deletes all active clients. */
    void stop();

    /** @brief Serializes @p payload as compact UTF-8 JSON and sends it to all valid clients (no-op if none). */
    void broadcast(const QJsonObject &payload);
    /** @brief Sends a pre-serialized text frame to all currently valid clients. */
    void broadcast(const QString &message);

    /**
     * @brief Serializes @p payload and sends it to a single tracked client session.
     * @return True if @p clientId refers to a valid connected socket; false otherwise.
     */
    bool sendToClient(quint64 clientId, const QJsonObject &payload);
    /**
     * @brief Sends a pre-serialized text frame to a single tracked client session.
     * @return True if @p clientId refers to a valid connected socket; false otherwise.
     */
    bool sendToClient(quint64 clientId, const QString &message);

    /** @brief Returns the configured TCP listen port. */
    [[nodiscard]] quint16 port() const { return m_port; }
    /** @brief Returns the current number of tracked WebSocket clients. */
    [[nodiscard]] int clientCount() const { return static_cast<int>(m_clients.size()); }

signals:
    void clientConnected(const QString &peerAddress);
    /** @brief Emitted after a client session is registered with an opaque @p clientId for unicast replay. */
    void clientSessionOpened(quint64 clientId, const QString &peerAddress);
    void clientDisconnected(const QString &peerAddress);
    void messageReceived(const QString &peerAddress, const QString &message);

private slots:
    void onNewConnection();
    void onTextMessageReceived(const QString &message);
    void onClientDisconnected();

private:
    quint16 m_port;
    quint64 m_nextClientId{1};
    std::unique_ptr<QWebSocketServer> m_server; ///< Parented to @c this; unique_ptr ensures deterministic teardown.
    QHash<quint64, QWebSocket *> m_clients;     ///< Keyed by opaque clientId; sockets reaped via deleteLater().
};
EOF

cat << 'EOF' > "${DAEMON_DIR}/src/TelemetryServer.cpp"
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
EOF

cat << 'EOF' > "${DAEMON_DIR}/src/main.cpp"
/**
 * @file main.cpp
 * @brief Entry point wiring GeoResolver, HostOriginResolver, TelemetryServer, ConnectionMonitor,
 *        active-socket replay on client connect, periodic heartbeats, and SIGINT/SIGTERM shutdown.
 *
 * Emits WebSocket JSON frames of type @c host_info, @c connection_open, @c traffic_update,
 * @c connection_close, and @c heartbeat on port 8080. All timers and callbacks run on the single
 * @c QCoreApplication event loop.
 */
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QSocketNotifier>
#include <QTimer>

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <sys/socket.h>
#include <unistd.h>

#include "ConnectionMonitor.h"
#include "GeoResolver.h"
#include "HostOriginResolver.h"
#include "TelemetryServer.h"

namespace {

// Self-pipe socketpair bridging async-signal-safe POSIX signal delivery into Qt's event loop.
int g_signalFds[2] = {-1, -1};

struct SignalPipeGuard {
    ~SignalPipeGuard()
    {
        if (g_signalFds[0] >= 0) {
            ::close(g_signalFds[0]);
            g_signalFds[0] = -1;
        }
        if (g_signalFds[1] >= 0) {
            ::close(g_signalFds[1]);
            g_signalFds[1] = -1;
        }
    }
};

void handleUnixSignal(int sig)
{
    const int savedErrno = errno;
    if (g_signalFds[0] >= 0) {
        const auto byte = static_cast<unsigned char>(sig);
        if (::write(g_signalFds[0], &byte, sizeof(byte)) < 0) {
            // Non-blocking best-effort wakeup inside async-signal context.
        }
    }
    errno = savedErrno;
}

bool installSignalHandlers()
{
    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, g_signalFds) != 0) {
        return false;
    }

    struct sigaction sa{};
    sa.sa_handler = handleUnixSignal;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;

    if (::sigaction(SIGINT, &sa, nullptr) != 0 || ::sigaction(SIGTERM, &sa, nullptr) != 0) {
        return false;
    }

    return true;
}

} // namespace

int main(int argc, char *argv[])
{
    // Declared before QCoreApplication so fds outlive QSocketNotifier destruction on exit.
    SignalPipeGuard signalPipeGuard;
    const bool signalsInstalled = installSignalHandlers();

    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.5.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (Dual-Stack + Host Geo)";
    qInfo() << "==========================================";

    if (!signalsInstalled) {
        qWarning() << "Warning: Failed to install SIGINT/SIGTERM socketpair handler; using default termination.";
    }

    // 1. Initialize GeoIP + ASN Engine (degrades gracefully if either .mmdb file is unavailable)
    GeoResolver geoResolver;
    if (!geoResolver.isLoaded()) {
        qWarning() << "Warning: GeoIP City database unavailable. Coordinates will be null.";
    }
    if (!geoResolver.isAsnLoaded()) {
        qWarning() << "Warning: GeoIP ASN database unavailable. Org tags will be empty.";
    }

    // 2. Start WebSocket Telemetry Server (Port 8080; bind failure is fatal)
    constexpr quint16 wsPort = 8080;
    TelemetryServer server(wsPort, &app);
    if (!server.start()) {
        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;
        return 1;
    }

    // 3. Initialize Host Origin Resolver (60s refresh; declared after geoResolver so it destructs first)
    HostOriginResolver hostResolver(geoResolver, 60000, &app);

    // Live snapshot of open connection_open payloads keyed by HostConnection::key() for client replay.
    QHash<QString, QJsonObject> activePackets;

    const auto buildHostInfoPacket = [](const HostOriginInfo &origin) -> QJsonObject {
        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("host_info");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("publicIp")] = origin.publicIp;
        packet[QStringLiteral("latitude")] = origin.location.latitude;
        packet[QStringLiteral("longitude")] = origin.location.longitude;
        packet[QStringLiteral("city")] = origin.location.city;
        packet[QStringLiteral("country")] = origin.location.country;
        packet[QStringLiteral("asn")] = static_cast<qint64>(origin.location.asn);
        packet[QStringLiteral("org")] = origin.location.org;
        packet[QStringLiteral("isValid")] = origin.isValid;
        return packet;
    };

    QObject::connect(&hostResolver, &HostOriginResolver::hostOriginUpdated,
                     [&server, &buildHostInfoPacket](const HostOriginInfo &origin) {
        const QString asnLabel = (origin.location.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(origin.location.asn).arg(origin.location.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[HOST ORIGIN] %1 -> %2, %3 (%4, %5) [%6]")
            .arg(origin.publicIp)
            .arg(origin.location.city.isEmpty() ? QStringLiteral("Unknown City") : origin.location.city)
            .arg(origin.location.country.isEmpty() ? QStringLiteral("??") : origin.location.country)
            .arg(origin.location.latitude, 0, 'f', 4)
            .arg(origin.location.longitude, 0, 'f', 4)
            .arg(asnLabel);

        server.broadcast(buildHostInfoPacket(origin));
    });

    // Unicast host origin and all currently active sockets to newly connected clients.
    QObject::connect(&server, &TelemetryServer::clientSessionOpened,
                     [&server, &hostResolver, &activePackets, &buildHostInfoPacket](quint64 clientId, const QString &) {
        const HostOriginInfo &origin = hostResolver.currentOrigin();
        if (origin.isValid) {
            server.sendToClient(clientId, buildHostInfoPacket(origin));
        }

        if (!activePackets.isEmpty()) {
            QList<QJsonObject> replay = activePackets.values();
            // Sort chronologically so frontend recentEvents preserves newest-first ordering.
            std::sort(replay.begin(), replay.end(), [](const QJsonObject &a, const QJsonObject &b) {
                return a.value(QStringLiteral("timestamp")).toString() <
                       b.value(QStringLiteral("timestamp")).toString();
            });

            for (const QJsonObject &packet : replay) {
                server.sendToClient(clientId, packet);
            }

            qInfo() << "Replayed" << replay.size() << "active sockets to client" << clientId;
        }
    });

    // 4. Initialize Host Connection Monitor (1000ms scan interval)
    ConnectionMonitor monitor(1000, &app);

    // Reference captures remain valid for the entire app.exec() loop because all objects live on main().
    // Event: New outbound external connection detected
    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,
                     [&server, &geoResolver, &activePackets](const HostConnection &conn) {
        const GeoLocation loc = geoResolver.lookup(conn.remoteIp);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_open");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = conn.key();
        packet[QStringLiteral("localIp")] = conn.localIp;
        packet[QStringLiteral("localPort")] = conn.localPort;
        packet[QStringLiteral("destIp")] = conn.remoteIp;
        packet[QStringLiteral("destPort")] = conn.remotePort;
        packet[QStringLiteral("process")] = conn.processName;
        packet[QStringLiteral("rawProcess")] = conn.rawProcess;
        packet[QStringLiteral("cmdline")] = conn.cmdline;
        packet[QStringLiteral("pid")] = conn.pid;
        packet[QStringLiteral("state")] = conn.state;
        packet[QStringLiteral("latitude")] = loc.latitude;
        packet[QStringLiteral("longitude")] = loc.longitude;
        packet[QStringLiteral("city")] = loc.city;
        packet[QStringLiteral("country")] = loc.country;
        // Cast unsigned integers to qint64 because QJsonValue has no unsigned integer overload.
        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);
        packet[QStringLiteral("org")] = loc.org;
        packet[QStringLiteral("bytesSent")] = static_cast<qint64>(conn.bytesSent);
        packet[QStringLiteral("bytesReceived")] = static_cast<qint64>(conn.bytesReceived);

        activePackets.insert(conn.key(), packet);

        const QString procLabel = (!conn.rawProcess.isEmpty() && conn.rawProcess != conn.processName)
            ? QStringLiteral("%1 (via %2)").arg(conn.processName, conn.rawProcess)
            : conn.processName;

        const QString asnLabel = (loc.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(loc.asn).arg(loc.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[%1] %2 -> %3:%4 (%5, %6) [%7]")
            .arg(procLabel)
            .arg(conn.localPort)
            .arg(conn.remoteIp)
            .arg(conn.remotePort)
            .arg(loc.city.isEmpty() ? QStringLiteral("Unknown City") : loc.city)
            .arg(loc.country.isEmpty() ? QStringLiteral("??") : loc.country)
            .arg(asnLabel);

        server.broadcast(packet);
    });

    // Event: Batched real kernel byte counters and throughput rates for active sockets
    QObject::connect(&monitor, &ConnectionMonitor::trafficUpdated,
                     [&server, &activePackets](const QList<SocketTrafficSample> &samples) {
        if (samples.isEmpty()) {
            return;
        }

        // Keep replay counters fresh even while zero frontend clients are connected.
        for (const SocketTrafficSample &sample : samples) {
            auto it = activePackets.find(sample.key);
            if (it != activePackets.end()) {
                it.value()[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
                it.value()[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
            }
        }

        if (server.clientCount() == 0) {
            return;
        }

        QJsonArray items;
        for (const SocketTrafficSample &sample : samples) {
            QJsonObject entry;
            entry[QStringLiteral("key")] = sample.key;
            entry[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
            entry[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
            entry[QStringLiteral("bytesPerSec")] = sample.bytesPerSec;
            items.append(entry);
        }

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("traffic_update");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("samples")] = items;

        server.broadcast(packet);
    });

    // Event: Connection terminated / closed
    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,
                     [&server, &activePackets](const QString &connectionKey) {
        activePackets.remove(connectionKey);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_close");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = connectionKey;

        server.broadcast(packet);
    });

    // 5. Periodic heartbeat (suppressed when no WebSocket clients are attached)
    QTimer heartbeatTimer;
    QObject::connect(&heartbeatTimer, &QTimer::timeout, [&server]() {
        if (server.clientCount() > 0) {
            QJsonObject ping;
            ping[QStringLiteral("type")] = QStringLiteral("heartbeat");
            ping[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
            server.broadcast(ping);
        }
    });
    heartbeatTimer.start(5000);

    // 6. Graceful shutdown on SIGINT / SIGTERM via Qt event loop
    std::unique_ptr<QSocketNotifier> signalNotifier;
    if (signalsInstalled) {
        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);
        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app,
                         [&app, &signalNotifier, &heartbeatTimer, &monitor, &hostResolver, &server]() {
            signalNotifier->setEnabled(false);

            unsigned char sigByte = 0;
            while (::read(g_signalFds[1], &sigByte, sizeof(sigByte)) > 0) {
            }

            qInfo() << "Received signal" << static_cast<int>(sigByte)
                    << "- shutting down netmon-daemon gracefully...";

            heartbeatTimer.stop();
            monitor.stop();
            hostResolver.stop();
            server.stop();
            app.quit();
        });
    }

    hostResolver.start();
    monitor.start();

    return app.exec();
}
EOF

echo "Updated TelemetryServer.h, TelemetryServer.cpp, and main.cpp with unicast active-socket replay and graceful shutdown."