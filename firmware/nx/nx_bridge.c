/* NOCTIS UI (nx_os) on the Xiaozhi assistant firmware, together with SleepOS's own features.
 * The board and display (main/boards/noctis) talk to the UI through noctis.h; this file implements those calls on
 * top of nx_os, and gives nx_os its hardware layer from hal.h (backlight, chimes, settings, the assistant).
 *
 * nx_os is the main UI: face, clock pages, Controls, alarm, voice, Wi-Fi picker. SleepOS's pages (onboarding,
 * alarm list, personality, board test, QR codes) are separate LVGL screens shown over it: while one is up
 * nx_os pauses and its screen is kept (ui_keep_scr), and going back reloads it. Alarms come from SleepOS's
 * alarm list (alarms.c): the next one is shown in nx_os's status line and Controls tile, its sunrise brightens
 * nx_os's dawn glow, and nx_os's alarm screen rings it. */
#include "noctis.h"
#include "hal.h"
#include "ui.h"
#include "nx_os.h"
#include "nx_bridge.h"
#include "nx_theme.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

static noctis_ai_t s_ai;   /* what the assistant last reported */
static lv_obj_t *s_nx_scr; /* nx_os's screen */
static bool s_from_more, s_onboarding, s_sticky, return_tonight, device_menu, device_wifi;
static bool s_test, s_slow;   /* the page on screen: the board test; one that takes a while (the calendar's QR code) */

