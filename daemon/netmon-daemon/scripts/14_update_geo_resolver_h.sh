#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/GeoResolver.h"

mkdir -p "${TARGET_DIR}"

echo "Updating ${TARGET_FILE} with ASN support..."

cat << 'EOF' > "${TARGET_FILE}"
#pragma once

#include <QString>
#include <QtGlobal>
#include <string>
#include <maxminddb.h>

struct GeoLocation {
    double latitude{0.0};
    double longitude{0.0};
    QString city;
    QString country;
    quint32 asn{0};
    QString org;
    bool isValid{false};
};

/**
 * @brief Memory-mapped GeoIP + ASN lookup engine wrapping libmaxminddb.
 */
class GeoResolver
{
public:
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

    [[nodiscard]] bool isLoaded() const noexcept { return m_isCityLoaded; }
    [[nodiscard]] bool isAsnLoaded() const noexcept { return m_isAsnLoaded; }

    /**
     * @brief Resolves an IPv4/IPv6 string to geographic coordinates and ASN/org info.
     */
    [[nodiscard]] GeoLocation lookup(const QString &ipAddress) const;

private:
    MMDB_s m_cityMmdb{};
    MMDB_s m_asnMmdb{};
    bool m_isCityLoaded{false};
    bool m_isAsnLoaded{false};
};
EOF

echo "Done. ${TARGET_FILE} updated successfully."