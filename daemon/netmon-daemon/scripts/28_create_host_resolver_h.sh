#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/src/HostOriginResolver.h"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF_HOST_H' > "${TARGET_FILE}"
/**
 * @file HostOriginResolver.h
 * @brief Asynchronous public/VPN exit IP discovery and local GeoIP+ASN resolution for the host station.
 *
 * @note Must run on a Qt event-loop thread; @c GeoResolver must outlive this instance.
 */
#pragma once

#include <QNetworkAccessManager>
#include <QObject>
#include <QString>
#include <QTimer>

#include "GeoResolver.h"

/**
 * @brief Resolved public exit IP and GeoIP/ASN metadata for the local host.
 */
struct HostOriginInfo {
    QString publicIp;
    GeoLocation location;
    bool isValid{false}; ///< True when a valid public IP was discovered and geolocated.
};

/**
 * @brief Periodically discovers the host's active egress IP over HTTPS and resolves its
 *        coordinates and ASN locally via @c GeoResolver.
 */
class HostOriginResolver : public QObject
{
    Q_OBJECT

public:
    /**
     * @brief Constructs a host resolver referencing @p geoResolver (non-owning; must outlive @c this).
     * @param geoResolver       Immutable memory-mapped MaxMind resolver used for local lookups.
     * @param refreshIntervalMs Polling interval to detect ISP/VPN exit IP changes (default 60s).
     */
    explicit HostOriginResolver(
        const GeoResolver &geoResolver,
        int refreshIntervalMs = 60000,
        QObject *parent = nullptr
    );
    ~HostOriginResolver() override;

    /** @brief Starts periodic egress IP checks and triggers an immediate initial probe. */
    void start();
    /** @brief Stops periodic egress IP checks. */
    void stop();
    /** @brief Triggers an asynchronous probe immediately if one is not already in flight. */
    void refreshNow();

    /** @brief Returns the most recently resolved host origin (invalid until the first successful probe). */
    [[nodiscard]] const HostOriginInfo &currentOrigin() const noexcept { return m_currentOrigin; }

signals:
    /** @brief Emitted when the host's public IP or resolved location changes. */
    void hostOriginUpdated(const HostOriginInfo &origin);

private:
    void probeEndpoint(int endpointIndex);

    const GeoResolver &m_geoResolver;
    int m_refreshIntervalMs;
    QNetworkAccessManager *m_nam{nullptr}; ///< Owned by Qt parent-child hierarchy (@c this).
    QTimer *m_refreshTimer{nullptr};      ///< Owned by Qt parent-child hierarchy (@c this).
    HostOriginInfo m_currentOrigin;
    bool m_probeInFlight{false};
};
EOF_HOST_H

echo "Done. ${TARGET_FILE} created successfully."