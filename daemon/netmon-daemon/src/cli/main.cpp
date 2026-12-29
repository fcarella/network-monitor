/**
 * @file main.cpp
 * @brief Entry point for @c netmon-cli, connecting to @c netmon-daemon-fc over its
 *        Unix Domain Socket (@c /run/netmon/netmon.sock) for @c top, @c tail, @c snapshot,
 *        and @c status terminal workflows.
 */
#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QCoreApplication>
#include <QDateTime>
#include <QElapsedTimer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QSocketNotifier>
#include <QTextStream>
#include <QTimer>

#include <cerrno>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <memory>
#include <sys/socket.h>
#include <unistd.h>

#include "CliTelemetryModel.h"

namespace {

int g_signalFds[2] = {-1, -1};

struct SignalPipeGuard {
    ~SignalPipeGuard()
    {
        if (g_signalFds[0] >= 0) { ::close(g_signalFds[0]); g_signalFds[0] = -1; }
        if (g_signalFds[1] >= 0) { ::close(g_signalFds[1]); g_signalFds[1] = -1; }
    }
};

void handleSignal(int sig)
{
    const int saved = errno;
    if (g_signalFds[0] >= 0) {
        const auto byte = static_cast<unsigned char>(sig);
        if (::write(g_signalFds[0], &byte, sizeof(byte)) < 0) {
        }
    }
    errno = saved;
}

bool installSignalHandlers()
{
    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, g_signalFds) != 0) {
        return false;
    }
    struct sigaction sa{};
    sa.sa_handler = handleSignal;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    return ::sigaction(SIGINT, &sa, nullptr) == 0 && ::sigaction(SIGTERM, &sa, nullptr) == 0;
}

QString truncatePad(const QString &value, int width)
{
    if (value.size() <= width) {
        return value.leftJustified(width, QLatin1Char(' '));
    }
    if (width <= 3) {
        return value.left(width);
    }
    return value.left(width - 3) + QStringLiteral("...");
}

void renderTopScreen(const CliTelemetryModel &model, bool isTty, const QString &socketPath)
{
    QTextStream out(stdout);
    if (isTty) {
        out << "\033[H\033[2J\033[?25l";
    } else {
        out << "--------------------------------------------------------------------------------\n";
    }

    const CliHostInfo &host = model.host();
    const QString hostLoc = host.isValid
        ? QStringLiteral("%1, %2 (%3) [%4]")
              .arg(host.city.isEmpty() ? QStringLiteral("Unknown") : host.city,
                   host.country.isEmpty() ? QStringLiteral("??") : host.country,
                   host.publicIp,
                   CliTelemetryModel::formatAsnLabel(host.asn, host.org))
        : QStringLiteral("resolving...");

    out << QStringLiteral("NETMON TOP  %1  |  sock: %2\n")
               .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss")), socketPath);
    out << QStringLiteral("HOST: %1\n").arg(hostLoc);
    out << QStringLiteral("ACTIVE SOCKETS: %1  |  RATE: %2  |  CUMULATIVE: %3\n\n")
               .arg(model.activeSocketCount())
               .arg(CliTelemetryModel::formatByteRate(model.totalBytesPerSec()),
                    CliTelemetryModel::formatByteCount(static_cast<double>(model.totalBytes())));

    QList<CliTopTalker> topProcs;
    QList<CliTopTalker> topAsns;
    model.computeTopTalkers(5, topProcs, topAsns);

    out << "TOP PROCESSES:\n";
    if (topProcs.isEmpty()) {
        out << "  (no active outbound TCP sockets)\n";
    } else {
        for (const CliTopTalker &p : topProcs) {
            out << QStringLiteral("  %1  %2  %3  %4%  (%5 sock)\n")
                       .arg(truncatePad(p.label, 20),
                            CliTelemetryModel::formatByteRate(p.bytesPerSec).rightJustified(11),
                            CliTelemetryModel::formatByteCount(static_cast<double>(p.bytes)).rightJustified(10))
                       .arg(p.share * 100.0, 5, 'f', 1)
                       .arg(p.socketCount);
        }
    }

    out << "\nACTIVE SOCKETS (PID / PROCESS / REMOTE / LOCATION / ASN / RATE / BYTES):\n";
    const QList<CliSocketEntry> sockets = model.sortedSockets();
    const qsizetype maxRows = qMin<qsizetype>(20, sockets.size());
    for (qsizetype i = 0; i < maxRows; ++i) {
        const CliSocketEntry &s = sockets.at(i);
        const QString pidStr = s.pid > 0 ? QString::number(s.pid) : QStringLiteral("-");
        QString endpoint = CliTelemetryModel::formatEndpoint(s.destIp, s.destPort);
        if (const auto badge = CliTelemetryModel::classifyPort(s.destPort)) {
            endpoint += QStringLiteral(" [%1]").arg(badge->tag);
        }
        const QString loc = QStringLiteral("%1, %2")
            .arg(s.city.isEmpty() ? QStringLiteral("Unknown") : s.city,
                 s.country.isEmpty() ? QStringLiteral("??") : s.country);
        const QString asn = CliTelemetryModel::formatAsnLabel(s.asn, s.org);

        out << QStringLiteral("%1 %2 %3 %4 %5 %6 %7\n")
                   .arg(pidStr.rightJustified(7),
                        truncatePad(s.process, 14),
                        truncatePad(endpoint, 26),
                        truncatePad(loc, 16),
                        truncatePad(asn, 22),
                        CliTelemetryModel::formatByteRate(s.bytesPerSec).rightJustified(11),
                        CliTelemetryModel::formatByteCount(static_cast<double>(s.totalBytes())).rightJustified(10));
    }

    if (sockets.size() > maxRows) {
        out << QStringLiteral("... and %1 more active socket(s)\n").arg(sockets.size() - maxRows);
    }

    out.flush();
}

