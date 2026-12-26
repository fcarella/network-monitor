#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

mkdir -p "${DAEMON_DIR}/tests"

cat << 'EOF' > "${DAEMON_DIR}/tests/TestConnectionMonitor.cpp"
/**
 * @file TestConnectionMonitor.cpp
 * @brief QtTest unit suite covering ConnectionMonitor IPv4/IPv6 normalization, public-route
 *        filtering, process attribution, /proc/net/tcp{,6} parsing, and socket reconciliation.
 */
#include <QHostAddress>
#include <QList>
#include <QObject>
#include <QStringList>
#include <QTemporaryFile>
#include <QtTest>

#include "ConnectionMonitor.h"

class ConnectionMonitorTest : public QObject
{
    Q_OBJECT

private slots:
    void testNormalizeAddress();
    void testIsPublicRoutable();
    void testDeriveProcessName();
    void testHostConnectionKey();
    void testParseTcpTable();
    void testParseTcp6Table();
    void testReconcileRecordsSignals();
};

void ConnectionMonitorTest::testNormalizeAddress()
{
    const QHostAddress v4(QStringLiteral("8.8.8.8"));
    QCOMPARE(ConnectionMonitor::normalizeAddress(v4).protocol(), QAbstractSocket::IPv4Protocol);
    QCOMPARE(ConnectionMonitor::normalizeAddress(v4).toString(), QStringLiteral("8.8.8.8"));

    const QHostAddress mapped(QStringLiteral("::ffff:1.1.1.1"));
    const QHostAddress normMapped = ConnectionMonitor::normalizeAddress(mapped);
    QCOMPARE(normMapped.protocol(), QAbstractSocket::IPv4Protocol);
    QCOMPARE(normMapped.toString(), QStringLiteral("1.1.1.1"));

    const QHostAddress v6(QStringLiteral("2606:4700:4700::1111"));
    const QHostAddress normV6 = ConnectionMonitor::normalizeAddress(v6);
    QCOMPARE(normV6.protocol(), QAbstractSocket::IPv6Protocol);
    QCOMPARE(normV6.toString(), QStringLiteral("2606:4700:4700::1111"));
}

