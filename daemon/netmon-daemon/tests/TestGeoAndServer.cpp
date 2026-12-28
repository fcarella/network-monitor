/**
 * @file TestGeoAndServer.cpp
 * @brief QtTest unit suite covering GeoResolver graceful degradation / system DB lookup,
 *        TelemetryServer unicast/broadcast WebSocket + Unix Domain Socket behavior,
 *        per-client subscription filters, clientMessageReceived, and interval clamping.
 */
#include <QAbstractSocket>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QList>
#include <QLocalSocket>
#include <QObject>
#include <QSignalSpy>
#include <QStringList>
#include <QTcpServer>
#include <QTemporaryDir>
#include <QUrl>
#include <QWebSocket>
#include <QtTest>

#include "ConnectionMonitor.h"
#include "GeoResolver.h"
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

} // namespace

class GeoAndServerTest : public QObject
{
    Q_OBJECT

private slots:
    void testGeoResolverMissingDatabases();
    void testGeoResolverSystemDatabasesIfPresent();
    void testTelemetryServerUnicastAndBroadcast();
    void testTelemetryServerUnixSocketUnicastAndBroadcast();
    void testClientFiltersMessagesAndIntervalClamping();
};

void GeoAndServerTest::testGeoResolverMissingDatabases()
{
    GeoResolver resolver("/nonexistent/GeoLite2-City.mmdb", "/nonexistent/GeoLite2-ASN.mmdb");
    QVERIFY(!resolver.isLoaded());
    QVERIFY(!resolver.isAsnLoaded());

    const GeoLocation missingIp = resolver.lookup(QStringLiteral("8.8.8.8"));
    QVERIFY(!missingIp.isValid);
    QCOMPARE(missingIp.asn, quint32{0});
    QVERIFY(missingIp.city.isEmpty());

    const GeoLocation emptyIp = resolver.lookup(QString());
    QVERIFY(!emptyIp.isValid);
}

void GeoAndServerTest::testGeoResolverSystemDatabasesIfPresent()
{
    const QString cityPath = QStringLiteral("/usr/share/GeoIP/GeoLite2-City.mmdb");
    const QString asnPath = QStringLiteral("/usr/share/GeoIP/GeoLite2-ASN.mmdb");

    if (!QFileInfo::exists(cityPath) || !QFileInfo::exists(asnPath)) {
        QSKIP("System GeoLite2 .mmdb files not installed under /usr/share/GeoIP");
    }

    GeoResolver resolver;
    QVERIFY(resolver.isLoaded());
    QVERIFY(resolver.isAsnLoaded());

    const GeoLocation dnsLoc = resolver.lookup(QStringLiteral("8.8.8.8"));
    QVERIFY(dnsLoc.isValid);
    QVERIFY(dnsLoc.latitude != 0.0 || dnsLoc.longitude != 0.0);
    QVERIFY(!dnsLoc.country.isEmpty());
    QVERIFY(dnsLoc.asn > 0);
    QVERIFY(!dnsLoc.org.isEmpty());
}

void GeoAndServerTest::testTelemetryServerUnicastAndBroadcast()
{
    const quint16 testPort = allocateEphemeralPort();
    QVERIFY(testPort != 0);

    TelemetryServer server(testPort);
    QVERIFY(server.start());
    QVERIFY(!server.isLocalListening());
    QCOMPARE(server.clientCount(), 0);

    QList<quint64> openedIds;
    QObject::connect(&server, &TelemetryServer::clientSessionOpened,
                     [&openedIds](quint64 id, const QString &) { openedIds.append(id); });

    QWebSocket client1;
    QWebSocket client2;
    QStringList msgs1;
    QStringList msgs2;

    QObject::connect(&client1, &QWebSocket::textMessageReceived,
                     [&msgs1](const QString &msg) { msgs1.append(msg); });
    QObject::connect(&client2, &QWebSocket::textMessageReceived,
                     [&msgs2](const QString &msg) { msgs2.append(msg); });

    const QUrl url(QStringLiteral("ws://127.0.0.1:%1").arg(testPort));
    client1.open(url);
    QTRY_COMPARE(openedIds.size(), 1);
    QCOMPARE(server.clientCount(), 1);

    client2.open(url);
    QTRY_COMPARE(openedIds.size(), 2);
    QCOMPARE(server.clientCount(), 2);

    // Unicast should only reach client1.
    QJsonObject unicastPayload;
    unicastPayload[QStringLiteral("type")] = QStringLiteral("host_info");
    unicastPayload[QStringLiteral("tag")] = QStringLiteral("only-client-1");
    QVERIFY(server.sendToClient(openedIds[0], unicastPayload));
    QVERIFY(!server.sendToClient(999999ULL, unicastPayload));

    QTRY_COMPARE(msgs1.size(), 1);
    QTest::qWait(50);
    QCOMPARE(msgs2.size(), 0);

    const QJsonObject parsed1 = QJsonDocument::fromJson(msgs1[0].toUtf8()).object();
    QCOMPARE(parsed1.value(QStringLiteral("tag")).toString(), QStringLiteral("only-client-1"));

    // Broadcast should reach both clients.
    QJsonObject broadcastPayload;
    broadcastPayload[QStringLiteral("type")] = QStringLiteral("heartbeat");
    server.broadcast(broadcastPayload);

    QTRY_COMPARE(msgs1.size(), 2);
    QTRY_COMPARE(msgs2.size(), 1);

    server.stop();
    QCOMPARE(server.clientCount(), 0);
    QTRY_COMPARE(client1.state(), QAbstractSocket::UnconnectedState);
    QTRY_COMPARE(client2.state(), QAbstractSocket::UnconnectedState);
}

