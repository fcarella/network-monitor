/**
 * @file main.cpp
 * @brief Entry point wiring CLI configuration, GeoResolver, HostOriginResolver, TelemetryServer,
 *        ConnectionMonitor, active-socket replay, systemd readiness/watchdog, and SIGINT/SIGTERM shutdown.
 *
 * Emits WebSocket and Unix Domain Socket JSON frames of type @c host_info, @c connection_open,
 * @c traffic_update, @c connection_close, and @c heartbeat. All timers and callbacks run on
 * the single @c QCoreApplication event loop.
 */
#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QSocketNotifier>
#include <QTimer>

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <memory>
#include <sys/socket.h>
#include <unistd.h>

#include "ConnectionMonitor.h"
#include "GeoResolver.h"
#include "HostOriginResolver.h"
#include "SystemdNotifier.h"
#include "TelemetryServer.h"

namespace {

// Self-pipe socketpair bridging async-signal-safe POSIX signal delivery into Qt's event loop.
int g_signalFds[2] = {-1, -1};

struct SignalPipeGuard {
    ~SignalPipeGuard()
    {
        if (g_signalFds[0] >= 0) {
            ::close(g_signalFds[0]);
            g_signalFds[0] = -1;
        }
        if (g_signalFds[1] >= 0) {
            ::close(g_signalFds[1]);
            g_signalFds[1] = -1;
        }
    }
};

void handleUnixSignal(int sig)
{
    const int savedErrno = errno;
    if (g_signalFds[0] >= 0) {
        const auto byte = static_cast<unsigned char>(sig);
        if (::write(g_signalFds[0], &byte, sizeof(byte)) < 0) {
            // Non-blocking best-effort wakeup inside async-signal context.
        }
    }
    errno = savedErrno;
}

bool installSignalHandlers()
{
    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, g_signalFds) != 0) {
        return false;
    }

    struct sigaction sa{};
    sa.sa_handler = handleUnixSignal;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;

    if (::sigaction(SIGINT, &sa, nullptr) != 0 || ::sigaction(SIGTERM, &sa, nullptr) != 0) {
        return false;
    }

    return true;
}

} // namespace

