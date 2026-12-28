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
static bool s_from_more, s_onboarding, s_sticky;
static bool s_test;                    /* the hardware check is on screen */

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
static uint8_t alarm_level, level_draft, night_mode, s_quiet_mode;
static int night_display(void) { return night_mode; }
static bool night_red_get(void) { return night_mode == 3; }
static void night_red_set(bool on) {
  uint8_t next = on ? 3 : (night_mode == 3 ? 1 : night_mode);
  if (next != night_mode) {
    night_mode = next;
    hal_settings_save("night_mode", &night_mode, 1);
  }
}
static bool quiet_get(void) { return s_quiet_mode != 0; }
static void quiet_set(bool on) { s_quiet_mode = on ? 1 : 0; hal_settings_save("quiet_mode", &s_quiet_mode, 1); }
static void more_page(ui_anim_t anim);
static void page_open(void);
static const char *display_modes[] = {"Eyes", "Dim clock", "Dark", "Red dim", ""};
static time_t now_s(void);
static void mirror_next(time_t now);
/* NOCTIS merge: never reorder persisted sound IDs. */
const char *const noctis_sounds[NOCTIS_TONE_COUNT] = {
  "Chimes", "Birds", "Rain", "Waves", "First Light", "Porcelain Waltz",
  "East Window", "Orbit", "Daybreak Run", "Terracotta", "Open Road",
  "River Lanterns", "Amber Courtyard"
};
static unsigned phrase_index;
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
  if (!demo && wake.buzz && el > 10000 && (el / 4000) % 2 == 0) hal_vibrate(700);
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
/* Kept in memory only. Writing its 1.4 KB to flash after every conversation filled the settings storage (alarms live
 * there too) and each clean-up made the picture jump: a flash erase holds off the screen refill for over 20 ms. */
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
      && lv_display_get_inactive_time(NULL) > (s_sticky ? 600000u : 120000u)) noctis_go_home();
}

/* ---------------------------------------------------------------- SleepOS pages over nx_os */
static void page_open(void) { nx_os_pause(true); }

/* back to nx_os: the page drops away and nx_os's screen is revealed */
static void nx_show(void) {
  s_sticky = s_test = false;
  if (lv_screen_active() == s_nx_scr) { nx_os_pause(false); return; }
  ui_load_flush();
  lv_screen_load_anim(s_nx_scr, LV_SCR_LOAD_ANIM_NONE, 0, 0, true);   /* deletes the page */
  nx_os_pause(false);
  nx_os_tick_now();
  lv_obj_update_layout(s_nx_scr);
  if (!ui_no_anim) nx_display_sheet(NULL, false);
}

static void more_back(lv_event_t *e) { (void)e; s_from_more = false; mirror_next(now_s()); nx_show(); }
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
    time_hint = ui_label(scr, f_small, C_PERI, "Set by itself when online");
    lv_obj_align(time_hint, LV_ALIGN_TOP_MID, 0, 76);
    initial_clock = now;
    ui_header(scr, "Time and date", time_back, NULL);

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

static lv_obj_t *tone_choice, *snooze_choice, *motor_choice;
static uint8_t chosen(lv_obj_t *m, int n) {
  for (int i = 0; i < n; i++)
    if (lv_buttonmatrix_has_button_ctrl(m, i, LV_BUTTONMATRIX_CTRL_CHECKED)) return i;
  return 0;
}
static lv_obj_t *level_title, *level_buttons[2];
static lv_timer_t *sample_timer;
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

/* NOCTIS merge: simple preferences apply on release. Changing the sound never
 * starts playback. Alarm time and wall-clock edits keep an explicit commit. */
