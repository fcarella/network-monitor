/**
 * @file CliTelemetryModel.cpp
 * @brief Implementation of CliTelemetryModel. See CliTelemetryModel.h for contracts.
 */
#include "CliTelemetryModel.h"

#include <QSet>
#include <algorithm>
#include <cmath>

namespace {

constexpr int kMaxRecentOpens = 30;

QString formatLocation(const QString &city, const QString &country)
{
    const QString c = city.trimmed().isEmpty() ? QStringLiteral("Unknown") : city.trimmed();
    const QString cc = country.trimmed().isEmpty() ? QStringLiteral("??") : country.trimmed();
    return QStringLiteral("%1, %2").arg(c, cc);
}

} // namespace

void CliTelemetryModel::clear()
{
    m_host = CliHostInfo{};
    m_connections.clear();
    m_recentOpens.clear();
}

void CliTelemetryModel::applyMessage(const QJsonObject &msg, qint64 nowMs)
{
    const QString type = msg.value(QStringLiteral("type")).toString();

    if (type == QLatin1String("host_info")) {
        m_host.publicIp = msg.value(QStringLiteral("publicIp")).toString();
        m_host.latitude = msg.value(QStringLiteral("latitude")).toDouble();
        m_host.longitude = msg.value(QStringLiteral("longitude")).toDouble();
        m_host.city = msg.value(QStringLiteral("city")).toString();
        m_host.country = msg.value(QStringLiteral("country")).toString();
        m_host.asn = static_cast<quint32>(qMax<qint64>(0, msg.value(QStringLiteral("asn")).toInteger()));
        m_host.org = msg.value(QStringLiteral("org")).toString();
        m_host.isValid = msg.value(QStringLiteral("isValid")).toBool(true);
        return;
    }

    if (type == QLatin1String("connection_open")) {
        const QString key = msg.value(QStringLiteral("key")).toString();
        if (key.isEmpty()) {
            return;
        }

        CliSocketEntry entry;
        entry.key = key;
        entry.localIp = msg.value(QStringLiteral("localIp")).toString();
        entry.localPort = static_cast<quint16>(msg.value(QStringLiteral("localPort")).toInt());
        entry.destIp = msg.value(QStringLiteral("destIp")).toString();
        entry.destPort = static_cast<quint16>(msg.value(QStringLiteral("destPort")).toInt());
        entry.process = msg.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));
        entry.rawProcess = msg.value(QStringLiteral("rawProcess")).toString();
        entry.cmdline = msg.value(QStringLiteral("cmdline")).toString();
        entry.pid = msg.value(QStringLiteral("pid")).toInteger(-1);
        entry.state = msg.value(QStringLiteral("state")).toString();
        entry.city = msg.value(QStringLiteral("city")).toString();
        entry.country = msg.value(QStringLiteral("country")).toString();
        entry.asn = static_cast<quint32>(qMax<qint64>(0, msg.value(QStringLiteral("asn")).toInteger()));
        entry.org = msg.value(QStringLiteral("org")).toString();
        entry.bytesSent = static_cast<quint64>(qMax<qint64>(0, msg.value(QStringLiteral("bytesSent")).toInteger()));
        entry.bytesReceived = static_cast<quint64>(qMax<qint64>(0, msg.value(QStringLiteral("bytesReceived")).toInteger()));
        entry.bytesPerSec = 0.0;
        entry.lastTrafficAtMs = nowMs;
        entry.openedTimestamp = msg.value(QStringLiteral("timestamp")).toString();

        m_connections.insert(key, entry);

        m_recentOpens.prepend(msg);
        if (m_recentOpens.size() > kMaxRecentOpens) {
            m_recentOpens.removeLast();
        }
        return;
    }

    if (type == QLatin1String("traffic_update")) {
        const QJsonArray samples = msg.value(QStringLiteral("samples")).toArray();
        for (const QJsonValue &val : samples) {
            const QJsonObject sample = val.toObject();
            const QString key = sample.value(QStringLiteral("key")).toString();
            auto it = m_connections.find(key);
            if (it == m_connections.end()) {
                continue;
            }
            it->bytesSent = static_cast<quint64>(qMax<qint64>(0, sample.value(QStringLiteral("bytesSent")).toInteger()));
            it->bytesReceived = static_cast<quint64>(qMax<qint64>(0, sample.value(QStringLiteral("bytesReceived")).toInteger()));
            it->bytesPerSec = qMax(0.0, sample.value(QStringLiteral("bytesPerSec")).toDouble());
            it->lastTrafficAtMs = nowMs;
        }
        return;
    }

    if (type == QLatin1String("connection_close")) {
        const QString key = msg.value(QStringLiteral("key")).toString();
        m_connections.remove(key);
    }
}

