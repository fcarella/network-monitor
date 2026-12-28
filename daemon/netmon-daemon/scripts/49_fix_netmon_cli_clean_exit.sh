#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "Updating src/cli/main.cpp for clean SIGINT/SIGTERM exit without QIODevice warnings..."

printf '%s\n' \
'/**' \
' * @file main.cpp' \
' * @brief Entry point for @c netmon-cli, connecting to @c netmon-daemon-fc over its' \
' *        Unix Domain Socket (@c /run/netmon/netmon.sock) for @c top, @c tail, @c snapshot,' \
' *        and @c status terminal workflows.' \
' */' \
'#include <QCommandLineOption>' \
'#include <QCommandLineParser>' \
'#include <QCoreApplication>' \
'#include <QDateTime>' \
'#include <QElapsedTimer>' \
'#include <QJsonDocument>' \
'#include <QJsonObject>' \
'#include <QLocalSocket>' \
'#include <QSocketNotifier>' \
'#include <QTextStream>' \
'#include <QTimer>' \
'' \
'#include <cerrno>' \
'#include <csignal>' \
'#include <cstdio>' \
'#include <memory>' \
'#include <sys/socket.h>' \
'#include <unistd.h>' \
'' \
'#include "CliTelemetryModel.h"' \
'' \
'namespace {' \
'' \
'int g_signalFds[2] = {-1, -1};' \
'' \
'struct SignalPipeGuard {' \
'    ~SignalPipeGuard()' \
'    {' \
'        if (g_signalFds[0] >= 0) { ::close(g_signalFds[0]); g_signalFds[0] = -1; }' \
'        if (g_signalFds[1] >= 0) { ::close(g_signalFds[1]); g_signalFds[1] = -1; }' \
'    }' \
'};' \
'' \
'void handleSignal(int sig)' \
'{' \
'    const int saved = errno;' \
'    if (g_signalFds[0] >= 0) {' \
'        const auto byte = static_cast<unsigned char>(sig);' \
'        if (::write(g_signalFds[0], &byte, sizeof(byte)) < 0) {' \
'        }' \
'    }' \
'    errno = saved;' \
'}' \
'' \
'bool installSignalHandlers()' \
'{' \
'    if (::socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, g_signalFds) != 0) {' \
'        return false;' \
'    }' \
'    struct sigaction sa{};' \
'    sa.sa_handler = handleSignal;' \
'    sigemptyset(&sa.sa_mask);' \
'    sa.sa_flags = SA_RESTART;' \
'    return ::sigaction(SIGINT, &sa, nullptr) == 0 && ::sigaction(SIGTERM, &sa, nullptr) == 0;' \
'}' \
'' \
'QString truncatePad(const QString &value, int width)' \
'{' \
'    if (value.size() <= width) {' \
'        return value.leftJustified(width, QLatin1Char('\'' '\''));' \
'    }' \
'    if (width <= 3) {' \
'        return value.left(width);' \
'    }' \
'    return value.left(width - 3) + QStringLiteral("...");' \
'}' \
'' \
'void renderTopScreen(const CliTelemetryModel &model, bool isTty, const QString &socketPath)' \
'{' \
'    QTextStream out(stdout);' \
'    if (isTty) {' \
'        out << "\033[H\033[2J\033[?25l";' \
'    } else {' \
'        out << "--------------------------------------------------------------------------------\n";' \
'    }' \
'' \
'    const CliHostInfo &host = model.host();' \
'    const QString hostLoc = host.isValid' \
'        ? QStringLiteral("%1, %2 (%3) [%4]")' \
'              .arg(host.city.isEmpty() ? QStringLiteral("Unknown") : host.city,' \
'                   host.country.isEmpty() ? QStringLiteral("??") : host.country,' \
'                   host.publicIp,' \
'                   CliTelemetryModel::formatAsnLabel(host.asn, host.org))' \
'        : QStringLiteral("resolving...");' \
'' \
'    out << QStringLiteral("NETMON TOP  %1  |  sock: %2\n")' \
'               .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss")), socketPath);' \
'    out << QStringLiteral("HOST: %1\n").arg(hostLoc);' \
'    out << QStringLiteral("ACTIVE SOCKETS: %1  |  RATE: %2  |  CUMULATIVE: %3\n\n")' \
'               .arg(model.activeSocketCount())' \
'               .arg(CliTelemetryModel::formatByteRate(model.totalBytesPerSec()),' \
'                    CliTelemetryModel::formatByteCount(static_cast<double>(model.totalBytes())));' \
'' \
'    QList<CliTopTalker> topProcs;' \
'    QList<CliTopTalker> topAsns;' \
'    model.computeTopTalkers(5, topProcs, topAsns);' \
'' \
'    out << "TOP PROCESSES:\n";' \
'    if (topProcs.isEmpty()) {' \
'        out << "  (no active outbound TCP sockets)\n";' \
'    } else {' \
'        for (const CliTopTalker &p : topProcs) {' \
'            out << QStringLiteral("  %1  %2  %3  %4%  (%5 sock)\n")' \
'                       .arg(truncatePad(p.label, 20),' \
'                            CliTelemetryModel::formatByteRate(p.bytesPerSec).rightJustified(11),' \
'                            CliTelemetryModel::formatByteCount(static_cast<double>(p.bytes)).rightJustified(10))' \
'                       .arg(p.share * 100.0, 5, '\''f'\'', 1)' \
'                       .arg(p.socketCount);' \
'        }' \
'    }' \
'' \
'    out << "\nACTIVE SOCKETS (PID / PROCESS / REMOTE / LOCATION / ASN / RATE / BYTES):\n";' \
'    const QList<CliSocketEntry> sockets = model.sortedSockets();' \
'    const qsizetype maxRows = qMin<qsizetype>(20, sockets.size());' \
'    for (qsizetype i = 0; i < maxRows; ++i) {' \
'        const CliSocketEntry &s = sockets.at(i);' \
'        const QString pidStr = s.pid > 0 ? QString::number(s.pid) : QStringLiteral("-");' \
'        QString endpoint = CliTelemetryModel::formatEndpoint(s.destIp, s.destPort);' \
'        if (const auto badge = CliTelemetryModel::classifyPort(s.destPort)) {' \
'            endpoint += QStringLiteral(" [%1]").arg(badge->tag);' \
'        }' \
'        const QString loc = QStringLiteral("%1, %2")' \
'            .arg(s.city.isEmpty() ? QStringLiteral("Unknown") : s.city,' \
'                 s.country.isEmpty() ? QStringLiteral("??") : s.country);' \
'        const QString asn = CliTelemetryModel::formatAsnLabel(s.asn, s.org);' \
'' \
'        out << QStringLiteral("%1 %2 %3 %4 %5 %6 %7\n")' \
'                   .arg(pidStr.rightJustified(7),' \
'                        truncatePad(s.process, 14),' \
'                        truncatePad(endpoint, 26),' \
'                        truncatePad(loc, 16),' \
'                        truncatePad(asn, 22),' \
'                        CliTelemetryModel::formatByteRate(s.bytesPerSec).rightJustified(11),' \
'                        CliTelemetryModel::formatByteCount(static_cast<double>(s.totalBytes())).rightJustified(10));' \
'    }' \
'' \
'    if (sockets.size() > maxRows) {' \
'        out << QStringLiteral("... and %1 more active socket(s)\n").arg(sockets.size() - maxRows);' \
'    }' \
'' \
'    out.flush();' \
'}' \
'' \
'void printUsage()' \
'{' \
'    QTextStream out(stdout);' \
'    out << "Usage: netmon-cli <command> [options]\n\n"' \
'        << "Commands:\n"' \
'        << "  top       Live terminal dashboard of processes, sockets, throughput, and ASNs\n"' \
'        << "  tail      Stream live connection_open events to stdout\n"' \
'        << "  snapshot  Output pre-aggregated TelemetryAiSnapshot JSON to stdout\n"' \
'        << "  status    Print a single-line status readout for bars (Waybar/tmux/i3)\n\n"' \
'        << "Options:\n"' \
'        << "  -s, --socket <path>     Unix Domain Socket path (default: $NETMON_SOCKET or /run/netmon/netmon.sock)\n"' \
'        << "  -i, --interval <ms>     Refresh interval for top mode in ms (default: 1000)\n"' \
'        << "  -p, --process <name>    Filter tail events by process substring (case-insensitive)\n"' \
'        << "      --closes            Include connection_close lines in tail mode\n"' \
'        << "      --json              Emit raw NDJSON (tail) or JSON (status)\n"' \
'        << "      --pretty            Pretty-print JSON output (snapshot / status --json)\n"' \
'        << "  -w, --wait <ms>         Collection window in ms for snapshot/status (default: 1100 / 300)\n"' \
'        << "  -h, --help              Show this help\n"' \
'        << "  -v, --version           Show version\n";' \
'    out.flush();' \
'}' \
'' \
'} // namespace' \
'' \
'int main(int argc, char *argv[])' \
'{' \
'    SignalPipeGuard signalPipeGuard;' \
'    const bool signalsInstalled = installSignalHandlers();' \
'' \
'    QCoreApplication app(argc, argv);' \
'    app.setApplicationName(QStringLiteral("netmon-cli"));' \
'    app.setApplicationVersion(QStringLiteral("0.6.0"));' \
'' \
'    const QString envSocket = qEnvironmentVariable("NETMON_SOCKET", QStringLiteral("/run/netmon/netmon.sock"));' \
'' \
'    QCommandLineParser parser;' \
'    parser.setApplicationDescription(QStringLiteral("Local Unix Domain Socket telemetry CLI for netmon-daemon-fc."));' \
'    const QCommandLineOption helpOpt = parser.addHelpOption();' \
'    const QCommandLineOption versionOpt = parser.addVersionOption();' \
'' \
'    const QCommandLineOption socketOpt(' \
'        {QStringLiteral("s"), QStringLiteral("socket")},' \
'        QStringLiteral("Unix Domain Socket path."), QStringLiteral("path"), envSocket);' \
'    const QCommandLineOption intervalOpt(' \
'        {QStringLiteral("i"), QStringLiteral("interval")},' \
'        QStringLiteral("Refresh interval in ms for top mode."), QStringLiteral("ms"), QStringLiteral("1000"));' \
'    const QCommandLineOption processOpt(' \
'        {QStringLiteral("p"), QStringLiteral("process")},' \
'        QStringLiteral("Filter tail output by process substring."), QStringLiteral("name"));' \
'    const QCommandLineOption closesOpt(' \
'        QStringLiteral("closes"), QStringLiteral("Include connection_close events in tail mode."));' \
'    const QCommandLineOption jsonOpt(' \
'        QStringLiteral("json"), QStringLiteral("Emit JSON output."));' \
'    const QCommandLineOption prettyOpt(' \
'        QStringLiteral("pretty"), QStringLiteral("Pretty-print JSON output."));' \
'    const QCommandLineOption waitOpt(' \
'        {QStringLiteral("w"), QStringLiteral("wait")},' \
'        QStringLiteral("Collection window in ms for snapshot/status."), QStringLiteral("ms"));' \
'' \
'    parser.addOption(socketOpt);' \
'    parser.addOption(intervalOpt);' \
'    parser.addOption(processOpt);' \
'    parser.addOption(closesOpt);' \
'    parser.addOption(jsonOpt);' \
'    parser.addOption(prettyOpt);' \
'    parser.addOption(waitOpt);' \
'    parser.addPositionalArgument(QStringLiteral("command"), QStringLiteral("top | tail | snapshot | status"));' \
'' \
'    if (!parser.parse(app.arguments())) {' \
'        QTextStream(stderr) << parser.errorText() << "\n";' \
'        return 1;' \
'    }' \
'    if (parser.isSet(helpOpt)) {' \
'        printUsage();' \
'        return 0;' \
'    }' \
'    if (parser.isSet(versionOpt)) {' \
'        parser.showVersion();' \
'    }' \
'' \
'    const QStringList posArgs = parser.positionalArguments();' \
'    if (posArgs.isEmpty()) {' \
'        printUsage();' \
'        return 1;' \
'    }' \
'' \
'    const QString cmd = posArgs.first().trimmed().toLower();' \
'    if (cmd != QLatin1String("top") && cmd != QLatin1String("tail") &&' \
'        cmd != QLatin1String("snapshot") && cmd != QLatin1String("status")) {' \
'        QTextStream(stderr) << "Unknown command: " << cmd << "\n";' \
'        printUsage();' \
'        return 1;' \
'    }' \
'' \
'    const QString socketPath = parser.value(socketOpt).trimmed();' \
'    const int refreshMs = qBound(200, parser.value(intervalOpt).toInt(), 60000);' \
'    const QString processFilter = parser.value(processOpt).trimmed();' \
'    const bool showCloses = parser.isSet(closesOpt);' \
'    const bool jsonMode = parser.isSet(jsonOpt);' \
'    const bool prettyJson = parser.isSet(prettyOpt);' \
'    const int defaultWaitMs = (cmd == QLatin1String("snapshot")) ? 1100 : 300;' \
'    const int waitMs = parser.isSet(waitOpt) ? qBound(50, parser.value(waitOpt).toInt(), 30000) : defaultWaitMs;' \
'' \
'    QLocalSocket socket;' \
'    socket.connectToServer(socketPath);' \
'    if (!socket.waitForConnected(2000)) {' \
'        QTextStream(stderr) << "Failed to connect to " << socketPath << ": "' \
'                            << socket.errorString() << "\n"' \
'                            << "Ensure netmon-daemon-fc is running (or pass --socket <path>).\n";' \
'        return 1;' \
'    }' \
'' \
'    const bool isTty = (::isatty(STDOUT_FILENO) == 1);' \
'    const auto restoreCursor = [&]() {' \
'        if (isTty && cmd == QLatin1String("top")) {' \
'            QTextStream(stdout) << "\033[?25h";' \
'            QTextStream(stdout).flush();' \
'        }' \
'    };' \
'' \
'    QElapsedTimer clock;' \
'    clock.start();' \
'' \
'    CliTelemetryModel model;' \
'    QByteArray readBuffer;' \
'    QTextStream out(stdout);' \
'    bool cleanExit = false;' \
'' \
'    const auto handleJsonLine = [&](const QByteArray &rawLine) {' \
'        const QJsonDocument doc = QJsonDocument::fromJson(rawLine);' \
'        if (!doc.isObject()) {' \
'            return;' \
'        }' \
'        const QJsonObject obj = doc.object();' \
'        model.applyMessage(obj, clock.elapsed());' \
'' \
'        if (cmd == QLatin1String("tail")) {' \
'            const QString type = obj.value(QStringLiteral("type")).toString();' \
'            if (!processFilter.isEmpty() && type == QLatin1String("connection_open")) {' \
'                const QString proc = obj.value(QStringLiteral("process")).toString();' \
'                if (!proc.contains(processFilter, Qt::CaseInsensitive)) {' \
'                    return;' \
'                }' \
'            }' \
'' \
'            if (jsonMode) {' \
'                if (type == QLatin1String("connection_open") ||' \
'                    (showCloses && type == QLatin1String("connection_close")) ||' \
'                    type == QLatin1String("host_info")) {' \
'                    out << QString::fromUtf8(rawLine) << "\n";' \
'                    out.flush();' \
'                }' \
'                return;' \
'            }' \
'' \
'            if (type == QLatin1String("connection_open")) {' \
'                out << CliTelemetryModel::formatTailLine(obj) << "\n";' \
'                out.flush();' \
'            } else if (showCloses && type == QLatin1String("connection_close")) {' \
'                out << QStringLiteral("%1 [CLOSE] %2\n")' \
'                           .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss")),' \
'                                obj.value(QStringLiteral("key")).toString());' \
'                out.flush();' \
'            }' \
'        }' \
'    };' \
'' \
'    const auto drainSocket = [&]() {' \
'        if (!socket.isOpen()) {' \
'            return;' \
'        }' \
'        const QByteArray chunk = socket.readAll();' \
'        if (chunk.isEmpty()) {' \
'            return;' \
'        }' \
'        readBuffer.append(chunk);' \
'        qsizetype newlineIdx = -1;' \
'        while ((newlineIdx = readBuffer.indexOf('\''\n'\'')) != -1) {' \
'            const QByteArray line = readBuffer.left(newlineIdx).trimmed();' \
'            readBuffer.remove(0, newlineIdx + 1);' \
'            if (!line.isEmpty()) {' \
'                handleJsonLine(line);' \
'            }' \
'        }' \
'    };' \
'' \
'    QObject::connect(&socket, &QLocalSocket::readyRead, &app, drainSocket);' \
'    QObject::connect(&socket, &QLocalSocket::disconnected, &app, [&]() {' \
'        drainSocket();' \
'        restoreCursor();' \
'        if (!cleanExit && (cmd == QLatin1String("top") || cmd == QLatin1String("tail"))) {' \
'            QTextStream(stderr) << "\nDisconnected from " << socketPath << ".\n";' \
'        }' \
'        app.quit();' \
'    });' \
'' \
'    std::unique_ptr<QSocketNotifier> signalNotifier;' \
'    if (signalsInstalled) {' \
'        signalNotifier = std::make_unique<QSocketNotifier>(g_signalFds[1], QSocketNotifier::Read, &app);' \
'        QObject::connect(signalNotifier.get(), &QSocketNotifier::activated, &app, [&]() {' \
'            signalNotifier->setEnabled(false);' \
'            cleanExit = true;' \
'            unsigned char b = 0;' \
'            while (::read(g_signalFds[1], &b, sizeof(b)) > 0) {' \
'            }' \
'            restoreCursor();' \
'            if (isTty && (cmd == QLatin1String("top") || cmd == QLatin1String("tail"))) {' \
'                out << "\n";' \
'                out.flush();' \
'            }' \
'            socket.blockSignals(true);' \
'            socket.abort();' \
'            app.quit();' \
'        });' \
'    }' \
'' \
'    QTimer topTimer;' \
'    if (cmd == QLatin1String("top")) {' \
'        QObject::connect(&topTimer, &QTimer::timeout, &app, [&]() {' \
'            model.expireStaleRates(clock.elapsed());' \
'            renderTopScreen(model, isTty, socketPath);' \
'        });' \
'        topTimer.start(refreshMs);' \
'        QTimer::singleShot(150, &app, [&]() {' \
'            renderTopScreen(model, isTty, socketPath);' \
'        });' \
'    } else if (cmd == QLatin1String("snapshot") || cmd == QLatin1String("status")) {' \
'        QTimer::singleShot(waitMs, &app, [&]() {' \
'            drainSocket();' \
'            model.expireStaleRates(clock.elapsed());' \
'' \
'            if (cmd == QLatin1String("snapshot")) {' \
'                const QJsonObject snap = model.buildAiSnapshot();' \
'                const QByteArray bytes = QJsonDocument(snap).toJson(' \
'                    prettyJson ? QJsonDocument::Indented : QJsonDocument::Compact);' \
'                out << QString::fromUtf8(bytes) << "\n";' \
'            } else {' \
'                const CliHostInfo &host = model.host();' \
'                const QString hostStr = host.isValid' \
'                    ? QStringLiteral("%1, %2")' \
'                          .arg(host.city.isEmpty() ? QStringLiteral("Unknown") : host.city,' \
'                               host.country.isEmpty() ? QStringLiteral("??") : host.country)' \
'                    : QStringLiteral("Unknown");' \
'                if (jsonMode) {' \
'                    QJsonObject st;' \
'                    st[QStringLiteral("activeSockets")] = model.activeSocketCount();' \
'                    st[QStringLiteral("bytesPerSec")] = model.totalBytesPerSec();' \
'                    st[QStringLiteral("rate")] = CliTelemetryModel::formatByteRate(model.totalBytesPerSec());' \
'                    st[QStringLiteral("host")] = hostStr;' \
'                    const QByteArray bytes = QJsonDocument(st).toJson(' \
'                        prettyJson ? QJsonDocument::Indented : QJsonDocument::Compact);' \
'                    out << QString::fromUtf8(bytes) << "\n";' \
'                } else {' \
'                    out << QStringLiteral("NETMON | %1 sockets | %2 | %3\n")' \
'                               .arg(model.activeSocketCount())' \
'                               .arg(CliTelemetryModel::formatByteRate(model.totalBytesPerSec()), hostStr);' \
'                }' \
'            }' \
'            out.flush();' \
'            cleanExit = true;' \
'            socket.blockSignals(true);' \
'            socket.disconnectFromServer();' \
'            app.quit();' \
'        });' \
'    }' \
'' \
'    // Drain any bytes already queued immediately after connectToServer.' \
'    drainSocket();' \
'    return app.exec();' \
'}' \
> "${DAEMON_DIR}/src/cli/main.cpp"

echo "Done updating src/cli/main.cpp."