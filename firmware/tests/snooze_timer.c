#include "nx_snooze.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    nx_snooze s = {0};
    assert(!nx_snooze_due(&s, 123));
    unsigned choices[] = {5, 9, 15};
    for (unsigned j = 0; j < sizeof choices / sizeof choices[0]; ++j) {
        uint32_t start = 123, duration = choices[j] * 60000u;
        nx_snooze_start(&s, start, (int)choices[j]);
        assert(nx_snooze_remaining_ms(&s, start) == duration);
        assert(nx_snooze_remaining_ms(&s, start + duration - 1) == 1);
        assert(!nx_snooze_due(&s, start + duration - 1));
        assert(nx_snooze_due(&s, start + duration));
        nx_snooze_clear(&s);
        assert(!nx_snooze_due(&s, start + duration));
    }
    uint32_t start = UINT32_MAX - 100;
    nx_snooze_start(&s, start, 123);
    assert(nx_snooze_remaining_ms(&s, start + 101u) == 540000u - 101u);
    assert(!nx_snooze_due(&s, start + 539999u));
    assert(nx_snooze_due(&s, start + 540000u));
    puts("PASS snooze 5/9/15, cancel, invalid value and tick rollover");
    return 0;
}
