#include "noctis_ota_queue.h"
#include <assert.h>
#include <stdio.h>

int main() {
    using namespace noctis_ota_queue;
    noctis_ota_manifest_t release{};
    strcpy(release.version, "1.1.0");
    memset(release.sha256, 'a', 64);
    auto p = from(release);
    assert(valid(p) && pending(p) && matches(p, release));
    assert(!may_start(p, 100, 0, false, true, true)); // active night or near alarm
    assert(!may_start(p, 100, 0, true, false, false)); // outside unattended window
    assert(may_start(p, 100, 0, true, false, true));   // explicit, safe install
    assert(may_start(p, 100, 0, true, true, false));   // app is closed
    assert(!may_start(p, 100, 101, true, true, false)); // backoff
    assert(!can_cancel(p, "1.2.0"));                   // stale screen can't cancel
    assert(can_cancel(p, "1.1.0") && can_cancel(p, ""));
    auto changed = release; changed.sha256[0] = 'b';
    assert(!matches(p, changed));                    // same version, different image
    changed = release; strcpy(changed.version, "1.2.0");
    assert(!matches(p, changed));                    // never swap queued version
    p.download_attempts = 3;
    assert(valid(p) && !may_start(p, 100, 0, true, true, false));
    p.download_attempts = 4;
    assert(!valid(p));
    p = {};
    assert(!pending(p) && !valid(p) && !can_cancel(p, ""));
    puts("PASS OTA version/digest pin, cancellation, alarm/sleep gates, offline app, retry bounds");
}
