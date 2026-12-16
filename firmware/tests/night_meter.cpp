#include "noctis_night_meter.h"
#include <cassert>
#include <cstdio>
#include <climits>

int main() {
    using namespace noctis_night;
    assert(pack(0, 0, 0) == kMissing);
    assert(pack(23, 0, 0) == kMissing);
    assert(pack(24, 0, 0) == 0);
    assert(pack(30, 240, 2) == 0x42);
    assert(pack(24, 2400, 31) == 0xFE);
    assert(completed_slices(29999999) == 0);
    assert(completed_slices(30000000) == 1);
    assert(completed_slices(109000000) == 3);
    assert(completed_slices(23LL * 3600000000) == kSlices);
    int64_t second = -1;
    assert(new_second(10000, second));
    assert(!new_second(900000, second));
    assert(new_second(1000000, second));
    assert(new_second(91000000, second));
    assert(second == 91);
    assert(!new_second(91000001, second));
    assert(!new_second(16LL * 3600000000, second));
    const uint8_t mix[] = {0x00, 0xFF, 0x41, 0x50, 0x40};
    int observed = -1, quiet = -1;
    room_summary(mix, 5, observed, quiet);
    assert(observed == 120 && quiet == 60);
    room_summary(mix + 1, 1, observed, quiet);
    assert(observed == 0 && quiet == 0);
    assert(!own_speaker_active(5000, 0));
    assert(own_speaker_active(5000, 6500));
    assert(!own_speaker_active(6500, 6500));
    assert(own_speaker_active(UINT32_MAX - 200, 100));
    std::puts("PASS microphone coverage, missing frames, timer gaps, own-speaker mask and protocol packing");
}
