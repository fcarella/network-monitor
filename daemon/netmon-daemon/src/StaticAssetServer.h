/**
 * @file StaticAssetServer.h
 * @brief Lightweight HTTP/HTTPS static SPA server for serving built @c web/dist assets
 *        alongside @c TelemetryServer on the local LAN.
 */
#pragma once

#include <QByteArray>
#include <QHash>
#include <QObject>
#include <QSslConfiguration>
#include <QString>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <memory>

#include "TelemetryServer.h"

/**
 * @brief Serves static frontend assets (with SPA fallback for extensionless routes)
 *        over HTTP or HTTPS using the same @c TlsConfig as @c TelemetryServer.
 *
 * Security properties: GET/HEAD only, canonical-path confinement inside @c webRoot
 * (blocks @c .., percent-encoded traversal, and escaping symlinks), strict response
 * headers, 16 KiB request header cap, and 5s idle socket timeout.
 */
class StaticAssetServer : public QObject
{
    Q_OBJECT

public:
    explicit StaticAssetServer(QObject *parent = nullptr);
    ~StaticAssetServer() override;

    StaticAssetServer(const StaticAssetServer &) = delete;
    StaticAssetServer &operator=(const StaticAssetServer &) = delete;

    /** @brief Configures port, static root directory, and optional PEM TLS credentials. */
    void configure(quint16 port, const QString &webRoot, const TlsConfig &tlsConfig = TlsConfig{});

    /** @brief Starts listening on @c 0.0.0.0:<port>; fails if root or TLS config is invalid. */
    bool start();
    /** @brief Closes the listener and aborts all in-flight HTTP/HTTPS connections. */
    void stop();

    [[nodiscard]] bool isListening() const;
    [[nodiscard]] bool isTlsEnabled() const { return m_tlsEnabled; }
    [[nodiscard]] quint16 port() const { return m_port; }
    [[nodiscard]] QString webRoot() const { return m_canonicalRoot; }
    [[nodiscard]] QString scheme() const {
        return m_tlsEnabled ? QStringLiteral("https") : QStringLiteral("http");
    }

    /** @brief Returns the MIME Content-Type for a file path based on extension. */
    [[nodiscard]] static QByteArray mimeTypeForPath(const QString &filePath);

private:
    class HttpTcpServer;

    void handleIncomingDescriptor(qintptr socketDescriptor);
    void onSocketReadyRead(QTcpSocket *socket);
    void onSocketDisconnected(QTcpSocket *socket);
    void processHttpRequest(QTcpSocket *socket, const QByteArray &headerBlock);
    void sendResponse(QTcpSocket *socket,
                      int statusCode,
                      const QByteArray &reason,
                      const QByteArray &contentType,
                      const QByteArray &body,
                      const QByteArray &cacheControl,
                      bool headOnly);
    void sendError(QTcpSocket *socket, int statusCode, const QByteArray &reason, bool headOnly);

    quint16 m_port{8443};
    QString m_configuredRoot;
    QString m_canonicalRoot;
    TlsConfig m_tlsConfig;
    QSslConfiguration m_sslConfig;
    bool m_tlsEnabled{false};
    std::unique_ptr<HttpTcpServer> m_server;
    QHash<QTcpSocket *, QByteArray> m_buffers;
    QHash<QTcpSocket *, QTimer *> m_idleTimers;
};