void CliTelemetryModel::expireStaleRates(qint64 nowMs)
{
    for (auto it = m_connections.begin(); it != m_connections.end(); ++it) {
        if (it->bytesPerSec > 0.0 && (nowMs - it->lastTrafficAtMs) >= kRateStaleMs) {
            it->bytesPerSec = 0.0;
        }
    }
}

double CliTelemetryModel::totalBytesPerSec() const
{
    double total = 0.0;
    for (const CliSocketEntry &conn : m_connections) {
        total += conn.bytesPerSec;
    }
    return total;
}

quint64 CliTelemetryModel::totalBytes() const
{
    quint64 total = 0;
    for (const CliSocketEntry &conn : m_connections) {
        total += conn.totalBytes();
    }
    return total;
}

QList<CliSocketEntry> CliTelemetryModel::sortedSockets() const
{
    QList<CliSocketEntry> list = m_connections.values();
    std::sort(list.begin(), list.end(), [](const CliSocketEntry &a, const CliSocketEntry &b) {
        if (a.bytesPerSec != b.bytesPerSec) {
            return a.bytesPerSec > b.bytesPerSec;
        }
        if (a.totalBytes() != b.totalBytes()) {
            return a.totalBytes() > b.totalBytes();
        }
        return a.key < b.key;
    });
    return list;
}

void CliTelemetryModel::computeTopTalkers(int limit,
                                          QList<CliTopTalker> &outProcesses,
                                          QList<CliTopTalker> &outAsns) const
{
    outProcesses.clear();
    outAsns.clear();

    const quint64 allBytes = totalBytes();
    const double allRate = totalBytesPerSec();
    const int totalSockets = activeSocketCount();

    struct Bucket {
        QString label;
        quint64 bytes{0};
        double rate{0.0};
        int count{0};
    };

    QHash<QString, Bucket> procMap;
    QHash<QString, Bucket> asnMap;

    for (const CliSocketEntry &conn : m_connections) {
        const QString procLabel = conn.process.trimmed().isEmpty() ? QStringLiteral("unknown") : conn.process.trimmed();
        const QString procKey = procLabel.toLower();
        auto &p = procMap[procKey];
        if (p.label.isEmpty()) {
            p.label = procLabel;
        }
        p.bytes += conn.totalBytes();
        p.rate += conn.bytesPerSec;
        p.count += 1;

        const QString asnLabel = formatAsnLabel(conn.asn, conn.org);
        const QString asnKey = asnLabel.toLower();
        auto &a = asnMap[asnKey];
        if (a.label.isEmpty()) {
            a.label = asnLabel;
        }
        a.bytes += conn.totalBytes();
        a.rate += conn.bytesPerSec;
        a.count += 1;
    }

    const auto toRanked = [&](const QHash<QString, Bucket> &map) -> QList<CliTopTalker> {
        QList<CliTopTalker> ranked;
        ranked.reserve(map.size());
        for (const Bucket &b : map) {
            CliTopTalker item;
            item.label = b.label;
            item.bytes = b.bytes;
            item.bytesPerSec = b.rate;
            item.share = computeTrafficShare(b.bytes, b.rate, allBytes, allRate, totalSockets);
            item.socketCount = b.count;
            ranked.append(item);
        }
        std::sort(ranked.begin(), ranked.end(), [](const CliTopTalker &a, const CliTopTalker &b) {
            if (a.share != b.share) return a.share > b.share;
            if (a.bytesPerSec != b.bytesPerSec) return a.bytesPerSec > b.bytesPerSec;
            if (a.bytes != b.bytes) return a.bytes > b.bytes;
            return a.label.compare(b.label, Qt::CaseInsensitive) < 0;
        });
        const int clampedLimit = qMax(1, limit);
        if (ranked.size() > clampedLimit) {
            ranked.resize(clampedLimit);
        }
        return ranked;
    };

    outProcesses = toRanked(procMap);
    outAsns = toRanked(asnMap);
}

