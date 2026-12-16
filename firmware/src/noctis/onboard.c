/* SleepOS onboarding: shown on first start; its personality, Wi-Fi and Google Calendar pages are reused
 * from the menu. The voice has no page: NOCTIS changes it when asked.
 *
 * Welcome -> personality (Warm, Calm or Professional: how NOCTIS talks) -> Wi-Fi (the board's own list of
 * networks and a keyboard, no phone needed) -> all set.
 * The Wi-Fi step only appears on builds with the assistant, and skips itself when the board is
 * already online.
 * With the NOCTIS UI (NOCTIS_NX) NOCTIS itself does the welcome (nx_os_hello: it wakes up, looks around and
 * introduces itself); these pages then run Wi-Fi -> personality -> first alarm -> Google Calendar (a QR code,
 * when online), with NOCTIS's small eyes at the top of each, and NOCTIS says "All set" at the end
 * (nx_os_hello_bye). The personality is read by the assistant through a device tool. */
#include <stdio.h>
#include <string.h>
#include "noctis.h"
#include "hal.h"
#include "ui.h"

#define MAX_NETS 16

/* ---------------------------------------------------------------- personality */
static const char *STYLE_NAME[] = { "Warm", "Calm", "Professional" };
static const char *STYLE_DESC[] = {
    "Friendly and kind, like a friend",
    "Soft and soothing, for bedtime",
    "Clear and to the point, no small talk",
};
static const char *STYLE_GUIDE[] = {
    "Warm: speak kindly and warmly, like a caring friend. A little gentle humour is welcome. "
    "Keep replies short and natural.",
    "Calm: speak softly and slowly with a soothing, peaceful tone. Use short, simple sentences. "
    "No jokes and no exclamation marks; help the listener relax.",
    "Professional: be concise, precise and neutral, like a professional assistant. Give the "
    "answer first. No small talk, no filler, no emojis and no pet names.",
};

static uint8_t style = NOCTIS_STYLE_WARM;
static bool style_loaded;

noctis_style_t noctis_style(void)
{
    if (!style_loaded) {
        uint8_t s;
        if (hal_settings_load("style", &s, 1) && s < NOCTIS_STYLE_COUNT) style = s;
        style_loaded = true;
    }
    return (noctis_style_t)style;
}

void noctis_style_set(noctis_style_t s)
{
    if (s >= NOCTIS_STYLE_COUNT) return;
    style = (uint8_t)s;
    style_loaded = true;
    hal_settings_save("style", &style, 1);
}

const char *noctis_style_name(noctis_style_t s) { return s < NOCTIS_STYLE_COUNT ? STYLE_NAME[s] : ""; }
const char *noctis_style_guide(noctis_style_t s) { return s < NOCTIS_STYLE_COUNT ? STYLE_GUIDE[s] : ""; }

/* ---------------------------------------------------------------- voice */
/* the English voices on xiaozhi.me (voice ids from its console) */
static const struct { const char *name, *desc, *id; } VOICES[] = {
    { "Emily", "British, female", "en_female_emily_mars_bigtts" },
    { "Smith", "British, male", "en_male_smith_mars_bigtts" },
    { "Sarah", "Australian, female", "en_female_sarah_mars_bigtts" },
    { "Dryw", "Australian, male", "en_male_dryw_mars_bigtts" },
    { "Skye", "American, female", "zh_female_shuangkuaisisi_moon_bigtts" },
    { "Alvin", "American, male", "zh_male_wennuanahu_moon_bigtts" },
};
#define VOICE_COUNT ((int)(sizeof VOICES / sizeof VOICES[0]))

/* saved as { voice, applied }: applied = 0 until the assistant has switched to it */
static uint8_t voice_cfg[2] = { 2, 1 };       /* Sarah: what the agents start with */
static bool voice_loaded;

static void voice_load(void)
{
    if (voice_loaded) return;
    uint8_t v[2];
    if (hal_settings_load("voice", v, 2) && v[0] < VOICE_COUNT) memcpy(voice_cfg, v, 2);
    voice_loaded = true;
}

int noctis_voice(void) { voice_load(); return voice_cfg[0]; }
int noctis_voice_count(void) { return VOICE_COUNT; }
const char *noctis_voice_name(int v) { return v >= 0 && v < VOICE_COUNT ? VOICES[v].name : ""; }
const char *noctis_voice_id(int v) { return v >= 0 && v < VOICE_COUNT ? VOICES[v].id : ""; }
bool noctis_voice_pending(void) { voice_load(); return !voice_cfg[1]; }

void noctis_voice_set(int v)
{
    voice_load();
    if (v < 0 || v >= VOICE_COUNT || v == voice_cfg[0]) return;
    voice_cfg[0] = (uint8_t)v;
    voice_cfg[1] = 0;
    hal_settings_save("voice", voice_cfg, 2);
}

void noctis_voice_applied(void)
{
    voice_load();
    voice_cfg[1] = 1;
    hal_settings_save("voice", voice_cfg, 2);
}

/* ---------------------------------------------------------------- state */
static bool from_menu;                 /* a page opened from the menu: back returns there */
static int pick;                       /* the card selected on the personality page */
static lv_obj_t *cards[NOCTIS_STYLE_COUNT];
static int card_n;
static lv_timer_t *poll;               /* Wi-Fi: watching the scan, the join or the connection */
static face_t face;
static bool face_alive;

static lv_obj_t *wifi_scr, *wifi_list, *wifi_note, *wifi_body;
static hal_wifi_net_t *nets;   /* MAX_NETS, in LVGL's pool (PSRAM) */
static int wifi_shown = -2;            /* what the Wi-Fi page shows: hal_wifi_status() when it was built */

static char join_ssid[33];
static bool join_secure;
static lv_obj_t *pw_ta, *pw_status, *pw_keys;
static int kb_mode;

static void show_welcome(void);
static void show_personality(ui_anim_t anim);
static bool has_wifi(void);
static void show_wifi(ui_anim_t anim);
static void show_password(const char *ssid, bool secure);
static void show_done(void);
static void show_first_alarm(ui_anim_t anim);
static void show_calendar(ui_anim_t anim);
static bool calendar_step_wanted(void);
static void wifi_leave_menu(void);

