#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
SRC_DIR="${DAEMON_DIR}/src"

if [[ ! -d "${SRC_DIR}" ]]; then
    echo "Error: source directory not found: ${SRC_DIR}" >&2
    exit 1
fi

echo "Updating documentation in ${SRC_DIR}..."

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/GeoResolver.h
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/GeoResolver.h"
/**
 * @file GeoResolver.h
 * @brief Memory-mapped MaxMind GeoIP (City) and ASN/Organization lookup wrapper.
 */
#pragma once

#include <QString>
#include <QtGlobal>
#include <string>
#include <maxminddb.h>

/**
 * @brief Resolved geographic coordinates and autonomous system metadata for an IP address.
 */
struct GeoLocation {
    double latitude{0.0};
    double longitude{0.0};
    QString city;
    QString country;
    quint32 asn{0};
    QString org;
    bool isValid{false}; ///< True when latitude or longitude resolved to a non-zero coordinate.
};

/**
 * @brief RAII memory-mapped GeoIP + ASN lookup engine wrapping @c libmaxminddb.
 *
 * Exclusively owns the underlying @c MMDB_s handles for its lifetime (copying and moving
 * are disabled to prevent double @c MMDB_close()). City and ASN databases load and degrade
 * independently.
 */
class GeoResolver
{
public:
    /**
     * @brief Opens and memory-maps the MaxMind City and ASN databases.
     * @param cityDbPath Filesystem path to @c GeoLite2-City.mmdb.
     * @param asnDbPath  Filesystem path to @c GeoLite2-ASN.mmdb.
     *
     * Missing or unreadable files log warnings and leave only the corresponding flag false.
     */
    explicit GeoResolver(
        const std::string &cityDbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb",
        const std::string &asnDbPath  = "/usr/share/GeoIP/GeoLite2-ASN.mmdb"
    );
    ~GeoResolver();

    // Enforce unique ownership of MMDB_s handles (prevents double MMDB_close)
    GeoResolver(const GeoResolver &) = delete;
    GeoResolver &operator=(const GeoResolver &) = delete;
    GeoResolver(GeoResolver &&) = delete;
    GeoResolver &operator=(GeoResolver &&) = delete;

    /** @brief Returns true if the City database was opened successfully (independent of ASN). */
    [[nodiscard]] bool isLoaded() const noexcept { return m_isCityLoaded; }
    /** @brief Returns true if the ASN database was opened successfully. */
    [[nodiscard]] bool isAsnLoaded() const noexcept { return m_isAsnLoaded; }

    /**
     * @brief Resolves an IPv4/IPv6 string to geographic coordinates and ASN/org info.
     * @note Read-only against immutable mmap'd databases; safe for concurrent lookups after
     *       construction, though the daemon currently invokes it on the Qt main thread.
     */
    [[nodiscard]] GeoLocation lookup(const QString &ipAddress) const;

private:
    MMDB_s m_cityMmdb{};
    MMDB_s m_asnMmdb{};
    bool m_isCityLoaded{false};
    bool m_isAsnLoaded{false};
};
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/GeoResolver.cpp
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/GeoResolver.cpp"
/**
 * @file GeoResolver.cpp
 * @brief Implementation of GeoResolver. See GeoResolver.h for API and ownership contracts.
 */
#include "GeoResolver.h"

#include <QDebug>
#include <QByteArray>

GeoResolver::GeoResolver(const std::string &cityDbPath, const std::string &asnDbPath)
{
    // MMDB_MODE_MMAP keeps the mapped file open until MMDB_close(); replacing .mmdb files
    // atomically on disk will not affect active lookups, but reopening is needed to reload.
    const int cityStatus = MMDB_open(cityDbPath.c_str(), MMDB_MODE_MMAP, &m_cityMmdb);
    if (cityStatus != MMDB_SUCCESS) {
        qWarning() << "Failed to open MaxMind City database at"
                   << QString::fromStdString(cityDbPath)
                   << ":" << MMDB_strerror(cityStatus);
    } else {
        m_isCityLoaded = true;
        qInfo() << "MaxMind City DB loaded:" << QString::fromStdString(cityDbPath);
    }

    const int asnStatus = MMDB_open(asnDbPath.c_str(), MMDB_MODE_MMAP, &m_asnMmdb);
    if (asnStatus != MMDB_SUCCESS) {
        qWarning() << "Failed to open MaxMind ASN database at"
                   << QString::fromStdString(asnDbPath)
                   << ":" << MMDB_strerror(asnStatus);
    } else {
        m_isAsnLoaded = true;
        qInfo() << "MaxMind ASN DB loaded:" << QString::fromStdString(asnDbPath);
    }
}

