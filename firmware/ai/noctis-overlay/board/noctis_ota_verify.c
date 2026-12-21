// See noctis_ota_verify.h. Plain C + PSA crypto + cJSON, so it builds on the board and on a PC.
#include "noctis_ota_verify.h"

#include <ctype.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mbedtls/base64.h>
#include <psa/crypto.h>
#if __has_include(<cJSON.h>)
#include <cJSON.h>
#else
#include <cjson/cJSON.h>
#endif

// The app slot is 0x3F0000 bytes (partitions/v2/16m.csv); a bigger "image" can't be right.
#define MAX_IMAGE 0x3F0000u

// ---------------------------------------------------------------------------------------------- versions
static bool parse_version(const char* s, int out[4]) {
    memset(out, 0, 4 * sizeof(int));
    if (!s || !*s) return false;
    int part = 0;
    for (;;) {
        if (!isdigit((unsigned char)*s)) return false;
        long v = 0;
        int digits = 0;
        while (isdigit((unsigned char)*s)) {
            v = v * 10 + (*s++ - '0');
            if (++digits > 5) return false;
        }
        if (v > 65535) return false;
        out[part++] = (int)v;
        if (!*s) return true;
        if (*s != '.' || part == 4) return false;
        s++;
    }
}

int noctis_ota_version_cmp(const char* a, const char* b) {
    int x[4], y[4];
    if (!parse_version(a, x) || !parse_version(b, y)) return INT_MIN;
    for (int i = 0; i < 4; i++)
        if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
    return 0;
}

bool noctis_ota_key_is_set(const uint8_t pub[65]) {
    if (!pub || pub[0] != 0x04) return false;
    uint8_t any = 0;
    for (int i = 1; i < 65; i++) any |= pub[i];
    return any != 0;
}

// ---------------------------------------------------------------------------------------------- parsing
static bool copy_string(cJSON* j, const char* name, char* out, size_t cap, bool required) {
    cJSON* v = cJSON_GetObjectItemCaseSensitive(j, name);
    if (!cJSON_IsString(v) || !v->valuestring) { out[0] = 0; return !required; }
    size_t n = strlen(v->valuestring);
    if (n >= cap) return false;
    memcpy(out, v->valuestring, n + 1);
    return true;
}

static bool is_lower_hex(const char* s, size_t n) {
    if (strlen(s) != n) return false;
    for (size_t i = 0; i < n; i++)
        if (!((s[i] >= '0' && s[i] <= '9') || (s[i] >= 'a' && s[i] <= 'f'))) return false;
    return true;
}

static bool host_allowed(const char* url) {
    if (strncmp(url, "https://", 8) != 0) return false;
    const char* host = url + 8;
    const char* end = host;
    while (*end && *end != '/' && *end != ':' && *end != '?' && *end != '#') end++;
    size_t hlen = (size_t)(end - host);
    if (hlen == 0 || hlen > 128) return false;
    static const char* const kAllowed[] = {
        "www.offhours.tech",
        "offhours.tech",
        "noctis-bridge.noctis-bridge.workers.dev",
#ifdef NOCTIS_OTA_EXTRA_HOST
        NOCTIS_OTA_EXTRA_HOST,
#endif
    };
    for (size_t i = 0; i < sizeof(kAllowed) / sizeof(kAllowed[0]); i++) {
        if (strlen(kAllowed[i]) == hlen && strncmp(host, kAllowed[i], hlen) == 0) return true;
    }
#ifdef NOCTIS_OTA_ALLOW_ANY_HTTPS_TEST
    return true;
#else
    return false;
#endif
}

noctis_ota_err_t noctis_ota_parse(const char* json, size_t len, noctis_ota_manifest_t* m) {
    memset(m, 0, sizeof *m);
    if (!json || len == 0 || len > 4096) return NOCTIS_OTA_ERR_PARSE;
    cJSON* j = cJSON_ParseWithLength(json, len);
    if (!j) return NOCTIS_OTA_ERR_PARSE;
    noctis_ota_err_t err = NOCTIS_OTA_ERR_PARSE;

    cJSON* format = cJSON_GetObjectItemCaseSensitive(j, "format");
    cJSON* size = cJSON_GetObjectItemCaseSensitive(j, "size");
    char sig64[96];
    if (!cJSON_IsNumber(format) || !cJSON_IsNumber(size) ||
        !copy_string(j, "board", m->board, sizeof m->board, true) ||
        !copy_string(j, "channel", m->channel, sizeof m->channel, true) ||
        !copy_string(j, "version", m->version, sizeof m->version, true) ||
        !copy_string(j, "min_version", m->min_version, sizeof m->min_version, false) ||
        !copy_string(j, "notes", m->notes, sizeof m->notes, false) ||
        !copy_string(j, "url", m->url, sizeof m->url, true) ||
        !copy_string(j, "sha256", m->sha256, sizeof m->sha256, true) ||
        !copy_string(j, "signature", sig64, sizeof sig64, true))
        goto done;

    err = NOCTIS_OTA_ERR_FIELD;
    if (format->valueint != NOCTIS_OTA_FORMAT) goto done;
    if (size->valuedouble < 1 || size->valuedouble > MAX_IMAGE) goto done;
    m->size = (uint32_t)size->valuedouble;
    int v[4];
    if (!parse_version(m->version, v)) goto done;
    if (!m->min_version[0]) strcpy(m->min_version, "0");
    if (!parse_version(m->min_version, v)) goto done;
    if (!is_lower_hex(m->sha256, 64)) goto done;
    if (strncmp(m->url, "https://", 8) != 0 || strlen(m->url) < 12) goto done;
    if (!host_allowed(m->url)) goto done;
    for (const char* c = m->url; *c; c++) if ((unsigned char)*c <= 0x20 || (unsigned char)*c >= 0x7f) goto done;
    for (const char* c = m->notes; *c; c++) if ((unsigned char)*c < 0x20 || *c == 0x7f) goto done;
    for (const char* c = m->board; *c; c++) if (!(isalnum((unsigned char)*c) || *c == '-' || *c == '_')) goto done;
    for (const char* c = m->channel; *c; c++) if (!isalnum((unsigned char)*c)) goto done;
    size_t sl = 0;
    if (mbedtls_base64_decode(m->signature, sizeof m->signature, &sl, (const unsigned char*)sig64, strlen(sig64)) != 0 ||
        sl != 64)
        goto done;

    m->rollout = 100;
    cJSON* ro = cJSON_GetObjectItemCaseSensitive(j, "rollout");
    if (cJSON_IsNumber(ro)) m->rollout = ro->valueint < 0 ? 0 : ro->valueint > 100 ? 100 : ro->valueint;
    cJSON* pa = cJSON_GetObjectItemCaseSensitive(j, "pause");
    m->pause = cJSON_IsTrue(pa);
    err = NOCTIS_OTA_OK;
done:
    cJSON_Delete(j);
    if (err != NOCTIS_OTA_OK) memset(m, 0, sizeof *m);
    return err;
}