static void wake_change(lv_event_t *e) {
  (void)e;
  wake_options draft = {wake.sound, wake.rise, chosen(snooze_choice, 3),
                        lv_obj_has_state(motor_choice, LV_STATE_CHECKED)};
  if (memcmp(&draft, &wake, sizeof wake)) {
    wake = draft;
    hal_settings_save("wake_v1", &wake, sizeof wake);
  }
}
static void default_pick(int id) {
  wake.sound = id;
  hal_settings_save("wake_v1", &wake, sizeof wake);
  lv_label_set_text_fmt(lv_obj_get_child(tone_choice, 0), "%s", noctis_sounds[id]);
}
static void default_gallery(lv_event_t *e) {
  (void)e;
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
}
static lv_obj_t *wake_row(lv_obj_t *scr, int y, const char *name, const char **labels, int index) {
  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, name), 34, y+15);
  lv_obj_t *m = ui_segmented(scr, labels, index, 306);
  lv_obj_set_pos(m, 140, y);
  lv_obj_add_event_cb(m, wake_change, LV_EVENT_VALUE_CHANGED, NULL);
  return m;
}
static void more_wake(lv_event_t *e) {
  (void)e;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Alarm sound", options_back, NULL);
  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, "Sound"), 34, 119);
  tone_choice = ui_button(scr, "", default_gallery, NULL);
  lv_obj_set_size(tone_choice, 234, 56);
  lv_label_set_text(lv_obj_get_child(tone_choice, 0), noctis_sounds[wake.sound]);
  lv_obj_set_pos(tone_choice, 212, 102);

  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, "Volume"), 34, 205);
  level_draft = alarm_level ? alarm_level : hal_volume_get();
  if (level_draft < 60) level_draft = 60;
  level_title = ui_label(scr, f_body, C_TEXT, "");
  lv_obj_align(level_title, LV_ALIGN_TOP_MID, 89, 201);
  for (int i=0; i<2; ++i) {
    lv_obj_t *step = level_buttons[i] = ui_button(scr, i ? "+" : "-", level_step, (void *)(intptr_t)(i ? 10 : -10));
    lv_obj_set_size(step, 56, 52);
    lv_obj_set_pos(step, 212 + i*178, 190);
  }
  refresh_level();
  snooze_choice = wake_row(scr, 276, "Snooze", snooze, wake.snooze);
  lv_obj_set_pos(ui_label(scr, f_small, C_TEXT, "Vibrate after 10 seconds"), 34, 373);
  motor_choice = ui_switch(scr, wake.buzz);
  lv_obj_add_event_cb(motor_choice, wake_change, LV_EVENT_VALUE_CHANGED, NULL);
  lv_obj_set_pos(motor_choice, 375, 366);
  ui_load(scr, UI_LEFT);
}

/* One card with everything the clock needs by itself. The rest (voice, personality, calendar, sleep, updates) is in the
 * app or a question to NOCTIS. */
