/**
 * @file TelemetryServer.h
 * @brief Non-blocking WebSocket (ws:// or wss://) and Unix Domain Socket server
 *        broadcasting and unicasting JSON telemetry frames with per-client filters.
 */
#pragma once

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QList>
#include <QLocalServer>
#include <QLocalSocket>
#include <QObject>
#include <QSslConfiguration>
#include <QSslError>
#include <QString>
#include <QWebSocket>
#include <QWebSocketServer>
#include <memory>

/**
 * @brief Optional PEM certificate and private key configuration shared by
 *        @c TelemetryServer (@c wss://) and @c StaticAssetServer (@c https://).
 */
struct TlsConfig {
    QString certPath; ///< Path to PEM certificate or fullchain file.
    QString keyPath;  ///< Path to PEM private key file (RSA or EC).

    [[nodiscard]] bool isConfigured() const {
        return !certPath.isEmpty() || !keyPath.isEmpty();
    }

    [[nodiscard]] bool isComplete() const {
        return !certPath.isEmpty() && !keyPath.isEmpty();
    }

    /**
     * @brief Loads and validates PEM certificate chain and private key into @p outConfig.
     * @return True on success; false with a descriptive @p outError otherwise.
     */
    [[nodiscard]] bool loadSslConfiguration(QSslConfiguration &outConfig, QString &outError) const;
};

/**
 * @brief Per-client server-side subscription filter configured via inbound @c set_filter commands.
 */
struct ClientFilter {
    QString process;            ///< Case-insensitive substring matched against process or rawProcess.
    bool excludeLocal{false};   ///< Reserved for future gateway LAN filtering (daemon is public-only).
    double minBytesPerSec{0.0}; ///< Minimum throughput threshold applied to @c traffic_update samples.

    /** @brief Returns true when any filter constraint is active. */
    [[nodiscard]] bool isActive() const {
        return !process.isEmpty() || minBytesPerSec > 0.0 || excludeLocal;
    }

    /** @brief Serializes this filter into a JSON object for @c command_ack / @c get_status replies. */
    [[nodiscard]] QJsonObject toJson() const {
        QJsonObject obj;
        obj[QStringLiteral("process")] = process;
        obj[QStringLiteral("excludeLocal")] = excludeLocal;
        obj[QStringLiteral("minBytesPerSec")] = minBytesPerSec;
        return obj;
    }
};

/**
 * @brief Manages WebSocket (@c ws:// or @c wss://) and local Unix Domain Socket (@c unix://)
 *        client sessions, per-client subscription filters, and telemetry distribution.
 *
 * Must be driven from a single Qt event-loop thread (@c m_clients, @c m_localClients,
 * and @c m_clientFilters are not mutex-guarded). Client sockets are scheduled for deletion
 * via @c deleteLater().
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

    /** @brief Configures optional PEM TLS credentials prior to @c start() to enable @c wss://. */
    void setTlsConfig(const TlsConfig &config);
    /** @brief Returns true when WebSocket listening is configured and active with TLS (@c wss://). */
    [[nodiscard]] bool isTlsEnabled() const { return m_tlsEnabled; }
    /** @brief Returns @c "wss" when TLS is active, otherwise @c "ws". */
    [[nodiscard]] QString wsScheme() const {
        return m_tlsEnabled ? QStringLiteral("wss") : QStringLiteral("ws");
    }

    /** @brief Starts WebSocket listening (fatal on failure, incl. invalid TLS) and optional Unix socket listening. */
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

    /** @brief Assigns a server-side filter to an active @p clientId (clears if inactive). */
    void setClientFilter(quint64 clientId, const ClientFilter &filter);
    /** @brief Removes any server-side filter associated with @p clientId. */
    void clearClientFilter(quint64 clientId);
    /** @brief Returns the active filter for @p clientId (default-constructed if unrestricted). */
    [[nodiscard]] ClientFilter clientFilter(quint64 clientId) const;
    /** @brief Returns true if @p connectionPacket passes @p filter process constraints. */
    [[nodiscard]] static bool matchesConnectionFilter(const QJsonObject &connectionPacket,
                                                      const ClientFilter &filter);

    /** @brief Returns all currently tracked WebSocket and Unix Domain Socket client IDs. */
    [[nodiscard]] QList<quint64> clientIds() const;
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
    /** @brief Emitted with @p clientId when an inbound text frame or NDJSON line arrives. */
    void clientMessageReceived(quint64 clientId, const QString &peerAddress, const QString &message);

private slots:
    void onNewConnection();
    void onTextMessageReceived(const QString &message);
    void onClientDisconnected();
    void onServerSslErrors(const QList<QSslError> &errors);
    void onNewLocalConnection();
    void onLocalReadyRead();
    void onLocalClientDisconnected();

private:
    bool startLocalServer();

    quint16 m_port;
    QString m_localSocketPath;
    TlsConfig m_tlsConfig;
    bool m_tlsEnabled{false};
    quint64 m_nextClientId{1};
    std::unique_ptr<QWebSocketServer> m_server;     ///< Created on @c start() with NonSecureMode or SecureMode.
    std::unique_ptr<QLocalServer> m_localServer;    ///< Optional Unix Domain Socket listener for local CLI tools.
    QHash<quint64, QWebSocket *> m_clients;         ///< WebSocket clients keyed by opaque clientId.
    QHash<quint64, QLocalSocket *> m_localClients;  ///< Unix socket clients keyed by opaque clientId.
    QHash<quint64, QByteArray> m_localReadBuffers;  ///< Per-client NDJSON line assembly buffers.
    QHash<quint64, ClientFilter> m_clientFilters;   ///< Per-client server-side filter descriptors.
};