// ---------------------------------------------------------------------------------------------- signature
// Canonical signed message includes url, rollout, and pause so no relay/MITM can tamper with them.
// Optional TLS pinning hook: define NOCTIS_OTA_CERT_PEM in board build config to pin the OTA server root CA.
size_t noctis_ota_message(const noctis_ota_manifest_t* m, char* out, size_t out_len) {
    int n = snprintf(out, out_len, "NOCTIS-OTA-%d\n%s\n%s\n%s\n%s\n%u\n%s\n%s\n%s\n%d\n%d\n",
                     NOCTIS_OTA_FORMAT, m->board, m->channel,
                     m->version, m->min_version, (unsigned)m->size, m->sha256, m->notes,
                     m->url, m->rollout, m->pause ? 1 : 0);
    return n > 0 && (size_t)n < out_len ? (size_t)n : 0;
}

noctis_ota_err_t noctis_ota_verify(const noctis_ota_manifest_t* m, const uint8_t pub[65]) {
    if (!noctis_ota_key_is_set(pub)) return NOCTIS_OTA_ERR_NO_KEY;
    char msg[512];
    size_t n = noctis_ota_message(m, msg, sizeof msg);
    if (!n) return NOCTIS_OTA_ERR_FIELD;
    if (psa_crypto_init() != PSA_SUCCESS) return NOCTIS_OTA_ERR_SIGNATURE;

    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_ECC_PUBLIC_KEY(PSA_ECC_FAMILY_SECP_R1));
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_VERIFY_MESSAGE);
    psa_set_key_algorithm(&attr, PSA_ALG_ECDSA(PSA_ALG_SHA_256));
    psa_key_id_t key = 0;
    if (psa_import_key(&attr, pub, 65, &key) != PSA_SUCCESS) return NOCTIS_OTA_ERR_SIGNATURE;
    psa_status_t st = psa_verify_message(key, PSA_ALG_ECDSA(PSA_ALG_SHA_256), (const uint8_t*)msg, n, m->signature, 64);
    psa_destroy_key(key);
    return st == PSA_SUCCESS ? NOCTIS_OTA_OK : NOCTIS_OTA_ERR_SIGNATURE;
}

// ---------------------------------------------------------------------------------------------- hashing
int noctis_ota_bucket(const char* device_id) {
    uint8_t h[32];
    size_t hl = 0;
    if (psa_crypto_init() != PSA_SUCCESS) return 99;
    if (psa_hash_compute(PSA_ALG_SHA_256, (const uint8_t*)device_id, strlen(device_id), h, sizeof h, &hl) != PSA_SUCCESS)
        return 99;
    return ((h[0] << 8) | h[1]) % 100;
}

bool noctis_ota_hash_start(noctis_ota_hash_t* h) {
    h->op = NULL;
    if (psa_crypto_init() != PSA_SUCCESS) return false;
    psa_hash_operation_t* op = calloc(1, sizeof *op);
    if (!op) return false;
    *op = psa_hash_operation_init();
    if (psa_hash_setup(op, PSA_ALG_SHA_256) != PSA_SUCCESS) { free(op); return false; }
    h->op = op;
    return true;
}

bool noctis_ota_hash_add(noctis_ota_hash_t* h, const void* data, size_t len) {
    return h->op && psa_hash_update(h->op, data, len) == PSA_SUCCESS;
}

void noctis_ota_hash_abort(noctis_ota_hash_t* h) {
    if (!h->op) return;
    psa_hash_abort(h->op);
    free(h->op);
    h->op = NULL;
}

bool noctis_ota_hash_matches(noctis_ota_hash_t* h, const char* expected_hex) {
    if (!h->op) return false;
    uint8_t d[32];
    size_t dl = 0;
    bool ok = psa_hash_finish(h->op, d, sizeof d, &dl) == PSA_SUCCESS && dl == 32;
    free(h->op);
    h->op = NULL;
    if (!ok || strlen(expected_hex) != 64) return false;
    char hex[65];
    for (int i = 0; i < 32; i++) snprintf(hex + i * 2, 3, "%02x", d[i]);
    unsigned diff = 0;                                   // no early exit
    for (int i = 0; i < 64; i++) diff |= (unsigned)(hex[i] ^ expected_hex[i]);
    return diff == 0;
}