QJsonObject CliTelemetryModel::buildAiSnapshot(const QDateTime &capturedAtUtc) const
{
    QList<CliTopTalker> topProcesses;
    QList<CliTopTalker> topAsns;
    computeTopTalkers(5, topProcesses, topAsns);

    const quint64 allBytes = totalBytes();
    const double allRate = totalBytesPerSec();

    QList<CliAnomaly> anomalies;
    QSet<QString> seenAnomalyKeys;

    const QList<CliSocketEntry> orderedSockets = sortedSockets();
    for (const CliSocketEntry &conn : orderedSockets) {
        const QString procName = conn.process.isEmpty() ? QStringLiteral("unknown") : conn.process;
        const QString endpoint = formatEndpoint(conn.destIp, conn.destPort);
        const QString asnLabel = formatAsnLabel(conn.asn, conn.org);

        if (const auto portBadge = classifyPort(conn.destPort)) {
            const QString aKey = QStringLiteral("port:") + conn.key;
            if (!seenAnomalyKeys.contains(aKey)) {
                seenAnomalyKeys.insert(aKey);
                anomalies.append({conn.key, QStringLiteral("port"), portBadge->severity, portBadge->label,
                                  QStringLiteral("%1 -> %2 (%3)").arg(procName, endpoint, asnLabel),
                                  procName});
            }
        }

        if (conn.bytesSent >= 64ULL * 1024ULL &&
            conn.bytesSent > qMax<quint64>(conn.bytesReceived * 2ULL, 1ULL)) {
            const QString aKey = QStringLiteral("up:") + conn.key;
            if (!seenAnomalyKeys.contains(aKey)) {
                seenAnomalyKeys.insert(aKey);
                anomalies.append({conn.key, QStringLiteral("upload-heavy"), QStringLiteral("amber"),
                                  QStringLiteral("UPLOAD >2x DOWN"),
                                  QStringLiteral("%1 sent %2 vs %3 received (%4)")
                                      .arg(procName, formatByteCount(static_cast<double>(conn.bytesSent)),
                                           formatByteCount(static_cast<double>(conn.bytesReceived)), endpoint),
                                  procName});
            }
        }

        if (conn.pid <= 0 || procName.compare(QStringLiteral("unknown"), Qt::CaseInsensitive) == 0) {
            const QString aKey = QStringLiteral("pid:") + conn.key;
            if (!seenAnomalyKeys.contains(aKey)) {
                seenAnomalyKeys.insert(aKey);
                anomalies.append({conn.key, QStringLiteral("unattributed"), QStringLiteral("amber"),
                                  QStringLiteral("UNATTRIBUTED PID"),
                                  QStringLiteral("%1 (%2)").arg(endpoint, asnLabel),
                                  procName});
            }
        }
    }

    for (const CliTopTalker &proc : topProcesses) {
        if (proc.share >= 0.45 && proc.bytesPerSec > 0.0) {
            anomalies.append({QStringLiteral("proc:") + proc.label.toLower(),
                              QStringLiteral("high-share"),
                              QStringLiteral("rose"),
                              QStringLiteral("%1% SHARE").arg(std::round(proc.share * 100.0)),
                              QStringLiteral("%1 driving %2 across %3 socket(s)")
                                  .arg(proc.label, formatByteRate(proc.bytesPerSec)).arg(proc.socketCount),
                              proc.label});
        }
    }

    QJsonObject hostObj;
    if (!m_host.city.isEmpty()) hostObj[QStringLiteral("city")] = m_host.city;
    if (!m_host.country.isEmpty()) hostObj[QStringLiteral("country")] = m_host.country;
    if (!m_host.publicIp.isEmpty()) hostObj[QStringLiteral("publicIp")] = m_host.publicIp;

    QJsonObject totalsObj;
    totalsObj[QStringLiteral("activeSockets")] = activeSocketCount();
    totalsObj[QStringLiteral("decayingSockets")] = 0;
    totalsObj[QStringLiteral("bytesPerSec")] = allRate;
    totalsObj[QStringLiteral("cumulativeBytes")] = static_cast<qint64>(allBytes);

    QJsonArray procArr;
    for (const CliTopTalker &p : topProcesses) {
        QJsonObject obj;
        obj[QStringLiteral("process")] = p.label;
        obj[QStringLiteral("rate")] = formatByteRate(p.bytesPerSec);
        obj[QStringLiteral("bytes")] = formatByteCount(static_cast<double>(p.bytes));
        obj[QStringLiteral("sharePct")] = std::round(p.share * 1000.0) / 10.0;
        obj[QStringLiteral("sockets")] = p.socketCount;
        procArr.append(obj);
    }

    QJsonArray asnArr;
    for (const CliTopTalker &a : topAsns) {
        QJsonObject obj;
        obj[QStringLiteral("asn")] = a.label;
        obj[QStringLiteral("rate")] = formatByteRate(a.bytesPerSec);
        obj[QStringLiteral("bytes")] = formatByteCount(static_cast<double>(a.bytes));
        obj[QStringLiteral("sharePct")] = std::round(a.share * 1000.0) / 10.0;
        obj[QStringLiteral("sockets")] = a.socketCount;
        asnArr.append(obj);
    }

    QJsonArray anomalyArr;
    for (qsizetype i = 0; i < qMin<qsizetype>(8, anomalies.size()); ++i) {
        const CliAnomaly &a = anomalies.at(i);
        QJsonObject obj;
        obj[QStringLiteral("key")] = a.key;
        obj[QStringLiteral("kind")] = a.kind;
        obj[QStringLiteral("severity")] = a.severity;
        obj[QStringLiteral("label")] = a.label;
        obj[QStringLiteral("detail")] = a.detail;
        if (!a.process.isEmpty()) {
            obj[QStringLiteral("process")] = a.process;
        }
        anomalyArr.append(obj);
    }

    QJsonArray notableArr;
    for (qsizetype i = 0; i < qMin<qsizetype>(8, orderedSockets.size()); ++i) {
        const CliSocketEntry &conn = orderedSockets.at(i);
        const QString procName = conn.process.isEmpty() ? QStringLiteral("unknown") : conn.process;
        QJsonObject obj;
        obj[QStringLiteral("process")] = procName;
        if (!conn.rawProcess.isEmpty() && conn.rawProcess != procName) {
            obj[QStringLiteral("rawProcess")] = conn.rawProcess;
        }
        obj[QStringLiteral("pid")] = conn.pid;
        obj[QStringLiteral("endpoint")] = formatEndpoint(conn.destIp, conn.destPort);
        obj[QStringLiteral("asn")] = formatAsnLabel(conn.asn, conn.org);
        obj[QStringLiteral("location")] = formatLocation(conn.city, conn.country);
        obj[QStringLiteral("sent")] = formatByteCount(static_cast<double>(conn.bytesSent));
        obj[QStringLiteral("received")] = formatByteCount(static_cast<double>(conn.bytesReceived));
        obj[QStringLiteral("rate")] = formatByteRate(conn.bytesPerSec);
        if (const auto badge = classifyPort(conn.destPort)) {
            obj[QStringLiteral("portTag")] = badge->label;
        }
        if (!conn.cmdline.isEmpty()) {
            obj[QStringLiteral("cmdline")] = conn.cmdline.left(120);
        }
        notableArr.append(obj);
    }

    QJsonArray recentArr;
    QSet<QString> recentSeen;
    for (const QJsonObject &evt : m_recentOpens) {
        const QString proc = evt.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));
        const QString destIp = evt.value(QStringLiteral("destIp")).toString();
        const quint16 destPort = static_cast<quint16>(evt.value(QStringLiteral("destPort")).toInt());
        const quint32 asn = static_cast<quint32>(qMax<qint64>(0, evt.value(QStringLiteral("asn")).toInteger()));
        const QString org = evt.value(QStringLiteral("org")).toString();
        const QString city = evt.value(QStringLiteral("city")).toString();
        const QString entry = QStringLiteral("%1 -> %2 (%3, %4)")
            .arg(proc, formatEndpoint(destIp, destPort), formatAsnLabel(asn, org),
                 city.isEmpty() ? QStringLiteral("??") : city);
        if (!recentSeen.contains(entry)) {
            recentSeen.insert(entry);
            recentArr.append(entry);
            if (recentArr.size() >= 6) {
                break;
            }
        }
    }

    QJsonObject snapshot;
    snapshot[QStringLiteral("capturedAt")] = capturedAtUtc.toUTC().toString(Qt::ISODateWithMs);
    snapshot[QStringLiteral("host")] = hostObj;
    snapshot[QStringLiteral("totals")] = totalsObj;
    snapshot[QStringLiteral("topProcesses")] = procArr;
    snapshot[QStringLiteral("topAsns")] = asnArr;
    snapshot[QStringLiteral("anomalies")] = anomalyArr;
    snapshot[QStringLiteral("notableSockets")] = notableArr;
    snapshot[QStringLiteral("recentDestinations")] = recentArr;
    return snapshot;
}

