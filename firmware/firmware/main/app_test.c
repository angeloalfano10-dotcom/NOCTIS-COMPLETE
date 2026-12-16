/* SleepOS board test app: checks every part of the Waveshare board (and the hub, if fitted).
 * Colours, touch, brightness, speaker, microphone (level, record, play back), sensors
 * (I2C scan, RTC, battery, motion, hub temperature/humidity/light, motor), Wi-Fi scan, about. */
#include <stdio.h>
#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_chip_info.h"
#include "esp_flash.h"
#include "esp_psram.h"
#include "esp_mac.h"
#include "esp_system.h"
#include "esp_heap_caps.h"
#include "esp_idf_version.h"
#include "esp_timer.h"
#include "esp_wifi.h"
#include "esp_netif.h"
#include "esp_event.h"
#include "driver/gpio.h"
#include "board.h"
#include "noctis.h"
#include "ui.h"

static void show_list(ui_anim_t anim);
static void to_list(lv_event_t *e) { (void)e; show_list(UI_RIGHT); }

/* ---------------------------------------------------------------- helpers */
static lv_obj_t *page(const char *title)
{
    lv_obj_t *scr = ui_page();
    ui_header(scr, title, to_list, NULL);
    return scr;
}

static void timer_del(lv_event_t *e) { lv_timer_delete(lv_event_get_user_data(e)); }

static lv_timer_t *page_timer(lv_obj_t *scr, lv_timer_cb_t cb, uint32_t ms)
{
    lv_timer_t *t = lv_timer_create(cb, ms, NULL);
    lv_obj_add_event_cb(scr, timer_del, LV_EVENT_DELETE, t);
    return t;
}

