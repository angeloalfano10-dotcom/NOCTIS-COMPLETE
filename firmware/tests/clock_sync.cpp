#include "noctis_clock.h"
#undef NDEBUG
#include <cassert>
#include <cstdio>

int main() {
    using namespace noctis_clock;
    assert(http_date("Thu, 01 Jan 2026 00:00:00 GMT") == 1767225600);
    assert(http_date("Tue, 22 Dec 2026 20:59:09 GMT") == 1797973149);
    assert(http_date("Tue, 29 Feb 2028 12:00:00 GMT") == 1835438400);
    assert(http_date("") == 0 && http_date(nullptr) == 0 && http_date("yesterday") == 0);
    assert(http_date("Tue, 22 anF 2026 20:59:09 GMT") == 0);
    const int64_t utc = 1797973149;
    const char* ny = "America/New_York";
    Zone z{};
    assert(correction(z, ny, -18000, utc, utc - 18000) == 0);          // already right: the old firmware moved it 5 hours here
    assert(correction(z, ny, -18000, utc, utc - 18000 - 40) == 40);    // slow by 40 s
    assert(correction(z, ny, -18000, utc, utc - 18000 + 2) == 0);      // 2 s of network delay isn't drift
    assert(correction(z, ny, -14400, utc, utc - 18000) == 3600);       // summer time
    assert(correction(z, ny, -18000, utc, utc - 18000) == 0);          // back, but the server had already set it
    assert(correction(z, "Asia/Nicosia", 7200, utc, utc - 18000) == 0);   // a VPN or a wrong lookup never moves it
    assert(correction(z, "Asia/Nicosia", 7200, utc, utc - 18000 - 30) == 30);
    assert(correction(z, "Asia/Nicosia", 10800, utc, utc - 18000) == 3600);  // set by hand to elsewhere, still follows the hour
    assert(correction(z, "", 0, utc, 5) == 0 && correction(z, ny, -18000, 0, 5) == 0);
    assert(correction(z, ny, 99999, utc, 5) == 0);
    puts("clock sync ok");
}