void GeoAndServerTest::testTelemetryServerUnixSocketUnicastAndBroadcast()
{
    const quint16 testPort = allocateEphemeralPort();
    QVERIFY(testPort != 0);

    QTemporaryDir tempDir;
    QVERIFY(tempDir.isValid());
    const QString sockPath = tempDir.filePath(QStringLiteral("netmon.sock"));

    TelemetryServer server(testPort, sockPath);
    QVERIFY(server.start());
    QVERIFY(server.isLocalListening());
    QCOMPARE(server.clientCount(), 0);

    QList<quint64> openedIds;
    QObject::connect(&server, &TelemetryServer::clientSessionOpened,
                     [&openedIds](quint64 id, const QString &) { openedIds.append(id); });

    QSignalSpy msgSpy(&server, &TelemetryServer::messageReceived);

    QLocalSocket localClient;
    QByteArray localBuffer;
    QStringList localLines;
    QObject::connect(&localClient, &QLocalSocket::readyRead, [&localClient, &localBuffer, &localLines]() {
        localBuffer.append(localClient.readAll());
        qsizetype idx = -1;
        while ((idx = localBuffer.indexOf('\n')) != -1) {
            const QByteArray line = localBuffer.left(idx).trimmed();
            localBuffer.remove(0, idx + 1);
            if (!line.isEmpty()) {
                localLines.append(QString::fromUtf8(line));
            }
        }
    });

    QWebSocket wsClient;
    QStringList wsMessages;
    QObject::connect(&wsClient, &QWebSocket::textMessageReceived,
                     [&wsMessages](const QString &msg) { wsMessages.append(msg); });

    localClient.connectToServer(sockPath);
    QTRY_COMPARE(openedIds.size(), 1);
    QCOMPARE(server.localClientCount(), 1);
    QCOMPARE(server.clientCount(), 1);

    wsClient.open(QUrl(QStringLiteral("ws://127.0.0.1:%1").arg(testPort)));
    QTRY_COMPARE(openedIds.size(), 2);
    QCOMPARE(server.webSocketClientCount(), 1);
    QCOMPARE(server.clientCount(), 2);

    // Unicast to the Unix socket client only.
    QJsonObject unicastPayload;
    unicastPayload[QStringLiteral("type")] = QStringLiteral("host_info");
    unicastPayload[QStringLiteral("tag")] = QStringLiteral("only-local");
    QVERIFY(server.sendToClient(openedIds[0], unicastPayload));

    QTRY_COMPARE(localLines.size(), 1);
    QTest::qWait(50);
    QCOMPARE(wsMessages.size(), 0);

    const QJsonObject parsedLocal = QJsonDocument::fromJson(localLines[0].toUtf8()).object();
    QCOMPARE(parsedLocal.value(QStringLiteral("tag")).toString(), QStringLiteral("only-local"));

    // Broadcast reaches both Unix socket and WebSocket clients.
    QJsonObject broadcastPayload;
    broadcastPayload[QStringLiteral("type")] = QStringLiteral("heartbeat");
    server.broadcast(broadcastPayload);

    QTRY_COMPARE(localLines.size(), 2);
    QTRY_COMPARE(wsMessages.size(), 1);

    // Inbound NDJSON line from local client triggers messageReceived.
    localClient.write(QByteArrayLiteral("{\"cmd\":\"ping\"}\n"));
    localClient.flush();
    QTRY_COMPARE(msgSpy.count(), 1);
    QCOMPARE(msgSpy.at(0).at(1).toString(), QStringLiteral("{\"cmd\":\"ping\"}"));

    server.stop();
    QCOMPARE(server.clientCount(), 0);
    QVERIFY(!server.isLocalListening());
    QVERIFY(!QFileInfo::exists(sockPath));
}

