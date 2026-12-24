/* SleepOS hardware layer. Everything the OS needs from the device goes through here.
 * firmware/main/hal_board.c implements it for the Waveshare ESP32-S3-Touch-LCD-4B,
 * src/hal_sim.c implements it for the PC simulator. All calls are non-blocking and
 * are made from the LVGL thread. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>

void hal_get_time(struct tm *out);          /* local time */
void hal_set_time(const struct tm *t);      /* set the clock (and the RTC chip on the board) */
void hal_backlight(uint8_t percent);        /* 0..100 */
int hal_volume_get(void);                   /* speaker volume 0..100 (the assistant's voice and chimes) */
void hal_volume_set(int volume);            /* saved */
void hal_sound_chime(uint8_t volume);       /* one soft two-note chime, volume 0..100 */
#ifdef NOCTIS_NX
void hal_alarm_volume(int volume);          /* temporary override; must not change the stored setting */
void hal_wake_sound(uint8_t tone, uint8_t level); /* tone ID and volume/phrase selector */
#endif
void hal_sound_stop(void);
void hal_vibrate(uint16_t ms);              /* pulse the hub's vibration motor, if fitted */
bool hal_settings_load(const char *key, void *buf, size_t len);
bool hal_settings_save(const char *key, const void *buf, size_t len);
bool hal_settings_erase(const char *key);        /* works even when the storage is full; true if the key is gone */
void hal_open_test_app(void);               /* board self-test app */
const char *hal_name(void);                 /* "board" or "simulator" */

/* Wi-Fi for onboarding (Xiaozhi firmware; elsewhere hal_wifi_status() returns -1 and the step is skipped) */
typedef struct { char ssid[33]; int rssi; bool secure; } hal_wifi_net_t;
int hal_wifi_status(void);                  /* -1 no Wi-Fi on this build, 0 needs setup, 1 connecting, 2 connected */
const char *hal_wifi_name(void);            /* the network it is on, "" if none */
void hal_wifi_scan(void);                   /* start looking for networks */
int hal_wifi_results(hal_wifi_net_t *out, int max);   /* -1 while still looking */
void hal_wifi_join(const char *ssid, const char *password);
int hal_wifi_join_result(void);             /* -1 trying, 0 failed (wrong password / not found), 1 joined */
void hal_wifi_setup_mode(bool on);          /* on: leave the current network to pick another; off: go back to it */

/* Google Calendar link (Xiaozhi firmware, through the NOCTIS bridge): -1 unknown (offline / no bridge yet),
 * 0 not linked (url gets the connect link when there is one, else ""), 1 linked. hal_calendar_watch(true) checks
 * every few seconds while a calendar page is open. hal_calendar_account(): the linked Google address ("" if not
 * known). hal_calendar_disconnect(): ask the bridge to unlink it; the state turns 0 once it has. */
int hal_calendar_link(char *url, size_t n);
void hal_calendar_watch(bool on);
const char *hal_calendar_account(void);
void hal_calendar_disconnect(void);

/* the voice assistant (Xiaozhi firmware only; elsewhere these do nothing) */
void hal_ai_toggle(void);                   /* double-tap: start a conversation, or end it */
void hal_ai_talk(bool pressed);             /* hold to talk: true on press, false on release */