int main(int argc, char *argv[])
{
    // Declared before QCoreApplication so fds outlive QSocketNotifier destruction on exit.
    SignalPipeGuard signalPipeGuard;
    const bool signalsInstalled = installSignalHandlers();

    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon-fc"));
    app.setApplicationVersion(QStringLiteral("0.6.0"));

    QCommandLineParser parser;
    parser.setApplicationDescription(
        QStringLiteral("Dual-stack Linux TCP socket and GeoIP telemetry WebSocket + Unix socket daemon.")
    );
    parser.addHelpOption();
    parser.addVersionOption();

    const QCommandLineOption portOpt(
        {QStringLiteral("p"), QStringLiteral("port")},
        QStringLiteral("WebSocket server listen port (1-65535)."),
        QStringLiteral("port"),
        QStringLiteral("8080")
    );
    const QCommandLineOption intervalOpt(
        {QStringLiteral("i"), QStringLiteral("interval")},
        QStringLiteral("Socket scan interval in milliseconds (100-60000)."),
        QStringLiteral("ms"),
        QStringLiteral("1000")
    );
    const QCommandLineOption socketOpt(
        {QStringLiteral("s"), QStringLiteral("socket")},
        QStringLiteral("Unix Domain Socket path for local CLI tools (\"none\" to disable)."),
        QStringLiteral("path"),
        QStringLiteral("/run/netmon/netmon.sock")
    );
    const QCommandLineOption cityDbOpt(
        QStringLiteral("city-db"),
        QStringLiteral("Filesystem path to MaxMind GeoLite2-City.mmdb."),
        QStringLiteral("path"),
        QStringLiteral("/usr/share/GeoIP/GeoLite2-City.mmdb")
    );
    const QCommandLineOption asnDbOpt(
        QStringLiteral("asn-db"),
        QStringLiteral("Filesystem path to MaxMind GeoLite2-ASN.mmdb."),
        QStringLiteral("path"),
        QStringLiteral("/usr/share/GeoIP/GeoLite2-ASN.mmdb")
    );

    parser.addOption(portOpt);
    parser.addOption(intervalOpt);
    parser.addOption(socketOpt);
    parser.addOption(cityDbOpt);
    parser.addOption(asnDbOpt);
    parser.process(app);

    bool okPort = false;
    const uint parsedPort = parser.value(portOpt).toUInt(&okPort);
    if (!okPort || parsedPort == 0 || parsedPort > 65535) {
        qCritical() << "Invalid --port value:" << parser.value(portOpt) << "(expected 1-65535)";
        return 1;
    }

    bool okInterval = false;
    const int scanIntervalMs = parser.value(intervalOpt).toInt(&okInterval);
    if (!okInterval || scanIntervalMs < 100 || scanIntervalMs > 60000) {
        qCritical() << "Invalid --interval value:" << parser.value(intervalOpt)
                    << "(expected 100-60000 ms)";
        return 1;
    }

    const quint16 wsPort = static_cast<quint16>(parsedPort);
    QString socketPath = parser.value(socketOpt).trimmed();
    if (socketPath.compare(QStringLiteral("none"), Qt::CaseInsensitive) == 0) {
        socketPath.clear();
    }
    const QString cityDbPath = parser.value(cityDbOpt);
    const QString asnDbPath = parser.value(asnDbOpt);

    qInfo() << "==========================================";
    qInfo() << " Starting netmon-daemon-fc (Dual-Stack + Host Geo)";
    qInfo() << "==========================================";

    if (!signalsInstalled) {
        qWarning() << "Warning: Failed to install SIGINT/SIGTERM socketpair handler; using default termination.";
    }

    // 1. Initialize GeoIP + ASN Engine (degrades gracefully if either .mmdb file is unavailable)
    GeoResolver geoResolver(cityDbPath.toStdString(), asnDbPath.toStdString());
    if (!geoResolver.isLoaded()) {
        qWarning() << "Warning: GeoIP City database unavailable. Coordinates will be null.";
    }
    if (!geoResolver.isAsnLoaded()) {
        qWarning() << "Warning: GeoIP ASN database unavailable. Org tags will be empty.";
    }

    // 2. Start Telemetry Server (WebSocket bind failure is fatal; Unix socket warns on unprivileged runs)
    TelemetryServer server(wsPort, socketPath, &app);
    if (!server.start()) {
        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;
        return 1;
    }

    // 3. Initialize Host Origin Resolver (60s refresh; declared after geoResolver so it destructs first)
    HostOriginResolver hostResolver(geoResolver, 60000, &app);

    // Live snapshot of open connection_open payloads keyed by HostConnection::key() for client replay.
    QHash<QString, QJsonObject> activePackets;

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

    // Unicast host origin and all currently active sockets to newly connected WebSocket or Unix clients.
    QObject::connect(&server, &TelemetryServer::clientSessionOpened,
                     [&server, &hostResolver, &activePackets, &buildHostInfoPacket](quint64 clientId, const QString &) {
        const HostOriginInfo &origin = hostResolver.currentOrigin();
        if (origin.isValid) {
            server.sendToClient(clientId, buildHostInfoPacket(origin));
        }

        if (!activePackets.isEmpty()) {
            QList<QJsonObject> replay = activePackets.values();
            // Sort chronologically so frontend recentEvents preserves newest-first ordering.
            std::sort(replay.begin(), replay.end(), [](const QJsonObject &a, const QJsonObject &b) {
                return a.value(QStringLiteral("timestamp")).toString() <
                       b.value(QStringLiteral("timestamp")).toString();
            });

            for (const QJsonObject &packet : replay) {
                server.sendToClient(clientId, packet);
            }

            qInfo() << "Replayed" << replay.size() << "active sockets to client" << clientId;
        }
    });

    // 4. Initialize Host Connection Monitor
    ConnectionMonitor monitor(scanIntervalMs, &app);

    // Reference captures remain valid for the entire app.exec() loop because all objects live on main().
    // Event: New outbound external connection detected
    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,
                     [&server, &geoResolver, &activePackets](const HostConnection &conn) {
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

        activePackets.insert(conn.key(), packet);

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
                     [&server, &activePackets](const QList<SocketTrafficSample> &samples) {
        if (samples.isEmpty()) {
            return;
        }

        // Keep replay counters fresh even while zero frontend clients are connected.
        for (const SocketTrafficSample &sample : samples) {
            auto it = activePackets.find(sample.key);
            if (it != activePackets.end()) {
                it.value()[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
                it.value()[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
            }
        }

        if (server.clientCount() == 0) {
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
                     [&server, &activePackets](const QString &connectionKey) {
        activePackets.remove(connectionKey);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_close");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = connectionKey;

        server.broadcast(packet);
    });

    // 5. Periodic heartbeat (suppressed when no WebSocket or Unix socket clients are attached)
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

    // 6. Optional systemd watchdog timer when WatchdogSec is configured
    QTimer watchdogTimer;
    const int watchdogMs = SystemdNotifier::watchdogIntervalMs();
    if (watchdogMs > 0) {
        QObject::connect(&watchdogTimer, &QTimer::timeout, []() {
            SystemdNotifier::notifyWatchdog();
        });
        watchdogTimer.start(watchdogMs);
        qInfo() << "Systemd watchdog enabled with ping interval:" << watchdogMs << "ms";
    }

    // 7. Graceful shutdown on SIGINT / SIGTERM via Qt event loop
    std::unique_ptr<QSocketNotifier> signalNotifier;
    if (signalsInstalled) {
        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);
        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app,
                         [&app, &signalNotifier, &watchdogTimer, &heartbeatTimer, &monitor, &hostResolver, &server]() {
            signalNotifier->setEnabled(false);

            unsigned char sigByte = 0;
            while (::read(g_signalFds[1], &sigByte, sizeof(sigByte)) > 0) {
            }

            qInfo() << "Received signal" << static_cast<int>(sigByte)
                    << "- shutting down netmon-daemon-fc gracefully...";

            SystemdNotifier::notifyStopping();
            watchdogTimer.stop();
            heartbeatTimer.stop();
            monitor.stop();
            hostResolver.stop();
            server.stop();
            app.quit();
        });
    }

    hostResolver.start();
    monitor.start();

    const QString readyDetail = server.isLocalListening()
        ? QStringLiteral("Listening on ws://0.0.0.0:%1 and unix://%2").arg(wsPort).arg(socketPath)
        : QStringLiteral("Listening on ws://0.0.0.0:%1").arg(wsPort);
    SystemdNotifier::notifyReady(readyDetail);

    return app.exec();
}