#ifdef ESP_PLATFORM
static int64_t epoch_ms(void) { struct timeval tv; gettimeofday(&tv, NULL); return (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000; }
#else   /* the simulator's clock can be moved (hal_set_time): screenshots at a chosen time of day */
static int64_t epoch_ms(void) { struct timeval tv; gettimeofday(&tv, NULL); struct tm t; hal_get_time(&t); return (int64_t)mktime(&t) * 1000 + tv.tv_usec / 1000; }
#endif
static void backlight(int p) { hal_backlight((uint8_t)(p < 0 ? 0 : p > 100 ? 100 : p)); }
static void save(const nx_settings *s) { hal_settings_save("nxcfg", s, sizeof *s); }

/* NOCTIS merge: separate from nx_settings and alarms, so upgrades preserve both. */
typedef struct { uint8_t sound, rise, snooze, buzz; } wake_options;
static wake_options wake;
static uint8_t alarm_level, level_draft, night_mode;
static int night_display(void) { return night_mode; }
static void open_tonight(void);
static void device_page(ui_anim_t anim);
static void more_page(ui_anim_t anim);
static void page_open(void);
static const char *display_modes[] = {"Eyes", "Dim clock", "Dark", ""};
static time_t now_s(void);
static void mirror_next(time_t now);
/* NOCTIS merge: never reorder persisted sound IDs. */
const char *const noctis_sounds[NOCTIS_TONE_COUNT] = {
  "Chimes", "Birds", "Rain", "Waves", "First Light", "Porcelain Waltz",
  "East Window", "Orbit", "Daybreak Run", "Terracotta", "Open Road",
  "River Lanterns", "Amber Courtyard"
};
static unsigned phrase_index;
static const char *rise[] = {"15 sec", "1 min", "2 min", ""};
static const char *snooze[] = {"5 min", "9 min", "15 min", ""};
static const int rise_ms[] = {15000, 60000, 120000}, snooze_min[] = {5, 9, 15};
static int snooze_minutes(void) { return snooze_min[wake.snooze]; }
static lv_timer_t *s_alarm_tmr;
static uint32_t s_alarm_t0, last_phrase;
static int s_alarm_vol = -1;
/* NOCTIS merge: retain the ringing tone across snoozes, even after a one-off is removed. */
static int ringing_tone;
int noctis_tone(int slot) {
  unsigned n = slot >= 0 && slot < 8 ? alarm_book()->tones[slot] : 0;
  return n && n <= NOCTIS_TONE_COUNT ? (int)n - 1 : wake.sound;
}

#ifdef ESP_PLATFORM
extern bool bedside_active(void);
extern bool bedside_session(bool on);
extern bool bedside_room_summary(int *observed, int *total, int *quiet);
#else
static bool sim_night;
static bool bedside_active(void) { return sim_night; }
static bool bedside_session(bool on) { sim_night = on; return true; }
static bool bedside_room_summary(int *observed, int *total, int *quiet) {
  (void)observed; (void)total; (void)quiet; return false;
}
#endif
static bool night_start(void) { return bedside_session(true); }
static void night_end(void) { if (bedside_active()) bedside_session(false); }
static bool demo;
static bool is_demo(void) { return demo; }

static void alarm_tick(lv_timer_t *t) {
  if (demo && t) { nx_os_force("idle"); return; }  /* one gentle phrase, then silence */
  uint32_t el = lv_tick_elaps(s_alarm_t0);
  uint32_t duration = rise_ms[wake.rise];
  int v = demo || el < duration ? 55 : 100;
  /* Each 7.92 s field recording fits two ticks. Keep the motor independent. */
  if (!t || el - last_phrase >= 7800) {
    /* NOCTIS merge: the default one-minute rise plays the entire song.
     * Fast skips the middle. Slow repeats pairs of phrases. Keep the final
     * two phrases cycling at full level until Snooze, Stop or timeout. */
    if (ringing_tone >= NOCTIS_FIELD_COUNT) {
      unsigned j = phrase_index++;
      if (demo) v = 3;
      else if (wake.rise == 0) v = j < 2 ? (int)(2*j) : 4 + (j & 1);
      else if (wake.rise == 2 && j < 12) v = 2*(j/6) + (j & 1);
      else v = j < 4 ? j : 4 + (j & 1);
    }
    hal_wake_sound(ringing_tone, (uint8_t)v);
    last_phrase = el;
  }
  if (!demo && wake.buzz && el > 30000 && (el / 4000) % 2 == 0) hal_vibrate(400);
}

static void alarm_sound(bool on, bool ramp) {
  (void)ramp;
  if (on && !s_alarm_tmr) {
    noctis_preview_stop();
    hal_sound_stop();
    int v = hal_volume_get();
    int level = alarm_level ? alarm_level : (v < 60 ? 60 : v);
    if (demo) level = 72;
    if (v != level) { s_alarm_vol = v; hal_alarm_volume(level); }
    s_alarm_t0 = lv_tick_get();
    phrase_index = 0;
    alarm_tick(NULL);
    s_alarm_tmr = lv_timer_create(alarm_tick, 4000, NULL);
  } else if (!on && s_alarm_tmr) {
    lv_timer_delete(s_alarm_tmr); s_alarm_tmr = NULL; hal_sound_stop();
    demo = false;
    if (s_alarm_vol >= 0) { hal_alarm_volume(s_alarm_vol); s_alarm_vol = -1; }
  }
}

static void volume_set(int v) { hal_volume_set(v); }   /* Adjustment is silent. Preview is explicit. */

/* ---------------------------------------------------------------- the last conversation, for the next one */
#define CHAT_MAX 1400
static char *s_chat, *s_chat_last;   /* CHAT_MAX + 1 each, in LVGL's pool (PSRAM): internal RAM is short */
static time_t s_chat_end;
static bool s_chat_live;

static void chat_add(const char *who, const char *text) {
  if (!text || !text[0] || !s_chat) return;
  char line[400];
  snprintf(line, sizeof line, "%s: %s\n", who, text);
  size_t have = strlen(s_chat), add = strlen(line);
  if (add > CHAT_MAX) return;
  if (have + add > CHAT_MAX) {   /* drop the oldest lines */
    const char *p = s_chat;
    while (*p && (size_t)(have - (p - s_chat)) + add > CHAT_MAX) { const char *nl = strchr(p, '\n'); p = nl ? nl + 1 : p + strlen(p); }
    memmove(s_chat, p, strlen(p) + 1);
  }
  strcat(s_chat, line);
}

const char *noctis_recent_chat(int *minutes_ago) {
  if (minutes_ago) *minutes_ago = s_chat_end ? (int)((time(NULL) - s_chat_end) / 60) : -1;
  return s_chat_last ? s_chat_last : "";
}

/* hold the face: start a conversation; tap during one: end it */
static void voice_listen(void) { if (s_ai == NOCTIS_AI_IDLE) hal_ai_toggle(); }
static void voice_cancel(void) { if (s_ai != NOCTIS_AI_IDLE) hal_ai_toggle(); }

static void wifi_scan(void) { nxb_wifi_scan(); }
static void wifi_connect(const char *ssid, const char *pass) { nxb_wifi_join(ssid, pass); }
static void wifi_closed(void) {
  nxb_wifi_closed();
  if (device_wifi && !strcmp(nx_os_mode_name(), "controls")) {
    page_open();
    device_page(UI_RIGHT);
  }
  device_wifi = false;
}
static void conn_tick(lv_timer_t *t) {
  bool on = nxb_wifi_connected(); nx_os_set_conn(false, on); (void)t;
  /* A failed connection never replaces the clock. Controls still opens Wi-Fi. */
  const char *name = on ? hal_wifi_name() : "";
  nx_settings *s = nx_os_settings();
  if (name[0] && strcmp(s->wifi_ssid, name)) { snprintf(s->wifi_ssid, sizeof s->wifi_ssid, "%s", name); nx_os_settings_changed(false); }
  /* a page left open (More, Alarms, Personality): back to the face after 2 minutes without a touch, or it stayed
   * up all night at full brightness. A QR code gets 10 minutes (signing in on the phone); the setup and the board
   * test stay. */
  if (lv_screen_active() != s_nx_scr && !s_onboarding && !s_test
      && lv_display_get_inactive_time(NULL) > (s_sticky || s_slow ? 600000u : 120000u)) noctis_go_home();
}

/* ---------------------------------------------------------------- SleepOS pages over nx_os */
static void page_open(void) { nx_os_pause(true); }

/* back to nx_os: the page drops away and nx_os's screen is revealed */
static void nx_show(void) {
  return_tonight = device_menu = device_wifi = false;
  s_sticky = false; s_test = false; s_slow = false;
  if (lv_screen_active() == s_nx_scr) { nx_os_pause(false); return; }
  ui_load_flush();
  lv_screen_load_anim(s_nx_scr, LV_SCR_LOAD_ANIM_NONE, 0, 0, true);   /* deletes the page */
  nx_os_pause(false);
  nx_os_tick_now();
  lv_obj_update_layout(s_nx_scr);
  if (!ui_no_anim) nx_display_sheet(NULL, false);
}

static void more_back(lv_event_t *e) { (void)e; s_from_more = false; mirror_next(now_s()); nx_show(); }
static void more_alarms(lv_event_t *e) { (void)e; noctis_alarms_page(); }
static void more_personality(lv_event_t *e) { (void)e; noctis_personality_settings(); }
static void more_calendar(lv_event_t *e) { (void)e; s_slow = true; noctis_calendar_settings(); }
static void more_preview(lv_event_t *e) { (void)e; s_from_more = false; noctis_wake_demo(); }
static void more_test(lv_event_t *e) { (void)e; s_test = true; hal_open_test_app(); }
static void more_setup(lv_event_t *e) { (void)e; s_from_more = false; s_onboarding = true; nx_show(); nx_os_hello(); }   /* NOCTIS's welcome and the setup again */

static lv_obj_t *t_h, *t_m, *t_d, *t_mo, *t_y;
#define YEAR0 2025
static lv_obj_t *time_hint, *auto_clock;
static struct tm initial_clock;
static void options_back(lv_event_t *e) { (void)e; noctis_go_menu(); }

static void time_back(lv_event_t *e)
{
    if (lv_roller_get_selected(t_h) != initial_clock.tm_hour ||
        lv_roller_get_selected(t_m) != initial_clock.tm_min ||
        lv_roller_get_selected(t_d) + 1 != initial_clock.tm_mday ||
        lv_roller_get_selected(t_mo) != initial_clock.tm_mon ||
        lv_roller_get_selected(t_y) + YEAR0 != initial_clock.tm_year + 1900)
        ui_confirm_loss("Discard time changes?", "Discard changes", options_back);
    else options_back(e);
}

static void time_save(lv_event_t *e)
{
    (void)e;
    struct tm t = { 0 };
    t.tm_hour = (int)lv_roller_get_selected(t_h);
    t.tm_min = (int)lv_roller_get_selected(t_m);
    t.tm_mday = (int)lv_roller_get_selected(t_d) + 1;
    t.tm_mon = (int)lv_roller_get_selected(t_mo);
    t.tm_year = YEAR0 + (int)lv_roller_get_selected(t_y) - 1900;
    t.tm_isdst = -1;
    int day = t.tm_mday;
    if (mktime(&t) == (time_t)-1 || t.tm_mday != day) {
        lv_label_set_text(time_hint, "Check the day and month");
        return;
    }
    hal_set_time(&t);
    if (auto_clock == lv_screen_active()) {
        auto_clock = NULL;
        noctis_go_home();
        nx_os_force("clock");
    } else noctis_go_menu();
}

static void show_set_time(lv_event_t *e)
{
    struct tm now;
    hal_get_time(&now);
    lv_obj_t *scr = ui_page();
    auto_clock = e ? NULL : scr;
    if (now.tm_year < YEAR0 - 1900) { now.tm_year = 126; now.tm_mon = 0; now.tm_mday = 1; now.tm_hour = 12; now.tm_min = 0; }
    time_hint = ui_label(scr, f_small, C_PERI, "Local time  ·  Works offline");
    lv_obj_align(time_hint, LV_ALIGN_TOP_MID, 0, 76);
    initial_clock = now;
    ui_header(scr, "Time & date", time_back, NULL);

    ui_time_wheels(scr, 103, 148, now.tm_hour, now.tm_min, &t_h, &t_m);

    static char days[31 * 3 + 1], years[75 * 5 + 1];
    char *p = days;
    for (int i = 1; i <= 31; i++) p += sprintf(p, i > 1 ? "\n%d" : "%d", i);
    p = years;
    for (int i = 0; i < 75; i++) p += sprintf(p, i ? "\n%d" : "%d", YEAR0 + i);
    int ysel = now.tm_year + 1900 - YEAR0;
    if (ysel < 0) ysel = 0;
    if (ysel > 74) ysel = 74;
    t_d = ui_wheel(scr, days, now.tm_mday - 1, 90, false, false);
    t_mo = ui_wheel(scr, "January\nFebruary\nMarch\nApril\nMay\nJune\nJuly\nAugust\nSeptember\nOctober\nNovember\nDecember",
                    now.tm_mon, 190, false, false);
    t_y = ui_wheel(scr, years, ysel, 102, false, false);
    lv_obj_t *dw[] = { t_d, t_mo, t_y };
    int dx[] = { 34, 134, 344 };
    for (int i = 0; i < 3; i++) {
        lv_obj_set_height(dw[i], 124);
        lv_obj_set_pos(dw[i], dx[i], 264);         /* on the lit part of the sky: no fade */
    }

    lv_obj_t *save = ui_button_main(scr, "Set time", time_save, NULL);
    lv_obj_set_width(save, 412);
    lv_obj_set_pos(save, 34, 400);
    ui_load(scr, UI_LEFT);
}

static lv_obj_t *tone_choice, *rise_choice, *snooze_choice, *motor_choice;
static uint8_t chosen(lv_obj_t *m, int n) {
  for (int i = 0; i < n; i++)
    if (lv_buttonmatrix_has_button_ctrl(m, i, LV_BUTTONMATRIX_CTRL_CHECKED)) return i;
  return 0;
}
static lv_obj_t *preview_title, *level_title, *save_indicator, *level_buttons[2];
static lv_timer_t *preview_timer, *sample_timer;
static int sample_volume = -1;
void noctis_preview_stop(void) {
  if (!sample_timer) return;
  lv_timer_delete(sample_timer);
  sample_timer = NULL;
  hal_sound_stop();
  if (sample_volume >= 0) hal_alarm_volume(sample_volume);
  sample_volume = -1;
}
static void sample_done(lv_timer_t *t) {
  (void)t;
  noctis_preview_stop();
}
void noctis_preview(int tone) {
  if (s_alarm_tmr) return;
  noctis_preview_stop();
  sample_volume = hal_volume_get();
  hal_alarm_volume(72);
  hal_wake_sound(tone, tone >= NOCTIS_FIELD_COUNT ? 3 : 55);
  sample_timer = lv_timer_create(sample_done, 4400, NULL);
}

static void preview_finished(lv_timer_t *timer) {
  (void)timer;
  preview_timer = NULL;
  lv_label_set_text(preview_title, "Play sound");
}
static void preview_stop(lv_event_t *e) {
  (void)e;
  if (!preview_timer) return;
  lv_timer_delete(preview_timer);
  preview_timer = NULL;
  noctis_preview_stop();
  if (!e || lv_event_get_code(e) != LV_EVENT_DELETE)
    lv_label_set_text(preview_title, "Play sound");
}
static void listen_softly(lv_event_t *e) {
  if (preview_timer) { preview_stop(e); return; }
  noctis_preview(wake.sound);
  lv_label_set_text(preview_title, "Stop preview");
  preview_timer = lv_timer_create(preview_finished, 4400, NULL);
  lv_timer_set_repeat_count(preview_timer, 1);
}
static void wake_back(lv_event_t *e) { preview_stop(e); options_back(e); }
/* NOCTIS merge: simple preferences apply on release. Changing the sound never
 * starts playback. Alarm time and wall-clock edits keep an explicit commit. */
static void wake_change(lv_event_t *e) {
  (void)e;
  wake_options draft = {wake.sound, chosen(rise_choice, 3), chosen(snooze_choice, 3),
                        lv_obj_has_state(motor_choice, LV_STATE_CHECKED)};
  if (memcmp(&draft, &wake, sizeof wake)) {
    wake = draft;
    hal_settings_save("wake_v1", &wake, sizeof wake);
  }
  lv_label_set_text(save_indicator, "Saved");
}
static void default_pick(int id) {
  wake.sound = id;
  hal_settings_save("wake_v1", &wake, sizeof wake);
  lv_label_set_text_fmt(lv_obj_get_child(tone_choice, 0), "Sound  ·  %s", noctis_sounds[id]);
  lv_label_set_text(save_indicator, "Saved");
}
static void default_gallery(lv_event_t *e) {
  preview_stop(e);
  noctis_gallery(wake.sound, default_pick);
}
static void refresh_level(void) {
  lv_label_set_text_fmt(level_title, "%d%%", (int)level_draft);
  for (int i=0; i<2; ++i) {
    if (level_draft == (i ? 100 : 60)) lv_obj_add_state(level_buttons[i], LV_STATE_DISABLED);
    else lv_obj_remove_state(level_buttons[i], LV_STATE_DISABLED);
  }
}
static void level_step(lv_event_t *e) {
  int value = level_draft + (int)(intptr_t)lv_event_get_user_data(e);
  level_draft = value > 100 ? 100 : value < 60 ? 60 : value;
  if (level_draft != alarm_level) {
    alarm_level = level_draft;
    hal_settings_save("wake_level", &alarm_level, sizeof alarm_level);
  }
  refresh_level();
  lv_label_set_text(save_indicator, "Saved");
}
static lv_obj_t *wake_row(lv_obj_t *scr, int y, const char *name, const char **labels, int index) {
  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, name), 34, y+15);
  lv_obj_t *m = ui_segmented(scr, labels, index, 290);
  lv_obj_set_pos(m, 156, y);
  lv_obj_add_event_cb(m, wake_change, LV_EVENT_VALUE_CHANGED, NULL);
  return m;
}
static void more_wake(lv_event_t *e) {
  (void)e;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Defaults", wake_back, NULL);
  lv_obj_add_event_cb(scr, preview_stop, LV_EVENT_DELETE, NULL);
  save_indicator = ui_label(scr, f_small, C_PERI, "Auto-save");
  lv_obj_align(save_indicator, LV_ALIGN_TOP_RIGHT, -34, 32);
  tone_choice = ui_button(scr, "", default_gallery, NULL);
  lv_obj_set_size(tone_choice, 412, 56);
  lv_label_set_text_fmt(lv_obj_get_child(tone_choice, 0), "Sound  ·  %s", noctis_sounds[wake.sound]);
  lv_obj_set_pos(tone_choice, 34, 88);

  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, "Alarm volume"), 34, 171);
  level_draft = alarm_level ? alarm_level : hal_volume_get();
  if (level_draft < 60) level_draft = 60;
  level_title = ui_label(scr, f_body, C_TEXT, "");
  lv_obj_align(level_title, LV_ALIGN_TOP_MID, 111, 168);
  for (int i=0; i<2; ++i) {
    lv_obj_t *step = level_buttons[i] = ui_button(scr, i ? "+" : "-", level_step, (void *)(intptr_t)(i ? 10 : -10));
    lv_obj_set_size(step, 56, 52);
    lv_obj_set_pos(step, 256 + i*134, 157);
  }
  refresh_level();
  rise_choice = wake_row(scr, 220, "Fade in", rise, wake.rise);
  snooze_choice = wake_row(scr, 284, "Snooze", snooze, wake.snooze);
  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, "Vibrate after 30 seconds"), 34, 357);
  motor_choice = ui_switch(scr, wake.buzz);
  lv_obj_add_event_cb(motor_choice, wake_change, LV_EVENT_VALUE_CHANGED, NULL);
  lv_obj_set_pos(motor_choice, 375, 350);
  lv_obj_t *preview = ui_button(scr, "Play sound", listen_softly, NULL);
  preview_title = lv_obj_get_child(preview, 0);
  lv_obj_set_size(preview, 228, 60); lv_obj_set_pos(preview, 34, 402);
  lv_obj_t *done = ui_button_main(scr, "Done", wake_back, NULL);
  lv_obj_set_size(done, 172, 60); lv_obj_set_pos(done, 274, 402);
  ui_load(scr, UI_LEFT);
}

