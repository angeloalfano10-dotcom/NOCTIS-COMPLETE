/* SleepOS display driver for the Waveshare 4" 480x480 RGB panel.
 *
 * Two full frame buffers live in PSRAM. LVGL draws straight into the hidden one (direct mode)
 * and the panel switches to it at its next refresh, so a half-drawn frame is never shown.
 *
 * Page slides don't go through LVGL. LVGL can't repaint all 480x480 pixels inside one 16.7 ms
 * refresh on this chip (about 30 fps at best), but copying rows can: the new page is rendered
 * once off-screen, the old one is kept, and every refresh the hidden buffer is filled with rows
 * from both at the current offset. That runs at the panel's full 60 Hz. */
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_lcd_panel_ops.h"
#include "esp_lcd_panel_rgb.h"
#include "esp_lcd_touch.h"
#include "esp_lvgl_port.h"
#include "bsp/esp-bsp.h"
#include "bsp/touch.h"
#include "board.h"
#include "ui.h"

#define W BSP_LCD_H_RES
#define H BSP_LCD_V_RES

static const char *TAG = "display";
static esp_lcd_panel_handle_t panel;
static lv_display_t *disp;
static uint16_t *fb[2];
static int front;                       /* the buffer on screen */
static SemaphoreHandle_t switched;

/* called by the driver each time the panel has started scanning a new frame buffer */
static IRAM_ATTR bool frame_done(esp_lcd_panel_handle_t p, const esp_lcd_rgb_panel_event_data_t *e, void *ctx)
{
    BaseType_t woken = pdFALSE;
    xSemaphoreGiveFromISR(switched, &woken);
    return woken == pdTRUE;
}

/* show buffer i from the next refresh on, and wait until the panel has switched to it */
static void present(int i)
{
    xSemaphoreTake(switched, 0);
    esp_lcd_panel_draw_bitmap(panel, 0, 0, W, H, fb[i]);
    xSemaphoreTake(switched, pdMS_TO_TICKS(100));
    front = i;
}

static void flush_cb(lv_display_t *d, const lv_area_t *area, uint8_t *px)
{
    (void)area;
    if (lv_display_flush_is_last(d)) present(px == (uint8_t *)fb[0] ? 0 : 1);
    lv_display_flush_ready(d);
}

static void wake_lvgl(lv_event_t *e)
{
    (void)e;
    lvgl_port_task_wake(LVGL_PORT_EVENT_DISPLAY, NULL);
}

/* ---------------------------------------------------------------- 60 fps page slides */
static uint16_t *old_page;              /* what was on screen when the slide started */
static lv_draw_buf_t *new_page;         /* the incoming page, rendered off-screen */
static int slide_frames, slide_ms, slide_prep_ms;
static int64_t slide_copy_us;

static int ease_out(int p)              /* 0..1000, cubic: quick start, soft landing */
{
    int q = 1000 - p;
    return 1000 - q * q / 1000 * q / 1000;
}

static void compose(uint16_t *dst, const uint16_t *o, const uint16_t *n, int ns, int p, ui_anim_t anim)
{
    const size_t row = W * 2;
    if (anim == UI_UP || anim == UI_DOWN) {
        /* vertical: two solid blocks of rows */
        int off = anim == UI_UP ? H - H * p / 1000 : H * p / 1000;
        const uint16_t *top = anim == UI_UP ? o : n, *bot = anim == UI_UP ? n : o;
        if (anim == UI_UP) {
            memcpy(dst, top, off * row);                                   /* old page stays put */
            for (int y = off; y < H; y++) memcpy(dst + y * W, (const uint8_t *)bot + (y - off) * ns, row);
        } else {
            for (int y = 0; y < off; y++) memcpy(dst + y * W, (const uint8_t *)top + y * ns, row);
            memcpy(dst + off * W, bot, (H - off) * row);                   /* old page slides down */
        }
        return;
    }
    /* horizontal: each row is the end of one page and the start of the other */
    int shift = W * p / 1000;
    for (int y = 0; y < H; y++) {
        uint16_t *d = dst + y * W;
        const uint16_t *orow = o + y * W, *nrow = (const uint16_t *)((const uint8_t *)n + y * ns);
        if (anim == UI_LEFT) {
            memcpy(d, orow + shift, (W - shift) * 2);
            memcpy(d + W - shift, nrow, shift * 2);
        } else {
            memcpy(d, nrow + W - shift, shift * 2);
            memcpy(d + shift, orow, (W - shift) * 2);
        }
    }
}