void printUsage()
{
    QTextStream out(stdout);
    out << "Usage: netmon-cli <command> [options]\n\n"
        << "Commands:\n"
        << "  top                Live terminal dashboard of processes, sockets, throughput, and ASNs\n"
        << "  tail               Stream live connection_open events to stdout\n"
        << "  snapshot           Output pre-aggregated TelemetryAiSnapshot JSON to stdout\n"
        << "  status             Print a single-line status readout for bars (Waybar/tmux/i3)\n"
        << "  daemon-status      Query live daemon status, client counts, and scan interval\n"
        << "  set-interval <ms>  Update daemon socket scan interval (100-60000 ms)\n"
        << "  probe-origin       Trigger an immediate host egress IP/GeoIP refresh\n\n"
        << "Options:\n"
        << "  -s, --socket <path>     Unix Domain Socket path (default: $NETMON_SOCKET or /run/netmon/netmon.sock)\n"
        << "  -i, --interval <ms>     Refresh interval for top mode in ms (default: 1000)\n"
        << "  -p, --process <name>    Filter events server-side by process substring (case-insensitive)\n"
        << "  -m, --min-rate <B/s>    Filter traffic_update samples server-side by minimum bytes/sec\n"
        << "      --closes            Include connection_close lines in tail mode\n"
        << "      --json              Emit JSON output (tail NDJSON, status, daemon-status, control acks)\n"
        << "      --pretty            Pretty-print JSON output\n"
        << "  -w, --wait <ms>         Collection window in ms for snapshot/status (default: 1100 / 300)\n"
        << "  -h, --help              Show this help\n"
        << "  -v, --version           Show version\n";
    out.flush();
}

} // namespace