std::optional<CliPortBadge> CliTelemetryModel::classifyPort(quint16 port)
{
    if (port == 0) {
        return std::nullopt;
    }

    if ((port >= 6881 && port <= 6889) || port == 51413) {
        return CliPortBadge{port, QStringLiteral("P2P"),
                            QStringLiteral(":%1 [P2P]").arg(port), QStringLiteral("amber")};
    }

    switch (port) {
    case 21:
        return CliPortBadge{port, QStringLiteral("FTP"), QStringLiteral(":21 [FTP]"), QStringLiteral("rose")};
    case 22:
        return CliPortBadge{port, QStringLiteral("SSH"), QStringLiteral(":22 [SSH]"), QStringLiteral("amber")};
    case 23:
        return CliPortBadge{port, QStringLiteral("TELNET"), QStringLiteral(":23 [TELNET]"), QStringLiteral("rose")};
    case 1080:
    case 3128:
        return CliPortBadge{port, QStringLiteral("PROXY"),
                            QStringLiteral(":%1 [PROXY]").arg(port), QStringLiteral("amber")};
    case 3389:
        return CliPortBadge{port, QStringLiteral("RDP"), QStringLiteral(":3389 [RDP]"), QStringLiteral("rose")};
    case 5900:
    case 5901:
        return CliPortBadge{port, QStringLiteral("VNC"),
                            QStringLiteral(":%1 [VNC]").arg(port), QStringLiteral("rose")};
    case 6667:
    case 6697:
        return CliPortBadge{port, QStringLiteral("IRC"),
                            QStringLiteral(":%1 [IRC]").arg(port), QStringLiteral("amber")};
    case 8000:
    case 8080:
    case 8443:
    case 8888:
        return CliPortBadge{port, QStringLiteral("ALT-HTTP"),
                            QStringLiteral(":%1 [ALT-HTTP]").arg(port), QStringLiteral("rose")};
    case 9050:
    case 9150:
        return CliPortBadge{port, QStringLiteral("TOR"),
                            QStringLiteral(":%1 [TOR]").arg(port), QStringLiteral("rose")};
    default:
        return std::nullopt;
    }
}