static bool slide(lv_obj_t *scr, ui_anim_t anim)
{
    if (!old_page || !new_page || anim == UI_CUT) return false;
    int64_t t_start = esp_timer_get_time();
    memcpy(old_page, fb[front], W * H * 2);
    if (lv_snapshot_take_to_draw_buf(scr, LV_COLOR_FORMAT_RGB565, new_page) != LV_RESULT_OK) return false;
    const uint16_t *n = (const uint16_t *)new_page->data;
    int ns = new_page->header.stride;

    int64_t dur = (anim == UI_UP || anim == UI_DOWN) ? 280000 : 230000;
    int64_t t0 = esp_timer_get_time(), copy = 0;
    int frames = 0, p = 0;
    while (p < 1000) {
        int64_t el = esp_timer_get_time() - t0;
        p = el >= dur ? 1000 : ease_out((int)(el * 1000 / dur));
        int back = front ^ 1;
        int64_t c0 = esp_timer_get_time();
        compose(fb[back], old_page, n, ns, p, anim);
        copy += esp_timer_get_time() - c0;
        present(back);
        frames++;
    }
    slide_frames = frames;
    slide_copy_us = copy / frames;
    slide_ms = (int)((esp_timer_get_time() - t0) / 1000);
    slide_prep_ms = (int)((t0 - t_start) / 1000);

    /* hand over to LVGL: the page on screen is exactly what LVGL will draw for scr */
    lv_screen_load_anim(scr, LV_SCR_LOAD_ANIM_NONE, 0, 0, true);
    lv_obj_invalidate(scr);
    return true;
}

void display_slide_stats(int *frames, int *ms, int *prep_ms, float *copy_ms)
{
    *frames = slide_frames;
    *ms = slide_ms;
    *prep_ms = slide_prep_ms;
    *copy_ms = slide_copy_us / 1000.0f;
    slide_frames = 0;
}

/* ---------------------------------------------------------------- start */
lv_display_t *display_start(void)
{
    lvgl_port_cfg_t port = ESP_LVGL_PORT_INIT_CONFIG();
    port.task_stack = 16 * 1024;              /* tiny_ttf draws glyphs on this stack */
    port.task_priority = 4;
    port.task_affinity = 1;                   /* audio and Wi-Fi live on core 0 */
    if (lvgl_port_init(&port) != ESP_OK) return NULL;

    esp_lcd_panel_io_handle_t io = NULL;
    bsp_display_config_t dcfg = { 0 };
    if (bsp_display_new(&dcfg, &panel, &io) != ESP_OK) return NULL;
    if (esp_lcd_rgb_panel_get_frame_buffer(panel, 2, (void **)&fb[0], (void **)&fb[1]) != ESP_OK) {
        ESP_LOGE(TAG, "needs CONFIG_BSP_LCD_RGB_BUFFER_NUMS=2");
        return NULL;
    }
    switched = xSemaphoreCreateBinary();
    const esp_lcd_rgb_panel_event_callbacks_t cbs = { .on_frame_buf_complete = frame_done };
    esp_lcd_rgb_panel_register_event_callbacks(panel, &cbs, NULL);
    front = 0;

    lvgl_port_lock(0);
    disp = lv_display_create(W, H);
    lv_display_set_color_format(disp, LV_COLOR_FORMAT_RGB565);
    lv_display_set_buffers(disp, fb[0], fb[1], W * H * 2, LV_DISPLAY_RENDER_MODE_DIRECT);
    lv_display_set_flush_cb(disp, flush_cb);
    lv_display_add_event_cb(disp, wake_lvgl, LV_EVENT_INVALIDATE_AREA, NULL);
    lv_display_add_event_cb(disp, wake_lvgl, LV_EVENT_REFR_REQUEST, NULL);
    old_page = heap_caps_malloc(W * H * 2, MALLOC_CAP_SPIRAM);
    new_page = lv_draw_buf_create(W, H, LV_COLOR_FORMAT_RGB565, LV_STRIDE_AUTO);
    if (old_page && new_page) ui_slide_hook = slide;
    lvgl_port_unlock();

    esp_lcd_touch_handle_t tp = NULL;
    if (bsp_touch_new(NULL, &tp) == ESP_OK) {
        const lvgl_port_touch_cfg_t touch_cfg = { .disp = disp, .handle = tp };
        lvgl_port_add_touch(&touch_cfg);
    }
    return disp;
}
