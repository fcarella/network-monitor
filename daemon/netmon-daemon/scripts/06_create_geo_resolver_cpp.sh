#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${SCRIPT_DIR}/../src"
TARGET_FILE="${TARGET_DIR}/GeoResolver.cpp"

mkdir -p "${TARGET_DIR}"

echo "Creating ${TARGET_FILE}..."

cat << 'EOF' > "${TARGET_FILE}"
#include "GeoResolver.h"

#include <QDebug>
#include <QByteArray>

GeoResolver::GeoResolver(const std::string &dbPath)
{
    const int status = MMDB_open(dbPath.c_str(), MMDB_MODE_MMAP, &m_mmdb);
    if (status != MMDB_SUCCESS) {
        qWarning() << "Failed to open MaxMind database at" << QString::fromStdString(dbPath)
                   << ":" << MMDB_strerror(status);
        m_isLoaded = false;
        return;
    }

    m_isLoaded = true;
    qInfo() << "MaxMind GeoIP database loaded successfully from"
            << QString::fromStdString(dbPath);
}

GeoResolver::~GeoResolver()
{
    if (m_isLoaded) {
        MMDB_close(&m_mmdb);
        m_isLoaded = false;
    }
}

GeoLocation GeoResolver::lookup(const QString &ipAddress) const
{
    GeoLocation loc;
    if (!m_isLoaded || ipAddress.isEmpty()) {
        return loc;
    }

    const QByteArray ipUtf8 = ipAddress.trimmed().toUtf8();
    int gai_error = 0;
    int mmdb_error = 0;

    MMDB_lookup_result_s result = MMDB_lookup_string(
        const_cast<MMDB_s *>(&m_mmdb),
        ipUtf8.constData(),
        &gai_error,
        &mmdb_error
    );

    if (gai_error != 0 || mmdb_error != MMDB_SUCCESS || !result.found_entry) {
        return loc;
    }

    MMDB_entry_data_s entryData;

    // 1. Resolve Latitude
    if (MMDB_get_value(&result.entry, &entryData, "location", "latitude", nullptr) == MMDB_SUCCESS) {
        if (entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
            loc.latitude = entryData.double_value;
        }
    }

    // 2. Resolve Longitude
    if (MMDB_get_value(&result.entry, &entryData, "location", "longitude", nullptr) == MMDB_SUCCESS) {
        if (entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
            loc.longitude = entryData.double_value;
        }
    }

    // 3. Resolve City Name (English)
    if (MMDB_get_value(&result.entry, &entryData, "city", "names", "en", nullptr) == MMDB_SUCCESS) {
        if (entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
            loc.city = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
        }
    }

    // 4. Resolve Country ISO Code
    if (MMDB_get_value(&result.entry, &entryData, "country", "iso_code", nullptr) == MMDB_SUCCESS) {
        if (entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
            loc.country = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
        }
    }

    // Valid if we acquired coordinates
    loc.isValid = (loc.latitude != 0.0 || loc.longitude != 0.0);
    return loc;
}
EOF

echo "Done. ${TARGET_FILE} created successfully."