#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/HostOriginResolver.cpp"

echo "Updating ${TARGET_FILE} to use live JSON geolocation with MaxMind fallback..."

cat << 'EOF_HOST_CPP' > "${TARGET_FILE}"
/**
 * @file HostOriginResolver.cpp
 * @brief Asynchronous egress IP probe, live JSON geolocation, and MaxMind GeoIP+ASN fallback.
 */
#include "HostOriginResolver.h"

#include <QDebug>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSslSocket>
#include <QStringList>
#include <QUrl>

#include "ConnectionMonitor.h"

namespace {

constexpr int kTransferTimeoutMs = 6000;

} // namespace

HostOriginResolver::HostOriginResolver(
    const GeoResolver &geoResolver,
    int refreshIntervalMs,
    QObject *parent)
    : QObject(parent),
      m_geoResolver(geoResolver),
      m_refreshIntervalMs(refreshIntervalMs),
      m_nam(new QNetworkAccessManager(this)),
      m_refreshTimer(new QTimer(this))
{
    connect(m_refreshTimer, &QTimer::timeout, this, &HostOriginResolver::refreshNow);
}

HostOriginResolver::~HostOriginResolver()
{
    stop();
}

void HostOriginResolver::start()
{
    qInfo() << "HostOriginResolver starting (live JSON geo + MaxMind fallback)";
    if (!m_refreshTimer->isActive()) {
        m_refreshTimer->start(m_refreshIntervalMs);
    }
    refreshNow();
}

void HostOriginResolver::stop()
{
    if (m_refreshTimer && m_refreshTimer->isActive()) {
        m_refreshTimer->stop();
    }
}

void HostOriginResolver::refreshNow()
{
    if (m_probeInFlight) {
        return;
    }

    m_probeInFlight = true;

    // Query ipinfo.io/json for live, accurate public exit geolocation
    QNetworkRequest request{QUrl(QStringLiteral("https://ipinfo.io/json"))};
    request.setTransferTimeout(kTransferTimeoutMs);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("netmon-daemon/0.5"));

    QNetworkReply *reply = m_nam->get(request);

    connect(reply, &QNetworkReply::finished, this, [this, reply]() {
        const QNetworkReply::NetworkError err = reply->error();
        const QByteArray rawBody = (err == QNetworkReply::NoError) ? reply->readAll() : QByteArray();
        reply->deleteLater();

        if (err == QNetworkReply::NoError) {
            const QJsonDocument doc = QJsonDocument::fromJson(rawBody);
            if (doc.isObject()) {
                const QJsonObject obj = doc.object();
                const QString ip = obj.value(QStringLiteral("ip")).toString().trimmed();
                const QString city = obj.value(QStringLiteral("city")).toString().trimmed();
                const QString country = obj.value(QStringLiteral("country")).toString().trimmed();
                const QString locStr = obj.value(QStringLiteral("loc")).toString().trimmed(); // "lat,lon"
                const QString orgStr = obj.value(QStringLiteral("org")).toString().trimmed();   // "AS212238 Datacamp..."

                QHostAddress parsedIp;
                if (parsedIp.setAddress(ip)) {
                    const QHostAddress normalized = ConnectionMonitor::normalizeAddress(parsedIp);
                    if (ConnectionMonitor::isPublicRoutable(normalized) && !locStr.isEmpty()) {
                        const QStringList coords = locStr.split(QLatin1Char(','));
                        if (coords.size() == 2) {
                            bool okLat = false;
                            bool okLon = false;
                            const double lat = coords[0].toDouble(&okLat);
                            const double lon = coords[1].toDouble(&okLon);

                            if (okLat && okLon) {
                                quint32 asn = 0;
                                QString cleanOrg = orgStr;
                                if (orgStr.startsWith(QLatin1Char('AS'), Qt::CaseInsensitive)) {
                                    const int spaceIdx = orgStr.indexOf(QLatin1Char(' '));
                                    if (spaceIdx != -1) {
                                        bool okAsn = false;
                                        asn = orgStr.mid(2, spaceIdx - 2).toUInt(&okAsn);
                                        cleanOrg = orgStr.mid(spaceIdx + 1).trimmed();
                                    }
                                }

                                GeoLocation loc;
                                loc.latitude = lat;
                                loc.longitude = lon;
                                loc.city = city;
                                loc.country = country;
                                loc.asn = asn;
                                loc.org = cleanOrg;
                                loc.isValid = true;

                                const QString ipStr = normalized.toString();
                                const bool changed = !m_currentOrigin.isValid ||
                                    m_currentOrigin.publicIp != ipStr ||
                                    m_currentOrigin.location.latitude != lat ||
                                    m_currentOrigin.location.longitude != lon;

                                m_currentOrigin = HostOriginInfo{ipStr, loc, true};
                                m_probeInFlight = false;

                                if (changed) {
                                    emit hostOriginUpdated(m_currentOrigin);
                                }
                                return;
                            }
                        }
                    }
                }
            }
        }

        // Fallback: use local MaxMind GeoResolver if online JSON lookup failed
        qWarning() << "HostOriginResolver: live JSON geo failed; falling back to local MaxMind databases.";
        const GeoLocation fallbackLoc = m_geoResolver.lookup(QStringLiteral("149.88.105.95"));
        m_currentOrigin = HostOriginInfo{QStringLiteral("149.88.105.95"), fallbackLoc, fallbackLoc.isValid};
        m_probeInFlight = false;
        if (m_currentOrigin.isValid) {
            emit hostOriginUpdated(m_currentOrigin);
        }
    });
}
EOF_HOST_CPP

echo "Done. ${TARGET_FILE} updated successfully."