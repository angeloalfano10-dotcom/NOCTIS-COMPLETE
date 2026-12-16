/* Serial dev console: lets tools/devcon.py switch screens, time redraws and grab screenshots
 * from the real board over the USB serial port. One command per line:
 *   show N [anim]   SleepOS screen N (SHOT_* in noctis.h); "anim" plays its normal transition
 *   test N          board test page N (0 = the list)
 *   perf MS         count frames for MS milliseconds, then print fps and frame times
 *   bench N         redraw the whole screen N times, print the time per redraw
 *   time N [MS]     play the transition into screen N and count its frames (default 400 ms)
 *   snap            the screen as raw RGB565: "SNAP w h\n", w*h*2 bytes, "\nEND\n" */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/uart.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "bsp/esp-bsp.h"
#include "board.h"
#include "noctis.h"
#include "ui.h"

#define PORT ((uart_port_t)CONFIG_ESP_CONSOLE_UART_NUM)

static void say(const char *s) { uart_write_bytes(PORT, s, strlen(s)); }

/* ---------------------------------------------------------------- frame timing */
static volatile uint32_t frames;
static volatile int64_t frame_t0, busy_us, worst_us;
static volatile bool timing;

static void render_start(lv_event_t *e) { (void)e; frame_t0 = esp_timer_get_time(); }

static void render_ready(lv_event_t *e)
{
    (void)e;
    if (!timing) return;
    int64_t d = esp_timer_get_time() - frame_t0;
    frames++;
    busy_us += d;
    if (d > worst_us) worst_us = d;
}

static void perf_begin(void)
{
    frames = 0;
    busy_us = worst_us = 0;
    timing = true;
}

static void perf_end(int ms)
{
    vTaskDelay(pdMS_TO_TICKS(ms));
    timing = false;
    char buf[160];
    uint32_t n = frames;
    snprintf(buf, sizeof buf, "PERF frames %lu in %d ms = %.1f fps, frame %.1f ms avg, %.1f ms worst\n",
             (unsigned long)n, ms, n * 1000.0 / ms, n ? busy_us / 1000.0 / n : 0.0, worst_us / 1000.0);
    say(buf);
}

/* redraw the whole current screen n times and time each pass */
static void bench(int n)
{
    int64_t total = 0, worst = 0;
    for (int i = 0; i < n; i++) {
        bsp_display_lock(0);
        lv_obj_invalidate(lv_screen_active());
        int64_t t = esp_timer_get_time();
        lv_refr_now(NULL);
        t = esp_timer_get_time() - t;
        bsp_display_unlock();
        total += t;
        if (t > worst) worst = t;
        vTaskDelay(pdMS_TO_TICKS(20));
    }
    char buf[96];
    snprintf(buf, sizeof buf, "PERF full redraw %.1f ms avg, %.1f ms worst (%d passes)\n",
             total / 1000.0 / n, worst / 1000.0, n);
    say(buf);
}

/* ---------------------------------------------------------------- screenshot */
static void snap(void)
{
    vTaskDelay(pdMS_TO_TICKS(150));                /* let pending redraws land */
    bsp_display_lock(0);
    lv_draw_buf_t *b = lv_snapshot_take(lv_screen_active(), LV_COLOR_FORMAT_RGB565);
    bsp_display_unlock();
    if (!b) {
        say("SNAP fail\n");
        return;
    }
    esp_log_level_set("*", ESP_LOG_NONE);
    char hdr[32];
    snprintf(hdr, sizeof hdr, "SNAP %d %d\n", (int)b->header.w, (int)b->header.h);
    say(hdr);
    for (uint32_t y = 0; y < b->header.h; y++)
        uart_write_bytes(PORT, (const char *)b->data + y * b->header.stride, b->header.w * 2);
    say("\nEND\n");
    uart_wait_tx_done(PORT, pdMS_TO_TICKS(1000));
    esp_log_level_set("*", ESP_LOG_INFO);
    bsp_display_lock(0);
    lv_draw_buf_destroy(b);
    bsp_display_unlock();
}

/* ---------------------------------------------------------------- commands */
static void run(char *line)
{
    char *cmd = strtok(line, " ");
    char *a1 = strtok(NULL, " ");
    char *a2 = strtok(NULL, " ");
    if (!cmd) return;
    if (!strcmp(cmd, "show") && a1) {
        bsp_display_lock(0);
        noctis_debug_show(atoi(a1), a2 && !strcmp(a2, "anim"));
        ui_load_flush();
        bsp_display_unlock();
        say("OK\n");
    } else if (!strcmp(cmd, "test") && a1) {
        bsp_display_lock(0);
        app_test_page(atoi(a1));
        ui_load_flush();
        bsp_display_unlock();
        say("OK\n");
    } else if (!strcmp(cmd, "perf")) {
        perf_begin();
        perf_end(a1 ? atoi(a1) : 1000);
    } else if (!strcmp(cmd, "time") && a1) {
        int64_t t0 = esp_timer_get_time();
        bsp_display_lock(0);
        perf_begin();
        noctis_debug_show(atoi(a1), true);
        ui_load_flush();
        bsp_display_unlock();
        int f, ms, prep;
        float copy_ms;
        display_slide_stats(&f, &ms, &prep, &copy_ms);
        if (f) {
            char buf[200];
            int total = (int)((esp_timer_get_time() - t0) / 1000);
            snprintf(buf, sizeof buf, "PERF slide %d frames in %d ms = %.1f fps, copy %.1f ms/frame; "
                     "build page %d ms, pre-render %d ms\n",
                     f, ms, f * 1000.0 / ms, copy_ms, total - ms - prep, prep);
            timing = false;
            say(buf);
        } else {
            perf_end(a2 ? atoi(a2) : 400);
        }
    } else if (!strcmp(cmd, "bench")) {
        bench(a1 ? atoi(a1) : 10);
    } else if (!strcmp(cmd, "snap")) {
        snap();
    } else {
        say("ERR commands: show N [anim] | test N | perf MS | bench N | time N [MS] | snap\n");
    }
}

static void devcon_task(void *arg)
{
    (void)arg;
    char line[64];
    int n = 0;
    for (;;) {
        uint8_t c;
        if (uart_read_bytes(PORT, &c, 1, portMAX_DELAY) != 1) continue;
        if (c == '\r' || c == '\n') {
            line[n] = 0;
            if (n) run(line);
            n = 0;
        } else if (n < (int)sizeof line - 1) {
            line[n++] = (char)c;
        }
    }
}

void devcon_start(void)
{
    if (uart_driver_install(PORT, 1024, 0, 0, NULL, 0) != ESP_OK) return;
    lv_display_t *d = lv_display_get_default();
    bsp_display_lock(0);
    lv_display_add_event_cb(d, render_start, LV_EVENT_RENDER_START, NULL);
    lv_display_add_event_cb(d, render_ready, LV_EVENT_RENDER_READY, NULL);
    bsp_display_unlock();
    /* bench redraws on this task, and tiny_ttf rasterises glyphs on the caller's stack */
    xTaskCreatePinnedToCore(devcon_task, "devcon", 16 * 1024, NULL, 2, NULL, 0);
}