QString CliTelemetryModel::formatAsnLabel(quint32 asn, const QString &org)
{
    const QString trimmed = org.trimmed();
    if (asn > 0 && !trimmed.isEmpty()) {
        return QStringLiteral("AS%1 %2").arg(asn).arg(trimmed);
    }
    if (asn > 0) {
        return QStringLiteral("AS%1").arg(asn);
    }
    if (!trimmed.isEmpty()) {
        return trimmed;
    }
    return QStringLiteral("Unknown ASN");
}

QString CliTelemetryModel::formatByteCount(double bytes)
{
    if (bytes < 1024.0) {
        return QStringLiteral("%1 B").arg(qRound64(bytes));
    }
    if (bytes < 1024.0 * 1024.0) {
        return QStringLiteral("%1 KB").arg(bytes / 1024.0, 0, 'f', 1);
    }
    if (bytes < 1024.0 * 1024.0 * 1024.0) {
        return QStringLiteral("%1 MB").arg(bytes / (1024.0 * 1024.0), 0, 'f', 2);
    }
    return QStringLiteral("%1 GB").arg(bytes / (1024.0 * 1024.0 * 1024.0), 0, 'f', 2);
}

QString CliTelemetryModel::formatByteRate(double bytesPerSec)
{
    return formatByteCount(bytesPerSec) + QStringLiteral("/s");
}

