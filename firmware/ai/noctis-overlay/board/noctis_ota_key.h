// The public half of the NOCTIS update signing key (65 bytes: 0x04, X, Y).
// All zeros = no key yet: the board then refuses every update. Run  python tools/ota/make_keys.py  once; it replaces
// this file. The PRIVATE half never goes in the repo (it stays in ~/.noctis-ota/).
#pragma once
static const unsigned char NOCTIS_OTA_PUBLIC_KEY[65] = {0x04};
