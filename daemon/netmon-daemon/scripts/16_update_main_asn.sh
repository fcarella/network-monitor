#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/main.cpp"

echo "Updating ${TARGET_FILE} with ASN telemetry output..."

cat << 'EOF' > "${TARGET_FILE}"
#include <QCoreApplication>
#include <QTimer>
#include <QJsonObject>
#include <QDateTime>
#include <QDebug>

#include "TelemetryServer.h"
#include "GeoResolver.h"
#include "ConnectionMonitor.h"

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.2.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (GeoIP + ASN)";
    qInfo() << "==========================================";

    // 1. Initialize GeoIP + ASN Engine
    GeoResolver geoResolver;
    if (!geoResolver.isLoaded()) {
        qWarning() << "Warning: GeoIP City database unavailable. Coordinates will be null.";
    }
    if (!geoResolver.isAsnLoaded()) {
        qWarning() << "Warning: GeoIP ASN database unavailable. Org tags will be empty.";
    }

    // 2. Start WebSocket Telemetry Server (Port 8080)
    constexpr quint16 wsPort = 8080;
    TelemetryServer server(wsPort, &app);
    if (!server.start()) {
        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;
        return 1;
    }

    // 3. Initialize Host Connection Monitor (1000ms scan interval)
    ConnectionMonitor monitor(1000, &app);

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
        packet[QStringLiteral("pid")] = conn.pid;
        packet[QStringLiteral("state")] = conn.state;
        packet[QStringLiteral("latitude")] = loc.latitude;
        packet[QStringLiteral("longitude")] = loc.longitude;
        packet[QStringLiteral("city")] = loc.city;
        packet[QStringLiteral("country")] = loc.country;
        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);
        packet[QStringLiteral("org")] = loc.org;

        const QString asnLabel = (loc.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(loc.asn).arg(loc.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[%1] %2 -> %3:%4 (%5, %6) [%7]")
            .arg(conn.processName)
            .arg(conn.localPort)
            .arg(conn.remoteIp)
            .arg(conn.remotePort)
            .arg(loc.city.isEmpty() ? QStringLiteral("Unknown City") : loc.city)
            .arg(loc.country.isEmpty() ? QStringLiteral("??") : loc.country)
            .arg(asnLabel);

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

    // 4. Periodic heartbeat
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

    monitor.start();

    return app.exec();
}
EOF

echo "Done. ${TARGET_FILE} updated successfully."