QString CliTelemetryModel::formatEndpoint(const QString &ip, quint16 port)
{
    if (ip.contains(QLatin1Char(':'))) {
        return QStringLiteral("[%1]:%2").arg(ip).arg(port);
    }
    return QStringLiteral("%1:%2").arg(ip).arg(port);
}

double CliTelemetryModel::computeTrafficShare(quint64 bytes,
                                              double bytesPerSec,
                                              quint64 totalBytes,
                                              double totalBytesPerSec,
                                              int totalSocketCount)
{
    if (totalBytesPerSec > 0.0) {
        const double rateShare = bytesPerSec / totalBytesPerSec;
        const double byteShare = totalBytes > 0 ? static_cast<double>(bytes) / static_cast<double>(totalBytes) : 0.0;
        return rateShare * 0.8 + byteShare * 0.2;
    }
    if (totalBytes > 0) {
        return static_cast<double>(bytes) / static_cast<double>(totalBytes);
    }
    return totalSocketCount > 0 ? 1.0 / static_cast<double>(totalSocketCount) : 0.0;
}

QString CliTelemetryModel::formatTailLine(const QJsonObject &openMsg)
{
    const QString tsRaw = openMsg.value(QStringLiteral("timestamp")).toString();
    const QDateTime parsed = QDateTime::fromString(tsRaw, Qt::ISODateWithMs);
    const QString timeStr = parsed.isValid()
        ? parsed.toLocalTime().toString(QStringLiteral("HH:mm:ss"))
        : QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss"));

    const QString proc = openMsg.value(QStringLiteral("process")).toString(QStringLiteral("unknown"));
    const qint64 pid = openMsg.value(QStringLiteral("pid")).toInteger(-1);
    const QString localIp = openMsg.value(QStringLiteral("localIp")).toString();
    const quint16 localPort = static_cast<quint16>(openMsg.value(QStringLiteral("localPort")).toInt());
    const QString destIp = openMsg.value(QStringLiteral("destIp")).toString();
    const quint16 destPort = static_cast<quint16>(openMsg.value(QStringLiteral("destPort")).toInt());
    const QString city = openMsg.value(QStringLiteral("city")).toString();
    const QString country = openMsg.value(QStringLiteral("country")).toString();
    const quint32 asn = static_cast<quint32>(qMax<qint64>(0, openMsg.value(QStringLiteral("asn")).toInteger()));
    const QString org = openMsg.value(QStringLiteral("org")).toString();

    const QString procTag = pid > 0
        ? QStringLiteral("[%1:%2]").arg(proc).arg(pid)
        : QStringLiteral("[%1]").arg(proc);
    const QString asnLabel = formatAsnLabel(asn, org);
    const QString locLabel = formatLocation(city, country);

    QString line = QStringLiteral("%1 %2 %3 -> %4 (%5 - %6)")
        .arg(timeStr, procTag, formatEndpoint(localIp, localPort),
             formatEndpoint(destIp, destPort), locLabel, asnLabel);

    if (const auto badge = classifyPort(destPort)) {
        line += QStringLiteral(" [%1]").arg(badge->tag);
    }

    return line;
}