void ConnectionMonitorTest::testIsPublicRoutable()
{
    // Non-routable / private / special IPv4 ranges
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress()));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("0.0.0.0"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("0.10.20.30"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("127.0.0.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("10.0.0.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("172.16.0.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("172.31.255.254"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("192.168.1.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("100.64.0.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("169.254.10.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("224.0.0.1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("255.255.255.255"))));

    // Non-routable IPv6 ranges & mapped private IPv4
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("::"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("fc00::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("fd12:3456:789a::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("fe80::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("ff02::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("2001:db8::1"))));
    QVERIFY(!ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("::ffff:192.168.1.10"))));

    // Public IPv4, IPv4-mapped IPv6, and Global Unicast IPv6
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("8.8.8.8"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("1.1.1.1"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("172.15.255.255"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("172.32.0.1"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("100.128.0.1"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("::ffff:8.8.8.8"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("2606:4700:4700::1111"))));
    QVERIFY(ConnectionMonitor::isPublicRoutable(QHostAddress(QStringLiteral("2001:4860:4860::8888"))));
}

void ConnectionMonitorTest::testDeriveProcessName()
{
    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("firefox"),
            {QStringLiteral("/usr/lib64/firefox/firefox"), QStringLiteral("https://example.com")}),
        QStringLiteral("firefox"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("node"),
            {QStringLiteral("node"), QStringLiteral("/app/libexec/stremio/server.js")},
            QStringLiteral("com.stremio.Stremio")),
        QStringLiteral("stremio"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("node"),
            {QStringLiteral("node"), QStringLiteral("/app/libexec/stremio/server.js")}),
        QStringLiteral("stremio"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("node"),
            {QStringLiteral("node"), QStringLiteral("/home/dev/app/node_modules/.bin/vite"), QStringLiteral("--port"), QStringLiteral("5173")}),
        QStringLiteral("vite"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("node"),
            {QStringLiteral("node"), QStringLiteral("/opt/my-api/server.js")}),
        QStringLiteral("my-api"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("node"),
            {QStringLiteral("node"), QStringLiteral("-r"), QStringLiteral("ts-node/register"), QStringLiteral("src/worker.ts")}),
        QStringLiteral("worker"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("python3"),
            {QStringLiteral("python3"), QStringLiteral("-m"), QStringLiteral("http.server")}),
        QStringLiteral("http.server"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(
            QStringLiteral("java"),
            {QStringLiteral("java"), QStringLiteral("-Xmx512m"), QStringLiteral("-jar"), QStringLiteral("/opt/svc/telemetry-agent.jar")}),
        QStringLiteral("telemetry-agent"));

    QCOMPARE(
        ConnectionMonitor::deriveProcessName(QString(), {}),
        QStringLiteral("unknown"));
}

void ConnectionMonitorTest::testHostConnectionKey()
{
    HostConnection v4;
    v4.localIp = QStringLiteral("192.168.1.5");
    v4.localPort = 51000;
    v4.remoteIp = QStringLiteral("8.8.8.8");
    v4.remotePort = 443;
    QCOMPARE(v4.key(), QStringLiteral("192.168.1.5:51000->8.8.8.8:443"));

    HostConnection v6;
    v6.localIp = QStringLiteral("2606:4700:4700::1");
    v6.localPort = 51001;
    v6.remoteIp = QStringLiteral("2606:4700:4700::1111");
    v6.remotePort = 443;
    QCOMPARE(v6.key(), QStringLiteral("[2606:4700:4700::1]:51001->[2606:4700:4700::1111]:443"));
}

void ConnectionMonitorTest::testParseTcpTable()
{
    QTemporaryFile tmp;
    QVERIFY(tmp.open());

    // /proc/net/tcp little-endian IPv4 hex:
    // 192.168.1.10 -> 0A01A8C0, 8.8.4.4 -> 04040808, 1.1.1.1 -> 01010101, 10.0.0.5 -> 0500000A
    const QByteArray fixture =
        "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n"
        "   0: 0A01A8C0:C350 04040808:01BB 01 00000000:00000000 00:00000000 00000000  1000        0 12345 1 00000000 20 4 28 10 -1\n"
        "   1: 0A01A8C0:C351 0500000A:0050 01 00000000:00000000 00:00000000 00000000  1000        0 12346 1 00000000 20 4 28 10 -1\n"
        "   2: 00000000:1F90 08080808:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 12347 1 00000000 20 4 28 10 -1\n"
        "   3: 0A01A8C0:C352 01010101:0050 02 00000000:00000000 00:00000000 00000000  1000        0 12348 1 00000000 20 4 28 10 -1\n";

    QCOMPARE(tmp.write(fixture), fixture.size());
    QVERIFY(tmp.flush());

    ConnectionMonitor monitor;
    QList<ConnectionMonitor::RawSocketRecord> records;
    QVERIFY(monitor.parseTcpTable(tmp.fileName(), records));
    QCOMPARE(records.size(), 2);

    QCOMPARE(records[0].localAddr.toString(), QStringLiteral("192.168.1.10"));
    QCOMPARE(records[0].localPort, quint16{50000});
    QCOMPARE(records[0].remoteAddr.toString(), QStringLiteral("8.8.4.4"));
    QCOMPARE(records[0].remotePort, quint16{443});
    QCOMPARE(records[0].state, QStringLiteral("ESTABLISHED"));
    QCOMPARE(records[0].inode, quint64{12345});

    QCOMPARE(records[1].remoteAddr.toString(), QStringLiteral("1.1.1.1"));
    QCOMPARE(records[1].remotePort, quint16{80});
    QCOMPARE(records[1].state, QStringLiteral("SYN_SENT"));
    QCOMPARE(records[1].inode, quint64{12348});
}

void ConnectionMonitorTest::testParseTcp6Table()
{
    QTemporaryFile tmp;
    QVERIFY(tmp.open());

    // /proc/net/tcp6 four 32-bit little-endian hex words:
    // 2606:4700:4700::1     -> 00470626000000470000000001000000
    // 2606:4700:4700::1111  -> 00470626000000470000000011110000
    // ::ffff:8.8.8.8        -> 0000000000000000FFFF000008080808
    // fc00::1 (ULA filtered)-> 000000FC000000000000000001000000
    const QByteArray fixture =
        "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n"
        "   0: 00470626000000470000000001000000:C350 00470626000000470000000011110000:01BB 01 00000000:00000000 00:00000000 00000000  1000        0 22345 1 00000000\n"
        "   1: 0000000000000000FFFF00000A01A8C0:C351 0000000000000000FFFF000008080808:01BB 01 00000000:00000000 00:00000000 00000000  1000        0 22346 1 00000000\n"
        "   2: 00470626000000470000000001000000:C352 000000FC000000000000000001000000:01BB 01 00000000:00000000 00:00000000 00000000  1000        0 22347 1 00000000\n";

    QCOMPARE(tmp.write(fixture), fixture.size());
    QVERIFY(tmp.flush());

    ConnectionMonitor monitor;
    QList<ConnectionMonitor::RawSocketRecord> records;
    QVERIFY(monitor.parseTcp6Table(tmp.fileName(), records));
    QCOMPARE(records.size(), 2);

    QCOMPARE(records[0].localAddr.toString(), QStringLiteral("2606:4700:4700::1"));
    QCOMPARE(records[0].remoteAddr.toString(), QStringLiteral("2606:4700:4700::1111"));
    QCOMPARE(records[0].remotePort, quint16{443});
    QCOMPARE(records[0].inode, quint64{22345});

    QCOMPARE(records[1].localAddr.toString(), QStringLiteral("192.168.1.10"));
    QCOMPARE(records[1].remoteAddr.toString(), QStringLiteral("8.8.8.8"));
    QCOMPARE(records[1].inode, quint64{22346});
}

void ConnectionMonitorTest::testReconcileRecordsSignals()
{
    ConnectionMonitor monitor;
    QList<HostConnection> opened;
    QList<QList<SocketTrafficSample>> trafficBatches;
    QStringList closed;

    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,
                     [&opened](const HostConnection &c) { opened.append(c); });
    QObject::connect(&monitor, &ConnectionMonitor::trafficUpdated,
                     [&trafficBatches](const QList<SocketTrafficSample> &s) { trafficBatches.append(s); });
    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,
                     [&closed](const QString &k) { closed.append(k); });

    ConnectionMonitor::RawSocketRecord rec;
    rec.localAddr = QHostAddress(QStringLiteral("192.168.1.10"));
    rec.localPort = 54000;
    rec.remoteAddr = QHostAddress(QStringLiteral("8.8.8.8"));
    rec.remotePort = 443;
    rec.state = QStringLiteral("ESTABLISHED");
    rec.inode = 0; // Kernel attribution avoids scanning /proc in unit tests.
    rec.bytesSent = 100;
    rec.bytesReceived = 200;

    // 1. Initial detection emits outboundConnectionDetected and suppresses trafficUpdated.
    monitor.reconcileRecords({rec}, 1000);
    QCOMPARE(opened.size(), 1);
    QCOMPARE(opened[0].key(), QStringLiteral("192.168.1.10:54000->8.8.8.8:443"));
    QCOMPARE(opened[0].processName, QStringLiteral("kernel"));
    QVERIFY(trafficBatches.isEmpty());
    QVERIFY(closed.isEmpty());

    // 2. Identical counters suppress trafficUpdated.
    monitor.reconcileRecords({rec}, 2000);
    QVERIFY(trafficBatches.isEmpty());

    // 3. Advancing counters emit trafficUpdated with exact bytesPerSec over elapsedMs.
    rec.bytesSent = 600;      // +500 bytes
    rec.bytesReceived = 1700; // +1500 bytes -> 2000 bytes over 500 ms = 4000 B/s
    monitor.reconcileRecords({rec}, 2500);
    QCOMPARE(trafficBatches.size(), 1);
    QCOMPARE(trafficBatches[0].size(), 1);
    QCOMPARE(trafficBatches[0][0].bytesSent, quint64{600});
    QCOMPARE(trafficBatches[0][0].bytesReceived, quint64{1700});
    QVERIFY(qFuzzyCompare(trafficBatches[0][0].bytesPerSec, 4000.0));

    // 4. Missing socket emits connectionClosed.
    monitor.reconcileRecords({}, 3500);
    QCOMPARE(closed.size(), 1);
    QCOMPARE(closed[0], QStringLiteral("192.168.1.10:54000->8.8.8.8:443"));
}

QTEST_MAIN(ConnectionMonitorTest)
#include "TestConnectionMonitor.moc"
EOF

echo "Created tests/TestConnectionMonitor.cpp"