GeoResolver::~GeoResolver()
{
    if (m_isCityLoaded) {
        MMDB_close(&m_cityMmdb);
        m_isCityLoaded = false;
    }

    if (m_isAsnLoaded) {
        MMDB_close(&m_asnMmdb);
        m_isAsnLoaded = false;
    }
}

GeoLocation GeoResolver::lookup(const QString &ipAddress) const
{
    GeoLocation loc;
    if ((!m_isCityLoaded && !m_isAsnLoaded) || ipAddress.isEmpty()) {
        return loc;
    }

    const QByteArray ipUtf8 = ipAddress.trimmed().toUtf8();
    int gaiError = 0;
    int mmdbError = 0;
    MMDB_entry_data_s entryData{};

    // 1. City / Coordinates Lookup
    // libmaxminddb's C signature takes a non-const MMDB_s*, but lookups do not mutate handle state.
    if (m_isCityLoaded) {
        MMDB_lookup_result_s cityResult = MMDB_lookup_string(
            const_cast<MMDB_s *>(&m_cityMmdb),
            ipUtf8.constData(),
            &gaiError,
            &mmdbError
        );

        if (gaiError == 0 && mmdbError == MMDB_SUCCESS && cityResult.found_entry) {
            if (MMDB_get_value(&cityResult.entry, &entryData, "location", "latitude", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
                loc.latitude = entryData.double_value;
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "location", "longitude", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
                loc.longitude = entryData.double_value;
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "city", "names", "en", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.city = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "country", "iso_code", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.country = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }

            // Treat (0, 0) as unset/invalid so unmapped entries are not plotted at Null Island.
            loc.isValid = (loc.latitude != 0.0 || loc.longitude != 0.0);
        }
    }

    // 2. ASN / Organization Lookup
    if (m_isAsnLoaded) {
        gaiError = 0;
        mmdbError = 0;

        MMDB_lookup_result_s asnResult = MMDB_lookup_string(
            const_cast<MMDB_s *>(&m_asnMmdb),
            ipUtf8.constData(),
            &gaiError,
            &mmdbError
        );

        if (gaiError == 0 && mmdbError == MMDB_SUCCESS && asnResult.found_entry) {
            if (MMDB_get_value(&asnResult.entry, &entryData, "autonomous_system_number", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UINT32) {
                loc.asn = entryData.uint32;
            }

            if (MMDB_get_value(&asnResult.entry, &entryData, "autonomous_system_organization", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.org = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }
        }
    }

    return loc;
}
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/TelemetryServer.h
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/TelemetryServer.h"
/**
 * @file TelemetryServer.h
 * @brief Non-blocking WebSocket server broadcasting JSON telemetry frames to connected clients.
 */
#pragma once

#include <QObject>
#include <QWebSocketServer>
#include <QWebSocket>
#include <QList>
#include <QJsonObject>
#include <memory>

/**
 * @brief Manages client WebSocket sessions and broadcasts network telemetry events.
 *
 * Uses @c QWebSocketServer::NonSecureMode (@c ws://) bound to @c QHostAddress::Any.
 * Must be driven from a single Qt event-loop thread (@c m_clients is not mutex-guarded).
 * Client sockets returned by @c nextPendingConnection() are owned here and scheduled
 * for deletion via @c deleteLater() on disconnect or @c stop().
 */
class TelemetryServer : public QObject
{
    Q_OBJECT

public:
    /** @brief Constructs a server configured to listen on @p port when @c start() is called. */
    explicit TelemetryServer(quint16 port = 8080, QObject *parent = nullptr);
    ~TelemetryServer() override;

    /** @brief Starts listening on @c 0.0.0.0:<port>; returns false if bind fails. */
    bool start();
    /** @brief Closes the listening socket and disconnects/deletes all active clients. */
    void stop();

    /** @brief Serializes @p payload as compact UTF-8 JSON and sends it to all valid clients (no-op if none). */
    void broadcast(const QJsonObject &payload);
    /** @brief Sends a pre-serialized text frame to all currently valid clients. */
    void broadcast(const QString &message);

    /** @brief Returns the configured TCP listen port. */
    [[nodiscard]] quint16 port() const { return m_port; }
    /** @brief Returns the current number of tracked WebSocket clients. */
    [[nodiscard]] int clientCount() const { return m_clients.size(); }

signals:
    void clientConnected(const QString &peerAddress);
    void clientDisconnected(const QString &peerAddress);
    void messageReceived(const QString &peerAddress, const QString &message);

private slots:
    void onNewConnection();
    void onTextMessageReceived(const QString &message);
    void onClientDisconnected();

private:
    quint16 m_port;
    std::unique_ptr<QWebSocketServer> m_server; ///< Parented to @c this; unique_ptr ensures deterministic teardown.
    QList<QWebSocket *> m_clients;              ///< Non-owning pointers after transfer; reaped via deleteLater().
};
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/TelemetryServer.cpp
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/TelemetryServer.cpp"
/**
 * @file TelemetryServer.cpp
 * @brief Implementation of TelemetryServer. See TelemetryServer.h for API and threading contracts.
 */
#include "TelemetryServer.h"

#include <QJsonDocument>
#include <QDebug>
#include <QHostAddress>

TelemetryServer::TelemetryServer(quint16 port, QObject *parent)
    : QObject(parent),
      m_port(port),
      m_server(std::make_unique<QWebSocketServer>(
          QStringLiteral("Netmon Telemetry Server"),
          QWebSocketServer::NonSecureMode,
          this))
{
}

TelemetryServer::~TelemetryServer()
{
    stop();
}

bool TelemetryServer::start()
{
    if (!m_server->listen(QHostAddress::Any, m_port)) {
        qCritical() << "TelemetryServer failed to bind on port" << m_port
                    << ":" << m_server->errorString();
        return false;
    }

    connect(m_server.get(), &QWebSocketServer::newConnection,
            this, &TelemetryServer::onNewConnection);

    qInfo() << "TelemetryServer listening on ws://0.0.0.0:" << m_port;
    return true;
}

void TelemetryServer::stop()
{
    if (m_server && m_server->isListening()) {
        m_server->close();
    }

    // Disconnect before close() so onClientDisconnected() cannot re-enter and mutate m_clients mid-loop.
    for (QWebSocket *client : m_clients) {
        if (client) {
            client->disconnect();
            client->close();
            client->deleteLater();
        }
    }
    m_clients.clear();
}

void TelemetryServer::broadcast(const QJsonObject &payload)
{
    // Avoid JSON serialization work when no frontend clients are connected.
    if (m_clients.isEmpty()) {
        return;
    }

    const QByteArray data = QJsonDocument(payload).toJson(QJsonDocument::Compact);
    const QString textPayload = QString::fromUtf8(data);

    broadcast(textPayload);
}

void TelemetryServer::broadcast(const QString &message)
{
    for (QWebSocket *client : m_clients) {
        if (client && client->isValid()) {
            client->sendTextMessage(message);
        }
    }
}

void TelemetryServer::onNewConnection()
{
    QWebSocket *clientSocket = m_server->nextPendingConnection();
    if (!clientSocket) {
        return;
    }

    const QString peerAddr = clientSocket->peerAddress().toString();
    const quint16 peerPort = clientSocket->peerPort();

    m_clients.append(clientSocket);

    connect(clientSocket, &QWebSocket::textMessageReceived,
            this, &TelemetryServer::onTextMessageReceived);
    connect(clientSocket, &QWebSocket::disconnected,
            this, &TelemetryServer::onClientDisconnected);

    qInfo() << "Client connected from" << QString("%1:%2").arg(peerAddr).arg(peerPort)
            << "| Total clients:" << m_clients.size();

    emit clientConnected(peerAddr);
}

void TelemetryServer::onTextMessageReceived(const QString &message)
{
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    const QString peerAddr = clientSocket ? clientSocket->peerAddress().toString() : QStringLiteral("unknown");

    qDebug() << "Message from" << peerAddr << ":" << message;
    emit messageReceived(peerAddr, message);
}

void TelemetryServer::onClientDisconnected()
{
    // Relies on Qt signal dispatch staying on the server's thread.
    auto *clientSocket = qobject_cast<QWebSocket *>(sender());
    if (!clientSocket) {
        return;
    }

    const QString peerAddr = clientSocket->peerAddress().toString();
    m_clients.removeAll(clientSocket);
    clientSocket->deleteLater();

    qInfo() << "Client disconnected:" << peerAddr
            << "| Remaining clients:" << m_clients.size();

    emit clientDisconnected(peerAddr);
}
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/ConnectionMonitor.h
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/ConnectionMonitor.h"
/**
 * @file ConnectionMonitor.h
 * @brief Host TCP socket scanner, public-route filter, and /proc process attribution API.
 *
 * @note Header/implementation sync status: this header declares the Netlink/traffic-counter
 *       interface, while @c ConnectionMonitor.cpp currently still implements the older
 *       @c /proc/net/tcp-only methods and @c QSet<QString> tracking set.
 */
#pragma once

#include <QHash>
#include <QHostAddress>
#include <QList>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QTimer>

/**
 * @brief Process metadata resolved from a socket inode via @c /proc.
 */
struct ProcessInfo {
    qint64 pid{-1};
    QString name;      // Friendly display label (e.g., "stremio", "vite", "chrome")
    QString rawName;   // Raw /proc/<pid>/comm (e.g., "node", "python3")
    QString cmdline;   // Sanitized, truncated /proc/<pid>/cmdline
};

/**
 * @brief Snapshot of a tracked outbound TCP connection emitted on detection.
 */
struct HostConnection {
    QString localIp;
    quint16 localPort{0};
    QString remoteIp;
    quint16 remotePort{0};
    QString state;
    QString processName;     // Smart display label
    QString rawProcess;      // Raw /proc/<pid>/comm
    QString cmdline;         // Sanitized command line
    qint64 pid{-1};
    quint64 bytesSent{0};     // tcp_info.tcpi_bytes_acked
    quint64 bytesReceived{0}; // tcp_info.tcpi_bytes_received

    /** @brief Canonical connection identifier (@c localIp:localPort->remoteIp:remotePort) shared with frontend events. */
    [[nodiscard]] QString key() const {
        return QStringLiteral("%1:%2->%3:%4")
            .arg(localIp)
            .arg(localPort)
            .arg(remoteIp)
            .arg(remotePort);
    }
};

/**
 * @brief Per-socket cumulative byte counters and computed throughput rate.
 */
struct SocketTrafficSample {
    QString key;
    quint64 bytesSent{0};
    quint64 bytesReceived{0};
    double bytesPerSec{0.0};
};

/**
 * @brief Monitors host TCP sockets via Linux NETLINK_SOCK_DIAG (with /proc/net/tcp fallback),
 * filters routable outbound connections, resolves owning processes, and reports real byte counters.
 *
 * Scans execute synchronously on the owning Qt thread via @c m_scanTimer; no internal locking is used.
 */
class ConnectionMonitor : public QObject
{
    Q_OBJECT

public:
    /** @brief Constructs a monitor polling every @p scanIntervalMs milliseconds until @c stop(). */
    explicit ConnectionMonitor(int scanIntervalMs = 1000, QObject *parent = nullptr);
    ~ConnectionMonitor() override;

    /** @brief Starts the periodic scan timer and performs an immediate initial scan. */
    bool start();
    /** @brief Stops the periodic scan timer (also invoked by the destructor). */
    void stop();

    /** @brief Returns true if @p address is a publicly routable IPv4 address (excludes RFC 1918, CGNAT, loopback, link-local, multicast). */
    [[nodiscard]] static bool isPublicRoutable(const QHostAddress &address);

    /**
     * @brief Derives a meaningful application label from comm, cmdline args, and optional Flatpak ID.
     */
    [[nodiscard]] static QString deriveProcessName(
        const QString &comm,
        const QStringList &args,
        const QString &flatpakId = QString()
    );

signals:
    void outboundConnectionDetected(const HostConnection &connection);
    void trafficUpdated(const QList<SocketTrafficSample> &samples);
    void connectionClosed(const QString &connectionKey);

private slots:
    void scanSockets();

private:
    struct TrackedSocketState {
        quint64 bytesSent{0};
        quint64 bytesReceived{0};
        qint64 lastSampleMs{0};
    };

    struct RawSocketRecord {
        QHostAddress localAddr;
        quint16 localPort{0};
        QHostAddress remoteAddr;
        quint16 remotePort{0};
        QString state;
        quint64 inode{0};
        quint64 bytesSent{0};
        quint64 bytesReceived{0};
    };

    [[nodiscard]] bool queryNetlinkTcp(QList<RawSocketRecord> &outRecords) const;
    [[nodiscard]] bool parseTcpTable(const QString &filePath, QList<RawSocketRecord> &outRecords) const;
    void reconcileRecords(const QList<RawSocketRecord> &records, qint64 nowMs);

    [[nodiscard]] static ProcessInfo resolveProcessForInode(quint64 inode);
    [[nodiscard]] static QStringList readCmdlineArgs(const QString &pidStr);
    [[nodiscard]] static QString readFlatpakId(const QString &pidStr);

    int m_scanIntervalMs;
    QTimer *m_scanTimer{nullptr}; ///< Owned by Qt parent-child hierarchy (@c this).
    QHash<QString, TrackedSocketState> m_activeConnections; ///< Keyed by @c HostConnection::key().
    bool m_netlinkFallbackWarned{false}; ///< Ensures fallback warning logs only once.
};
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/ConnectionMonitor.cpp
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/ConnectionMonitor.cpp"
/**
 * @file ConnectionMonitor.cpp
 * @brief Implementation of host TCP monitoring via @c /proc/net/tcp and POSIX @c readlink attribution.
 *
 * @note Currently lags behind the newer Netlink/traffic declarations in @c ConnectionMonitor.h.
 */
#include "ConnectionMonitor.h"

#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTextStream>
#include <string_view>
#include <unistd.h>

namespace {

// Cap emitted cmdline strings to keep WebSocket telemetry frames bounded.
constexpr qsizetype kMaxCmdlineLength = 240;

bool isGenericRuntime(const QString &commLower)
{
    static const QSet<QString> kRuntimes = {
        QStringLiteral("node"),
        QStringLiteral("nodejs"),
        QStringLiteral("python"),
        QStringLiteral("python3"),
        QStringLiteral("java"),
        QStringLiteral("ruby"),
        QStringLiteral("perl"),
        QStringLiteral("bun"),
        QStringLiteral("deno"),
        QStringLiteral("sh"),
        QStringLiteral("bash"),
        QStringLiteral("electron"),
    };
    return kRuntimes.contains(commLower);
}

bool isGenericScriptStem(const QString &stemLower)
{
    static const QSet<QString> kStems = {
        QStringLiteral("server"),
        QStringLiteral("index"),
        QStringLiteral("main"),
        QStringLiteral("app"),
        QStringLiteral("cli"),
        QStringLiteral("run"),
        QStringLiteral("start"),
        QStringLiteral("entry"),
    };
    return kStems.contains(stemLower);
}

bool isGenericDirName(const QString &dirLower)
{
    static const QSet<QString> kDirs = {
        QString(),
        QStringLiteral("."),
        QStringLiteral("/"),
        QStringLiteral("src"),
        QStringLiteral("dist"),
        QStringLiteral("build"),
        QStringLiteral("out"),
        QStringLiteral("bin"),
        QStringLiteral("lib"),
        QStringLiteral("libexec"),
        QStringLiteral("app"),
        QStringLiteral("server"),
        QStringLiteral("usr"),
        QStringLiteral("opt"),
        QStringLiteral("share"),
    };
    return kDirs.contains(dirLower);
}

// Runtime flags that take a separate following argument which must not be mistaken for the target script.
bool flagConsumesNextArg(const QString &arg)
{
    static const QSet<QString> kValueFlags = {
        QStringLiteral("-r"),
        QStringLiteral("--require"),
        QStringLiteral("--import"),
        QStringLiteral("--loader"),
        QStringLiteral("-cp"),
        QStringLiteral("-classpath"),
        QStringLiteral("--class-path"),
        QStringLiteral("-D"),
        QStringLiteral("-c"),
        QStringLiteral("-e"),
        QStringLiteral("--eval"),
    };
    return kValueFlags.contains(arg);
}

QString stripKnownExtension(const QString &fileName)
{
    static const QStringList kExtensions = {
        QStringLiteral(".mjs"),
        QStringLiteral(".cjs"),
        QStringLiteral(".mts"),
        QStringLiteral(".cts"),
        QStringLiteral(".js"),
        QStringLiteral(".ts"),
        QStringLiteral(".py"),
        QStringLiteral(".jar"),
        QStringLiteral(".rb"),
        QStringLiteral(".pl"),
        QStringLiteral(".sh"),
    };

    for (const QString &ext : kExtensions) {
        if (fileName.endsWith(ext, Qt::CaseInsensitive) && fileName.size() > ext.size()) {
            return fileName.left(fileName.size() - ext.size());
        }
    }
    return fileName;
}

QString extractTargetLabel(const QString &target)
{
    // 1. Flatpak /app/libexec/<app>/...
    const QString libexecMarker = QStringLiteral("/app/libexec/");
    const qsizetype libexecIdx = target.indexOf(libexecMarker);
    if (libexecIdx != -1) {
        const QString tail = target.mid(libexecIdx + libexecMarker.size());
        const QString appName = tail.section(QLatin1Char('/'), 0, 0).trimmed();
        if (!appName.isEmpty()) {
            return appName.toLower();
        }
    }

    // 2. node_modules/.bin/<tool>
    const QString binMarker = QStringLiteral("node_modules/.bin/");
    const qsizetype binIdx = target.indexOf(binMarker);
    if (binIdx != -1) {
        const QString toolName = target.mid(binIdx + binMarker.size()).section(QLatin1Char('/'), 0, 0).trimmed();
        if (!toolName.isEmpty()) {
            return toolName.toLower();
        }
    }

    const QFileInfo info(target);
    const QString stem = stripKnownExtension(info.fileName()).trimmed();
    if (stem.isEmpty()) {
        return QString();
    }

    // 3. For generic script names (e.g. server.js, index.js), prefer parent directory name
    if (isGenericScriptStem(stem.toLower())) {
        const QString parentDir = info.dir().dirName().trimmed();
        if (!isGenericDirName(parentDir.toLower())) {
            return parentDir.toLower();
        }
    }

    return stem.toLower();
}

QString formatCmdline(const QStringList &args)
{
    QString joined = args.join(QLatin1Char(' ')).trimmed();
    if (joined.size() > kMaxCmdlineLength) {
        joined = joined.left(kMaxCmdlineLength - 3) + QStringLiteral("...");
    }
    return joined;
}

} // namespace

ConnectionMonitor::ConnectionMonitor(int scanIntervalMs, QObject *parent)
    : QObject(parent),
      m_scanIntervalMs(scanIntervalMs),
      m_scanTimer(new QTimer(this))
{
    connect(m_scanTimer, &QTimer::timeout, this, &ConnectionMonitor::scanSockets);
}

ConnectionMonitor::~ConnectionMonitor()
{
    stop();
}

bool ConnectionMonitor::start()
{
    if (m_scanTimer->isActive()) {
        return true;
    }

    qInfo() << "Starting ConnectionMonitor with interval:" << m_scanIntervalMs << "ms";
    m_scanTimer->start(m_scanIntervalMs);
    scanSockets();
    return true;
}

void ConnectionMonitor::stop()
{
    if (m_scanTimer && m_scanTimer->isActive()) {
        m_scanTimer->stop();
        qInfo() << "ConnectionMonitor stopped.";
    }
}

bool ConnectionMonitor::isPublicRoutable(const QHostAddress &addr)
{
    if (addr.isNull() || addr.isLoopback() || addr.isLinkLocal() ||
        addr.isMulticast() || addr == QHostAddress::AnyIPv4) {
        return false;
    }

    // IPv4-only bitmask checks; IPv6 tables (/proc/net/tcp6) are not parsed yet.
    const quint32 ipv4 = addr.toIPv4Address();

    // 10.0.0.0/8
    if ((ipv4 & 0xFF000000) == 0x0A000000) return false;
    // 172.16.0.0/12
    if ((ipv4 & 0xFFF00000) == 0xAC100000) return false;
    // 192.168.0.0/16
    if ((ipv4 & 0xFFFF0000) == 0xC0A80000) return false;
    // 100.64.0.0/10 (Carrier-Grade NAT)
    if ((ipv4 & 0xFFC00000) == 0x64400000) return false;

    return true;
}

QString ConnectionMonitor::deriveProcessName(
    const QString &comm,
    const QStringList &args,
    const QString &flatpakId)
{
    const QString commTrimmed = comm.trimmed();
    const QString commLower = commTrimmed.toLower();

    // Non-runtime native binaries keep their comm name (chrome, code, curl, firefox, etc.)
    if (!commLower.isEmpty() && !isGenericRuntime(commLower)) {
        return commTrimmed;
    }

    // Prefer Flatpak app ID when running a generic runtime inside a Flatpak sandbox
    if (!flatpakId.isEmpty()) {
        const QString lastSegment = flatpakId.section(QLatin1Char('.'), -1).trimmed();
        if (!lastSegment.isEmpty()) {
            return lastSegment.toLower();
        }
    }

    // Inspect cmdline arguments for target script, jar, or module
    for (qsizetype i = 1; i < args.size(); ++i) {
        const QString &arg = args[i];
        if (arg.isEmpty()) {
            continue;
        }

        if (arg == QStringLiteral("-jar") || arg == QStringLiteral("-m")) {
            if (i + 1 < args.size() && !args[i + 1].isEmpty()) {
                const QString label = (arg == QStringLiteral("-m"))
                    ? args[i + 1].trimmed().toLower()
                    : extractTargetLabel(args[i + 1]);
                if (!label.isEmpty()) {
                    return label;
                }
            }
            continue;
        }

        if (flagConsumesNextArg(arg)) {
            ++i;
            continue;
        }

        if (arg.startsWith(QLatin1Char('-'))) {
            continue;
        }

        const QString label = extractTargetLabel(arg);
        if (!label.isEmpty()) {
            return label;
        }
    }

    return commTrimmed.isEmpty() ? QStringLiteral("unknown") : commTrimmed;
}

void ConnectionMonitor::scanSockets()
{
    parseTcpTable(QStringLiteral("/proc/net/tcp"));
}

void ConnectionMonitor::parseTcpTable(const QString &filePath)
{
    QFile file(filePath);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text)) {
        return;
    }

    QTextStream in(&file);
    in.readLine(); // Skip column header row

    QSet<QString> currentIterationKeys;

    while (!in.atEnd()) {
        const QString line = in.readLine().trimmed();
        const QStringList tokens = line.split(QLatin1Char(' '), Qt::SkipEmptyParts);

        if (tokens.size() < 10) {
            continue;
        }

        const QString stateHex = tokens[3];
        // 01 = TCP_ESTABLISHED, 02 = TCP_SYN_SENT
        if (stateHex != QStringLiteral("01") && stateHex != QStringLiteral("02")) {
            continue;
        }

        // 1. Remote IP & Port
        const QStringList remParts = tokens[2].split(QLatin1Char(':'));
        if (remParts.size() != 2) continue;

        bool ok = false;
        const quint32 rawRemIp = remParts[0].toUInt(&ok, 16);
        const quint16 remPort = static_cast<quint16>(remParts[1].toUShort(&ok, 16));

        // /proc/net/tcp encodes IPv4 addresses in little-endian hex on x86; swap bytes for QHostAddress.
        const quint32 hostOrderIp = ((rawRemIp & 0xFF) << 24) |
                                    (((rawRemIp >> 8) & 0xFF) << 16) |
                                    (((rawRemIp >> 16) & 0xFF) << 8) |
                                    ((rawRemIp >> 24) & 0xFF);

        const QHostAddress remoteAddr(hostOrderIp);
        if (!isPublicRoutable(remoteAddr)) {
            continue;
        }

        // 2. Local IP & Port
        const QStringList localParts = tokens[1].split(QLatin1Char(':'));
        if (localParts.size() != 2) continue;

        const quint32 rawLocIp = localParts[0].toUInt(&ok, 16);
        const quint16 localPort = static_cast<quint16>(localParts[1].toUShort(&ok, 16));
        const quint32 hostOrderLocIp = ((rawLocIp & 0xFF) << 24) |
                                       (((rawLocIp >> 8) & 0xFF) << 16) |
                                       (((rawLocIp >> 16) & 0xFF) << 8) |
                                       ((rawLocIp >> 24) & 0xFF);
        const QHostAddress localAddr(hostOrderLocIp);

        // 3. Socket Inode
        const quint64 inode = tokens[9].toULongLong(&ok);

        HostConnection conn;
        conn.localIp = localAddr.toString();
        conn.localPort = localPort;
        conn.remoteIp = remoteAddr.toString();
        conn.remotePort = remPort;
        conn.state = (stateHex == QStringLiteral("01"))
            ? QStringLiteral("ESTABLISHED")
            : QStringLiteral("SYN_SENT");

        const QString connKey = conn.key();
        currentIterationKeys.insert(connKey);

        if (!m_activeConnections.contains(connKey)) {
            const ProcessInfo proc = resolveProcessForInode(inode);
            conn.pid = proc.pid;
            conn.processName = proc.name;
            conn.rawProcess = proc.rawName;
            conn.cmdline = proc.cmdline;

            emit outboundConnectionDetected(conn);
        }
    }

    for (const QString &priorKey : m_activeConnections) {
        if (!currentIterationKeys.contains(priorKey)) {
            emit connectionClosed(priorKey);
        }
    }

    m_activeConnections = std::move(currentIterationKeys);
}

QStringList ConnectionMonitor::readCmdlineArgs(const QString &pidStr)
{
    QFile cmdFile(QStringLiteral("/proc/%1/cmdline").arg(pidStr));
    if (!cmdFile.open(QIODevice::ReadOnly)) {
        return {};
    }

    const QByteArray raw = cmdFile.readAll();
    if (raw.isEmpty()) {
        return {};
    }

    QStringList args;
    // /proc/<pid>/cmdline entries are NUL-separated.
    const QList<QByteArray> parts = raw.split('\0');
    args.reserve(parts.size());
    for (const QByteArray &part : parts) {
        if (!part.isEmpty()) {
            args.append(QString::fromUtf8(part));
        }
    }
    return args;
}

QString ConnectionMonitor::readFlatpakId(const QString &pidStr)
{
    QFile envFile(QStringLiteral("/proc/%1/environ").arg(pidStr));
    if (!envFile.open(QIODevice::ReadOnly)) {
        return {};
    }

    const QByteArray raw = envFile.readAll();
    constexpr std::string_view kPrefix = "FLATPAK_ID=";

    // /proc/<pid>/environ entries are NUL-separated KEY=VALUE pairs; unreadable for non-owned PIDs.
    const QList<QByteArray> entries = raw.split('\0');
    for (const QByteArray &entry : entries) {
        if (entry.startsWith(kPrefix.data())) {
            return QString::fromUtf8(entry.mid(static_cast<qsizetype>(kPrefix.size()))).trimmed();
        }
    }
    return {};
}

ProcessInfo ConnectionMonitor::resolveProcessForInode(quint64 inode)
{
    ProcessInfo info;
    if (inode == 0) {
        info.name = QStringLiteral("kernel");
        info.rawName = info.name;
        return info;
    }

    const QByteArray targetSocketBytes = QStringLiteral("socket:[%1]").arg(inode).toLatin1();
    const std::string_view targetView(targetSocketBytes.constData(), static_cast<size_t>(targetSocketBytes.size()));

    const QDir procDir(QStringLiteral("/proc"));
    const QStringList pids = procDir.entryList(QDir::Dirs | QDir::NoDotAndDotDot);

    char linkBuf[256];

    // Linear scan over /proc/<pid>/fd; other users' fd directories fail silently without privileges.
    for (const QString &pidStr : pids) {
        bool isNumber = false;
        const qint64 pid = pidStr.toLongLong(&isNumber);
        if (!isNumber) {
            continue;
        }

        const QString fdPath = QStringLiteral("/proc/%1/fd").arg(pidStr);
        const QDir fdDir(fdPath);
        const QStringList fds = fdDir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot);

        for (const QString &fd : fds) {
            const QByteArray linkPath = QStringLiteral("%1/%2").arg(fdPath, fd).toLatin1();

            // Workaround: use POSIX ::readlink because Qt QDir::Files / symLinkTarget()
            // mishandle virtual socket symlinks under /proc/<pid>/fd/.
            const ssize_t len = ::readlink(linkPath.constData(), linkBuf, sizeof(linkBuf) - 1);
            if (len > 0) {
                linkBuf[len] = '\0';
                if (std::string_view(linkBuf, static_cast<size_t>(len)) == targetView) {
                    info.pid = pid;

                    QFile commFile(QStringLiteral("/proc/%1/comm").arg(pidStr));
                    if (commFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
                        info.rawName = QString::fromUtf8(commFile.readAll()).trimmed();
                    } else {
                        info.rawName = QStringLiteral("pid:") + pidStr;
                    }

                    const QStringList args = readCmdlineArgs(pidStr);
                    const QString flatpakId = readFlatpakId(pidStr);
                    info.cmdline = formatCmdline(args);
                    info.name = deriveProcessName(info.rawName, args, flatpakId);
                    return info;
                }
            }
        }
    }

    info.name = QStringLiteral("unknown");
    info.rawName = info.name;
    return info;
}
EOF_NETMON_DOC

