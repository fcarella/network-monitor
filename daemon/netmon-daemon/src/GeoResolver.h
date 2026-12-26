/**
 * @file GeoResolver.h
 * @brief Memory-mapped MaxMind GeoIP (City) and ASN/Organization lookup wrapper.
 */
#pragma once

#include <QString>
#include <QtGlobal>
#include <string>
#include <maxminddb.h>

/**
 * @brief Resolved geographic coordinates and autonomous system metadata for an IP address.
 */
struct GeoLocation {
    double latitude{0.0};
    double longitude{0.0};
    QString city;
    QString country;
    quint32 asn{0};
    QString org;
    bool isValid{false}; ///< True when latitude or longitude resolved to a non-zero coordinate.
};

/**
 * @brief RAII memory-mapped GeoIP + ASN lookup engine wrapping @c libmaxminddb.
 *
 * Exclusively owns the underlying @c MMDB_s handles for its lifetime (copying and moving
 * are disabled to prevent double @c MMDB_close()). City and ASN databases load and degrade
 * independently.
 */
class GeoResolver
{
public:
    /**
     * @brief Opens and memory-maps the MaxMind City and ASN databases.
     * @param cityDbPath Filesystem path to @c GeoLite2-City.mmdb.
     * @param asnDbPath  Filesystem path to @c GeoLite2-ASN.mmdb.
     *
     * Missing or unreadable files log warnings and leave only the corresponding flag false.
     */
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

    /** @brief Returns true if the City database was opened successfully (independent of ASN). */
    [[nodiscard]] bool isLoaded() const noexcept { return m_isCityLoaded; }
    /** @brief Returns true if the ASN database was opened successfully. */
    [[nodiscard]] bool isAsnLoaded() const noexcept { return m_isAsnLoaded; }

    /**
     * @brief Resolves an IPv4/IPv6 string to geographic coordinates and ASN/org info.
     * @note Read-only against immutable mmap'd databases; safe for concurrent lookups after
     *       construction, though the daemon currently invokes it on the Qt main thread.
     */
    [[nodiscard]] GeoLocation lookup(const QString &ipAddress) const;

private:
    MMDB_s m_cityMmdb{};
    MMDB_s m_asnMmdb{};
    bool m_isCityLoaded{false};
    bool m_isAsnLoaded{false};
};
