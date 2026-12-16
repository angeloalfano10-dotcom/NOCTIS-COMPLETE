// Test helper: runs the board's verification code on a PC.
//   verify_cli manifest <manifest.json> <pubkey.bin>   -> prints OK / PARSE / FIELD / NO_KEY / SIGNATURE
//   verify_cli cmp <a> <b>                            -> prints -1 / 0 / 1 / BAD
//   verify_cli bucket <id>                            -> prints 0..99
//   verify_cli hash <file> <hex>                      -> prints MATCH / DIFFERENT (streams in odd chunk sizes)
#include "noctis_ota_verify.h"
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char* slurp(const char* path, size_t* n) {
    FILE* f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END); long len = ftell(f); fseek(f, 0, SEEK_SET);
    char* b = malloc(len + 1);
    if (fread(b, 1, len, f) != (size_t)len) exit(2);
    b[len] = 0; fclose(f); *n = len; return b;
}

int main(int argc, char** argv) {
    if (argc >= 4 && !strcmp(argv[1], "manifest")) {
        size_t n, k; char* j = slurp(argv[2], &n); char* key = slurp(argv[3], &k);
        noctis_ota_manifest_t m;
        noctis_ota_err_t e = noctis_ota_parse(j, n, &m);
        if (e == NOCTIS_OTA_OK) e = noctis_ota_verify(&m, (const uint8_t*)key);
        puts(e == NOCTIS_OTA_OK ? "OK" : e == NOCTIS_OTA_ERR_PARSE ? "PARSE" : e == NOCTIS_OTA_ERR_FIELD ? "FIELD" :
             e == NOCTIS_OTA_ERR_NO_KEY ? "NO_KEY" : "SIGNATURE");
        return 0;
    }
    if (argc >= 4 && !strcmp(argv[1], "cmp")) {
        int c = noctis_ota_version_cmp(argv[2], argv[3]);
        if (c == INT_MIN) puts("BAD"); else printf("%d\n", c < 0 ? -1 : c > 0);
        return 0;
    }
    if (argc >= 3 && !strcmp(argv[1], "bucket")) { printf("%d\n", noctis_ota_bucket(argv[2])); return 0; }
    if (argc >= 4 && !strcmp(argv[1], "hash")) {
        size_t n; char* d = slurp(argv[2], &n);
        noctis_ota_hash_t h;
        if (!noctis_ota_hash_start(&h)) return 3;
        size_t pos = 0, step = 1;
        while (pos < n) { size_t c = step < n - pos ? step : n - pos; noctis_ota_hash_add(&h, d + pos, c); pos += c; step = step * 3 + 1; }
        puts(noctis_ota_hash_matches(&h, argv[3]) ? "MATCH" : "DIFFERENT");
        return 0;
    }
    return 1;
}
