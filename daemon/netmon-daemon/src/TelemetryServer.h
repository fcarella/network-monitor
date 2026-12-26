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
