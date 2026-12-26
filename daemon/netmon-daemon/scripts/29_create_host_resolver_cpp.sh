#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/HostOriginResolver.cpp"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF_HOST_CPP' > "${TARGET_FILE}"
/**
 * @file HostOriginResolver.cpp
 * @brief Asynchronous HTTPS egress IP probe and local MaxMind GeoIP+ASN resolution.
 */
#include "HostOriginResolver.h"

#include <QDebug>
#include <QHostAddress>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStringList>
#include <QUrl>

#include "ConnectionMonitor.h"

namespace {

constexpr int kTransferTimeoutMs = 5000;

const QStringList &echoEndpoints()
{
    // Prefer IPv4 echo services first for high-precision city coverage, with dual-stack fallback.
    static const QStringList kEndpoints = {
        QStringLiteral("https://api.ipify.org"),
        QStringLiteral("https://ipv4.icanhazip.com"),
        QStringLiteral("https://api64.ipify.org"),
        QStringLiteral("https://ifconfig.me/ip"),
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

    QNetworkRequest request(QUrl(endpoints[endpointIndex]));
    request.setTransferTimeout(kTransferTimeoutMs);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("netmon-daemon/0.4"));

    QNetworkReply *reply = m_nam->get(request);

    // Passing `this` as context ensures the slot auto-disconnects if HostOriginResolver is destroyed mid-flight.
    connect(reply, &QNetworkReply::finished, this, [this, reply, endpointIndex]() {
        const QNetworkReply::NetworkError err = reply->error();
        const QByteArray rawBody = (err == QNetworkReply::NoError) ? reply->readAll() : QByteArray();
        reply->deleteLater();

        if (err == QNetworkReply::NoError) {
            const QString candidateIp = QString::fromUtf8(rawBody).trimmed();
            QHostAddress parsed;

            // Validate strictly as a routable public IP so captive-portal HTML cannot poison state.
            if (parsed.setAddress(candidateIp)) {
                const QHostAddress normalized = ConnectionMonitor::normalizeAddress(parsed);
                if (ConnectionMonitor::isPublicRoutable(normalized)) {
                    const QString ipStr = normalized.toString();
                    const GeoLocation loc = m_geoResolver.lookup(ipStr);

                    if (loc.isValid) {
                        const bool changed = !m_currentOrigin.isValid ||
                            m_currentOrigin.publicIp != ipStr ||
                            m_currentOrigin.location.latitude != loc.latitude ||
                            m_currentOrigin.location.longitude != loc.longitude;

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

        probeEndpoint(endpointIndex + 1);
    });
}
EOF_HOST_CPP

echo "Done. ${TARGET_FILE} created successfully."