/* the setup's steps, for the dots at the top */
enum { ST_WIFI, ST_PERSONALITY, ST_ALARM, ST_CALENDAR, ST_DONE };

static void poll_stop(void)
{
    if (poll) lv_timer_delete(poll);
    poll = NULL;
}

static lv_obj_t *ob_scr;               /* the onboarding page on screen (or on its way) */

static void page_release(void)
{
    poll_stop();
    if (face_alive) face_delete_timers(&face);
    face_alive = false;
    wifi_scr = NULL;
    ob_scr = NULL;
}

/* the old page is deleted after the new one is built: only the current page cleans up */
static void scr_deleted(lv_event_t *e)
{
    if (lv_event_get_target(e) == ob_scr) page_release();
}

static lv_obj_t *page(void)
{
    page_release();
    lv_obj_t *scr = ui_page();
    ob_scr = scr;
    lv_obj_add_event_cb(scr, scr_deleted, LV_EVENT_DELETE, NULL);
    return scr;
}

#ifdef NOCTIS_NX
/* NOCTIS's small eyes above each setup page: they blink and glance now and then, so it's there with you */
static void mini_blink_end(lv_anim_t *a) { (void)a; }
static void mini_h(void *o, int32_t v) { lv_obj_set_height(o, v); lv_obj_set_y(o, 6 + (20 - v) / 2); }
static void mini_x(void *o, int32_t v) { lv_obj_set_style_translate_x(o, v, 0); }
static void mini_tick(lv_timer_t *t)
{
    lv_obj_t *box = lv_timer_get_user_data(t);
    uint32_t r = lv_rand(0, 9);
    for (uint32_t i = 0; i < lv_obj_get_child_count(box); i++) {
        lv_obj_t *e = lv_obj_get_child(box, (int32_t)i);
        lv_anim_t a;
        lv_anim_init(&a);
        lv_anim_set_var(&a, e);
        if (r < 6) {                                   /* blink */
            lv_anim_set_exec_cb(&a, mini_h);
            lv_anim_set_values(&a, 20, 3);
            lv_anim_set_duration(&a, 90);
            lv_anim_set_playback_duration(&a, 120);
            lv_anim_set_completed_cb(&a, mini_blink_end);
        } else {                                       /* glance to a side and back */
            lv_anim_set_exec_cb(&a, mini_x);
            lv_anim_set_values(&a, 0, r < 8 ? -5 : 5);
            lv_anim_set_duration(&a, 220);
            lv_anim_set_playback_delay(&a, 700);
            lv_anim_set_playback_duration(&a, 220);
        }
        lv_anim_start(&a);
    }
    lv_timer_set_period(t, lv_rand(1800, 4200));
}
static void mini_deleted(lv_event_t *e) { lv_timer_delete(lv_event_get_user_data(e)); }
static void mini_eyes(lv_obj_t *scr)
{
    lv_obj_t *box = lv_obj_create(scr);
    ui_plain(box);
    lv_obj_set_size(box, 60, 30);
    lv_obj_align(box, LV_ALIGN_TOP_MID, 0, 0);
    for (int i = 0; i < 2; i++) {
        lv_obj_t *e = lv_obj_create(box);
        ui_plain(e);
        lv_obj_set_size(e, 14, 20);
        lv_obj_set_pos(e, i ? 38 : 8, 6);
        lv_obj_set_style_radius(e, LV_RADIUS_CIRCLE, 0);
        lv_obj_set_style_bg_color(e, C_TEXT, 0);
        lv_obj_set_style_bg_opa(e, LV_OPA_COVER, 0);
    }
    lv_timer_t *t = lv_timer_create(mini_tick, 2500, box);
    lv_obj_add_event_cb(box, mini_deleted, LV_EVENT_DELETE, t);
}
#define SETUP_TITLE(nx, plain) (nx)
#else
#define SETUP_TITLE(nx, plain) (plain)
#endif

/* small dots at the top: where we are in the setup (with the NOCTIS UI, under NOCTIS's eyes) */
static void dots(lv_obj_t *scr, int st)
{
    int order[5], n = 0, step = 0;
#ifdef NOCTIS_NX
    if (has_wifi()) order[n++] = ST_WIFI;            /* Wi-Fi, personality, first alarm, Google Calendar (online) */
    order[n++] = ST_PERSONALITY;
    order[n++] = ST_ALARM;
    if (calendar_step_wanted()) order[n++] = ST_CALENDAR;
    mini_eyes(scr);
    int dy = 38;
#else
    order[n++] = ST_PERSONALITY;                     /* personality, Wi-Fi, all set */
    if (has_wifi()) order[n++] = ST_WIFI;
    order[n++] = ST_DONE;
    int dy = 26;
#endif
    for (int i = 0; i < n; i++) if (order[i] == st) step = i;
    if (st == ST_DONE) step = n - 1;
    for (int i = 0; i < n; i++) {
        lv_obj_t *d = lv_obj_create(scr);
        ui_plain(d);
        lv_obj_set_size(d, i == step ? 22 : 8, 8);
        lv_obj_set_style_radius(d, LV_RADIUS_CIRCLE, 0);
        lv_obj_set_style_bg_color(d, i == step ? C_PERI : C_FAINT, 0);
        lv_obj_set_style_bg_opa(d, LV_OPA_COVER, 0);
        lv_obj_align(d, LV_ALIGN_TOP_MID, (i * 2 - (n - 1)) * 11 + (i == step ? 0 : (i < step ? -7 : 7)), dy);
    }
}

static lv_obj_t *title(lv_obj_t *scr, const char *txt, int y)
{
    lv_obj_t *t = ui_label(scr, f_h2, C_TEXT, txt);
    lv_obj_set_pos(t, 36, y);
    return t;
}

static lv_obj_t *wrap(lv_obj_t *scr, const lv_font_t *font, lv_color_t c, const char *txt, int y, bool centre)
{
    lv_obj_t *l = ui_label(scr, font, c, txt);
    lv_label_set_long_mode(l, LV_LABEL_LONG_WRAP);
    lv_obj_set_width(l, 408);
    if (centre) lv_obj_set_style_text_align(l, LV_TEXT_ALIGN_CENTER, 0);
    lv_obj_set_pos(l, 36, y);
    return l;
}

