// NOCTIS over-the-air updates: the part that decides whether an update may be trusted.
// Plain C on purpose: it has no ESP-IDF calls except PSA crypto (the same API on the board and on a PC), so
// tools/ota/test/ runs it on a PC against signatures made by tools/ota/publish.py.
//
// What is signed. The release script signs ONE text (see noctis_ota_message) that holds the board name, channel,
// version, oldest version allowed to jump straight to it, the image size, the image's SHA-256 and the release notes.
// The board checks that signature with the public key built into the firmware (noctis_ota_key.h). Whatever the web
// server or a man in the middle says (URL, rollout, pause) can only make the board skip an update or fetch the image
// from somewhere else: the image itself must still match the signed size and SHA-256, so it can't be swapped.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NOCTIS_OTA_BOARD "noctis-esp32s3"
#define NOCTIS_OTA_FORMAT 1
#define NOCTIS_OTA_VER_LEN 16
#define NOCTIS_OTA_NOTES_LEN 121
#define NOCTIS_OTA_URL_LEN 192

typedef struct {
    char board[24];
    char channel[12];
    char version[NOCTIS_OTA_VER_LEN];
    char min_version[NOCTIS_OTA_VER_LEN];   // oldest version that may update straight to this one
    char notes[NOCTIS_OTA_NOTES_LEN];       // one line, shown to the owner
    char url[NOCTIS_OTA_URL_LEN];           // https only; NOT signed (the image is, through sha256)
    char sha256[65];                        // lower-case hex of the whole app image
    uint32_t size;                          // bytes of the app image
    uint8_t signature[64];                  // ECDSA P-256 over SHA-256(message), raw r || s
    int rollout;                            // 0..100: share of boards that may take it now. NOT signed.
    bool pause;                             // true: nobody takes it for now. NOT signed.
} noctis_ota_manifest_t;

typedef enum {
    NOCTIS_OTA_OK = 0,
    NOCTIS_OTA_ERR_PARSE,       // not JSON, or a field is missing / the wrong type
    NOCTIS_OTA_ERR_FIELD,       // a field is out of range (bad version, size, hash, URL not https ...)
    NOCTIS_OTA_ERR_NO_KEY,      // the firmware has no signing key yet, so no update can be trusted
    NOCTIS_OTA_ERR_SIGNATURE,   // the signature doesn't match
} noctis_ota_err_t;

// Versions are "1.2.3" (one to four numbers). Returns <0, 0, >0 like strcmp, or INT_MIN if either is malformed.
int noctis_ota_version_cmp(const char* a, const char* b);

// False for the all-zero placeholder key: updates stay switched off until tools/ota/make_keys.py has been run.
bool noctis_ota_key_is_set(const uint8_t pub[65]);

// Reads and range-checks a manifest. Does NOT check the signature.
noctis_ota_err_t noctis_ota_parse(const char* json, size_t len, noctis_ota_manifest_t* m);

// The exact bytes that were signed. Returns the length, or 0 if it doesn't fit in `out`.
size_t noctis_ota_message(const noctis_ota_manifest_t* m, char* out, size_t out_len);

// Checks the signature with the public key (65 bytes: 0x04 || X || Y).
noctis_ota_err_t noctis_ota_verify(const noctis_ota_manifest_t* m, const uint8_t pub[65]);

// A number 0..99 that stays the same for one board (from its ID), so "rollout 10" means the same 10 % of boards each
// time they ask.
int noctis_ota_bucket(const char* device_id);

// Streaming SHA-256 of the image while it is written (PSA multipart hash underneath).
typedef struct { void* op; } noctis_ota_hash_t;
bool noctis_ota_hash_start(noctis_ota_hash_t* h);
bool noctis_ota_hash_add(noctis_ota_hash_t* h, const void* data, size_t len);
// Finishes and compares with the manifest's hex hash. True only if they are equal. Frees the hash either way.
bool noctis_ota_hash_matches(noctis_ota_hash_t* h, const char* expected_hex);
// Gives up (error while downloading): frees the hash.
void noctis_ota_hash_abort(noctis_ota_hash_t* h);

#ifdef __cplusplus
}
#endif
