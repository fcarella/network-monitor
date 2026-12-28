/**
 * @file ConnectionMonitor.h
 * @brief Dual-stack (IPv4 + IPv6) host TCP socket monitor using Linux NETLINK_SOCK_DIAG
 *        (with /proc/net/tcp and /proc/net/tcp6 fallback), public-route filtering,
 *        real tcp_info byte counters, and /proc process attribution.
 *
 * @note Must be driven from a single Qt event-loop thread; internal state is not mutex-guarded.
 *       The /proc fallback path emits zeroed byte counters and omits @c trafficUpdated samples.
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
#include <algorithm>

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

    /**
     * @brief Canonical connection identifier shared with frontend events.
     *        IPv6 literals are bracketed (@c [ip]:port) to keep port separators unambiguous.
     */
    [[nodiscard]] QString key() const {
        const QString fmtLocal = localIp.contains(QLatin1Char(':'))
            ? QStringLiteral("[%1]").arg(localIp)
            : localIp;
        const QString fmtRemote = remoteIp.contains(QLatin1Char(':'))
            ? QStringLiteral("[%1]").arg(remoteIp)
            : remoteIp;

        return QStringLiteral("%1:%2->%3:%4")
            .arg(fmtLocal)
            .arg(localPort)
            .arg(fmtRemote)
            .arg(remotePort);
    }
};

/**
 * @brief Per-socket cumulative byte counters and computed throughput rate.
 * @note Emitted only when @c bytesSent or @c bytesReceived advances since the previous scan.
 */
struct SocketTrafficSample {
    QString key;
    quint64 bytesSent{0};
    quint64 bytesReceived{0};
    double bytesPerSec{0.0};
};

/**
 * @brief Monitors dual-stack host TCP sockets via Linux NETLINK_SOCK_DIAG (with /proc fallback),
 * filters routable public connections, resolves owning processes, and reports real byte counters.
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

    /** @brief Returns the configured socket scan interval in milliseconds. */
    [[nodiscard]] int scanIntervalMs() const { return m_scanIntervalMs; }

    /**
     * @brief Updates the scan interval (clamped to 100-60000 ms) and reschedules
     *        the active timer immediately if running.
     * @return The applied clamped interval in milliseconds.
     */
    int setScanIntervalMs(int intervalMs) {
        m_scanIntervalMs = std::clamp(intervalMs, 100, 60000);
        if (m_scanTimer && m_scanTimer->isActive()) {
            m_scanTimer->setInterval(m_scanIntervalMs);
        }
        return m_scanIntervalMs;
    }

    /**
     * @brief Normalizes IPv4-mapped IPv6 addresses (@c ::ffff:x.x.x.x) into native IPv4 @c QHostAddress.
     */
    [[nodiscard]] static QHostAddress normalizeAddress(const QHostAddress &address);

    /**
     * @brief Returns true if @p address is a publicly routable IPv4 or IPv6 address.
     *        Excludes RFC 1918, CGNAT, loopback, link-local, multicast, IPv6 ULA (@c fc00::/7),
     *        documentation (@c 2001:db8::/32), and non-global IPv6 prefixes.
     */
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
    friend class ConnectionMonitorTest;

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
    [[nodiscard]] bool queryNetlinkFamily(quint8 family, QList<RawSocketRecord> &outRecords) const;
    [[nodiscard]] bool parseTcpTable(const QString &filePath, QList<RawSocketRecord> &outRecords) const;
    [[nodiscard]] bool parseTcp6Table(const QString &filePath, QList<RawSocketRecord> &outRecords) const;
    void reconcileRecords(const QList<RawSocketRecord> &records, qint64 nowMs);

    [[nodiscard]] static ProcessInfo resolveProcessForInode(quint64 inode);
    [[nodiscard]] static QStringList readCmdlineArgs(const QString &pidStr);
    [[nodiscard]] static QString readFlatpakId(const QString &pidStr);

    int m_scanIntervalMs;
    QTimer *m_scanTimer{nullptr}; ///< Owned by Qt parent-child hierarchy (@c this).
    QHash<QString, TrackedSocketState> m_activeConnections; ///< Keyed by @c HostConnection::key().
    bool m_netlinkFallbackWarned{false}; ///< Ensures fallback warning logs only once.
};