static lv_obj_t *bottom_button(lv_obj_t *scr, const char *txt, lv_event_cb_t cb)
{
    lv_obj_t *b = ui_button_main(scr, txt, cb, NULL);
    lv_obj_set_width(b, 408);
    lv_obj_set_pos(b, 36, 396);
    return b;
}

static bool has_wifi(void) { return hal_wifi_status() >= 0; }

/* ---------------------------------------------------------------- welcome */
static void welcome_next(lv_event_t *e) { (void)e; show_personality(UI_LEFT); }

static void show_welcome(void)
{
    from_menu = false;
    lv_obj_t *scr = page();
    face_create(&face, scr);
    face_alive = true;
    lv_obj_align(face.root, LV_ALIGN_TOP_MID, 0, -6);
    face_auto_blink(&face, true);
    lv_obj_t *t = ui_label(scr, f_h2, C_TEXT, "Hello, I'm NOCTIS");
    lv_obj_align(t, LV_ALIGN_TOP_MID, 0, 262);
    wrap(scr, f_small, C_DIM, "Your bedside companion. Let's get you set up, it only takes a minute.", 316, true);
    bottom_button(scr, "Get started", welcome_next);
    ui_load(scr, UI_CUT);
    hal_backlight(100);
}

/* ---------------------------------------------------------------- voice style */
static void card_style(int i)
{
    bool on = i == pick;
    if (i >= card_n) return;
    lv_obj_set_style_bg_color(cards[i], on ? C_PERI : C_TEXT, 0);
    lv_obj_set_style_bg_opa(cards[i], on ? 34 : 12, 0);
    lv_obj_set_style_border_color(cards[i], on ? C_PERI : C_LINE, 0);
    lv_obj_set_style_border_width(cards[i], on ? 2 : 1, 0);
    lv_obj_t *dot = lv_obj_get_child(cards[i], 2);
    lv_obj_set_style_bg_opa(dot, on ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_color(dot, on ? C_PERI : C_FAINT, 0);
}

static void card_clicked(lv_event_t *e)
{
    pick = (int)(intptr_t)lv_event_get_user_data(e);
    for (int i = 0; i < card_n; i++) card_style(i);
    if (from_menu) noctis_style_set((noctis_style_t)pick);   /* the menu page has no Save button: a tap is the choice */
}

/* a selectable card: name, one line under it, and a radio dot on the right */
static lv_obj_t *card(lv_obj_t *scr, int i, int x, int y, int w, int h, const char *name, const char *desc)
{
    lv_obj_t *c = lv_button_create(scr);
    cards[i] = c;
    lv_obj_set_size(c, w, h);
    lv_obj_set_pos(c, x, y);
    lv_obj_set_style_radius(c, 22, 0);
    lv_obj_set_style_shadow_width(c, 0, 0);
    lv_obj_set_style_pad_all(c, 0, 0);
    lv_obj_set_style_bg_color(c, C_PRESS, LV_STATE_PRESSED);
    int lb = lv_font_get_line_height(f_body), ls = lv_font_get_line_height(f_small), top = (h - lb - ls) / 2;
    lv_obj_t *n = ui_label(c, f_body, C_TEXT, name);
    lv_obj_set_pos(n, 22, top);
    lv_obj_t *d = ui_label(c, f_small, C_DIM, desc);
    lv_obj_set_pos(d, 22, top + lb);
    lv_obj_t *dot = lv_obj_create(c);
    ui_plain(dot);
    lv_obj_set_size(dot, 22, 22);
    lv_obj_set_style_radius(dot, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_bg_color(dot, C_PERI, 0);
    lv_obj_set_style_border_width(dot, 2, 0);
    lv_obj_align(dot, LV_ALIGN_RIGHT_MID, -22, 0);
    lv_obj_add_event_cb(c, card_clicked, LV_EVENT_CLICKED, (void *)(intptr_t)i);
    return c;
}

/* the order of the first-start steps */
static void after_wifi(void)
{
#ifdef NOCTIS_NX
    show_personality(UI_LEFT);
#else
    show_done();
#endif
}

static void after_personality(void)
{
#ifdef NOCTIS_NX
    show_first_alarm(UI_LEFT);
#else
    if (has_wifi()) show_wifi(UI_LEFT);
    else show_done();
#endif
}

static void personality_next(lv_event_t *e)
{
    (void)e;
    noctis_style_set((noctis_style_t)pick);
    if (from_menu) noctis_go_menu();
    else after_personality();
}

static void personality_back(lv_event_t *e)
{
    (void)e;
    if (from_menu) noctis_go_menu();
#ifdef NOCTIS_NX
    else if (has_wifi()) show_wifi(UI_RIGHT);
#else
    else show_welcome();
#endif
}

static void show_personality(ui_anim_t anim)
{
    lv_obj_t *scr = page();
    pick = noctis_style();
    card_n = NOCTIS_STYLE_COUNT;
    int y0, h, gap;
    if (from_menu) {                   /* a tap on a card saves it, so no Save button: room for bigger cards */
        ui_header(scr, "Personality", personality_back, NULL);
        y0 = 100; h = 90; gap = 14;
    } else {
        dots(scr, ST_PERSONALITY);
        title(scr, SETUP_TITLE("How should I talk to you?", "Pick a personality"), 52);
        y0 = 116; h = 78; gap = 12;
    }
    for (int i = 0; i < NOCTIS_STYLE_COUNT; i++) {
        card(scr, i, 36, y0 + i * (h + gap), 408, h, STYLE_NAME[i], STYLE_DESC[i]);
        card_style(i);
    }
    if (from_menu) wrap(scr, f_small, C_DIM, "Starts from your next conversation.", y0 + 3 * h + 2 * gap + 18, true);
    else bottom_button(scr, "Continue", personality_next);
    ui_load(scr, anim);
    hal_backlight(100);
}

void noctis_personality_settings(void)
{
    from_menu = true;
    show_personality(UI_LEFT);
}

/* ---------------------------------------------------------------- Wi-Fi: the list */
static void wifi_skip(lv_event_t *e) { (void)e; if (from_menu) wifi_leave_menu(); else after_wifi(); }
static void wifi_next(lv_event_t *e) { (void)e; if (from_menu) noctis_go_menu(); else after_wifi(); }
static void wifi_leave_menu(void)
{
    if (hal_wifi_status() == 0) hal_wifi_setup_mode(false);   /* nothing chosen: back to the saved network */
    noctis_go_menu();
}

static void wifi_back(lv_event_t *e) { (void)e; if (from_menu) wifi_leave_menu(); else show_personality(UI_RIGHT); }
static void wifi_change(lv_event_t *e) { (void)e; hal_wifi_setup_mode(true); }   /* the page rebuilds as the list */

static void net_clicked(lv_event_t *e)
{
    hal_wifi_net_t *n = lv_event_get_user_data(e);
    show_password(n->ssid, n->secure);
}

static void wifi_refresh(lv_event_t *e)
{
    (void)e;
    show_wifi(UI_CUT);
}

static const char *signal_words(int rssi)
{
    return rssi > -60 ? "Strong" : rssi > -72 ? "Good" : "Weak";
}

static void wifi_fill(int n)
{
    lv_obj_clean(wifi_list);
    if (n <= 0) {
        lv_label_set_text(wifi_note, "No networks found. Move closer to your router and refresh.");
        return;
    }
    lv_label_set_text(wifi_note, "Choose your network.");
    for (int i = 0; i < n; i++) {
        char v[24];
        snprintf(v, sizeof v, "%s%s", nets[i].secure ? "" : "Open, ", signal_words(nets[i].rssi));
        ui_row(wifi_list, NULL, nets[i].ssid, v, net_clicked, &nets[i]);
    }
}

static void wifi_poll(lv_timer_t *t)
{
    (void)t;
    if (!wifi_scr) return;
    int st = hal_wifi_status();
    if (st != wifi_shown) {                 /* went online, or into setup mode: rebuild */
        show_wifi(UI_CUT);
        return;
    }
    if (st == 0 && wifi_list && !lv_obj_get_child_count(wifi_list)) {
        int n = hal_wifi_results(nets, MAX_NETS);
        if (n >= 0) wifi_fill(n);
    }
}

static void show_wifi(ui_anim_t anim)
{
    lv_obj_t *scr = page();
    wifi_scr = scr;
    wifi_list = NULL;
    int st = hal_wifi_status();
    wifi_shown = st;
    if (!nets) nets = lv_malloc(MAX_NETS * sizeof *nets);
    if (from_menu) {
        ui_header(scr, "Wi-Fi", wifi_back, NULL);
    } else {
        dots(scr, ST_WIFI);
        title(scr, SETUP_TITLE("First, let's get me online.", "Wi-Fi"), 52);
    }

    if (st == 2) {
        char b[80];
        snprintf(b, sizeof b, "Connected to %s", hal_wifi_name());
        wifi_body = wrap(scr, f_body, C_TEXT, b, 160, true);
        wrap(scr, f_small, C_DIM, "You're online, so I can talk with you.", 236, true);
        if (from_menu) {
            lv_obj_t *c = ui_button(scr, "Change network", wifi_change, NULL);
            lv_obj_set_width(c, 408);
            lv_obj_set_pos(c, 36, 396);
        } else {
            bottom_button(scr, "Continue", wifi_next);
        }
    } else if (st == 1) {
        wifi_body = wrap(scr, f_body, C_DIM, "Connecting...", 170, true);
        wrap(scr, f_small, C_DIM, "Trying the network I already know.", 214, true);
        lv_obj_t *o = ui_button(scr, "Another network", wifi_change, NULL);   /* setup mode: the list */
        lv_obj_set_size(o, 258, 60);
        lv_obj_set_pos(o, 186, 396);
        lv_obj_t *s = ui_button(scr, "Later", wifi_skip, NULL);
        lv_obj_set_size(s, 140, 60);
        lv_obj_set_pos(s, 36, 396);
    } else {
        wifi_note = wrap(scr, f_small, C_DIM, "Looking for networks...", 102, false);
        wifi_list = ui_list(scr, 132, 252);
        hal_wifi_scan();
        lv_obj_t *s = ui_button(scr, "Later", wifi_skip, NULL);
        lv_obj_set_size(s, 198, 60);
        lv_obj_set_pos(s, 36, 396);
        lv_obj_t *r = ui_button(scr, "Refresh", wifi_refresh, NULL);
        lv_obj_set_size(r, 198, 60);
        lv_obj_set_pos(r, 246, 396);
    }
    poll = lv_timer_create(wifi_poll, 400, NULL);
    ui_load(scr, anim);
    hal_backlight(100);
}

/* ---------------------------------------------------------------- Wi-Fi: the password keyboard */
static const char *KB_LOWER[] = { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "\n",
                                  "a", "s", "d", "f", "g", "h", "j", "k", "l", "\n",
                                  "ABC", "z", "x", "c", "v", "b", "n", "m", "del", "\n",
                                  "123", "space", "Join", "" };
static const char *KB_UPPER[] = { "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "\n",
                                  "A", "S", "D", "F", "G", "H", "J", "K", "L", "\n",
                                  "abc", "Z", "X", "C", "V", "B", "N", "M", "del", "\n",
                                  "123", "space", "Join", "" };
static const char *KB_NUM[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "\n",
                                "@", "#", "$", "%", "&", "*", "-", "+", "=", "/", "\n",
                                "#+=", ".", ",", "?", "!", "_", ":", "'", "del", "\n",
                                "abc", "space", "Join", "" };
static const char *KB_SYM[] = { "[", "]", "{", "}", "<", ">", "^", "~", "\\", "|", "\n",
                                "(", ")", "\"", "`", ";", "\xE2\x82\xAC", "\xC2\xA3", "\xC2\xA5", "\xC2\xA7", "\n",
                                "123", ".", ",", "?", "!", "_", ":", "'", "del", "\n",
                                "abc", "space", "Join", "" };
/* widths: the letters rows are even, shift / del are wider, space takes the middle */
#define K(w) ((lv_buttonmatrix_ctrl_t)(w))
static const lv_buttonmatrix_ctrl_t KB_CTRL[] = {
    K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2),
    K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2),
    K(3), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(3),
    K(3), K(11), K(6) | LV_BUTTONMATRIX_CTRL_CHECKED,
};
static const lv_buttonmatrix_ctrl_t KB_CTRL_10[] = {   /* the symbol pages: 10 keys on the 2nd row */
    K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2),
    K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(2),
    K(3), K(2), K(2), K(2), K(2), K(2), K(2), K(2), K(3),
    K(3), K(11), K(6) | LV_BUTTONMATRIX_CTRL_CHECKED,
};
static const char **KB_MAPS[] = { KB_LOWER, KB_UPPER, KB_NUM, KB_SYM };