#define SET_ROWS 4
#define SET_ROW_H 78
static void settings_row(lv_obj_t *scr, int i, const lv_image_dsc_t *icon, const char *name,
                         const char *value, lv_event_cb_t cb) {
  if (!i) {
    lv_obj_t *group = lv_obj_create(scr); ui_plain(group);
    lv_obj_set_pos(group, 22, 96);
    lv_obj_set_size(group, 436, SET_ROWS * SET_ROW_H);
    lv_obj_set_style_radius(group, 24, 0);
    lv_obj_set_style_bg_color(group, C_TILE, 0);
    lv_obj_set_style_bg_opa(group, LV_OPA_COVER, 0);
  }
  lv_obj_t *row = lv_button_create(scr);
  ui_plain(row);
  lv_obj_add_flag(row, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_size(row, 436, SET_ROW_H);
  lv_obj_set_pos(row, 22, 96 + SET_ROW_H * i);
  lv_obj_set_style_bg_color(row, C_PRESS, LV_STATE_PRESSED);
  lv_obj_set_style_bg_opa(row, LV_OPA_COVER, LV_STATE_PRESSED);
  lv_obj_set_style_radius(row, 24, 0);
  lv_obj_add_event_cb(row, cb, LV_EVENT_CLICKED, NULL);
  lv_obj_align(ui_icon(row, icon, C_TEXT), LV_ALIGN_LEFT_MID, 14, 0);
  lv_obj_align(ui_label(row, f_body, C_TEXT, name), LV_ALIGN_LEFT_MID, 62, -1);
  if (value) lv_obj_align(ui_label(row, f_small, C_DIM, value), LV_ALIGN_RIGHT_MID, -39, 0);
  lv_obj_t *arrow = ui_icon(row, &icon_back, C_DIM);
  lv_image_set_rotation(arrow, 1800);
  lv_obj_align(arrow, LV_ALIGN_RIGHT_MID, -4, 0);
  if (i < SET_ROWS - 1) {
    lv_obj_t *line = lv_obj_create(row); ui_plain(line);
    lv_obj_set_size(line, 362, 1);
    lv_obj_align(line, LV_ALIGN_BOTTOM_RIGHT, -12, 0);
    lv_obj_set_style_bg_color(line, C_LINE, 0);
    lv_obj_set_style_bg_opa(line, LV_OPA_COVER, 0);
  }
}
static void confirm_setup(lv_event_t *e) {
  (void)e;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Set up again", options_back, NULL);
  lv_obj_t *info = ui_label(scr, f_body, C_TEXT, "Go through the welcome, Wi-Fi and first alarm again. Your other alarms stay.");
  lv_obj_set_width(info, 412);
  lv_label_set_long_mode(info, LV_LABEL_LONG_WRAP);
  lv_obj_set_pos(info, 34, 112);
  lv_obj_t *test = ui_button(scr, "Check the hardware", more_test, NULL);
  lv_obj_set_size(test, 412, 60); lv_obj_set_pos(test, 34, 320);
  lv_obj_t *yes = ui_button_main(scr, "Start setup", more_setup, NULL);
  lv_obj_set_size(yes, 412, 64); lv_obj_set_pos(yes, 34, 394);
  ui_load(scr, UI_LEFT);
}
static lv_obj_t *night_rows[4], *night_marks[4];
static void night_select(lv_event_t *e) {
  if (e) {
    night_mode = (uint8_t)(intptr_t)lv_event_get_user_data(e);
    hal_settings_save("night_mode", &night_mode, 1);
    nx_os_settings_changed(false);
  }
  for (int i=0; i<4; ++i) {
    bool active = i == night_mode;
    lv_obj_set_style_bg_color(night_rows[i], active ? C_PRESS : C_TILE, 0);
    lv_obj_set_style_border_width(night_rows[i], active ? 2 : 0, 0);
    lv_obj_set_style_bg_opa(night_marks[i], active ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_color(night_marks[i], active ? C_PERI : C_FAINT, 0);
  }
}
static void night_page(lv_event_t *e) {
  (void)e;
  static const char *desc[] = {"Tap the sleepy eyes for the time", "Keep the time softly lit", "Screen off until a tap or alarm", "Soft red clock for dark rooms"};
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Night display", options_back, NULL);
  for (int i=0; i<4; ++i) {
    lv_obj_t *b = night_rows[i] = lv_button_create(scr);
    ui_plain(b); lv_obj_add_flag(b, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_size(b, 412, 84); lv_obj_set_pos(b, 34, 92+i*92);
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0); lv_obj_set_style_radius(b, 22, 0);
    lv_obj_set_style_border_color(b, C_PERI, 0);
    lv_obj_set_style_bg_color(b, C_PRESS, LV_STATE_PRESSED);
    lv_obj_set_pos(ui_label(b, f_body, C_TEXT, display_modes[i]), 20, 14);
    lv_obj_set_pos(ui_label(b, f_small, C_DIM, desc[i]), 20, 48);
    lv_obj_t *dot = night_marks[i] = lv_obj_create(b); ui_plain(dot);
    lv_obj_set_size(dot, 20, 20); lv_obj_align(dot, LV_ALIGN_RIGHT_MID, -20, 0);
    lv_obj_set_style_radius(dot, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(dot, 2, 0); lv_obj_set_style_bg_color(dot, C_PERI, 0);
    lv_obj_add_event_cb(b, night_select, LV_EVENT_CLICKED, (void *)(intptr_t)i);
  }
  night_select(NULL);
  ui_load(scr, UI_LEFT);
}
static void more_page(ui_anim_t anim) {
  s_from_more = true; s_test = false;
  lv_obj_t *scr = ui_page();
  ui_header(scr, "Settings", more_back, NULL);
  struct tm t; hal_get_time(&t);
  char date[32] = "Set time";
  if (t.tm_year >= 125) strftime(date, sizeof date, "%d %b", &t);
  settings_row(scr, 0, &icon_bell, "Alarm sound", noctis_sounds[wake.sound], more_wake);
  settings_row(scr, 1, &icon_moon, "Night display", display_modes[night_mode], night_page);
  settings_row(scr, 2, &icon_clock, "Time and date", date, show_set_time);
  settings_row(scr, 3, &icon_restart, "Set up again", NULL, confirm_setup);
  ui_load(scr, anim);
}
static void open_more(void) { page_open(); more_page(UI_LEFT); }
void noctis_alarms_page(void) { s_from_more = false; nx_show(); nx_os_force("alarms"); }
static void open_alarms(void) { noctis_alarms_page(); }

/* ---------------------------------------------------------------- alarms (alarms.c) through nx_os */
static uint32_t demo_start;
static bool preview_sunrise;
static char s_label[24];
static int s_ring_slot = -1;
static int s_switched = -1;   /* the alarm the Controls switch last turned off */

static time_t now_s(void) { struct tm t; hal_get_time(&t); return mktime(&t); }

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

static bool alarm_toggle_slot(int slot, bool on) {
  const noctis_alarm_t *cur = noctis_alarm_at(slot);
  if (!cur) return false;
  noctis_alarm_t a = *cur;
  a.enabled = on ? 1 : 0;
  bool ok = noctis_alarm_save(slot, &a) >= 0;
  if (ok && !on) s_switched = slot;
  mirror_next(now_s());
  return ok;
}

static time_t alarm_next_occurrence(const noctis_alarm_t *a, int slot, time_t now, int skipped_slot, time_t skipped_at) {
  if (!a || !a->used || !a->enabled || now < 1735689600) return 0;
  if (!a->days) {
    struct tm d = {0};
    d.tm_year = a->year - 1900; d.tm_mon = a->month - 1; d.tm_mday = a->mday;
    d.tm_hour = a->hour; d.tm_min = a->minute; d.tm_isdst = -1;
    time_t t = mktime(&d);
    return t > now ? t : 0;
  }
  const alarm_book_t *bk = alarm_book();
  for (int k = 0; k <= 14; k++) {
    struct tm d = *localtime(&now);
    d.tm_mday += k; d.tm_hour = 12; d.tm_min = d.tm_sec = 0; d.tm_isdst = -1;
    mktime(&d);
    if (!((a->days >> d.tm_wday) & 1)) continue;
    d.tm_hour = a->hour; d.tm_min = a->minute; d.tm_isdst = -1;
    time_t t = mktime(&d);
    if (t <= now) continue;
    if (skipped_slot == slot && skipped_at == t) continue;
    if (bk->rang[slot] == t) continue;
    return t;
  }
  return 0;
}

static int alarm_list(nx_alarm_item *out, int max_n) {
  if (!out || max_n <= 0) return 0;
  time_t now = now_s();
  bool has_time = now >= 1735689600;
  int next_slot = -1, skipped_slot = -1;
  time_t next_at = 0, skipped_at = 0;
  if (has_time) {
    noctis_alarm_next(now, &next_at, &next_slot);
    skipped_at = noctis_alarm_skipped(now, &skipped_slot);
  }
  /* NOCTIS merge: fill the caller's array directly. Sorting twice used
   * another kilobyte on the LVGL stack and shuffled equal-time rows. */
  int n = 0;
  for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
    const noctis_alarm_t *a = noctis_alarm_at(i);
    if (!a) continue;
    if (n == max_n) break;
    nx_alarm_item *it = &out[n];
    memset(it, 0, sizeof *it);
    it->slot = i;
    it->hour = a->hour;
    it->minute = a->minute;
    it->enabled = a->enabled != 0;
    it->is_next = (has_time && i == next_slot);
    snprintf(it->label, sizeof it->label, "%s", a->label);
    char desc[32];
    if (a->enabled) {
      noctis_alarm_describe(a, desc, sizeof desc);
      if (skipped_at && skipped_slot == i) snprintf(desc, sizeof desc, "Next skipped");
    } else {
      strcpy(desc, "Off");
    }
    snprintf(it->meta, sizeof it->meta, "%s · %s", desc, noctis_sounds[noctis_tone(i)]);
    time_t when = alarm_next_occurrence(a, i, now, skipped_slot, skipped_at);
    if (when > now) {
      int mins = (int)((when - now + 59) / 60);
      if (mins < 1440) {
        char dur[24]; nx_fmt_dur(dur, sizeof dur, mins);
        snprintf(it->eta, sizeof it->eta, "in %s", dur);
      } else {
        struct tm at = *localtime(&when);
        strftime(it->eta, sizeof it->eta, "%a %d %b", &at);
      }
    } else if (a->enabled && !has_time) {
      strcpy(it->eta, "Set time");
    } else {
      it->eta[0] = 0;
    }
    n++;
  }
  return n;
}

static void alarm_edit_slot(int slot) {
  s_from_more = false;
  page_open();
  noctis_alarm_edit_page(slot);
}
static void open_nap_hub(void) {
  s_from_more = false;
  page_open();
  noctis_nap_page();
}
/* nx_os shows the next alarm from its settings: keep them in step with the alarm list */
static time_t next_ring;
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

/* NOCTIS merge: keep night display independent of the alarm picker. */
void noctis_set_night_mode(int mode, bool sleep_now) {
  if (mode >= 0 && mode <= 3) {
    night_mode = (uint8_t)mode;
    hal_settings_save("night_mode", &night_mode, 1);
    nx_os_settings_changed(false);
  }
  if (sleep_now) { nx_show(); nx_os_force("sleep"); }
}
int noctis_get_night_mode(void) { return night_mode; }
void noctis_set_theme(int warm) {
  nx_settings *st = nx_os_settings();
  st->theme = warm ? NX_THEME_WARM : NX_THEME_WHITE;
  nx_os_settings_changed(false);
  save(st);
}
void noctis_remote_sleep(bool on) {
  if (s_onboarding || s_test) return;
  if (on) {
    s_from_more = false;
    mirror_next(now_s());
    nx_show();
    nx_os_force("sleep");
    nx_os_toast("Tracking sleep", 0);
  } else {
    s_from_more = false;
    nx_show();
    nx_os_force("end_night");
    nx_os_toast("Good morning", 0);
  }
}

/* An alarm counts as done only when it is stopped, not when it starts ringing or is snoozed: if the power goes in
 * between, it rings again after the restart (alarms.c rings one missed by up to 30 minutes). */
static int open_slot = -1;
static char open_id[33];
/* NOCTIS merge: a failed save must not be reported as a successful dismissal.
 * Retry on a timer, never in a loop on the touch or audio path. */
static uint32_t retry_at;
static int attempts;
static void ring_settled(void) {
  if (open_slot >= 0 && !strcmp(alarm_book()->links[open_slot].id, open_id) &&
      !noctis_alarm_rang(open_slot)) {
    if (!attempts) nx_os_toast("Stop not saved. Retrying", 0);
    retry_at = lv_tick_get() + 5000;
    if (++attempts < 3) return;
    nx_os_toast("Check alarm after restart", 0);
  }
  attempts = 0;
  open_slot = -1;
}

static void ring(void) {
  noctis_preview_stop();
  preview_sunrise = false;
  if (s_alarm_tmr) alarm_sound(false, false);
  demo = s_ring_slot < 0;
  ringing_tone = noctis_tone(s_ring_slot);
  if (!demo) {
    ring_settled();                                    /* an earlier one still snoozed: this one takes over */
    attempts = 0;
    open_slot = s_ring_slot;
    snprintf(open_id, sizeof open_id, "%s", alarm_book()->links[open_slot].id);
  }
  s_ring_slot = -1;
  s_onboarding = false; s_from_more = false;           /* an alarm goes before the setup (which starts again next time) */
  if (lv_screen_active() != s_nx_scr) nx_show();
  char title[48];
  if (demo) snprintf(title, sizeof title, "Preview  ·  %s", noctis_sounds[ringing_tone]);
  else snprintf(title, sizeof title, "%s", s_label);   /* no name: nx_os greets by the hour */
  nx_os_ring(title);
}

#ifdef ESP_PLATFORM
/* NOCTIS merge: hand commands to LVGL promptly; allow phone alarm saves whenever not actively ringing or editing an alarm. */
static void phone_commands(lv_timer_t *timer) {
  (void)timer;
  extern bool bedside_pending(void);
  extern void bedside_tick(time_t, bool);
  if (bedside_pending()) bedside_tick(now_s(), !s_alarm_tmr && !noctis_alarm_editing());
}
#endif

static void alarm_engine(lv_timer_t *t) {
  (void)t;
  time_t now = now_s();
#ifdef ESP_PLATFORM
  /* NOCTIS merge: serialize remote saves with touch, voice and the alarm engine. */
  extern void bedside_tick(time_t, bool);
  bedside_tick(now, !s_alarm_tmr && !noctis_alarm_editing());
#endif
  if (auto_clock && now >= 1735689600) {
    if (auto_clock == lv_screen_active()) { noctis_go_home(); nx_os_force("clock"); }
    auto_clock = NULL;
  }
  static int tidy; if (++tidy >= 60) { tidy = 0; noctis_alarm_tidy(now); }   /* once a minute */
  /* NOCTIS merge: the UI is ready before this timer starts. A real wake preempts the intro. */
  /* NOCTIS merge: a moved/deleted one-off is no longer the alarm that
   * snoozed. Its old countdown must never ring or delete the replacement. */
  if (open_slot >= 0 && !noctis_alarm_pending(open_slot)) {
    nx_os_cancel_snooze();
    open_slot = -1;
    attempts = 0;
  }
  if (open_slot >= 0 && strcmp(nx_os_mode_name(), "alarm") && !nx_os_snooze_time() &&
      (!attempts || (int32_t)(lv_tick_get() - retry_at) >= 0)) ring_settled();
  int secs = 0, slot = noctis_alarm_poll(now, &secs);
  /* The platform owns snooze in every screen, including Settings where NX is
     paused. A separately scheduled alarm due now takes priority. */
  if ((slot < 0 || secs > 0) && nx_os_snooze_due()) {
    noctis_preview_stop();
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
    if (!a) { mirror_next(now); return; }
    if (!secs) {
      s_ring_slot = slot;
      snprintf(s_label, sizeof s_label, "%s", a->label);
      ring();
    }
  } else if (preview_sunrise) {
    if (lv_tick_elaps(demo_start) >= 500) ring();       /* no sunrise on this product: straight to the alarm */
  }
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
  static const struct { int w, px; bool digits_only; } F[] = {
    {NX_W_SEMIBOLD, 88, true}, {NX_W_SEMIBOLD, 72, true}, {NX_W_SEMIBOLD, 64, true},
    {NX_W_SEMIBOLD, 50, true}, {NX_W_SEMIBOLD, 118, true},
    {NX_W_SEMIBOLD, 26, false}, {NX_W_SEMIBOLD, 24, false}, {NX_W_SEMIBOLD, 22, false},
    {NX_W_SEMIBOLD, 19, false}, {NX_W_SEMIBOLD, 17, false}, {NX_W_SEMIBOLD, 15, false},
    {NX_W_MEDIUM, 19, false}, {NX_W_MEDIUM, 17, false}, {NX_W_MEDIUM, 15, false},
    {NX_W_REGULAR, 17, false}, {NX_W_REGULAR, 16, false}
  };
  static const char *CH_ALL = " !',-.0123456789:?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz°·";
  static const char *CH_DIG = "0123456789:-° ";
  static unsigned f, c;
  uint32_t t0 = lv_tick_get();
  if (!strcmp(nx_os_mode_name(), "boot")) return;
  while (lv_tick_elaps(t0) < 5) {
    if (f >= sizeof F / sizeof F[0]) { lv_timer_delete(t); return; }
    const char *src = F[f].digits_only ? CH_DIG : CH_ALL;
    if (!src[c]) { f++; c = 0; continue; }
    lv_font_glyph_dsc_t g;
    const lv_font_t *font = nx_font(F[f].w, F[f].px);
    if (lv_font_get_glyph_dsc(font, &g, (uint8_t)src[c], 0)) { lv_font_get_glyph_bitmap(&g, NULL); lv_font_glyph_release_draw_data(&g); }
    c++;
  }
}

/* ---------------------------------------------------------------- noctis.h */
static bool boot_complete(void) {
  if (s_onboarding) { nx_os_hello(); return true; }
  struct tm t; hal_get_time(&t);
  if (t.tm_year >= 125) return false;
  nx_os_force("idle");
  /* NOCTIS merge: no valid RTC. The time editor pauses NX and must be
   * visible even if the fallback epoch landed in screen-off hours. */
  hal_backlight(25);
  page_open(); show_set_time(NULL);
  return true;
}

void noctis_start(void) {
  nx_settings s;
  if (!hal_settings_load("wake_v1", &wake, sizeof wake) || wake.sound >= NOCTIS_TONE_COUNT || wake.rise >= 3 || wake.snooze >= 3)
    wake = (wake_options){0, 1, 1, 1};
  if (!hal_settings_load("wake_level", &alarm_level, 1) || alarm_level < 60 || alarm_level > 100)
    alarm_level = 0;  /* preserve the previous behaviour until Wake-up is saved */
  if (!hal_settings_load("night_mode", &night_mode, 1) || night_mode > 3) night_mode = 0;
  if (!hal_settings_load("quiet_mode", &s_quiet_mode, 1) || s_quiet_mode > 1) s_quiet_mode = 0;
  bool existing = hal_settings_load("nxcfg", &s, sizeof s);
  if (!existing) nx_settings_defaults(&s);
  setenv("TZ", "UTC0", 1); tzset();   /* the firmware keeps local time as its system time (that's how the server sends it) */
  ui_fonts_init();
  s_chat = lv_malloc_zeroed(CHAT_MAX + 1); s_chat_last = lv_malloc_zeroed(CHAT_MAX + 1);
  nx_hal h = {.epoch_ms = epoch_ms, .backlight = backlight, .alarm_sound = alarm_sound, .voice_listen = voice_listen,
              .voice_cancel = voice_cancel, .settings_save = save, .wifi_scan = wifi_scan, .wifi_connect = wifi_connect,
              .wifi_closed = wifi_closed, .sheet_slide = nx_display_sheet, .sheet_slide_dir = nx_display_sheet_dir,
              .night_display = night_display,
              .night_start = night_start, .night_active = bedside_active, .room_summary = bedside_room_summary, .night_end = night_end, .previewing = is_demo, .boot_complete = boot_complete, .snooze_minutes = snooze_minutes, .external_alarms = true, .open_alarms = open_alarms,
              .alarm_switch = alarm_switch, .open_more = open_more, .wake_min = wake_min,
              .volume_get = hal_volume_get, .volume_set = volume_set, .brief_hint = noctis_feeds_kick,
              .hello_done = hello_done, .haptic = hal_vibrate,
              .night_red_get = night_red_get, .night_red_set = night_red_set,
              .quiet_get = quiet_get, .quiet_set = quiet_set,
              .alarm_list = alarm_list, .alarm_toggle_slot = alarm_toggle_slot,
              .alarm_edit_slot = alarm_edit_slot, .open_nap = open_nap_hub};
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
  if (s_from_more) more_page(UI_RIGHT);
  else { mirror_next(now_s()); nx_show(); }
}
void noctis_view_other(void) { page_open(); s_sticky = true; }   /* a page the assistant opened (a QR code) */
void noctis_wake_demo(void) {   /* the alarm screen and sound, once */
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
    if (s_chat && s_chat[0]) { memcpy(s_chat_last, s_chat, CHAT_MAX + 1); s_chat_end = time(NULL); }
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
    {"self.noctis.set_night_mode", "Updating night mode..."},
    {"self.noctis.set_theme", "Switching theme..."},          {"self.noctis.get_environment", "Checking your room..."},
    {"noctis.morning_briefing", "Checking your morning..."},  {"noctis.night_checkin", "Checking tonight..."},
    {"noctis.dismiss_note", "Removing that note..."},         {"noctis.clear_notes", "Clearing your notes..."},
    {"noctis.save_note", "Saving your note..."},              {"noctis.list_notes", "Reading your notes..."},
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
void noctis_ai_emotion(const char *emotion) { nx_os_ai_emotion(emotion); }
void noctis_noise(void) { if (!s_quiet_mode && lv_screen_active() == s_nx_scr && s_ai == NOCTIS_AI_IDLE && !s_onboarding) nx_os_noise(); }

/* screenshots (simulator) and the board's dev console */
void noctis_debug_show(int shot, bool anim) {
  ui_no_anim = !anim;
  if (lv_screen_active() != s_nx_scr && shot != SHOT_ALARM) nx_show();
  switch (shot) {
  case SHOT_FACE: nx_os_force("idle"); break;
  case SHOT_CLOCK: nx_os_force("clock"); break;
  case SHOT_MENU: nx_os_force("controls"); break;
  case SHOT_ALARM: open_alarms(); break;
  case SHOT_SUNRISE: nx_os_force("sleep"); break;
  case SHOT_RING: s_label[0] = 0; s_ring_slot = -1; ring(); break;
  case SHOT_MORNING: nx_os_force("brief"); break;
  case SHOT_TIME: open_more(); break;
  case SHOT_AI_LISTEN: nx_os_force("idle"); nx_os_ai_state(NX_AI_LISTENING); nx_os_ai_text("user", "What time is my alarm tomorrow?"); break;
  case SHOT_AI_SPEAK: nx_os_force("idle"); nx_os_ai_state(NX_AI_SPEAKING); nx_os_ai_text("assistant", "Your alarm is set for seven o'clock. Sleep well."); break;
  default: break;
  }
  ui_no_anim = false;
}
