#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

mkdir -p "${DAEMON_DIR}/src/cli"

echo "Creating CliTelemetryModel, netmon-cli, TestCliModel, and updating CMakeLists.txt..."

# ---------------------------------------------------------------------------
# 1. daemon/netmon-daemon/src/cli/CliTelemetryModel.h
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file CliTelemetryModel.h' \
' * @brief Pure telemetry state, formatting, ranking, and AI snapshot builder for netmon-cli.' \
' */' \
'#pragma once' \
'' \
'#include <QDateTime>' \
'#include <QHash>' \
'#include <QJsonArray>' \
'#include <QJsonObject>' \
'#include <QList>' \
'#include <QString>' \
'#include <optional>' \
'' \
'/**' \
' * @brief Classification metadata for notable non-standard or elevated-risk TCP ports.' \
' */' \
'struct CliPortBadge {' \
'    quint16 port{0};' \
'    QString tag;' \
'    QString label;' \
'    QString severity; // "amber" or "rose"' \
'};' \
'' \
'/**' \
' * @brief Tracked host origin metadata received from @c host_info frames.' \
' */' \
'struct CliHostInfo {' \
'    QString publicIp;' \
'    double latitude{0.0};' \
'    double longitude{0.0};' \
'    QString city;' \
'    QString country;' \
'    quint32 asn{0};' \
'    QString org;' \
'    bool isValid{false};' \
'};' \
'' \
'/**' \
' * @brief Live socket record maintained by @c CliTelemetryModel.' \
' */' \
'struct CliSocketEntry {' \
'    QString key;' \
'    QString localIp;' \
'    quint16 localPort{0};' \
'    QString destIp;' \
'    quint16 destPort{0};' \
'    QString process;' \
'    QString rawProcess;' \
'    QString cmdline;' \
'    qint64 pid{-1};' \
'    QString state;' \
'    QString city;' \
'    QString country;' \
'    quint32 asn{0};' \
'    QString org;' \
'    quint64 bytesSent{0};' \
'    quint64 bytesReceived{0};' \
'    double bytesPerSec{0.0};' \
'    qint64 lastTrafficAtMs{0};' \
'    QString openedTimestamp;' \
'' \
'    [[nodiscard]] quint64 totalBytes() const { return bytesSent + bytesReceived; }' \
'};' \
'' \
'/**' \
' * @brief Ranked aggregate row used by @c netmon-cli top and snapshot outputs.' \
' */' \
'struct CliTopTalker {' \
'    QString label;' \
'    quint64 bytes{0};' \
'    double bytesPerSec{0.0};' \
'    double share{0.0};' \
'    int socketCount{0};' \
'};' \
'' \
'/**' \
' * @brief Deterministic port/behavior anomaly entry included in @c snapshot output.' \
' */' \
'struct CliAnomaly {' \
'    QString key;' \
'    QString kind;' \
'    QString severity;' \
'    QString label;' \
'    QString detail;' \
'    QString process;' \
'};' \
'' \
'/**' \
' * @brief Maintains live host and socket state parsed from NDJSON daemon frames and' \
' *        computes Top Talkers, anomalies, and compact AI triage snapshots.' \
' */' \
'class CliTelemetryModel' \
'{' \
'public:' \
'    /** @brief Idle timeout in ms before instantaneous socket throughput decays to zero. */' \
'    static constexpr qint64 kRateStaleMs = 2500;' \
'' \
'    /** @brief Applies a single parsed telemetry JSON frame at monotonic/epoch time @p nowMs. */' \
'    void applyMessage(const QJsonObject &msg, qint64 nowMs);' \
'' \
'    /** @brief Zeroes instantaneous rates for sockets silent for at least @c kRateStaleMs. */' \
'    void expireStaleRates(qint64 nowMs);' \
'' \
'    /** @brief Clears all tracked sockets, host info, and recent open history. */' \
'    void clear();' \
'' \
'    /** @brief Returns current host origin metadata. */' \
'    [[nodiscard]] const CliHostInfo &host() const { return m_host; }' \
'    /** @brief Returns the number of currently active tracked sockets. */' \
'    [[nodiscard]] int activeSocketCount() const { return static_cast<int>(m_connections.size()); }' \
'    /** @brief Returns aggregate live throughput across all tracked sockets in bytes/sec. */' \
'    [[nodiscard]] double totalBytesPerSec() const;' \
'    /** @brief Returns cumulative sent+received bytes across all currently tracked sockets. */' \
'    [[nodiscard]] quint64 totalBytes() const;' \
'    /** @brief Returns all active sockets sorted by live rate descending, then cumulative bytes. */' \
'    [[nodiscard]] QList<CliSocketEntry> sortedSockets() const;' \
'' \
'    /** @brief Computes ranked Top Processes and Top ASNs using weighted traffic share. */' \
'    void computeTopTalkers(int limit,' \
'                           QList<CliTopTalker> &outProcesses,' \
'                           QList<CliTopTalker> &outAsns) const;' \
'' \
'    /** @brief Builds a compact JSON snapshot matching the web UI TelemetryAiSnapshot contract. */' \
'    [[nodiscard]] QJsonObject buildAiSnapshot(' \
'        const QDateTime &capturedAtUtc = QDateTime::currentDateTimeUtc()) const;' \
'' \
'    /** @brief Classifies notable non-standard TCP egress ports; returns nullopt for common ports. */' \
'    [[nodiscard]] static std::optional<CliPortBadge> classifyPort(quint16 port);' \
'    /** @brief Formats @c AS<num> <org> consistently. */' \
'    [[nodiscard]] static QString formatAsnLabel(quint32 asn, const QString &org);' \
'    /** @brief Formats cumulative byte counts into human-readable units. */' \
'    [[nodiscard]] static QString formatByteCount(double bytes);' \
'    /** @brief Formats throughput into B/s, KB/s, MB/s, or GB/s. */' \
'    [[nodiscard]] static QString formatByteRate(double bytesPerSec);' \
'    /** @brief Formats an IPv4/IPv6 endpoint with bracketed IPv6 literals. */' \
'    [[nodiscard]] static QString formatEndpoint(const QString &ip, quint16 port);' \
'    /** @brief Computes weighted traffic share (80% live rate + 20% cumulative bytes). */' \
'    [[nodiscard]] static double computeTrafficShare(quint64 bytes,' \
'                                                    double bytesPerSec,' \
'                                                    quint64 totalBytes,' \
'                                                    double totalBytesPerSec,' \
'                                                    int totalSocketCount);' \
'    /** @brief Formats a @c connection_open JSON object as a single @c tail log line. */' \
'    [[nodiscard]] static QString formatTailLine(const QJsonObject &openMsg);' \
'' \
'private:' \
'    CliHostInfo m_host;' \
'    QHash<QString, CliSocketEntry> m_connections;' \
'    QList<QJsonObject> m_recentOpens;' \
'};' \
> "${DAEMON_DIR}/src/cli/CliTelemetryModel.h"

