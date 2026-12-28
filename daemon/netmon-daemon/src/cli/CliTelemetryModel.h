/**
 * @file CliTelemetryModel.h
 * @brief Pure telemetry state, formatting, ranking, and AI snapshot builder for netmon-cli.
 */
#pragma once

#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QList>
#include <QString>
#include <optional>

/**
 * @brief Classification metadata for notable non-standard or elevated-risk TCP ports.
 */
struct CliPortBadge {
    quint16 port{0};
    QString tag;
    QString label;
    QString severity; // "amber" or "rose"
};

/**
 * @brief Tracked host origin metadata received from @c host_info frames.
 */
struct CliHostInfo {
    QString publicIp;
    double latitude{0.0};
    double longitude{0.0};
    QString city;
    QString country;
    quint32 asn{0};
    QString org;
    bool isValid{false};
};

/**
 * @brief Live socket record maintained by @c CliTelemetryModel.
 */
struct CliSocketEntry {
    QString key;
    QString localIp;
    quint16 localPort{0};
    QString destIp;
    quint16 destPort{0};
    QString process;
    QString rawProcess;
    QString cmdline;
    qint64 pid{-1};
    QString state;
    QString city;
    QString country;
    quint32 asn{0};
    QString org;
    quint64 bytesSent{0};
    quint64 bytesReceived{0};
    double bytesPerSec{0.0};
    qint64 lastTrafficAtMs{0};
    QString openedTimestamp;

    [[nodiscard]] quint64 totalBytes() const { return bytesSent + bytesReceived; }
};

/**
 * @brief Ranked aggregate row used by @c netmon-cli top and snapshot outputs.
 */
struct CliTopTalker {
    QString label;
    quint64 bytes{0};
    double bytesPerSec{0.0};
    double share{0.0};
    int socketCount{0};
};

/**
 * @brief Deterministic port/behavior anomaly entry included in @c snapshot output.
 */
struct CliAnomaly {
    QString key;
    QString kind;
    QString severity;
    QString label;
    QString detail;
    QString process;
};

/**
 * @brief Maintains live host and socket state parsed from NDJSON daemon frames and
 *        computes Top Talkers, anomalies, and compact AI triage snapshots.
 */
class CliTelemetryModel
{
public:
    /** @brief Idle timeout in ms before instantaneous socket throughput decays to zero. */
    static constexpr qint64 kRateStaleMs = 2500;

    /** @brief Applies a single parsed telemetry JSON frame at monotonic/epoch time @p nowMs. */
    void applyMessage(const QJsonObject &msg, qint64 nowMs);

    /** @brief Zeroes instantaneous rates for sockets silent for at least @c kRateStaleMs. */
    void expireStaleRates(qint64 nowMs);

    /** @brief Clears all tracked sockets, host info, and recent open history. */
    void clear();

    /** @brief Returns current host origin metadata. */
    [[nodiscard]] const CliHostInfo &host() const { return m_host; }
    /** @brief Returns the number of currently active tracked sockets. */
    [[nodiscard]] int activeSocketCount() const { return static_cast<int>(m_connections.size()); }
    /** @brief Returns aggregate live throughput across all tracked sockets in bytes/sec. */
    [[nodiscard]] double totalBytesPerSec() const;
    /** @brief Returns cumulative sent+received bytes across all currently tracked sockets. */
    [[nodiscard]] quint64 totalBytes() const;
    /** @brief Returns all active sockets sorted by live rate descending, then cumulative bytes. */
    [[nodiscard]] QList<CliSocketEntry> sortedSockets() const;

    /** @brief Computes ranked Top Processes and Top ASNs using weighted traffic share. */
    void computeTopTalkers(int limit,
                           QList<CliTopTalker> &outProcesses,
                           QList<CliTopTalker> &outAsns) const;

    /** @brief Builds a compact JSON snapshot matching the web UI TelemetryAiSnapshot contract. */
    [[nodiscard]] QJsonObject buildAiSnapshot(
        const QDateTime &capturedAtUtc = QDateTime::currentDateTimeUtc()) const;

    /** @brief Classifies notable non-standard TCP egress ports; returns nullopt for common ports. */
    [[nodiscard]] static std::optional<CliPortBadge> classifyPort(quint16 port);
    /** @brief Formats @c AS<num> <org> consistently. */
    [[nodiscard]] static QString formatAsnLabel(quint32 asn, const QString &org);
    /** @brief Formats cumulative byte counts into human-readable units. */
    [[nodiscard]] static QString formatByteCount(double bytes);
    /** @brief Formats throughput into B/s, KB/s, MB/s, or GB/s. */
    [[nodiscard]] static QString formatByteRate(double bytesPerSec);
    /** @brief Formats an IPv4/IPv6 endpoint with bracketed IPv6 literals. */
    [[nodiscard]] static QString formatEndpoint(const QString &ip, quint16 port);
    /** @brief Computes weighted traffic share (80% live rate + 20% cumulative bytes). */
    [[nodiscard]] static double computeTrafficShare(quint64 bytes,
                                                    double bytesPerSec,
                                                    quint64 totalBytes,
                                                    double totalBytesPerSec,
                                                    int totalSocketCount);
    /** @brief Formats a @c connection_open JSON object as a single @c tail log line. */
    [[nodiscard]] static QString formatTailLine(const QJsonObject &openMsg);

private:
    CliHostInfo m_host;
    QHash<QString, CliSocketEntry> m_connections;
    QList<QJsonObject> m_recentOpens;
};
