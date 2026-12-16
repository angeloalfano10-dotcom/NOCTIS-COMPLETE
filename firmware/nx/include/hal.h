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
void hal_sound_chime(uint8_t volume);       /* one soft two-note chime, volume 0..100 */
void hal_sound_stop(void);
void hal_vibrate(uint16_t ms);              /* pulse the hub's vibration motor, if fitted */
bool hal_settings_load(const char *key, void *buf, size_t len);
void hal_settings_save(const char *key, const void *buf, size_t len);
void hal_open_test_app(void);               /* board self-test app */
const char *hal_name(void);                 /* "board" or "simulator" */

/* the voice assistant (Xiaozhi firmware only; elsewhere these do nothing) */
void hal_ai_toggle(void);                   /* double-tap: start a conversation, or end it */
void hal_ai_talk(bool pressed);             /* hold to talk: true on press, false on release */
