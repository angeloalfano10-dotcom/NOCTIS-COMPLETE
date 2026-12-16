/* SleepOS v0.2: the face, the clock, the alarm and the wake-up sequence.
 *
 * Home is the face. Tap it to see the time, swipe up (or hold) for the menu.
 * The wake-up runs in two parts: a sunrise (the sky slowly lightens from below, the screen
 * brightens and the eyes open) and then the alarm (a soft chime that gets louder, plus a gentle
 * pulse from the hub's motor). "Snooze" waits 9 minutes, "I'm up" says good morning.
 * Idle at night, the screen dims and the eyes go sleepy. */
#include <stdio.h>
#include <string.h>
#include "noctis.h"
#include "hal.h"
#include "ui.h"

#define SNOOZE_MIN 9
#define DIM_AFTER_MS 20000
#define RING_TIMEOUT_S (10 * 60)
#define DEMO_SUNRISE_S 20

/* ---------------------------------------------------------------- settings */
typedef struct {
    uint8_t hour, minute, enabled, sunrise_min, volume, pad[3];
} alarm_cfg_t;

static alarm_cfg_t cfg = { 7, 0, 1, 10, 70, { 0 } };

static void cfg_load(void)
{
    alarm_cfg_t c;
    if (hal_settings_load("alarm", &c, sizeof c) && c.hour < 24 && c.minute < 60 && c.sunrise_min <= 30 && c.volume <= 100)
        cfg = c;
}

static void cfg_save(void) { hal_settings_save("alarm", &cfg, sizeof cfg); }

/* ---------------------------------------------------------------- time helpers */
static const char *DAYS[] = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
static const char *MONTHS[] = { "January", "February", "March", "April", "May", "June", "July",
                                "August", "September", "October", "November", "December" };

static void fmt_hm(char *buf, size_t n, int h, int m) { snprintf(buf, n, "%02d:%02d", h, m); }

static void fmt_date(char *buf, size_t n, const struct tm *t)
{
    snprintf(buf, n, "%s %d %s", DAYS[t->tm_wday % 7], t->tm_mday, MONTHS[t->tm_mon % 12]);
}

static bool is_night(const struct tm *t) { return t->tm_hour >= 22 || t->tm_hour < 7; }

/* ---------------------------------------------------------------- state */
enum { V_FACE, V_MENU, V_ALARM, V_WAKE, V_MORNING, V_OTHER };
static int view = V_OTHER;
static int backlight_now = -1;

static void backlight(int pct)
{
    if (pct != backlight_now) {
        backlight_now = pct;
        hal_backlight((uint8_t)pct);
    }
}

/* face screen */
static lv_obj_t *face_scr, *clock_box, *lbl_time, *lbl_date, *status_box, *status_icon, *status_lbl;
static lv_obj_t *lbl_sub, *lbl_ai;                 /* assistant subtitle, and what it is doing */
static face_t *cur_face;
static lv_timer_t *clock_hide_timer, *sub_timer;
static bool clock_shown, talk_held;

/* voice assistant */
static noctis_ai_t ai = NOCTIS_AI_IDLE;
static face_mood_t ai_mood = MOOD_NEUTRAL;
static char sub_text[256], sub_role[12];
static void ai_apply(void);

/* alarm engine (the list itself is in alarms.c) */
static char ring_label[24];
static bool snoozing;
static time_t snooze_until;

/* wake screen */
static lv_obj_t *wake_scr, *wake_sky, *wake_time, *wake_hint, *wake_btns;
static face_t *wake_face;
static lv_timer_t *wake_timer;
static uint32_t wake_t0;
static int wake_sunrise_s, wake_sky_p;
static uint32_t last_chime_s, last_vib_s;

static void show_face(ui_anim_t anim);
static void show_menu(ui_anim_t anim);
static void show_set_time(void);
static void show_morning(void);
static void wake_start(int sunrise_s);

/* ---------------------------------------------------------------- face lifetime */
static void face_deleted(lv_event_t *e)
{
    face_t *f = lv_event_get_user_data(e);
    face_delete_timers(f);
    lv_anim_delete(f, NULL);
    if (cur_face == f) cur_face = NULL;
    if (wake_face == f) wake_face = NULL;
    lv_free(f);
}

static face_t *face_on(lv_obj_t *scr)
{
    face_t *f = lv_malloc(sizeof(face_t));
    face_create(f, scr);
    lv_obj_add_event_cb(scr, face_deleted, LV_EVENT_DELETE, f);
    return f;
}