static void kb_set(int mode)
{
    kb_mode = mode;
    lv_buttonmatrix_set_map(pw_keys, KB_MAPS[mode]);
    lv_buttonmatrix_set_ctrl_map(pw_keys, mode >= 2 ? KB_CTRL_10 : KB_CTRL);
}

static void join_poll(lv_timer_t *t)
{
    (void)t;
    int r = hal_wifi_join_result();
    if (r < 0) return;
    poll_stop();
    if (r == 1) {
        if (from_menu) noctis_go_menu();
        else after_wifi();
        return;
    }
    lv_label_set_text(pw_status, "That didn't work. Check the password and try again.");
    lv_obj_set_style_text_color(pw_status, C_PEACH, 0);
    lv_obj_remove_state(pw_keys, LV_STATE_DISABLED);
}

static void join(void)
{
    if (poll) return;
    char b[64];
    snprintf(b, sizeof b, "Connecting to %s...", join_ssid);
    lv_label_set_text(pw_status, b);
    lv_obj_set_style_text_color(pw_status, C_DIM, 0);
    lv_obj_add_state(pw_keys, LV_STATE_DISABLED);
    hal_wifi_join(join_ssid, join_secure ? lv_textarea_get_text(pw_ta) : "");
    poll = lv_timer_create(join_poll, 300, NULL);
}

