/**
 * @file GeoResolver.cpp
 * @brief Implementation of GeoResolver. See GeoResolver.h for API and ownership contracts.
 */
#include "GeoResolver.h"

#include <QDebug>
#include <QByteArray>

GeoResolver::GeoResolver(const std::string &cityDbPath, const std::string &asnDbPath)
{
    // MMDB_MODE_MMAP keeps the mapped file open until MMDB_close(); replacing .mmdb files
    // atomically on disk will not affect active lookups, but reopening is needed to reload.
    const int cityStatus = MMDB_open(cityDbPath.c_str(), MMDB_MODE_MMAP, &m_cityMmdb);
    if (cityStatus != MMDB_SUCCESS) {
        qWarning() << "Failed to open MaxMind City database at"
                   << QString::fromStdString(cityDbPath)
                   << ":" << MMDB_strerror(cityStatus);
    } else {
        m_isCityLoaded = true;
        qInfo() << "MaxMind City DB loaded:" << QString::fromStdString(cityDbPath);
    }

    const int asnStatus = MMDB_open(asnDbPath.c_str(), MMDB_MODE_MMAP, &m_asnMmdb);
    if (asnStatus != MMDB_SUCCESS) {
        qWarning() << "Failed to open MaxMind ASN database at"
                   << QString::fromStdString(asnDbPath)
                   << ":" << MMDB_strerror(asnStatus);
    } else {
        m_isAsnLoaded = true;
        qInfo() << "MaxMind ASN DB loaded:" << QString::fromStdString(asnDbPath);
    }
}

GeoResolver::~GeoResolver()
{
    if (m_isCityLoaded) {
        MMDB_close(&m_cityMmdb);
        m_isCityLoaded = false;
    }

    if (m_isAsnLoaded) {
        MMDB_close(&m_asnMmdb);
        m_isAsnLoaded = false;
    }
}

GeoLocation GeoResolver::lookup(const QString &ipAddress) const
{
    GeoLocation loc;
    if ((!m_isCityLoaded && !m_isAsnLoaded) || ipAddress.isEmpty()) {
        return loc;
    }

    const QByteArray ipUtf8 = ipAddress.trimmed().toUtf8();
    int gaiError = 0;
    int mmdbError = 0;
    MMDB_entry_data_s entryData{};

    // 1. City / Coordinates Lookup
    // libmaxminddb's C signature takes a non-const MMDB_s*, but lookups do not mutate handle state.
    if (m_isCityLoaded) {
        MMDB_lookup_result_s cityResult = MMDB_lookup_string(
            const_cast<MMDB_s *>(&m_cityMmdb),
            ipUtf8.constData(),
            &gaiError,
            &mmdbError
        );

        if (gaiError == 0 && mmdbError == MMDB_SUCCESS && cityResult.found_entry) {
            if (MMDB_get_value(&cityResult.entry, &entryData, "location", "latitude", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
                loc.latitude = entryData.double_value;
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "location", "longitude", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_DOUBLE) {
                loc.longitude = entryData.double_value;
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "city", "names", "en", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.city = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }

            if (MMDB_get_value(&cityResult.entry, &entryData, "country", "iso_code", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.country = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }

            // Treat (0, 0) as unset/invalid so unmapped entries are not plotted at Null Island.
            loc.isValid = (loc.latitude != 0.0 || loc.longitude != 0.0);
        }
    }

    // 2. ASN / Organization Lookup
    if (m_isAsnLoaded) {
        gaiError = 0;
        mmdbError = 0;

        MMDB_lookup_result_s asnResult = MMDB_lookup_string(
            const_cast<MMDB_s *>(&m_asnMmdb),
            ipUtf8.constData(),
            &gaiError,
            &mmdbError
        );

        if (gaiError == 0 && mmdbError == MMDB_SUCCESS && asnResult.found_entry) {
            if (MMDB_get_value(&asnResult.entry, &entryData, "autonomous_system_number", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UINT32) {
                loc.asn = entryData.uint32;
            }

            if (MMDB_get_value(&asnResult.entry, &entryData, "autonomous_system_organization", nullptr) == MMDB_SUCCESS &&
                entryData.has_data && entryData.type == MMDB_DATA_TYPE_UTF8_STRING) {
                loc.org = QString::fromUtf8(entryData.utf8_string, static_cast<qsizetype>(entryData.data_size));
            }
        }
    }

    return loc;
}