/* ---------------------------------------------------------------- face screen */
/* "07:00" within a day, "Wed 04:30" further away */
static bool next_alarm_text(char *buf, size_t n)
{
    struct tm t;
    hal_get_time(&t);
    time_t now = mktime(&t), when;
    if (!noctis_alarm_next(now, &when, NULL)) return false;
    struct tm a = *localtime(&when);
    static const char *DAY[] = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    if (when - now < 20 * 3600) snprintf(buf, n, "%02d:%02d", a.tm_hour, a.tm_min);
    else snprintf(buf, n, "%s %02d:%02d", DAY[a.tm_wday], a.tm_hour, a.tm_min);
    return true;
}

static void update_face_labels(void)
{
    if (!face_scr) return;
    struct tm t;
    char buf[48];
    hal_get_time(&t);
    fmt_hm(buf, sizeof buf, t.tm_hour, t.tm_min);
    lv_label_set_text(lbl_time, buf);
    fmt_date(buf, sizeof buf, &t);
    lv_label_set_text(lbl_date, buf);

    /* status at the bottom: the next alarm, or the snooze */
    if (snoozing) {
        struct tm s = *localtime(&snooze_until);
        char hm[8];
        fmt_hm(hm, sizeof hm, s.tm_hour, s.tm_min);
        snprintf(buf, sizeof buf, "Snoozing until %s", hm);
        lv_label_set_text(status_lbl, buf);
        lv_obj_set_style_text_color(status_lbl, C_PEACH, 0);
        lv_obj_set_style_image_recolor(status_icon, C_PEACH, 0);
        lv_obj_remove_flag(status_box, LV_OBJ_FLAG_HIDDEN);
    } else if (next_alarm_text(buf, sizeof buf)) {
        lv_label_set_text(status_lbl, buf);
        lv_obj_set_style_text_color(status_lbl, C_DIM, 0);
        lv_obj_set_style_image_recolor(status_icon, C_DIM, 0);
        lv_obj_remove_flag(status_box, LV_OBJ_FLAG_HIDDEN);
    } else {
        lv_obj_add_flag(status_box, LV_OBJ_FLAG_HIDDEN);
    }
    if (ai != NOCTIS_AI_IDLE) lv_obj_add_flag(status_box, LV_OBJ_FLAG_HIDDEN);
}

