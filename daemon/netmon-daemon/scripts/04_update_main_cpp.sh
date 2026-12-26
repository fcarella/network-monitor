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

#include "TelemetryServer.h"

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.1.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (Headless)";
    qInfo() << "==========================================";

    // WebSocket Telemetry Server running on port 8080
    constexpr quint16 port = 8080;
    TelemetryServer server(port, &app);

    if (!server.start()) {
        qCritical() << "Fatal: Failed to start TelemetryServer on port" << port;
        return 1;
    }

    // Heartbeat timer: broadcasts a ping packet every 2000ms to connected clients
    QTimer heartbeatTimer;
    QObject::connect(&heartbeatTimer, &QTimer::timeout, [&server]() {
        if (server.clientCount() > 0) {
            QJsonObject ping;
            ping[QStringLiteral("type")] = QStringLiteral("heartbeat");
            ping[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
            ping[QStringLiteral("clientCount")] = server.clientCount();
            
            server.broadcast(ping);
        }
    });
    heartbeatTimer.start(2000);

    return app.exec();
}
EOF

echo "Done. ${TARGET_FILE} updated successfully."