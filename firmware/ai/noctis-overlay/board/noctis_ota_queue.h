#pragma once
#include <stdint.h>
#include <time.h>
#include <string.h>
#include "noctis_ota_verify.h"

namespace noctis_ota_queue {

constexpr uint8_t max_downloads = 3;

// Fixed format for a small NVS record. Never store a URL (fetch it fresh,
// over TLS); retain the signed contents the owner actually selected.
struct Plan {
    char version[NOCTIS_OTA_VER_LEN];
    char digest[65];
    uint8_t download_attempts;
};

inline bool pending(const Plan& p) { return p.version[0] != 0; }
inline bool same_version(const Plan& p, const char* version) {
    return pending(p) && version && strcmp(p.version, version) == 0;
}
inline bool matches(const Plan& p, const noctis_ota_manifest_t& manifest) {
    return same_version(p, manifest.version) && strcmp(p.digest, manifest.sha256) == 0;
}
inline bool valid(const Plan& p) {
    if (!pending(p) || p.version[sizeof p.version - 1] || p.digest[64] ||
        p.download_attempts > max_downloads) return false;
    for (const char* c = p.version; *c; ++c)
        if (!((*c >= '0' && *c <= '9') || *c == '.')) return false;
    for (int i = 0; i < 64; ++i)
        if (!((p.digest[i] >= '0' && p.digest[i] <= '9') ||
              (p.digest[i] >= 'a' && p.digest[i] <= 'f'))) return false;
    return true;
}
inline Plan from(const noctis_ota_manifest_t& manifest) {
    Plan p{};
    memcpy(p.version, manifest.version, sizeof p.version);
    memcpy(p.digest, manifest.sha256, sizeof p.digest);
    return p;
}

// An explicitly requested immediate update may start when safe. After a
// deferral, power cycle, or retry, require an unattended daytime window.
inline bool may_start(const Plan& p, time_t now, time_t retry_after,
                      bool user_safe, bool unattended_safe, bool immediate) {
    return pending(p) && p.download_attempts < max_downloads &&
           now >= retry_after && user_safe && (immediate || unattended_safe);
}

inline bool can_cancel(const Plan& p, const char* version) {
    return pending(p) && (!version || !version[0] || same_version(p, version));
}

} // namespace noctis_ota_queue