static void key_pressed(lv_event_t *e)
{
    lv_obj_t *m = lv_event_get_target(e);
    const char *k = lv_buttonmatrix_get_button_text(m, lv_buttonmatrix_get_selected_button(m));
    if (!k) return;
    if (!strcmp(k, "ABC")) kb_set(1);
    else if (!strcmp(k, "abc")) kb_set(0);
    else if (!strcmp(k, "123")) kb_set(2);
    else if (!strcmp(k, "#+=")) kb_set(3);
    else if (!strcmp(k, "del")) lv_textarea_delete_char(pw_ta);
    else if (!strcmp(k, "space")) lv_textarea_add_char(pw_ta, ' ');
    else if (!strcmp(k, "Join")) join();
    else {
        lv_textarea_add_text(pw_ta, k);
        if (kb_mode == 1) kb_set(0);          /* one capital, like a phone */
    }
}

static void pw_back(lv_event_t *e) { (void)e; show_wifi(UI_RIGHT); }

static void show_password(const char *ssid, bool secure)
{
    snprintf(join_ssid, sizeof join_ssid, "%s", ssid);
    join_secure = secure;
    lv_obj_t *scr = page();
    lv_obj_t *t = ui_header(scr, join_ssid, pw_back, NULL);
    lv_label_set_long_mode(t, LV_LABEL_LONG_DOT);
    lv_obj_set_width(t, 380);

    pw_ta = lv_textarea_create(scr);
    lv_textarea_set_one_line(pw_ta, true);
    lv_textarea_set_max_length(pw_ta, 64);
    lv_obj_set_scrollbar_mode(pw_ta, LV_SCROLLBAR_MODE_OFF);
    lv_textarea_set_placeholder_text(pw_ta, secure ? "Password" : "Open network");
    lv_obj_set_size(pw_ta, 432, 60);
    lv_obj_set_pos(pw_ta, 24, 86);
    lv_obj_set_style_text_font(pw_ta, f_body, 0);
    lv_obj_set_style_text_color(pw_ta, C_TEXT, 0);
    lv_obj_set_style_text_color(pw_ta, C_FAINT, LV_PART_TEXTAREA_PLACEHOLDER);
    lv_obj_set_style_bg_color(pw_ta, C_TEXT, 0);
    lv_obj_set_style_bg_opa(pw_ta, 14, 0);
    lv_obj_set_style_border_width(pw_ta, 1, 0);
    lv_obj_set_style_border_color(pw_ta, C_LINE, 0);
    lv_obj_set_style_radius(pw_ta, 18, 0);
    lv_obj_set_style_pad_hor(pw_ta, 20, 0);
    lv_obj_set_style_pad_ver(pw_ta, 14, 0);
    lv_obj_set_style_bg_color(pw_ta, C_PERI, LV_PART_CURSOR);
    lv_obj_set_style_border_color(pw_ta, C_PERI, LV_PART_CURSOR);
    lv_obj_add_state(pw_ta, LV_STATE_FOCUSED);   /* shows the cursor */

    pw_status = ui_label(scr, f_small, C_DIM, secure ? "Type the Wi-Fi password, then Join." : "");
    lv_label_set_long_mode(pw_status, LV_LABEL_LONG_DOT);
    lv_obj_set_width(pw_status, 420);
    lv_obj_set_pos(pw_status, 30, 156);

    pw_keys = lv_buttonmatrix_create(scr);
    lv_obj_set_size(pw_keys, 472, 286);
    lv_obj_set_pos(pw_keys, 4, 190);
    lv_obj_set_style_bg_opa(pw_keys, LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_width(pw_keys, 0, 0);
    lv_obj_set_style_pad_all(pw_keys, 4, 0);
    lv_obj_set_style_pad_row(pw_keys, 8, 0);
    lv_obj_set_style_pad_column(pw_keys, 6, 0);
    lv_obj_set_style_radius(pw_keys, 14, LV_PART_ITEMS);
    lv_obj_set_style_bg_color(pw_keys, C_TEXT, LV_PART_ITEMS);
    lv_obj_set_style_bg_opa(pw_keys, 22, LV_PART_ITEMS);
    lv_obj_set_style_bg_opa(pw_keys, 60, LV_PART_ITEMS | LV_STATE_PRESSED);
    lv_obj_set_style_border_width(pw_keys, 0, LV_PART_ITEMS);
    lv_obj_set_style_shadow_width(pw_keys, 0, LV_PART_ITEMS);
    lv_obj_set_style_text_font(pw_keys, f_small, LV_PART_ITEMS);
    lv_obj_set_style_text_color(pw_keys, C_TEXT, LV_PART_ITEMS);
    lv_obj_set_style_bg_color(pw_keys, C_PEACH, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_bg_opa(pw_keys, LV_OPA_COVER, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_text_color(pw_keys, C_NAVY, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_opa(pw_keys, LV_OPA_40, LV_STATE_DISABLED);
    kb_set(0);
    lv_obj_add_event_cb(pw_keys, key_pressed, LV_EVENT_VALUE_CHANGED, NULL);

    ui_load(scr, UI_LEFT);
    if (!secure) join();
}

/* ---------------------------------------------------------------- the first alarm */
static lv_obj_t *fa_h, *fa_m, *fa_days, *fa_hint;
static const char *FA_MAP[] = { "Weekdays", "Every day", "No alarm", "" };

static void finish(void)
{
    uint8_t one = 1;
    hal_settings_save("onboard", &one, 1);
#ifdef NOCTIS_NX
    noctis_onboarding_finished();
#else
    show_done();
#endif
}

static void first_alarm_next(lv_event_t *e)
{
    (void)e;
    const noctis_alarm_t *cur = noctis_alarm_at(0);
    noctis_alarm_t a = cur ? *cur : (noctis_alarm_t){ 7, 0, 10, NOCTIS_EVERY_DAY, 0, 0, 0, 1, 1, "" };
    uint32_t c = lv_buttonmatrix_get_selected_button(fa_days);
    a.hour = (uint8_t)lv_roller_get_selected(fa_h);
    a.minute = (uint8_t)lv_roller_get_selected(fa_m);
    a.days = c == 0 ? 0x3E : NOCTIS_EVERY_DAY;
    a.enabled = c != 2;
    a.label[0] = 0;
    if (noctis_alarm_save(0, &a) < 0) {
        lv_label_set_text(fa_hint, "Could not confirm the alarm. Try again.");
        return;
    }
    if (calendar_step_wanted()) show_calendar(UI_LEFT);
    else finish();
}

static void first_alarm_back(lv_event_t *e) { (void)e; show_personality(UI_RIGHT); }

static void show_first_alarm(ui_anim_t anim)
{
    lv_obj_t *scr = page();
    const noctis_alarm_t *a = noctis_alarm_at(0);
    dots(scr, ST_ALARM);
    title(scr, SETUP_TITLE("When should I wake you?", "Your alarm"), 52);
    fa_hint = wrap(scr, f_small, C_DIM, "Your alarm uses sound. Change the tone in Settings.", 102, false);
    ui_time_wheels(scr, 132, 160, a ? a->hour : 7, a ? a->minute : 0, &fa_h, &fa_m);
    int sel = !a || !a->enabled ? 2 : a->days == 0x3E ? 0 : 1;
    if (!a) sel = 0;
    fa_days = ui_segmented(scr, FA_MAP, sel, 408);
    lv_obj_set_pos(fa_days, 36, 312);
    lv_obj_t *back = ui_button(scr, "Back", first_alarm_back, NULL);
    lv_obj_set_size(back, 140, 60);
    lv_obj_set_pos(back, 36, 396);
    lv_obj_t *go = ui_button_main(scr, "Continue", first_alarm_next, NULL);
    lv_obj_set_size(go, 258, 60);
    lv_obj_set_pos(go, 186, 396);
    ui_load(scr, anim);
    hal_backlight(100);
}

/* ---------------------------------------------------------------- all set */
static void done_close(lv_event_t *e)
{
    (void)e;
    uint8_t one = 1;
    hal_settings_save("onboard", &one, 1);
    noctis_go_home();
}

static void show_done(void)
{
    lv_obj_t *scr = page();
    if (!from_menu) dots(scr, ST_DONE);
    face_create(&face, scr);
    face_alive = true;
    lv_obj_align(face.root, LV_ALIGN_TOP_MID, 0, -6);
    face_set_happy(&face, true);
    lv_obj_t *t = ui_label(scr, f_h2, C_TEXT, "All set");
    lv_obj_align(t, LV_ALIGN_TOP_MID, 0, 262);
    bool online = hal_wifi_status() == 2 || hal_wifi_join_result() == 1;
    wrap(scr, f_small, C_DIM,
         !has_wifi() ? "Tap my face to see the time. Swipe up for the menu and your alarm."
         : online    ? "Say \"Hey Willow\" or double-tap my face to talk. Swipe up for the menu."
                     : "You can connect to Wi-Fi later from the menu. Swipe up for the menu.",
         316, true);
    bottom_button(scr, "Start", done_close);
    ui_load(scr, UI_LEFT);
}

/* ---------------------------------------------------------------- QR code (the assistant shows links) */
/* The QR encoder is nayuki's qrcodegen: LVGL's copy in the simulator, and on the board the copy
 * that comes with the emoji library (LVGL's own QR widget would clash with it). Declared here so
 * both work. Versions up to 10 are enough for a link of ~150 characters. */
#if LV_USE_QRCODE || defined(CONFIG_BOARD_TYPE_NOCTIS)
#define QR_HAVE 1
#define QR_VER_MAX 10
#define QR_BUF ((((QR_VER_MAX * 4 + 17) * (QR_VER_MAX * 4 + 17) + 7) / 8) + 1)
bool qrcodegen_encodeText(const char *text, uint8_t temp[], uint8_t qr[], int ecl, int min_ver, int max_ver, int mask, bool boost_ecl);
int qrcodegen_getSize(const uint8_t qr[]);
bool qrcodegen_getModule(const uint8_t qr[], int x, int y);
static uint8_t qr_code[QR_BUF];

static void qr_draw(lv_event_t *e)
{
    lv_obj_t *obj = lv_event_get_target(e);
    lv_layer_t *layer = lv_event_get_layer(e);
    int n = qrcodegen_getSize(qr_code);
    lv_area_t a;
    lv_obj_get_coords(obj, &a);
    int px = lv_area_get_width(&a) / (n + 2);           /* one module of quiet zone each side */
    int x0 = a.x1 + (lv_area_get_width(&a) - px * n) / 2, y0 = a.y1 + (lv_area_get_height(&a) - px * n) / 2;
    lv_draw_rect_dsc_t d;
    lv_draw_rect_dsc_init(&d);
    d.bg_color = C_NAVY;
    for (int y = 0; y < n; y++)
        for (int x = 0; x < n; x++) {
            if (!qrcodegen_getModule(qr_code, x, y)) continue;
            int run = 1;                                  /* one rectangle per horizontal run */
            while (x + run < n && qrcodegen_getModule(qr_code, x + run, y)) run++;
            lv_area_t r = { x0 + x * px, y0 + y * px, x0 + (x + run) * px - 1, y0 + (y + 1) * px - 1 };
            lv_draw_rect(layer, &d, &r);
            x += run - 1;
        }
}
#endif

static void qr_done(lv_event_t *e) { (void)e; noctis_go_home(); }

void noctis_show_qr(const char *url, const char *caption)
{
    from_menu = false;
    noctis_view_other();
    lv_obj_t *scr = page();
    bool shown = false;
#ifdef QR_HAVE
    static uint8_t temp[QR_BUF];
    if (qrcodegen_encodeText(url, temp, qr_code, 0 /* low ECC */, 1, QR_VER_MAX, -1 /* auto mask */, true)) {
        lv_obj_t *box = lv_obj_create(scr);
        ui_plain(box);
        lv_obj_set_size(box, 252, 252);
        lv_obj_set_style_radius(box, 24, 0);
        lv_obj_set_style_bg_color(box, C_TEXT, 0);
        lv_obj_set_style_bg_opa(box, LV_OPA_COVER, 0);
        lv_obj_align(box, LV_ALIGN_TOP_MID, 0, 30);
        lv_obj_add_event_cb(box, qr_draw, LV_EVENT_DRAW_MAIN, NULL);
        wrap(scr, f_small, C_DIM, caption && caption[0] ? caption : "Scan with your phone's camera.", 300, true);
        shown = true;
    }
#endif
    if (!shown) {
        wrap(scr, f_small, C_TEXT, url, 120, true);
        wrap(scr, f_small, C_DIM, caption && caption[0] ? caption : "Open this link on your phone.", 300, true);
    }
    bottom_button(scr, "Done", qr_done);
    ui_load(scr, UI_UP);
    hal_backlight(100);
}

/* ---------------------------------------------------------------- Google Calendar */
/* The setup's last step (when online) and Settings > Google Calendar. Not linked: a QR code with the connect link
 * from the NOCTIS bridge, and the page notices by itself when the phone has finished. Linked: which Google account,
 * and (in Settings) Disconnect, which asks twice. */
static lv_obj_t *cal_scr, *cal_box, *cal_head, *cal_note, *cal_go, *cal_off;
static char cal_url[200];
static lv_timer_t *cal_timer;
static uint32_t cal_t0, cal_armed_t, cal_unlink_t;   /* page opened; Disconnect tapped once; Disconnect confirmed */
static int cal_shown;                                /* what the page shows (CAL_...) */

enum { CAL_WAIT = -1, CAL_QR, CAL_LINKED, CAL_AWAY, CAL_UNLINKING };

static bool calendar_step_wanted(void) { return hal_wifi_status() == 2; }

static void cal_finish(lv_event_t *e) { (void)e; if (from_menu) noctis_go_menu(); else finish(); }
static void cal_back(lv_event_t *e) { (void)e; if (from_menu) noctis_go_menu(); else show_first_alarm(UI_RIGHT); }

static void cal_stop(lv_event_t *e)
{
    if (lv_event_get_target(e) != cal_scr) return;     /* an older calendar page going away */
    if (cal_timer) lv_timer_delete(cal_timer);
    cal_timer = NULL;
    cal_scr = NULL;
    hal_calendar_watch(false);
}

static void cal_off_label(const char *txt, lv_color_t c)
{
    lv_obj_t *l = lv_obj_get_child(cal_off, 0);
    lv_label_set_text(l, txt);
    lv_obj_set_style_text_color(l, c, 0);
}

static void cal_view(int v, const char *note)
{
    cal_shown = v;
    bool qr = v == CAL_QR, linked = v == CAL_LINKED;
    if (qr) lv_obj_remove_flag(cal_box, LV_OBJ_FLAG_HIDDEN);
    else lv_obj_add_flag(cal_box, LV_OBJ_FLAG_HIDDEN);
    if (linked) lv_obj_remove_flag(cal_head, LV_OBJ_FLAG_HIDDEN);
    else lv_obj_add_flag(cal_head, LV_OBJ_FLAG_HIDDEN);
    char b[200];
    if (!note) {
        const char *who = hal_calendar_account();
        if (linked && who[0]) snprintf(b, sizeof b, "Linked to %s.\nI can see what's coming up, and change it when you ask.", who);
        else if (linked) snprintf(b, sizeof b, "I can see what's coming up, and change it when you ask.");
        else if (qr) snprintf(b, sizeof b, "Scan with your phone and sign in to Google.");
        else if (v == CAL_AWAY) snprintf(b, sizeof b, "I can't reach the NOCTIS server right now. You can link your calendar later: swipe up, then More.");
        else if (v == CAL_UNLINKING) snprintf(b, sizeof b, "Disconnecting...");
        else snprintf(b, sizeof b, "Getting a link...");
        note = b;
    }
    lv_label_set_text(cal_note, note);
    lv_obj_set_style_text_color(cal_note, linked ? C_TEXT : C_DIM, 0);
    lv_obj_set_y(cal_note, qr ? (from_menu ? 356 : 344) : linked ? 236 : 200);
    if (cal_go) lv_label_set_text(lv_obj_get_child(cal_go, 0), linked ? "Continue" : "Skip");
    if (cal_off) {
        if (linked) lv_obj_remove_flag(cal_off, LV_OBJ_FLAG_HIDDEN);
        else lv_obj_add_flag(cal_off, LV_OBJ_FLAG_HIDDEN);
        cal_armed_t = 0;
        cal_off_label("Disconnect", C_TEXT);
    }
}

static void cal_disconnect(lv_event_t *e)
{
    (void)e;
    if (!cal_armed_t) {                                  /* first tap: make sure */
        cal_armed_t = lv_tick_get() | 1;
        cal_off_label("Tap again to disconnect", C_PEACH);
        return;
    }
    hal_calendar_disconnect();
    cal_unlink_t = lv_tick_get() | 1;
    cal_view(CAL_UNLINKING, NULL);
}

static void cal_tick(lv_timer_t *t)
{
    (void)t;
    if (!cal_scr) return;
    if (cal_armed_t && lv_tick_elaps(cal_armed_t) > 4000) { cal_armed_t = 0; cal_off_label("Disconnect", C_TEXT); }
    char u[sizeof cal_url];
    int st = hal_calendar_link(u, sizeof u);
    if (cal_unlink_t) {                                  /* waiting for the bridge to unlink it */
        if (st == 1 && lv_tick_elaps(cal_unlink_t) < 40000) return;
        cal_unlink_t = 0;
        if (st == 1) {
            cal_view(CAL_LINKED, "I couldn't reach the NOCTIS server, so it's still linked. Try again later.");
            return;
        }
        cal_url[0] = 0;
    }
    if (st == 1) { if (cal_shown != CAL_LINKED) cal_view(CAL_LINKED, NULL); return; }
    if (st == 0 && u[0]) {
#ifdef QR_HAVE
        if (strcmp(u, cal_url)) {                        /* a (new) link: draw its QR code */
            static uint8_t temp[QR_BUF];
            if (qrcodegen_encodeText(u, temp, qr_code, 0, 1, QR_VER_MAX, -1, true)) {
                snprintf(cal_url, sizeof cal_url, "%s", u);
                lv_obj_invalidate(cal_box);
                cal_view(CAL_QR, NULL);
            }
        } else if (cal_shown != CAL_QR) {
            cal_view(CAL_QR, NULL);
        }
#else
        if (cal_shown != CAL_WAIT) cal_view(CAL_WAIT, u);
#endif
        return;
    }
    int v = lv_tick_elaps(cal_t0) > 25000 ? CAL_AWAY : CAL_WAIT;   /* no link from the bridge (yet) */
    if (cal_shown != v) cal_view(v, NULL);
}

static void show_calendar(ui_anim_t anim)
{
    lv_obj_t *scr = page();
    cal_scr = scr;
    cal_url[0] = 0;
    cal_go = cal_off = NULL;
    cal_unlink_t = cal_armed_t = 0;
    cal_t0 = lv_tick_get();
    if (from_menu) {
        ui_header(scr, "Google Calendar", cal_back, NULL);
        wrap(scr, f_small, C_DIM, "Your events on the clock, and I can add or change them when you ask.", 92, false);
    } else {
        dots(scr, ST_CALENDAR);
        title(scr, SETUP_TITLE("Can I see your calendar?", "Google Calendar"), 52);
        wrap(scr, f_small, C_DIM, "Then I can tell you what's coming up.", 102, false);
    }
    cal_box = lv_obj_create(scr);
    ui_plain(cal_box);
    lv_obj_set_size(cal_box, 196, 196);
    lv_obj_set_style_radius(cal_box, 20, 0);
    lv_obj_set_style_bg_color(cal_box, C_TEXT, 0);
    lv_obj_set_style_bg_opa(cal_box, LV_OPA_COVER, 0);
    lv_obj_align(cal_box, LV_ALIGN_TOP_MID, 0, from_menu ? 150 : 136);
#ifdef QR_HAVE
    lv_obj_add_event_cb(cal_box, qr_draw, LV_EVENT_DRAW_MAIN, NULL);
#endif
    cal_head = ui_label(scr, f_h2, C_TEXT, "Connected");
    lv_obj_align(cal_head, LV_ALIGN_TOP_MID, 0, 176);
    cal_note = wrap(scr, f_small, C_DIM, "", 344, true);
    if (from_menu) {
        cal_off = ui_button(scr, "Disconnect", cal_disconnect, NULL);
        lv_obj_set_width(cal_off, 408);
        lv_obj_set_pos(cal_off, 36, 396);
    } else {
        lv_obj_t *back = ui_button(scr, "Back", cal_back, NULL);
        lv_obj_set_size(back, 140, 60);
        lv_obj_set_pos(back, 36, 396);
        cal_go = ui_button_main(scr, "Skip", cal_finish, NULL);
        lv_obj_set_size(cal_go, 258, 60);
        lv_obj_set_pos(cal_go, 186, 396);
    }
    cal_view(CAL_WAIT, NULL);
    lv_obj_add_event_cb(scr, cal_stop, LV_EVENT_DELETE, NULL);
    hal_calendar_watch(true);
    if (cal_timer) lv_timer_delete(cal_timer);
    cal_timer = lv_timer_create(cal_tick, 500, NULL);
    cal_tick(NULL);
    ui_load(scr, anim);
    hal_backlight(100);
}

void noctis_calendar_settings(void)
{
    from_menu = true;
    show_calendar(UI_LEFT);
}

/* ---------------------------------------------------------------- entry points */
bool noctis_onboarding_needed(void)
{
    uint8_t v = 0;
    return !hal_settings_load("onboard", &v, 1) || v != 1;
}

void noctis_onboarding_start(void) { show_welcome(); }

/* after NOCTIS's own welcome (the NOCTIS UI): the setup steps */
void noctis_onboarding_begin(void)
{
    from_menu = false;
    if (has_wifi()) show_wifi(UI_UP);
    else show_personality(UI_UP);
}

void noctis_wifi_settings(void)
{
    from_menu = true;
    show_wifi(UI_LEFT);
}

void noctis_onboarding_show(int step)
{
    from_menu = false;
    switch (step) {
    case 0: show_welcome(); break;
    case 1: show_personality(UI_CUT); break;
    case 2: from_menu = true; show_personality(UI_CUT); break;   /* More > Personality */
    case 3: show_wifi(UI_CUT); break;
    case 4: show_password("Home Wi-Fi", true); lv_textarea_set_text(pw_ta, "sleepw"); break;
    case 5: show_done(); break;
    case 7: show_first_alarm(UI_CUT); break;
    case 8: show_calendar(UI_CUT); break;
    case 9: noctis_calendar_settings(); break;
    default: noctis_show_qr("https://connect.composio.dev/link/lk_example123", "Scan to connect Google Calendar."); break;
    }
}
