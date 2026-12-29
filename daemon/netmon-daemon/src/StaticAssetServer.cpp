/**
 * @file StaticAssetServer.cpp
 * @brief Implementation of StaticAssetServer. See StaticAssetServer.h for security contracts.
 */
#include "StaticAssetServer.h"

#include <QDebug>
#include <QFile>
#include <QFileInfo>
#include <QHostAddress>
#include <QSslSocket>
#include <QUrl>
#include <utility>

namespace {

constexpr qsizetype kMaxHeaderBytes = 16 * 1024;
constexpr int kIdleTimeoutMs = 5000;

} // namespace

class StaticAssetServer::HttpTcpServer : public QTcpServer
{
public:
    explicit HttpTcpServer(StaticAssetServer *owner)
        : QTcpServer(owner),
          m_owner(owner)
    {
    }

protected:
    void incomingConnection(qintptr socketDescriptor) override
    {
        if (m_owner) {
            m_owner->handleIncomingDescriptor(socketDescriptor);
        }
    }

private:
    StaticAssetServer *m_owner{nullptr};
};

StaticAssetServer::StaticAssetServer(QObject *parent)
    : QObject(parent),
      m_server(std::make_unique<HttpTcpServer>(this))
{
}

StaticAssetServer::~StaticAssetServer()
{
    stop();
}

void StaticAssetServer::configure(quint16 port, const QString &webRoot, const TlsConfig &tlsConfig)
{
    m_port = port;
    m_configuredRoot = webRoot.trimmed();
    m_tlsConfig.certPath = tlsConfig.certPath.trimmed();
    m_tlsConfig.keyPath = tlsConfig.keyPath.trimmed();
}

bool StaticAssetServer::isListening() const
{
    return m_server && m_server->isListening();
}

bool StaticAssetServer::start()
{
    m_tlsEnabled = false;
    m_canonicalRoot.clear();

    if (m_configuredRoot.isEmpty()) {
        qCritical() << "StaticAssetServer requires a non-empty --web-root directory.";
        return false;
    }

    const QFileInfo rootInfo(m_configuredRoot);
    if (!rootInfo.exists() || !rootInfo.isDir()) {
        qCritical() << "StaticAssetServer --web-root does not exist or is not a directory:"
                    << m_configuredRoot;
        return false;
    }

    m_canonicalRoot = rootInfo.canonicalFilePath();
    if (m_canonicalRoot.isEmpty()) {
        qCritical() << "StaticAssetServer failed to canonicalize --web-root:" << m_configuredRoot;
        return false;
    }

    if (m_tlsConfig.isConfigured()) {
        QString sslErr;
        if (!m_tlsConfig.loadSslConfiguration(m_sslConfig, sslErr)) {
            qCritical() << "StaticAssetServer TLS configuration error:" << sslErr;
            return false;
        }
        m_tlsEnabled = true;
    }

    if (!m_server->listen(QHostAddress::Any, m_port)) {
        qCritical() << "StaticAssetServer failed to bind on port" << m_port
                    << ":" << m_server->errorString();
        m_tlsEnabled = false;
        return false;
    }

    qInfo().noquote() << QString("StaticAssetServer serving %1 on %2://0.0.0.0:%3")
                             .arg(m_canonicalRoot, scheme())
                             .arg(m_port);
    return true;
}

void StaticAssetServer::stop()
{
    m_tlsEnabled = false;
    if (m_server && m_server->isListening()) {
        m_server->close();
    }

    const auto timers = std::exchange(m_idleTimers, {});
    for (QTimer *timer : timers) {
        if (timer) {
            timer->stop();
            timer->deleteLater();
        }
    }

    const auto buffers = std::exchange(m_buffers, {});
    for (auto it = buffers.constBegin(); it != buffers.constEnd(); ++it) {
        QTcpSocket *socket = it.key();
        if (socket) {
            socket->disconnect();
            socket->abort();
            socket->deleteLater();
        }
    }
}