void GeoAndServerTest::testClientFiltersMessagesAndIntervalClamping()
{
    const quint16 testPort = allocateEphemeralPort();
    QVERIFY(testPort != 0);

    QTemporaryDir tempDir;
    QVERIFY(tempDir.isValid());
    const QString sockPath = tempDir.filePath(QStringLiteral("ctrl.sock"));

    TelemetryServer server(testPort, sockPath);
    QVERIFY(server.start());
    QVERIFY(server.isLocalListening());

    QList<quint64> openedIds;
    QObject::connect(&server, &TelemetryServer::clientSessionOpened,
                     [&openedIds](quint64 id, const QString &) { openedIds.append(id); });
    QSignalSpy clientMsgSpy(&server, &TelemetryServer::clientMessageReceived);

    QLocalSocket localClient;
    localClient.connectToServer(sockPath);
    QTRY_COMPARE(openedIds.size(), 1);
    const quint64 localId = openedIds[0];

    QWebSocket wsClient;
    wsClient.open(QUrl(QStringLiteral("ws://127.0.0.1:%1").arg(testPort)));
    QTRY_COMPARE(openedIds.size(), 2);
    const quint64 wsId = openedIds[1];

    QCOMPARE(server.clientIds().size(), 2);

    // Per-client filter storage and matching against process & rawProcess.
    ClientFilter filter;
    filter.process = QStringLiteral("strem");
    filter.minBytesPerSec = 50000.0;
    QVERIFY(filter.isActive());
    server.setClientFilter(localId, filter);
    QCOMPARE(server.clientFilter(localId).process, QStringLiteral("strem"));
    QCOMPARE(server.clientFilter(localId).minBytesPerSec, 50000.0);

    QJsonObject matchProc;
    matchProc[QStringLiteral("process")] = QStringLiteral("Stremio");
    QJsonObject matchRaw;
    matchRaw[QStringLiteral("process")] = QStringLiteral("server");
    matchRaw[QStringLiteral("rawProcess")] = QStringLiteral("stremio-bin");
    QJsonObject noMatch;
    noMatch[QStringLiteral("process")] = QStringLiteral("firefox");
    QVERIFY(TelemetryServer::matchesConnectionFilter(matchProc, filter));
    QVERIFY(TelemetryServer::matchesConnectionFilter(matchRaw, filter));
    QVERIFY(!TelemetryServer::matchesConnectionFilter(noMatch, filter));

    // clientMessageReceived carries clientId for unicast replies.
    localClient.write(QByteArrayLiteral("{\"cmd\":\"get_status\",\"requestId\":7}\n"));
    localClient.flush();
    QTRY_COMPARE(clientMsgSpy.count(), 1);
    QCOMPARE(clientMsgSpy.at(0).at(0).toULongLong(), localId);
    QCOMPARE(clientMsgSpy.at(0).at(2).toString(), QStringLiteral("{\"cmd\":\"get_status\",\"requestId\":7}"));

    // Clear filter and verify disconnect cleanup.
    server.clearClientFilter(localId);
    QVERIFY(!server.clientFilter(localId).isActive());

    server.setClientFilter(wsId, filter);
    QVERIFY(server.clientFilter(wsId).isActive());
    wsClient.close();
    QTRY_COMPARE(server.webSocketClientCount(), 0);
    QVERIFY(!server.clientFilter(wsId).isActive());

    // Verify dynamic interval clamping on ConnectionMonitor.
    ConnectionMonitor monitor(1000);
    QCOMPARE(monitor.scanIntervalMs(), 1000);
    QCOMPARE(monitor.setScanIntervalMs(50), 100);
    QCOMPARE(monitor.setScanIntervalMs(99999), 60000);
    QCOMPARE(monitor.setScanIntervalMs(500), 500);

    server.stop();
}

QTEST_MAIN(GeoAndServerTest)
#include "TestGeoAndServer.moc"
