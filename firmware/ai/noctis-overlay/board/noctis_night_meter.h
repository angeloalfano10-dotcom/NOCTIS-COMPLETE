#pragma once
#include <cstdint>

namespace noctis_night {
constexpr int kSlices = 1920;               // 16 hours at 30 s per slice
constexpr int kSliceSeconds = 30;
constexpr int kMinSeconds = 24;             // below 80% coverage, the interval is unobserved
constexpr int64_t kSecondUs = 1000000;
constexpr uint8_t kMissing = 255;           // unchanged phone protocol

inline int completed_slices(int64_t elapsed_us) {
    if (elapsed_us < 0) return 0;
    int64_t slices = elapsed_us / (kSliceSeconds * kSecondUs);
    return static_cast<int>(slices > kSlices ? kSlices : slices);
}

// One valid observation per elapsed second. UI timer catch-up calls cannot
// count as extra coverage. A completed slice retains its own observations.
inline bool new_second(int64_t elapsed_us, int64_t& last_second) {
    if (elapsed_us < 0 || completed_slices(elapsed_us) >= kSlices) return false;
    int64_t second = elapsed_us / kSecondUs;
    if (second <= last_second) return false;
    last_second = second;
    return true;
}

inline uint8_t pack(int seconds, int sum_above_floor, int bursts) {
    if (seconds < kMinSeconds) return kMissing;
    int level = (sum_above_floor / seconds + 1) / 2;
    if (level > 15) level = 15;
    if (bursts > 14) bursts = 14;           // FF is reserved, never real data
    return static_cast<uint8_t>((level << 4) | bursts);
}

// The phone's sound-only classifier also uses zero bursts and a level
// below 10 dB relative to the board's noise floor (five 2 dB steps).
inline void room_summary(const uint8_t* slices, int count, int& observed, int& quiet) {
    observed = quiet = 0;
    for (int i = 0; i < count; ++i) {
        uint8_t value = slices[i];
        if (value == kMissing) continue;
        observed += kSliceSeconds;
        if ((value & 15u) == 0 && (value >> 4) < 5) quiet += kSliceSeconds;
    }
}

// Short modular deadline; works when the millisecond hardware counter wraps.
inline bool own_speaker_active(uint32_t now_ms, uint32_t silent_until_ms) {
    uint32_t remaining = silent_until_ms - now_ms;
    return remaining > 0 && remaining <= 1500u;
}
} // namespace noctis_night
