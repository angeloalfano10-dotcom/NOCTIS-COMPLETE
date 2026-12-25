#include "noctis_sync_id.h"
#undef NDEBUG
#include <cassert>
#include <cstdio>

int main() {
    using noctis_sync::from_old_id;
    uint8_t blob[132] = {};
    memcpy(blob, "noctis-line-test", 17);
    for (int i = 0; i < 32; i++) blob[100 + i] = static_cast<uint8_t>(i + 1);
    char route[64] = "";
    uint8_t key[32] = {};
    assert(from_old_id(blob, sizeof blob, route, sizeof route, key));
    assert(!strcmp(route, "noctis-line-test") && key[0] == 1 && key[31] == 32);

    route[0] = 0;
    memset(key, 0, sizeof key);
    assert(!from_old_id(blob, 131, route, sizeof route, key));              // wrong size
    assert(!from_old_id(nullptr, sizeof blob, route, sizeof route, key));
    uint8_t bad[132];
    memcpy(bad, blob, sizeof bad);
    memset(bad, 'a', 100);                                                  // no end to the name
    assert(!from_old_id(bad, sizeof bad, route, sizeof route, key));
    memcpy(bad, blob, sizeof bad);
    bad[0] = 0;                                                             // empty name
    assert(!from_old_id(bad, sizeof bad, route, sizeof route, key));
    memcpy(bad, blob, sizeof bad);
    memset(bad + 100, 0, 32);                                               // no key
    assert(!from_old_id(bad, sizeof bad, route, sizeof route, key));
    assert(!from_old_id(blob, sizeof blob, route, 8, key));                 // name doesn't fit
    assert(!route[0] && !key[0]);
    puts("sync id ok");
}