int main(int argc, char *argv[])
{
    SignalPipeGuard signalPipeGuard;
    const bool signalsInstalled = installSignalHandlers();

    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-cli"));
    app.setApplicationVersion(QStringLiteral("0.7.0"));

    const QString envSocket = qEnvironmentVariable("NETMON_SOCKET", QStringLiteral("/run/netmon/netmon.sock"));

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Local Unix Domain Socket telemetry CLI for netmon-daemon-fc."));
    const QCommandLineOption helpOpt = parser.addHelpOption();
    const QCommandLineOption versionOpt = parser.addVersionOption();

    const QCommandLineOption socketOpt(
        {QStringLiteral("s"), QStringLiteral("socket")},
        QStringLiteral("Unix Domain Socket path."), QStringLiteral("path"), envSocket);
    const QCommandLineOption intervalOpt(
        {QStringLiteral("i"), QStringLiteral("interval")},
        QStringLiteral("Refresh interval in ms for top mode."), QStringLiteral("ms"), QStringLiteral("1000"));
    const QCommandLineOption processOpt(
        {QStringLiteral("p"), QStringLiteral("process")},
        QStringLiteral("Filter tail output by process substring."), QStringLiteral("name"));
    const QCommandLineOption minRateOpt(
        {QStringLiteral("m"), QStringLiteral("min-rate")},
        QStringLiteral("Filter traffic_update samples by minimum bytes/sec."), QStringLiteral("B/s"));
    const QCommandLineOption closesOpt(
        QStringLiteral("closes"), QStringLiteral("Include connection_close events in tail mode."));
    const QCommandLineOption jsonOpt(
        QStringLiteral("json"), QStringLiteral("Emit JSON output."));
    const QCommandLineOption prettyOpt(
        QStringLiteral("pretty"), QStringLiteral("Pretty-print JSON output."));
    const QCommandLineOption waitOpt(
        {QStringLiteral("w"), QStringLiteral("wait")},
        QStringLiteral("Collection window in ms for snapshot/status."), QStringLiteral("ms"));

    parser.addOption(socketOpt);
    parser.addOption(intervalOpt);
    parser.addOption(processOpt);
    parser.addOption(minRateOpt);
    parser.addOption(closesOpt);
    parser.addOption(jsonOpt);
    parser.addOption(prettyOpt);
    parser.addOption(waitOpt);
    parser.addPositionalArgument(
        QStringLiteral("command"),
        QStringLiteral("top | tail | snapshot | status | daemon-status | set-interval | probe-origin"));
    parser.addPositionalArgument(QStringLiteral("value"), QStringLiteral("Optional argument (e.g. scan interval ms)"), QStringLiteral("[value]"));

    if (!parser.parse(app.arguments())) {
        QTextStream(stderr) << parser.errorText() << "\n";
        return 1;
    }
    if (parser.isSet(helpOpt)) {
        printUsage();
        return 0;
    }
    if (parser.isSet(versionOpt)) {
        parser.showVersion();
    }

    const QStringList posArgs = parser.positionalArguments();
    if (posArgs.isEmpty()) {
        printUsage();
        return 1;
    }

    const QString cmd = posArgs.first().trimmed().toLower();
    if (cmd != QLatin1String("top") && cmd != QLatin1String("tail") &&
        cmd != QLatin1String("snapshot") && cmd != QLatin1String("status") &&
        cmd != QLatin1String("daemon-status") && cmd != QLatin1String("set-interval") &&
        cmd != QLatin1String("probe-origin")) {
        QTextStream(stderr) << "Unknown command: " << cmd << "\n";
        printUsage();
        return 1;
    }

    const bool isControlCmd = (cmd == QLatin1String("daemon-status") ||
                               cmd == QLatin1String("set-interval") ||
                               cmd == QLatin1String("probe-origin"));

    int targetIntervalMs = 0;
    if (cmd == QLatin1String("set-interval")) {
        bool okInterval = false;
        if (posArgs.size() < 2) {
            QTextStream(stderr) << "Usage: netmon-cli set-interval <100-60000>\n";
            return 1;
        }
        targetIntervalMs = posArgs.at(1).toInt(&okInterval);
        if (!okInterval || targetIntervalMs < 100 || targetIntervalMs > 60000) {
            QTextStream(stderr) << "Invalid scan interval: " << posArgs.at(1)
                                << " (expected 100-60000 ms)\n";
            return 1;
        }
    }

    const QString socketPath = parser.value(socketOpt).trimmed();
    const int refreshMs = qBound(200, parser.value(intervalOpt).toInt(), 60000);
    const QString processFilter = parser.value(processOpt).trimmed();
    double minRate = 0.0;
    if (parser.isSet(minRateOpt)) {
        bool okRate = false;
        minRate = parser.value(minRateOpt).toDouble(&okRate);
        if (!okRate || !std::isfinite(minRate) || minRate < 0.0) {
            QTextStream(stderr) << "Invalid --min-rate value: " << parser.value(minRateOpt)
                                << " (expected non-negative number)\n";
            return 1;
        }
    }
    const bool showCloses = parser.isSet(closesOpt);
    const bool prettyJson = parser.isSet(prettyOpt);
    const bool jsonMode = parser.isSet(jsonOpt) || (prettyJson && cmd != QLatin1String("tail"));
    const int defaultWaitMs = (cmd == QLatin1String("snapshot")) ? 1100 : 300;
    const int waitMs = parser.isSet(waitOpt) ? qBound(50, parser.value(waitOpt).toInt(), 30000) : defaultWaitMs;

    QLocalSocket socket;
    socket.connectToServer(socketPath);
    if (!socket.waitForConnected(2000)) {
        QTextStream(stderr) << "Failed to connect to " << socketPath << ": "
                            << socket.errorString() << "\n"
                            << "Ensure netmon-daemon-fc is running (or pass --socket <path>).\n";
        return 1;
    }

    const bool isTty = (::isatty(STDOUT_FILENO) == 1);
    const auto restoreCursor = [&]() {
        if (isTty && cmd == QLatin1String("top")) {
            QTextStream(stdout) << "\033[?25h";
            QTextStream(stdout).flush();
        }
    };

    QElapsedTimer clock;
    clock.start();

    CliTelemetryModel model;
    QByteArray readBuffer;
    QTextStream out(stdout);
    bool cleanExit = false;
    constexpr int kControlRequestId = 1;

    const auto sendJsonCommand = [&](const QJsonObject &reqObj) {
        QByteArray payload = QJsonDocument(reqObj).toJson(QJsonDocument::Compact);
        payload.append('\n');
        socket.write(payload);
        socket.flush();
    };

    const auto handleJsonLine = [&](const QByteArray &rawLine) {
        const QJsonDocument doc = QJsonDocument::fromJson(rawLine);
        if (!doc.isObject()) {
            return;
        }
        const QJsonObject obj = doc.object();
        const QString type = obj.value(QStringLiteral("type")).toString();

        if (type == QLatin1String("command_ack") || type == QLatin1String("command_error")) {
            const bool ok = (type == QLatin1String("command_ack"));
            if (isControlCmd && obj.value(QStringLiteral("requestId")).toInt(-1) == kControlRequestId) {
                if (!ok) {
                    const QString errMsg = obj.value(QStringLiteral("error")).toString(QStringLiteral("Unknown error"));
                    QTextStream(stderr) << "Command failed: " << errMsg << "\n";
                    cleanExit = true;
                    socket.blockSignals(true);
                    socket.disconnectFromServer();
                    app.exit(1);
                    return;
                }
                const QJsonObject res = obj.value(QStringLiteral("result")).toObject();
                if (jsonMode) {
                    const QByteArray bytes = QJsonDocument(res).toJson(
                        prettyJson ? QJsonDocument::Indented : QJsonDocument::Compact);
                    out << QString::fromUtf8(bytes) << "\n";
                } else if (cmd == QLatin1String("daemon-status")) {
                    const QJsonObject clients = res.value(QStringLiteral("clients")).toObject();
                    const bool localUp = res.value(QStringLiteral("localListening")).toBool();
                    out << QStringLiteral("Daemon v%1 | ws: %2 | sock: %3 (%4)\n")
                               .arg(res.value(QStringLiteral("version")).toString(),
                                    QString::number(res.value(QStringLiteral("port")).toInt()),
                                    res.value(QStringLiteral("localSocketPath")).toString(),
                                    localUp ? QStringLiteral("listening") : QStringLiteral("disabled"));
                    const bool ebpfActive = res.value(QStringLiteral("ebpfActive")).toBool();
                    out << QStringLiteral("Scan interval: %1 ms | Active sockets: %2 | Capture: %3\n")
                               .arg(res.value(QStringLiteral("scanIntervalMs")).toInt())
                               .arg(res.value(QStringLiteral("activeSockets")).toInt())
                               .arg(ebpfActive ? QStringLiteral("eBPF + Netlink") : QStringLiteral("Netlink only"));
                    out << QStringLiteral("Clients: %1 total (%2 ws, %3 local)\n")
                               .arg(clients.value(QStringLiteral("total")).toInt())
                               .arg(clients.value(QStringLiteral("webSocket")).toInt())
                               .arg(clients.value(QStringLiteral("local")).toInt());
                } else if (cmd == QLatin1String("set-interval")) {
                    out << QStringLiteral("Scan interval updated to %1 ms.\n")
                               .arg(res.value(QStringLiteral("scanIntervalMs")).toInt());
                } else if (cmd == QLatin1String("probe-origin")) {
                    out << "Host origin probe triggered.\n";
                }
                out.flush();
                cleanExit = true;
                socket.blockSignals(true);
                socket.disconnectFromServer();
                app.exit(0);
                return;
            }
            if (!ok) {
                QTextStream(stderr) << "Filter error: " << obj.value(QStringLiteral("error")).toString() << "\n";
            }
            return;
        }

        model.applyMessage(obj, clock.elapsed());

        if (cmd == QLatin1String("tail")) {
            if (!processFilter.isEmpty() && type == QLatin1String("connection_open")) {
                const QString proc = obj.value(QStringLiteral("process")).toString();
                if (!proc.contains(processFilter, Qt::CaseInsensitive)) {
                    return;
                }
            }

            if (jsonMode) {
                if (type == QLatin1String("connection_open") ||
                    (showCloses && type == QLatin1String("connection_close")) ||
                    type == QLatin1String("host_info")) {
                    out << QString::fromUtf8(rawLine) << "\n";
                    out.flush();
                }
                return;
            }

            if (type == QLatin1String("connection_open")) {
                out << CliTelemetryModel::formatTailLine(obj) << "\n";
                out.flush();
            } else if (showCloses && type == QLatin1String("connection_close")) {
                out << QStringLiteral("%1 [CLOSE] %2\n")
                           .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss")),
                                obj.value(QStringLiteral("key")).toString());
                out.flush();
            }
        }
    };

    const auto drainSocket = [&]() {
        if (!socket.isOpen()) {
            return;
        }
        const QByteArray chunk = socket.readAll();
        if (chunk.isEmpty()) {
            return;
        }
        readBuffer.append(chunk);
        qsizetype newlineIdx = -1;
        while ((newlineIdx = readBuffer.indexOf('\n')) != -1) {
            const QByteArray line = readBuffer.left(newlineIdx).trimmed();
            readBuffer.remove(0, newlineIdx + 1);
            if (!line.isEmpty()) {
                handleJsonLine(line);
            }
        }
    };

    QObject::connect(&socket, &QLocalSocket::readyRead, &app, drainSocket);
    QObject::connect(&socket, &QLocalSocket::disconnected, &app, [&]() {
        drainSocket();
        restoreCursor();
        if (!cleanExit && (cmd == QLatin1String("top") || cmd == QLatin1String("tail"))) {
            QTextStream(stderr) << "\nDisconnected from " << socketPath << ".\n";
        }
        app.quit();
    });

    std::unique_ptr<QSocketNotifier> signalNotifier;
    if (signalsInstalled) {
        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);
        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app, [&]() {
            signalNotifier->setEnabled(false);
            cleanExit = true;
            unsigned char b = 0;
            while (::read(g_signalFds[1], &b, sizeof(b)) > 0) {
            }
            restoreCursor();
            if (isTty && (cmd == QLatin1String("top") || cmd == QLatin1String("tail"))) {
                out << "\n";
                out.flush();
            }
            socket.blockSignals(true);
            socket.abort();
            app.quit();
        });
    }

    QTimer topTimer;
    if (isControlCmd) {
        QJsonObject req;
        req[QStringLiteral("requestId")] = kControlRequestId;
        if (cmd == QLatin1String("daemon-status")) {
            req[QStringLiteral("cmd")] = QStringLiteral("get_status");
        } else if (cmd == QLatin1String("set-interval")) {
            req[QStringLiteral("cmd")] = QStringLiteral("set_interval");
            QJsonObject params;
            params[QStringLiteral("scanIntervalMs")] = targetIntervalMs;
            req[QStringLiteral("params")] = params;
        } else if (cmd == QLatin1String("probe-origin")) {
            req[QStringLiteral("cmd")] = QStringLiteral("probe_origin");
        }
        sendJsonCommand(req);

        QTimer::singleShot(2000, &app, [&]() {
            if (!cleanExit) {
                QTextStream(stderr) << "Timed out waiting for daemon response.\n";
                cleanExit = true;
                socket.blockSignals(true);
                socket.abort();
                app.exit(1);
            }
        });
    } else if (!processFilter.isEmpty() || minRate > 0.0) {
        QJsonObject params;
        if (!processFilter.isEmpty()) {
            params[QStringLiteral("process")] = processFilter;
        }
        if (minRate > 0.0) {
            params[QStringLiteral("minBytesPerSec")] = minRate;
        }
        params[QStringLiteral("replay")] = false;
        QJsonObject req;
        req[QStringLiteral("cmd")] = QStringLiteral("set_filter");
        req[QStringLiteral("requestId")] = kControlRequestId;
        req[QStringLiteral("params")] = params;
        sendJsonCommand(req);
    }

    if (cmd == QLatin1String("top")) {
        QObject::connect(&topTimer, &QTimer::timeout, &app, [&]() {
            model.expireStaleRates(clock.elapsed());
            renderTopScreen(model, isTty, socketPath);
        });
        topTimer.start(refreshMs);
        QTimer::singleShot(150, &app, [&]() {
            renderTopScreen(model, isTty, socketPath);
        });
    } else if (cmd == QLatin1String("snapshot") || cmd == QLatin1String("status")) {
        QTimer::singleShot(waitMs, &app, [&]() {
            drainSocket();
            model.expireStaleRates(clock.elapsed());

            if (cmd == QLatin1String("snapshot")) {
                const QJsonObject snap = model.buildAiSnapshot();
                const QByteArray bytes = QJsonDocument(snap).toJson(
                    prettyJson ? QJsonDocument::Indented : QJsonDocument::Compact);
                out << QString::fromUtf8(bytes) << "\n";
            } else {
                const CliHostInfo &host = model.host();
                const QString hostStr = host.isValid
                    ? QStringLiteral("%1, %2")
                          .arg(host.city.isEmpty() ? QStringLiteral("Unknown") : host.city,
                               host.country.isEmpty() ? QStringLiteral("??") : host.country)
                    : QStringLiteral("Unknown");
                if (jsonMode) {
                    QJsonObject st;
                    st[QStringLiteral("activeSockets")] = model.activeSocketCount();
                    st[QStringLiteral("bytesPerSec")] = model.totalBytesPerSec();
                    st[QStringLiteral("rate")] = CliTelemetryModel::formatByteRate(model.totalBytesPerSec());
                    st[QStringLiteral("host")] = hostStr;
                    const QByteArray bytes = QJsonDocument(st).toJson(
                        prettyJson ? QJsonDocument::Indented : QJsonDocument::Compact);
                    out << QString::fromUtf8(bytes) << "\n";
                } else {
                    out << QStringLiteral("NETMON | %1 sockets | %2 | %3\n")
                               .arg(model.activeSocketCount())
                               .arg(CliTelemetryModel::formatByteRate(model.totalBytesPerSec()), hostStr);
                }
            }
            out.flush();
            cleanExit = true;
            socket.blockSignals(true);
            socket.disconnectFromServer();
            app.quit();
        });
    }

    // Drain any bytes already queued immediately after connectToServer.
    drainSocket();
    return app.exec();
}
