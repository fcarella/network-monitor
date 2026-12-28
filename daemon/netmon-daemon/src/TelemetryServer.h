/**
 * @file TelemetryServer.h
 * @brief Non-blocking WebSocket and Unix Domain Socket server broadcasting and
 *        unicasting JSON telemetry frames to browser and local CLI clients.
 */
#pragma once

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QObject>
#include <QString>
#include <QWebSocket>
#include <QWebSocketServer>
#include <memory>

/**
 * @brief Manages WebSocket (@c ws://) and local Unix Domain Socket (@c unix://) client
 *        sessions and distributes network telemetry events.
 *
 * WebSocket frames use @c QWebSocketServer::NonSecureMode bound to @c QHostAddress::Any.
 * Unix Domain Socket frames use compact line-delimited UTF-8 JSON (NDJSON).
 * Must be driven from a single Qt event-loop thread (@c m_clients and @c m_localClients
 * are not mutex-guarded). Client sockets are scheduled for deletion via @c deleteLater().
 */
class TelemetryServer : public QObject
{
    Q_OBJECT

public:
    /** @brief Constructs a server configured to listen on WebSocket @p port when @c start() is called. */
    explicit TelemetryServer(quint16 port = 8080, QObject *parent = nullptr);

    /**
     * @brief Constructs a server listening on WebSocket @p port and optional Unix Domain Socket @p localSocketPath.
     */
    explicit TelemetryServer(quint16 port,
                             const QString &localSocketPath,
                             QObject *parent = nullptr);
    ~TelemetryServer() override;

    /** @brief Sets or clears the Unix Domain Socket path prior to @c start(). */
    void setLocalSocketPath(const QString &path);
    /** @brief Returns the configured Unix Domain Socket path (empty if disabled). */
    [[nodiscard]] QString localSocketPath() const { return m_localSocketPath; }

    /** @brief Starts WebSocket listening (fatal on failure) and optional Unix socket listening. */
    bool start();
    /** @brief Closes listeners, removes the Unix socket file if bound, and disconnects all clients. */
    void stop();

    /** @brief Serializes @p payload as compact UTF-8 JSON and sends it to all valid clients (no-op if none). */
    void broadcast(const QJsonObject &payload);
    /** @brief Sends a pre-serialized text frame (and @c \\n-terminated line to local clients) to all clients. */
    void broadcast(const QString &message);

    /**
     * @brief Serializes @p payload and sends it to a single tracked WebSocket or Unix socket session.
     * @return True if @p clientId refers to a valid connected socket; false otherwise.
     */
    bool sendToClient(quint64 clientId, const QJsonObject &payload);
    /**
     * @brief Sends a pre-serialized text frame (or @c \\n-terminated line) to a single tracked session.
     * @return True if @p clientId refers to a valid connected socket; false otherwise.
     */
    bool sendToClient(quint64 clientId, const QString &message);

    /** @brief Returns the configured TCP listen port. */
    [[nodiscard]] quint16 port() const { return m_port; }
    /** @brief Returns true when the local Unix Domain Socket listener is active. */
    [[nodiscard]] bool isLocalListening() const;
    /** @brief Returns total connected clients across WebSocket and Unix Domain Socket transports. */
    [[nodiscard]] int clientCount() const {
        return static_cast<int>(m_clients.size() + m_localClients.size());
    }
    /** @brief Returns the current number of tracked WebSocket clients. */
    [[nodiscard]] int webSocketClientCount() const { return static_cast<int>(m_clients.size()); }
    /** @brief Returns the current number of tracked Unix Domain Socket clients. */
    [[nodiscard]] int localClientCount() const { return static_cast<int>(m_localClients.size()); }

signals:
    void clientConnected(const QString &peerAddress);
    /** @brief Emitted after a WebSocket or Unix socket session registers with @p clientId for unicast replay. */
    void clientSessionOpened(quint64 clientId, const QString &peerAddress);
    void clientDisconnected(const QString &peerAddress);
    void messageReceived(const QString &peerAddress, const QString &message);

private slots:
    void onNewConnection();
    void onTextMessageReceived(const QString &message);
    void onClientDisconnected();
    void onNewLocalConnection();
    void onLocalReadyRead();
    void onLocalClientDisconnected();

private:
    bool startLocalServer();

    quint16 m_port;
    QString m_localSocketPath;
    quint64 m_nextClientId{1};
    std::unique_ptr<QWebSocketServer> m_server;     ///< Parented to @c this; unique_ptr ensures deterministic teardown.
    std::unique_ptr<QLocalServer> m_localServer;    ///< Optional Unix Domain Socket listener for local CLI tools.
    QHash<quint64, QWebSocket *> m_clients;         ///< WebSocket clients keyed by opaque clientId.
    QHash<quint64, QLocalSocket *> m_localClients;  ///< Unix socket clients keyed by opaque clientId.
    QHash<quint64, QByteArray> m_localReadBuffers;  ///< Per-client NDJSON line assembly buffers.
};
