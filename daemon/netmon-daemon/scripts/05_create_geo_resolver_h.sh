#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/GeoResolver.h"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#pragma once

#include <QString>
#include <string>
#include <optional>
#include <maxminddb.h>

struct GeoLocation {
    double latitude{0.0};
    double longitude{0.0};
    QString city;
    QString country;
    bool isValid{false};
};

/**
 * @brief High-performance, zero-allocation GeoIP lookup engine wrapping libmaxminddb.
 */
class GeoResolver
{
public:
    explicit GeoResolver(const std::string &dbPath = "/usr/share/GeoIP/GeoLite2-City.mmdb");
    ~GeoResolver();

    // Prevent accidental slicing and enforce single database handle
    GeoResolver(const GeoResolver &) = delete;
    GeoResolver &operator=(const GeoResolver &) = delete;
    GeoResolver(GeoResolver &&) noexcept = default;
    GeoResolver &operator=(GeoResolver &&) noexcept = default;

    bool isLoaded() const noexcept { return m_isLoaded; }

    /**
     * @brief Resolves an IPv4 or IPv6 string to geographic coordinates.
     * @param ipAddress String representation of the target IP (e.g., "1.1.1.1")
     * @return GeoLocation struct with coordinates and metadata
     */
    [[nodiscard]] GeoLocation lookup(const QString &ipAddress) const;

private:
    MMDB_s m_mmdb;
    bool m_isLoaded{false};
};
EOF

echo "Done. ${TARGET_FILE} created successfully."