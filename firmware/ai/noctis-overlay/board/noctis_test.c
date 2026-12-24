/* NOCTIS board test for the assistant build: colours, touch, brightness, speaker, microphone,
 * sensors and hub, Wi-Fi, about. Same pages as the SleepOS test app, except where the assistant
 * owns the hardware: the speaker plays the NOCTIS chimes through it, the microphone test is a real
 * conversation, and Wi-Fi shows the current network instead of scanning. */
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
#include "driver/gpio.h"
#include "noctis_hw.h"
#include "hal.h"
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
        lv_obj_set_style_bg_color(col_scr, lv_color_hex(0x1C1C1E), 0);
        lv_obj_set_style_bg_grad_color(col_scr, lv_color_hex(0x8E8E93), 0);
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
        lv_obj_t *old = lv_obj_get_child(touch_layer, touch_dots % 400);
        if (old) lv_obj_set_pos(old, p.x - 6, p.y - 6);
        touch_dots++;
        return;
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
    board_backlight_set(v);
    lv_label_set_text_fmt(bri_lbl, "%d%%", v);
}

static void open_brightness(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Brightness");
    int cur = board_backlight_get();
    lv_obj_t *s = slider(scr, 2, 100, cur < 2 ? 100 : cur);
    lv_obj_align(s, LV_ALIGN_CENTER, 0, 40);
    bri_lbl = ui_label(scr, f_h1, C_TEXT, "");
    lv_label_set_text_fmt(bri_lbl, "%d%%", (int)lv_slider_get_value(s));
    lv_obj_align(bri_lbl, LV_ALIGN_CENTER, 0, -50);
    lv_obj_add_event_cb(s, bri_changed, LV_EVENT_VALUE_CHANGED, NULL);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- speaker */
static lv_obj_t *vol_lbl;

static void vol_changed(lv_event_t *e)
{
    int v = lv_slider_get_value(lv_event_get_target(e));
    lv_label_set_text_fmt(vol_lbl, "Volume %d%%", v);
}

static void vol_released(lv_event_t *e)          /* a saved setting: write it once, on release */
{
    board_volume_set(lv_slider_get_value(lv_event_get_target(e)));
}

static void spk_soft(lv_event_t *e) { (void)e; hal_sound_chime(20); }
static void spk_mid(lv_event_t *e) { (void)e; hal_sound_chime(55); }
static void spk_loud(lv_event_t *e) { (void)e; hal_sound_chime(90); }

static void open_speaker(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Speaker");
    int v = board_volume_get();
    vol_lbl = ui_label(scr, f_small, C_DIM, "");
    lv_label_set_text_fmt(vol_lbl, "Volume %d%%", v);
    lv_obj_set_pos(vol_lbl, 50, 102);
    lv_obj_t *s = slider(scr, 0, 100, v);
    lv_obj_set_pos(s, 50, 142);
    lv_obj_add_event_cb(s, vol_changed, LV_EVENT_VALUE_CHANGED, NULL);
    lv_obj_add_event_cb(s, vol_released, LV_EVENT_RELEASED, NULL);
    lv_obj_t *cap = ui_label(scr, f_small, C_DIM, "The alarm chime, at the three steps it rises through:");
    lv_obj_set_width(cap, 412);
    lv_label_set_long_mode(cap, LV_LABEL_LONG_WRAP);
    lv_obj_set_pos(cap, 34, 194);
    lv_event_cb_t cbs[] = { spk_soft, spk_mid, spk_loud };
    const char *names[] = { "Soft", "Medium", "Loud" };
    for (int i = 0; i < 3; i++) {
        lv_obj_t *bt = ui_button(scr, names[i], cbs[i], NULL);
        lv_obj_set_width(bt, 128);
        lv_obj_set_pos(bt, 34 + i * 142, 270);
    }
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- microphone */
static void mic_talk(lv_event_t *e) { (void)e; hal_ai_toggle(); }

static void open_mic(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Microphone");
    text_box(scr, 100, 280,
             "The assistant uses the microphone, so the test is a real conversation.\n\n"
             "Tap Start, then say something. If the microphone works, your words appear under "
             "the face and NOCTIS answers.\n\n"
             "Also try holding the face and speaking from across the room.");
    lv_obj_t *b = ui_button_main(scr, "Start", mic_talk, NULL);
    lv_obj_set_width(b, 412);
    lv_obj_set_pos(b, 34, 400);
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
    case 0x41: return "hub motor";
    case 0x44: return "hub temp";
    case 0x51: return "clock";
    case 0x6A: case 0x6B: return "motion";
    default: return "?";
    }
}

static void sensors_setup(void)
{
    char *p = i2c_found;
    size_t left = sizeof i2c_found;
    p[0] = 0;
    int n = 0;
    for (uint8_t a = 0x08; a < 0x78; a++) {
        if ((a & 0x0F) == 0) vTaskDelay(pdMS_TO_TICKS(1));
        if (!board_i2c_probe(a)) continue;
        if (left > 1) {
            int w = snprintf(p, left, "%s0x%02X %s", n++ ? ", " : "", a, i2c_name(a));
            if (w > 0 && (size_t)w < left) { p += w; left -= (size_t)w; }
            else { left = 0; }
        }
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

static void sens_vibrate(lv_event_t *e) { (void)e; hal_vibrate(400); }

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

/* ---------------------------------------------------------------- Wi-Fi */
static lv_obj_t *wifi_lbl;

static void wifi_tick(lv_timer_t *t)
{
    (void)t;
    wifi_ap_record_t ap;
    if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK)
        lv_label_set_text_fmt(wifi_lbl, "Connected to %s\nSignal %d dBm, channel %d", (char *)ap.ssid, ap.rssi, ap.primary);
    else
        lv_label_set_text(wifi_lbl, "Not connected");
}

static void wifi_change(lv_event_t *e) { (void)e; board_change_wifi(); }

static void open_wifi(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Wi-Fi");
    wifi_lbl = text_box(scr, 100, 120, "");
    lv_obj_t *hint = text_box(scr, 230, 150,
             "Change Wi-Fi leaves the test and opens the list of networks on this screen. Pick one "
             "and type its password.");
    lv_obj_set_style_text_color(hint, C_DIM, 0);
    lv_obj_t *b = ui_button_main(scr, "Change Wi-Fi", wifi_change, NULL);
    lv_obj_set_width(b, 412);
    lv_obj_set_pos(b, 34, 400);
    wifi_tick(NULL);
    page_timer(scr, wifi_tick, 1000);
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
    const char *code = board_setup_code();
    char link[64];
    if (code[0]) snprintf(link, sizeof link, "Setup code: %s (not linked yet)", code);
    else snprintf(link, sizeof link, "Assistant: linked");
    lv_label_set_text_fmt(about_lbl,
        "NOCTIS %s\n%s\n"
        "ESP32-S3 rev %d.%d, %d cores\n"
        "Flash %lu MB, PSRAM %u MB\n"
        "Free RAM %u KB, PSRAM %u KB\n"
        "MAC %02X:%02X:%02X:%02X:%02X:%02X\n"
        "ESP-IDF %s\n"
        "Up %lld min %lld s",
        SLEEPOS_VERSION, link, ci.revision / 100, ci.revision % 100, ci.cores,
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

/* ---------------------------------------------------------------- vibration (no full I2C scan) */
static lv_obj_t *vib_lbl;
static void vib_do(uint16_t ms)
{
    hal_vibrate(ms);
    bool v10 = board_motor_is_v10();
    int rb = board_motor_readback();
    if (vib_lbl) {
        if (v10) {
            lv_label_set_text_fmt(vib_lbl, "Pulsed %u ms\nDriver: Hub v10 PCA9536\n(0x41 active)", (unsigned)ms);
        } else {
            lv_label_set_text_fmt(vib_lbl, "Pulsed %u ms\nDriver: Hub v9 GPIO19\nPin readback: %s",
                                  (unsigned)ms, rb == 1 ? "HIGH (3.3V OK)" : rb == 0 ? "LOW (short/load!)" : "?");
        }
    }
}
static void vib_short(lv_event_t *e) { (void)e; vib_do(80); }
static void vib_med(lv_event_t *e) { (void)e; vib_do(250); }
static void vib_stop(lv_event_t *e) { (void)e; hal_vibrate(0); if (vib_lbl) lv_label_set_text(vib_lbl, "Stopped (GPIO19 LOW)"); }

static void open_vibration(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = page("Vibration");
    bool v10 = board_motor_is_v10();
    vib_lbl = text_box(scr, 92, 130, "");
    lv_label_set_text_fmt(vib_lbl, "Ready (no I2C scan)\nDriver: %s\nTap below to test",
                          v10 ? "Hub v10 PCA9536" : "Hub v9 GPIO19");
    lv_obj_t *b1 = ui_button_main(scr, "Gentle buzz (80 ms)", vib_short, NULL);
    lv_obj_set_width(b1, 412);
    lv_obj_set_pos(b1, 34, 240);
    lv_obj_t *b2 = ui_button(scr, "Longer buzz (250 ms)", vib_med, NULL);
    lv_obj_set_width(b2, 412);
    lv_obj_set_pos(b2, 34, 318);
    lv_obj_t *b3 = ui_button(scr, "Stop", vib_stop, NULL);
    lv_obj_set_width(b3, 412);
    lv_obj_set_pos(b3, 34, 396);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- list */
static void exit_test(lv_event_t *e) { (void)e; noctis_go_menu(); }

static const struct { const char *name; lv_event_cb_t open; } PAGES[] = {
    { "Vibration", open_vibration },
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
