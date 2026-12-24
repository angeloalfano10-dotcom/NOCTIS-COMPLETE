/* Board helpers for the NOCTIS test pages (noctis_test.c), implemented in noctis_board.cc. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

#define SLEEPOS_VERSION "1.1.0"

bool board_i2c_probe(uint8_t addr);
bool board_motor_is_v10(void);
int board_motor_readback(void);      /* physical GPIO19 level on Hub v9, or -1 on Hub v10 / uninit */
esp_err_t board_i2c_read_reg(uint8_t addr, uint8_t reg, uint8_t *buf, size_t len);
esp_err_t board_i2c_write(uint8_t addr, const uint8_t *buf, size_t len);
esp_err_t board_i2c_read(uint8_t addr, uint8_t *buf, size_t len);
bool board_rtc_read(struct tm *t);
int board_backlight_get(void);
void board_backlight_set(int percent);
int board_volume_get(void);
void board_volume_set(int volume);   /* the assistant's speaker volume (saved) */
void board_change_wifi(void);        /* open the Wi-Fi setup hotspot */
const char *board_setup_code(void);  /* code for linking the board to its agent; "" once linked */
void app_test_open(void);

#ifdef __cplusplus
}
#endif
