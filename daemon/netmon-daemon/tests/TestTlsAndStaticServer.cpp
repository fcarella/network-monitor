/**
 * @file TestTlsAndStaticServer.cpp
 * @brief QtTest unit suite verifying TelemetryServer wss:// TLS mode, invalid cert rejection,
 *        and StaticAssetServer HTTP/HTTPS serving, SPA fallback, headers, and traversal blocks.
 */
#include <QDir>
#include <QEventLoop>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QProcess>
#include <QSslConfiguration>
#include <QSslSocket>
#include <QStandardPaths>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>
#include <QWebSocket>
#include <QtTest>

#include "StaticAssetServer.h"
#include "TelemetryServer.h"

namespace {

quint16 allocateEphemeralPort()
{
    QTcpServer probe;
    if (!probe.listen(QHostAddress::LocalHost, 0)) {
        return 0;
    }
    const quint16 port = probe.serverPort();
    probe.close();
    return port;
}

bool generateSelfSignedCert(const QString &certPath, const QString &keyPath)
{
    const QString openssl = QStandardPaths::findExecutable(QStringLiteral("openssl"));
    if (openssl.isEmpty()) {
        return false;
    }

    QProcess proc;
    proc.start(openssl, {
        QStringLiteral("req"),
        QStringLiteral("-x509"),
        QStringLiteral("-newkey"), QStringLiteral("ec"),
        QStringLiteral("-pkeyopt"), QStringLiteral("ec_paramgen_curve:prime256v1"),
        QStringLiteral("-keyout"), keyPath,
        QStringLiteral("-out"), certPath,
        QStringLiteral("-days"), QStringLiteral("1"),
        QStringLiteral("-nodes"),
        QStringLiteral("-subj"), QStringLiteral("/CN=127.0.0.1"),
    });
    return proc.waitForFinished(10000) && proc.exitCode() == 0;
}

QByteArray httpRequest(quint16 port, const QByteArray &method, const QByteArray &target, bool useTls)
{
    QEventLoop loop;
    QTimer timeout;
    timeout.setSingleShot(true);
    QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
    timeout.start(3000);

    QByteArray data;
    const QByteArray rawReq = method + " " + target + " HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n";

    if (useTls) {
        QSslSocket sock;
        sock.setPeerVerifyMode(QSslSocket::VerifyNone);
        QObject::connect(&sock, &QSslSocket::encrypted, &sock, [&sock, &rawReq]() {
            sock.write(rawReq);
            sock.flush();
        });
        QObject::connect(&sock, &QTcpSocket::readyRead, &sock, [&sock, &data]() {
            data.append(sock.readAll());
        });
        QObject::connect(&sock, &QTcpSocket::disconnected, &loop, &QEventLoop::quit);
        sock.connectToHostEncrypted(QStringLiteral("127.0.0.1"), port);
        loop.exec();
        data.append(sock.readAll());
        return data;
    }

    QTcpSocket sock;
    QObject::connect(&sock, &QTcpSocket::connected, &sock, [&sock, &rawReq]() {
        sock.write(rawReq);
        sock.flush();
    });
    QObject::connect(&sock, &QTcpSocket::readyRead, &sock, [&sock, &data]() {
        data.append(sock.readAll());
    });
    QObject::connect(&sock, &QTcpSocket::disconnected, &loop, &QEventLoop::quit);
    sock.connectToHost(QStringLiteral("127.0.0.1"), port);
    loop.exec();
    data.append(sock.readAll());
    return data;
}

} // namespace

class TlsAndStaticServerTest : public QObject
{
    Q_OBJECT

private slots:
    void testStaticAssetServerSecurityAndRouting();
    void testInvalidTlsConfigFailsClosed();
    void testWssAndHttpsWithSelfSignedCert();
};

