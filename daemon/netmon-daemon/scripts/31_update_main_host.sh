#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/main.cpp"

echo "Updating ${TARGET_FILE} with HostOriginResolver and host_info broadcasts..."

cat << 'EOF_NETMON_MAIN' > "${TARGET_FILE}"
/**
 * @file main.cpp
 * @brief Entry point wiring GeoResolver, HostOriginResolver, TelemetryServer, ConnectionMonitor,
 *        and periodic heartbeats.
 *
 * Emits WebSocket JSON frames of type @c host_info, @c connection_open, @c traffic_update,
 * @c connection_close, and @c heartbeat on port 8080. All timers and callbacks run on the single
 * @c QCoreApplication event loop.
 */
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QJsonArray>
#include <QJsonObject>
#include <QTimer>

#include "ConnectionMonitor.h"
#include "GeoResolver.h"
#include "HostOriginResolver.h"
#include "TelemetryServer.h"

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.5.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (Dual-Stack + Host Geo)";
    qInfo() << "==========================================";

    // 1. Initialize GeoIP + ASN Engine (degrades gracefully if either .mmdb file is unavailable)
    GeoResolver geoResolver;
    if (!geoResolver.isLoaded()) {
        qWarning() << "Warning: GeoIP City database unavailable. Coordinates will be null.";
    }
    if (!geoResolver.isAsnLoaded()) {
        qWarning() << "Warning: GeoIP ASN database unavailable. Org tags will be empty.";
    }

    // 2. Start WebSocket Telemetry Server (Port 8080; bind failure is fatal)
    constexpr quint16 wsPort = 8080;
    TelemetryServer server(wsPort, &app);
    if (!server.start()) {
        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;
        return 1;
    }

    // 3. Initialize Host Origin Resolver (60s refresh; declared after geoResolver so it destructs first)
    HostOriginResolver hostResolver(geoResolver, 60000, &app);

    const auto buildHostInfoPacket = [](const HostOriginInfo &origin) -> QJsonObject {
        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("host_info");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("publicIp")] = origin.publicIp;
        packet[QStringLiteral("latitude")] = origin.location.latitude;
        packet[QStringLiteral("longitude")] = origin.location.longitude;
        packet[QStringLiteral("city")] = origin.location.city;
        packet[QStringLiteral("country")] = origin.location.country;
        packet[QStringLiteral("asn")] = static_cast<qint64>(origin.location.asn);
        packet[QStringLiteral("org")] = origin.location.org;
        packet[QStringLiteral("isValid")] = origin.isValid;
        return packet;
    };

    QObject::connect(&hostResolver, &HostOriginResolver::hostOriginUpdated,
                     [&server, &buildHostInfoPacket](const HostOriginInfo &origin) {
        const QString asnLabel = (origin.location.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(origin.location.asn).arg(origin.location.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[HOST ORIGIN] %1 -> %2, %3 (%4, %5) [%6]")
            .arg(origin.publicIp)
            .arg(origin.location.city.isEmpty() ? QStringLiteral("Unknown City") : origin.location.city)
            .arg(origin.location.country.isEmpty() ? QStringLiteral("??") : origin.location.country)
            .arg(origin.location.latitude, 0, 'f', 4)
            .arg(origin.location.longitude, 0, 'f', 4)
            .arg(asnLabel);

        server.broadcast(buildHostInfoPacket(origin));
    });

    // Replay current host coordinates whenever a new frontend client connects.
    QObject::connect(&server, &TelemetryServer::clientConnected,
                     [&server, &hostResolver, &buildHostInfoPacket](const QString &) {
        const HostOriginInfo &origin = hostResolver.currentOrigin();
        if (origin.isValid) {
            server.broadcast(buildHostInfoPacket(origin));
        }
    });

    // 4. Initialize Host Connection Monitor (1000ms scan interval)
    ConnectionMonitor monitor(1000, &app);

    // Reference captures remain valid for the entire app.exec() loop because all objects live on main().
    // Event: New outbound external connection detected
    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,
                     [&server, &geoResolver](const HostConnection &conn) {
        const GeoLocation loc = geoResolver.lookup(conn.remoteIp);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_open");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = conn.key();
        packet[QStringLiteral("localIp")] = conn.localIp;
        packet[QStringLiteral("localPort")] = conn.localPort;
        packet[QStringLiteral("destIp")] = conn.remoteIp;
        packet[QStringLiteral("destPort")] = conn.remotePort;
        packet[QStringLiteral("process")] = conn.processName;
        packet[QStringLiteral("rawProcess")] = conn.rawProcess;
        packet[QStringLiteral("cmdline")] = conn.cmdline;
        packet[QStringLiteral("pid")] = conn.pid;
        packet[QStringLiteral("state")] = conn.state;
        packet[QStringLiteral("latitude")] = loc.latitude;
        packet[QStringLiteral("longitude")] = loc.longitude;
        packet[QStringLiteral("city")] = loc.city;
        packet[QStringLiteral("country")] = loc.country;
        // Cast unsigned integers to qint64 because QJsonValue has no unsigned integer overload.
        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);
        packet[QStringLiteral("org")] = loc.org;
        packet[QStringLiteral("bytesSent")] = static_cast<qint64>(conn.bytesSent);
        packet[QStringLiteral("bytesReceived")] = static_cast<qint64>(conn.bytesReceived);

        const QString procLabel = (!conn.rawProcess.isEmpty() && conn.rawProcess != conn.processName)
            ? QStringLiteral("%1 (via %2)").arg(conn.processName, conn.rawProcess)
            : conn.processName;

        const QString asnLabel = (loc.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(loc.asn).arg(loc.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[%1] %2 -> %3:%4 (%5, %6) [%7]")
            .arg(procLabel)
            .arg(conn.localPort)
            .arg(conn.remoteIp)
            .arg(conn.remotePort)
            .arg(loc.city.isEmpty() ? QStringLiteral("Unknown City") : loc.city)
            .arg(loc.country.isEmpty() ? QStringLiteral("??") : loc.country)
            .arg(asnLabel);

        server.broadcast(packet);
    });

    // Event: Batched real kernel byte counters and throughput rates for active sockets
    QObject::connect(&monitor, &ConnectionMonitor::trafficUpdated,
                     [&server](const QList<SocketTrafficSample> &samples) {
        if (server.clientCount() == 0 || samples.isEmpty()) {
            return;
        }

        QJsonArray items;
        for (const SocketTrafficSample &sample : samples) {
            QJsonObject entry;
            entry[QStringLiteral("key")] = sample.key;
            entry[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
            entry[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
            entry[QStringLiteral("bytesPerSec")] = sample.bytesPerSec;
            items.append(entry);
        }

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("traffic_update");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("samples")] = items;

        server.broadcast(packet);
    });

    // Event: Connection terminated / closed
    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,
                     [&server](const QString &connectionKey) {
        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_close");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = connectionKey;

        server.broadcast(packet);
    });

    // 5. Periodic heartbeat (suppressed when no WebSocket clients are attached)
    QTimer heartbeatTimer;
    QObject::connect(&heartbeatTimer, &QTimer::timeout, [&server]() {
        if (server.clientCount() > 0) {
            QJsonObject ping;
            ping[QStringLiteral("type")] = QStringLiteral("heartbeat");
            ping[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
            server.broadcast(ping);
        }
    });
    heartbeatTimer.start(5000);

    hostResolver.start();
    monitor.start();

    return app.exec();
}
EOF_NETMON_MAIN

echo "Done. ${TARGET_FILE} updated successfully."