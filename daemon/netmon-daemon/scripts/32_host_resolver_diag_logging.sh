#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/HostOriginResolver.cpp"

echo "Updating ${TARGET_FILE} with probe diagnostics and HTTP fallback..."

cat << 'EOF_HOST_CPP' > "${TARGET_FILE}"
/**
 * @file HostOriginResolver.cpp
 * @brief Asynchronous egress IP probe and local MaxMind GeoIP+ASN resolution.
 */
#include "HostOriginResolver.h"

#include <QDebug>
#include <QHostAddress>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSslSocket>
#include <QStringList>
#include <QUrl>

#include "ConnectionMonitor.h"

namespace {

constexpr int kTransferTimeoutMs = 5000;

const QStringList &echoEndpoints()
{
    // Prefer HTTPS IPv4 echo services first, with dual-stack and plain-HTTP fallbacks if Qt TLS is absent.
    static const QStringList kEndpoints = {
        QStringLiteral("https://api.ipify.org"),
        QStringLiteral("https://ipv4.icanhazip.com"),
        QStringLiteral("https://api64.ipify.org"),
        QStringLiteral("http://api.ipify.org"),
    };
    return kEndpoints;
}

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
    qInfo() << "HostOriginResolver starting (Qt SSL supported:" << QSslSocket::supportsSsl() << ")";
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
    probeEndpoint(0);
}

void HostOriginResolver::probeEndpoint(int endpointIndex)
{
    const QStringList &endpoints = echoEndpoints();
    if (endpointIndex >= endpoints.size()) {
        m_probeInFlight = false;
        if (!m_currentOrigin.isValid) {
            qWarning() << "HostOriginResolver: unable to discover public exit IP; frontend will keep default host coordinates.";
        }
        return;
    }

    const QString &url = endpoints[endpointIndex];
    QNetworkRequest request{QUrl(url)};
    request.setTransferTimeout(kTransferTimeoutMs);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("netmon-daemon/0.5"));

    QNetworkReply *reply = m_nam->get(request);

    // Passing `this` as context ensures the slot auto-disconnects if HostOriginResolver is destroyed mid-flight.
    connect(reply, &QNetworkReply::finished, this, [this, reply, endpointIndex, url]() {
        const QNetworkReply::NetworkError err = reply->error();
        const QString errStr = reply->errorString();
        const QByteArray rawBody = (err == QNetworkReply::NoError) ? reply->readAll() : QByteArray();
        reply->deleteLater();

        if (err != QNetworkReply::NoError) {
            qWarning() << "HostOriginResolver probe failed for" << url << ":" << errStr;
            probeEndpoint(endpointIndex + 1);
            return;
        }

        const QString candidateIp = QString::fromUtf8(rawBody).trimmed();
        QHostAddress parsed;

        // Validate strictly as a routable public IP so captive-portal HTML cannot poison state.
        if (!parsed.setAddress(candidateIp)) {
            qWarning() << "HostOriginResolver: invalid IP response from" << url << ":" << candidateIp.left(64);
            probeEndpoint(endpointIndex + 1);
            return;
        }

        const QHostAddress normalized = ConnectionMonitor::normalizeAddress(parsed);
        if (!ConnectionMonitor::isPublicRoutable(normalized)) {
            qWarning() << "HostOriginResolver: non-public IP from" << url << ":" << normalized.toString();
            probeEndpoint(endpointIndex + 1);
            return;
        }

        const QString ipStr = normalized.toString();
        const GeoLocation loc = m_geoResolver.lookup(ipStr);

        if (!loc.isValid) {
            qWarning() << "HostOriginResolver: GeoIP City lookup returned no coordinates for" << ipStr;
            probeEndpoint(endpointIndex + 1);
            return;
        }

        const bool changed = !m_currentOrigin.isValid ||
            m_currentOrigin.publicIp != ipStr ||
            m_currentOrigin.location.latitude != loc.latitude ||
            m_currentOrigin.location.longitude != loc.longitude;

        m_currentOrigin = HostOriginInfo{ipStr, loc, true};
        m_probeInFlight = false;

        if (changed) {
            emit hostOriginUpdated(m_currentOrigin);
        }
    });
}
EOF_HOST_CPP

echo "Done. ${TARGET_FILE} updated successfully."