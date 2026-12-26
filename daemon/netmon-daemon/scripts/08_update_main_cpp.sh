#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_FILE="${SCRIPT_DIR}/../src/main.cpp"

echo "Updating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#include <QCoreApplication>
#include <QTimer>
#include <QJsonObject>
#include <QDateTime>
#include <QDebug>
#include <QList>

#include "TelemetryServer.h"
#include "GeoResolver.h"

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.1.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (Headless)";
    qInfo() << "==========================================";

    // 1. Initialize GeoIP Engine
    GeoResolver geoResolver;
    if (!geoResolver.isLoaded()) {
        qWarning() << "Warning: GeoIP database not loaded. Coordinates will be unavailable.";
    } else {
        // Startup test resolution
        const auto test = geoResolver.lookup(QStringLiteral("1.1.1.1"));
        qInfo() << "Test GeoIP lookup for 1.1.1.1 ->"
                << "Country:" << test.country
                << "| City:" << test.city
                << "| Lat:" << test.latitude
                << "| Lon:" << test.longitude;
    }

    // 2. Start WebSocket Telemetry Server
    constexpr quint16 port = 8080;
    TelemetryServer server(port, &app);

    if (!server.start()) {
        qCritical() << "Fatal: Failed to start TelemetryServer on port" << port;
        return 1;
    }

    // Rotating public test IPs to simulate real connection flows before kernel probes are attached
    static const QList<QString> testIps = {
        QStringLiteral("1.1.1.1"),         // Cloudflare (AU / US Anycast)
        QStringLiteral("8.8.8.8"),         // Google DNS (US)
        QStringLiteral("9.9.9.9"),         // Quad9 (CH / Anycast)
        QStringLiteral("140.82.112.4"),    // GitHub (US)
        QStringLiteral("151.101.1.140")    // Reddit / Fastly CDN
    };

    // 3. Telemetry Broadcast Loop (every 2500ms)
    QTimer flowSimulatorTimer;
    static int ipIndex = 0;

    QObject::connect(&flowSimulatorTimer, &QTimer::timeout, [&server, &geoResolver]() {
        if (server.clientCount() == 0) {
            return;
        }

        const QString &targetIp = testIps[ipIndex % testIps.size()];
        ipIndex++;

        const GeoLocation loc = geoResolver.lookup(targetIp);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("destIp")] = targetIp;
        packet[QStringLiteral("destPort")] = 443;
        packet[QStringLiteral("protocol")] = QStringLiteral("TCP");
        packet[QStringLiteral("process")] = QStringLiteral("firefox");
        packet[QStringLiteral("latitude")] = loc.latitude;
        packet[QStringLiteral("longitude")] = loc.longitude;
        packet[QStringLiteral("city")] = loc.city;
        packet[QStringLiteral("country")] = loc.country;

        server.broadcast(packet);
    });

    flowSimulatorTimer.start(2500);

    return app.exec();
}
EOF

echo "Done. ${TARGET_FILE} updated successfully."