static void replay_intro(lv_event_t *e) {
  (void)e;
  s_from_more = false;
  nx_os_force("boot");
  nx_show();
}

/* Two fixed pages put every row in reach without scrolling a technical menu. */
static void settings_row(lv_obj_t *scr, int i, const lv_image_dsc_t *icon, const char *name,
                         const char *value, lv_event_cb_t cb) {
  /* NOCTIS merge: group related actions without changing hit areas. */
  if (i % 3 == 0) {
    lv_obj_t *group = lv_obj_create(scr); ui_plain(group);
    lv_obj_set_pos(group, 22, i ? 276 : 82);
    lv_obj_set_size(group, 436, 188);
    lv_obj_set_style_radius(group, 23, 0);
    lv_obj_set_style_bg_color(group, C_TILE, 0);
    lv_obj_set_style_bg_opa(group, LV_OPA_COVER, 0);
  }
  lv_obj_t *row = lv_button_create(scr);
  ui_plain(row);
  lv_obj_add_flag(row, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_size(row, 436, 62);
  lv_obj_set_pos(row, 22, 82 + 63*i + (i >= 3 ? 5 : 0));
  lv_obj_set_style_bg_color(row, C_PRESS, LV_STATE_PRESSED);
  lv_obj_set_style_bg_opa(row, LV_OPA_COVER, LV_STATE_PRESSED);
  lv_obj_set_style_radius(row, 18, 0);
  lv_obj_add_event_cb(row, cb, LV_EVENT_CLICKED, NULL);
  if (icon) lv_obj_align(ui_icon(row, icon, i<3 ? C_PEACH : lv_color_hex(0xB4C0FF)), LV_ALIGN_LEFT_MID, 10, 0);
  else {
    static nx_icon wifi;
    nx_icon_create(&wifi, row, NX_IC_WIFI, 27);
    nx_icon_color(&wifi, C_PERI, C_TILE);
    lv_obj_align(wifi.root, LV_ALIGN_LEFT_MID, 11, 0);
  }
  lv_obj_align(ui_label(row, f_body, C_TEXT, name), LV_ALIGN_LEFT_MID, 57, -1);
  if (value) lv_obj_align(ui_label(row, f_small, C_DIM, value), LV_ALIGN_RIGHT_MID, -39, 0);
  lv_obj_t *arrow = ui_icon(row, &icon_back, C_DIM);
  lv_image_set_rotation(arrow, 1800);
  lv_obj_align(arrow, LV_ALIGN_RIGHT_MID, -2, 0);
  if (i % 3 != 2) {
    lv_obj_t *line = lv_obj_create(row); ui_plain(line);
    lv_obj_set_size(line, i == 2 ? 410 : 366, 1);
    lv_obj_align(line, LV_ALIGN_BOTTOM_RIGHT, -12, 0);
    lv_obj_set_style_bg_color(line, C_LINE, 0);
    lv_obj_set_style_bg_opa(line, LV_OPA_COVER, 0);
  }
}
static void device_back(lv_event_t *e) { (void)e; more_page(UI_RIGHT); }
static void device_open(lv_event_t *e) { (void)e; device_page(UI_LEFT); }
static void device_network(lv_event_t *e) {
  (void)e;
  nx_os_force("wifi");
  nx_show();
  device_wifi = true;
}
static void confirm_device_action(bool setup) {
  lv_obj_t *scr = ui_page();
  ui_header(scr, setup ? "Set up again" : "Sunrise preview", options_back, NULL);
  lv_obj_align(ui_icon(scr, setup ? &icon_restart : &icon_sunrise, C_PERI), LV_ALIGN_TOP_MID, 0, 130);
  lv_obj_t *info = ui_label(scr, f_body, C_TEXT, setup ?
    "Go through the welcome screens and choose your first alarm again?" :
    "The screen will brighten for 20 seconds, then play your alarm sound.");
  lv_obj_set_width(info, 382); lv_obj_set_style_text_align(info, LV_TEXT_ALIGN_CENTER, 0);
  lv_obj_align(info, LV_ALIGN_TOP_MID, 0, 194);
  lv_obj_t *back = ui_button(scr, "Cancel", options_back, NULL);
  lv_obj_set_size(back, 170, 64); lv_obj_set_pos(back, 34, 380);
  lv_obj_t *yes = ui_button_main(scr, setup ? "Start setup" : "Play preview", setup ? more_setup : more_preview, NULL);
  lv_obj_set_size(yes, 228, 64); lv_obj_set_pos(yes, 218, 380);
  ui_load(scr, UI_LEFT);
}
static void confirm_setup(lv_event_t *e) { (void)e; confirm_device_action(true); }
static void confirm_preview(lv_event_t *e) { (void)e; confirm_device_action(false); }
static void device_page(ui_anim_t anim) {
  s_from_more = true; device_menu = true; s_slow = s_test = false;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Device", device_back, NULL);
  char u[8]; int cal = hal_calendar_link(u, sizeof u);
  settings_row(scr, 0, NULL, "Wi-Fi", nxb_wifi_connected() ? "Connected" : "Offline", device_network);
  settings_row(scr, 1, &icon_calendar, "Google Calendar", cal == 1 ? "Linked" : "Not linked", more_calendar);
  settings_row(scr, 2, &icon_moon, "Replay intro", "Silent", replay_intro);
  settings_row(scr, 3, &icon_sunrise, "Sunrise preview", "Sound on", confirm_preview);
  settings_row(scr, 4, &icon_sliders, "Board test", NULL, more_test);
  settings_row(scr, 5, &icon_restart, "Set up again", NULL, confirm_setup);
  ui_load(scr, anim);
}
static lv_obj_t *night_rows[3], *night_marks[3];
static void night_select(lv_event_t *e) {
  if (e) {
    night_mode = (uint8_t)(intptr_t)lv_event_get_user_data(e);
    hal_settings_save("night_mode", &night_mode, 1);
  }
  for (int i=0; i<3; ++i) {
    bool active = i == night_mode;
    lv_obj_set_style_bg_color(night_rows[i], active ? lv_color_hex(0x2A1E17) : C_TILE, 0);
    lv_obj_set_style_border_width(night_rows[i], active ? 2 : 0, 0);
    lv_obj_set_style_bg_opa(night_marks[i], active ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_color(night_marks[i], active ? C_PERI : C_FAINT, 0);
  }
}
static void night_page(lv_event_t *e) {
  (void)e;
  static const char *desc[] = {"Tap the sleepy eyes for the time", "Keep the time softly lit", "Screen off until a tap or sunrise"};
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Night display", options_back, NULL);
  for (int i=0; i<3; ++i) {
    lv_obj_t *b = night_rows[i] = lv_button_create(scr);
    ui_plain(b); lv_obj_add_flag(b, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_size(b, 412, 90); lv_obj_set_pos(b, 34, 92+i*102);
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0); lv_obj_set_style_radius(b, 24, 0);
    lv_obj_set_style_border_color(b, C_PERI, 0);
    lv_obj_set_style_bg_color(b, C_PRESS, LV_STATE_PRESSED);
    lv_obj_set_pos(ui_label(b, f_body, C_TEXT, display_modes[i]), 20, 12);
    lv_obj_set_pos(ui_label(b, f_small, C_DIM, desc[i]), 20, 50);
    lv_obj_t *dot = night_marks[i] = lv_obj_create(b); ui_plain(dot);
    lv_obj_set_size(dot, 20, 20); lv_obj_align(dot, LV_ALIGN_RIGHT_MID, -20, 0);
    lv_obj_set_style_radius(dot, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(dot, 2, 0); lv_obj_set_style_bg_color(dot, C_PERI, 0);
    lv_obj_add_event_cb(b, night_select, LV_EVENT_CLICKED, (void *)(intptr_t)i);
  }
  night_select(NULL);
  lv_obj_align(ui_label(scr, f_small, C_DIM, "Saves on tap  ·  Alarms stay on"), LV_ALIGN_TOP_MID, 0, 416);
  ui_load(scr, UI_LEFT);
}
static void more_page(ui_anim_t anim) {
  s_from_more = true; device_menu = s_test = s_slow = false;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Settings", more_back, NULL);
  struct tm t; hal_get_time(&t); time_t now = mktime(&t), when;
  char next[32] = "Off", sound[36], date[32] = "Set time";
  if (t.tm_year < 125) strcpy(next, "Set time");
  else {
    strftime(date, sizeof date, "%d %b", &t);
    if (noctis_alarm_next(now, &when, NULL)) strftime(next, sizeof next, "%H:%M", localtime(&when));
  }
  snprintf(sound, sizeof sound, "%s · %dm", wake.sound < NOCTIS_FIELD_COUNT ? noctis_sounds[wake.sound] : "Music", snooze_minutes());
  settings_row(scr, 0, &icon_bell, "Alarm times", next, more_alarms);
  settings_row(scr, 1, &icon_sunrise, "Alarm defaults", sound, more_wake);
  settings_row(scr, 2, &icon_moon, "Night display", display_modes[night_mode], night_page);
  settings_row(scr, 3, &icon_clock, "Time & date", date, show_set_time);
  settings_row(scr, 4, &icon_smile, "Personality", noctis_style_name(noctis_style()), more_personality);
  settings_row(scr, 5, &icon_sliders, "Device", "Wi-Fi & setup", device_open);
  ui_load(scr, anim);
}
static void open_more(void) { device_wifi = false; page_open(); more_page(UI_LEFT); }
static void open_alarms(void) { device_menu = s_from_more = false; page_open(); noctis_alarms_page(); }

/* ---------------------------------------------------------------- alarms (alarms.c) through nx_os */
static uint32_t demo_start;
static bool preview_sunrise;
static char s_label[24];
static int s_ring_slot = -1;
static int s_switched = -1;   /* the alarm the Controls switch last turned off */

static time_t now_s(void) { struct tm t; hal_get_time(&t); return mktime(&t); }

static const char *alarm_label(void) {
  static char b[64]; time_t when; int slot;
  if (now_s() < 1735689600) return "Set time in Settings";
  if (!noctis_alarm_next(now_s(), &when, &slot)) return "No alarm set";
  const noctis_alarm_t *a = noctis_alarm_at(slot); char d[24];
  noctis_alarm_describe(a, d, sizeof d);
  snprintf(b, sizeof b, "%s · %s", a->label[0] ? a->label : "Alarm", d);
  return b;
}

static bool alarm_switch(bool on) {
  time_t now = now_s(), when;
  int slot;
  bool saved = false;
  if (!on && noctis_alarm_next(now, &when, &slot)) {
    noctis_alarm_t a = *noctis_alarm_at(slot);
    a.enabled = 0;
    saved = noctis_alarm_save(slot, &a) >= 0;
    if (saved) s_switched = slot;
  } else if (on) {
    int pick = s_switched >= 0 && noctis_alarm_at(s_switched) ? s_switched : -1;
    for (int i = 0; pick < 0 && i < NOCTIS_ALARM_MAX; i++)
      if (noctis_alarm_at(i) && !noctis_alarm_at(i)->enabled) pick = i;
    if (pick >= 0) {
      noctis_alarm_t a = *noctis_alarm_at(pick);
      a.enabled = 1;
      saved = noctis_alarm_save(pick, &a) >= 0;
    }
  }
  mirror_next(now);
  return saved;
}

/* nx_os shows the next alarm from its settings: keep them in step with the alarm list */
static time_t next_ring;
static void next_status(char *buf, size_t size) {
  time_t now = now_s();
  if (now < 1735689600 || next_ring <= now) return;
  struct tm at = *localtime(&next_ring);
  char hm[12];
  nx_fmt_min(hm, sizeof hm, at.tm_hour * 60 + at.tm_min, nx_os_settings()->clock24);
  int minutes = (int)((next_ring - now + 59) / 60);
  if (minutes < 1440) {
    char duration[24]; nx_fmt_dur(duration, sizeof duration, minutes);
    snprintf(buf, size, "%s  ·  in %s", hm, duration);
  } else {
    char date[24]; strftime(date, sizeof date, "%a %d %b", &at);
    snprintf(buf, size, "%s  ·  %s", hm, date);
  }
}
static void mirror_next(time_t now) {
  nx_settings *s = nx_os_settings(); time_t when; int slot; bool on = noctis_alarm_next(now, &when, &slot);
  next_ring = on ? when : 0;
  uint8_t h = s->alarm_h, m = s->alarm_m;
  if (on) { struct tm a = *localtime(&when); h = (uint8_t)a.tm_hour; m = (uint8_t)a.tm_min; }
  if (on == s->alarm_on && h == s->alarm_h && m == s->alarm_m && s->alarm_days == 0x7F) return;
  s->alarm_on = on; s->alarm_h = h; s->alarm_m = m; s->alarm_days = 0x7F;
  nx_os_settings_changed(false);
}

/* the morning wake-up for nx_os's night/evening: the first alarm between 03:00 and 11:59 in the next day, else 07:00 */
static int compute_wake_min(void) {
  /* Use the actual occurrence, including weekday masks, skips and dated alarms. */
  time_t now = now_s(), when;
  time_t cursor = now;
  for (int i = 0; i < NOCTIS_ALARM_MAX && noctis_alarm_next(cursor, &when, NULL); i++) {
    if (when - now > 86400) break;
    struct tm d = *localtime(&when);
    if (d.tm_hour >= 3 && d.tm_hour < 12) return d.tm_hour * 60 + d.tm_min;
    cursor = when;
  }
  return 420;
}

/* Called by both the colour and backlight paths every frame. */
static int wake_min(void) {
  static int cached;
  static uint32_t updated;
  if (!updated || lv_tick_elaps(updated) >= 1000) {
    cached = compute_wake_min();
    updated = lv_tick_get();
  }
  return cached;
}

/* NOCTIS merge: an offline, one-screen check before putting the phone away. */
static lv_obj_t *tonight_scr, *tonight_day, *tonight_time, *tonight_detail, *skip_btn, *night_hint;
static time_t shown_ring, shown_skip;
static int shown_slot;

static lv_obj_t *action(lv_obj_t *scr, int x, int y, int width, const char *title, lv_event_cb_t cb, bool primary) {
  lv_obj_t *button = primary ? ui_button_main(scr, title, cb, NULL) : ui_button(scr, title, cb, NULL);
  lv_obj_set_size(button, width, 60);
  lv_obj_set_pos(button, x, y);
  return button;
}

static void refresh_tonight(void) {
  time_t now = now_s(), snooze = nx_os_snooze_time();
  char date[48] = "", hm[20] = "--:--", detail[80] = "", skip_text[36] = "";
  bool ready = now >= 1735689600;
  shown_slot = -1;
  shown_ring = 0;
  shown_skip = noctis_alarm_skipped(now, NULL);
  if (ready) noctis_alarm_next(now, &shown_ring, &shown_slot);
  bool snoozing = snooze > now && (!shown_ring || snooze <= shown_ring);
  if (snoozing) { shown_ring = snooze; shown_slot = -1; }
  const noctis_alarm_t *a = noctis_alarm_at(shown_slot);
  if (!ready) {
    strcpy(date, "Time not set");
    strcpy(detail, "Set the time in Settings before bed");
  } else if (!shown_ring) {
    strcpy(date, "No upcoming alarm");
    strcpy(detail, "Tap Alarms to choose a wake-up time");
  } else {
    struct tm at = *localtime(&shown_ring);
    strftime(date, sizeof date, snoozing ? "Snoozing until" : "%A  ·  %d %b", &at);
    nx_fmt_min(hm, sizeof hm, nx_minutes(&at), nx_os_settings()->clock24);
    char duration[24], light[32] = "";
    int mins = (int)((shown_ring - now + 59) / 60);
    if (mins >= 1440) snprintf(duration, sizeof duration, "%d d %d h", mins / 1440, mins / 60 % 24);
    else nx_fmt_dur(duration, sizeof duration, mins);
    if (a && a->sunrise_min) {
      time_t dawn = shown_ring - a->sunrise_min * 60;
      if (dawn <= now) strcpy(light, "  ·  Sunrise now");
      else strftime(light, sizeof light, "  ·  Sunrise %H:%M", localtime(&dawn));
    }
    snprintf(detail, sizeof detail, "In %s  ·  %s%s", duration, noctis_sounds[snoozing ? ringing_tone : noctis_tone(shown_slot)], light);
  }
  if (shown_skip) strftime(skip_text, sizeof skip_text, "Undo skip %H:%M", localtime(&shown_skip));
  else if (a && a->days) strcpy(skip_text, "Skip once");
  lv_label_set_text(tonight_day, date);
  lv_label_set_text(tonight_time, hm);
  lv_label_set_text(tonight_detail, detail);
  lv_label_set_text(lv_obj_get_child(skip_btn, 0), skip_text[0] ? skip_text : "Wake-up");
}

static void tonight_alarms(lv_event_t *e) { return_tonight = true; more_alarms(e); }
static void skip_once(lv_event_t *e) {
  time_t now = now_s();
  if (shown_skip) {
    if (shown_skip == noctis_alarm_skipped(now, NULL)) noctis_alarm_undo_skip(now);
  } else if (shown_slot >= 0 && noctis_alarm_at(shown_slot) && noctis_alarm_at(shown_slot)->days) {
    noctis_alarm_skip(now, shown_slot, shown_ring);
  } else { return_tonight = true; more_wake(e); return; }
  mirror_next(now);
  refresh_tonight();
}

static void display_choice(lv_event_t *e) {
  if (e) {
    night_mode = chosen(lv_event_get_target(e), 3);
    hal_settings_save("night_mode", &night_mode, 1);
  }
  static const char *hints[] = {"Sleepy eyes  ·  Tap for time", "Time stays visible at low light", "Tap to see the time  ·  Alarms still work"};
  lv_label_set_text(night_hint, hints[night_mode]);
}

static void good_night(lv_event_t *e) {
  (void)e;
  s_from_more = false;
  mirror_next(now_s());
  nx_os_force("sleep");
  nx_show();
}

static void build_tonight(ui_anim_t anim);
static lv_obj_t *breath_disk, *breath_ring, *breath_text, *breath_left;
static uint32_t breath_start;
static void wind_back(lv_event_t *e) { (void)e; build_tonight(UI_RIGHT); }
static void timer_cleanup(lv_event_t *e) { lv_timer_delete(lv_event_get_user_data(e)); }
static void breath_tick(lv_timer_t *timer) {
  if (lv_screen_active() != lv_timer_get_user_data(timer)) return;
  uint32_t ms = lv_tick_elaps(breath_start);
  if (ms >= 60000) { good_night(NULL); return; }
  int phase = ms % 10000;
  float x = phase < 4000 ? phase / 4000.f : (10000 - phase) / 6000.f;
  x = x * x * (3.f - 2.f * x);
  int size = 94 + (int)(106.f * x);
  lv_obj_set_size(breath_disk, size, size);
  lv_obj_set_pos(breath_disk, 240 - size/2, 205 - size/2);
  lv_color_t colour = nx_mix(lv_color_hex(0x9FB1FF), C_PERI, x);
  lv_obj_set_style_bg_color(breath_disk, colour, 0);
  lv_obj_set_style_border_color(breath_ring, nx_mix(C_NIGHT, colour, .37f), 0);
  const char *cue = phase < 4000 ? "Breathe in" : "Breathe out";
  if (strcmp(cue, lv_label_get_text(breath_text))) lv_label_set_text(breath_text, cue);
  char remaining[44];
  snprintf(remaining, sizeof remaining, "Night mode in %d sec", 60 - (int)(ms / 1000));
  if (strcmp(remaining, lv_label_get_text(breath_left))) lv_label_set_text(breath_left, remaining);
}

static void wind_down(lv_event_t *e) {
  (void)e;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Wind down", wind_back, NULL);
  breath_ring = lv_obj_create(scr); ui_plain(breath_ring);
  lv_obj_set_size(breath_ring, 220, 220);
  lv_obj_set_pos(breath_ring, 130, 95);
  lv_obj_set_style_radius(breath_ring, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_border_width(breath_ring, 2, 0);
  lv_obj_set_style_border_color(breath_ring, C_LINE, 0);
  breath_disk = lv_obj_create(scr); ui_plain(breath_disk);
  lv_obj_set_style_radius(breath_disk, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_size(breath_disk, 94, 94);
  lv_obj_set_pos(breath_disk, 193, 158);
  lv_obj_set_style_bg_color(breath_disk, lv_color_hex(0x9FB1FF), 0);
  lv_obj_set_style_bg_opa(breath_disk, LV_OPA_COVER, 0);
  breath_text = ui_label(scr, f_body, C_TEXT, "Breathe in");
  lv_obj_align(breath_text, LV_ALIGN_TOP_MID, 0, 330);
  breath_left = ui_label(scr, f_small, C_DIM, "Night mode in 60 sec");
  lv_obj_align(breath_left, LV_ALIGN_TOP_MID, 0, 363);
  action(scr, 90, 402, 300, "Dim screen now", good_night, false);
  breath_start = lv_tick_get();
  lv_timer_t *t = lv_timer_create(breath_tick, 40, scr);
  lv_obj_add_event_cb(scr, timer_cleanup, LV_EVENT_DELETE, t);
  ui_load(scr, UI_LEFT);
}

/* NOCTIS merge: bedtime can begin and finish without a phone or network. */
static void toggle_sleep(lv_event_t *e) {
  bool start = !bedside_active();
  if (!bedside_session(start)) {
    lv_label_set_text(night_hint, "Check the clock and try again");
    return;
  }
  if (start) {
    good_night(e);
    nx_os_toast("Tracking sleep", 0);
  } else {
    s_from_more = false;
    nx_os_force("end_night");
    nx_show();
    nx_os_toast("Night ended", 0);
  }
}
static void tonight_deleted(lv_event_t *e) {
  if (tonight_scr == lv_event_get_target(e)) tonight_scr = NULL;
}
static void build_tonight(ui_anim_t anim) {
  lv_obj_t *scr = ui_page();
  tonight_scr = scr;
  lv_obj_add_event_cb(scr, tonight_deleted, LV_EVENT_DELETE, NULL);
  ui_header(scr, "Tonight", options_back, NULL);
  lv_obj_align(ui_icon(scr, &icon_moon, C_PERI), LV_ALIGN_TOP_RIGHT, -36, 27);
  tonight_day = ui_label(scr, f_small, C_PERI, "");
  lv_obj_align(tonight_day, LV_ALIGN_TOP_MID, 0, 78);
  tonight_time = ui_label(scr, f_h1, C_TEXT, "");
  lv_obj_align(tonight_time, LV_ALIGN_TOP_MID, 0, 100);
  tonight_detail = ui_label(scr, f_small, C_DIM, "");
  lv_obj_align(tonight_detail, LV_ALIGN_TOP_MID, 0, 185);
  action(scr, 34, 221, 200, "Alarms", tonight_alarms, false);
  skip_btn = action(scr, 246, 221, 200, "", skip_once, false);
  lv_obj_set_style_text_color(lv_obj_get_child(skip_btn, 0), C_PERI, 0);
  lv_obj_t *m = ui_segmented(scr, display_modes, night_mode, 412);
  lv_obj_set_pos(m, 34, 306);
  lv_obj_add_event_cb(m, display_choice, LV_EVENT_VALUE_CHANGED, NULL);
  night_hint = ui_label(scr, f_small, C_DIM, "");
  lv_obj_align(night_hint, LV_ALIGN_TOP_MID, 0, 368);
  display_choice(NULL);
  if (bedside_active()) lv_label_set_text(night_hint, "Tracking sleep  ·  Sound levels only");
  action(scr, 34, 404, 200, "Wind down", wind_down, false);
  lv_obj_t *sleep_btn = action(scr, 246, 404, 200, bedside_active() ? "End sleep" : "Start sleep", toggle_sleep, true);
  lv_obj_set_style_bg_color(sleep_btn, lv_color_hex(0xFFD2A2), 0);
  refresh_tonight();
  ui_load(scr, anim);
}
static void open_tonight(void) {
  s_from_more = false;
  page_open();
  int v = nx_os_settings()->bright;
  hal_backlight(v < 30 ? v : 30);
  build_tonight(UI_UP);
}


static void ring(void) {
  preview_stop(NULL);
  preview_sunrise = false;
  if (s_alarm_tmr) alarm_sound(false, false);
  demo = s_ring_slot < 0;
  ringing_tone = noctis_tone(s_ring_slot);
  noctis_alarm_rang(s_ring_slot); s_ring_slot = -1;   /* a one-off is done (it stays in the list until it rings) */
  s_onboarding = false; s_from_more = false;           /* an alarm goes before the setup (which starts again next time) */
  nx_os_dawn(0);
  if (lv_screen_active() != s_nx_scr) nx_show();
  char title[48];
  if (demo) snprintf(title, sizeof title, "Preview  ·  %s", noctis_sounds[ringing_tone]);
  else snprintf(title, sizeof title, "%s", s_label[0] ? s_label : "Good morning");
  nx_os_ring(title);
}

#ifdef ESP_PLATFORM
/* NOCTIS merge: hand commands to LVGL promptly without running the alarm engine faster. */
static void phone_commands(lv_timer_t *timer) {
  (void)timer;
  extern bool bedside_pending(void);
  extern void bedside_tick(time_t, bool);
  if (bedside_pending()) bedside_tick(now_s(), lv_screen_active() == s_nx_scr && !s_alarm_tmr);
}
#endif

static void alarm_engine(lv_timer_t *t) {
  (void)t;
  time_t now = now_s();
#ifdef ESP_PLATFORM
  /* NOCTIS merge: serialize remote saves with touch, voice and the alarm engine. */
  extern void bedside_tick(time_t, bool);
  bedside_tick(now, lv_screen_active() == s_nx_scr && !s_alarm_tmr);
#endif
  if (auto_clock && now >= 1735689600) {
    if (auto_clock == lv_screen_active()) { noctis_go_home(); nx_os_force("clock"); }
    auto_clock = NULL;
  }
  static time_t last_minute;
  if (tonight_scr && lv_screen_active() == tonight_scr && last_minute != now / 60) {
    last_minute = now / 60;
    refresh_tonight();
  }
  static int tidy; if (++tidy >= 60) { tidy = 0; noctis_alarm_tidy(now); }   /* once a minute */
  int secs = 0, slot = noctis_alarm_poll(now, &secs);
  /* The platform owns snooze in every screen, including Settings where NX is
     paused. A separately scheduled alarm due now takes priority. */
  if ((slot < 0 || secs > 0) && nx_os_snooze_due()) {
    preview_stop(NULL);
    preview_sunrise = false;
    if (s_alarm_tmr) alarm_sound(false, false);
    demo = false;
    s_onboarding = false; s_from_more = false;
    if (lv_screen_active() != s_nx_scr) nx_show();
    nx_os_ring(s_label);
    mirror_next(now);
    return;
  }
  if (slot >= 0) {
    preview_sunrise = false;
    const noctis_alarm_t *a = noctis_alarm_at(slot);
    if (!secs) {
      s_ring_slot = slot;
      snprintf(s_label, sizeof s_label, "%s", a->label);
      ring();
    } else nx_os_dawn(1.f - secs / (60.f * a->sunrise_min));
  } else if (preview_sunrise) {
    uint32_t elapsed = lv_tick_elaps(demo_start);
    if (elapsed >= 20000) ring();
    else nx_os_dawn(elapsed / 20000.f);
  } else nx_os_dawn(0);
  mirror_next(now);
}

/* first start: after NOCTIS's welcome ("Let's begin") the setup pages; at the end NOCTIS says "All set" */
static void hello_done(void) { page_open(); noctis_onboarding_begin(); }
void noctis_onboarding_finished(void) {
  s_onboarding = false; s_from_more = false;
  nx_show();
  struct tm now; hal_get_time(&now);
  if (now.tm_year < 125) { nx_os_force("idle"); page_open(); show_set_time(NULL); }
  else nx_os_hello_bye();
}

/* the sizes the voice screen and the welcome draw at: TinyTTF renders a glyph the first time it's drawn, which made
 * the first conversation stutter. Render them ahead, a few milliseconds at a time. */
static void warm_voice_fonts(lv_timer_t *t) {
  static const struct { int w, px; } F[] = {{NX_W_SEMIBOLD, 26}, {NX_W_SEMIBOLD, 23}, {NX_W_SEMIBOLD, 20}, {NX_W_SEMIBOLD, 18},
                                            {NX_W_MEDIUM, 19}, {NX_W_MEDIUM, 17}, {NX_W_MEDIUM, 15}, {NX_W_SEMIBOLD, 34}, {NX_W_REGULAR, 20}};
  static const char *CH = " !',-.0123456789:?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
  static unsigned f, c;
  uint32_t t0 = lv_tick_get();
  if (!strcmp(nx_os_mode_name(), "boot")) return;
  while (lv_tick_elaps(t0) < 5) {
    if (f >= sizeof F / sizeof F[0]) { lv_timer_delete(t); return; }
    if (!CH[c]) { f++; c = 0; continue; }
    lv_font_glyph_dsc_t g;
    const lv_font_t *font = nx_font(F[f].w, F[f].px);
    if (lv_font_get_glyph_dsc(font, &g, (uint32_t)CH[c], 0)) { lv_font_get_glyph_bitmap(&g, NULL); lv_font_glyph_release_draw_data(&g); }
    c++;
  }
}

/* ---------------------------------------------------------------- noctis.h */
static bool boot_complete(void) {
  if (s_onboarding) { nx_os_hello(); return true; }
  struct tm t; hal_get_time(&t);
  if (t.tm_year >= 125) return false;
  nx_os_force("idle");
  page_open(); show_set_time(NULL);
  return true;
}

void noctis_start(void) {
  nx_settings s;
  if (!hal_settings_load("wake_v1", &wake, sizeof wake) || wake.sound >= NOCTIS_TONE_COUNT || wake.rise >= 3 || wake.snooze >= 3)
    wake = (wake_options){0, 1, 1, 0};
  if (!hal_settings_load("wake_level", &alarm_level, 1) || alarm_level < 60 || alarm_level > 100)
    alarm_level = 0;  /* preserve the previous behaviour until Wake-up is saved */
  if (!hal_settings_load("night_mode", &night_mode, 1) || night_mode > 2) night_mode = 0;
  bool existing = hal_settings_load("nxcfg", &s, sizeof s);
  if (!existing) nx_settings_defaults(&s);
  setenv("TZ", "UTC0", 1); tzset();   /* the firmware keeps local time as its system time (that's how the server sends it) */
  ui_fonts_init();
  s_chat = lv_malloc_zeroed(CHAT_MAX + 1); s_chat_last = lv_malloc_zeroed(CHAT_MAX + 1);
  if (s_chat_last) { hal_settings_load("chat", s_chat_last, CHAT_MAX + 1); s_chat_last[CHAT_MAX] = 0; }   /* the last conversation survives a restart */
  nx_hal h = {.epoch_ms = epoch_ms, .backlight = backlight, .alarm_sound = alarm_sound, .voice_listen = voice_listen,
              .voice_cancel = voice_cancel, .settings_save = save, .wifi_scan = wifi_scan, .wifi_connect = wifi_connect,
              .wifi_closed = wifi_closed, .sheet_slide = nx_display_sheet, .page_slide = nx_display_page,
              .open_tonight = open_tonight, .night_display = night_display,
              .night_start = night_start, .room_summary = bedside_room_summary, .night_end = night_end, .previewing = is_demo, .next_status = next_status, .boot_complete = boot_complete, .snooze_minutes = snooze_minutes, .external_alarms = true, .alarm_label = alarm_label, .open_alarms = open_alarms,
              .alarm_switch = alarm_switch, .open_more = open_more, .wake_min = wake_min,
              .volume_get = hal_volume_get, .volume_set = volume_set, .brief_hint = noctis_feeds_kick,
              .hello_done = hello_done};
  nx_os_init(&s, &h, NULL);
  s_nx_scr = lv_screen_active();
  ui_keep_scr = s_nx_scr;             /* pages load over it; it is never deleted */
  conn_tick(NULL); lv_timer_create(conn_tick, 2000, NULL);
  mirror_next(now_s());
  lv_timer_create(alarm_engine, 1000, NULL);
#ifdef ESP_PLATFORM
  lv_timer_create(phone_commands, 50, NULL);
#endif
  lv_timer_create(warm_voice_fonts, 40, NULL);
  /* The first NX prototypes predate the setup flag. Keep their clock-first boot. */
  uint8_t legacy[8];
  s_onboarding = !existing && !hal_settings_load("alarm", legacy, sizeof legacy) && noctis_onboarding_needed();
}

void noctis_go_home(void) {
  s_onboarding = false; s_from_more = false;
  nx_show();
  nx_os_force("idle");
}
void noctis_go_menu(void) {
  if (return_tonight) { return_tonight = false; build_tonight(UI_RIGHT); }
  else if (s_from_more && device_menu) device_page(UI_RIGHT);
  else if (s_from_more) more_page(UI_RIGHT);
  else { mirror_next(now_s()); nx_show(); }
}
void noctis_view_other(void) { page_open(); s_sticky = true; }   /* a page the assistant opened (a QR code) */
void noctis_wake_demo(void) {   /* 20 s of sunrise, then the alarm */
  if (lv_screen_active() != s_nx_scr) nx_show();
  nx_os_force("sleep");
  /* Do not let a preview reset the current snooze or replace its sound. */
  if (nx_os_snooze_time()) { nx_os_toast("Finish snoozing before previewing", 0); return; }
  s_label[0] = 0; s_ring_slot = -1; preview_sunrise = true; demo_start = lv_tick_get();
}

void noctis_ai_state(noctis_ai_t st) {
  if (st != NOCTIS_AI_IDLE && !s_chat_live && s_chat) { s_chat_live = true; s_chat[0] = 0; }
  if (st == NOCTIS_AI_IDLE && s_chat_live) {   /* a conversation ended: keep it for the next one */
    s_chat_live = false;
    if (s_chat && s_chat[0]) { memcpy(s_chat_last, s_chat, CHAT_MAX + 1); s_chat_end = time(NULL); hal_settings_save("chat", s_chat_last, CHAT_MAX + 1); }
    noctis_feeds_kick();   /* the assistant may have changed the calendar */
  }
  s_ai = st;
  /* someone started talking while a settings page is up: back to the face (not over a QR code or the setup) */
  if (st == NOCTIS_AI_LISTENING && lv_screen_active() != s_nx_scr && !s_onboarding && !s_sticky) noctis_go_home();
  nx_os_ai_state((nx_ai_state)st);   /* same order: idle, connecting, listening, speaking */
}
/* The server sends the tools the assistant uses as reply text ("% self.noctis.get_preferences ..."): show what
 * NOCTIS is doing instead. NULL: an ordinary line. */
static const char *tool_line(const char *text) {
  static const struct { const char *tool, *say; } T[] = {
    {"self.noctis.get_preferences", "Getting ready..."},     {"self.noctis.set_personality", "Changing how I talk..."},
    {"noctis.apply_voice", "Changing my voice..."},           {"self.noctis.voice_applied", "Changing my voice..."},
    {"calendar.list_events", "Looking at your calendar..."}, {"calendar.create_event", "Adding it to your calendar..."},
    {"calendar.move_event", "Moving it in your calendar..."}, {"calendar.delete_event", "Removing it from your calendar..."},
    {"calendar.update_event", "Changing it in your calendar..."}, {"calendar.disconnect", "Disconnecting your calendar..."},
    {"calendar.connect", "Getting a calendar link..."},       {"self.screen.show_qr", "Showing a QR code..."},
    {"self.alarm.list", "Checking your alarms..."},           {"self.alarm.add", "Setting your alarm..."},
    {"self.alarm.remove", "Removing the alarm..."},           {"self.alarm.switch", "Changing the alarm..."},
    {"self.audio_speaker.set_volume", "Changing the volume..."}, {"self.screen.set_brightness", "Changing the brightness..."},
    {"self.get_device_status", "Checking myself..."},         {"self.system.reconfigure_wifi", "Opening Wi-Fi setup..."},
    {"self.reboot", "Restarting..."},                         {"self.upgrade_firmware", "Updating..."},
    {"self.get_system_info", "Checking myself..."},
  };
  if (!text) return NULL;
  for (size_t i = 0; i < sizeof T / sizeof T[0]; i++) if (strstr(text, T[i].tool)) return T[i].say;
  const char *p = text; while (*p == ' ') p++;
  if (*p == '%') return "Working on it...";                  /* another tool (weather, music, search) */
  return NULL;
}

void noctis_ai_text(const char *role, const char *text) {
  const char *tl = tool_line(text);
  if (tl) { nx_os_ai_text("assistant", tl); return; }   /* not kept in the conversation memory either */
  /* Xiaozhi couldn't join Wi-Fi and opened its setup hotspot: pick a network right here instead */
  bool note = role && strcmp(role, "user") && strcmp(role, "assistant");
  if (note && (!strcmp(nx_os_mode_name(), "boot") || !strcmp(role, "note") ||
               (text && !strcmp(text, "NOCTIS is getting ready.")))) return;
  if (note && (s_onboarding || lv_screen_active() != s_nx_scr)) return;   /* the setup's own Wi-Fi page is up */
  if (note && !strcmp(nx_os_mode_name(), "wifi")) return;   /* picker open: Xiaozhi's setup prompts are about what it's doing */
  if (note && text && (strstr(text, "192.168.4.1") || strstr(text, "otspot"))) {
    /* Wi-Fi is opt-in. */
    return;
  }
  if (role && !strcmp(role, "user")) chat_add("User", text);
  else if (role && !strcmp(role, "assistant")) chat_add("NOCTIS", text);
  nx_os_ai_text(role, text);
}
void noctis_ai_emotion(const char *emotion) { (void)emotion; }
void noctis_noise(void) { if (lv_screen_active() == s_nx_scr && s_ai == NOCTIS_AI_IDLE && !s_onboarding) nx_os_noise(); }

/* screenshots (simulator) and the board's dev console */
void noctis_debug_show(int shot, bool anim) {
  ui_no_anim = !anim;
  if (lv_screen_active() != s_nx_scr && shot != SHOT_ALARM) nx_show();
  switch (shot) {
  case SHOT_FACE: nx_os_force("idle"); break;
  case SHOT_CLOCK: nx_os_force("clock"); break;
  case SHOT_MENU: nx_os_force("controls"); break;
  case SHOT_ALARM: open_alarms(); break;
  case SHOT_SUNRISE: nx_os_force("sleep"); nx_os_dawn(.6f); break;
  case SHOT_RING: s_label[0] = 0; s_ring_slot = -1; ring(); break;
  case SHOT_MORNING: nx_os_force("brief"); break;
  case SHOT_TIME: open_more(); break;
  case SHOT_AI_LISTEN: nx_os_force("idle"); nx_os_ai_state(NX_AI_LISTENING); nx_os_ai_text("user", "What time is my alarm tomorrow?"); break;
  case SHOT_AI_SPEAK: nx_os_force("idle"); nx_os_ai_state(NX_AI_SPEAKING); nx_os_ai_text("assistant", "Seven o'clock, with ten minutes of sunrise before it. Sleep well."); break;
  default: break;
  }
  ui_no_anim = false;
}
