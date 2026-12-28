/**
 * @file TestCliModel.cpp
 * @brief QtTest unit suite covering CliTelemetryModel port classification, NDJSON
 *        frame ingestion, tail formatting, Top Talkers ranking, and AI snapshot output.
 */
#include <QDateTime>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QtTest>

#include "CliTelemetryModel.h"

class CliModelTest : public QObject
{
    Q_OBJECT

private slots:
    void testPortClassificationAndFormatting();
    void testIngestionRankingAndSnapshot();
};

void CliModelTest::testPortClassificationAndFormatting()
{
    QVERIFY(!CliTelemetryModel::classifyPort(443).has_value());

    const auto p2p = CliTelemetryModel::classifyPort(6881);
    QVERIFY(p2p.has_value());
    QCOMPARE(p2p->tag, QStringLiteral("P2P"));
    QCOMPARE(p2p->severity, QStringLiteral("amber"));

    const auto altHttp = CliTelemetryModel::classifyPort(8080);
    QVERIFY(altHttp.has_value());
    QCOMPARE(altHttp->tag, QStringLiteral("ALT-HTTP"));
    QCOMPARE(altHttp->severity, QStringLiteral("rose"));

    QJsonObject openMsg;
    openMsg[QStringLiteral("type")] = QStringLiteral("connection_open");
    openMsg[QStringLiteral("timestamp")] = QStringLiteral("2026-12-28T16:42:01.000Z");
    openMsg[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");
    openMsg[QStringLiteral("localPort")] = 51842;
    openMsg[QStringLiteral("destIp")] = QStringLiteral("104.21.48.12");
    openMsg[QStringLiteral("destPort")] = 6881;
    openMsg[QStringLiteral("process")] = QStringLiteral("stremio");
    openMsg[QStringLiteral("pid")] = 18432;
    openMsg[QStringLiteral("city")] = QStringLiteral("Frankfurt");
    openMsg[QStringLiteral("country")] = QStringLiteral("DE");
    openMsg[QStringLiteral("asn")] = 13335;
    openMsg[QStringLiteral("org")] = QStringLiteral("Cloudflare");

    const QString line = CliTelemetryModel::formatTailLine(openMsg);
    QVERIFY(line.contains(QStringLiteral("[stremio:18432] 192.168.1.24:51842 -> 104.21.48.12:6881")));
    QVERIFY(line.contains(QStringLiteral("(Frankfurt, DE - AS13335 Cloudflare) [P2P]")));
}

void CliModelTest::testIngestionRankingAndSnapshot()
{
    CliTelemetryModel model;

    QJsonObject host;
    host[QStringLiteral("type")] = QStringLiteral("host_info");
    host[QStringLiteral("publicIp")] = QStringLiteral("198.51.100.10");
    host[QStringLiteral("city")] = QStringLiteral("Toronto");
    host[QStringLiteral("country")] = QStringLiteral("CA");
    host[QStringLiteral("asn")] = 577;
    host[QStringLiteral("org")] = QStringLiteral("Bell Canada");
    host[QStringLiteral("isValid")] = true;
    model.applyMessage(host, 100);

    QJsonObject open1;
    open1[QStringLiteral("type")] = QStringLiteral("connection_open");
    open1[QStringLiteral("key")] = QStringLiteral("192.168.1.24:50000->1.1.1.1:443");
    open1[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");
    open1[QStringLiteral("localPort")] = 50000;
    open1[QStringLiteral("destIp")] = QStringLiteral("1.1.1.1");
    open1[QStringLiteral("destPort")] = 443;
    open1[QStringLiteral("process")] = QStringLiteral("firefox");
    open1[QStringLiteral("pid")] = 4242;
    open1[QStringLiteral("city")] = QStringLiteral("Sydney");
    open1[QStringLiteral("country")] = QStringLiteral("AU");
    open1[QStringLiteral("asn")] = 13335;
    open1[QStringLiteral("org")] = QStringLiteral("Cloudflare");
    open1[QStringLiteral("bytesSent")] = 1024;
    open1[QStringLiteral("bytesReceived")] = 2048;
    model.applyMessage(open1, 200);

    QJsonObject open2;
    open2[QStringLiteral("type")] = QStringLiteral("connection_open");
    open2[QStringLiteral("key")] = QStringLiteral("192.168.1.24:50001->203.0.113.5:8080");
    open2[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");
    open2[QStringLiteral("localPort")] = 50001;
    open2[QStringLiteral("destIp")] = QStringLiteral("203.0.113.5");
    open2[QStringLiteral("destPort")] = 8080;
    open2[QStringLiteral("process")] = QStringLiteral("unknown");
    open2[QStringLiteral("pid")] = -1;
    open2[QStringLiteral("bytesSent")] = 100000;
    open2[QStringLiteral("bytesReceived")] = 5000;
    model.applyMessage(open2, 200);

    QJsonObject sample1;
    sample1[QStringLiteral("key")] = open1.value(QStringLiteral("key"));
    sample1[QStringLiteral("bytesSent")] = 4096;
    sample1[QStringLiteral("bytesReceived")] = 1048576;
    sample1[QStringLiteral("bytesPerSec")] = 524288.0;

    QJsonObject traffic;
    traffic[QStringLiteral("type")] = QStringLiteral("traffic_update");
    traffic[QStringLiteral("samples")] = QJsonArray{sample1};
    model.applyMessage(traffic, 1000);

    QCOMPARE(model.activeSocketCount(), 2);
    QCOMPARE(model.totalBytesPerSec(), 524288.0);

    const QJsonObject snap = model.buildAiSnapshot(QDateTime::fromString(QStringLiteral("2026-12-28T12:00:00.000Z"), Qt::ISODateWithMs));
    QCOMPARE(snap.value(QStringLiteral("totals")).toObject().value(QStringLiteral("activeSockets")).toInt(), 2);
    QCOMPARE(snap.value(QStringLiteral("host")).toObject().value(QStringLiteral("city")).toString(), QStringLiteral("Toronto"));
    QVERIFY(!snap.value(QStringLiteral("anomalies")).toArray().isEmpty());
    QCOMPARE(snap.value(QStringLiteral("topProcesses")).toArray().at(0).toObject().value(QStringLiteral("process")).toString(),
             QStringLiteral("firefox"));

    model.expireStaleRates(1000 + CliTelemetryModel::kRateStaleMs);
    QCOMPARE(model.totalBytesPerSec(), 0.0);

    QJsonObject close2;
    close2[QStringLiteral("type")] = QStringLiteral("connection_close");
    close2[QStringLiteral("key")] = open2.value(QStringLiteral("key"));
    model.applyMessage(close2, 4000);
    QCOMPARE(model.activeSocketCount(), 1);
}

QTEST_MAIN(CliModelTest)
#include "TestCliModel.moc"
