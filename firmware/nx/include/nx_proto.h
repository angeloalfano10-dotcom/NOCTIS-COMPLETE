/* NOCTIS BLE protocol — newline-delimited JSON over a GATT characteristic pair. See docs/PROTOCOL.md.
 * Portable: framing, parsing and message building only. Transport lives in noctis_hw. */
#pragma once
#include "nx_logic.h"
#include <stddef.h>
#include <stdint.h>

#define NX_SVC_UUID  "6e6f6374-6973-0001-6f66-66686f757273"
#define NX_CMD_UUID  "6e6f6374-6973-0002-6f66-66686f757273"   /* phone → device (write) */
#define NX_EVT_UUID  "6e6f6374-6973-0003-6f66-66686f757273"   /* device → phone (notify) */
#define NX_LINE_MAX  1024

typedef struct { char buf[NX_LINE_MAX]; size_t len; bool overflow; } nx_lines;
typedef void (*nx_line_cb)(const char *line, void *ud);
void nx_lines_feed(nx_lines *l, const uint8_t *d, size_t n, nx_line_cb cb, void *ud);

typedef struct { char date[32], greeting[48], weather[96], next[96], speech[256]; bool valid; } nx_brief;

typedef struct {
  void (*hello)(void *ud);
  void (*wifi_scan)(void *ud);
  void (*wifi_set)(void *ud, const char *ssid, const char *pass);
  void (*settings)(void *ud, const nx_settings *s, bool alarm_changed);   /* already applied to *s */
  void (*time_set)(void *ud, int64_t epoch, const char *tz);
  void (*brief)(void *ud, const nx_brief *b);
  void (*unpair)(void *ud);
} nx_proto_hooks;

/* Parse one JSON line, apply it to *s, call hooks. Writes the reply (without newline) into ack. Returns 0 ok, <0 error. */
int nx_proto_handle(const char *line, nx_settings *s, const nx_proto_hooks *h, void *ud, char *ack, size_t ack_n);

int nx_msg_info(char *o, size_t n, const nx_settings *s, const char *fw, const char *board);
int nx_msg_wifi_status(char *o, size_t n, const char *state, const char *ssid, const char *ip);
int nx_msg_room(char *o, size_t n, float t, float h);
int nx_msg_sleep(char *o, size_t n, int minutes, int snore_minutes);
typedef struct { char ssid[33]; int8_t rssi; uint8_t secure; uint8_t saved; uint8_t connected; } nx_ap;
int nx_msg_wifi_list(char *o, size_t n, const nx_ap *ap, int count);
