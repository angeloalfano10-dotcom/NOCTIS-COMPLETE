// The line a clock shares with the cloud (its topic and key). Clocks set up before 21 Dec 2026 saved both as one value,
// "fleet_id" in the "sleepos" settings: char channel[100] (ends with a zero) then uint8_t key[32]. Without reading it,
// such a clock never asks the cloud for anything, so the app can't sync.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace noctis_sync {

constexpr size_t kOldIdSize = 100 + 32;

// Fills route and secret from the old saved value. Leaves both untouched and returns false if it isn't a usable one.
inline bool from_old_id(const uint8_t* blob, size_t n, char* route, size_t route_cap, uint8_t (&secret)[32]) {
    if (!blob || n != kOldIdSize) return false;
    const void* end = memchr(blob, 0, 100);
    if (!end) return false;
    const size_t len = static_cast<const uint8_t*>(end) - blob;
    if (!len || len >= route_cap) return false;
    uint8_t any = 0;
    for (size_t i = 100; i < kOldIdSize; i++) any |= blob[i];
    if (!any) return false;
    memcpy(route, blob, len + 1);
    memcpy(secret, blob + 100, 32);
    return true;
}

}  // namespace noctis_sync
