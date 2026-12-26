/* SleepOS hardware layer for the PC simulator: system clock, settings in memory,
 * sound and motor printed to the console, backlight shown as a dark overlay. */
#include <stdio.h>
#include <string.h>
#include "lvgl.h"
#include "noctis/hal.h"
#include "noctis/noctis.h"
#include "noctis/ui.h"

static lv_obj_t *shade;
static uint8_t sim_backlight;
static time_t offset;                      /* set-time moves the simulator clock by this much */

void hal_get_time(struct tm *out)
{
    time_t now = time(NULL) + offset;
    *out = *localtime(&now);
}

void hal_set_time(const struct tm *t)
{
    struct tm c = *t;
    offset = mktime(&c) - time(NULL);
}

void hal_backlight(uint8_t percent)
{
    sim_backlight = percent;
    if (!shade) {
        shade = lv_obj_create(lv_layer_top());
        lv_obj_remove_style_all(shade);
        lv_obj_set_size(shade, LV_PCT(100), LV_PCT(100));
        lv_obj_set_style_bg_color(shade, lv_color_black(), 0);
        lv_obj_remove_flag(shade, LV_OBJ_FLAG_CLICKABLE);
    }
    lv_obj_set_style_bg_opa(shade, (lv_opa_t)(255 - percent * 255 / 100), 0);
}

int hal_sim_backlight(void) { return sim_backlight; }

static int sim_volume = 70;
int hal_volume_get(void) { return sim_volume; }
void hal_volume_set(int v) { sim_volume = v; printf("[sim] volume %d\n", v); }

void hal_sound_chime(uint8_t volume) { printf("[sim] chime at volume %u\n", volume); }
void hal_sound_stop(void) { printf("[sim] sound stop\n"); }
#ifdef NOCTIS_NX
void hal_alarm_volume(int volume) { hal_volume_set(volume); }
void hal_wake_sound(uint8_t tone, uint8_t level) { printf("[sim] tone %u at %u\n", tone, level); }
#endif
void hal_vibrate(uint16_t ms) { printf("[sim] vibrate %u ms\n", ms); }

/* An eight-alarm blob, including links and ring times, is larger than 320
 * bytes. Keep simulation's read-back checks faithful to the device. */
static struct { char key[16]; unsigned char data[sizeof(alarm_book_t) + 512]; size_t len; } store[24];

bool hal_settings_load(const char *key, void *buf, size_t len)
{
    for (size_t i = 0; i < sizeof store / sizeof store[0]; i++)
        if (store[i].len == len && strcmp(store[i].key, key) == 0) {
            memcpy(buf, store[i].data, len);
            return true;
        }
    return false;
}

/* NOCTIS merge: deterministic failed-write test for the alarm store. */
static bool fail_save;
void hal_sim_fail_save(void) { fail_save = true; }

bool hal_sim_storage_full;   /* tests: every save fails, like a full settings partition; erasing still works */

bool hal_settings_erase(const char *key)
{
    for (size_t i = 0; i < sizeof store / sizeof store[0]; i++)
        if (store[i].len && strcmp(store[i].key, key) == 0) { store[i].len = 0; store[i].key[0] = 0; }
    return true;
}

bool hal_settings_save(const char *key, const void *buf, size_t len)
{
    if (fail_save) { fail_save = false; return false; }
    if (hal_sim_storage_full) return false;
    if (len > sizeof store[0].data) return false;
    int at = -1;
    for (int i = 0; i < (int)(sizeof store / sizeof store[0]); i++) {
        if (store[i].len && strcmp(store[i].key, key) == 0) { at = i; break; }
        if (!store[i].len && at < 0) at = i;
    }
    if (at < 0) return false;
    snprintf(store[at].key, sizeof store[at].key, "%s", key);
    memcpy(store[at].data, buf, len);
    store[at].len = len;
    return true;
}

static void back(lv_event_t *e) { (void)e; noctis_go_menu(); }

void hal_open_test_app(void)
{
    lv_obj_t *scr = ui_page();
    ui_header(scr, "Board test", back, NULL);
    lv_obj_t *l = ui_label(scr, f_body, C_DIM, "The board test runs on the real device: screen, touch, speaker, microphone and sensors.");
    lv_obj_set_width(l, 412);
    lv_label_set_long_mode(l, LV_LABEL_LONG_WRAP);
    lv_obj_set_pos(l, 34, 110);
    ui_load(scr, UI_LEFT);
}