# -----------------------------------------------------------------------------
# File: daemon/netmon-daemon/src/main.cpp
# -----------------------------------------------------------------------------
cat <<'EOF_NETMON_DOC' > "${SRC_DIR}/main.cpp"
/**
 * @file main.cpp
 * @brief Entry point wiring GeoResolver, TelemetryServer, ConnectionMonitor, and periodic heartbeats.
 *
 * Emits WebSocket JSON frames of type @c connection_open, @c connection_close, and @c heartbeat
 * on port 8080. All timers and callbacks run on the single @c QCoreApplication event loop.
 */
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QJsonObject>
#include <QTimer>

#include "ConnectionMonitor.h"
#include "GeoResolver.h"
#include "TelemetryServer.h"

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("netmon-daemon"));
    app.setApplicationVersion(QStringLiteral("0.3.0"));

    qInfo() << "==========================================";
    qInfo() << " Starting Netmon Daemon (GeoIP + ASN + Cmdline)";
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

    // 3. Initialize Host Connection Monitor (1000ms scan interval)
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
        // Cast quint32 -> qint64 because QJsonValue has no unsigned 32-bit overload.
        packet[QStringLiteral("asn")] = static_cast<qint64>(loc.asn);
        packet[QStringLiteral("org")] = loc.org;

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

    // Event: Connection terminated / closed
    QObject::connect(&monitor, &ConnectionMonitor::connectionClosed,
                     [&server](const QString &connectionKey) {
        QJsonObject packet;
        packet[QStringLiteral("type")] = QStringLiteral("connection_close");
        packet[QStringLiteral("timestamp")] = QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs);
        packet[QStringLiteral("key")] = connectionKey;

        server.broadcast(packet);
    });

    // 4. Periodic heartbeat (suppressed when no WebSocket clients are attached)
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
EOF_NETMON_DOC

echo "Done. Review changes with: git -C \"${DAEMON_DIR}\" diff src/"