void TlsAndStaticServerTest::testStaticAssetServerSecurityAndRouting()
{
    QTemporaryDir tempDir;
    QVERIFY(tempDir.isValid());
    QDir(tempDir.path()).mkpath(QStringLiteral("assets"));

    QFile indexFile(tempDir.filePath(QStringLiteral("index.html")));
    QVERIFY(indexFile.open(QIODevice::WriteOnly));
    indexFile.write("<html>NETMON SPA</html>");
    indexFile.close();

    QFile jsFile(tempDir.filePath(QStringLiteral("assets/app.js")));
    QVERIFY(jsFile.open(QIODevice::WriteOnly));
    jsFile.write("console.log('ok');");
    jsFile.close();

    const quint16 port = allocateEphemeralPort();
    QVERIFY(port != 0);

    StaticAssetServer server;
    server.configure(port, tempDir.path());
    QVERIFY(server.start());
    QVERIFY(!server.isTlsEnabled());

    const QByteArray rootResp = httpRequest(port, "GET", "/", false);
    QVERIFY(rootResp.startsWith("HTTP/1.1 200 OK\r\n"));
    QVERIFY(rootResp.contains("text/html"));
    QVERIFY(rootResp.contains("X-Content-Type-Options: nosniff"));
    QVERIFY(rootResp.contains("X-Frame-Options: DENY"));
    QVERIFY(rootResp.contains("NETMON SPA"));

    // Extensionless route falls back to index.html for SPA routing.
    const QByteArray spaResp = httpRequest(port, "GET", "/display?mode=display", false);
    QVERIFY(spaResp.startsWith("HTTP/1.1 200 OK\r\n"));
    QVERIFY(spaResp.contains("NETMON SPA"));

    // Hashed asset serves proper JS MIME and immutable caching.
    const QByteArray jsResp = httpRequest(port, "GET", "/assets/app.js", false);
    QVERIFY(jsResp.startsWith("HTTP/1.1 200 OK\r\n"));
    QVERIFY(jsResp.contains("application/javascript"));
    QVERIFY(jsResp.contains("immutable"));

    // Missing asset with extension returns 404 (no SPA fallback).
    const QByteArray missingAsset = httpRequest(port, "GET", "/assets/missing.js", false);
    QVERIFY(missingAsset.startsWith("HTTP/1.1 404 Not Found\r\n"));

    // Directory traversal (raw and percent-encoded) is blocked.
    const QByteArray traversal = httpRequest(port, "GET", "/../../etc/passwd", false);
    QVERIFY(traversal.startsWith("HTTP/1.1 403 Forbidden\r\n"));

    const QByteArray encodedTraversal = httpRequest(port, "GET", "/%2e%2e/etc/passwd", false);
    QVERIFY(encodedTraversal.startsWith("HTTP/1.1 403 Forbidden\r\n"));

    // Non-GET/HEAD methods are rejected.
    const QByteArray postResp = httpRequest(port, "POST", "/", false);
    QVERIFY(postResp.startsWith("HTTP/1.1 405 Method Not Allowed\r\n"));

    server.stop();
}

void TlsAndStaticServerTest::testInvalidTlsConfigFailsClosed()
{
    const quint16 port = allocateEphemeralPort();
    QVERIFY(port != 0);

    TelemetryServer server(port);
    server.setTlsConfig({QStringLiteral("/nonexistent/cert.pem"), QStringLiteral("/nonexistent/key.pem")});
    QVERIFY(!server.start());
    QVERIFY(!server.isTlsEnabled());

    // Partial TLS config (cert without key) also fails closed.
    server.setTlsConfig({QStringLiteral("/nonexistent/cert.pem"), QString()});
    QVERIFY(!server.start());
}

void TlsAndStaticServerTest::testWssAndHttpsWithSelfSignedCert()
{
    QTemporaryDir tempDir;
    QVERIFY(tempDir.isValid());

    const QString certPath = tempDir.filePath(QStringLiteral("server.crt"));
    const QString keyPath = tempDir.filePath(QStringLiteral("server.key"));
    if (!generateSelfSignedCert(certPath, keyPath)) {
        QSKIP("openssl not available to generate ephemeral test certificate");
    }

    QFile indexFile(tempDir.filePath(QStringLiteral("index.html")));
    QVERIFY(indexFile.open(QIODevice::WriteOnly));
    indexFile.write("<html>TLS OK</html>");
    indexFile.close();

    const TlsConfig tls{certPath, keyPath};
    const quint16 wsPort = allocateEphemeralPort();
    const quint16 httpsPort = allocateEphemeralPort();
    QVERIFY(wsPort != 0 && httpsPort != 0);

    TelemetryServer wsServer(wsPort);
    wsServer.setTlsConfig(tls);
    QVERIFY(wsServer.start());
    QVERIFY(wsServer.isTlsEnabled());
    QCOMPARE(wsServer.wsScheme(), QStringLiteral("wss"));

    StaticAssetServer httpsServer;
    httpsServer.configure(httpsPort, tempDir.path(), tls);
    QVERIFY(httpsServer.start());
    QVERIFY(httpsServer.isTlsEnabled());
    QCOMPARE(httpsServer.scheme(), QStringLiteral("https"));

    QWebSocket client;
    QObject::connect(&client, &QWebSocket::sslErrors, &client,
                     [&client](const QList<QSslError> &) { client.ignoreSslErrors(); });
    QString received;
    QObject::connect(&client, &QWebSocket::textMessageReceived,
                     [&received](const QString &msg) { received = msg; });

    client.open(QUrl(QStringLiteral("wss://127.0.0.1:%1").arg(wsPort)));
    QTRY_COMPARE(wsServer.webSocketClientCount(), 1);

    QJsonObject ping;
    ping[QStringLiteral("type")] = QStringLiteral("heartbeat");
    wsServer.broadcast(ping);
    QTRY_VERIFY(!received.isEmpty());
    QCOMPARE(QJsonDocument::fromJson(received.toUtf8()).object().value(QStringLiteral("type")).toString(),
             QStringLiteral("heartbeat"));

    const QByteArray httpsResp = httpRequest(httpsPort, "GET", "/", true);
    QVERIFY(httpsResp.startsWith("HTTP/1.1 200 OK\r\n"));
    QVERIFY(httpsResp.contains("TLS OK"));

    wsServer.stop();
    httpsServer.stop();
}

QTEST_MAIN(TlsAndStaticServerTest)
#include "TestTlsAndStaticServer.moc"