const char *hal_name(void) { return "simulator"; }

void hal_ai_toggle(void) { printf("[sim] assistant: toggle\n"); }
void hal_ai_talk(bool pressed) { printf("[sim] assistant: %s\n", pressed ? "talk" : "send"); }

/* Wi-Fi: a few made-up networks; any password of 8 or more characters joins after a moment */
static int wifi_st = 0, join_res = -1;
static uint32_t scan_at, join_at;
static char wifi_ssid[33];

int hal_wifi_status(void) { return wifi_st; }
void hal_sim_wifi(int st) { wifi_st = st; if (st == 2 && !wifi_ssid[0]) snprintf(wifi_ssid, sizeof wifi_ssid, "Home Wi-Fi"); }   /* screenshots */
const char *hal_wifi_name(void) { return wifi_ssid; }
void hal_wifi_scan(void) { scan_at = lv_tick_get(); }

int hal_wifi_results(hal_wifi_net_t *out, int max)
{
    static const hal_wifi_net_t NETS[] = {
        { "Home Wi-Fi", -48, true }, { "Home Wi-Fi 5G", -61, true }, { "Guest", -70, false },
        { "Neighbour", -82, true },
    };
    if (lv_tick_elaps(scan_at) < 1200) return -1;
    int n = 0;
    for (; n < 4 && n < max; n++) out[n] = NETS[n];
    return n;
}

void hal_wifi_join(const char *ssid, const char *password)
{
    snprintf(wifi_ssid, sizeof wifi_ssid, "%s", ssid);
    join_res = strlen(password) >= 8 || !password[0] ? 2 : 3;   /* decided in hal_wifi_join_result */
    join_at = lv_tick_get();
}

int hal_wifi_join_result(void)
{
    if (join_res < 0) return -1;
    if (join_res <= 1) return join_res;
    if (lv_tick_elaps(join_at) < 1500) return -1;
    join_res = join_res == 2 ? 1 : 0;
    if (join_res == 1) wifi_st = 2;
    return join_res;
}

void hal_wifi_setup_mode(bool on)
{
    if (on) wifi_st = 0;
    else if (wifi_st == 0 && wifi_ssid[0]) wifi_st = 2;
    join_res = -1;
}

#ifdef NOCTIS_NX
/* the NOCTIS UI's Wi-Fi picker and sheet slides */
#include "nx_os.h"
#include "nx_bridge.h"
int sim_wifi_scans, sim_wifi_joins, sim_wifi_result = 1;
void nxb_wifi_scan(void)
{
    static const nx_ap AP[] = { { "Home Wi-Fi", -48, 1 }, { "Home Wi-Fi 5G", -61, 1 }, { "Guest", -70, 0 } };
    sim_wifi_scans++;
    if (sim_wifi_result) nx_os_wifi_scan_result(AP, 3);
}
void nxb_wifi_join(const char *ssid, const char *pass)
{
    (void)pass;
    sim_wifi_joins++;
    snprintf(wifi_ssid, sizeof wifi_ssid, "%s", ssid);
    wifi_st = 2;
    nx_os_wifi_status("connected", ssid);
}
void nxb_wifi_closed(void) {}
bool nxb_wifi_connected(void) { return wifi_st == 2; }
bool nx_display_sheet(lv_obj_t *obj, bool up) { (void)obj; (void)up; return false; }
/* NOCTIS merge: the simulator draws the sheet directly, without panel scan-out. */
bool nx_display_sheet_dir(lv_obj_t *obj, int dir) { (void)obj; (void)dir; return false; }
bool nx_display_page(int dir) { (void)dir; return false; }
void noctis_feeds_kick(void) {}
#endif

/* Google Calendar: not linked, with a made-up connect link (hal_sim_calendar(1): linked, for screenshots) */
static int sim_cal;
void hal_sim_calendar(int st) { sim_cal = st; }
int hal_calendar_link(char *url, size_t n) { snprintf(url, n, "%s", sim_cal ? "" : "https://connect.composio.dev/link/lk_example123"); return sim_cal; }
void hal_calendar_watch(bool on) { (void)on; }
const char *hal_calendar_account(void) { return sim_cal == 1 ? "you@gmail.com" : ""; }
void hal_calendar_disconnect(void) { sim_cal = 0; }
