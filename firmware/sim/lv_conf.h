/* LVGL config for the NOCTIS PC simulator. Mirrors what the Waveshare ESP32-S3 build will use:
 * 480x480, RGB565, a memory pool sized like the board's budget. */
#ifndef LV_CONF_H
#define LV_CONF_H

#define LV_COLOR_DEPTH 16            /* the real panel is RGB565 */
#define LV_MEM_SIZE (4 * 1024 * 1024)
#define LV_DEF_REFR_PERIOD 40        /* ~25 fps, like the real board */
#define LV_DPI_DEF 160

#define LV_USE_STDLIB_MALLOC LV_STDLIB_CLIB   /* PC: the board build uses a fixed pool instead */
#define LV_USE_STDLIB_STRING LV_STDLIB_BUILTIN
#define LV_USE_STDLIB_SPRINTF LV_STDLIB_BUILTIN

#define LV_USE_OS LV_OS_NONE
#define LV_USE_DRAW_SW 1
#define LV_DRAW_SW_SUPPORT_RGB565 1
#define LV_USE_LOG 1
#define LV_LOG_LEVEL LV_LOG_LEVEL_WARN
#define LV_LOG_PRINTF 1

#define LV_FONT_MONTSERRAT_12 1
#define LV_FONT_MONTSERRAT_14 1
#define LV_FONT_MONTSERRAT_20 1
#define LV_FONT_MONTSERRAT_24 1
#define LV_FONT_MONTSERRAT_28 1
#define LV_FONT_MONTSERRAT_48 1
#define LV_FONT_DEFAULT &lv_font_montserrat_20

#define LV_USE_SDL 1
#define LV_SDL_INCLUDE_PATH <SDL2/SDL.h>
#define LV_SDL_RENDER_MODE LV_DISPLAY_RENDER_MODE_PARTIAL
#define LV_SDL_BUF_COUNT 1
#define LV_SDL_ACCELERATED 0
#define LV_SDL_FULLSCREEN 0
#define LV_SDL_DIRECT_EXIT 1

#define LV_USE_PERF_MONITOR 0

/* SleepOS: Manrope is drawn at any size from the embedded TTF; snapshots for screenshots */
#define LV_USE_TINY_TTF 1
#define LV_TINY_TTF_FILE_SUPPORT 0
#define LV_USE_SNAPSHOT 1
#define LV_USE_QRCODE 1
#endif
