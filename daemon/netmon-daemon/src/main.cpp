/**
 * @file main.cpp
 * @brief Entry point wiring CLI configuration, GeoResolver, HostOriginResolver, TelemetryServer
 *        (ws:// or wss:// + Unix Domain Socket), optional StaticAssetServer (http:// or https://),
 *        ConnectionMonitor, EbpfMonitor (CO-RE tracepoint ring buffer with graceful Netlink fallback),
 *        active-socket replay, bi-directional control commands, per-client server-side filtering,
 *        systemd readiness/watchdog, and SIGINT/SIGTERM shutdown.
 *
 * Emits WebSocket and Unix Domain Socket JSON frames of type @c host_info, @c connection_open,
 * @c traffic_update, @c connection_close, @c heartbeat, @c command_ack, and @c command_error.
 * All timers and callbacks run on the single @c QCoreApplication event loop.
 */
#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QSocketNotifier>
#include <QTimer>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <csignal>
#include <memory>
#include <sys/socket.h>
#include <unistd.h>

#include "ConnectionMonitor.h"
#include "EbpfMonitor.h"
#include "GeoResolver.h"
#include "HostOriginResolver.h"
#include "StaticAssetServer.h"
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

QJsonObject makeCommandAck(const QString &cmd, const QJsonObject &req, const QJsonObject &result = QJsonObject())
{
    QJsonObject resp;
    resp[QStringLiteral("type")] = QStringLiteral("command_ack");
    resp[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
    resp[QStringLiteral("cmd")] = cmd;
    if (req.contains(QStringLiteral("requestId"))) {
        resp[QStringLiteral("requestId")] = req.value(QStringLiteral("requestId"));
    }
    resp[QStringLiteral("ok")] = true;
    if (!result.isEmpty()) {
        resp[QStringLiteral("result")] = result;
    }
    return resp;
}

QJsonObject makeCommandError(const QString &cmd, const QJsonObject &req, const QString &error)
{
    QJsonObject resp;
    resp[QStringLiteral("type")] = QStringLiteral("command_error");
    resp[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
    if (!cmd.isEmpty()) {
        resp[QStringLiteral("cmd")] = cmd;
    }
    if (req.contains(QStringLiteral("requestId"))) {
        resp[QStringLiteral("requestId")] = req.value(QStringLiteral("requestId"));
    }
    resp[QStringLiteral("ok")] = false;
    resp[QStringLiteral("error")] = error;
    return resp;
}

} // namespace

int main(int argc, char *argv[])
{
    // Declared before QCoreApplication so fds outlive QSocketNotifier destruction on exit.
    SignalPipeGuard signalPipeGuard;
    const bool signalsInstalled = installSignalHandlers();

    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon-fc"));
    app.setApplicationVersion(QStringLiteral("0.9.0"));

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
    const QCommandLineOption noEbpfOpt(
        QStringLiteral("no-ebpf"),
        QStringLiteral("Disable eBPF tracepoint monitoring and use Netlink polling only.")
    );
    const QCommandLineOption tlsCertOpt(
        QStringLiteral("tls-cert"),
        QStringLiteral("Path to PEM TLS certificate (enables wss:// and https:// with --tls-key)."),
        QStringLiteral("path")
    );
    const QCommandLineOption tlsKeyOpt(
        QStringLiteral("tls-key"),
        QStringLiteral("Path to PEM TLS private key (RSA or EC)."),
        QStringLiteral("path")
    );
    const QCommandLineOption webRootOpt(
        QStringLiteral("web-root"),
        QStringLiteral("Directory of built static frontend assets (e.g. web/dist) to serve."),
        QStringLiteral("path")
    );
    const QCommandLineOption httpPortOpt(
        QStringLiteral("http-port"),
        QStringLiteral("Listen port for --web-root static server (default: 8443 with TLS, 8081 without)."),
        QStringLiteral("port")
    );

    parser.addOption(portOpt);
    parser.addOption(intervalOpt);
    parser.addOption(socketOpt);
    parser.addOption(cityDbOpt);
    parser.addOption(asnDbOpt);
    parser.addOption(noEbpfOpt);
    parser.addOption(tlsCertOpt);
    parser.addOption(tlsKeyOpt);
    parser.addOption(webRootOpt);
    parser.addOption(httpPortOpt);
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

    TlsConfig tlsConfig;
    tlsConfig.certPath = parser.value(tlsCertOpt).trimmed();
    tlsConfig.keyPath = parser.value(tlsKeyOpt).trimmed();
    if (tlsConfig.isConfigured() && !tlsConfig.isComplete()) {
        qCritical() << "Invalid TLS configuration: both --tls-cert and --tls-key must be specified together.";
        return 1;
    }

    const QString webRoot = parser.value(webRootOpt).trimmed();
    quint16 httpPort = tlsConfig.isComplete() ? 8443 : 8081;
    if (parser.isSet(httpPortOpt)) {
        bool okHttpPort = false;
        const uint parsedHttpPort = parser.value(httpPortOpt).toUInt(&okHttpPort);
        if (!okHttpPort || parsedHttpPort == 0 || parsedHttpPort > 65535) {
            qCritical() << "Invalid --http-port value:" << parser.value(httpPortOpt) << "(expected 1-65535)";
            return 1;
        }
        httpPort = static_cast<quint16>(parsedHttpPort);
    }

    const quint16 wsPort = static_cast<quint16>(parsedPort);
    QString socketPath = parser.value(socketOpt).trimmed();
    if (socketPath.compare(QStringLiteral("none"), Qt::CaseInsensitive) == 0) {
        socketPath.clear();
    }
    const QString cityDbPath = parser.value(cityDbOpt);
    const QString asnDbPath = parser.value(asnDbOpt);
    const bool disableEbpf = parser.isSet(noEbpfOpt);

    qInfo() << "==========================================";
    qInfo() << " Starting netmon-daemon-fc (Dual-Stack + IPC + eBPF)";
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

    // 2. Start Telemetry Server (WebSocket bind/TLS failure is fatal; Unix socket warns on unprivileged runs)
    TelemetryServer server(wsPort, socketPath, &app);
    if (tlsConfig.isComplete()) {
        server.setTlsConfig(tlsConfig);
    }
    if (!server.start()) {
        qCritical() << "Fatal: Could not start TelemetryServer on port" << wsPort;
        return 1;
    }

    // 2b. Optional HTTP/HTTPS static SPA server when --web-root is specified
    StaticAssetServer staticServer(&app);
    if (!webRoot.isEmpty()) {
        staticServer.configure(httpPort, webRoot, tlsConfig);
        if (!staticServer.start()) {
            qCritical() << "Fatal: Could not start StaticAssetServer on port" << httpPort;
            return 1;
        }
    }

    // 3. Initialize Host Origin Resolver (60s refresh; declared after geoResolver so it destructs first)
    HostOriginResolver hostResolver(geoResolver, 60000, &app);

    // Live snapshot of open connection_open payloads keyed by HostConnection::key() for replay and filtering.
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

    const auto replayActiveSocketsToClient = [&server, &activePackets](quint64 clientId) -> int {
        if (activePackets.isEmpty()) {
            return 0;
        }
        const ClientFilter filter = server.clientFilter(clientId);
        QList<QJsonObject> replay;
        replay.reserve(activePackets.size());
        for (const QJsonObject &packet : activePackets) {
            if (TelemetryServer::matchesConnectionFilter(packet, filter)) {
                replay.append(packet);
            }
        }
        // Sort chronologically so frontend recentEvents preserves newest-first ordering.
        std::sort(replay.begin(), replay.end(), [](const QJsonObject &a, const QJsonObject &b) {
            return a.value(QStringLiteral("timestamp")).toString() <
                   b.value(QStringLiteral("timestamp")).toString();
        });
        for (const QJsonObject &packet : replay) {
            server.sendToClient(clientId, packet);
        }
        return static_cast<int>(replay.size());
    };

    const auto emitConnectionOpen = [&server](const QJsonObject &packet) {
        const QList<quint64> clients = server.clientIds();
        if (clients.isEmpty()) {
            return;
        }
        const QString serialized = QString::fromUtf8(QJsonDocument(packet).toJson(QJsonDocument::Compact));
        for (quint64 clientId : clients) {
            const ClientFilter filter = server.clientFilter(clientId);
            if (TelemetryServer::matchesConnectionFilter(packet, filter)) {
                server.sendToClient(clientId, serialized);
            }
        }
    };

    const auto emitConnectionClose = [&server, &activePackets](const QString &connectionKey) {
        const QJsonObject closingPacket = activePackets.take(connectionKey);
        if (closingPacket.isEmpty()) {
            return;
        }
        const QList<quint64> clients = server.clientIds();
        if (clients.isEmpty()) {
            return;
        }
        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_close");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = connectionKey;
        const QString serialized = QString::fromUtf8(QJsonDocument(packet).toJson(QJsonDocument::Compact));
        for (quint64 clientId : clients) {
            const ClientFilter filter = server.clientFilter(clientId);
            if (filter.process.isEmpty() ||
                TelemetryServer::matchesConnectionFilter(closingPacket, filter)) {
                server.sendToClient(clientId, serialized);
            }
        }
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
                     [&server, &hostResolver, &replayActiveSocketsToClient, &buildHostInfoPacket](quint64 clientId, const QString &) {
        const HostOriginInfo &origin = hostResolver.currentOrigin();
        if (origin.isValid) {
            server.sendToClient(clientId, buildHostInfoPacket(origin));
        }

        const int count = replayActiveSocketsToClient(clientId);
        if (count > 0) {
            qInfo() << "Replayed" << count << "active sockets to client" << clientId;
        }
    });

    // 4. Initialize Host Connection Monitor (Netlink) and optional CO-RE eBPF Monitor
    ConnectionMonitor monitor(scanIntervalMs, &app);
    EbpfMonitor ebpfMonitor(&app);

    // 5. Bi-directional control commands from WebSocket or Unix Domain Socket clients
    QObject::connect(&server, &TelemetryServer::clientMessageReceived,
                     [&app, &server, &staticServer, &monitor, &ebpfMonitor, &hostResolver, &activePackets, &replayActiveSocketsToClient]
                     (quint64 clientId, const QString &peerAddr, const QString &rawMessage) {
        QJsonParseError parseError{};
        const QJsonDocument doc = QJsonDocument::fromJson(rawMessage.toUtf8(), &parseError);
        if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
            server.sendToClient(clientId, makeCommandError(QString(), QJsonObject(), QStringLiteral("Invalid JSON command")));
            return;
        }

        const QJsonObject req = doc.object();
        const QString cmd = req.value(QStringLiteral("cmd")).toString().trimmed();
        if (cmd.isEmpty()) {
            server.sendToClient(clientId, makeCommandError(QString(), req, QStringLiteral("Missing string field: cmd")));
            return;
        }

        const QJsonValue paramsVal = req.value(QStringLiteral("params"));
        if (!paramsVal.isUndefined() && !paramsVal.isNull() && !paramsVal.isObject()) {
            server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("Field params must be an object")));
            return;
        }
        const QJsonObject params = paramsVal.toObject();

        if (cmd == QLatin1String("set_filter")) {
            ClientFilter filter;
            if (params.contains(QStringLiteral("process"))) {
                const QJsonValue pv = params.value(QStringLiteral("process"));
                if (!pv.isString()) {
                    server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.process must be a string")));
                    return;
                }
                filter.process = pv.toString().trimmed();
            }
            if (params.contains(QStringLiteral("excludeLocal"))) {
                const QJsonValue ev = params.value(QStringLiteral("excludeLocal"));
                if (!ev.isBool()) {
                    server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.excludeLocal must be a boolean")));
                    return;
                }
                filter.excludeLocal = ev.toBool();
            }
            if (params.contains(QStringLiteral("minBytesPerSec"))) {
                const QJsonValue mv = params.value(QStringLiteral("minBytesPerSec"));
                if (!mv.isDouble() || !std::isfinite(mv.toDouble()) || mv.toDouble() < 0.0) {
                    server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.minBytesPerSec must be a non-negative number")));
                    return;
                }
                filter.minBytesPerSec = mv.toDouble();
            }
            bool doReplay = false;
            if (params.contains(QStringLiteral("replay"))) {
                const QJsonValue rv = params.value(QStringLiteral("replay"));
                if (!rv.isBool()) {
                    server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.replay must be a boolean")));
                    return;
                }
                doReplay = rv.toBool();
            }

            server.setClientFilter(clientId, filter);
            qInfo() << "Updated filter for client" << clientId << "(" << peerAddr << "):"
                    << "process=" << filter.process << "minBytesPerSec=" << filter.minBytesPerSec;

            QJsonObject result;
            result[QStringLiteral("filter")] = filter.toJson();
            server.sendToClient(clientId, makeCommandAck(cmd, req, result));

            if (doReplay) {
                replayActiveSocketsToClient(clientId);
            }
            return;
        }

        if (cmd == QLatin1String("clear_filter")) {
            server.clearClientFilter(clientId);
            qInfo() << "Cleared filter for client" << clientId << "(" << peerAddr << ")";
            QJsonObject result;
            result[QStringLiteral("filter")] = ClientFilter{}.toJson();
            server.sendToClient(clientId, makeCommandAck(cmd, req, result));
            if (params.value(QStringLiteral("replay")).toBool(false)) {
                replayActiveSocketsToClient(clientId);
            }
            return;
        }

        if (cmd == QLatin1String("set_interval")) {
            const QJsonValue iv = params.value(QStringLiteral("scanIntervalMs"));
            if (!iv.isDouble() || !std::isfinite(iv.toDouble())) {
                server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.scanIntervalMs must be an integer (100-60000)")));
                return;
            }
            const double rawInterval = iv.toDouble();
            if (rawInterval < 100.0 || rawInterval > 60000.0) {
                server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("params.scanIntervalMs must be between 100 and 60000")));
                return;
            }
            const int applied = monitor.setScanIntervalMs(static_cast<int>(std::llround(rawInterval)));
            qInfo() << "Scan interval updated to" << applied << "ms by client" << clientId << "(" << peerAddr << ")";
            QJsonObject result;
            result[QStringLiteral("scanIntervalMs")] = applied;
            server.sendToClient(clientId, makeCommandAck(cmd, req, result));
            return;
        }

        if (cmd == QLatin1String("probe_origin")) {
            qInfo() << "Manual host origin probe triggered by client" << clientId << "(" << peerAddr << ")";
            hostResolver.refreshNow();
            QJsonObject result;
            result[QStringLiteral("triggered")] = true;
            server.sendToClient(clientId, makeCommandAck(cmd, req, result));
            return;
        }

        if (cmd == QLatin1String("get_status")) {
            QJsonObject clientsObj;
            clientsObj[QStringLiteral("total")] = server.clientCount();
            clientsObj[QStringLiteral("webSocket")] = server.webSocketClientCount();
            clientsObj[QStringLiteral("local")] = server.localClientCount();

            QJsonObject result;
            result[QStringLiteral("version")] = app.applicationVersion();
            result[QStringLiteral("port")] = server.port();
            result[QStringLiteral("tlsEnabled")] = server.isTlsEnabled();
            result[QStringLiteral("httpPort")] = staticServer.isListening() ? staticServer.port() : 0;
            result[QStringLiteral("webRoot")] = staticServer.webRoot();
            result[QStringLiteral("localSocketPath")] = server.localSocketPath();
            result[QStringLiteral("localListening")] = server.isLocalListening();
            result[QStringLiteral("scanIntervalMs")] = monitor.scanIntervalMs();
            result[QStringLiteral("activeSockets")] = static_cast<int>(activePackets.size());
            result[QStringLiteral("ebpfActive")] = ebpfMonitor.isRunning();
            result[QStringLiteral("clients")] = clientsObj;
            result[QStringLiteral("filter")] = server.clientFilter(clientId).toJson();
            server.sendToClient(clientId, makeCommandAck(cmd, req, result));
            return;
        }

        server.sendToClient(clientId, makeCommandError(cmd, req, QStringLiteral("Unknown command: %1").arg(cmd)));
    });

    // Event: Instant outbound TCP lifecycle event from CO-RE eBPF ring buffer
    QObject::connect(&ebpfMonitor, &EbpfMonitor::socketEventDetected,
                     [&geoResolver, &activePackets, &emitConnectionOpen, &emitConnectionClose](const EbpfSocketEvent &evt) {
        const QString key = evt.key();

        if (evt.type == EbpfEventType::Close) {
            emitConnectionClose(key);
            return;
        }

        if (auto it = activePackets.find(key); it != activePackets.end()) {
            // Already opened by SYN_SENT or Netlink: refresh state and fill unknown attribution only.
            it.value()[QStringLiteral("state")] = evt.state;
            if (it.value().value(QStringLiteral("pid")).toInteger(-1) <= 0 && evt.pid > 0) {
                it.value()[QStringLiteral("pid")] = evt.pid;
            }
            const QString existingProc = it.value().value(QStringLiteral("process")).toString();
            if ((existingProc.isEmpty() || existingProc == QLatin1String("unknown")) && !evt.comm.isEmpty()) {
                it.value()[QStringLiteral("process")] = evt.comm;
                it.value()[QStringLiteral("rawProcess")] = evt.comm;
            }
            return;
        }

        const GeoLocation loc = geoResolver.lookup(evt.remoteIp);
        const QString procName = evt.comm.isEmpty() ? QStringLiteral("unknown") : evt.comm;

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_open");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = key;
        packet[QStringLiteral("localIp")] = evt.localIp;
        packet[QStringLiteral("localPort")] = evt.localPort;
        packet[QStringLiteral("destIp")] = evt.remoteIp;
        packet[QStringLiteral("destPort")] = evt.remotePort;
        packet[QStringLiteral("process")] = procName;
        packet[QStringLiteral("rawProcess")] = evt.comm;
        packet[QStringLiteral("cmdline")] = QString();
        packet[QStringLiteral("pid")] = evt.pid;
        packet[QStringLiteral("state")] = evt.state;
        packet[QStringLiteral("latitude")] = loc.latitude;
        packet[QStringLiteral("longitude")] = loc.longitude;
        packet[QStringLiteral("city")] = loc.city;
        packet[QStringLiteral("country")] = loc.country;
        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);
        packet[QStringLiteral("org")] = loc.org;
        packet[QStringLiteral("bytesSent")] = static_cast<qint64>(0);
        packet[QStringLiteral("bytesReceived")] = static_cast<qint64>(0);

        activePackets.insert(key, packet);

        const QString asnLabel = (loc.asn > 0)
            ? QStringLiteral("AS%1 %2").arg(loc.asn).arg(loc.org)
            : QStringLiteral("Unknown ASN");

        qInfo().noquote() << QString("[eBPF:%1] %2 -> %3:%4 (%5, %6) [%7]")
            .arg(procName)
            .arg(evt.localPort)
            .arg(evt.remoteIp)
            .arg(evt.remotePort)
            .arg(loc.city.isEmpty() ? QStringLiteral("Unknown City") : loc.city)
            .arg(loc.country.isEmpty() ? QStringLiteral("??") : loc.country)
            .arg(asnLabel);

        emitConnectionOpen(packet);
    });

    // Reference captures remain valid for the entire app.exec() loop because all objects live on main().
    // Event: New outbound external connection detected via Netlink
    QObject::connect(&monitor, &ConnectionMonitor::outboundConnectionDetected,
                     [&geoResolver, &activePackets, &emitConnectionOpen](const HostConnection &conn) {
        const QString key = conn.key();
        if (auto it = activePackets.find(key); it != activePackets.end()) {
            // Enrich existing eBPF entry with smart /proc attribution & cmdline without duplicating open.
            it.value()[QStringLiteral("process")] = conn.processName;
            it.value()[QStringLiteral("rawProcess")] = conn.rawProcess;
            it.value()[QStringLiteral("cmdline")] = conn.cmdline;
            if (conn.pid > 0) {
                it.value()[QStringLiteral("pid")] = conn.pid;
            }
            it.value()[QStringLiteral("state")] = conn.state;
            it.value()[QStringLiteral("bytesSent")] = static_cast<qint64>(conn.bytesSent);
            it.value()[QStringLiteral("bytesReceived")] = static_cast<qint64>(conn.bytesReceived);
            return;
        }

        const GeoLocation loc = geoResolver.lookup(conn.remoteIp);

        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_open");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = key;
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

        activePackets.insert(key, packet);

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

        emitConnectionOpen(packet);
    });

    // Event: Batched real kernel byte counters and throughput rates for active sockets
    QObject::connect(&monitor, &ConnectionMonitor::trafficUpdated,
                     [&server, &activePackets](const QList<SocketTrafficSample> &samples) {
        if (samples.isEmpty()) {
            return;
        }

        // Keep replay counters fresh even while zero clients are connected.
        for (const SocketTrafficSample &sample : samples) {
            auto it = activePackets.find(sample.key);
            if (it != activePackets.end()) {
                it.value()[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
                it.value()[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
            }
        }

        const QList<quint64> clients = server.clientIds();
        if (clients.isEmpty()) {
            return;
        }

        const QString timestamp = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        QString fullPayload;
        bool fullBuilt = false;

        for (quint64 clientId : clients) {
            const ClientFilter filter = server.clientFilter(clientId);
            if (!filter.isActive()) {
                if (!fullBuilt) {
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
                    packet[QStringLiteral("timestamp")] = timestamp;
                    packet[QStringLiteral("samples")] = items;
                    fullPayload = QString::fromUtf8(QJsonDocument(packet).toJson(QJsonDocument::Compact));
                    fullBuilt = true;
                }
                server.sendToClient(clientId, fullPayload);
                continue;
            }

            QJsonArray filteredItems;
            for (const SocketTrafficSample &sample : samples) {
                if (filter.minBytesPerSec > 0.0 && sample.bytesPerSec < filter.minBytesPerSec) {
                    continue;
                }
                if (!filter.process.isEmpty()) {
                    const auto it = activePackets.constFind(sample.key);
                    if (it == activePackets.constEnd() ||
                        !TelemetryServer::matchesConnectionFilter(it.value(), filter)) {
                        continue;
                    }
                }
                QJsonObject entry;
                entry[QStringLiteral("key")] = sample.key;
                entry[QStringLiteral("bytesSent")] = static_cast<qint64>(sample.bytesSent);
                entry[QStringLiteral("bytesReceived")] = static_cast<qint64>(sample.bytesReceived);
                entry[QStringLiteral("bytesPerSec")] = sample.bytesPerSec;
                filteredItems.append(entry);
            }

            if (!filteredItems.isEmpty()) {
                QJsonObject packet;
                packet[QStringLiteral("type")] = QStringLiteral("traffic_update");
                packet[QStringLiteral("timestamp")] = timestamp;
                packet[QStringLiteral("samples")] = filteredItems;
                server.sendToClient(clientId, packet);
            }
        }
    });

    // Event: Connection terminated / closed
    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,
                     [&emitConnectionClose](const QString &connectionKey) {
        emitConnectionClose(connectionKey);
    });

    // 6. Periodic heartbeat (suppressed when no WebSocket or Unix socket clients are attached)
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

    // 7. Optional systemd watchdog timer when WatchdogSec is configured
    QTimer watchdogTimer;
    const int watchdogMs = SystemdNotifier::watchdogIntervalMs();
    if (watchdogMs > 0) {
        QObject::connect(&watchdogTimer, &QTimer::timeout, []() {
            SystemdNotifier::notifyWatchdog();
        });
        watchdogTimer.start(watchdogMs);
        qInfo() << "Systemd watchdog enabled with ping interval:" << watchdogMs << "ms";
    }

    // 8. Graceful shutdown on SIGINT / SIGTERM via Qt event loop
    std::unique_ptr<QSocketNotifier> signalNotifier;
    if (signalsInstalled) {
        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);
        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app,
                         [&app, &signalNotifier, &watchdogTimer, &heartbeatTimer, &ebpfMonitor, &monitor, &hostResolver, &staticServer, &server]() {
            signalNotifier->setEnabled(false);

            unsigned char sigByte = 0;
            while (::read(g_signalFds[1], &sigByte, sizeof(sigByte)) > 0) {
            }

            qInfo() << "Received signal" << static_cast<int>(sigByte)
                    << "- shutting down netmon-daemon-fc gracefully...";

            SystemdNotifier::notifyStopping();
            watchdogTimer.stop();
            heartbeatTimer.stop();
            ebpfMonitor.stop();
            monitor.stop();
            hostResolver.stop();
            staticServer.stop();
            server.stop();
            app.quit();
        });
    }

    hostResolver.start();
    monitor.start();
    if (!disableEbpf) {
        ebpfMonitor.start();
    } else {
        qInfo() << "EbpfMonitor disabled via --no-ebpf; using Netlink polling only.";
    }

    QString readyDetail = QStringLiteral("Listening on %1://0.0.0.0:%2").arg(server.wsScheme()).arg(wsPort);
    if (server.isLocalListening()) {
        readyDetail += QStringLiteral(" and unix://%1").arg(socketPath);
    }
    if (staticServer.isListening()) {
        readyDetail += QStringLiteral(" + %1://0.0.0.0:%2").arg(staticServer.scheme()).arg(httpPort);
    }
    readyDetail += ebpfMonitor.isRunning() ? QStringLiteral(" [eBPF]") : QStringLiteral(" [Netlink]");
    SystemdNotifier::notifyReady(readyDetail);

    return app.exec();
}
