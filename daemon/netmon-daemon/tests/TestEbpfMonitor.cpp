/**
 * @file TestEbpfMonitor.cpp
 * @brief QtTest unit suite verifying EbpfMonitor raw ring-buffer event parsing,
 *        IPv4/IPv6 normalization, public-route filtering, and canonical key formatting.
 */
#include <QObject>
#include <QtTest>

#include <cstring>
#include <sys/socket.h>

#include "EbpfMonitor.h"
#include "netmon_sock_event.h"

class EbpfMonitorTest : public QObject
{
    Q_OBJECT

private slots:
    void testParsePublicIpv4SynSent();
    void testParsePublicIpv6AndMappedIpv4();
    void testFiltersPrivateAndInvalidEvents();
};

void EbpfMonitorTest::testParsePublicIpv4SynSent()
{
    netmon_sock_event raw{};
    raw.timestamp_ns = 123456789ULL;
    raw.pid = 4242;
    raw.family = AF_INET;
    raw.event_type = NETMON_EVT_SYN_SENT;
    raw.sport = 51234;
    raw.dport = 443;
    const quint8 src[4] = {10, 2, 0, 2};
    const quint8 dst[4] = {1, 1, 1, 1};
    std::memcpy(raw.saddr, src, 4);
    std::memcpy(raw.daddr, dst, 4);
    std::memcpy(raw.comm, "curl", 4);

    const auto parsed = EbpfMonitor::parseRawEvent(raw);
    QVERIFY(parsed.has_value());
    QCOMPARE(parsed->type, EbpfEventType::SynSent);
    QCOMPARE(parsed->state, QStringLiteral("SYN_SENT"));
    QCOMPARE(parsed->pid, qint64{4242});
    QCOMPARE(parsed->comm, QStringLiteral("curl"));
    QCOMPARE(parsed->localIp, QStringLiteral("10.2.0.2"));
    QCOMPARE(parsed->remoteIp, QStringLiteral("1.1.1.1"));
    QCOMPARE(parsed->key(), QStringLiteral("10.2.0.2:51234->1.1.1.1:443"));
}

void EbpfMonitorTest::testParsePublicIpv6AndMappedIpv4()
{
    // Global unicast IPv6: [2a07:b944::2]:40000 -> [2606:4700:4700::1111]:443
    netmon_sock_event v6{};
    v6.family = AF_INET6;
    v6.event_type = NETMON_EVT_ESTABLISHED;
    v6.pid = 0; // Pre-existing socket with unknown owner
    v6.sport = 40000;
    v6.dport = 443;
    const quint8 s6[16] = {0x2a, 0x07, 0xb9, 0x44, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2};
    const quint8 d6[16] = {0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11};
    std::memcpy(v6.saddr, s6, 16);
    std::memcpy(v6.daddr, d6, 16);

    const auto parsedV6 = EbpfMonitor::parseRawEvent(v6);
    QVERIFY(parsedV6.has_value());
    QCOMPARE(parsedV6->type, EbpfEventType::Established);
    QCOMPARE(parsedV6->pid, qint64{-1});
    QCOMPARE(parsedV6->key(), QStringLiteral("[2a07:b944::2]:40000->[2606:4700:4700::1111]:443"));

    // IPv4-mapped IPv6 destination ::ffff:8.8.8.8 normalizes to native IPv4 8.8.8.8
    netmon_sock_event mapped{};
    mapped.family = AF_INET6;
    mapped.event_type = NETMON_EVT_CLOSE;
    mapped.sport = 50001;
    mapped.dport = 443;
    const quint8 ms6[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 192, 168, 1, 10};
    const quint8 md6[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 8, 8, 8, 8};
    std::memcpy(mapped.saddr, ms6, 16);
    std::memcpy(mapped.daddr, md6, 16);

    const auto parsedMapped = EbpfMonitor::parseRawEvent(mapped);
    QVERIFY(parsedMapped.has_value());
    QCOMPARE(parsedMapped->type, EbpfEventType::Close);
    QCOMPARE(parsedMapped->key(), QStringLiteral("192.168.1.10:50001->8.8.8.8:443"));
}

void EbpfMonitorTest::testFiltersPrivateAndInvalidEvents()
{
    netmon_sock_event priv{};
    priv.family = AF_INET;
    priv.event_type = NETMON_EVT_SYN_SENT;
    const quint8 loopback[4] = {127, 0, 0, 1};
    std::memcpy(priv.saddr, loopback, 4);
    std::memcpy(priv.daddr, loopback, 4);
    QVERIFY(!EbpfMonitor::parseRawEvent(priv).has_value());

    netmon_sock_event badType = priv;
    badType.event_type = 99;
    QVERIFY(!EbpfMonitor::parseRawEvent(badType).has_value());

    netmon_sock_event badFamily = priv;
    badFamily.family = AF_UNIX;
    QVERIFY(!EbpfMonitor::parseRawEvent(badFamily).has_value());
}

QTEST_MAIN(EbpfMonitorTest)
#include "TestEbpfMonitor.moc"