# ---------------------------------------------------------------------------
# 2. daemon/netmon-daemon/src/cli/CliTelemetryModel.cpp
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file CliTelemetryModel.cpp' \
' * @brief Implementation of CliTelemetryModel. See CliTelemetryModel.h for contracts.' \
' */' \
'#include "CliTelemetryModel.h"' \
'' \
'#include <QSet>' \
'#include <algorithm>' \
'#include <cmath>' \
'' \
'namespace {' \
'' \
'constexpr int kMaxRecentOpens = 30;' \
'' \
'QString formatLocation(const QString &city, const QString &country)' \
'{' \
'    const QString c = city.trimmed().isEmpty() ? QStringLiteral("Unknown") : city.trimmed();' \
'    const QString cc = country.trimmed().isEmpty() ? QStringLiteral("??") : country.trimmed();' \
'    return QStringLiteral("%1, %2").arg(c, cc);' \
'}' \
'' \
'} // namespace' \
'' \
'void CliTelemetryModel::clear()' \
'{' \
'    m_host = CliHostInfo{};' \
'    m_connections.clear();' \
'    m_recentOpens.clear();' \
'}' \
'' \
'void CliTelemetryModel::applyMessage(const QJsonObject &msg, qint64 nowMs)' \
'{' \
'    const QString type = msg.value(QStringLiteral("type")).toString();' \
'' \
'    if (type == QLatin1String("host_info")) {' \
'        m_host.publicIp = msg.value(QStringLiteral("publicIp")).toString();' \
'        m_host.latitude = msg.value(QStringLiteral("latitude")).toDouble();' \
'        m_host.longitude = msg.value(QStringLiteral("longitude")).toDouble();' \
'        m_host.city = msg.value(QStringLiteral("city")).toString();' \
'        m_host.country = msg.value(QStringLiteral("country")).toString();' \
'        m_host.asn = static_cast<quint32>(qMax<qint64>(0, msg.value(QStringLiteral("asn")).toInteger()));' \
'        m_host.org = msg.value(QStringLiteral("org")).toString();' \
'        m_host.isValid = msg.value(QStringLiteral("isValid")).toBool(true);' \
'        return;' \
'    }' \
'' \
'    if (type == QLatin1String("connection_open")) {' \
'        const QString key = msg.value(QStringLiteral("key")).toString();' \
'        if (key.isEmpty()) {' \
'            return;' \
'        }' \
'' \
'        CliSocketEntry entry;' \
'        entry.key = key;' \
'        entry.localIp = msg.value(QStringLiteral("localIp")).toString();' \
'        entry.localPort = static_cast<quint16>(msg.value(QStringLiteral("localPort")).toInt());' \
'        entry.destIp = msg.value(QStringLiteral("destIp")).toString();' \
'        entry.destPort = static_cast<quint16>(msg.value(QStringLiteral("destPort")).toInt());' \
'        entry.process = msg.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));' \
'        entry.rawProcess = msg.value(QStringLiteral("rawProcess")).toString();' \
'        entry.cmdline = msg.value(QStringLiteral("cmdline")).toString();' \
'        entry.pid = msg.value(QStringLiteral("pid")).toInteger(-1);' \
'        entry.state = msg.value(QStringLiteral("state")).toString();' \
'        entry.city = msg.value(QStringLiteral("city")).toString();' \
'        entry.country = msg.value(QStringLiteral("country")).toString();' \
'        entry.asn = static_cast<quint32>(qMax<qint64>(0, msg.value(QStringLiteral("asn")).toInteger()));' \
'        entry.org = msg.value(QStringLiteral("org")).toString();' \
'        entry.bytesSent = static_cast<quint64>(qMax<qint64>(0, msg.value(QStringLiteral("bytesSent")).toInteger()));' \
'        entry.bytesReceived = static_cast<quint64>(qMax<qint64>(0, msg.value(QStringLiteral("bytesReceived")).toInteger()));' \
'        entry.bytesPerSec = 0.0;' \
'        entry.lastTrafficAtMs = nowMs;' \
'        entry.openedTimestamp = msg.value(QStringLiteral("timestamp")).toString();' \
'' \
'        m_connections.insert(key, entry);' \
'' \
'        m_recentOpens.prepend(msg);' \
'        if (m_recentOpens.size() > kMaxRecentOpens) {' \
'            m_recentOpens.removeLast();' \
'        }' \
'        return;' \
'    }' \
'' \
'    if (type == QLatin1String("traffic_update")) {' \
'        const QJsonArray samples = msg.value(QStringLiteral("samples")).toArray();' \
'        for (const QJsonValue &val : samples) {' \
'            const QJsonObject sample = val.toObject();' \
'            const QString key = sample.value(QStringLiteral("key")).toString();' \
'            auto it = m_connections.find(key);' \
'            if (it == m_connections.end()) {' \
'                continue;' \
'            }' \
'            it->bytesSent = static_cast<quint64>(qMax<qint64>(0, sample.value(QStringLiteral("bytesSent")).toInteger()));' \
'            it->bytesReceived = static_cast<quint64>(qMax<qint64>(0, sample.value(QStringLiteral("bytesReceived")).toInteger()));' \
'            it->bytesPerSec = qMax(0.0, sample.value(QStringLiteral("bytesPerSec")).toDouble());' \
'            it->lastTrafficAtMs = nowMs;' \
'        }' \
'        return;' \
'    }' \
'' \
'    if (type == QLatin1String("connection_close")) {' \
'        const QString key = msg.value(QStringLiteral("key")).toString();' \
'        m_connections.remove(key);' \
'    }' \
'}' \
'' \
'void CliTelemetryModel::expireStaleRates(qint64 nowMs)' \
'{' \
'    for (auto it = m_connections.begin(); it != m_connections.end(); ++it) {' \
'        if (it->bytesPerSec > 0.0 && (nowMs - it->lastTrafficAtMs) >= kRateStaleMs) {' \
'            it->bytesPerSec = 0.0;' \
'        }' \
'    }' \
'}' \
'' \
'double CliTelemetryModel::totalBytesPerSec() const' \
'{' \
'    double total = 0.0;' \
'    for (const CliSocketEntry &conn : m_connections) {' \
'        total += conn.bytesPerSec;' \
'    }' \
'    return total;' \
'}' \
'' \
'quint64 CliTelemetryModel::totalBytes() const' \
'{' \
'    quint64 total = 0;' \
'    for (const CliSocketEntry &conn : m_connections) {' \
'        total += conn.totalBytes();' \
'    }' \
'    return total;' \
'}' \
'' \
'QList<CliSocketEntry> CliTelemetryModel::sortedSockets() const' \
'{' \
'    QList<CliSocketEntry> list = m_connections.values();' \
'    std::sort(list.begin(), list.end(), [](const CliSocketEntry &a, const CliSocketEntry &b) {' \
'        if (a.bytesPerSec != b.bytesPerSec) {' \
'            return a.bytesPerSec > b.bytesPerSec;' \
'        }' \
'        if (a.totalBytes() != b.totalBytes()) {' \
'            return a.totalBytes() > b.totalBytes();' \
'        }' \
'        return a.key < b.key;' \
'    });' \
'    return list;' \
'}' \
'' \
'void CliTelemetryModel::computeTopTalkers(int limit,' \
'                                          QList<CliTopTalker> &outProcesses,' \
'                                          QList<CliTopTalker> &outAsns) const' \
'{' \
'    outProcesses.clear();' \
'    outAsns.clear();' \
'' \
'    const quint64 allBytes = totalBytes();' \
'    const double allRate = totalBytesPerSec();' \
'    const int totalSockets = activeSocketCount();' \
'' \
'    struct Bucket {' \
'        QString label;' \
'        quint64 bytes{0};' \
'        double rate{0.0};' \
'        int count{0};' \
'    };' \
'' \
'    QHash<QString, Bucket> procMap;' \
'    QHash<QString, Bucket> asnMap;' \
'' \
'    for (const CliSocketEntry &conn : m_connections) {' \
'        const QString procLabel = conn.process.trimmed().isEmpty() ? QStringLiteral("unknown") : conn.process.trimmed();' \
'        const QString procKey = procLabel.toLower();' \
'        auto &p = procMap[procKey];' \
'        if (p.label.isEmpty()) {' \
'            p.label = procLabel;' \
'        }' \
'        p.bytes += conn.totalBytes();' \
'        p.rate += conn.bytesPerSec;' \
'        p.count += 1;' \
'' \
'        const QString asnLabel = formatAsnLabel(conn.asn, conn.org);' \
'        const QString asnKey = asnLabel.toLower();' \
'        auto &a = asnMap[asnKey];' \
'        if (a.label.isEmpty()) {' \
'            a.label = asnLabel;' \
'        }' \
'        a.bytes += conn.totalBytes();' \
'        a.rate += conn.bytesPerSec;' \
'        a.count += 1;' \
'    }' \
'' \
'    const auto toRanked = [&](const QHash<QString, Bucket> &map) -> QList<CliTopTalker> {' \
'        QList<CliTopTalker> ranked;' \
'        ranked.reserve(map.size());' \
'        for (const Bucket &b : map) {' \
'            CliTopTalker item;' \
'            item.label = b.label;' \
'            item.bytes = b.bytes;' \
'            item.bytesPerSec = b.rate;' \
'            item.share = computeTrafficShare(b.bytes, b.rate, allBytes, allRate, totalSockets);' \
'            item.socketCount = b.count;' \
'            ranked.append(item);' \
'        }' \
'        std::sort(ranked.begin(), ranked.end(), [](const CliTopTalker &a, const CliTopTalker &b) {' \
'            if (a.share != b.share) return a.share > b.share;' \
'            if (a.bytesPerSec != b.bytesPerSec) return a.bytesPerSec > b.bytesPerSec;' \
'            if (a.bytes != b.bytes) return a.bytes > b.bytes;' \
'            return a.label.compare(b.label, Qt::CaseInsensitive) < 0;' \
'        });' \
'        const int clampedLimit = qMax(1, limit);' \
'        if (ranked.size() > clampedLimit) {' \
'            ranked.resize(clampedLimit);' \
'        }' \
'        return ranked;' \
'    };' \
'' \
'    outProcesses = toRanked(procMap);' \
'    outAsns = toRanked(asnMap);' \
'}' \
'' \
'QJsonObject CliTelemetryModel::buildAiSnapshot(const QDateTime &capturedAtUtc) const' \
'{' \
'    QList<CliTopTalker> topProcesses;' \
'    QList<CliTopTalker> topAsns;' \
'    computeTopTalkers(5, topProcesses, topAsns);' \
'' \
'    const quint64 allBytes = totalBytes();' \
'    const double allRate = totalBytesPerSec();' \
'' \
'    QList<CliAnomaly> anomalies;' \
'    QSet<QString> seenAnomalyKeys;' \
'' \
'    const QList<CliSocketEntry> orderedSockets = sortedSockets();' \
'    for (const CliSocketEntry &conn : orderedSockets) {' \
'        const QString procName = conn.process.isEmpty() ? QStringLiteral("unknown") : conn.process;' \
'        const QString endpoint = formatEndpoint(conn.destIp, conn.destPort);' \
'        const QString asnLabel = formatAsnLabel(conn.asn, conn.org);' \
'' \
'        if (const auto portBadge = classifyPort(conn.destPort)) {' \
'            const QString aKey = QStringLiteral("port:") + conn.key;' \
'            if (!seenAnomalyKeys.contains(aKey)) {' \
'                seenAnomalyKeys.insert(aKey);' \
'                anomalies.append({conn.key, QStringLiteral("port"), portBadge->severity, portBadge->label,' \
'                                  QStringLiteral("%1 -> %2 (%3)").arg(procName, endpoint, asnLabel),' \
'                                  procName});' \
'            }' \
'        }' \
'' \
'        if (conn.bytesSent >= 64ULL * 1024ULL &&' \
'            conn.bytesSent > qMax<quint64>(conn.bytesReceived * 2ULL, 1ULL)) {' \
'            const QString aKey = QStringLiteral("up:") + conn.key;' \
'            if (!seenAnomalyKeys.contains(aKey)) {' \
'                seenAnomalyKeys.insert(aKey);' \
'                anomalies.append({conn.key, QStringLiteral("upload-heavy"), QStringLiteral("amber"),' \
'                                  QStringLiteral("UPLOAD >2x DOWN"),' \
'                                  QStringLiteral("%1 sent %2 vs %3 received (%4)")' \
'                                      .arg(procName, formatByteCount(static_cast<double>(conn.bytesSent)),' \
'                                           formatByteCount(static_cast<double>(conn.bytesReceived)), endpoint),' \
'                                  procName});' \
'            }' \
'        }' \
'' \
'        if (conn.pid <= 0 || procName.compare(QStringLiteral("unknown"), Qt::CaseInsensitive) == 0) {' \
'            const QString aKey = QStringLiteral("pid:") + conn.key;' \
'            if (!seenAnomalyKeys.contains(aKey)) {' \
'                seenAnomalyKeys.insert(aKey);' \
'                anomalies.append({conn.key, QStringLiteral("unattributed"), QStringLiteral("amber"),' \
'                                  QStringLiteral("UNATTRIBUTED PID"),' \
'                                  QStringLiteral("%1 (%2)").arg(endpoint, asnLabel),' \
'                                  procName});' \
'            }' \
'        }' \
'    }' \
'' \
'    for (const CliTopTalker &proc : topProcesses) {' \
'        if (proc.share >= 0.45 && proc.bytesPerSec > 0.0) {' \
'            anomalies.append({QStringLiteral("proc:") + proc.label.toLower(),' \
'                              QStringLiteral("high-share"),' \
'                              QStringLiteral("rose"),' \
'                              QStringLiteral("%1% SHARE").arg(std::round(proc.share * 100.0)),' \
'                              QStringLiteral("%1 driving %2 across %3 socket(s)")' \
'                                  .arg(proc.label, formatByteRate(proc.bytesPerSec)).arg(proc.socketCount),' \
'                              proc.label});' \
'        }' \
'    }' \
'' \
'    QJsonObject hostObj;' \
'    if (!m_host.city.isEmpty()) hostObj[QStringLiteral("city")] = m_host.city;' \
'    if (!m_host.country.isEmpty()) hostObj[QStringLiteral("country")] = m_host.country;' \
'    if (!m_host.publicIp.isEmpty()) hostObj[QStringLiteral("publicIp")] = m_host.publicIp;' \
'' \
'    QJsonObject totalsObj;' \
'    totalsObj[QStringLiteral("activeSockets")] = activeSocketCount();' \
'    totalsObj[QStringLiteral("decayingSockets")] = 0;' \
'    totalsObj[QStringLiteral("bytesPerSec")] = allRate;' \
'    totalsObj[QStringLiteral("cumulativeBytes")] = static_cast<qint64>(allBytes);' \
'' \
'    QJsonArray procArr;' \
'    for (const CliTopTalker &p : topProcesses) {' \
'        QJsonObject obj;' \
'        obj[QStringLiteral("process")] = p.label;' \
'        obj[QStringLiteral("rate")] = formatByteRate(p.bytesPerSec);' \
'        obj[QStringLiteral("bytes")] = formatByteCount(static_cast<double>(p.bytes));' \
'        obj[QStringLiteral("sharePct")] = std::round(p.share * 1000.0) / 10.0;' \
'        obj[QStringLiteral("sockets")] = p.socketCount;' \
'        procArr.append(obj);' \
'    }' \
'' \
'    QJsonArray asnArr;' \
'    for (const CliTopTalker &a : topAsns) {' \
'        QJsonObject obj;' \
'        obj[QStringLiteral("asn")] = a.label;' \
'        obj[QStringLiteral("rate")] = formatByteRate(a.bytesPerSec);' \
'        obj[QStringLiteral("bytes")] = formatByteCount(static_cast<double>(a.bytes));' \
'        obj[QStringLiteral("sharePct")] = std::round(a.share * 1000.0) / 10.0;' \
'        obj[QStringLiteral("sockets")] = a.socketCount;' \
'        asnArr.append(obj);' \
'    }' \
'' \
'    QJsonArray anomalyArr;' \
'    for (qsizetype i = 0; i < qMin<qsizetype>(8, anomalies.size()); ++i) {' \
'        const CliAnomaly &a = anomalies.at(i);' \
'        QJsonObject obj;' \
'        obj[QStringLiteral("key")] = a.key;' \
'        obj[QStringLiteral("kind")] = a.kind;' \
'        obj[QStringLiteral("severity")] = a.severity;' \
'        obj[QStringLiteral("label")] = a.label;' \
'        obj[QStringLiteral("detail")] = a.detail;' \
'        if (!a.process.isEmpty()) {' \
'            obj[QStringLiteral("process")] = a.process;' \
'        }' \
'        anomalyArr.append(obj);' \
'    }' \
'' \
'    QJsonArray notableArr;' \
'    for (qsizetype i = 0; i < qMin<qsizetype>(8, orderedSockets.size()); ++i) {' \
'        const CliSocketEntry &conn = orderedSockets.at(i);' \
'        const QString procName = conn.process.isEmpty() ? QStringLiteral("unknown") : conn.process;' \
'        QJsonObject obj;' \
'        obj[QStringLiteral("process")] = procName;' \
'        if (!conn.rawProcess.isEmpty() && conn.rawProcess != procName) {' \
'            obj[QStringLiteral("rawProcess")] = conn.rawProcess;' \
'        }' \
'        obj[QStringLiteral("pid")] = conn.pid;' \
'        obj[QStringLiteral("endpoint")] = formatEndpoint(conn.destIp, conn.destPort);' \
'        obj[QStringLiteral("asn")] = formatAsnLabel(conn.asn, conn.org);' \
'        obj[QStringLiteral("location")] = formatLocation(conn.city, conn.country);' \
'        obj[QStringLiteral("sent")] = formatByteCount(static_cast<double>(conn.bytesSent));' \
'        obj[QStringLiteral("received")] = formatByteCount(static_cast<double>(conn.bytesReceived));' \
'        obj[QStringLiteral("rate")] = formatByteRate(conn.bytesPerSec);' \
'        if (const auto badge = classifyPort(conn.destPort)) {' \
'            obj[QStringLiteral("portTag")] = badge->label;' \
'        }' \
'        if (!conn.cmdline.isEmpty()) {' \
'            obj[QStringLiteral("cmdline")] = conn.cmdline.left(120);' \
'        }' \
'        notableArr.append(obj);' \
'    }' \
'' \
'    QJsonArray recentArr;' \
'    QSet<QString> recentSeen;' \
'    for (const QJsonObject &evt : m_recentOpens) {' \
'        const QString proc = evt.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));' \
'        const QString destIp = evt.value(QStringLiteral("destIp")).toString();' \
'        const quint16 destPort = static_cast<quint16>(evt.value(QStringLiteral("destPort")).toInt());' \
'        const quint32 asn = static_cast<quint32>(qMax<qint64>(0, evt.value(QStringLiteral("asn")).toInteger()));' \
'        const QString org = evt.value(QStringLiteral("org")).toString();' \
'        const QString city = evt.value(QStringLiteral("city")).toString();' \
'        const QString entry = QStringLiteral("%1 -> %2 (%3, %4)")' \
'            .arg(proc, formatEndpoint(destIp, destPort), formatAsnLabel(asn, org),' \
'                 city.isEmpty() ? QStringLiteral("??") : city);' \
'        if (!recentSeen.contains(entry)) {' \
'            recentSeen.insert(entry);' \
'            recentArr.append(entry);' \
'            if (recentArr.size() >= 6) {' \
'                break;' \
'            }' \
'        }' \
'    }' \
'' \
'    QJsonObject snapshot;' \
'    snapshot[QStringLiteral("capturedAt")] = capturedAtUtc.toUTC().toString(Qt::ISODateWithMs);' \
'    snapshot[QStringLiteral("host")] = hostObj;' \
'    snapshot[QStringLiteral("totals")] = totalsObj;' \
'    snapshot[QStringLiteral("topProcesses")] = procArr;' \
'    snapshot[QStringLiteral("topAsns")] = asnArr;' \
'    snapshot[QStringLiteral("anomalies")] = anomalyArr;' \
'    snapshot[QStringLiteral("notableSockets")] = notableArr;' \
'    snapshot[QStringLiteral("recentDestinations")] = recentArr;' \
'    return snapshot;' \
'}' \
'' \
'std::optional<CliPortBadge> CliTelemetryModel::classifyPort(quint16 port)' \
'{' \
'    if (port == 0) {' \
'        return std::nullopt;' \
'    }' \
'' \
'    if ((port >= 6881 && port <= 6889) || port == 51413) {' \
'        return CliPortBadge{port, QStringLiteral("P2P"),' \
'                            QStringLiteral(":%1 [P2P]").arg(port), QStringLiteral("amber")};' \
'    }' \
'' \
'    switch (port) {' \
'    case 21:' \
'        return CliPortBadge{port, QStringLiteral("FTP"), QStringLiteral(":21 [FTP]"), QStringLiteral("rose")};' \
'    case 22:' \
'        return CliPortBadge{port, QStringLiteral("SSH"), QStringLiteral(":22 [SSH]"), QStringLiteral("amber")};' \
'    case 23:' \
'        return CliPortBadge{port, QStringLiteral("TELNET"), QStringLiteral(":23 [TELNET]"), QStringLiteral("rose")};' \
'    case 1080:' \
'    case 3128:' \
'        return CliPortBadge{port, QStringLiteral("PROXY"),' \
'                            QStringLiteral(":%1 [PROXY]").arg(port), QStringLiteral("amber")};' \
'    case 3389:' \
'        return CliPortBadge{port, QStringLiteral("RDP"), QStringLiteral(":3389 [RDP]"), QStringLiteral("rose")};' \
'    case 5900:' \
'    case 5901:' \
'        return CliPortBadge{port, QStringLiteral("VNC"),' \
'                            QStringLiteral(":%1 [VNC]").arg(port), QStringLiteral("rose")};' \
'    case 6667:' \
'    case 6697:' \
'        return CliPortBadge{port, QStringLiteral("IRC"),' \
'                            QStringLiteral(":%1 [IRC]").arg(port), QStringLiteral("amber")};' \
'    case 8000:' \
'    case 8080:' \
'    case 8443:' \
'    case 8888:' \
'        return CliPortBadge{port, QStringLiteral("ALT-HTTP"),' \
'                            QStringLiteral(":%1 [ALT-HTTP]").arg(port), QStringLiteral("rose")};' \
'    case 9050:' \
'    case 9150:' \
'        return CliPortBadge{port, QStringLiteral("TOR"),' \
'                            QStringLiteral(":%1 [TOR]").arg(port), QStringLiteral("rose")};' \
'    default:' \
'        return std::nullopt;' \
'    }' \
'}' \
'' \
'QString CliTelemetryModel::formatAsnLabel(quint32 asn, const QString &org)' \
'{' \
'    const QString trimmed = org.trimmed();' \
'    if (asn > 0 && !trimmed.isEmpty()) {' \
'        return QStringLiteral("AS%1 %2").arg(asn).arg(trimmed);' \
'    }' \
'    if (asn > 0) {' \
'        return QStringLiteral("AS%1").arg(asn);' \
'    }' \
'    if (!trimmed.isEmpty()) {' \
'        return trimmed;' \
'    }' \
'    return QStringLiteral("Unknown ASN");' \
'}' \
'' \
'QString CliTelemetryModel::formatByteCount(double bytes)' \
'{' \
'    if (bytes < 1024.0) {' \
'        return QStringLiteral("%1 B").arg(qRound64(bytes));' \
'    }' \
'    if (bytes < 1024.0 * 1024.0) {' \
'        return QStringLiteral("%1 KB").arg(bytes / 1024.0, 0, '\''f'\'', 1);' \
'    }' \
'    if (bytes < 1024.0 * 1024.0 * 1024.0) {' \
'        return QStringLiteral("%1 MB").arg(bytes / (1024.0 * 1024.0), 0, '\''f'\'', 2);' \
'    }' \
'    return QStringLiteral("%1 GB").arg(bytes / (1024.0 * 1024.0 * 1024.0), 0, '\''f'\'', 2);' \
'}' \
'' \
'QString CliTelemetryModel::formatByteRate(double bytesPerSec)' \
'{' \
'    return formatByteCount(bytesPerSec) + QStringLiteral("/s");' \
'}' \
'' \
'QString CliTelemetryModel::formatEndpoint(const QString &ip, quint16 port)' \
'{' \
'    if (ip.contains(QLatin1Char('\'':'\''))) {' \
'        return QStringLiteral("[%1]:%2").arg(ip).arg(port);' \
'    }' \
'    return QStringLiteral("%1:%2").arg(ip).arg(port);' \
'}' \
'' \
'double CliTelemetryModel::computeTrafficShare(quint64 bytes,' \
'                                              double bytesPerSec,' \
'                                              quint64 totalBytes,' \
'                                              double totalBytesPerSec,' \
'                                              int totalSocketCount)' \
'{' \
'    if (totalBytesPerSec > 0.0) {' \
'        const double rateShare = bytesPerSec / totalBytesPerSec;' \
'        const double byteShare = totalBytes > 0 ? static_cast<double>(bytes) / static_cast<double>(totalBytes) : 0.0;' \
'        return rateShare * 0.8 + byteShare * 0.2;' \
'    }' \
'    if (totalBytes > 0) {' \
'        return static_cast<double>(bytes) / static_cast<double>(totalBytes);' \
'    }' \
'    return totalSocketCount > 0 ? 1.0 / static_cast<double>(totalSocketCount) : 0.0;' \
'}' \
'' \
'QString CliTelemetryModel::formatTailLine(const QJsonObject &openMsg)' \
'{' \
'    const QString tsRaw = openMsg.value(QStringLiteral("timestamp")).toString();' \
'    const QDateTime parsed = QDateTime::fromString(tsRaw, Qt::ISODateWithMs);' \
'    const QString timeStr = parsed.isValid()' \
'        ? parsed.toLocalTime().toString(QStringLiteral("HH:mm:ss"))' \
'        : QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss"));' \
'' \
'    const QString proc = openMsg.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));' \
'    const qint64 pid = openMsg.value(QStringLiteral("pid")).toInteger(-1);' \
'    const QString localIp = openMsg.value(QStringLiteral("localIp")).toString();' \
'    const quint16 localPort = static_cast<quint16>(openMsg.value(QStringLiteral("localPort")).toInt());' \
'    const QString destIp = openMsg.value(QStringLiteral("destIp")).toString();' \
'    const quint16 destPort = static_cast<quint16>(openMsg.value(QStringLiteral("destPort")).toInt());' \
'    const QString city = openMsg.value(QStringLiteral("city")).toString();' \
'    const QString country = openMsg.value(QStringLiteral("country")).toString();' \
'    const quint32 asn = static_cast<quint32>(qMax<qint64>(0, openMsg.value(QStringLiteral("asn")).toInteger()));' \
'    const QString org = openMsg.value(QStringLiteral("org")).toString();' \
'' \
'    const QString procTag = pid > 0' \
'        ? QStringLiteral("[%1:%2]").arg(proc).arg(pid)' \
'        : QStringLiteral("[%1]").arg(proc);' \
'    const QString asnLabel = formatAsnLabel(asn, org);' \
'    const QString locLabel = formatLocation(city, country);' \
'' \
'    QString line = QStringLiteral("%1 %2 %3 -> %4 (%5 - %6)")' \
'        .arg(timeStr, procTag, formatEndpoint(localIp, localPort),' \
'             formatEndpoint(destIp, destPort), locLabel, asnLabel);' \
'' \
'    if (const auto badge = classifyPort(destPort)) {' \
'        line += QStringLiteral(" [%1]").arg(badge->tag);' \
'    }' \
'' \
'    return line;' \
'}' \
> "${DAEMON_DIR}/src/cli/CliTelemetryModel.cpp"

# ---------------------------------------------------------------------------
# 3. daemon/netmon-daemon/src/cli/main.cpp
# ---------------------------------------------------------------------------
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
'        readBuffer.append(socket.readAll());' \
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
'        if (cmd == QLatin1String("top") || cmd == QLatin1String("tail")) {' \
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
'            unsigned char b = 0;' \
'            while (::read(g_signalFds[1], &b, sizeof(b)) > 0) {' \
'            }' \
'            restoreCursor();' \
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

# ---------------------------------------------------------------------------
# 4. daemon/netmon-daemon/tests/TestCliModel.cpp
# ---------------------------------------------------------------------------
printf '%s\n' \
'/**' \
' * @file TestCliModel.cpp' \
' * @brief QtTest unit suite covering CliTelemetryModel port classification, NDJSON' \
' *        frame ingestion, tail formatting, Top Talkers ranking, and AI snapshot output.' \
' */' \
'#include <QDateTime>' \
'#include <QJsonArray>' \
'#include <QJsonObject>' \
'#include <QObject>' \
'#include <QtTest>' \
'' \
'#include "CliTelemetryModel.h"' \
'' \
'class CliModelTest : public QObject' \
'{' \
'    Q_OBJECT' \
'' \
'private slots:' \
'    void testPortClassificationAndFormatting();' \
'    void testIngestionRankingAndSnapshot();' \
'};' \
'' \
'void CliModelTest::testPortClassificationAndFormatting()' \
'{' \
'    QVERIFY(!CliTelemetryModel::classifyPort(443).has_value());' \
'' \
'    const auto p2p = CliTelemetryModel::classifyPort(6881);' \
'    QVERIFY(p2p.has_value());' \
'    QCOMPARE(p2p->tag, QStringLiteral("P2P"));' \
'    QCOMPARE(p2p->severity, QStringLiteral("amber"));' \
'' \
'    const auto altHttp = CliTelemetryModel::classifyPort(8080);' \
'    QVERIFY(altHttp.has_value());' \
'    QCOMPARE(altHttp->tag, QStringLiteral("ALT-HTTP"));' \
'    QCOMPARE(altHttp->severity, QStringLiteral("rose"));' \
'' \
'    QJsonObject openMsg;' \
'    openMsg[QStringLiteral("type")] = QStringLiteral("connection_open");' \
'    openMsg[QStringLiteral("timestamp")] = QStringLiteral("2026-12-28T16:42:01.000Z");' \
'    openMsg[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");' \
'    openMsg[QStringLiteral("localPort")] = 51842;' \
'    openMsg[QStringLiteral("destIp")] = QStringLiteral("104.21.48.12");' \
'    openMsg[QStringLiteral("destPort")] = 6881;' \
'    openMsg[QStringLiteral("process")] = QStringLiteral("stremio");' \
'    openMsg[QStringLiteral("pid")] = 18432;' \
'    openMsg[QStringLiteral("city")] = QStringLiteral("Frankfurt");' \
'    openMsg[QStringLiteral("country")] = QStringLiteral("DE");' \
'    openMsg[QStringLiteral("asn")] = 13335;' \
'    openMsg[QStringLiteral("org")] = QStringLiteral("Cloudflare");' \
'' \
'    const QString line = CliTelemetryModel::formatTailLine(openMsg);' \
'    QVERIFY(line.contains(QStringLiteral("[stremio:18432] 192.168.1.24:51842 -> 104.21.48.12:6881")));' \
'    QVERIFY(line.contains(QStringLiteral("(Frankfurt, DE - AS13335 Cloudflare) [P2P]")));' \
'}' \
'' \
'void CliModelTest::testIngestionRankingAndSnapshot()' \
'{' \
'    CliTelemetryModel model;' \
'' \
'    QJsonObject host;' \
'    host[QStringLiteral("type")] = QStringLiteral("host_info");' \
'    host[QStringLiteral("publicIp")] = QStringLiteral("198.51.100.10");' \
'    host[QStringLiteral("city")] = QStringLiteral("Toronto");' \
'    host[QStringLiteral("country")] = QStringLiteral("CA");' \
'    host[QStringLiteral("asn")] = 577;' \
'    host[QStringLiteral("org")] = QStringLiteral("Bell Canada");' \
'    host[QStringLiteral("isValid")] = true;' \
'    model.applyMessage(host, 100);' \
'' \
'    QJsonObject open1;' \
'    open1[QStringLiteral("type")] = QStringLiteral("connection_open");' \
'    open1[QStringLiteral("key")] = QStringLiteral("192.168.1.24:50000->1.1.1.1:443");' \
'    open1[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");' \
'    open1[QStringLiteral("localPort")] = 50000;' \
'    open1[QStringLiteral("destIp")] = QStringLiteral("1.1.1.1");' \
'    open1[QStringLiteral("destPort")] = 443;' \
'    open1[QStringLiteral("process")] = QStringLiteral("firefox");' \
'    open1[QStringLiteral("pid")] = 4242;' \
'    open1[QStringLiteral("city")] = QStringLiteral("Sydney");' \
'    open1[QStringLiteral("country")] = QStringLiteral("AU");' \
'    open1[QStringLiteral("asn")] = 13335;' \
'    open1[QStringLiteral("org")] = QStringLiteral("Cloudflare");' \
'    open1[QStringLiteral("bytesSent")] = 1024;' \
'    open1[QStringLiteral("bytesReceived")] = 2048;' \
'    model.applyMessage(open1, 200);' \
'' \
'    QJsonObject open2;' \
'    open2[QStringLiteral("type")] = QStringLiteral("connection_open");' \
'    open2[QStringLiteral("key")] = QStringLiteral("192.168.1.24:50001->203.0.113.5:8080");' \
'    open2[QStringLiteral("localIp")] = QStringLiteral("192.168.1.24");' \
'    open2[QStringLiteral("localPort")] = 50001;' \
'    open2[QStringLiteral("destIp")] = QStringLiteral("203.0.113.5");' \
'    open2[QStringLiteral("destPort")] = 8080;' \
'    open2[QStringLiteral("process")] = QStringLiteral("unknown");' \
'    open2[QStringLiteral("pid")] = -1;' \
'    open2[QStringLiteral("bytesSent")] = 100000;' \
'    open2[QStringLiteral("bytesReceived")] = 5000;' \
'    model.applyMessage(open2, 200);' \
'' \
'    QJsonObject sample1;' \
'    sample1[QStringLiteral("key")] = open1.value(QStringLiteral("key"));' \
'    sample1[QStringLiteral("bytesSent")] = 4096;' \
'    sample1[QStringLiteral("bytesReceived")] = 1048576;' \
'    sample1[QStringLiteral("bytesPerSec")] = 524288.0;' \
'' \
'    QJsonObject traffic;' \
'    traffic[QStringLiteral("type")] = QStringLiteral("traffic_update");' \
'    traffic[QStringLiteral("samples")] = QJsonArray{sample1};' \
'    model.applyMessage(traffic, 1000);' \
'' \
'    QCOMPARE(model.activeSocketCount(), 2);' \
'    QCOMPARE(model.totalBytesPerSec(), 524288.0);' \
'' \
'    const QJsonObject snap = model.buildAiSnapshot(QDateTime::fromString(QStringLiteral("2026-12-28T12:00:00.000Z"), Qt::ISODateWithMs));' \
'    QCOMPARE(snap.value(QStringLiteral("totals")).toObject().value(QStringLiteral("activeSockets")).toInt(), 2);' \
'    QCOMPARE(snap.value(QStringLiteral("host")).toObject().value(QStringLiteral("city")).toString(), QStringLiteral("Toronto"));' \
'    QVERIFY(!snap.value(QStringLiteral("anomalies")).toArray().isEmpty());' \
'    QCOMPARE(snap.value(QStringLiteral("topProcesses")).toArray().at(0).toObject().value(QStringLiteral("process")).toString(),' \
'             QStringLiteral("firefox"));' \
'' \
'    model.expireStaleRates(1000 + CliTelemetryModel::kRateStaleMs);' \
'    QCOMPARE(model.totalBytesPerSec(), 0.0);' \
'' \
'    QJsonObject close2;' \
'    close2[QStringLiteral("type")] = QStringLiteral("connection_close");' \
'    close2[QStringLiteral("key")] = open2.value(QStringLiteral("key"));' \
'    model.applyMessage(close2, 4000);' \
'    QCOMPARE(model.activeSocketCount(), 1);' \
'}' \
'' \
'QTEST_MAIN(CliModelTest)' \
'#include "TestCliModel.moc"' \
> "${DAEMON_DIR}/tests/TestCliModel.cpp"

# ---------------------------------------------------------------------------
# 5. daemon/netmon-daemon/CMakeLists.txt
# ---------------------------------------------------------------------------
printf '%s\n' \
'cmake_minimum_required(VERSION 3.22)' \
'project(netmon-daemon-fc LANGUAGES CXX)' \
'' \
'set(CMAKE_CXX_STANDARD 20)' \
'set(CMAKE_CXX_STANDARD_REQUIRED ON)' \
'' \
'# Export compile commands for clangd / VS Code IntelliSense' \
'set(CMAKE_EXPORT_COMPILE_COMMANDS ON)' \
'' \
'find_package(Qt6 REQUIRED COMPONENTS Core Network WebSockets Test)' \
'find_package(PkgConfig REQUIRED)' \
'pkg_check_modules(MAXMIND REQUIRED libmaxminddb)' \
'' \
'include(CTest)' \
'include(GNUInstallDirs)' \
'qt_standard_project_setup()' \
'' \
'# Shared core library reused by both netmon-daemon-fc and CTest unit suites' \
'add_library(netmon-core STATIC' \
'    src/TelemetryServer.h' \
'    src/TelemetryServer.cpp' \
'    src/GeoResolver.h' \
'    src/GeoResolver.cpp' \
'    src/ConnectionMonitor.h' \
'    src/ConnectionMonitor.cpp' \
'    src/HostOriginResolver.h' \
'    src/HostOriginResolver.cpp' \
'    src/SystemdNotifier.h' \
'    src/SystemdNotifier.cpp' \
')' \
'' \
'target_link_libraries(netmon-core PUBLIC' \
'    Qt6::Core' \
'    Qt6::Network' \
'    Qt6::WebSockets' \
'    ${MAXMIND_LIBRARIES}' \
')' \
'' \
'target_include_directories(netmon-core PUBLIC' \
'    ${MAXMIND_INCLUDE_DIRS}' \
'    ${CMAKE_CURRENT_SOURCE_DIR}/src' \
')' \
'' \
'add_executable(netmon-daemon-fc' \
'    src/main.cpp' \
')' \
'' \
'target_link_libraries(netmon-daemon-fc PRIVATE' \
'    netmon-core' \
')' \
'' \
'# Shared CLI telemetry model reused by netmon-cli and CTest' \
'add_library(netmon-cli-core STATIC' \
'    src/cli/CliTelemetryModel.h' \
'    src/cli/CliTelemetryModel.cpp' \
')' \
'' \
'target_link_libraries(netmon-cli-core PUBLIC' \
'    Qt6::Core' \
')' \
'' \
'target_include_directories(netmon-cli-core PUBLIC' \
'    ${CMAKE_CURRENT_SOURCE_DIR}/src/cli' \
')' \
'' \
'add_executable(netmon-cli' \
'    src/cli/main.cpp' \
')' \
'' \
'target_link_libraries(netmon-cli PRIVATE' \
'    netmon-cli-core' \
'    Qt6::Network' \
')' \
'' \
'install(TARGETS netmon-daemon-fc netmon-cli' \
'    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}' \
')' \
'' \
'if(BUILD_TESTING)' \
'    add_executable(test_connection_monitor' \
'        tests/TestConnectionMonitor.cpp' \
'    )' \
'    target_link_libraries(test_connection_monitor PRIVATE' \
'        netmon-core' \
'        Qt6::Test' \
'    )' \
'    add_test(NAME ConnectionMonitorTest COMMAND test_connection_monitor)' \
'' \
'    add_executable(test_geo_and_server' \
'        tests/TestGeoAndServer.cpp' \
'    )' \
'    target_link_libraries(test_geo_and_server PRIVATE' \
'        netmon-core' \
'        Qt6::Test' \
'    )' \
'    add_test(NAME GeoAndServerTest COMMAND test_geo_and_server)' \
'' \
'    add_executable(test_cli_model' \
'        tests/TestCliModel.cpp' \
'    )' \
'    target_link_libraries(test_cli_model PRIVATE' \
'        netmon-cli-core' \
'        Qt6::Test' \
'    )' \
'    add_test(NAME CliModelTest COMMAND test_cli_model)' \
'endif()' \
'' \
'# Keep compile_commands.json symlinked in root so language servers never break' \
'if(EXISTS "${CMAKE_BINARY_DIR}/compile_commands.json")' \
'    file(CREATE_LINK' \
'        "${CMAKE_BINARY_DIR}/compile_commands.json"' \
'        "${CMAKE_SOURCE_DIR}/compile_commands.json"' \
'        COPY_ON_ERROR SYMBOLIC)' \
'endif()' \
> "${DAEMON_DIR}/CMakeLists.txt"

echo "Done creating netmon-cli and CTest suite."