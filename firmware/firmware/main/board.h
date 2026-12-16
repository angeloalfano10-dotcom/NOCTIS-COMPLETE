/* Board helpers shared by hal_board.c and the board test app. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>
#include "esp_err.h"

#define SLEEPOS_VERSION "0.2"
#define HUB_MOTOR_GPIO 19            /* hub v9: H3 pin 11 -> AO3400 gate (shares the native USB D- pin) */

void board_init(void);               /* NVS, time zone, I2C, RTC -> system clock, audio */

/* I2C on the board bus (SDA 47, SCL 48) */
bool board_i2c_probe(uint8_t addr);
esp_err_t board_i2c_read_reg(uint8_t addr, uint8_t reg, uint8_t *buf, size_t len);
esp_err_t board_i2c_write(uint8_t addr, const uint8_t *buf, size_t len);
esp_err_t board_i2c_read(uint8_t addr, uint8_t *buf, size_t len);

/* RTC chip (PCF85063) */
bool board_rtc_read(struct tm *t);
bool board_rtc_write(const struct tm *t);

/* speaker (ES8311) */
void board_chime(uint8_t vol);
void board_tone(uint16_t freq, uint16_t ms, uint8_t vol);
void board_sweep(uint8_t vol);
void board_sound_stop(void);

/* microphone (ES7210) */
void board_mic_monitor(bool on);
float board_mic_level_db(void);      /* last block, dBFS (-90..0) */
bool board_mic_record(uint32_t ms);  /* starts recording, false if busy */
bool board_mic_recording(void);
bool board_has_recording(void);
void board_play_recording(uint8_t vol);

void board_vibrate(uint16_t ms);

/* backlight 0..100 %, gliding over fade_ms (0 = at once) */
void board_backlight(int percent, int fade_ms);
int board_backlight_get(void);

void app_test_open(void);            /* the board test app (LVGL thread) */
void app_test_page(int n);           /* 0 = list, 1.. = pages in list order (dev console) */

void devcon_start(void);             /* serial dev console: screens, timing, screenshots */

#include "lvgl.h"
lv_display_t *display_start(void);   /* panel, LVGL, touch, 60 fps page slides */
void display_slide_stats(int *frames, int *ms, int *prep_ms, float *copy_ms);   /* last slide, then clears */