static void clock_show(bool on)
{
    if (!face_scr || !cur_face) return;
    clock_shown = on;
    if (on) update_face_labels();
    if (ui_no_anim) {
        lv_obj_set_style_opa(clock_box, on ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
        lv_obj_set_style_opa(cur_face->root, on ? LV_OPA_TRANSP : LV_OPA_COVER, 0);
        return;
    }
    if (on) {
        lv_obj_fade_out(cur_face->root, 120, 0);
        lv_obj_fade_in(clock_box, 160, 40);
    } else {
        lv_obj_fade_out(clock_box, 120, 0);
        lv_obj_fade_in(cur_face->root, 160, 40);
    }
}

static void clock_hide_cb(lv_timer_t *t)
{
    (void)t;
    clock_hide_timer = NULL;
    clock_show(false);
}

/* One tap: the clock, at once (or, while talking, stop). A second tap soon after: talk to NOCTIS
 * (the clock the first tap brought up goes away again). Acting on the first tap straight away
 * keeps the face feeling quick; waiting to rule out a double tap felt laggy. */
#define DOUBLE_TAP_MS 380
static uint32_t last_tap;

static void face_clicked(lv_event_t *e)
{
    (void)e;
    uint32_t now = lv_tick_get();
    bool second = last_tap && now - last_tap < DOUBLE_TAP_MS;
    last_tap = second ? 0 : now;
    if (clock_hide_timer) {
        lv_timer_delete(clock_hide_timer);
        clock_hide_timer = NULL;
    }
    if (second) {
        if (clock_shown) clock_show(false);
        hal_ai_toggle();
        return;
    }
    if (ai != NOCTIS_AI_IDLE) {
        hal_ai_toggle();
        return;
    }
    if (clock_shown) {
        clock_show(false);
    } else {
        clock_show(true);
        clock_hide_timer = lv_timer_create(clock_hide_cb, 6000, NULL);
        lv_timer_set_repeat_count(clock_hide_timer, 1);
    }
}

/* hold to talk, let go to send */
static void face_hold(lv_event_t *e)
{
    (void)e;
    talk_held = true;
    if (clock_shown) clock_show(false);
    hal_ai_talk(true);
}

static void face_released(lv_event_t *e)
{
    (void)e;
    if (!talk_held) return;
    talk_held = false;
    hal_ai_talk(false);
}

static void face_gesture(lv_event_t *e)
{
    (void)e;
    if (lv_indev_get_gesture_dir(lv_indev_active()) == LV_DIR_TOP) show_menu(UI_UP);
}

static void face_scr_deleted(lv_event_t *e)
{
    if ((lv_obj_t *)lv_event_get_target(e) != face_scr) return;
    lv_timer_t **timers[] = { &clock_hide_timer, &sub_timer };
    for (int i = 0; i < 2; i++) {
        if (*timers[i]) lv_timer_delete(*timers[i]);
        *timers[i] = NULL;
    }
    if (talk_held) {
        talk_held = false;
        hal_ai_talk(false);
    }
    face_scr = clock_box = lbl_time = lbl_date = status_box = status_icon = status_lbl = NULL;
    lbl_sub = lbl_ai = NULL;
}

static void show_face(ui_anim_t anim)
{
    lv_obj_t *scr = ui_screen(C_BLACK);
    if (clock_hide_timer) {
        lv_timer_delete(clock_hide_timer);
        clock_hide_timer = NULL;
    }
    face_scr = scr;
    view = V_FACE;
    clock_shown = false;

    cur_face = face_on(scr);
    face_auto_blink(cur_face, true);

    clock_box = lv_obj_create(scr);
    ui_plain(clock_box);
    lv_obj_set_size(clock_box, 480, 480);
    lv_obj_set_style_opa(clock_box, LV_OPA_TRANSP, 0);
    lbl_time = ui_label(clock_box, f_clock, C_TEXT, "00:00");
    lv_obj_align(lbl_time, LV_ALIGN_CENTER, 0, -30);
    lbl_date = ui_label(clock_box, f_body, C_DIM, "");
    lv_obj_align(lbl_date, LV_ALIGN_CENTER, 0, 72);

    status_box = lv_obj_create(scr);
    ui_plain(status_box);
    lv_obj_set_size(status_box, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
    lv_obj_set_flex_flow(status_box, LV_FLEX_FLOW_ROW);
    lv_obj_set_flex_align(status_box, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
    lv_obj_set_style_pad_column(status_box, 2, 0);
    status_icon = ui_icon(status_box, &icon_bell, C_DIM);
    status_lbl = ui_label(status_box, f_small, C_DIM, "");
    lv_obj_align(status_box, LV_ALIGN_BOTTOM_MID, -8, -22);

    /* conversation: what NOCTIS says (or heard) under the face, and a quiet state line */
    lbl_sub = ui_label(scr, f_body, C_TEXT, "");
    lv_obj_set_width(lbl_sub, 412);
    lv_obj_set_style_text_align(lbl_sub, LV_TEXT_ALIGN_CENTER, 0);
    lv_obj_set_style_text_line_space(lbl_sub, 4, 0);
    lv_label_set_long_mode(lbl_sub, LV_LABEL_LONG_WRAP);
    lv_obj_align(lbl_sub, LV_ALIGN_TOP_MID, 0, 352);
    lv_obj_add_flag(lbl_sub, LV_OBJ_FLAG_HIDDEN);
    lbl_ai = ui_label(scr, f_small, C_DIM, "");
    lv_obj_align(lbl_ai, LV_ALIGN_BOTTOM_MID, 0, -22);
    lv_obj_add_flag(lbl_ai, LV_OBJ_FLAG_HIDDEN);

    lv_obj_add_event_cb(scr, face_clicked, LV_EVENT_SHORT_CLICKED, NULL);
    lv_obj_add_event_cb(scr, face_hold, LV_EVENT_LONG_PRESSED, NULL);
    lv_obj_add_event_cb(scr, face_released, LV_EVENT_RELEASED, NULL);
    lv_obj_add_event_cb(scr, face_gesture, LV_EVENT_GESTURE, NULL);
    lv_obj_add_event_cb(scr, face_scr_deleted, LV_EVENT_DELETE, NULL);
    update_face_labels();
    ai_apply();
    ui_load(scr, anim);
    backlight(100);
}

void noctis_go_home(void) { show_face(UI_DOWN); }
void noctis_go_menu(void) { show_menu(UI_RIGHT); }
void noctis_view_other(void) { view = V_OTHER; }

/* ---------------------------------------------------------------- voice assistant */
#define C_LISTEN lv_color_hex(0xBCC8FF)            /* eyes while listening: moonlight leaning periwinkle */
#define SUB_LINGER_MS 7000

static void sub_hide(lv_timer_t *t)
{
    (void)t;
    sub_timer = NULL;
    sub_text[0] = 0;
    ai_apply();
}

static void face_lift_exec(void *var, int32_t v) { lv_obj_set_style_translate_y(var, v, 0); }

/* bring the face, the subtitle and the state line in line with the assistant */
static void ai_apply(void)
{
    if (!face_scr || !cur_face) return;
    if (ai != NOCTIS_AI_IDLE && clock_shown) clock_show(false);
    face_set_tint(cur_face, ai == NOCTIS_AI_LISTENING ? C_LISTEN : C_EYE);
    face_set_talking(cur_face, ai == NOCTIS_AI_SPEAKING);
    face_set_mood(cur_face, ai == NOCTIS_AI_IDLE ? MOOD_NEUTRAL : ai_mood);

    const char *line = ai == NOCTIS_AI_CONNECTING ? "Connecting"
                     : ai == NOCTIS_AI_LISTENING ? (talk_held ? "Listening. Let go to send." : "Listening")
                     : "";
    lv_label_set_text(lbl_ai, line);
    if (line[0]) lv_obj_remove_flag(lbl_ai, LV_OBJ_FLAG_HIDDEN);
    else lv_obj_add_flag(lbl_ai, LV_OBJ_FLAG_HIDDEN);
    update_face_labels();

    bool sub = sub_text[0] != 0;
    if (sub) {
        lv_label_set_text(lbl_sub, sub_text);
        lv_obj_set_style_text_color(lbl_sub, !strcmp(sub_role, "user") ? C_DIM
                                             : !strcmp(sub_role, "system") ? C_PEACH : C_TEXT, 0);
        lv_obj_remove_flag(lbl_sub, LV_OBJ_FLAG_HIDDEN);
    } else {
        lv_obj_add_flag(lbl_sub, LV_OBJ_FLAG_HIDDEN);
    }

    /* the face moves up a little to make room for words */
    int lift = sub ? -34 : 0;
    if (ui_no_anim) {
        lv_obj_set_style_translate_y(cur_face->root, lift, 0);
    } else if (lv_obj_get_style_translate_y(cur_face->root, 0) != lift) {
        lv_anim_t a;
        lv_anim_init(&a);
        lv_anim_set_var(&a, cur_face->root);
        lv_anim_set_exec_cb(&a, face_lift_exec);
        lv_anim_set_values(&a, lv_obj_get_style_translate_y(cur_face->root, 0), lift);
        lv_anim_set_duration(&a, 240);
        lv_anim_set_path_cb(&a, lv_anim_path_ease_out);
        lv_anim_start(&a);
    }
}

void noctis_ai_state(noctis_ai_t s)
{
    if (s == ai) return;
    ai = s;
    lv_display_trigger_activity(NULL);
    if (s != NOCTIS_AI_IDLE) {
        if (view != V_FACE && view != V_WAKE) show_face(UI_CUT);
        backlight(100);
        if (cur_face) face_set_open(cur_face, 100);
        if (sub_timer) {
            lv_timer_delete(sub_timer);
            sub_timer = NULL;
        }
    } else {
        ai_mood = MOOD_NEUTRAL;
        if (sub_text[0] && strcmp(sub_role, "system") && !sub_timer) {
            sub_timer = lv_timer_create(sub_hide, SUB_LINGER_MS, NULL);
            lv_timer_set_repeat_count(sub_timer, 1);
        }
    }
    ai_apply();
}

void noctis_ai_text(const char *role, const char *text)
{
    snprintf(sub_role, sizeof sub_role, "%s", role ? role : "");
    snprintf(sub_text, sizeof sub_text, "%s", text ? text : "");
    if (sub_timer) {
        lv_timer_delete(sub_timer);
        sub_timer = NULL;
    }
    if (sub_text[0] && ai == NOCTIS_AI_IDLE && strcmp(sub_role, "system")) {
        sub_timer = lv_timer_create(sub_hide, SUB_LINGER_MS, NULL);
        lv_timer_set_repeat_count(sub_timer, 1);
    }
    lv_display_trigger_activity(NULL);
    ai_apply();
}

void noctis_ai_emotion(const char *e)
{
    static const struct { const char *name; face_mood_t mood; } MAP[] = {
        { "happy", MOOD_HAPPY },     { "laughing", MOOD_HAPPY },  { "funny", MOOD_HAPPY },
        { "loving", MOOD_HAPPY },    { "winking", MOOD_HAPPY },   { "relaxed", MOOD_HAPPY },
        { "delicious", MOOD_HAPPY }, { "kissy", MOOD_HAPPY },     { "silly", MOOD_HAPPY },
        { "confident", MOOD_HAPPY }, { "cool", MOOD_HAPPY },      { "sad", MOOD_SAD },
        { "crying", MOOD_SAD },      { "embarrassed", MOOD_SAD }, { "angry", MOOD_SAD },
        { "surprised", MOOD_SURPRISED }, { "shocked", MOOD_SURPRISED }, { "sleepy", MOOD_SLEEPY },
    };
    ai_mood = MOOD_NEUTRAL;
    for (size_t i = 0; e && i < sizeof MAP / sizeof MAP[0]; i++)
        if (!strcmp(e, MAP[i].name)) ai_mood = MAP[i].mood;
    if (cur_face && face_scr && ai != NOCTIS_AI_IDLE) face_set_mood(cur_face, ai_mood);
    if (cur_face && e && (!strcmp(e, "thinking") || !strcmp(e, "confused"))) face_glance(cur_face, -16);
}

/* ---------------------------------------------------------------- menu */
static void menu_alarm(lv_event_t *e) { (void)e; view = V_ALARM; noctis_alarms_page(); }
static void menu_time(lv_event_t *e) { (void)e; show_set_time(); }
static void menu_demo(lv_event_t *e) { (void)e; noctis_wake_demo(); }
static void menu_test(lv_event_t *e) { (void)e; view = V_OTHER; hal_open_test_app(); }
static void menu_personality(lv_event_t *e) { (void)e; view = V_OTHER; noctis_personality_settings(); }
static void menu_wifi(lv_event_t *e) { (void)e; view = V_OTHER; noctis_wifi_settings(); }
static void menu_close(lv_event_t *e) { (void)e; show_face(UI_DOWN); }

static void menu_gesture(lv_event_t *e)
{
    (void)e;
    if (lv_indev_get_gesture_dir(lv_indev_active()) == LV_DIR_BOTTOM) show_face(UI_DOWN);
}

static void show_menu(ui_anim_t anim)
{
    lv_obj_t *scr = ui_page();
    view = V_MENU;
    struct tm now;
    char date[48], hm[8], alarm[16];
    hal_get_time(&now);
    fmt_date(date, sizeof date, &now);
    lv_obj_t *d = ui_label(scr, f_small, C_DIM, date);
    lv_obj_set_pos(d, 34, 30);
    fmt_hm(hm, sizeof hm, now.tm_hour, now.tm_min);
    lv_obj_t *t = ui_label(scr, f_small, C_DIM, hm);
    lv_obj_align(t, LV_ALIGN_TOP_RIGHT, -34, 30);

    if (!next_alarm_text(alarm, sizeof alarm)) snprintf(alarm, sizeof alarm, "Off");
    lv_obj_t *list = ui_list(scr, 74, 320);
    ui_row(list, &icon_bell, "Alarms", alarm, menu_alarm, NULL);
    ui_row(list, &icon_sunrise, "Wake-up preview", "20 s", menu_demo, NULL);
    ui_row(list, &icon_clock, "Time and date", hm, menu_time, NULL);
    ui_row(list, &icon_moon, "Personality", noctis_style_name(noctis_style()), menu_personality, NULL);
    if (hal_wifi_status() >= 0) ui_row(list, &icon_sliders, "Wi-Fi", hal_wifi_status() == 2 ? "On" : "Off", menu_wifi, NULL);
    ui_row(list, &icon_sliders, "Board test", NULL, menu_test, NULL);

    lv_obj_t *close = ui_icon_button(scr, &icon_down, menu_close, NULL);
    lv_obj_align(close, LV_ALIGN_BOTTOM_MID, 0, -18);
    lv_obj_add_event_cb(scr, menu_gesture, LV_EVENT_GESTURE, NULL);
    ui_load(scr, anim);
    backlight(100);
}

static void back_to_menu(lv_event_t *e) { (void)e; show_menu(UI_RIGHT); }

/* ---------------------------------------------------------------- set the time */
static lv_obj_t *t_h, *t_m, *t_d, *t_mo, *t_y;
#define YEAR0 2025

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
    mktime(&t);                                   /* fills in the weekday */
    hal_set_time(&t);
    show_menu(UI_RIGHT);
}

static void show_set_time(void)
{
    struct tm now;
    hal_get_time(&now);
    lv_obj_t *scr = ui_page();
    view = V_OTHER;
    ui_header(scr, "Time and date", back_to_menu, NULL);

    ui_time_wheels(scr, 80, 176, now.tm_hour, now.tm_min, &t_h, &t_m);

    static char days[31 * 3 + 1], years[8 * 5 + 1];
    char *p = days;
    for (int i = 1; i <= 31; i++) p += sprintf(p, i > 1 ? "\n%d" : "%d", i);
    p = years;
    for (int i = 0; i < 8; i++) p += sprintf(p, i ? "\n%d" : "%d", YEAR0 + i);
    int ysel = now.tm_year + 1900 - YEAR0;
    if (ysel < 0) ysel = 0;
    if (ysel > 7) ysel = 7;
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
    backlight(100);
}

/* ---------------------------------------------------------------- wake-up */
/* p = sunrise progress 0..1000, ring_s = seconds since the alarm started (-1 = not yet) */
static void wake_render(int p, int ring_s)
{
    /* redraw the sky only when it visibly moves: one render is a full-screen pass */
    if (wake_sky_p < 0 || p - wake_sky_p >= 4 || p == 1000) {
        if (p != wake_sky_p) ui_sky_set(wake_sky, p);
        wake_sky_p = p;
    }
    if (wake_face) face_set_open(wake_face, ring_s >= 0 ? 100 : p * 70 / 1000);
    struct tm t;
    char buf[32];
    hal_get_time(&t);
    fmt_hm(buf, sizeof buf, t.tm_hour, t.tm_min);
    lv_label_set_text(wake_time, buf);
    if (ring_s >= 0) {
        lv_label_set_text(wake_hint, ring_label[0] ? ring_label : "Good morning");
        lv_obj_remove_flag(wake_btns, LV_OBJ_FLAG_HIDDEN);
    } else {
        /* when the sunrise ends and the alarm sounds */
        int left = wake_sunrise_s - (int)(lv_tick_elaps(wake_t0) / 1000);
        int at = t.tm_hour * 60 + t.tm_min + (t.tm_sec + left + 59) / 60;
        char hm[8];
        fmt_hm(hm, sizeof hm, at / 60 % 24, at % 60);
        snprintf(buf, sizeof buf, "Alarm at %s", hm);
        lv_label_set_text(wake_hint, buf);
    }
}

static void wake_stop_all(void)
{
    hal_sound_stop();
    if (wake_timer) {
        lv_timer_delete(wake_timer);
        wake_timer = NULL;
    }
}

static void wake_tick(lv_timer_t *tm)
{
    (void)tm;
    uint32_t el_ms = lv_tick_elaps(wake_t0);
    int el = (int)(el_ms / 1000);
    if (el < wake_sunrise_s) {
        int p = (int)(el_ms / wake_sunrise_s);          /* 0..1000 */
        backlight(3 + 97 * p / 1000 * p / 1000);        /* slow at first, like real dawn */
        wake_render(p, -1);
        return;
    }
    int ring = el - wake_sunrise_s;
    backlight(100);
    wake_render(1000, ring);
    if (ring >= RING_TIMEOUT_S) {
        wake_stop_all();
        show_face(UI_CUT);
        return;
    }
    if (last_chime_s == UINT32_MAX || (uint32_t)ring >= last_chime_s + 5) {
        last_chime_s = ring;
        int vol = 20 + ring * (cfg.volume > 20 ? cfg.volume - 20 : 0) / 60;
        if (vol > cfg.volume) vol = cfg.volume;
        hal_sound_chime((uint8_t)vol);
    }
    if (ring >= 30 && (last_vib_s == UINT32_MAX || (uint32_t)ring >= last_vib_s + 5)) {
        last_vib_s = ring;
        hal_vibrate(300);
    }
}

static void wake_snooze(lv_event_t *e)
{
    (void)e;
    wake_stop_all();
    struct tm t;
    hal_get_time(&t);
    snooze_until = mktime(&t) + SNOOZE_MIN * 60;
    snoozing = true;
    show_face(UI_CUT);
}

static void wake_up(lv_event_t *e)
{
    (void)e;
    wake_stop_all();
    snoozing = false;
    show_morning();
}

/* during the sunrise a tap shows the buttons, so you can stop early */
static void wake_tap(lv_event_t *e)
{
    (void)e;
    if (wake_btns) lv_obj_remove_flag(wake_btns, LV_OBJ_FLAG_HIDDEN);
}

static void wake_scr_deleted(lv_event_t *e)
{
    if ((lv_obj_t *)lv_event_get_target(e) != wake_scr) return;
    wake_stop_all();
    wake_scr = wake_sky = wake_time = wake_hint = wake_btns = NULL;
}

/* buttons on the sky: dark glass, so they read on night blue and on the bright sun alike */
static lv_obj_t *sky_button(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, lv_color_t text, lv_opa_t opa)
{
    lv_obj_t *b = ui_button(parent, txt, cb, NULL);
    lv_obj_set_size(b, 200, 64);
    lv_obj_set_style_bg_color(b, C_NAVY, 0);
    lv_obj_set_style_bg_opa(b, opa, 0);
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, LV_STATE_PRESSED);
    lv_obj_set_style_text_color(lv_obj_get_child(b, 0), text, 0);
    return b;
}

static void wake_start(int sunrise_s)
{
    wake_stop_all();                               /* a wake-up already running hands over to this one */
    lv_obj_t *scr = ui_screen(C_BLACK);
    wake_scr = scr;
    view = V_WAKE;
    if (clock_hide_timer) {
        lv_timer_delete(clock_hide_timer);
        clock_hide_timer = NULL;
    }
    wake_sky = ui_sky(scr);
    wake_sky_p = -1;

    wake_face = face_on(scr);
    lv_obj_align(wake_face->root, LV_ALIGN_CENTER, 0, 14);
    face_auto_blink(wake_face, true);

    wake_time = ui_label(scr, f_h1, C_TEXT, "");
    lv_obj_align(wake_time, LV_ALIGN_TOP_MID, 0, 30);
    wake_hint = ui_label(scr, f_small, C_TEXT, "");
    lv_obj_set_style_text_opa(wake_hint, LV_OPA_80, 0);
    lv_obj_align(wake_hint, LV_ALIGN_TOP_MID, 0, 112);

    wake_btns = lv_obj_create(scr);
    ui_plain(wake_btns);
    lv_obj_set_size(wake_btns, 480, 100);
    lv_obj_align(wake_btns, LV_ALIGN_BOTTOM_MID, 0, 0);
    lv_obj_add_flag(wake_btns, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_t *sn = sky_button(wake_btns, "Snooze", wake_snooze, C_TEXT, 150);
    lv_obj_align(sn, LV_ALIGN_LEFT_MID, 34, -6);
    lv_obj_t *up = sky_button(wake_btns, "I'm up", wake_up, C_PEACH, 225);
    lv_obj_align(up, LV_ALIGN_RIGHT_MID, -34, -6);
    if (sunrise_s > 0) lv_obj_add_flag(wake_btns, LV_OBJ_FLAG_HIDDEN);

    lv_obj_add_event_cb(scr, wake_scr_deleted, LV_EVENT_DELETE, NULL);
    lv_obj_add_event_cb(scr, wake_tap, LV_EVENT_CLICKED, NULL);
    wake_t0 = lv_tick_get();
    wake_sunrise_s = sunrise_s;
    last_chime_s = UINT32_MAX;
    last_vib_s = UINT32_MAX;
    backlight(sunrise_s > 0 ? 3 : 100);
    wake_render(sunrise_s > 0 ? 0 : 1000, sunrise_s > 0 ? -1 : 0);
    ui_load(scr, UI_CUT);
    wake_timer = lv_timer_create(wake_tick, 200, NULL);
}

void noctis_wake_demo(void) { ring_label[0] = 0; wake_start(DEMO_SUNRISE_S); }

/* ---------------------------------------------------------------- good morning */
static lv_timer_t *morning_timer;

static void morning_done(lv_timer_t *t) { (void)t; morning_timer = NULL; show_face(UI_CUT); }
static void morning_deleted(lv_event_t *e)
{
    (void)e;
    if (morning_timer) {
        lv_timer_delete(morning_timer);
        morning_timer = NULL;
    }
}
static void morning_tap(lv_event_t *e)
{
    (void)e;
    if (morning_timer) {
        lv_timer_delete(morning_timer);
        morning_timer = NULL;
    }
    show_face(UI_CUT);
}

static void show_morning(void)
{
    lv_obj_t *scr = ui_screen(C_BLACK);
    view = V_MORNING;
    lv_obj_t *sky = ui_sky(scr);
    ui_sky_set(sky, 1000);
    face_t *f = face_on(scr);
    lv_obj_align(f->root, LV_ALIGN_CENTER, 0, -50);
    face_set_happy(f, true);

    struct tm t;
    char date[48];
    hal_get_time(&t);
    fmt_date(date, sizeof date, &t);
    lv_obj_t *g = ui_label(scr, f_h2, C_NAVY, "Good morning");
    lv_obj_align(g, LV_ALIGN_BOTTOM_MID, 0, -118);
    lv_obj_t *d = ui_label(scr, f_small, C_NAVY, date);
    lv_obj_set_style_text_opa(d, LV_OPA_70, 0);
    lv_obj_align(d, LV_ALIGN_BOTTOM_MID, 0, -84);
    lv_obj_add_event_cb(scr, morning_tap, LV_EVENT_CLICKED, NULL);
    lv_obj_add_event_cb(scr, morning_deleted, LV_EVENT_DELETE, NULL);
    ui_load(scr, UI_CUT);
    backlight(100);
    if (morning_timer) lv_timer_delete(morning_timer);
    morning_timer = lv_timer_create(morning_done, 20000, NULL);
    lv_timer_set_repeat_count(morning_timer, 1);
}

/* ---------------------------------------------------------------- 1 s tick */
static void tick(lv_timer_t *t)
{
    (void)t;
    struct tm now;
    hal_get_time(&now);

    if (view == V_FACE) {
        update_face_labels();
        bool talking = ai != NOCTIS_AI_IDLE || sub_text[0];
        uint32_t idle = lv_display_get_inactive_time(NULL);
        bool dim = idle > DIM_AFTER_MS && !clock_shown && !talking;
        bool night = is_night(&now);
        backlight(dim ? (night ? 5 : 35) : 100);
        if (cur_face && !talking) face_set_open(cur_face, dim && night ? 14 : 100);
    }

    if (view == V_WAKE) return;

    if (snoozing) {
        struct tm c = now;
        if (mktime(&c) >= snooze_until) {
            snoozing = false;
            wake_start(0);
            return;
        }
    }

    int ring_s, slot = noctis_alarm_due(mktime(&now), &ring_s);
    if (slot >= 0) {
        const noctis_alarm_t *a = noctis_alarm_at(slot);
        snprintf(ring_label, sizeof ring_label, "%s", a ? a->label : "");
        noctis_alarm_rang(slot);
        snoozing = false;
        wake_start(ring_s);
    }
}

/* ---------------------------------------------------------------- start */
void noctis_start(void)
{
    ui_fonts_init();
    cfg_load();
    lv_timer_create(tick, 1000, NULL);
    if (noctis_onboarding_needed()) noctis_onboarding_start();
    else show_face(UI_CUT);
}

/* ---------------------------------------------------------------- screenshots and timing */
void noctis_debug_show(int shot, bool anim)
{
    ui_no_anim = !anim;
    if (shot != SHOT_AI_LISTEN && shot != SHOT_AI_SPEAK) {
        ai = NOCTIS_AI_IDLE;
        sub_text[0] = 0;
    }
    switch (shot) {
    case SHOT_FACE: show_face(UI_DOWN); break;
    case SHOT_CLOCK: show_face(UI_CUT); clock_show(true); break;
    case SHOT_MENU: show_menu(UI_UP); break;
    case SHOT_ALARM: noctis_alarms_page(); break;
    case SHOT_SUNRISE:
        wake_start(DEMO_SUNRISE_S);
        wake_render(450, -1);
        break;
    case SHOT_RING: wake_start(0); break;
    case SHOT_MORNING: show_morning(); break;
    case SHOT_TIME: show_set_time(); break;
    case SHOT_AI_LISTEN:
        show_face(UI_CUT);
        noctis_ai_state(NOCTIS_AI_LISTENING);
        noctis_ai_text("user", "What time is my alarm tomorrow?");
        break;
    case SHOT_AI_SPEAK:
        show_face(UI_CUT);
        noctis_ai_state(NOCTIS_AI_SPEAKING);
        noctis_ai_emotion("happy");
        noctis_ai_text("assistant", "Seven o'clock, with ten minutes of sunrise light before it. Sleep well.");
        break;
    default: break;
    }
    ui_no_anim = false;
}