void StaticAssetServer::handleIncomingDescriptor(qintptr socketDescriptor)
{
    QTcpSocket *socket = nullptr;
    if (m_tlsEnabled) {
        auto *sslSocket = new QSslSocket(this);
        if (!sslSocket->setSocketDescriptor(socketDescriptor)) {
            sslSocket->deleteLater();
            return;
        }
        sslSocket->setSslConfiguration(m_sslConfig);
        connect(sslSocket, &QSslSocket::sslErrors, sslSocket, [sslSocket](const QList<QSslError> &errors) {
            for (const QSslError &err : errors) {
                qWarning() << "StaticAssetServer TLS error:" << err.errorString();
            }
            sslSocket->abort();
        });
        sslSocket->startServerEncryption();
        socket = sslSocket;
    } else {
        socket = new QTcpSocket(this);
        if (!socket->setSocketDescriptor(socketDescriptor)) {
            socket->deleteLater();
            return;
        }
    }

    auto *idleTimer = new QTimer(socket);
    idleTimer->setSingleShot(true);
    connect(idleTimer, &QTimer::timeout, socket, [socket]() {
        socket->abort();
    });
    idleTimer->start(kIdleTimeoutMs);

    m_buffers.insert(socket, QByteArray{});
    m_idleTimers.insert(socket, idleTimer);

    connect(socket, &QTcpSocket::readyRead, this, [this, socket]() {
        onSocketReadyRead(socket);
    });
    connect(socket, &QTcpSocket::disconnected, this, [this, socket]() {
        onSocketDisconnected(socket);
    });
}

void StaticAssetServer::onSocketReadyRead(QTcpSocket *socket)
{
    auto bufIt = m_buffers.find(socket);
    if (bufIt == m_buffers.end()) {
        return;
    }

    bufIt->append(socket->readAll());
    if (bufIt->size() > kMaxHeaderBytes) {
        sendError(socket, 431, QByteArrayLiteral("Request Header Fields Too Large"), false);
        return;
    }

    const qsizetype headerEnd = bufIt->indexOf("\r\n\r\n");
    if (headerEnd == -1) {
        return;
    }

    if (QTimer *timer = m_idleTimers.value(socket, nullptr)) {
        timer->stop();
    }

    const QByteArray headerBlock = bufIt->left(headerEnd);
    bufIt->clear();
    processHttpRequest(socket, headerBlock);
}

void StaticAssetServer::onSocketDisconnected(QTcpSocket *socket)
{
    if (QTimer *timer = m_idleTimers.take(socket)) {
        timer->stop();
        timer->deleteLater();
    }
    m_buffers.remove(socket);
    socket->deleteLater();
}

void StaticAssetServer::processHttpRequest(QTcpSocket *socket, const QByteArray &headerBlock)
{
    const qsizetype lineEnd = headerBlock.indexOf("\r\n");
    const QByteArray requestLine = (lineEnd >= 0) ? headerBlock.left(lineEnd) : headerBlock;
    const QList<QByteArray> parts = requestLine.split(' ');
    if (parts.size() < 3) {
        sendError(socket, 400, QByteArrayLiteral("Bad Request"), false);
        return;
    }

    const QByteArray method = parts.at(0).trimmed();
    const bool headOnly = (method == "HEAD");
    if (method != "GET" && !headOnly) {
        sendError(socket, 405, QByteArrayLiteral("Method Not Allowed"), false);
        return;
    }

    QByteArray rawTarget = parts.at(1);
    const qsizetype qIdx = rawTarget.indexOf('?');
    if (qIdx >= 0) {
        rawTarget = rawTarget.left(qIdx);
    }
    const qsizetype hIdx = rawTarget.indexOf('#');
    if (hIdx >= 0) {
        rawTarget = rawTarget.left(hIdx);
    }

    // Percent-decode before traversal checks so %2e%2e and %00 cannot bypass validation.
    const QString decodedPath = QUrl::fromPercentEncoding(rawTarget);
    if (decodedPath.isEmpty() ||
        !decodedPath.startsWith(QLatin1Char('/')) ||
        decodedPath.contains(QLatin1Char('\0')) ||
        decodedPath.contains(QLatin1Char('\\')) ||
        decodedPath.contains(QStringLiteral(".."))) {
        sendError(socket, 403, QByteArrayLiteral("Forbidden"), headOnly);
        return;
    }

    QString relPath = decodedPath.mid(1);
    if (relPath.isEmpty() || relPath.endsWith(QLatin1Char('/'))) {
        relPath += QStringLiteral("index.html");
    }

    QFileInfo targetInfo(m_canonicalRoot + QLatin1Char('/') + relPath);
    bool isSpaFallback = false;
    if (!targetInfo.exists() || !targetInfo.isFile()) {
        if (QFileInfo(relPath).suffix().isEmpty()) {
            targetInfo = QFileInfo(m_canonicalRoot + QStringLiteral("/index.html"));
            isSpaFallback = true;
        }
    }

    const QString canonicalFile = targetInfo.canonicalFilePath();
    const QString rootPrefix = m_canonicalRoot.endsWith(QLatin1Char('/'))
        ? m_canonicalRoot
        : (m_canonicalRoot + QLatin1Char('/'));

    if (canonicalFile.isEmpty() || !canonicalFile.startsWith(rootPrefix) || !targetInfo.isFile()) {
        sendError(socket, 404, QByteArrayLiteral("Not Found"), headOnly);
        return;
    }

    QFile file(canonicalFile);
    if (!file.open(QIODevice::ReadOnly)) {
        sendError(socket, 404, QByteArrayLiteral("Not Found"), headOnly);
        return;
    }

    const QByteArray body = headOnly ? QByteArray{} : file.readAll();
    const QByteArray contentType = mimeTypeForPath(canonicalFile);
    const bool isImmutableAsset = !isSpaFallback && relPath.startsWith(QStringLiteral("assets/"));
    const QByteArray cacheControl = isImmutableAsset
        ? QByteArrayLiteral("public, max-age=31536000, immutable")
        : QByteArrayLiteral("no-cache");

    sendResponse(socket, 200, QByteArrayLiteral("OK"), contentType, body, cacheControl, headOnly);
}

