#pragma once
// Keeping the clock right between the assistant's own syncs (pure sums, tested by tests/clock_sync.cpp).
// The system clock holds LOCAL time with TZ=UTC0; never set TZ on this board. The weather reply says how far local time
// is from UTC, and its HTTP Date header says what UTC is.
#include <cstdint>
#include <cstdio>
#include <cstring>

namespace noctis_clock {

// "Tue, 22 Dec 2026 20:59:09 GMT" -> seconds since 1970, or 0
inline int64_t http_date(const char* s) {
    static const char kMon[] = "JanFebMarAprMayJunJulAugSepOctNovDec";
    char mon[4] = "";
    int d = 0, y = 0, h = 0, m = 0, sec = 0;
    if (!s || sscanf(s, "%*3s, %d %3s %d %d:%d:%d", &d, mon, &y, &h, &m, &sec) != 6) return 0;
    const char* at = strlen(mon) == 3 ? strstr(kMon, mon) : nullptr;
    if (!at || (at - kMon) % 3 || y < 2025 || y > 2099 || d < 1 || d > 31 || h > 23 || m > 59 || sec > 60) return 0;
    int mo = static_cast<int>(at - kMon) / 3 + 1;
    int64_t yy = y - (mo <= 2), era = yy / 400, yoe = yy - era * 400;
    int64_t doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return (era * 146097 + doe - 719468) * 86400 + h * 3600 + m * 60 + sec;
}

struct Zone { char name[40]; int offset; bool known; };

// Seconds to add to the local clock now. A drift of up to two minutes is put right; summer and winter time are followed
// when the same place changes its offset. A different place, or a time the owner set by hand, is left alone.
inline int64_t correction(Zone& z, const char* name, int offset, int64_t utc, int64_t local_now) {
    if (!name || !name[0] || strlen(name) >= sizeof z.name || !utc || offset < -43200 || offset > 50400) return 0;
    const bool same = z.known && !strcmp(z.name, name);
    const int64_t change = same ? offset - z.offset : 0;
    snprintf(z.name, sizeof z.name, "%s", name);
    z.offset = offset;
    z.known = true;
    auto small = [](int64_t v) { return v >= -120 && v <= 120; };
    const int64_t off = utc + offset - local_now;
    if (small(off)) return off > -3 && off < 3 ? 0 : off;              // right, or a little out (also after a server sync did the change)
    if (change && small(off - change)) return off;                     // summer or winter time began
    const int64_t quarter = (off - change >= 0 ? off - change + 450 : off - change - 450) / 900 * 900;
    const int64_t drift = off - change - quarter;                      // set to another zone by hand: keep that, fix only the seconds
    return change + (small(drift) && (drift <= -3 || drift >= 3) ? drift : 0);
}

}  // namespace noctis_clock