static lv_obj_t *text_box(lv_obj_t *scr, int y, int h, const char *txt)
{
    lv_obj_t *box = lv_obj_create(scr);
    ui_plain(box);
    lv_obj_add_flag(box, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_scrollbar_mode(box, LV_SCROLLBAR_MODE_OFF);
    lv_obj_set_size(box, 412, h);
    lv_obj_set_pos(box, 34, y);
    lv_obj_t *l = ui_label(box, f_small, C_TEXT, txt);
    lv_obj_set_width(l, 412);
    lv_obj_set_style_text_line_space(l, 6, 0);
    lv_label_set_long_mode(l, LV_LABEL_LONG_WRAP);
    return l;
}

static lv_obj_t *slider(lv_obj_t *parent, int min, int max, int val)
{
    lv_obj_t *s = lv_slider_create(parent);
    lv_slider_set_range(s, min, max);
    lv_slider_set_value(s, val, LV_ANIM_OFF);
    lv_obj_set_size(s, 380, 10);
    lv_obj_set_style_bg_color(s, C_LINE, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(s, LV_OPA_COVER, LV_PART_MAIN);
    lv_obj_set_style_bg_color(s, C_PERI, LV_PART_INDICATOR);
    lv_obj_set_style_bg_color(s, C_TEXT, LV_PART_KNOB);
    lv_obj_set_style_pad_all(s, 10, LV_PART_KNOB);
    lv_obj_set_ext_click_area(s, 20);
    return s;
}

/* ---------------------------------------------------------------- colours */
static const uint32_t COLS[] = { 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF, 0x000000, 0x808080 };
static const char *COL_NAME[] = { "Red", "Green", "Blue", "White", "Black", "Grey",
                                  "Gradient, plain (bands)", "Gradient, dithered" };
#define N_COLS 8
static int col_i;
static lv_obj_t *col_scr, *col_lbl, *col_sky;

static void colours_draw(void)
{
    char buf[64];
    lv_obj_add_flag(col_sky, LV_OBJ_FLAG_HIDDEN);
    lv_obj_set_style_bg_grad_dir(col_scr, LV_GRAD_DIR_NONE, 0);
    if (col_i < 6) {
        lv_obj_set_style_bg_color(col_scr, lv_color_hex(COLS[col_i]), 0);
    } else if (col_i == 6) {
        lv_obj_set_style_bg_color(col_scr, lv_color_hex(0x27397E), 0);
        lv_obj_set_style_bg_grad_color(col_scr, lv_color_hex(0xFFB27A), 0);
        lv_obj_set_style_bg_grad_dir(col_scr, LV_GRAD_DIR_VER, 0);
    } else {
        ui_sky_set(col_sky, 1000);
        lv_obj_remove_flag(col_sky, LV_OBJ_FLAG_HIDDEN);
    }
    snprintf(buf, sizeof buf, "%s   %d of %d", COL_NAME[col_i], col_i + 1, N_COLS);
    lv_label_set_text(col_lbl, buf);
    lv_obj_set_style_text_color(col_lbl, (col_i == 3 || col_i == 1) ? lv_color_black() : lv_color_white(), 0);
}

static void colours_tap(lv_event_t *e)
{
    (void)e;
    if (++col_i >= N_COLS) {
        show_list(UI_RIGHT);
        return;
    }
    colours_draw();
}

static void open_colours(lv_event_t *e)
{
    (void)e;
    col_i = 0;
    col_scr = ui_screen(lv_color_black());
    col_sky = ui_sky(col_scr);
    col_lbl = ui_label(col_scr, f_small, lv_color_white(), "");
    lv_obj_align(col_lbl, LV_ALIGN_BOTTOM_MID, 0, -18);
    lv_obj_add_event_cb(col_scr, colours_tap, LV_EVENT_CLICKED, NULL);
    colours_draw();
    ui_load(col_scr, UI_LEFT);
}

/* ---------------------------------------------------------------- touch */
static lv_obj_t *touch_layer, *touch_lbl;
static int touch_dots;
static lv_point_t touch_last;

static void touch_pressing(lv_event_t *e)
{
    (void)e;
    lv_point_t p;
    lv_indev_get_point(lv_indev_active(), &p);
    lv_label_set_text_fmt(touch_lbl, "x %d   y %d", (int)p.x, (int)p.y);
    int dx = p.x - touch_last.x, dy = p.y - touch_last.y;
    if (touch_dots && dx * dx + dy * dy < 36) return;
    touch_last = p;
    if (touch_dots >= 400) {
        lv_obj_clean(touch_layer);
        touch_dots = 0;
    }
    lv_obj_t *d = lv_obj_create(touch_layer);
    ui_plain(d);
    lv_obj_set_size(d, 12, 12);
    lv_obj_set_style_radius(d, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_bg_color(d, C_PEACH, 0);
    lv_obj_set_style_bg_opa(d, LV_OPA_COVER, 0);
    lv_obj_set_pos(d, p.x - 6, p.y - 6);
    touch_dots++;
}

static void open_touch(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Touch");
    touch_layer = lv_obj_create(scr);
    ui_plain(touch_layer);
    lv_obj_set_size(touch_layer, 480, 480);
    lv_obj_move_to_index(touch_layer, 0);
    touch_lbl = ui_label(scr, f_small, C_DIM, "Draw with your finger");
    lv_obj_align(touch_lbl, LV_ALIGN_BOTTOM_MID, 0, -22);
    touch_dots = 0;
    lv_obj_add_event_cb(scr, touch_pressing, LV_EVENT_PRESSING, NULL);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- brightness */
static lv_obj_t *bri_lbl;

static void bri_changed(lv_event_t *e)
{
    int v = lv_slider_get_value(lv_event_get_target(e));
    board_backlight(v, 0);
    lv_label_set_text_fmt(bri_lbl, "%d%%", v);
}

static void open_brightness(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Brightness");
    lv_obj_t *s = slider(scr, 2, 100, board_backlight_get());
    lv_obj_align(s, LV_ALIGN_CENTER, 0, 40);
    bri_lbl = ui_label(scr, f_h1, C_TEXT, "");
    lv_label_set_text_fmt(bri_lbl, "%d%%", (int)lv_slider_get_value(s));
    lv_obj_align(bri_lbl, LV_ALIGN_CENTER, 0, -50);
    lv_obj_add_event_cb(s, bri_changed, LV_EVENT_VALUE_CHANGED, NULL);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- speaker */
static int volume = 60;
static void vol_changed(lv_event_t *e) { volume = lv_slider_get_value(lv_event_get_target(e)); }
static void spk_chime(lv_event_t *e) { (void)e; board_chime(volume); }
static void spk_440(lv_event_t *e) { (void)e; board_tone(440, 1200, volume); }
static void spk_1k(lv_event_t *e) { (void)e; board_tone(1000, 1200, volume); }
static void spk_sweep(lv_event_t *e) { (void)e; board_sweep(volume); }
static void spk_stop(lv_event_t *e) { (void)e; board_sound_stop(); }

static void open_speaker(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Speaker");
    lv_obj_t *l = ui_label(scr, f_small, C_DIM, "Volume");
    lv_obj_set_pos(l, 50, 102);
    lv_obj_t *s = slider(scr, 0, 100, volume);
    lv_obj_set_pos(s, 50, 142);
    lv_obj_add_event_cb(s, vol_changed, LV_EVENT_VALUE_CHANGED, NULL);
    struct { const char *t; lv_event_cb_t cb; int x, y; } b[] = {
        { "Chime", spk_chime, 34, 192 }, { "440 Hz", spk_440, 246, 192 },
        { "1 kHz", spk_1k, 34, 268 }, { "Sweep", spk_sweep, 246, 268 },
    };
    for (int i = 0; i < 4; i++) {
        lv_obj_t *bt = ui_button(scr, b[i].t, b[i].cb, NULL);
        lv_obj_set_width(bt, 200);
        lv_obj_set_pos(bt, b[i].x, b[i].y);
    }
    lv_obj_t *st = ui_button_main(scr, "Stop", spk_stop, NULL);
    lv_obj_set_width(st, 412);
    lv_obj_set_pos(st, 34, 400);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- microphone */
static lv_obj_t *mic_bar, *mic_lbl, *mic_state, *mic_play;
static bool mic_was_recording;

static void mic_tick(lv_timer_t *t)
{
    (void)t;
    float db = board_mic_level_db();
    int v = (int)((db + 70) * 100 / 70);
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    lv_bar_set_value(mic_bar, v, LV_ANIM_ON);
    lv_label_set_text_fmt(mic_lbl, "%d dB", (int)db);
    bool rec = board_mic_recording();
    if (rec) lv_label_set_text(mic_state, "Recording, talk now");
    else if (mic_was_recording) lv_label_set_text(mic_state, "Done. Tap Play back.");
    mic_was_recording = rec;
    if (board_has_recording() && !rec) lv_obj_remove_state(mic_play, LV_STATE_DISABLED);
}

static void mic_rec(lv_event_t *e) { (void)e; board_mic_record(3000); }
static void mic_playback(lv_event_t *e) { (void)e; board_play_recording(volume > 40 ? volume : 70); }
static void mic_page_deleted(lv_event_t *e) { (void)e; board_mic_monitor(false); }

static void open_mic(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Microphone");
    mic_lbl = ui_label(scr, f_h1, C_TEXT, "");
    lv_obj_align(mic_lbl, LV_ALIGN_TOP_MID, 0, 104);
    mic_bar = lv_bar_create(scr);
    lv_obj_set_size(mic_bar, 380, 12);
    lv_obj_align(mic_bar, LV_ALIGN_TOP_MID, 0, 208);
    lv_obj_set_style_bg_color(mic_bar, C_LINE, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(mic_bar, LV_OPA_COVER, LV_PART_MAIN);
    lv_obj_set_style_bg_color(mic_bar, C_PEACH, LV_PART_INDICATOR);
    lv_obj_set_style_anim_duration(mic_bar, 90, 0);
    mic_state = ui_label(scr, f_small, C_DIM, "Speak or clap: the bar should move.");
    lv_obj_align(mic_state, LV_ALIGN_TOP_MID, 0, 244);
    lv_obj_t *r = ui_button(scr, "Record 3 s", mic_rec, NULL);
    lv_obj_set_width(r, 200);
    lv_obj_set_pos(r, 34, 400);
    mic_play = ui_button_main(scr, "Play back", mic_playback, NULL);
    lv_obj_set_width(mic_play, 200);
    lv_obj_set_pos(mic_play, 246, 400);
    lv_obj_set_style_bg_opa(mic_play, LV_OPA_30, LV_STATE_DISABLED);
    if (!board_has_recording()) lv_obj_add_state(mic_play, LV_STATE_DISABLED);
    mic_was_recording = false;
    board_mic_monitor(true);
    page_timer(scr, mic_tick, 100);
    lv_obj_add_event_cb(scr, mic_page_deleted, LV_EVENT_DELETE, NULL);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- sensors */
static lv_obj_t *sens_lbl;
static char i2c_found[200];
static uint8_t imu_addr;
static bool hub_light;

static const char *i2c_name(uint8_t a)
{
    switch (a) {
    case 0x14: case 0x5D: return "touch";
    case 0x18: return "speaker codec";
    case 0x20: return "IO expander";
    case 0x23: case 0x5C: return "hub light";
    case 0x34: return "power";
    case 0x40: return "mic ADC";
    case 0x44: return "hub temp";
    case 0x51: return "clock";
    case 0x6A: case 0x6B: return "motion";
    default: return "?";
    }
}

static void sensors_setup(void)
{
    char *p = i2c_found;
    p[0] = 0;
    int n = 0;
    for (uint8_t a = 0x08; a < 0x78; a++) {
        if (!board_i2c_probe(a)) continue;
        p += snprintf(p, sizeof i2c_found - (p - i2c_found), "%s0x%02X %s", n++ ? ", " : "", a, i2c_name(a));
    }
    imu_addr = board_i2c_probe(0x6B) ? 0x6B : (board_i2c_probe(0x6A) ? 0x6A : 0);
    if (imu_addr) {
        uint8_t w1[] = { 0x02, 0x40 }, w2[] = { 0x03, 0x15 }, w3[] = { 0x08, 0x01 };
        board_i2c_write(imu_addr, w1, 2);
        board_i2c_write(imu_addr, w2, 2);
        board_i2c_write(imu_addr, w3, 2);
    }
    uint8_t adc;
    if (board_i2c_read_reg(0x34, 0x30, &adc, 1) == ESP_OK) {
        uint8_t w[] = { 0x30, (uint8_t)(adc | 0x01) };   /* battery voltage measurement on */
        board_i2c_write(0x34, w, 2);
    }
    hub_light = false;
    if (board_i2c_probe(0x23)) {
        uint8_t on = 0x01, cont = 0x10;
        board_i2c_write(0x23, &on, 1);
        board_i2c_write(0x23, &cont, 1);
        hub_light = true;
    }
    gpio_set_direction(GPIO_NUM_0, GPIO_MODE_INPUT);
}

static void sensors_tick(lv_timer_t *t)
{
    (void)t;
    char buf[640];
    char *p = buf;
    size_t left = sizeof buf;
#define ADD(...) do { int _n = snprintf(p, left, __VA_ARGS__); if (_n > 0 && (size_t)_n < left) { p += _n; left -= _n; } } while (0)
    ADD("I2C: %s\n\n", i2c_found[0] ? i2c_found : "nothing found");

    struct tm r;
    if (board_rtc_read(&r)) ADD("Clock chip: %02d:%02d:%02d  %d/%d/%d\n", r.tm_hour, r.tm_min, r.tm_sec, r.tm_mday, r.tm_mon + 1, r.tm_year + 1900);
    else ADD("Clock chip: not set or not found\n");

    uint8_t s1 = 0, s2 = 0, v[2] = { 0 };
    if (board_i2c_read_reg(0x34, 0x00, &s1, 1) == ESP_OK && board_i2c_read_reg(0x34, 0x01, &s2, 1) == ESP_OK &&
        board_i2c_read_reg(0x34, 0x34, v, 2) == ESP_OK) {
        int mv = ((v[0] & 0x1F) << 8) | v[1];
        static const char *chg[] = { "trickle", "pre-charge", "charging", "charging (CV)", "full", "not charging", "?", "?" };
        if (s1 & 0x08) ADD("Battery: %d.%02d V, %s\n", mv / 1000, (mv % 1000) / 10, chg[s2 & 7]);
        else ADD("Battery: not connected\n");
        ADD("USB power: %s\n", (s1 & 0x20) ? "yes" : "no");
    } else {
        ADD("Power chip: not found\n");
    }

    if (imu_addr) {
        uint8_t a[6];
        if (board_i2c_read_reg(imu_addr, 0x35, a, 6) == ESP_OK) {
            int16_t x = (int16_t)(a[0] | a[1] << 8), y = (int16_t)(a[2] | a[3] << 8), z = (int16_t)(a[4] | a[5] << 8);
            ADD("Motion: x %+.2f  y %+.2f  z %+.2f g\n", x / 8192.0, y / 8192.0, z / 8192.0);
        }
    } else {
        ADD("Motion sensor: not found\n");
    }

    bool hub = false;
    if (board_i2c_probe(0x44)) {
        uint8_t cmd = 0xFD, d[6];
        board_i2c_write(0x44, &cmd, 1);
        vTaskDelay(pdMS_TO_TICKS(12));
        if (board_i2c_read(0x44, d, 6) == ESP_OK) {
            float tc = -45 + 175.0f * ((d[0] << 8) | d[1]) / 65535.0f;
            float rh = -6 + 125.0f * ((d[3] << 8) | d[4]) / 65535.0f;
            ADD("Hub temperature: %.1f \xC2\xB0" "C, humidity %.0f%%\n", tc, rh < 0 ? 0 : (rh > 100 ? 100 : rh));
            hub = true;
        }
    }
    if (hub_light) {
        uint8_t d[2];
        if (board_i2c_read(0x23, d, 2) == ESP_OK) {
            ADD("Hub light: %.0f lux\n", ((d[0] << 8) | d[1]) / 1.2f);
            hub = true;
        }
    }
    if (!hub) ADD("Hub: not connected\n");
    ADD("BOOT button: %s", gpio_get_level(GPIO_NUM_0) ? "up" : "pressed");
#undef ADD
    lv_label_set_text(sens_lbl, buf);
}

static void sens_vibrate(lv_event_t *e) { (void)e; board_vibrate(400); }

static void open_sensors(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Sensors and hub");
    sensors_setup();
    sens_lbl = text_box(scr, 92, 296, "");
    lv_obj_t *v = ui_button(scr, "Vibrate the hub", sens_vibrate, NULL);
    lv_obj_set_width(v, 412);
    lv_obj_set_pos(v, 34, 400);
    sensors_tick(NULL);
    page_timer(scr, sensors_tick, 1000);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- Wi-Fi scan */
static lv_obj_t *wifi_lbl;
static volatile int wifi_state;          /* 0 idle, 1 scanning, 2 done */
static char wifi_text[700];

static void wifi_task(void *arg)
{
    (void)arg;
    static bool inited;
    if (!inited) {
        esp_netif_init();
        esp_event_loop_create_default();
        esp_netif_create_default_wifi_sta();
        wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
        esp_wifi_init(&cfg);
        esp_wifi_set_mode(WIFI_MODE_STA);
        esp_wifi_start();
        inited = true;
    }
    esp_wifi_scan_start(NULL, true);
    uint16_t n = 12;
    static wifi_ap_record_t recs[12];
    esp_wifi_scan_get_ap_records(&n, recs);
    char *p = wifi_text;
    size_t left = sizeof wifi_text;
    int w = snprintf(p, left, "%d networks found\n\n", n);
    p += w; left -= w;
    for (int i = 0; i < n && left > 60; i++) {
        w = snprintf(p, left, "%s   %d dBm\n", recs[i].ssid[0] ? (char *)recs[i].ssid : "(hidden)", recs[i].rssi);
        p += w; left -= w;
    }
    wifi_state = 2;
    vTaskDelete(NULL);
}

static void wifi_tick(lv_timer_t *t)
{
    (void)t;
    if (wifi_state == 2) {
        lv_label_set_text(wifi_lbl, wifi_text);
        wifi_state = 0;
    }
}

static void wifi_scan(lv_event_t *e)
{
    (void)e;
    if (wifi_state == 1) return;
    wifi_state = 1;
    lv_label_set_text(wifi_lbl, "Scanning\xE2\x80\xA6");
    xTaskCreatePinnedToCore(wifi_task, "wifiscan", 6144, NULL, 4, NULL, 0);
}

static void open_wifi(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Wi-Fi");
    wifi_lbl = text_box(scr, 92, 296, "Tap Scan to list nearby networks.");
    lv_obj_t *b = ui_button_main(scr, "Scan", wifi_scan, NULL);
    lv_obj_set_width(b, 412);
    lv_obj_set_pos(b, 34, 400);
    page_timer(scr, wifi_tick, 200);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- about */
static lv_obj_t *about_lbl;

static void about_tick(lv_timer_t *t)
{
    (void)t;
    esp_chip_info_t ci;
    esp_chip_info(&ci);
    uint32_t flash = 0;
    esp_flash_get_size(NULL, &flash);
    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    int64_t up = esp_timer_get_time() / 1000000;
    lv_label_set_text_fmt(about_lbl,
        "SleepOS %s\n"
        "ESP32-S3 rev %d.%d, %d cores\n"
        "Flash %lu MB, PSRAM %u MB\n"
        "Free RAM %u KB, PSRAM %u KB\n"
        "MAC %02X:%02X:%02X:%02X:%02X:%02X\n"
        "ESP-IDF %s\n"
        "Up %lld min %lld s",
        SLEEPOS_VERSION, ci.revision / 100, ci.revision % 100, ci.cores,
        (unsigned long)(flash / (1024 * 1024)), (unsigned)(esp_psram_get_size() / (1024 * 1024)),
        (unsigned)(heap_caps_get_free_size(MALLOC_CAP_INTERNAL) / 1024),
        (unsigned)(heap_caps_get_free_size(MALLOC_CAP_SPIRAM) / 1024),
        mac[0], mac[1], mac[2], mac[3], mac[4], mac[5], esp_get_idf_version(), up / 60, up % 60);
}

static void open_about(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("About");
    about_lbl = text_box(scr, 100, 360, "");
    about_tick(NULL);
    page_timer(scr, about_tick, 1000);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- list */
static void exit_test(lv_event_t *e) { (void)e; noctis_go_menu(); }

static const struct { const char *name; lv_event_cb_t open; } PAGES[] = {
    { "Colours", open_colours }, { "Touch", open_touch }, { "Brightness", open_brightness },
    { "Speaker", open_speaker }, { "Microphone", open_mic }, { "Sensors and hub", open_sensors },
    { "Wi-Fi", open_wifi },      { "About", open_about },
};
#define N_PAGES (int)(sizeof PAGES / sizeof PAGES[0])

static void show_list(ui_anim_t anim)
{
    lv_obj_t *scr = ui_page();
    ui_header(scr, "Board test", exit_test, NULL);
    lv_obj_t *list = ui_list(scr, 88, 392);
    for (int i = 0; i < N_PAGES; i++) ui_row(list, NULL, PAGES[i].name, NULL, PAGES[i].open, NULL);
    ui_load(scr, anim);
}

void app_test_open(void) { show_list(UI_LEFT); }

void app_test_page(int n)
{
    ui_no_anim = true;
    if (n <= 0 || n > N_PAGES) show_list(UI_CUT);
    else PAGES[n - 1].open(NULL);
    ui_no_anim = false;
}