void StaticAssetServer::sendResponse(QTcpSocket *socket,
                                     int statusCode,
                                     const QByteArray &reason,
                                     const QByteArray &contentType,
                                     const QByteArray &body,
                                     const QByteArray &cacheControl,
                                     bool headOnly)
{
    QByteArray response;
    response.reserve(256 + body.size());
    response += "HTTP/1.1 " + QByteArray::number(statusCode) + " " + reason + "\r\n";
    response += "Content-Type: " + contentType + "\r\n";
    response += "Content-Length: " + QByteArray::number(body.size()) + "\r\n";
    response += "Cache-Control: " + cacheControl + "\r\n";
    response += "X-Content-Type-Options: nosniff\r\n";
    response += "X-Frame-Options: DENY\r\n";
    response += "Referrer-Policy: no-referrer\r\n";
    response += "Connection: close\r\n\r\n";
    if (!headOnly) {
        response += body;
    }

    socket->write(response);
    socket->disconnectFromHost();
}

void StaticAssetServer::sendError(QTcpSocket *socket, int statusCode, const QByteArray &reason, bool headOnly)
{
    const QByteArray body = QByteArray::number(statusCode) + " " + reason + "\n";
    sendResponse(socket,
                 statusCode,
                 reason,
                 QByteArrayLiteral("text/plain; charset=utf-8"),
                 body,
                 QByteArrayLiteral("no-store"),
                 headOnly);
}

QByteArray StaticAssetServer::mimeTypeForPath(const QString &filePath)
{
    const QString ext = QFileInfo(filePath).suffix().toLower();
    if (ext == QLatin1String("html") || ext == QLatin1String("htm")) return QByteArrayLiteral("text/html; charset=utf-8");
    if (ext == QLatin1String("js") || ext == QLatin1String("mjs"))   return QByteArrayLiteral("application/javascript; charset=utf-8");
    if (ext == QLatin1String("css"))                                 return QByteArrayLiteral("text/css; charset=utf-8");
    if (ext == QLatin1String("json"))                                return QByteArrayLiteral("application/json; charset=utf-8");
    if (ext == QLatin1String("svg"))                                 return QByteArrayLiteral("image/svg+xml");
    if (ext == QLatin1String("png"))                                 return QByteArrayLiteral("image/png");
    if (ext == QLatin1String("jpg") || ext == QLatin1String("jpeg")) return QByteArrayLiteral("image/jpeg");
    if (ext == QLatin1String("gif"))                                 return QByteArrayLiteral("image/gif");
    if (ext == QLatin1String("webp"))                                return QByteArrayLiteral("image/webp");
    if (ext == QLatin1String("ico"))                                 return QByteArrayLiteral("image/x-icon");
    if (ext == QLatin1String("woff2"))                               return QByteArrayLiteral("font/woff2");
    if (ext == QLatin1String("woff"))                                return QByteArrayLiteral("font/woff");
    if (ext == QLatin1String("map"))                                 return QByteArrayLiteral("application/json");
    if (ext == QLatin1String("txt"))                                 return QByteArrayLiteral("text/plain; charset=utf-8");
    return QByteArrayLiteral("application/octet-stream");
}
