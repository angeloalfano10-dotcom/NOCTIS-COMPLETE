#include "nx_os.h"
#include "nx_eyes.h"
#include "nx_theme.h"
#include "nx_fast.h"
#include "nx_snooze.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

/* ============================================================ NOCTIS OS 2.0
 * Zero-Menu Apple StandBy / watchOS Ambient Architecture — Locked 60.0 FPS
 *   - Home (M_IDLE / M_SLEEP): 100% pure living eyes on #000000 (zero UI chrome)
 *   - Single Tap on Eyes (M_CLOCK): 3-second Glance Cycle (Time -> Calendar -> Weather -> Time -> Pure Eyes)
 *   - Swipe Down (M_CONTROLS): iOS Control Center (2 giant vertical pill sliders + 4 icon toggles)
 *   - Swipe Up (M_CARDS): alarm picker
 *   - Hold on Eyes (M_VOICE): Zero-lag 3-state 60 FPS voice choreography (Listening -> Thinking -> Speaking)
 *   - Alarm Ringing (M_ALARM): Huge top Snooze + safer 1.2s Hold-to-Stop progress bar
 * ============================================================ */

#ifdef ESP_PLATFORM
#include "esp_heap_caps.h"
static void *nx_big(size_t n) { void *p = heap_caps_calloc(1, n, MALLOC_CAP_SPIRAM); return p ? p : calloc(1, n); }
#else
static void *nx_big(size_t n) { return calloc(1, n); }
#endif

#define W 480
#define CX 240
#define DAWN_Y (W * 90 / 255)
#define GLANCE_STEP_MS 3000u
#define STOP_HOLD_MS   1200u

typedef enum {
  M_BOOT, M_IDLE, M_SLEEP, M_CLOCK, M_CONTROLS, M_CARDS, M_HUB, M_POMO, M_WEATHER, M_STOPWATCH, M_EMO, M_VOICE, M_ALARM, M_BRIEF, M_PAIR, M_WIFI, M_HELLO
} mode_t_;
static const char *MODE_NAME[] = {
  "boot", "idle", "sleep", "clock", "controls", "cards", "hub", "pomo", "weather", "stopwatch", "emo", "voice", "alarm", "brief", "pair", "wifi", "hello"
};

typedef struct { float t; bool valid; char cond[20]; float hi, lo; } weather_t;
typedef struct { bool valid; float t, h; } room_t;

typedef struct {
  nx_settings cfg; nx_hal hal; bool ready;
  mode_t_ m; bool manual_sleep, stay_awake; nx_snooze snooze; int64_t fired_min;
  uint32_t flow, last_touch, last_tick_ms, last_sec;
  int glance_seq[4], glance_n, glance_i;
  uint32_t glance_t0;
  int brief_i, brief_n, brief_kind[4];
  bool opening, alarm_ready, listening, speaking, thinking, follow;
  bool night_red, quiet;
  int last_bri_detent, last_vol_detent;
  nx_phase last_phase;
  const nx_colors *col; nx_theme_id theme; bool col_red;
  weather_t wx; room_t room; nx_event ev[8]; int nev; int snore_min; nx_brief over; time_t sleep_start; bool ble, wifi;
  int eye_key; lv_color_t eye_col;
  char pair_code[16];
  char qa_q[240], qa_a[640], qa_say[640];
  uint32_t save_due;
  float bl_cur; int bl_set;
  int last_min;
} nx_state_t;

static nx_state_t *S_p;
#define S (*S_p)
static nx_eyes *E_p;
#define E (*E_p)
static float dawn_pre;
static bool paused, swiped;
static nx_sp island_a, abar_y, dawn_a, edge_a, vq_a, va_a, brief_a, glance_a, show_t, show_d;

/* ============================================================ scheduler */
enum {
  EV_NONE, EV_BOOT_OPEN, EV_BOOT_BLINK, EV_BOOT_END, EV_BOOT_LOOK,
  EV_ALARM_TIME, EV_BRIEF_SAY, EV_BRIEF_ADV, EV_BRIEF_NEXT,
  EV_LID_B, EV_VOICE_THINK, EV_VOICE_ANSWER, EV_VOICE_END,
  EV_TOAST_OFF, EV_STIR_CLOSE, EV_CL_OPEN, EV_WF_SCAN_TIMEOUT, EV_WF_JOIN_TIMEOUT,
  EV_N_GRUMP, EV_N_DOZE, EV_N_CALM, EV_N_BEH, EV_N_GROGGY, EV_H_BEH,
  EV_H_STIR, EV_H_DOZE, EV_H_WAKE, EV_H_LOOK, EV_H_NOTICE, EV_H_TALK, EV_H_TYPE, EV_H_LINE2, EV_H_BUTTON, EV_H_GO, EV_H_REST
};
typedef struct { uint32_t due, tok; int ev, arg; bool used; } job_t;
static job_t *jobs;

static void after_t(uint32_t ms, int ev, int arg, uint32_t tok) {
  for (int i = 0; i < 32; i++) if (!jobs[i].used) { jobs[i] = (job_t){lv_tick_get() + ms, tok, ev, arg, true}; return; }
}
static void after(uint32_t ms, int ev, int arg) { after_t(ms, ev, arg, S.flow); }
static void after_any(uint32_t ms, int ev, int arg) { after_t(ms, ev, arg, 0xFFFFFFFFu); }
static void handle_job(int ev, int arg);

/* ============================================================ ui objects */
static lv_obj_t *scr, *touch, *dawn, *vglow;
typedef struct { lv_obj_t *halo, *body, *arc, *lt, *lb; } eye_o;
static eye_o EO[2];
static lv_obj_t *lbl_vq, *lbl_va;
static uint32_t voice_move_next;
static uint16_t *vglow_buf; static lv_image_dsc_t vglow_dsc; static uint32_t vglow_key = 0xFFFFFFFFu;
#define VGLOW_H 128
#define VGLOW_Y (W - VGLOW_H)
static lv_obj_t *lbl_sleep_time;

/* Glance Cycle (Tap on Pure Eyes -> Time -> Cal -> Wx -> Time -> Pure Eyes) */
static lv_obj_t *glance_root;
static lv_obj_t *gl_time_box, *gl_time_lbl, *gl_hh_lbl, *gl_mm_lbl, *gl_time_pill, *gl_time_pill_lbl;
static lv_obj_t *gl_cal_box, *gl_cal_bar, *gl_cal_kicker, *gl_cal_title, *gl_cal_sub;
static lv_obj_t *gl_wx_box, *gl_wx_orb, *gl_wx_temp, *gl_wx_meta;
static lv_obj_t *gl_seg[4], *gl_segf[4];

/* Control Center (Swipe Down — Apple iOS vertical pill sliders + 4 high-utility toggles + aurora glow) */
static lv_obj_t *controls, *cc_grab, *cc_meta_lbl;
static lv_obj_t *cc_bri_sl, *cc_bri_val, *cc_vol_sl, *cc_vol_val;
static nx_icon ic_cc_sun, ic_cc_vol;
static lv_obj_t *cc_tile[4], *cc_tile_lbl[4];
static nx_icon ic_cc_night, ic_cc_pomo, ic_cc_alarm, ic_cc_wifi;

/* NOCTIS Hub: upcoming-first Alarms List (swipe UP) + minimalist right chevron -> Bento Hub */
#define AL_LIST_MAX 8
static lv_obj_t *cards_root, *cd_grab, *al_scroll, *al_empty_card, *al_hub_btn, *al_add_btn, *al_nap_btn;
static lv_obj_t *al_row[AL_LIST_MAX], *al_row_time[AL_LIST_MAX], *al_row_badge[AL_LIST_MAX], *al_row_meta[AL_LIST_MAX], *al_row_sw[AL_LIST_MAX];
static int al_row_slot[AL_LIST_MAX];
static nx_icon ic_al_arrow_r, ic_al_plus;

/* Alarm Ringing (Huge top Snooze + Hold 1.2s to Stop) */
static lv_obj_t *alarm_root, *al_ring_lbl, *al_ring_time, *btn_snooze, *btn_snooze_lbl;
static lv_obj_t *btn_stop, *btn_stop_fill, *btn_stop_lbl;
static bool stop_holding;
static uint32_t stop_hold_t0;

/* Morning Briefing, Boot, Island Toast, Pair QR, Wi-Fi, Hello */
typedef struct { lv_obj_t *lab, *big, *t1, *t2; nx_icon ic; bool has_icon; } card_t;
/* Morning briefing (editorial story experience with lush sunrise aurora + frosted glass cards) */
static lv_obj_t *brief_root, *b_hello, *b_date, *b_sum_card, *b_sum_lbl, *b_hint_lbl;
static lv_obj_t *b_wx_card, *b_wx_icon, *b_wx_city, *b_wx_temp, *b_wx_cond, *b_wx_hi_card, *b_wx_hi, *b_wx_lo_card, *b_wx_lo;
static lv_obj_t *b_ev_card, *b_ev_eyebrow, *b_ev_time, *b_ev_title, *b_ev_eta, *b_ev_next_card, *b_ev_next_lbl;
static lv_obj_t *b_rm_card, *b_rm_eyebrow, *b_rm_pct, *b_rm_sub, *b_rm_bar, *b_rm_note_card, *b_rm_note_lbl;
static nx_icon ic_b_cal, ic_b_bed;
static lv_obj_t *segs[4], *segf[4];
static lv_obj_t *boot_word;
static lv_obj_t *island, *island_circ, *island_txt; static nx_icon ic_island;
static lv_obj_t *pair_root, *pair_card, *pair_qr, *pair_code_lbl, *pair_title, *pair_cap, *pair_wifi_btn;

enum { WF_LIST, WF_PASS, WF_BUSY };
static lv_obj_t *wf_root, *wf_title, *wf_back_l, *wf_act_l, *wf_scroll, *wf_hint, *wf_prog, *wf_ta, *wf_eye_l, *wf_kb, *wf_err;
static lv_obj_t *wf_row[NX_WIFI_MAX_AP], *wf_row_name[NX_WIFI_MAX_AP], *wf_row_open[NX_WIFI_MAX_AP], *wf_row_bar[NX_WIFI_MAX_AP][4];
static nx_ap wf_ap[NX_WIFI_MAX_AP]; static int wf_n, wf_stage; static bool wf_scanning, wf_show_pw, wf_secure, wf_wifi_seen;
static uint32_t wf_busy_t0;
static mode_t_ wf_from = M_CONTROLS; static int wf_scan_id, wf_join_id;
static char wf_ssid[33], wf_pass[65];

static lv_obj_t *h_title, *h_text, *h_btn, *h_btn_l;
static nx_sp h_title_a, h_text_a, h_btn_a;
static char h_line[200]; static int h_typed; static bool h_bye, h_want_btn;

/* ============================================================ profiler */
#if defined(ESP_PLATFORM) && NX_OS_PROF
#include "esp_timer.h"
volatile uint32_t nx_os_prof_us[10]; static int64_t prof_t;
#define PROF_MARK(i) do { int64_t _t = esp_timer_get_time(); nx_os_prof_us[i] += (uint32_t)(_t - prof_t); prof_t = _t; } while (0)
#define PROF_ADD(i, t0) (nx_os_prof_us[i] += (uint32_t)(esp_timer_get_time() - (t0)))
#define PROF_NOW() esp_timer_get_time()
#else
#define PROF_MARK(i) do {} while (0)
#define PROF_ADD(i, t0) ((void)(t0))
#define PROF_NOW() 0
#endif

/* ============================================================ zero-redundant-redraw helpers */
static float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
static lv_obj_t *mk(lv_obj_t *p) { lv_obj_t *o = lv_obj_create(p); lv_obj_remove_style_all(o); lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE); return o; }
static lv_obj_t *mklabel(lv_obj_t *p, int weight, int px, lv_color_t c) {
  lv_obj_t *l = lv_label_create(p); lv_label_set_text(l, ""); lv_obj_set_style_text_font(l, nx_font(weight, px), 0); lv_obj_set_style_text_color(l, c, 0);
  lv_obj_set_style_text_align(l, LV_TEXT_ALIGN_CENTER, 0); lv_label_set_long_mode(l, LV_LABEL_LONG_CLIP); lv_obj_remove_flag(l, LV_OBJ_FLAG_CLICKABLE); return l;
}
static inline void pos_if(lv_obj_t *o, int x, int y) { if (lv_obj_get_x(o) != x || lv_obj_get_y(o) != y) lv_obj_set_pos(o, x, y); }
static inline void size_if(lv_obj_t *o, int w, int h) { if (lv_obj_get_width(o) != w || lv_obj_get_height(o) != h) lv_obj_set_size(o, w, h); }
static inline void hidden(lv_obj_t *o, bool h) {
  if (!o) return;
  bool is = lv_obj_has_flag(o, LV_OBJ_FLAG_HIDDEN);
  if (h && !is) lv_obj_add_flag(o, LV_OBJ_FLAG_HIDDEN);
  else if (!h && is) lv_obj_remove_flag(o, LV_OBJ_FLAG_HIDDEN);
}
static inline void apply_bg_color(lv_obj_t *o, lv_color_t c) { if (!lv_color_eq(lv_obj_get_style_bg_color(o, 0), c)) lv_obj_set_style_bg_color(o, c, 0); }
static inline void apply_bg_opa(lv_obj_t *o, lv_opa_t a) { if (lv_obj_get_style_bg_opa(o, 0) != a) lv_obj_set_style_bg_opa(o, a, 0); }
static inline void apply_text_color(lv_obj_t *o, lv_color_t c) { if (!lv_color_eq(lv_obj_get_style_text_color(o, 0), c)) lv_obj_set_style_text_color(o, c, 0); }
static inline void apply_text_opa(lv_obj_t *o, lv_opa_t a) { if (lv_obj_get_style_text_opa(o, 0) != a) lv_obj_set_style_text_opa(o, a, 0); }
static inline void apply_opa(lv_obj_t *o, lv_opa_t a) { if (lv_obj_get_style_opa(o, 0) != a) lv_obj_set_style_opa(o, a, 0); }
static inline void apply_border_color(lv_obj_t *o, lv_color_t c) { if (!lv_color_eq(lv_obj_get_style_border_color(o, 0), c)) lv_obj_set_style_border_color(o, c, 0); }
static inline void txt_opa(lv_obj_t *l, float a) { apply_text_opa(l, (lv_opa_t)(clampf(a, 0, 1) * 255)); }
static inline void set_text(lv_obj_t *l, const char *s) { if (l && strcmp(lv_label_get_text(l), s)) lv_label_set_text(l, s); }
static lv_color_t mix_snap(lv_color_t cur, lv_color_t tgt, float a) {
  lv_color_t n = nx_mix(cur, tgt, a);
  if (abs((int)n.red - (int)tgt.red) <= 2 && abs((int)n.green - (int)tgt.green) <= 2 && abs((int)n.blue - (int)tgt.blue) <= 2) return tgt;
  return n;
}
static void ellipse(lv_obj_t *o, float cx, float cy, float w, float h) {
  int x0 = (int)floorf(cx - w * .5f + .5f), x1 = (int)floorf(cx + w * .5f + .5f);
  int y0 = (int)floorf(cy - h * .5f + .5f), y1 = (int)floorf(cy + h * .5f + .5f);
  int iw = x1 - x0, ih = y1 - y0;
  if (iw < 2) { iw = 2; x0 = (int)floorf(cx - 1.f + .5f); }
  if (ih < 2) { ih = 2; y0 = (int)floorf(cy - 1.f + .5f); }
  size_if(o, iw, ih); pos_if(o, x0, y0);
}
static void place(lv_obj_t *l, int x, int w, int cy) {
  const lv_font_t *f = lv_obj_get_style_text_font(l, 0);
  int h = lv_font_get_line_height(f);
  size_if(l, w, h); pos_if(l, x, cy - h / 2);
}
static void fit_text(lv_obj_t *l, const char *s, int w, int h, int weight, const int *sizes, int n) {
  lv_point_t sz;
  for (int i = 0; i < n; i++) {
    const lv_font_t *f = nx_font(weight, sizes[i]);
    lv_text_get_size(&sz, s, f, 0, 4, w, LV_TEXT_FLAG_NONE);
    if (sz.y <= h || i == n - 1) { lv_obj_set_style_text_font(l, f, 0); break; }
  }
  set_text(l, s);
}
static void set_va(const char *s) { static const int SZ[] = {24, 21, 18}; fit_text(lbl_va, s, 396, 132, NX_W_SEMIBOLD, SZ, 3); }
static void set_vq(const char *s) { static const int SZ[] = {19, 17}; fit_text(lbl_vq, s, 384, 104, NX_W_MEDIUM, SZ, 2); }
static void tile_style(lv_obj_t *o, int rad) {
  const nx_colors *k = S.col;
  lv_obj_set_style_radius(o, rad, 0);
  lv_obj_set_style_bg_color(o, k->tile, 0); lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(o, k->surface2, LV_STATE_PRESSED);
  lv_obj_set_style_border_width(o, 1, 0); lv_obj_set_style_border_color(o, k->border, 0); lv_obj_set_style_border_opa(o, LV_OPA_70, 0);
  lv_obj_add_flag(o, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(o, LV_OBJ_FLAG_SCROLLABLE);
}

/* Forward declarations */
static void on_touch(lv_event_t *e);
static void on_ctl(lv_event_t *e);
static void on_wifi(lv_event_t *e);
static void on_card_event(lv_event_t *e);
static void on_stop_btn(lv_event_t *e);
static void render(float dt, uint32_t now);
static void update_texts(void);
static void ctl_refresh(void);
static void cards_refresh(void);
static void glance_fill(void);
static void toast(const char *msg, nx_icon_kind ic);
static void go_rest(void);
static void go_idle(void);
static void go_sleep(void);
static void open_controls(void);
static void open_cards(void);
static lv_obj_t *hub_root, *pomo_root, *wx_root, *sw_root;
static void open_hub(void);
static lv_obj_t *emo_root, *emo_cd_lbl;
static bool emo_playing, emo_cd_on, emo_single_shot;
static void build_emo(void);
static void open_emo(void);
static void emo_tick(uint32_t now);
static void emo_stop_to_studio(void);
static void open_pomo(void);
static void open_weather(void);
static void open_stopwatch(void);
static void open_wifi(mode_t_ from);
static void sync_sheet_aurora(void);
static lv_obj_t *attach_aurora(lv_obj_t *parent, int slot);
static void aurora_render(lv_color_t c1, lv_color_t c2, float intensity);
static void aurora_step(float dt, uint32_t now);
static void fx_build(void);
static void fx_step_and_render(float dt, uint32_t now, const nx_eye_draw eyes[2], bool active_idle);
static void fx_start_rare(int id, uint32_t now);
static int fx_wx_override = -1;
static int fx_rare_id;
static float fx_shades_y = -110.f;
static uint32_t fx_sad_t0;
static bool fx_shades_landed;
static bool aurora_animating(void);
static void pomo_tick(uint32_t now);
static void sw_tick(uint32_t now);
static bool wx_is_cool(void);
static void build_hub(void);
static void build_pomo(void);
static void build_weather(void);
static void build_stopwatch(void);
static void hub_refresh(void);
static void pomo_refresh(void);
static void wx_refresh(void);
static void sw_refresh(void);
static bool pomo_running, sw_running;
static uint32_t pomo_rem_ms;
static int pomo_phase;
static void pomo_fmt_short(char *out, size_t n, uint32_t ms);
static lv_color_t pomo_accent(void);
#ifdef ESP_PLATFORM
extern bool nx_display_sliding(void);
#else
static bool nx_display_sliding(void) { return false; }
#endif

static const nx_colors *active_palette(void) { return nx_colors_for(S.cfg.theme); }
static float rnd(float a, float b) { return nx_eyes_rand(&E, a, b); }
static uint32_t J(uint32_t ms) { return (uint32_t)(ms * rnd(.8f, 1.25f)); }
static int pick_not(int n, int *last) { int v = (int)rnd(0, (float)n - .001f); if (n > 1 && v == *last) v = (v + 1 + (int)rnd(0, (float)n - 1.001f)) % n; *last = v; return v; }
#ifdef ESP_PLATFORM
#include "esp_random.h"
static uint32_t hw_seed(void) { return esp_random(); }
#else
static uint32_t hw_seed(void) { return 0; }
#endif
static void haptic(uint16_t ms) { if (!S.quiet && S.hal.haptic) S.hal.haptic(ms); }
static void tick_snd(void) { if (!S.quiet && S.cfg.sound && S.hal.tick_sound) S.hal.tick_sound(); }
static void save_soon(void) { S.save_due = lv_tick_get() + 1500; if (!S.save_due) S.save_due = 1; }
static time_t now_epoch(void) { return (time_t)(S.hal.epoch_ms() / 1000); }
static void now_tm(struct tm *t) { time_t e = now_epoch(); localtime_r(&e, t); }
static nx_phase phase_at(const struct tm *t) {
  if (!S.hal.wake_min) return nx_phase_of(&S.cfg, t, S.manual_sleep);
  nx_settings c = S.cfg; int w = S.hal.wake_min(); c.alarm_on = true; c.alarm_h = (uint8_t)(w / 60); c.alarm_m = (uint8_t)(w % 60);
  return nx_phase_of(&c, t, S.manual_sleep);
}
static nx_phase cur_phase(void) { struct tm t; now_tm(&t); return phase_at(&t); }

/* ============================================================ dawn glow (dithered) */
static const uint8_t BAYER8[8][8] = {
  {0, 32, 8, 40, 2, 34, 10, 42}, {48, 16, 56, 24, 50, 18, 58, 26}, {12, 44, 4, 36, 14, 46, 6, 38}, {60, 28, 52, 20, 62, 30, 54, 22},
  {3, 35, 11, 43, 1, 33, 9, 41}, {51, 19, 59, 27, 49, 17, 57, 25}, {15, 47, 7, 39, 13, 45, 5, 37}, {63, 31, 55, 23, 61, 29, 53, 21}};
void lv_image_cache_drop(const void *src);
static uint16_t *dawn_buf; static lv_image_dsc_t dawn_dsc; static uint32_t dawn_key = 0xFFFFFFFF;
static void dawn_render(lv_color_t top, lv_color_t bot) {
  uint32_t key = ((uint32_t)(top.red >> 3) << 20) ^ ((uint32_t)(top.green >> 3) << 15) ^ ((uint32_t)(top.blue >> 3) << 10)
               ^ ((uint32_t)(bot.red >> 3) << 5) ^ ((uint32_t)(bot.green >> 3) * 17u) ^ (bot.blue >> 3);
  if (key == dawn_key && dawn_buf) return;
  int h = W - DAWN_Y;
  if (!dawn_buf) { dawn_buf = nx_big((size_t)W * h * 2); if (!dawn_buf) return;
    dawn_dsc.header.magic = LV_IMAGE_HEADER_MAGIC; dawn_dsc.header.cf = LV_COLOR_FORMAT_RGB565; dawn_dsc.header.w = W; dawn_dsc.header.h = h;
    dawn_dsc.header.stride = W * 2; dawn_dsc.data_size = W * h * 2; dawn_dsc.data = (const uint8_t *)dawn_buf; }
  dawn_key = key;
  lv_color_t mid = nx_mix(top, S.col->dawn_mid, 0.55f);
  int half = h / 2;
  for (int y = 0; y < h; y++) {
    int32_t r, g, b;
    if (y < half) {
      r = (top.red << 8) + ((mid.red - top.red) << 8) * y / (half ? half : 1);
      g = (top.green << 8) + ((mid.green - top.green) << 8) * y / (half ? half : 1);
      b = (top.blue << 8) + ((mid.blue - top.blue) << 8) * y / (half ? half : 1);
    } else {
      int yy = y - half, hh = (h - 1 - half) ? (h - 1 - half) : 1;
      r = (mid.red << 8) + ((bot.red - mid.red) << 8) * yy / hh;
      g = (mid.green << 8) + ((bot.green - mid.green) << 8) * yy / hh;
      b = (mid.blue << 8) + ((bot.blue - mid.blue) << 8) * yy / hh;
    }
    const uint8_t *bay = BAYER8[(y + DAWN_Y) & 7]; uint16_t pat[8];
    for (int i = 0; i < 8; i++) { int32_t t = bay[i];
      int32_t r5 = (r + t * 32) >> 11, g6 = (g + t * 16) >> 10, b5 = (b + t * 32) >> 11;
      if (r5 > 31) r5 = 31; if (g6 > 63) g6 = 63; if (b5 > 31) b5 = 31;
      pat[i] = (uint16_t)(r5 << 11 | g6 << 5 | b5); }
    for (int x = 0; x < W; x += 8) memcpy(dawn_buf + y * W + x, pat, sizeof pat);
  }
  lv_image_cache_drop(&dawn_dsc); lv_image_set_src(dawn, &dawn_dsc); lv_obj_invalidate(dawn);
}

/* Silky dual-tone Bayer-dithered bottom aurora glow for Talking to AI (rendered once per state -> 0 ms/frame at 60 FPS!) */
static void vglow_render_duo(lv_color_t c1, lv_color_t c2) {
  uint32_t key = (((uint32_t)c1.red >> 3) << 25) ^ (((uint32_t)c1.green >> 3) << 20) ^ (((uint32_t)c1.blue >> 3) << 15)
               ^ (((uint32_t)c2.red >> 3) << 10) ^ (((uint32_t)c2.green >> 3) << 5) ^ ((uint32_t)c2.blue >> 3);
  if (key == vglow_key && vglow_buf) return;
  if (!vglow_buf) {
    vglow_buf = nx_big((size_t)W * VGLOW_H * 2);
    if (!vglow_buf) return;
    vglow_dsc.header.magic = LV_IMAGE_HEADER_MAGIC;
    vglow_dsc.header.cf = LV_COLOR_FORMAT_RGB565;
    vglow_dsc.header.w = W;
    vglow_dsc.header.h = VGLOW_H;
    vglow_dsc.header.stride = W * 2;
    vglow_dsc.data_size = W * VGLOW_H * 2;
    vglow_dsc.data = (const uint8_t *)vglow_buf;
  }
  vglow_key = key;
  for (int y = 0; y < VGLOW_H; y++) {
    float dy = (float)(VGLOW_H - 1 - y) / (float)VGLOW_H;
    float vy = 1.f - dy;
    float vy2 = vy * vy * vy; /* silky zero-banding cubic fade into pure OLED black */
    const uint8_t *bay = BAYER8[y & 7];
    uint16_t *row = vglow_buf + y * W;
    for (int x = 0; x < W; x++) {
      float dx1 = (float)(x - 175) / 250.f;
      float dx2 = (float)(x - 305) / 250.f;
      float d1 = dx1 * dx1 + dy * dy * 1.12f;
      float d2 = dx2 * dx2 + dy * dy * 1.12f;
      float f1 = d1 < 1.f ? (1.f - d1) : 0.f;
      float f2 = d2 < 1.f ? (1.f - d2) : 0.f;
      f1 = f1 * f1 * vy2 * 0.96f;
      f2 = f2 * f2 * vy2 * 0.96f;
      float lum = f1 + f2;
      if (lum < 0.03f) { row[x] = 0; continue; } /* zero dark speckle dots in pure black */
      float dith_amp = lum < 0.14f ? (lum - 0.03f) / 0.11f : 1.f;
      int32_t r = (int32_t)((c1.red * f1 + c2.red * f2) * 256.f);
      int32_t g = (int32_t)((c1.green * f1 + c2.green * f2) * 256.f);
      int32_t b = (int32_t)((c1.blue * f1 + c2.blue * f2) * 256.f);
      if (r > 65280) r = 65280; if (g > 65280) g = 65280; if (b > 65280) b = 65280;
      int32_t t = (int32_t)(bay[x & 7] * dith_amp);
      int32_t r5 = (r + t * 32) >> 11, g6 = (g + t * 16) >> 10, b5 = (b + t * 32) >> 11;
      if (r5 > 31) r5 = 31; if (g6 > 63) g6 = 63; if (b5 > 31) b5 = 31;
      row[x] = (uint16_t)((r5 << 11) | (g6 << 5) | b5);
    }
  }
  lv_image_cache_drop(&vglow_dsc); lv_image_set_src(vglow, &vglow_dsc); lv_obj_invalidate(vglow);
}

/* ============================================================ builders */
static void card_make(lv_obj_t *p, card_t *c, int ox, bool has_icon, nx_icon_kind ik, int isz, int cw, int iy) {
  const nx_colors *k = S.col; memset(c, 0, sizeof *c); c->has_icon = has_icon;
  c->lab = mklabel(p, NX_W_SEMIBOLD, 14, k->fg2);
  if (has_icon) { nx_icon_create(&c->ic, p, ik, isz); pos_if(c->ic.root, ox + cw / 2 - isz / 2, iy - isz / 2); }
  c->big = mklabel(p, NX_W_SEMIBOLD, 96, k->fg); c->t1 = mklabel(p, NX_W_MEDIUM, 24, k->fg); c->t2 = mklabel(p, NX_W_REGULAR, 17, k->fg2);
}
static void card_layout(card_t *c, int ox, int ly, int by, int t1y, int t1h, int t2y) {
  place(c->lab, ox, W, ly); place(c->big, ox, W, by);
  size_if(c->t1, W - 80, t1h + 6); pos_if(c->t1, ox + 40, t1y - t1h / 2); lv_label_set_long_mode(c->t1, LV_LABEL_LONG_DOT);
  place(c->t2, ox + 40, W - 80, t2y);
}
static void card_lab(card_t *c, int ox, const char *s) {
  set_text(c->lab, s);
  if (!c->has_icon) { size_if(c->lab, W, lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 14))); pos_if(c->lab, ox, lv_obj_get_y(c->lab)); return; }
  lv_point_t sz; lv_text_get_size(&sz, s, nx_font(NX_W_SEMIBOLD, 14), 0, 0, W, LV_TEXT_FLAG_NONE);
  int tw = c->ic.size + 7 + sz.x, x0 = ox + (W - tw) / 2;
  int cy = lv_obj_get_y(c->lab) + lv_obj_get_height(c->lab) / 2;
  pos_if(c->ic.root, x0, cy - c->ic.size / 2);
  size_if(c->lab, sz.x + 4, lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 14)));
  pos_if(c->lab, x0 + c->ic.size + 7, cy - lv_obj_get_height(c->lab) / 2);
}

static void build_eyes(void) {
  for (int i = 0; i < 2; i++) {
    eye_o *o = &EO[i];
    o->halo = mk(scr); lv_obj_set_style_radius(o->halo, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(o->halo, 0, 0);
    o->body = mk(scr); lv_obj_set_style_radius(o->body, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(o->body, LV_OPA_COVER, 0);
    o->arc = lv_arc_create(scr); lv_obj_remove_flag(o->arc, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_style(o->arc, NULL, LV_PART_KNOB);
    lv_obj_set_style_arc_opa(o->arc, 0, LV_PART_INDICATOR); lv_arc_set_bg_angles(o->arc, 19, 161); lv_obj_set_style_arc_rounded(o->arc, true, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(o->arc, 0, 0); lv_obj_set_style_arc_opa(o->arc, 0, LV_PART_MAIN);
    o->lt = mk(scr); lv_obj_set_style_bg_opa(o->lt, LV_OPA_COVER, 0); hidden(o->lt, true);
    o->lb = mk(scr); lv_obj_set_style_bg_opa(o->lb, LV_OPA_COVER, 0); hidden(o->lb, true);
  }
}

static void build_glance(void) {
  const nx_colors *k = S.col;
  glance_root = mk(scr); lv_obj_set_size(glance_root, W, W); lv_obj_set_pos(glance_root, 0, 0);

  /* Slot 0: Time — eyes morph directly into the center colon dots (`:`) between HH and MM! */
  gl_time_box = mk(glance_root); lv_obj_set_size(gl_time_box, W, 240); lv_obj_set_pos(gl_time_box, 0, 148);
  gl_time_lbl = mklabel(gl_time_box, NX_W_SEMIBOLD, 1, k->fg); hidden(gl_time_lbl, true);
  gl_hh_lbl = mklabel(gl_time_box, NX_W_SEMIBOLD, 108, k->fg);
  lv_obj_set_style_text_align(gl_hh_lbl, LV_TEXT_ALIGN_RIGHT, 0);
  lv_obj_set_size(gl_hh_lbl, 206, 120); lv_obj_set_pos(gl_hh_lbl, 10, 0);
  gl_mm_lbl = mklabel(gl_time_box, NX_W_SEMIBOLD, 108, k->fg);
  lv_obj_set_style_text_align(gl_mm_lbl, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(gl_mm_lbl, 206, 120); lv_obj_set_pos(gl_mm_lbl, 264, 0);
  gl_time_pill = lv_obj_create(gl_time_box); lv_obj_remove_style_all(gl_time_pill);
  lv_obj_set_height(gl_time_pill, 40); lv_obj_set_width(gl_time_pill, LV_SIZE_CONTENT);
  lv_obj_set_style_radius(gl_time_pill, 20, 0);
  lv_obj_set_style_bg_color(gl_time_pill, lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_bg_opa(gl_time_pill, LV_OPA_10, 0);
  lv_obj_set_style_border_width(gl_time_pill, 1, 0); lv_obj_set_style_border_color(gl_time_pill, lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_border_opa(gl_time_pill, LV_OPA_20, 0);
  lv_obj_set_style_pad_left(gl_time_pill, 20, 0); lv_obj_set_style_pad_right(gl_time_pill, 20, 0);
  lv_obj_set_style_pad_top(gl_time_pill, 10, 0); lv_obj_set_style_pad_bottom(gl_time_pill, 10, 0);
  lv_obj_add_flag(gl_time_pill, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(gl_time_pill, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(gl_time_pill, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)210);
  gl_time_pill_lbl = mklabel(gl_time_pill, NX_W_SEMIBOLD, 15, k->amber); lv_obj_set_width(gl_time_pill_lbl, LV_SIZE_CONTENT);

  /* Slot 1: Calendar (StandBy card with colored left accent bar) */
  gl_cal_box = mk(glance_root); lv_obj_set_size(gl_cal_box, 404, 134); lv_obj_set_pos(gl_cal_box, 38, 266);
  lv_obj_set_style_radius(gl_cal_box, 26, 0); lv_obj_set_style_bg_color(gl_cal_box, k->tile, 0); lv_obj_set_style_bg_opa(gl_cal_box, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(gl_cal_box, 1, 0); lv_obj_set_style_border_color(gl_cal_box, k->border, 0); lv_obj_set_style_border_opa(gl_cal_box, LV_OPA_60, 0);
  gl_cal_bar = mk(gl_cal_box); lv_obj_set_size(gl_cal_bar, 6, 94); lv_obj_set_pos(gl_cal_bar, 20, 20); lv_obj_set_style_radius(gl_cal_bar, 3, 0);
  lv_obj_set_style_bg_color(gl_cal_bar, k->amber, 0); lv_obj_set_style_bg_opa(gl_cal_bar, LV_OPA_COVER, 0);
  gl_cal_kicker = mklabel(gl_cal_box, NX_W_SEMIBOLD, 14, k->amber); lv_obj_set_style_text_align(gl_cal_kicker, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_width(gl_cal_kicker, 340); lv_obj_set_pos(gl_cal_kicker, 40, 20);
  gl_cal_title = mklabel(gl_cal_box, NX_W_SEMIBOLD, 26, k->fg); lv_obj_set_style_text_align(gl_cal_title, LV_TEXT_ALIGN_LEFT, 0);
  lv_label_set_long_mode(gl_cal_title, LV_LABEL_LONG_DOT); lv_obj_set_size(gl_cal_title, 344, 34); lv_obj_set_pos(gl_cal_title, 40, 46);
  gl_cal_sub = mklabel(gl_cal_box, NX_W_REGULAR, 16, k->fg2); lv_obj_set_style_text_align(gl_cal_sub, LV_TEXT_ALIGN_LEFT, 0);
  lv_label_set_long_mode(gl_cal_sub, LV_LABEL_LONG_DOT); lv_obj_set_size(gl_cal_sub, 344, 24); lv_obj_set_pos(gl_cal_sub, 40, 88);

  /* Slot 2: Weather (frosted glass card under reacting NOCTIS face!) */
  extern const lv_image_dsc_t *nx_wx_hero_dsc(void);
  gl_wx_box = mk(glance_root); lv_obj_set_size(gl_wx_box, 404, 128); lv_obj_set_pos(gl_wx_box, 38, 282);
  lv_obj_set_style_radius(gl_wx_box, 28, 0);
  lv_obj_set_style_bg_color(gl_wx_box, lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_bg_opa(gl_wx_box, LV_OPA_10, 0);
  lv_obj_set_style_border_width(gl_wx_box, 1, 0); lv_obj_set_style_border_color(gl_wx_box, lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_border_opa(gl_wx_box, LV_OPA_20, 0);
  gl_wx_orb = lv_image_create(gl_wx_box);
  lv_obj_remove_flag(gl_wx_orb, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_image_set_src(gl_wx_orb, nx_wx_hero_dsc());
  lv_obj_set_size(gl_wx_orb, 56, 56);
  lv_obj_set_style_image_recolor_opa(gl_wx_orb, LV_OPA_COVER, 0);
  lv_obj_set_pos(gl_wx_orb, 36, 36);
  gl_wx_temp = mklabel(gl_wx_box, NX_W_SEMIBOLD, 64, k->fg); lv_obj_set_style_text_align(gl_wx_temp, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(gl_wx_temp, 240, 72); lv_obj_set_pos(gl_wx_temp, 118, 12);
  gl_wx_meta = mklabel(gl_wx_box, NX_W_MEDIUM, 17, k->fg2); lv_obj_set_style_text_align(gl_wx_meta, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(gl_wx_meta, 260, 26); lv_obj_set_pos(gl_wx_meta, 120, 84);

  /* 4 ultra-thin 2px progress segments at the bottom */
  for (int i = 0; i < 4; i++) {
    gl_seg[i] = mk(glance_root); lv_obj_set_size(gl_seg[i], 32, 3); lv_obj_set_style_radius(gl_seg[i], 2, 0);
    lv_obj_set_style_bg_color(gl_seg[i], k->dot_off, 0); lv_obj_set_style_bg_opa(gl_seg[i], LV_OPA_COVER, 0);
    gl_segf[i] = mk(gl_seg[i]); lv_obj_set_size(gl_segf[i], 0, 3); lv_obj_set_pos(gl_segf[i], 0, 0);
    lv_obj_set_style_radius(gl_segf[i], 2, 0); lv_obj_set_style_bg_color(gl_segf[i], k->fg, 0); lv_obj_set_style_bg_opa(gl_segf[i], LV_OPA_COVER, 0);
  }
  hidden(glance_root, true);
}

static void build_ui(void) {
  const nx_colors *k = S.col;
  scr = lv_screen_active(); lv_obj_set_style_bg_color(scr, k->scr, 0); lv_obj_set_style_bg_opa(scr, LV_OPA_COVER, 0); lv_obj_remove_flag(scr, LV_OBJ_FLAG_SCROLLABLE);
  touch = lv_obj_create(scr); lv_obj_remove_style_all(touch); lv_obj_set_size(touch, W, W); lv_obj_add_flag(touch, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(touch, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(touch, on_touch, LV_EVENT_ALL, NULL);

  dawn = lv_image_create(scr); lv_obj_remove_flag(dawn, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_pos(dawn, 0, DAWN_Y); lv_obj_set_size(dawn, W, W - DAWN_Y); hidden(dawn, true);

  /* Soft radial ambient glow at the bottom edge when talking to AI (static position -> 0 ms redraw per frame!) */
  vglow = lv_image_create(scr); lv_obj_remove_flag(vglow, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_pos(vglow, 0, VGLOW_Y); lv_obj_set_size(vglow, W, VGLOW_H); hidden(vglow, true);

  lbl_sleep_time = mklabel(scr, NX_W_MEDIUM, 46, k->night_fg); place(lbl_sleep_time, 0, W, 210); hidden(lbl_sleep_time, true);

  build_eyes();
  build_glance();

  lbl_vq = mklabel(scr, NX_W_MEDIUM, 19, k->fg2); lv_obj_set_size(lbl_vq, 384, 104); lv_obj_set_pos(lbl_vq, 48, 312); lv_label_set_long_mode(lbl_vq, LV_LABEL_LONG_WRAP);
  lbl_va = mklabel(scr, NX_W_SEMIBOLD, 24, k->fg); lv_obj_set_size(lbl_va, 396, 132); lv_obj_set_pos(lbl_va, 42, 312); lv_label_set_long_mode(lbl_va, LV_LABEL_LONG_DOT);
  lv_obj_set_style_text_line_space(lbl_va, 4, 0);
  txt_opa(lbl_vq, 0); txt_opa(lbl_va, 0);

  /* 3 AM Alarm Ringing Overlay (Huge top Snooze + Hold 1.2s to Stop) */
  alarm_root = mk(scr); lv_obj_set_size(alarm_root, W, W); lv_obj_set_pos(alarm_root, 0, 0);
  al_ring_lbl = mklabel(alarm_root, NX_W_SEMIBOLD, 18, k->amber); place(al_ring_lbl, 0, W, 62);
  al_ring_time = mklabel(alarm_root, NX_W_SEMIBOLD, 118, k->fg); place(al_ring_time, 0, W, 158);
  btn_snooze = lv_obj_create(alarm_root); lv_obj_remove_style_all(btn_snooze);
  lv_obj_set_size(btn_snooze, 416, 84); lv_obj_set_pos(btn_snooze, 32, 272);
  lv_obj_set_style_radius(btn_snooze, 34, 0); lv_obj_set_style_bg_color(btn_snooze, k->amber, 0); lv_obj_set_style_bg_opa(btn_snooze, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(btn_snooze, nx_mix(k->amber, k->scr, .22f), LV_STATE_PRESSED);
  lv_obj_add_flag(btn_snooze, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(btn_snooze, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(btn_snooze, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)100);
  btn_snooze_lbl = mklabel(btn_snooze, NX_W_SEMIBOLD, 22, k->acc_ink);
  lv_label_set_text(btn_snooze_lbl, "Snooze · 9 min"); lv_obj_set_width(btn_snooze_lbl, 416);
  lv_obj_set_pos(btn_snooze_lbl, 0, 42 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 22)) / 2);

  btn_stop = lv_obj_create(alarm_root); lv_obj_remove_style_all(btn_stop);
  lv_obj_set_size(btn_stop, 416, 58); lv_obj_set_pos(btn_stop, 32, 376);
  lv_obj_set_style_radius(btn_stop, 29, 0); lv_obj_set_style_bg_color(btn_stop, k->surface2, 0); lv_obj_set_style_bg_opa(btn_stop, LV_OPA_COVER, 0);
  lv_obj_set_style_clip_corner(btn_stop, true, 0);
  lv_obj_add_flag(btn_stop, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(btn_stop, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(btn_stop, on_stop_btn, LV_EVENT_ALL, NULL);
  btn_stop_fill = mk(btn_stop); lv_obj_set_size(btn_stop_fill, 0, 58); lv_obj_set_pos(btn_stop_fill, 0, 0);
  lv_obj_set_style_bg_color(btn_stop_fill, k->red, 0); lv_obj_set_style_bg_opa(btn_stop_fill, LV_OPA_COVER, 0);
  btn_stop_lbl = mklabel(btn_stop, NX_W_SEMIBOLD, 17, k->fg);
  lv_label_set_text(btn_stop_lbl, "Hold to stop"); lv_obj_set_width(btn_stop_lbl, 416);
  lv_obj_set_pos(btn_stop_lbl, 0, 29 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 17)) / 2);
  hidden(alarm_root, true);

  /* Morning briefing — cinematic sunrise story cards with frosted see-through glass */
  brief_root = mk(scr); lv_obj_set_size(brief_root, W, W);
  lv_obj_set_style_bg_opa(brief_root, LV_OPA_TRANSP, 0);
  attach_aurora(brief_root, 6);

  /* Helper macro for minimalist see-through glass cards */
  #define BR_GLASS(obj, x, y, w, h, rad) do { \
    lv_obj_set_size(obj, w, h); lv_obj_set_pos(obj, x, y); \
    lv_obj_set_style_radius(obj, rad, 0); \
    lv_obj_set_style_bg_color(obj, lv_color_hex(0xFFFFFF), 0); \
    lv_obj_set_style_bg_opa(obj, LV_OPA_10, 0); \
    lv_obj_set_style_border_width(obj, 1, 0); \
    lv_obj_set_style_border_color(obj, lv_color_hex(0xFFFFFF), 0); \
    lv_obj_set_style_border_opa(obj, LV_OPA_20, 0); \
  } while (0)

  /* Card 0: Warm Morning Greeting Hero */
  b_hello = mklabel(brief_root, NX_W_SEMIBOLD, 38, k->fg); place(b_hello, 16, W - 32, 266);
  b_date = mklabel(brief_root, NX_W_MEDIUM, 17, k->fg2); place(b_date, 16, W - 32, 308);
  b_sum_card = mk(brief_root); BR_GLASS(b_sum_card, 32, 348, 416, 74, 24);
  b_sum_lbl = mklabel(b_sum_card, NX_W_MEDIUM, 16, k->fg); place(b_sum_lbl, 16, 384, 37);

  /* Card 1: Rich Weather Forecast Card */
  extern const lv_image_dsc_t *nx_wx_hero_dsc(void);
  b_wx_card = mk(brief_root); BR_GLASS(b_wx_card, 28, 104, 424, 222, 28);
  b_wx_city = mklabel(b_wx_card, NX_W_SEMIBOLD, 12, k->amber);
  lv_obj_set_style_text_letter_space(b_wx_city, 2, 0); place(b_wx_city, 0, 424, 34);
  b_wx_icon = lv_image_create(b_wx_card);
  lv_obj_remove_flag(b_wx_icon, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_image_set_src(b_wx_icon, nx_wx_hero_dsc());
  lv_obj_set_size(b_wx_icon, 56, 56);
  lv_obj_set_style_image_recolor_opa(b_wx_icon, LV_OPA_COVER, 0);
  lv_obj_set_pos(b_wx_icon, 118, 76);
  b_wx_temp = mklabel(b_wx_card, NX_W_SEMIBOLD, 68, k->fg);
  lv_obj_set_style_text_align(b_wx_temp, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(b_wx_temp, 160, 76); lv_obj_set_pos(b_wx_temp, 192, 66);
  b_wx_cond = mklabel(b_wx_card, NX_W_MEDIUM, 20, k->fg2); place(b_wx_cond, 0, 424, 174);

  b_wx_hi_card = mk(brief_root); BR_GLASS(b_wx_hi_card, 28, 342, 204, 84, 24);
  { lv_obj_t *l = mklabel(b_wx_hi_card, NX_W_SEMIBOLD, 11, k->fg2); lv_obj_set_style_text_letter_space(l, 2, 0); lv_label_set_text(l, "HIGH"); place(l, 0, 204, 22); }
  b_wx_hi = mklabel(b_wx_hi_card, NX_W_SEMIBOLD, 34, k->amber); place(b_wx_hi, 0, 204, 54);
  b_wx_lo_card = mk(brief_root); BR_GLASS(b_wx_lo_card, 248, 342, 204, 84, 24);
  { lv_obj_t *l = mklabel(b_wx_lo_card, NX_W_SEMIBOLD, 11, k->fg2); lv_obj_set_style_text_letter_space(l, 2, 0); lv_label_set_text(l, "LOW"); place(l, 0, 204, 22); }
  b_wx_lo = mklabel(b_wx_lo_card, NX_W_SEMIBOLD, 34, k->edge_listen); place(b_wx_lo, 0, 204, 54);

  /* Card 2: Editorial Schedule Agenda Card */
  b_ev_card = mk(brief_root); BR_GLASS(b_ev_card, 28, 104, 424, 236, 28);
  nx_icon_create(&ic_b_cal, b_ev_card, NX_IC_CAL, 18); lv_obj_set_pos(ic_b_cal.root, 162, 24);
  b_ev_eyebrow = mklabel(b_ev_card, NX_W_SEMIBOLD, 12, k->indigo);
  lv_obj_set_style_text_letter_space(b_ev_eyebrow, 2, 0);
  lv_obj_set_style_text_align(b_ev_eyebrow, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(b_ev_eyebrow, 160, 18); lv_obj_set_pos(b_ev_eyebrow, 188, 25);
  b_ev_time = mklabel(b_ev_card, NX_W_SEMIBOLD, 54, k->fg); place(b_ev_time, 0, 424, 96);
  b_ev_title = mklabel(b_ev_card, NX_W_MEDIUM, 22, k->fg); place(b_ev_title, 20, 384, 154);
  b_ev_eta = mklabel(b_ev_card, NX_W_MEDIUM, 15, k->indigo); place(b_ev_eta, 0, 424, 198);
  b_ev_next_card = mk(brief_root); BR_GLASS(b_ev_next_card, 28, 356, 424, 70, 22);
  b_ev_next_lbl = mklabel(b_ev_next_card, NX_W_MEDIUM, 15, k->fg2); place(b_ev_next_lbl, 16, 392, 35);

  /* Card 3: Calm Room Sound Summary Card */
  b_rm_card = mk(brief_root); BR_GLASS(b_rm_card, 28, 104, 424, 236, 28);
  nx_icon_create(&ic_b_bed, b_rm_card, NX_IC_BED, 18); lv_obj_set_pos(ic_b_bed.root, 146, 24);
  b_rm_eyebrow = mklabel(b_rm_card, NX_W_SEMIBOLD, 12, k->teal);
  lv_obj_set_style_text_letter_space(b_rm_eyebrow, 2, 0);
  lv_obj_set_style_text_align(b_rm_eyebrow, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(b_rm_eyebrow, 180, 18); lv_obj_set_pos(b_rm_eyebrow, 172, 25);
  b_rm_pct = mklabel(b_rm_card, NX_W_SEMIBOLD, 64, k->fg); place(b_rm_pct, 0, 424, 102);
  b_rm_sub = mklabel(b_rm_card, NX_W_MEDIUM, 18, k->teal); place(b_rm_sub, 0, 424, 158);
  b_rm_bar = lv_bar_create(b_rm_card); lv_obj_set_size(b_rm_bar, 320, 8); lv_obj_set_pos(b_rm_bar, 52, 194);
  lv_bar_set_range(b_rm_bar, 0, 100); lv_bar_set_value(b_rm_bar, 0, LV_ANIM_OFF);
  lv_obj_set_style_radius(b_rm_bar, 4, LV_PART_MAIN); lv_obj_set_style_radius(b_rm_bar, 4, LV_PART_INDICATOR);
  lv_obj_set_style_bg_color(b_rm_bar, lv_color_hex(0xFFFFFF), LV_PART_MAIN); lv_obj_set_style_bg_opa(b_rm_bar, LV_OPA_20, LV_PART_MAIN);
  lv_obj_set_style_bg_color(b_rm_bar, k->teal, LV_PART_INDICATOR); lv_obj_set_style_bg_opa(b_rm_bar, LV_OPA_COVER, LV_PART_INDICATOR);
  b_rm_note_card = mk(brief_root); BR_GLASS(b_rm_note_card, 28, 356, 424, 70, 22);
  b_rm_note_lbl = mklabel(b_rm_note_card, NX_W_MEDIUM, 15, k->fg2); place(b_rm_note_lbl, 16, 392, 35);
  #undef BR_GLASS

  /* Story progress pills along top edge + subtle bottom hint */
  for (int i = 0; i < 4; i++) {
    segs[i] = mk(brief_root); lv_obj_set_size(segs[i], 40, 3); lv_obj_set_style_radius(segs[i], 2, 0);
    lv_obj_set_style_bg_color(segs[i], lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_bg_opa(segs[i], LV_OPA_20, 0);
    segf[i] = mk(segs[i]); lv_obj_set_size(segf[i], 0, 3); lv_obj_set_style_radius(segf[i], 2, 0);
    lv_obj_set_style_bg_color(segf[i], k->fg, 0); lv_obj_set_style_bg_opa(segf[i], LV_OPA_COVER, 0);
    lv_obj_set_pos(segf[i], 0, 0);
  }
  b_hint_lbl = mklabel(brief_root, NX_W_SEMIBOLD, 11, k->fg);
  lv_obj_set_style_text_letter_space(b_hint_lbl, 2, 0);
  lv_label_set_text(b_hint_lbl, "TAP TO CONTINUE"); place(b_hint_lbl, 0, W, 452);
  hidden(brief_root, true);

  /* Boot word */
  boot_word = mklabel(scr, NX_W_MEDIUM, 28, k->fg); lv_label_set_text(boot_word, "NOCTIS");
  lv_obj_set_style_text_letter_space(boot_word, 6, 0); place(boot_word, 0, W, 240); txt_opa(boot_word, 0);
}

/* ---- Aurora Control Center (Swipe Down from Pure Eyes) ---- */
static void build_controls(void) {
  const nx_colors *k = S.col;
  controls = mk(scr); lv_obj_set_size(controls, W, W); lv_obj_set_style_bg_color(controls, k->scr, 0); lv_obj_set_style_bg_opa(controls, LV_OPA_COVER, 0);
  lv_obj_add_flag(controls, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(controls, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(controls, 0);

  /* Compact top status micro-strip (time · next alarm / active focus) */
  cc_meta_lbl = mklabel(controls, NX_W_SEMIBOLD, 14, k->fg2);
  place(cc_meta_lbl, 24, W - 48, 22);

  /* Giant vertical Brightness pill slider (5%..100%) — see-through track, crisp solid white fill! */
  cc_bri_sl = lv_slider_create(controls); lv_obj_set_size(cc_bri_sl, 198, 242); lv_obj_set_pos(cc_bri_sl, 32, 42); lv_slider_set_range(cc_bri_sl, 5, 100);
  lv_obj_set_style_radius(cc_bri_sl, 32, LV_PART_MAIN); lv_obj_set_style_radius(cc_bri_sl, 26, LV_PART_INDICATOR);
  lv_obj_set_style_pad_all(cc_bri_sl, 6, LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN); lv_obj_set_style_bg_opa(cc_bri_sl, LV_OPA_TRANSP, LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_INDICATOR); lv_obj_set_style_bg_opa(cc_bri_sl, LV_OPA_COVER, LV_PART_INDICATOR);
  lv_obj_set_style_border_width(cc_bri_sl, 1, LV_PART_MAIN); lv_obj_set_style_border_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN); lv_obj_set_style_border_opa(cc_bri_sl, LV_OPA_20, LV_PART_MAIN);
  lv_obj_set_style_bg_opa(cc_bri_sl, 0, LV_PART_KNOB); lv_obj_set_style_pad_all(cc_bri_sl, 0, LV_PART_KNOB); lv_obj_set_style_border_width(cc_bri_sl, 0, LV_PART_KNOB);
  lv_obj_add_event_cb(cc_bri_sl, on_ctl, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)3);
  lv_obj_add_event_cb(cc_bri_sl, on_ctl, LV_EVENT_RELEASED, (void *)(intptr_t)4);
  cc_bri_val = mklabel(controls, NX_W_SEMIBOLD, 17, k->fg); lv_obj_set_width(cc_bri_val, 198); lv_obj_set_pos(cc_bri_val, 32, 62);
  nx_icon_create(&ic_cc_sun, controls, NX_IC_SUN, 32); lv_obj_set_pos(ic_cc_sun.root, 32 + 99 - 16, 42 + 242 - 26 - 32);

  /* Giant vertical Volume pill slider (0%..100%) — see-through track, crisp solid white fill! */
  cc_vol_sl = lv_slider_create(controls); lv_obj_set_size(cc_vol_sl, 198, 242); lv_obj_set_pos(cc_vol_sl, 250, 42); lv_slider_set_range(cc_vol_sl, 0, 100);
  lv_obj_set_style_radius(cc_vol_sl, 32, LV_PART_MAIN); lv_obj_set_style_radius(cc_vol_sl, 26, LV_PART_INDICATOR);
  lv_obj_set_style_pad_all(cc_vol_sl, 6, LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN); lv_obj_set_style_bg_opa(cc_vol_sl, LV_OPA_TRANSP, LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_INDICATOR); lv_obj_set_style_bg_opa(cc_vol_sl, LV_OPA_COVER, LV_PART_INDICATOR);
  lv_obj_set_style_border_width(cc_vol_sl, 1, LV_PART_MAIN); lv_obj_set_style_border_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN); lv_obj_set_style_border_opa(cc_vol_sl, LV_OPA_20, LV_PART_MAIN);
  lv_obj_set_style_bg_opa(cc_vol_sl, 0, LV_PART_KNOB); lv_obj_set_style_pad_all(cc_vol_sl, 0, LV_PART_KNOB); lv_obj_set_style_border_width(cc_vol_sl, 0, LV_PART_KNOB);
  lv_obj_add_event_cb(cc_vol_sl, on_ctl, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)12);
  lv_obj_add_event_cb(cc_vol_sl, on_ctl, LV_EVENT_RELEASED, (void *)(intptr_t)13);
  cc_vol_val = mklabel(controls, NX_W_SEMIBOLD, 17, k->fg); lv_obj_set_width(cc_vol_val, 198); lv_obj_set_pos(cc_vol_val, 250, 62);
  nx_icon_create(&ic_cc_vol, controls, NX_IC_SPEAKER, 30); lv_obj_set_pos(ic_cc_vol.root, 250 + 99 - 15, 42 + 242 - 26 - 30);

  /* 4 Minimalist See-Through Glass Tiles: Sleep · Focus · Alarm · Wi-Fi */
  static const char *const TN[4] = {"Sleep", "Focus", "Alarm", "Wi-Fi"};
  for (int i = 0; i < 4; i++) {
    lv_obj_t *t = cc_tile[i] = lv_obj_create(controls); lv_obj_remove_style_all(t);
    lv_obj_set_size(t, 94, 96); lv_obj_set_pos(t, 32 + i * 107, 312);
    tile_style(t, 28);
    lv_obj_set_style_bg_color(t, lv_color_hex(0xFFFFFF), 0);
    lv_obj_set_style_bg_opa(t, LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_width(t, 1, 0);
    lv_obj_set_style_border_color(t, lv_color_hex(0xFFFFFF), 0);
    lv_obj_set_style_border_opa(t, LV_OPA_20, 0);
    lv_obj_add_flag(t, LV_OBJ_FLAG_EVENT_BUBBLE);
    lv_obj_add_event_cb(t, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)(30 + i));
    if (i == 2) lv_obj_add_event_cb(t, on_ctl, LV_EVENT_LONG_PRESSED, (void *)(intptr_t)35);
    if (i == 3) lv_obj_add_event_cb(t, on_ctl, LV_EVENT_LONG_PRESSED, (void *)(intptr_t)34);
    cc_tile_lbl[i] = mklabel(t, NX_W_SEMIBOLD, 13, k->fg2); lv_label_set_text(cc_tile_lbl[i], TN[i]);
    lv_obj_set_width(cc_tile_lbl[i], 94); lv_obj_set_pos(cc_tile_lbl[i], 0, 62);
  }
  nx_icon_create(&ic_cc_night, cc_tile[0], NX_IC_MOON, 28);  lv_obj_set_pos(ic_cc_night.root, 33, 21);
  nx_icon_create(&ic_cc_pomo,  cc_tile[1], NX_IC_TIMER, 28); lv_obj_set_pos(ic_cc_pomo.root, 33, 21);
  nx_icon_create(&ic_cc_alarm, cc_tile[2], NX_IC_ALARM, 28); lv_obj_set_pos(ic_cc_alarm.root, 33, 21);
  nx_icon_create(&ic_cc_wifi,  cc_tile[3], NX_IC_WIFI, 28);  lv_obj_set_pos(ic_cc_wifi.root, 33, 21);

  /* Bottom grab bar (tappable or swipe-up dismiss) */
  lv_obj_t *gh = lv_obj_create(controls); lv_obj_remove_style_all(gh);
  lv_obj_set_size(gh, 200, 48); lv_obj_set_pos(gh, 140, 430);
  lv_obj_add_flag(gh, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(gh, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)39);
  cc_grab = mk(gh); lv_obj_set_size(cc_grab, 48, 5); lv_obj_set_pos(cc_grab, 76, 26);
  lv_obj_set_style_radius(cc_grab, 3, 0); lv_obj_set_style_bg_color(cc_grab, k->fg3, 0); lv_obj_set_style_bg_opa(cc_grab, LV_OPA_COVER, 0);
  hidden(controls, true);
}

/* ---- Upcoming-First Alarms List (Swipe UP from Pure Eyes) + Minimalist Right Arrow -> Bento Hub ---- */
static void build_cards(void) {
  const nx_colors *k = S.col;
  cards_root = mk(scr); lv_obj_set_size(cards_root, W, W); lv_obj_set_style_bg_color(cards_root, k->scr, 0); lv_obj_set_style_bg_opa(cards_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(cards_root, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(cards_root, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(cards_root, 1);

  /* Top grab bar (swipe down to return home) */
  cd_grab = mk(cards_root); lv_obj_set_size(cd_grab, 44, 4); lv_obj_set_pos(cd_grab, 218, 10);
  lv_obj_set_style_radius(cd_grab, 2, 0); lv_obj_set_style_bg_color(cd_grab, k->fg3, 0); lv_obj_set_style_bg_opa(cd_grab, LV_OPA_COVER, 0);

  lv_obj_t *title = mklabel(cards_root, NX_W_SEMIBOLD, 22, k->fg);
  lv_label_set_text(title, "Alarms");
  place(title, 0, W, 42);

  /* Minimalist 2-dot page indicator [● ○] showing Hub lies to the right */
  for (int i = 0; i < 2; i++) {
    lv_obj_t *d = mk(cards_root); lv_obj_set_size(d, i == 0 ? 18 : 6, 6);
    lv_obj_set_pos(d, i == 0 ? 416 : 438, 39);
    lv_obj_set_style_radius(d, 3, 0);
    lv_obj_set_style_bg_color(d, i == 0 ? k->fg : k->fg3, 0);
    lv_obj_set_style_bg_opa(d, LV_OPA_COVER, 0);
  }

  /* Scrollable alarms list (upcoming enabled alarm first as a glowing hero card!) */
  al_scroll = lv_obj_create(cards_root); lv_obj_remove_style_all(al_scroll);
  lv_obj_set_size(al_scroll, 412, 330); lv_obj_set_pos(al_scroll, 22, 66);
  lv_obj_add_flag(al_scroll, LV_OBJ_FLAG_SCROLLABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_set_scrollbar_mode(al_scroll, LV_SCROLLBAR_MODE_OFF);
  lv_obj_set_flex_flow(al_scroll, LV_FLEX_FLOW_COLUMN);
  lv_obj_set_style_pad_row(al_scroll, 8, 0);
  lv_obj_set_style_pad_bottom(al_scroll, 6, 0);

  for (int i = 0; i < AL_LIST_MAX; i++) {
    lv_obj_t *r = al_row[i] = lv_obj_create(al_scroll); lv_obj_remove_style_all(r);
    lv_obj_set_size(r, 410, i == 0 ? 96 : 68);
    lv_obj_set_style_radius(r, 22, 0);
    lv_obj_set_style_bg_color(r, k->tile, 0); lv_obj_set_style_bg_opa(r, LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(r, k->surface2, LV_STATE_PRESSED);
    lv_obj_set_style_border_width(r, 1, 0); lv_obj_set_style_border_color(r, k->rim, 0);
    lv_obj_add_flag(r, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
    lv_obj_remove_flag(r, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_add_event_cb(r, on_card_event, LV_EVENT_CLICKED, (void *)(intptr_t)(40 + i));

    al_row_badge[i] = mklabel(r, NX_W_SEMIBOLD, 11, k->amber);
    lv_obj_set_style_text_align(al_row_badge[i], LV_TEXT_ALIGN_LEFT, 0);
    lv_obj_set_style_text_letter_space(al_row_badge[i], 1, 0);
    lv_obj_set_size(al_row_badge[i], 280, 15);
    lv_obj_set_pos(al_row_badge[i], 20, 11);

    al_row_time[i] = mklabel(r, NX_W_SEMIBOLD, i == 0 ? 36 : 25, k->fg);
    lv_obj_set_style_text_align(al_row_time[i], LV_TEXT_ALIGN_LEFT, 0);
    lv_obj_set_size(al_row_time[i], 280, i == 0 ? 40 : 28);
    lv_obj_set_pos(al_row_time[i], 20, i == 0 ? 27 : 10);

    al_row_meta[i] = mklabel(r, NX_W_MEDIUM, 13, k->fg2);
    lv_obj_set_style_text_align(al_row_meta[i], LV_TEXT_ALIGN_LEFT, 0);
    lv_label_set_long_mode(al_row_meta[i], LV_LABEL_LONG_DOT);
    lv_obj_set_size(al_row_meta[i], 292, 18);
    lv_obj_set_pos(al_row_meta[i], 20, i == 0 ? 69 : 41);

    lv_obj_t *sw = al_row_sw[i] = lv_switch_create(r);
    lv_obj_set_size(sw, 62, 34);
    lv_obj_set_pos(sw, 410 - 18 - 62, i == 0 ? 31 : 17);
    lv_obj_set_style_bg_color(sw, lv_color_hex(0x2B2B3A), 0);
    lv_obj_set_style_bg_opa(sw, LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(sw, k->amber, LV_PART_INDICATOR | LV_STATE_CHECKED);
    lv_obj_set_style_bg_color(sw, k->fg, LV_PART_KNOB);
    lv_obj_set_style_bg_color(sw, k->acc_ink, LV_PART_KNOB | LV_STATE_CHECKED);
    lv_obj_set_style_pad_all(sw, -4, LV_PART_KNOB);
    lv_obj_set_style_anim_duration(sw, 0, 0); /* crisp snap on live re-sort, zero mid-slide teleport */
    lv_obj_set_ext_click_area(sw, 10);
    lv_obj_add_event_cb(sw, on_card_event, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)(60 + i));
    hidden(r, true);
  }

  /* Empty state card */
  al_empty_card = mk(al_scroll);
  lv_obj_set_size(al_empty_card, 410, 150);
  lv_obj_set_style_radius(al_empty_card, 24, 0);
  lv_obj_set_style_bg_color(al_empty_card, k->tile, 0); lv_obj_set_style_bg_opa(al_empty_card, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(al_empty_card, 1, 0); lv_obj_set_style_border_color(al_empty_card, k->rim, 0);
  lv_obj_t *et = mklabel(al_empty_card, NX_W_SEMIBOLD, 20, k->fg); lv_label_set_text(et, "No alarms yet"); place(et, 0, 410, 62);
  lv_obj_t *es = mklabel(al_empty_card, NX_W_REGULAR, 14, k->fg2); lv_label_set_text(es, "Tap + Add alarm to schedule wake-up"); place(es, 0, 410, 96);
  hidden(al_empty_card, true);

  /* Minimalist right-pointing arrow button (tappable AND visual swipe cue -> Bento Hub!) */
  al_hub_btn = lv_obj_create(cards_root); lv_obj_remove_style_all(al_hub_btn);
  lv_obj_set_size(al_hub_btn, 42, 112); lv_obj_set_pos(al_hub_btn, 438, 174);
  lv_obj_add_flag(al_hub_btn, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(al_hub_btn, on_card_event, LV_EVENT_CLICKED, (void *)(intptr_t)23);
  nx_icon_create(&ic_al_arrow_r, al_hub_btn, NX_IC_ARROW_R, 26);
  lv_obj_set_pos(ic_al_arrow_r.root, 9, 43);
  nx_icon_color(&ic_al_arrow_r, k->fg2, k->scr);

  /* Bottom action pills: + Add alarm | Quick nap */
  al_add_btn = lv_obj_create(cards_root); lv_obj_remove_style_all(al_add_btn);
  lv_obj_set_size(al_add_btn, 246, 52); lv_obj_set_pos(al_add_btn, 22, 410);
  lv_obj_set_style_radius(al_add_btn, 26, 0);
  lv_obj_set_style_bg_color(al_add_btn, k->amber, 0); lv_obj_set_style_bg_opa(al_add_btn, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(al_add_btn, nx_mix(k->amber, k->scr, .22f), LV_STATE_PRESSED);
  lv_obj_add_flag(al_add_btn, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(al_add_btn, on_card_event, LV_EVENT_CLICKED, (void *)(intptr_t)21);
  nx_icon_create(&ic_al_plus, al_add_btn, NX_IC_PLUS, 18); lv_obj_set_pos(ic_al_plus.root, 69, 17);
  nx_icon_color(&ic_al_plus, k->acc_ink, k->amber);
  lv_obj_t *add_l = mklabel(al_add_btn, NX_W_SEMIBOLD, 16, k->acc_ink); lv_label_set_text(add_l, "Add alarm");
  lv_obj_set_style_text_align(add_l, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(add_l, 100, 22); lv_obj_set_pos(add_l, 94, 15);

  al_nap_btn = lv_obj_create(cards_root); lv_obj_remove_style_all(al_nap_btn);
  lv_obj_set_size(al_nap_btn, 158, 52); lv_obj_set_pos(al_nap_btn, 280, 410);
  tile_style(al_nap_btn, 26); lv_obj_set_style_border_color(al_nap_btn, k->rim, 0);
  lv_obj_add_flag(al_nap_btn, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(al_nap_btn, on_card_event, LV_EVENT_CLICKED, (void *)(intptr_t)22);
  lv_obj_t *nap_l = mklabel(al_nap_btn, NX_W_SEMIBOLD, 15, k->fg); lv_label_set_text(nap_l, "Quick nap");
  place(nap_l, 0, 158, 26);

  hidden(cards_root, true);
}

/* ---- Wi-Fi keyboard & setup (preserved verbatim for reliability) ---- */
static const char *const KB_LOWER[] = {"q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "\n", "a", "s", "d", "f", "g", "h", "j", "k", "l", "\n",
                                       "ABC", "z", "x", "c", "v", "b", "n", "m", "del", "\n", "123", "space", "Join", ""};
static const char *const KB_UPPER[] = {"Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "\n", "A", "S", "D", "F", "G", "H", "J", "K", "L", "\n",
                                       "abc", "Z", "X", "C", "V", "B", "N", "M", "del", "\n", "123", "space", "Join", ""};
static const char *const KB_NUM[] = {"1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "\n", "@", "#", "$", "%", "&", "*", "-", "+", "=", "/", "\n",
                                     "#+=", ".", ",", "?", "!", "_", ":", "'", "del", "\n", "abc", "space", "Join", ""};
static const char *const KB_SYM[] = {"[", "]", "{", "}", "<", ">", "^", "~", "\\", "|", "\n", "(", ")", "\"", "`", ";", "\xE2\x82\xAC", "\xC2\xA3", "\xC2\xA5", "\xC2\xA7", "\n",
                                     "123", ".", ",", "?", "!", "_", ":", "'", "del", "\n", "abc", "space", "Join", ""};
#define KW(w) ((lv_buttonmatrix_ctrl_t)(w))
static const lv_buttonmatrix_ctrl_t KB_CTRL[] = {KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2),
  KW(3), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(3), KW(3), KW(11), KW(6) | LV_BUTTONMATRIX_CTRL_CHECKED};
static const lv_buttonmatrix_ctrl_t KB_CTRL_10[] = {KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2),
  KW(3), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(2), KW(3), KW(3), KW(11), KW(6) | LV_BUTTONMATRIX_CTRL_CHECKED};
static int kb_mode;
static void kb_set(int mode) {
  static const char *const *const MAPS[] = {KB_LOWER, KB_UPPER, KB_NUM, KB_SYM};
  kb_mode = mode; lv_buttonmatrix_set_map(wf_kb, (const char **)MAPS[mode]); lv_buttonmatrix_set_ctrl_map(wf_kb, mode >= 2 ? KB_CTRL_10 : KB_CTRL);
}
static void wf_try_join(void);
static void on_key(lv_event_t *e) {
  const char *k = lv_buttonmatrix_get_button_text(wf_kb, lv_buttonmatrix_get_selected_button(wf_kb)); (void)e;
  if (!k) return; S.last_touch = lv_tick_get();
  if (!strcmp(k, "ABC")) kb_set(1); else if (!strcmp(k, "abc")) kb_set(0); else if (!strcmp(k, "123")) kb_set(2); else if (!strcmp(k, "#+=")) kb_set(3);
  else if (!strcmp(k, "del")) lv_textarea_delete_char(wf_ta); else if (!strcmp(k, "space")) lv_textarea_add_char(wf_ta, ' ');
  else if (!strcmp(k, "Join")) wf_try_join();
  else { lv_textarea_add_text(wf_ta, k); if (kb_mode == 1) kb_set(0); }
}
static lv_obj_t *wf_button(lv_obj_t *p, int x, int w, const char *txt, bool right, bool accent, int id, lv_obj_t **label_out) {
  const nx_colors *k = S.col;
  lv_obj_t *b = lv_obj_create(p); lv_obj_remove_style_all(b); lv_obj_set_size(b, w, 56); lv_obj_set_pos(b, x, 14); lv_obj_add_flag(b, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(b, on_wifi, LV_EVENT_CLICKED, (void *)(intptr_t)id);
  lv_obj_t *l = mklabel(b, accent ? NX_W_SEMIBOLD : NX_W_MEDIUM, 18, accent ? k->acc : k->fg2); lv_label_set_text(l, txt); lv_obj_set_width(l, w);
  lv_obj_set_style_text_align(l, right ? LV_TEXT_ALIGN_RIGHT : LV_TEXT_ALIGN_LEFT, 0); lv_obj_set_pos(l, 0, 28 - lv_font_get_line_height(nx_font(NX_W_MEDIUM, 18)) / 2);
  if (label_out) *label_out = l;
  return b;
}
static void build_wifi(void) {
  const nx_colors *k = S.col;
  wf_root = mk(scr); lv_obj_set_size(wf_root, W, W); lv_obj_set_style_bg_color(wf_root, k->scr, 0); lv_obj_set_style_bg_opa(wf_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(wf_root, LV_OBJ_FLAG_CLICKABLE);
  wf_title = mklabel(wf_root, NX_W_SEMIBOLD, 18, k->fg); lv_label_set_text(wf_title, "Wi-Fi"); place(wf_title, 100, W - 200, 42); lv_label_set_long_mode(wf_title, LV_LABEL_LONG_DOT);
  wf_button(wf_root, 16, 110, "Back", false, false, 200, &wf_back_l);
  wf_button(wf_root, W - 16 - 110, 110, "Scan", true, true, 201, &wf_act_l);

  wf_scroll = lv_obj_create(wf_root); lv_obj_remove_style_all(wf_scroll); lv_obj_set_size(wf_scroll, W, W - 80); lv_obj_set_pos(wf_scroll, 0, 80);
  lv_obj_add_flag(wf_scroll, LV_OBJ_FLAG_SCROLLABLE); lv_obj_set_scroll_dir(wf_scroll, LV_DIR_VER); lv_obj_set_scrollbar_mode(wf_scroll, LV_SCROLLBAR_MODE_OFF);
  lv_obj_set_style_pad_bottom(wf_scroll, 20, 0);
  const lv_font_t *nf = nx_font(NX_W_MEDIUM, 22), *of = nx_font(NX_W_MEDIUM, 14);
  for (int i = 0; i < NX_WIFI_MAX_AP; i++) {
    lv_obj_t *r = lv_obj_create(wf_scroll); lv_obj_remove_style_all(r); wf_row[i] = r; lv_obj_set_size(r, 432, 60); lv_obj_set_pos(r, 24, 4 + i * 68);
    tile_style(r, 20); lv_obj_add_event_cb(r, on_wifi, LV_EVENT_CLICKED, (void *)(intptr_t)(210 + i));
    lv_obj_t *n = mklabel(r, NX_W_MEDIUM, 22, k->fg); wf_row_name[i] = n; lv_obj_set_style_text_align(n, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_long_mode(n, LV_LABEL_LONG_DOT);
    lv_obj_set_width(n, 240); lv_obj_set_pos(n, 22, 30 - lv_font_get_line_height(nf) / 2);
    lv_obj_t *o = mklabel(r, NX_W_MEDIUM, 14, k->fg2); wf_row_open[i] = o; lv_label_set_text(o, "Open"); lv_obj_set_style_text_align(o, LV_TEXT_ALIGN_RIGHT, 0);
    lv_obj_set_width(o, 108); lv_obj_set_pos(o, 432 - 22 - 48 - 108 - 8, 30 - lv_font_get_line_height(of) / 2);
    for (int b = 0; b < 4; b++) {
      lv_obj_t *bar = mk(r); wf_row_bar[i][b] = bar; int h = 8 + b * 5; lv_obj_set_size(bar, 6, h); lv_obj_set_pos(bar, 432 - 22 - 48 + b * 12, 40 - h);
      lv_obj_set_style_radius(bar, 3, 0); lv_obj_set_style_bg_opa(bar, LV_OPA_COVER, 0); lv_obj_set_style_bg_color(bar, k->fg3, 0);
    }
    hidden(r, true);
  }
  wf_hint = mklabel(wf_root, NX_W_REGULAR, 18, k->fg2); lv_label_set_long_mode(wf_hint, LV_LABEL_LONG_WRAP); lv_obj_set_width(wf_hint, 380); lv_obj_set_pos(wf_hint, 50, 200);
  wf_prog = lv_bar_create(wf_root); lv_obj_set_size(wf_prog, 280, 10); lv_obj_set_pos(wf_prog, 100, 272);
  lv_bar_set_range(wf_prog, 0, 100); lv_bar_set_value(wf_prog, 0, LV_ANIM_OFF);
  lv_obj_set_style_bg_color(wf_prog, k->tile, LV_PART_MAIN); lv_obj_set_style_bg_opa(wf_prog, LV_OPA_COVER, LV_PART_MAIN);
  lv_obj_set_style_radius(wf_prog, LV_RADIUS_CIRCLE, LV_PART_MAIN);
  lv_obj_set_style_bg_color(wf_prog, k->acc, LV_PART_INDICATOR); lv_obj_set_style_bg_opa(wf_prog, LV_OPA_COVER, LV_PART_INDICATOR);
  lv_obj_set_style_radius(wf_prog, LV_RADIUS_CIRCLE, LV_PART_INDICATOR);
  hidden(wf_prog, true);

  wf_ta = lv_textarea_create(wf_root); lv_obj_set_size(wf_ta, 336, 60); lv_obj_set_pos(wf_ta, 24, 88);
  lv_textarea_set_one_line(wf_ta, true); lv_textarea_set_password_mode(wf_ta, true); lv_textarea_set_max_length(wf_ta, 64); lv_textarea_set_placeholder_text(wf_ta, "Password");
  lv_obj_set_style_text_font(wf_ta, nx_font(NX_W_MEDIUM, 22), 0); lv_obj_set_style_text_color(wf_ta, k->fg, 0); lv_obj_set_style_text_color(wf_ta, k->fg3, LV_PART_TEXTAREA_PLACEHOLDER);
  lv_obj_set_style_bg_color(wf_ta, k->tile, 0); lv_obj_set_style_bg_opa(wf_ta, LV_OPA_COVER, 0); lv_obj_set_style_radius(wf_ta, 20, 0); lv_obj_set_style_border_width(wf_ta, 0, 0);
  lv_obj_set_style_pad_left(wf_ta, 20, 0); lv_obj_set_style_pad_right(wf_ta, 14, 0); lv_obj_set_style_pad_top(wf_ta, 16, 0); lv_obj_set_style_outline_width(wf_ta, 0, 0);
  lv_obj_set_style_bg_opa(wf_ta, 0, LV_PART_CURSOR); lv_obj_set_style_border_side(wf_ta, LV_BORDER_SIDE_LEFT, LV_PART_CURSOR);
  lv_obj_set_style_border_width(wf_ta, 2, LV_PART_CURSOR); lv_obj_set_style_border_color(wf_ta, k->acc, LV_PART_CURSOR); lv_obj_set_style_border_opa(wf_ta, LV_OPA_COVER, LV_PART_CURSOR);
  lv_obj_add_state(wf_ta, LV_STATE_FOCUSED); lv_obj_remove_flag(wf_ta, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_t *eye = lv_obj_create(wf_root); lv_obj_remove_style_all(eye); lv_obj_set_size(eye, 84, 60); lv_obj_set_pos(eye, 372, 88); tile_style(eye, 20);
  lv_obj_add_event_cb(eye, on_wifi, LV_EVENT_CLICKED, (void *)(intptr_t)202);
  wf_eye_l = mklabel(eye, NX_W_MEDIUM, 18, k->fg2); lv_label_set_text(wf_eye_l, "Show"); lv_obj_set_width(wf_eye_l, 84); lv_obj_set_pos(wf_eye_l, 0, 30 - lv_font_get_line_height(nx_font(NX_W_MEDIUM, 18)) / 2);
  wf_err = mklabel(wf_root, NX_W_REGULAR, 16, k->fg2); lv_obj_set_width(wf_err, 432); lv_obj_set_pos(wf_err, 24, 160); lv_label_set_text(wf_err, "");
  wf_kb = lv_buttonmatrix_create(wf_root); lv_obj_set_size(wf_kb, 472, 286); lv_obj_set_pos(wf_kb, 4, 190);
  lv_obj_set_style_bg_opa(wf_kb, 0, LV_PART_MAIN); lv_obj_set_style_border_width(wf_kb, 0, LV_PART_MAIN); lv_obj_set_style_pad_all(wf_kb, 4, LV_PART_MAIN);
  lv_obj_set_style_pad_row(wf_kb, 8, LV_PART_MAIN); lv_obj_set_style_pad_column(wf_kb, 6, LV_PART_MAIN); lv_obj_set_style_outline_width(wf_kb, 0, LV_PART_MAIN);
  lv_obj_set_style_text_font(wf_kb, nx_font(NX_W_MEDIUM, 20), LV_PART_ITEMS);
  lv_obj_set_style_bg_color(wf_kb, k->tile, LV_PART_ITEMS); lv_obj_set_style_bg_opa(wf_kb, LV_OPA_COVER, LV_PART_ITEMS); lv_obj_set_style_text_color(wf_kb, k->fg, LV_PART_ITEMS);
  lv_obj_set_style_radius(wf_kb, 14, LV_PART_ITEMS); lv_obj_set_style_border_width(wf_kb, 0, LV_PART_ITEMS); lv_obj_set_style_shadow_width(wf_kb, 0, LV_PART_ITEMS); lv_obj_set_style_outline_width(wf_kb, 0, LV_PART_ITEMS);
  lv_obj_set_style_bg_color(wf_kb, k->surface2, LV_PART_ITEMS | LV_STATE_PRESSED); lv_obj_set_style_bg_color(wf_kb, k->acc, LV_PART_ITEMS | LV_STATE_CHECKED);
  lv_obj_set_style_text_color(wf_kb, k->acc_ink, LV_PART_ITEMS | LV_STATE_CHECKED);
  kb_set(0); lv_obj_add_event_cb(wf_kb, on_key, LV_EVENT_VALUE_CHANGED, NULL);
  hidden(wf_root, true); wf_stage = WF_LIST; wf_n = 0; wf_scanning = false;
}

static void build_hello(void) {
  const nx_colors *k = S.col;
  h_title = mklabel(scr, NX_W_SEMIBOLD, 34, k->fg); place(h_title, 0, W, 298); txt_opa(h_title, 0);
  h_text = mklabel(scr, NX_W_REGULAR, 20, k->fg2); lv_label_set_long_mode(h_text, LV_LABEL_LONG_WRAP); lv_obj_set_size(h_text, 400, 64); lv_obj_set_pos(h_text, 40, 324);
  lv_obj_set_style_text_line_space(h_text, 4, 0); txt_opa(h_text, 0);
  h_btn = lv_obj_create(scr); lv_obj_remove_style_all(h_btn); lv_obj_set_size(h_btn, 300, 60); lv_obj_set_pos(h_btn, 90, 404);
  lv_obj_set_style_radius(h_btn, 30, 0); lv_obj_set_style_bg_color(h_btn, k->acc, 0); lv_obj_set_style_bg_opa(h_btn, LV_OPA_COVER, 0);
  lv_obj_add_flag(h_btn, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(h_btn, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(h_btn, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)20);
  h_btn_l = mklabel(h_btn, NX_W_SEMIBOLD, 20, k->acc_ink); lv_label_set_text(h_btn_l, "Let's begin"); lv_obj_set_width(h_btn_l, 300);
  lv_obj_set_pos(h_btn_l, 0, 30 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 20)) / 2);
  hidden(h_btn, true);
  nx_sp_init(&h_title_a, 0, 160, 24); nx_sp_init(&h_text_a, 0, 160, 24); nx_sp_init(&h_btn_a, 0, 160, 22);
}
static void hello_say(const char *title, const char *text) {
  set_text(h_title, title); nx_sp_snap(&h_title_a, 0); nx_sp_set(&h_title_a, title[0] ? 1 : 0, 160, 24);
  snprintf(h_line, sizeof h_line, "%s", text); h_typed = 0; set_text(h_text, ""); nx_sp_snap(&h_text_a, 1);
  if (text[0]) { E.speaking = true; S.speaking = true; after(30, EV_H_TYPE, 0); }
}

static void build_island_pair(void) {
  const nx_colors *k = S.col;
  island = mk(scr); lv_obj_set_height(island, 42); lv_obj_set_width(island, LV_SIZE_CONTENT); lv_obj_set_style_radius(island, 21, 0);
  lv_obj_set_style_bg_color(island, k->surface2, 0); lv_obj_set_style_bg_opa(island, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(island, 1, 0); lv_obj_set_style_border_color(island, k->border, 0); lv_obj_set_style_border_opa(island, LV_OPA_80, 0);
  lv_obj_set_flex_flow(island, LV_FLEX_FLOW_ROW); lv_obj_set_flex_align(island, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
  lv_obj_set_style_pad_left(island, 12, 0); lv_obj_set_style_pad_right(island, 18, 0); lv_obj_set_style_pad_column(island, 9, 0);
  island_circ = mk(island); lv_obj_set_size(island_circ, 24, 24); lv_obj_set_style_radius(island_circ, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(island_circ, LV_OPA_COVER, 0);
  nx_icon_create(&ic_island, island_circ, NX_IC_CHECK, 14); lv_obj_set_pos(ic_island.root, 5, 5);
  island_txt = mklabel(island, NX_W_SEMIBOLD, 15, k->fg); lv_obj_set_width(island_txt, LV_SIZE_CONTENT); hidden(island, true);

  pair_root = mk(scr); lv_obj_set_size(pair_root, W, W); lv_obj_set_style_bg_color(pair_root, k->scr, 0); lv_obj_set_style_bg_opa(pair_root, LV_OPA_COVER, 0);
  pair_title = mklabel(pair_root, NX_W_LIGHT, 30, k->fg); lv_label_set_text(pair_title, "Set up with your phone"); place(pair_title, 0, W, 70);
  pair_card = mk(pair_root); lv_obj_set_size(pair_card, 196, 196); lv_obj_set_pos(pair_card, 142, 118); lv_obj_set_style_radius(pair_card, 18, 0); lv_obj_set_style_bg_color(pair_card, lv_color_hex(0xFFFFFF), 0); lv_obj_set_style_bg_opa(pair_card, LV_OPA_COVER, 0);
#if LV_USE_QRCODE
  pair_qr = lv_qrcode_create(pair_card); lv_qrcode_set_size(pair_qr, 168); lv_qrcode_set_dark_color(pair_qr, lv_color_hex(0x111114)); lv_qrcode_set_light_color(pair_qr, lv_color_hex(0xFFFFFF)); lv_obj_set_pos(pair_qr, 14, 14);
#else
  pair_qr = NULL;
#endif
  pair_code_lbl = mklabel(pair_root, NX_W_MEDIUM, 22, k->acc); lv_obj_set_style_text_letter_space(pair_code_lbl, 3, 0); place(pair_code_lbl, 0, W, 350);
  pair_cap = mklabel(pair_root, NX_W_REGULAR, 18, k->fg2); lv_label_set_text(pair_cap, "Open the NOCTIS app and scan."); place(pair_cap, 0, W, 392);
  pair_wifi_btn = lv_obj_create(pair_root); lv_obj_remove_style_all(pair_wifi_btn); lv_obj_set_size(pair_wifi_btn, 280, 44); lv_obj_set_pos(pair_wifi_btn, 100, 418); tile_style(pair_wifi_btn, 22);
  lv_obj_add_event_cb(pair_wifi_btn, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)9);
  lv_obj_t *pwl = mklabel(pair_wifi_btn, NX_W_SEMIBOLD, 18, k->fg); lv_label_set_text(pwl, "Set up Wi-Fi here"); lv_obj_set_width(pwl, 280);
  lv_obj_set_pos(pwl, 0, 22 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 18)) / 2);
  hidden(pair_root, true);
}

/* ============================================================ mode transitions & 60Hz slides */
static void eye_color(int key) { S.eye_key = key; }
static void eyes_to(nx_preset p, float k, float c, int stagger, float closed, float ck, float cc) {
  nx_pose2 pose; nx_eyes_pose(&E, p, &pose); nx_goto_opts o = {.k = k, .c = c, .ck = ck, .cc = cc, .closed = closed, .op = 1, .stagger_ms = stagger};
  nx_eyes_to(&E, &pose, &o, lv_tick_get());
}
static void stop_alarm_sound(void) { if (S.hal.alarm_sound) S.hal.alarm_sound(false, false); }
static bool on_opaque_sheet(void) {
  return S.m == M_CONTROLS || S.m == M_CARDS || S.m == M_HUB || S.m == M_POMO || S.m == M_WEATHER || S.m == M_STOPWATCH || S.m == M_EMO || S.m == M_WIFI || S.m == M_PAIR;
}

static void set_mode(mode_t_ m) {
  if (S.m == M_ALARM && m != M_ALARM) { stop_alarm_sound(); stop_holding = false; hidden(alarm_root, true); }
  if (m != M_IDLE && emo_playing) { emo_playing = false; emo_cd_on = false; emo_single_shot = false; if (emo_cd_lbl) hidden(emo_cd_lbl, true); }
  S.m = m; S.last_touch = lv_tick_get();
  nx_eyes_end_beh(&E); nx_eyes_reset_timers(&E, lv_tick_get(), (uint32_t)nx_eyes_rand(&E, 2500, 4500));
  E.allow_beh = (m == M_IDLE); E.breathe = false; E.bob = false; E.face = true;
  E.blink_mode = (m == M_IDLE || m == M_CLOCK || m == M_VOICE || m == M_BRIEF || m == M_HELLO) ? 1 : 0;
  E.evening = false; E.pressing = false; E.speaking = false;
  S.listening = false; S.speaking = false; S.thinking = false;
}
static void cancel_flows(void) {
  S.flow++; S.alarm_ready = false; S.opening = false; S.listening = false; S.speaking = false; S.thinking = false;
  if (jobs) {
    for (int i = 0; i < 32; i++) {
      if (jobs[i].used && jobs[i].tok != 0xFFFFFFFFu && jobs[i].tok != S.flow) jobs[i].used = false;
    }
  }
  if (S.hal.speak_stop) S.hal.speak_stop();
  if (S.hal.voice_cancel && S.m == M_VOICE) S.hal.voice_cancel();
  nx_sp_set(&vq_a, 0, 300, 30); nx_sp_set(&va_a, 0, 300, 30); nx_sp_set(&glance_a, 0, 300, 30);
}

static bool sheet_slide_dir(lv_obj_t *obj, int dir) {
  if (paused || lv_screen_active() != scr) return false;
  if (!S.hal.sheet_slide_dir && !S.hal.sheet_slide) return false;
  if (obj) { lv_obj_set_y(obj, 0); hidden(obj, false); }
  else {
    hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true);
    hidden(wx_root, true); hidden(sw_root, true); hidden(emo_root, true); hidden(wf_root, true); hidden(pair_root, true);
    for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 1);
    render(0, lv_tick_get());
  }
  lv_obj_update_layout(lv_screen_active());
  if (S.hal.sheet_slide_dir) return S.hal.sheet_slide_dir(obj, dir);
  return S.hal.sheet_slide(obj, dir > 0);
}

static void go_idle(void) {
  mode_t_ prev = S.m;
  cancel_flows(); S.follow = false;
  nx_phase ph = cur_phase();
  eye_color(ph == NX_PH_EVENING ? NX_EYE_EVENING : NX_EYE_DAY);
  set_mode(M_IDLE); E.evening = (ph == NX_PH_EVENING);
  eyes_to(ph == NX_PH_EVENING ? NX_PRE_IDLE_EVENING : NX_PRE_IDLE, 160, 22, 50, 0, 120, 20);
  S.last_phase = ph; update_texts();
  if (prev == M_CONTROLS) sheet_slide_dir(NULL, -2);
  else if (prev == M_CARDS || prev == M_WIFI || prev == M_PAIR) sheet_slide_dir(NULL, -1);
}
static void go_sleep(void) {
  mode_t_ prev = S.m; S.stay_awake = false;
  cancel_flows(); S.follow = false;
  eye_color(NX_EYE_NIGHT); set_mode(M_SLEEP);
  eyes_to(NX_PRE_SLEEP, 65, 16, 75, 1, 45, 14);
  S.last_phase = NX_PH_NIGHT;
  if (!S.sleep_start) S.sleep_start = now_epoch();
  update_texts();
  if (prev == M_CONTROLS) sheet_slide_dir(NULL, -2);
  else if (prev == M_CARDS || prev == M_WIFI || prev == M_PAIR) sheet_slide_dir(NULL, -1);
}
static void go_rest(void) { if (cur_phase() == NX_PH_NIGHT && !S.stay_awake) go_sleep(); else go_idle(); }
static void mark_awake(void) {
  S.manual_sleep = false; S.sleep_start = 0;
  S.stay_awake = (cur_phase() == NX_PH_NIGHT);
  if (S.hal.night_end) S.hal.night_end();
}

/* ---- 3-Second Glance Cycle: Time (eyes morph into colon `:`) -> Weather (reacting NOCTIS!) -> Calendar -> Pure Eyes ---- */
static void glance_eyes_for(int kind) {
  nx_sp_snap(&E.lidT, 0); nx_sp_snap(&E.lidB, 0); nx_sp_snap(&E.sq, 0); nx_sp_snap(&E.tilt, 0);
  if (kind == 0) {
    /* Morph NOCTIS's two eyes right into the crisp center colon dots between HH and MM! */
    E.face = false;
    eyes_to(NX_PRE_COLON, 210, 24, 40, 0, 140, 20);
    eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DAY);
  } else {
    E.face = true;
    eyes_to(NX_PRE_GLANCE, 185, 22, 30, 0, 140, 20);
    if (kind == 2 && S.wx.valid) {
      bool cool = wx_is_cool();
      eye_color(cool ? NX_EYE_THINK : NX_EYE_HAPPY);
    } else {
      eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DAY);
    }
  }
}

static void start_glance(void) {
  if (S.hal.brief_hint) S.hal.brief_hint();
  cancel_flows(); S.follow = false;
  set_mode(M_CLOCK);
  S.glance_n = 0;
  S.glance_seq[S.glance_n++] = 0;                 /* 0: Time (eyes morph to colon dots!) */
  S.glance_seq[S.glance_n++] = 2;                 /* 2: Weather (tap again -> reacting NOCTIS!) */
  S.glance_seq[S.glance_n++] = 1;                 /* 1: Calendar */
  S.glance_i = 0;
  S.glance_t0 = lv_tick_get();
  glance_eyes_for(S.glance_seq[0]);
  nx_sp_snap(&glance_a, 0); nx_sp_set(&glance_a, 1, 210, 24);
  glance_fill();
}

static void advance_glance(void) {
  if (S.m != M_CLOCK) return;
  S.glance_i++;
  if (S.glance_i >= S.glance_n) { E.face = true; go_rest(); return; }
  S.glance_t0 = lv_tick_get();
  glance_eyes_for(S.glance_seq[S.glance_i]);
  glance_fill();
}

static void open_controls(void) {
  bool slide = !on_opaque_sheet();
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_CONTROLS); ctl_refresh(); swiped = false; sync_sheet_aurora();
  hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true);
  hidden(wx_root, true); hidden(sw_root, true); hidden(wf_root, true); hidden(pair_root, true);
  if (slide) sheet_slide_dir(controls, 2); else hidden(controls, false);
}

static void open_cards(void) {
  mode_t_ prev = S.m;
  bool slide = !on_opaque_sheet();
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_CARDS);
  cards_refresh(); swiped = false; sync_sheet_aurora();
  hidden(controls, true); hidden(hub_root, true); hidden(pomo_root, true);
  hidden(wx_root, true); hidden(sw_root, true); hidden(wf_root, true); hidden(pair_root, true);
  if (prev == M_HUB && S.hal.page_slide) {
    hidden(cards_root, false);
    lv_obj_update_layout(lv_screen_active());
    S.hal.page_slide(-1);
  } else if (slide) {
    sheet_slide_dir(cards_root, 1);
  } else {
    hidden(cards_root, false);
  }
}

static void go_pair(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_PAIR);
  if (S.pair_code[0]) {
    lv_label_set_text(pair_code_lbl, S.pair_code);
#if LV_USE_QRCODE
    if (pair_qr) { char pl[64]; snprintf(pl, sizeof pl, "noctis://pair?c=%s", S.pair_code); lv_qrcode_update(pair_qr, pl, strlen(pl)); }
#endif
  }
}

static uint32_t boot_t0;
static void boot(void) {
  cancel_flows(); set_mode(M_BOOT); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  S.last_tick_ms = lv_tick_get();
  after(900, EV_BOOT_OPEN, 0); after(1300, EV_BOOT_BLINK, 0); after(1700, EV_BOOT_END, 0);
}

/* ---- Alarm Ringing ---- */
static uint32_t alarm_t0;
static void fire_alarm(void) {
  alarm_t0 = lv_tick_get(); stop_holding = false;
  cancel_flows(); S.manual_sleep = false; nx_snooze_clear(&S.snooze); S.fired_min = (int64_t)(now_epoch() / 60);
  for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_ALARM); S.alarm_ready = true;
  hidden(controls, true); hidden(cards_root, true); hidden(glance_root, true);
  hidden(alarm_root, false); lv_obj_move_foreground(alarm_root);
  size_if(btn_stop_fill, 0, 58); set_text(btn_stop_lbl, "Hold to stop");
  int smin = nx_snooze_minutes(S.hal.snooze_minutes ? S.hal.snooze_minutes() : 9);
  char sb[32]; snprintf(sb, sizeof sb, "Snooze · %d min", smin); set_text(btn_snooze_lbl, sb);
  struct tm t; now_tm(&t); char hm[16]; nx_fmt_min(hm, sizeof hm, nx_minutes(&t), S.cfg.clock24);
  set_text(al_ring_time, hm);
  if (S.hal.alarm_sound && S.cfg.sound) S.hal.alarm_sound(true, S.cfg.ramp);
}

/* ---- Morning Briefing & Calendar Helpers ---- */
static void fmt_int_deg(char *o, size_t n, float t) { snprintf(o, n, "%d°", (int)lroundf(t)); }
static bool next_event(const struct tm *now, nx_event *out, int *days, int *left_min) {
  time_t ne = now_epoch(), day0 = ne - (now->tm_hour * 3600 + now->tm_min * 60 + now->tm_sec); int pick = -1, pd = 0;
  for (int i = 0; i < S.nev; i++) {
    time_t st = S.ev[i].start;
    if (S.ev[i].allday ? st + 86400 <= ne : st <= ne) continue;
    int d = st < day0 ? 0 : (int)((st - day0) / 86400);
    if (pick < 0) { pick = i; pd = d; if (!S.ev[i].allday || d > 0) break; continue; }
    if (!S.ev[i].allday && d == 0) { pick = i; pd = d; }
    break;
  }
  if (pick < 0) return false;
  *out = S.ev[pick]; *days = pd; *left_min = S.ev[pick].allday ? 0 : (int)((S.ev[pick].start - ne) / 60); return true;
}
static void event_texts(const nx_event *ev, int days, int left, char *lab, size_t ln, char *big, size_t bn, char *sub, size_t sn) {
  static const char *D[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
  static const char *M[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
  struct tm a; time_t st = ev->start; localtime_r(&st, &a);
  if (days == 0) snprintf(lab, ln, ev->allday ? "Today" : "Next up"); else if (days == 1) snprintf(lab, ln, "Tomorrow");
  else if (days < 7) snprintf(lab, ln, "%s", D[a.tm_wday % 7]); else snprintf(lab, ln, "%.3s %d %s", D[a.tm_wday % 7], a.tm_mday, M[a.tm_mon % 12]);
  if (ev->allday) snprintf(big, bn, "All day"); else nx_fmt_min(big, bn, nx_minutes(&a), S.cfg.clock24);
  if (ev->allday) sub[0] = 0;
  else if (days == 0) { char d[24]; nx_fmt_dur(d, sizeof d, left); snprintf(sub, sn, "in %s", d); }
  else snprintf(sub, sn, "First event of the day");
}

static char brief_say[260]; static uint32_t brief_t0; static bool brief_armed; static const uint32_t BRIEF_MIN = 4400;
static void card_fill_brief(int kind, char *say, size_t sn) {
  struct tm t; now_tm(&t); char a[64], b[64]; const nx_colors *k = S.col;
  if (kind == 1) {
    bool cool = wx_is_cool();
    lv_color_t acc = cool ? k->edge_listen : k->amber;
    set_text(b_wx_city, S.cfg.city[0] ? S.cfg.city : "LOCAL WEATHER");
    apply_text_color(b_wx_city, acc);
    lv_obj_set_style_image_recolor(b_wx_icon, acc, 0);
    fmt_int_deg(a, sizeof a, S.wx.t); set_text(b_wx_temp, a);
    const char *cond = S.over.weather[0] ? S.over.weather : (S.wx.cond[0] ? S.wx.cond : "Clear");
    set_text(b_wx_cond, cond);
    snprintf(a, sizeof a, "%d°", (int)lroundf(S.wx.hi)); set_text(b_wx_hi, a);
    snprintf(b, sizeof b, "%d°", (int)lroundf(S.wx.lo)); set_text(b_wx_lo, b);
    snprintf(say, sn, "%s. %d degrees now, up to %d.", cond, (int)lroundf(S.wx.t), (int)lroundf(S.wx.hi));
  } else if (kind == 2) {
    nx_event ev; int days, left;
    nx_icon_color(&ic_b_cal, k->indigo, k->scr);
    if (next_event(&t, &ev, &days, &left)) {
      char lab[24]; event_texts(&ev, days, left, lab, sizeof lab, a, sizeof a, b, sizeof b);
      set_text(b_ev_eyebrow, lab);
      set_text(b_ev_time, a);
      set_text(b_ev_title, ev.title);
      set_text(b_ev_eta, b);
      snprintf(say, sn, "%s, %s.", lab, ev.title);
    } else {
      set_text(b_ev_eyebrow, "TODAY");
      set_text(b_ev_time, "Free");
      set_text(b_ev_title, "Clear schedule ahead");
      set_text(b_ev_eta, "No events on calendar");
      snprintf(say, sn, "Nothing planned today.");
    }
    if (S.nev > 1) {
      struct tm e2; localtime_r(&S.ev[1].start, &e2);
      char hm[16]; nx_fmt_min(hm, sizeof hm, e2.tm_hour * 60 + e2.tm_min, S.cfg.clock24);
      snprintf(b, sizeof b, "Later  ·  %s  %.26s", hm, S.ev[1].title);
      set_text(b_ev_next_lbl, b);
    } else {
      set_text(b_ev_next_lbl, "Nothing else scheduled today");
    }
  } else {
    int obs = 0, tot = 0, q = 0; bool valid = S.hal.room_summary && S.hal.room_summary(&obs, &tot, &q);
    nx_icon_color(&ic_b_bed, k->teal, k->scr);
    set_text(b_rm_eyebrow, "LAST NIGHT");
    if (valid && obs >= 120) {
      int pct = (100 * q + obs / 2) / obs;
      snprintf(a, sizeof a, "%d%%", pct); set_text(b_rm_pct, a);
      set_text(b_rm_sub, "quiet room");
      lv_bar_set_value(b_rm_bar, pct > 100 ? 100 : (pct < 0 ? 0 : pct), LV_ANIM_OFF);
      nx_fmt_dur(b, sizeof b, obs / 60);
      snprintf(a, sizeof a, "Of %.26s observed  ·  Room sound estimate", b);
      set_text(b_rm_note_lbl, a);
      snprintf(say, sn, "The room was quiet for %d percent of the night.", pct);
    } else {
      set_text(b_rm_pct, "--");
      set_text(b_rm_sub, "not enough readings");
      lv_bar_set_value(b_rm_bar, 0, LV_ANIM_OFF);
      set_text(b_rm_note_lbl, "Keep NOCTIS bedside overnight for room sound summary");
      snprintf(say, sn, "No room readings.");
    }
  }
}
static void brief_hide_all(void) {
  hidden(b_hello, true); hidden(b_date, true); hidden(b_sum_card, true);
  hidden(b_wx_card, true); hidden(b_wx_hi_card, true); hidden(b_wx_lo_card, true);
  hidden(b_ev_card, true); hidden(b_ev_next_card, true);
  hidden(b_rm_card, true); hidden(b_rm_note_card, true);
}
static void show_brief_card(void) {
  int kind = S.brief_kind[S.brief_i]; struct tm t; now_tm(&t);
  brief_hide_all();
  if (kind == 0) {
    char d[40], sum[96] = ""; nx_long_date(d, sizeof d, &t);
    const char *g = S.over.greeting[0] ? S.over.greeting : (t.tm_hour < 12 ? "Good morning." : t.tm_hour < 18 ? "Good afternoon." : "Good evening.");
    set_text(b_hello, g); set_text(b_date, S.over.date[0] ? S.over.date : d);
    if (S.wx.valid) {
      snprintf(sum, sizeof sum, "%d° %.16s", (int)lroundf(S.wx.t), S.wx.cond[0] ? S.wx.cond : "Clear");
    }
    nx_event ev; int dd = 0, l = 0;
    if (next_event(&t, &ev, &dd, &l) && dd <= 1) {
      struct tm e1; localtime_r(&ev.start, &e1);
      char hm[16]; nx_fmt_min(hm, sizeof hm, e1.tm_hour * 60 + e1.tm_min, S.cfg.clock24);
      size_t sl = strlen(sum);
      snprintf(sum + sl, sizeof sum - sl, "%sNext %s", sl ? "  ·  " : "", hm);
    }
    set_text(b_sum_lbl, sum[0] ? sum : "Ready for a great day");
    hidden(b_hello, false); hidden(b_date, false); hidden(b_sum_card, false);
    snprintf(brief_say, sizeof brief_say, "%s", S.over.speech[0] ? S.over.speech : g);
    eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20);
    after(500, EV_LID_B, 1); after(1600, EV_LID_B, 0);
  } else if (kind == 1) {
    card_fill_brief(1, brief_say, sizeof brief_say);
    hidden(b_wx_card, false); hidden(b_wx_hi_card, false); hidden(b_wx_lo_card, false);
    nx_sp_snap(&E.lidB, 0); nx_sp_snap(&E.lidT, 0); nx_sp_set(&E.lift, 0, 0, 0); eyes_to(NX_PRE_HEADER, 170, 24, 40, 0, 120, 20);
  } else if (kind == 2) {
    card_fill_brief(2, brief_say, sizeof brief_say);
    hidden(b_ev_card, false); hidden(b_ev_next_card, false);
    nx_sp_snap(&E.lidB, 0); nx_sp_snap(&E.lidT, 0); nx_sp_set(&E.lift, 0, 0, 0); eyes_to(NX_PRE_HEADER, 170, 24, 40, 0, 120, 20);
  } else {
    card_fill_brief(3, brief_say, sizeof brief_say);
    hidden(b_rm_card, false); hidden(b_rm_note_card, false);
    nx_sp_snap(&E.lidB, 0); nx_sp_snap(&E.lidT, 0); nx_sp_set(&E.lift, 0, 0, 0); eyes_to(NX_PRE_HEADER, 170, 24, 40, 0, 120, 20);
  }
  int n = S.brief_n, tw = n * 40 + (n - 1) * 8, x0 = (W - tw) / 2;
  for (int i = 0; i < 4; i++) {
    hidden(segs[i], i >= n); pos_if(segs[i], x0 + i * 48, 22);
    size_if(segf[i], i < S.brief_i ? 40 : 0, 3);
  }
  sync_sheet_aurora();
  nx_sp_snap(&brief_a, 0); nx_sp_set(&brief_a, 1, 200, 24);
  S.last_touch = lv_tick_get();
}
static void next_brief(void) {
  S.brief_i++; if (S.hal.speak_stop) S.hal.speak_stop();
  if (S.brief_i >= S.brief_n) { S.manual_sleep = false; S.sleep_start = 0; go_rest(); return; }
  show_brief_card(); brief_t0 = lv_tick_get(); brief_armed = true;
  after(350, EV_BRIEF_SAY, S.brief_i); after(16000, EV_BRIEF_ADV, S.brief_i);
}
static void brief_advance(int idx) {
  if (idx != S.brief_i || !brief_armed) return; brief_armed = false;
  if (S.brief_i >= 0 && S.brief_i < 4) size_if(segf[S.brief_i], 40, 3);
  after(320, EV_BRIEF_NEXT, 0);
}
static void briefing(void) {
  cancel_flows(); S.follow = false; eye_color(NX_EYE_DAY); set_mode(M_BRIEF); S.brief_n = 0; S.brief_kind[S.brief_n++] = 0;
  nx_sp_set(&dawn_a, .35f, 100, 18);
  if (S.wx.valid) S.brief_kind[S.brief_n++] = 1;
  { struct tm t; now_tm(&t); nx_event ev; int dd, l; if (next_event(&t, &ev, &dd, &l) && dd <= 1) S.brief_kind[S.brief_n++] = 2; }
  int obs = 0, tot = 0, q = 0; if (S.hal.room_summary && S.brief_n < 4 && S.hal.room_summary(&obs, &tot, &q)) S.brief_kind[S.brief_n++] = 3;
  S.brief_i = -1; if (S.hal.brief_hint) S.hal.brief_hint();
  next_brief();
}

/* ---- Voice (Zero-Lag 3-State 60 FPS Choreography) ---- */
static bool ai_live; static nx_ai_state ai_st; static uint32_t note_until; static int toast_id;
static void voice_enter(void) {
  cancel_flows(); S.follow = false;
  set_mode(M_VOICE); S.listening = true; S.thinking = false; S.speaking = false;
  eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DAY);
  eyes_to(NX_PRE_VOICE, 175, 22, 35, 0, 140, 20);
  set_text(lbl_vq, ""); set_text(lbl_va, ""); S.qa_q[0] = S.qa_a[0] = S.qa_say[0] = 0;
  nx_sp_snap(&edge_a, 0); nx_sp_set(&edge_a, 1.f, 170, 22);
  voice_move_next = lv_tick_get() + 700;
}
static void ask(void) {
  haptic(20);
  voice_enter();
  if (S.hal.voice_listen) {
    S.hal.voice_listen();
    /* Safety net: if backend stays IDLE (e.g. Wi-Fi down), exit M_VOICE instead of hanging forever. */
    after(10000, EV_VOICE_END, 0);
  } else nx_os_voice_result("", "Voice isn't set up yet.", "");
}
static void toast(const char *msg, nx_icon_kind ic) {
  const nx_colors *k = S.col;
  lv_color_t badge = ic == NX_IC_CHECK ? k->green : (ic == NX_IC_MOON || ic == NX_IC_BED ? k->indigo : k->amber);
  set_text(island_txt, msg); nx_icon_set_kind(&ic_island, ic);
  apply_bg_color(island_circ, badge); nx_icon_color(&ic_island, k->acc_ink, badge);
  pos_if(ic_island.root, 5, 5); hidden(island, false); lv_obj_update_layout(island);
  int iw = lv_obj_get_width(island);
  pos_if(island, (W - iw) / 2, 14);
  lv_obj_move_foreground(island);
  nx_sp_snap(&island_a, 0); nx_sp_set(&island_a, 1, 300, 20);
  after_any(2400, EV_TOAST_OFF, ++toast_id);
}
void nx_os_toast(const char *msg, int icon) { if (S.ready) toast(msg, (nx_icon_kind)icon); }

/* ---- Wi-Fi helpers ---- */
static int rssi_bars(int rssi) { return rssi > -55 ? 4 : rssi > -67 ? 3 : rssi > -78 ? 2 : 1; }
static void wf_stage_show(int st) {
  wf_stage = st; bool list = st == WF_LIST, pass = st == WF_PASS, busy = st == WF_BUSY;
  hidden(wf_scroll, !list); hidden(wf_ta, !pass); hidden(wf_kb, !pass); hidden(wf_err, !pass); hidden(lv_obj_get_parent(wf_eye_l), !pass);
  hidden(wf_hint, pass); hidden(wf_prog, !busy); hidden(lv_obj_get_parent(wf_act_l), busy);
  if (busy) { wf_busy_t0 = lv_tick_get(); lv_bar_set_value(wf_prog, 12, LV_ANIM_OFF); }
  set_text(wf_title, list ? "Wi-Fi" : wf_ssid); set_text(wf_act_l, list ? "Scan" : "Join");
}
static void wf_fill(void) {
  for (int i = 0; i < NX_WIFI_MAX_AP; i++) {
    if (i >= wf_n) { hidden(wf_row[i], true); continue; }
    hidden(wf_row[i], false); set_text(wf_row_name[i], wf_ap[i].ssid);
    if (wf_ap[i].connected) {
      set_text(wf_row_open[i], "Connected"); apply_text_color(wf_row_open[i], S.col->acc); hidden(wf_row_open[i], false);
      apply_border_color(wf_row[i], S.col->acc);
    } else if (wf_ap[i].saved) {
      set_text(wf_row_open[i], "Saved"); apply_text_color(wf_row_open[i], S.col->fg2); hidden(wf_row_open[i], false);
      apply_border_color(wf_row[i], S.col->border);
    } else if (!wf_ap[i].secure) {
      set_text(wf_row_open[i], "Open"); apply_text_color(wf_row_open[i], S.col->fg2); hidden(wf_row_open[i], false);
      apply_border_color(wf_row[i], S.col->border);
    } else {
      hidden(wf_row_open[i], true);
      apply_border_color(wf_row[i], S.col->border);
    }
    int nb = rssi_bars(wf_ap[i].rssi);
    for (int b = 0; b < 4; b++) apply_bg_color(wf_row_bar[i][b], b < nb ? (wf_ap[i].connected ? S.col->acc : S.col->fg) : S.col->fg3);
  }
  if (wf_stage != WF_LIST) return;
  if (wf_scanning && !wf_n) set_text(wf_hint, "Looking for networks...");
  else if (!wf_n) set_text(wf_hint, "No networks found.\nTap Scan to try again.");
  else set_text(wf_hint, "");
  hidden(wf_hint, wf_n > 0); set_text(wf_act_l, wf_scanning ? "Scanning" : "Scan");
}
static void wf_start_scan(void) {
  wf_n = 0; wf_scanning = true; lv_obj_scroll_to_y(wf_scroll, 0, LV_ANIM_OFF); wf_fill();
  after_any(30000, EV_WF_SCAN_TIMEOUT, ++wf_scan_id);
  if (S.hal.wifi_scan) S.hal.wifi_scan(); else { wf_scanning = false; wf_fill(); }
}
static void open_wifi(mode_t_ from) {
  wf_from = from; cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_WIFI); hidden(controls, true); hidden(cards_root, true); hidden(pair_root, true); hidden(wf_root, false);
  wf_stage_show(WF_LIST); wf_start_scan();
}
static void wf_clear(void) { wf_pass[0] = 0; lv_textarea_set_text(wf_ta, ""); set_text(wf_err, ""); }
static void wf_leave(void) {
  wf_clear(); wf_scanning = false; wf_scan_id++; wf_join_id++;
  if (wf_from == M_PAIR && S.pair_code[0]) go_pair(); else go_rest();
  if (S.hal.wifi_closed) S.hal.wifi_closed();
}
static void wf_join(const char *ssid, const char *pass) {
  if (ssid && ssid != wf_ssid) snprintf(wf_ssid, sizeof wf_ssid, "%s", ssid);
  if (pass && pass != wf_pass) snprintf(wf_pass, sizeof wf_pass, "%s", pass);
  wf_stage_show(WF_BUSY); char b[64]; snprintf(b, sizeof b, "Connecting to %s...", wf_ssid); set_text(wf_hint, b);
  after_any(20000, EV_WF_JOIN_TIMEOUT, ++wf_join_id);
  if (S.hal.wifi_connect) S.hal.wifi_connect(wf_ssid, wf_pass); else nx_os_wifi_status("connected", wf_ssid);
}
static void wf_failed(void) {
  wf_stage_show(wf_secure ? WF_PASS : WF_LIST);
  if (wf_secure) { set_text(wf_err, "Couldn't join. Check the password."); lv_obj_add_state(wf_ta, LV_STATE_FOCUSED); }
  else { wf_fill(); toast("Couldn't join", NX_IC_OFF); }
}
static void wf_pick(int i) {
  if (i < 0 || i >= wf_n) return;
  if (wf_ap[i].connected) {
    char b[56]; snprintf(b, sizeof b, "Already connected to %s", wf_ap[i].ssid);
    toast(b, NX_IC_CHECK);
    return;
  }
  snprintf(wf_ssid, sizeof wf_ssid, "%s", wf_ap[i].ssid); wf_secure = wf_ap[i].secure;
  /* Saved or open networks join immediately with the animated progress bar (no password re-entry!). */
  if (!wf_secure || wf_ap[i].saved) { wf_join(wf_ssid, ""); return; }
  wf_clear(); wf_show_pw = false; lv_textarea_set_password_mode(wf_ta, true); set_text(wf_eye_l, "Show");
  wf_stage_show(WF_PASS); kb_set(0); lv_obj_add_state(wf_ta, LV_STATE_FOCUSED);
}
static void wf_try_join(void) {
  const char *p = lv_textarea_get_text(wf_ta);
  if (!p || strlen(p) < 8) { set_text(wf_err, "Password needs at least 8 characters"); return; }
  wf_join(wf_ssid, p);
}
static void on_wifi(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e); S.last_touch = lv_tick_get(); tick_snd();
  if (id == 200) { if (wf_stage == WF_PASS) { wf_clear(); wf_stage_show(WF_LIST); wf_fill(); } else wf_leave(); }
  else if (id == 201) { if (wf_stage == WF_LIST) wf_start_scan(); else if (wf_stage == WF_PASS) wf_try_join(); }
  else if (id == 202) { wf_show_pw = !wf_show_pw; lv_textarea_set_password_mode(wf_ta, !wf_show_pw); set_text(wf_eye_l, wf_show_pw ? "Hide" : "Show"); }
  else if (id >= 210 && id < 210 + NX_WIFI_MAX_AP) wf_pick(id - 210);
}
void nx_os_wifi_scan_result(const nx_ap *ap, int n) {
  if (!S.ready) return; wf_scanning = false; wf_scan_id++; if (n > NX_WIFI_MAX_AP) n = NX_WIFI_MAX_AP; if (n < 0) n = 0;
  wf_n = n; if (n) memcpy(wf_ap, ap, sizeof(nx_ap) * (size_t)n);
  if (S.m == M_WIFI && wf_stage == WF_LIST) wf_fill();
}
void nx_os_wifi_status(const char *state, const char *ssid) {
  if (!S.ready || !state) return;
  if (!strcmp(state, "connecting")) {
    char b[64]; snprintf(b, sizeof b, "Connecting to %s...", ssid && ssid[0] ? ssid : wf_ssid);
    set_text(wf_hint, b); if (wf_stage != WF_BUSY) wf_stage_show(WF_BUSY);
  } else if (!strcmp(state, "saved")) {
    wf_join_id++; snprintf(S.cfg.wifi_ssid, sizeof S.cfg.wifi_ssid, "%s", ssid ? ssid : wf_ssid);
    set_text(wf_hint, "Saved — reconnecting..."); wf_stage_show(WF_BUSY); wf_clear();
  } else if (!strcmp(state, "connected")) {
    wf_join_id++; S.wifi = true; snprintf(S.cfg.wifi_ssid, sizeof S.cfg.wifi_ssid, "%s", ssid ? ssid : wf_ssid);
    if (wf_prog) lv_bar_set_value(wf_prog, 100, LV_ANIM_OFF);
    char b[48]; snprintf(b, sizeof b, "Joined %s", S.cfg.wifi_ssid); wf_clear(); go_rest(); toast(b, NX_IC_CHECK);
  } else if (!strcmp(state, "failed")) { if (wf_stage == WF_BUSY) { wf_join_id++; wf_failed(); } }
}

/* ============================================================ UI refresh helpers */
static void glance_fill(void) {
  if (!glance_root) return;
  const nx_colors *k = S.col;
  int kind = (S.glance_i >= 0 && S.glance_i < S.glance_n) ? S.glance_seq[S.glance_i] : 0;
  hidden(gl_time_box, kind != 0); hidden(gl_cal_box, kind != 1); hidden(gl_wx_box, kind != 2);

  struct tm t; now_tm(&t); char b[64];
  if (kind == 0) {
    int mins = nx_minutes(&t);
    int h = mins / 60, m = mins % 60;
    if (!S.cfg.clock24) { h = h % 12; if (!h) h = 12; }
    snprintf(b, sizeof b, S.cfg.clock24 ? "%02d" : "%d", h);
    set_text(gl_hh_lbl, b); apply_text_color(gl_hh_lbl, k->fg);
    snprintf(b, sizeof b, "%02d", m);
    set_text(gl_mm_lbl, b); apply_text_color(gl_mm_lbl, k->fg);
    if (S.cfg.alarm_on) {
      char hm[16]; nx_fmt_min(hm, sizeof hm, nx_alarm_min(&S.cfg), S.cfg.clock24);
      snprintf(b, sizeof b, "Alarm · %s", hm);
      set_text(gl_time_pill_lbl, b); apply_text_color(gl_time_pill_lbl, k->amber);
    } else {
      set_text(gl_time_pill_lbl, "No alarm set"); apply_text_color(gl_time_pill_lbl, k->fg2);
    }
    lv_obj_update_layout(gl_time_pill);
    pos_if(gl_time_pill, (W - lv_obj_get_width(gl_time_pill)) / 2, 162);
  } else if (kind == 1) {
    nx_event ev; int days, left;
    if (next_event(&t, &ev, &days, &left)) {
      char lab[24], tb[16], sub[64]; event_texts(&ev, days, left, lab, sizeof lab, tb, sizeof tb, sub, sizeof sub);
      snprintf(b, sizeof b, "%s · %s", tb, lab); set_text(gl_cal_kicker, b);
      set_text(gl_cal_title, ev.title);
      /* Look for second event */
      time_t ne = now_epoch(); const nx_event *ev2 = NULL;
      for (int i = 0; i < S.nev; i++) {
        time_t st = S.ev[i].start;
        if (S.ev[i].allday ? st + 86400 <= ne : st <= ne) continue;
        if (st == ev.start && !strcmp(S.ev[i].title, ev.title)) continue;
        ev2 = &S.ev[i]; break;
      }
      if (ev2) {
        struct tm a2; time_t st2 = ev2->start; localtime_r(&st2, &a2); char hm2[12]; nx_fmt_min(hm2, sizeof hm2, nx_minutes(&a2), S.cfg.clock24);
        snprintf(b, sizeof b, "Then %s · %.24s", ev2->allday ? "all day" : hm2, ev2->title); set_text(gl_cal_sub, b);
      } else set_text(gl_cal_sub, sub[0] ? sub : "Up next on your calendar");
    } else {
      char ld[40]; nx_long_date(ld, sizeof ld, &t);
      set_text(gl_cal_kicker, "TODAY"); set_text(gl_cal_title, "Clear today"); set_text(gl_cal_sub, ld);
    }
    apply_bg_color(gl_cal_box, k->tile); apply_bg_color(gl_cal_bar, k->amber);
    apply_text_color(gl_cal_kicker, k->amber); apply_text_color(gl_cal_title, k->fg); apply_text_color(gl_cal_sub, k->fg2);
  } else {
    bool cool = wx_is_cool();
    lv_color_t acc = !S.wx.valid ? k->fg2 : (cool ? k->edge_listen : k->amber);
    if (S.wx.valid) {
      fmt_int_deg(b, sizeof b, S.wx.t); set_text(gl_wx_temp, b);
      snprintf(b, sizeof b, "%.14s · H:%d° L:%d°", S.wx.cond[0] ? S.wx.cond : "Clear", (int)lroundf(S.wx.hi), (int)lroundf(S.wx.lo));
      set_text(gl_wx_meta, b);
    } else {
      set_text(gl_wx_temp, "--");
      set_text(gl_wx_meta, S.wifi ? "Fetching weather…" : "Connect Wi-Fi for weather");
    }
    lv_obj_set_style_image_recolor(gl_wx_orb, acc, 0);
    apply_text_color(gl_wx_temp, k->fg); apply_text_color(gl_wx_meta, k->fg2);
  }

  /* Position 4 (or 3 if offline weather) ultra-thin 2px progress segments */
  int n = S.glance_n, tw = n * 32 + (n - 1) * 8, x0 = (W - tw) / 2;
  for (int i = 0; i < 4; i++) {
    hidden(gl_seg[i], i >= n);
    pos_if(gl_seg[i], x0 + i * 40, 446);
    apply_bg_color(gl_seg[i], k->dot_off); apply_bg_color(gl_segf[i], k->fg);
    size_if(gl_segf[i], i < S.glance_i ? 32 : 0, 3);
  }
}

static void ctl_bri_visual(int bri) {
  const nx_colors *k = S.col; char b[16];
  snprintf(b, sizeof b, "%d%%", bri); set_text(cc_bri_val, b);
  apply_text_color(cc_bri_val, bri >= 91 ? k->acc_ink : k->fg);
  nx_icon_color(&ic_cc_sun, bri >= 22 ? k->acc_ink : k->fg, k->scr);
}
static void ctl_vol_visual(int vol) {
  const nx_colors *k = S.col; char b[16];
  snprintf(b, sizeof b, vol == 0 ? "Muted" : "%d%%", vol); set_text(cc_vol_val, b);
  apply_text_color(cc_vol_val, vol >= 91 ? k->acc_ink : (vol == 0 ? k->fg2 : k->fg));
  nx_icon_color(&ic_cc_vol, vol >= 22 ? k->acc_ink : (vol == 0 ? k->fg2 : k->fg), k->scr);
}

static void ctl_tile_glass(int i, bool active, lv_color_t tint) {
  (void)tint;
  apply_bg_color(cc_tile[i], lv_color_hex(0xFFFFFF));
  apply_bg_opa(cc_tile[i], active ? LV_OPA_COVER : LV_OPA_TRANSP);
  lv_obj_set_style_border_color(cc_tile[i], lv_color_hex(0xFFFFFF), 0);
  lv_obj_set_style_border_opa(cc_tile[i], active ? LV_OPA_COVER : LV_OPA_20, 0);
}

static void ctl_refresh(void) {
  if (!controls) return;
  const nx_colors *k = S.col;
  struct tm t; now_tm(&t); char hm[16], meta[64];
  nx_fmt_min(hm, sizeof hm, nx_minutes(&t), S.cfg.clock24);
  if (pomo_running) {
    char pt[16]; pomo_fmt_short(pt, sizeof pt, pomo_rem_ms);
    snprintf(meta, sizeof meta, "%s  ·  Focus %s", hm, pt);
  } else if (S.cfg.alarm_on) {
    char ah[16]; nx_fmt_min(ah, sizeof ah, nx_alarm_min(&S.cfg), S.cfg.clock24);
    snprintf(meta, sizeof meta, "%s  ·  Next alarm %s", hm, ah);
  } else {
    snprintf(meta, sizeof meta, "%s  ·  No alarm set", hm);
  }
  set_text(cc_meta_lbl, meta);

  int bri = S.cfg.bright;
  if (lv_slider_get_value(cc_bri_sl) != bri) lv_slider_set_value(cc_bri_sl, bri, LV_ANIM_OFF);
  ctl_bri_visual(bri);

  int vol = S.hal.volume_get ? S.hal.volume_get() : 60;
  if (lv_slider_get_value(cc_vol_sl) != vol) lv_slider_set_value(cc_vol_sl, vol, LV_ANIM_OFF);
  ctl_vol_visual(vol);

  /* 4 Tiles: solid crisp white (dark ink) when active, pure see-through glass when off! */
  ctl_tile_glass(0, S.manual_sleep, k->indigo);
  set_text(cc_tile_lbl[0], "Sleep");
  apply_text_color(cc_tile_lbl[0], S.manual_sleep ? k->acc_ink : k->fg2);
  nx_icon_color(&ic_cc_night, S.manual_sleep ? k->acc_ink : k->fg2, k->scr);

  lv_color_t pacc = pomo_accent();
  ctl_tile_glass(1, pomo_running, pacc);
  if (pomo_running) {
    char pt[16]; pomo_fmt_short(pt, sizeof pt, pomo_rem_ms);
    set_text(cc_tile_lbl[1], pt);
  } else {
    set_text(cc_tile_lbl[1], "Focus");
  }
  apply_text_color(cc_tile_lbl[1], pomo_running ? k->acc_ink : k->fg2);
  nx_icon_color(&ic_cc_pomo, pomo_running ? k->acc_ink : k->fg2, k->scr);

  ctl_tile_glass(2, S.cfg.alarm_on, k->amber);
  if (S.cfg.alarm_on) {
    char ah[16]; nx_fmt_min(ah, sizeof ah, nx_alarm_min(&S.cfg), S.cfg.clock24);
    set_text(cc_tile_lbl[2], ah);
  } else {
    set_text(cc_tile_lbl[2], "Alarm");
  }
  apply_text_color(cc_tile_lbl[2], S.cfg.alarm_on ? k->acc_ink : k->fg2);
  nx_icon_color(&ic_cc_alarm, S.cfg.alarm_on ? k->acc_ink : k->fg2, k->scr);

  ctl_tile_glass(3, S.wifi, k->teal);
  set_text(cc_tile_lbl[3], S.wifi ? "Wi-Fi" : "Pair");
  apply_text_color(cc_tile_lbl[3], S.wifi ? k->acc_ink : k->fg2);
  nx_icon_color(&ic_cc_wifi, S.wifi ? k->acc_ink : k->fg2, k->scr);
}

static int al_list_count;
static void cards_refresh(void) {
  if (!cards_root) return;
  const nx_colors *k = S.col;
  nx_alarm_item items[AL_LIST_MAX];
  int n = 0;
  if (S.hal.alarm_list) {
    n = S.hal.alarm_list(items, AL_LIST_MAX);
  } else {
    /* Fallback when standalone without external alarm store */
    memset(&items[0], 0, sizeof items[0]);
    items[0].slot = 0; items[0].hour = S.cfg.alarm_h; items[0].minute = S.cfg.alarm_m;
    items[0].enabled = S.cfg.alarm_on; items[0].is_next = S.cfg.alarm_on;
    strcpy(items[0].meta, S.cfg.alarm_on ? "Every day" : "Off");
    if (S.cfg.alarm_on) {
      struct tm t; now_tm(&t);
      int diff = nx_alarm_min(&S.cfg) - nx_minutes(&t); if (diff <= 0) diff += 1440;
      char d[24]; nx_fmt_dur(d, sizeof d, diff); snprintf(items[0].eta, sizeof items[0].eta, "in %s", d);
    }
    n = 1;
  }
  al_list_count = n;
  hidden(al_empty_card, n > 0);
  for (int i = 0; i < AL_LIST_MAX; i++) {
    if (i >= n) { hidden(al_row[i], true); continue; }
    hidden(al_row[i], false);
    const nx_alarm_item *it = &items[i];
    al_row_slot[i] = it->slot;
    bool hero = (i == 0 && it->is_next);
    size_if(al_row[i], 410, hero ? 96 : 68);
    apply_bg_color(al_row[i], hero ? lv_color_hex(0x1B1522) : k->tile);
    apply_border_color(al_row[i], hero ? k->amber : k->rim);

    char hm[16], tb[48], badge[48];
    nx_fmt_min(hm, sizeof hm, (int)it->hour * 60 + it->minute, S.cfg.clock24);
    if (it->label[0]) snprintf(tb, sizeof tb, "%s  ·  %s", hm, it->label);
    else snprintf(tb, sizeof tb, "%s", hm);
    lv_obj_set_style_text_font(al_row_time[i], nx_font(NX_W_SEMIBOLD, hero ? 36 : 25), 0);
    set_text(al_row_time[i], hero ? hm : tb);
    apply_text_color(al_row_time[i], it->enabled ? k->fg : k->fg3);
    pos_if(al_row_time[i], 20, hero ? 27 : 10);
    size_if(al_row_time[i], 292, hero ? 40 : 28);

    if (hero) {
      if (it->eta[0]) snprintf(badge, sizeof badge, "UPCOMING  ·  %s", it->eta);
      else strcpy(badge, "UPCOMING");
      set_text(al_row_badge[i], badge);
      apply_text_color(al_row_badge[i], k->amber);
      hidden(al_row_badge[i], false);
      if (it->label[0]) {
        char m2[72]; snprintf(m2, sizeof m2, "%s  ·  %s", it->label, it->meta);
        set_text(al_row_meta[i], m2);
      } else set_text(al_row_meta[i], it->meta);
      pos_if(al_row_meta[i], 20, 69);
    } else {
      hidden(al_row_badge[i], true);
      set_text(al_row_meta[i], it->meta);
      pos_if(al_row_meta[i], 20, 41);
    }
    apply_text_color(al_row_meta[i], it->enabled ? k->fg2 : k->fg3);

    lv_obj_t *sw = al_row_sw[i];
    pos_if(sw, 410 - 18 - 62, hero ? 31 : 17);
    bool is_on = lv_obj_has_state(sw, LV_STATE_CHECKED);
    if (it->enabled && !is_on) lv_obj_add_state(sw, LV_STATE_CHECKED);
    else if (!it->enabled && is_on) lv_obj_remove_state(sw, LV_STATE_CHECKED);
  }
  lv_obj_scroll_to_y(al_scroll, 0, LV_ANIM_OFF);
}

static void update_texts(void) {
  if (!scr) return;
  struct tm t; now_tm(&t); char b[32];
  if (S.m == M_SLEEP && S.hal.night_display && S.hal.night_display() == 1) {
    nx_fmt_min(b, sizeof b, nx_minutes(&t), S.cfg.clock24); set_text(lbl_sleep_time, b);
  }
  if (S.m == M_CLOCK) glance_fill();
  if (S.m == M_ALARM) { nx_fmt_min(b, sizeof b, nx_minutes(&t), S.cfg.clock24); set_text(al_ring_time, b); }
  S.last_min = t.tm_min;
}

/* ============================================================ touch & gestures */
static struct { bool on, held, moved, petted; int x, y, lx, ly; float pet_dist; uint32_t t; } pd;
int nx_os_dbg_touch;

static void release_press(void) {
  if (E.pressing) {
    E.pressing = false; nx_sp_set(&E.sq, 0, 260, 18);
    if (!pd.petted) { nx_sp_set(&E.gx, 0, 110, 16); nx_sp_set(&E.gy, 0, 110, 16); }
  }
}

static void on_gesture(nx_gesture g) {
  S.last_touch = lv_tick_get();
  if (g == NX_G_TAP) tick_snd();
  switch (S.m) {
    case M_SLEEP:
      if (g == NX_G_TAP) { mark_awake(); go_idle(); }
      else if (g == NX_G_DOWN) open_controls();
      else if (g == NX_G_UP) open_cards();
      else if (g == NX_G_HOLD) ask();
      break;
    case M_IDLE:
      if (emo_playing) {
        if (g == NX_G_TAP || g == NX_G_RIGHT || g == NX_G_DOWN) emo_stop_to_studio();
        break;
      }
      if (g == NX_G_TAP) start_glance();
      else if (g == NX_G_DOWN) open_controls();
      else if (g == NX_G_UP) open_cards();
      else if (g == NX_G_LEFT) open_emo();
      else if (g == NX_G_HOLD) ask();
      break;
    case M_EMO:
      if (g == NX_G_RIGHT) go_rest();
      break;
    case M_CLOCK:
      if (g == NX_G_TAP) advance_glance();
      else if (g == NX_G_DOWN) go_rest();
      else if (g == NX_G_UP) open_cards();
      else if (g == NX_G_HOLD) ask();
      break;
    case M_CONTROLS:
      if (g == NX_G_UP) go_rest();
      break;
    case M_CARDS:
      if (g == NX_G_DOWN) go_rest();
      else if (g == NX_G_LEFT) open_hub();
      break;
    case M_HUB:
      if (g == NX_G_RIGHT) open_cards();
      else if (g == NX_G_DOWN) go_rest();
      break;
    case M_POMO:
    case M_WEATHER:
    case M_STOPWATCH:
      if (g == NX_G_RIGHT || g == NX_G_DOWN) open_hub();
      break;
    case M_VOICE:
      if (g == NX_G_TAP || g == NX_G_DOWN) go_rest();
      break;
    case M_BRIEF:
      if (g == NX_G_TAP && brief_armed) brief_advance(S.brief_i);
      break;
    case M_PAIR:
      if (g == NX_G_HOLD) { S.pair_code[0] = 0; go_rest(); }
      break;
    default: break;
  }
}
void nx_os_gesture(nx_gesture g) { on_gesture(g); }

static void on_touch(lv_event_t *e) {
  lv_event_code_t c = lv_event_get_code(e); lv_indev_t *in = lv_indev_active(); if (!in) return;
  bool own = lv_event_get_target(e) == lv_event_get_current_target(e);
  lv_point_t p; lv_indev_get_point(in, &p); uint32_t now = lv_tick_get();
  if (c == LV_EVENT_PRESSED) {
    pd.on = true; pd.held = pd.moved = pd.petted = false; pd.x = pd.lx = p.x; pd.y = pd.ly = p.y; pd.pet_dist = 0; pd.t = now; swiped = false;
    if (S.m == M_IDLE && own) {
      nx_eyes_end_beh(&E); E.pressing = true; nx_sp_set(&E.sq, .12f, 300, 20);
      nx_sp_set(&E.gx, clampf((p.x - CX) * .11f, -20.f, 20.f), 190, 20);
      nx_sp_set(&E.gy, clampf((p.y - 234) * .09f, -14.f, 14.f), 190, 20);
    }
  } else if (c == LV_EVENT_PRESSING && pd.on) {
    float dx = (float)(p.x - pd.x), dy = (float)(p.y - pd.y);
    float step = hypotf((float)(p.x - pd.lx), (float)(p.y - pd.ly));
    pd.lx = p.x; pd.ly = p.y;
    if (S.m == M_IDLE && own) {
      nx_sp_set(&E.gx, clampf((p.x - CX) * .13f, -24.f, 24.f), 220, 22);
      nx_sp_set(&E.gy, clampf((p.y - 234) * .10f, -16.f, 16.f), 220, 22);
      if (p.y < 210 && step > 2.f && step < 45.f && fabsf(dx) < 110.f && fabsf(dy) < 90.f) pd.pet_dist += step;
      if (!pd.petted && pd.pet_dist > 115.f && now - pd.t >= 380) {
        pd.petted = true; pd.moved = true; E.pressing = false;
        eye_color(NX_EYE_HAPPY); nx_eyes_run(&E, NX_B_HAPPY, now); haptic(35);
      }
    }
    if (hypotf(dx, dy) > 22) { pd.moved = true; if (S.m != M_IDLE) release_press(); }
    S.last_touch = now;
  } else if ((c == LV_EVENT_RELEASED || c == LV_EVENT_PRESS_LOST) && pd.on) {
    pd.on = false; bool was_pet = pd.petted; release_press(); if (pd.held) return;
    if (was_pet) {
      nx_phase ph = cur_phase(); eye_color(ph == NX_PH_EVENING ? NX_EYE_EVENING : NX_EYE_DAY);
      S.last_touch = now; return;
    }
    float dx = (float)(p.x - pd.x), dy = (float)(p.y - pd.y), ax = fabsf(dx), ay = fabsf(dy);
    if (ax > 26 || ay > 26) swiped = true;
    if (c == LV_EVENT_PRESS_LOST) return;

    if (S.m == M_CARDS) {
      bool allow_down = (pd.y <= 78) || (pd.y >= 402);
      if (!lv_obj_is_scrolling(al_scroll) && ax > 52 && ax > ay * 1.6f && dx < 0) { on_gesture(NX_G_LEFT); return; }
      if (ay > 34 && ay > ax && dy > 0 && allow_down) { on_gesture(NX_G_DOWN); return; }
      return;
    }
    if (S.m == M_HUB) {
      if (ax > 36 && ax > ay && dx > 0) on_gesture(NX_G_RIGHT);
      else if (ay > 34 && ay > ax && dy > 0) on_gesture(NX_G_DOWN);
      return;
    }
    if (S.m == M_POMO || S.m == M_WEATHER || S.m == M_STOPWATCH) {
      if (ax > 36 && ax > ay && dx > 0) on_gesture(NX_G_RIGHT);
      else if (ay > 34 && ay > ax && dy > 0) on_gesture(NX_G_DOWN);
      return;
    }
    if (S.m == M_CONTROLS) {
      if (ay > 34 && ay > ax && dy < 0) on_gesture(NX_G_UP);
      return;
    }
    if (ax > 36 && ax > ay) on_gesture(dx < 0 ? NX_G_LEFT : NX_G_RIGHT);
    else if (ay > 34 && ay > ax) on_gesture(dy < 0 ? NX_G_UP : NX_G_DOWN);
    else if (ax <= 26 && ay <= 26 && own) on_gesture(NX_G_TAP);
  }
}

/* ---- Control Center, Glance Pill, Alarm Snooze, Hello Callbacks ---- */
static void apply_palette_live(void);
static bool wifi_long_flag, alarm_long_flag;
static void on_ctl(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e); lv_event_code_t c = lv_event_get_code(e);
  if (c == LV_EVENT_CLICKED && swiped && id != 9 && id != 100 && id != 210) return;
  S.last_touch = lv_tick_get();
  switch (id) {
    case 3: { /* Brightness slider (5..100%) — INSTANT hardware update, zero lag, no full ctl_refresh! */
      int v = lv_slider_get_value(cc_bri_sl);
      if (v < 5) v = 5; if (v > 100) v = 100;
      S.cfg.bright = (uint8_t)v;
      if (v / 10 != S.last_bri_detent) { S.last_bri_detent = v / 10; haptic(12); }
      ctl_bri_visual(v);
      S.bl_cur = (float)v; S.bl_set = v;
      if (S.hal.backlight) S.hal.backlight(v);
      save_soon();
      break;
    }
    case 4: { /* Brightness release — confirm final hardware value & save */
      int v = lv_slider_get_value(cc_bri_sl);
      if (v < 5) v = 5; if (v > 100) v = 100;
      S.cfg.bright = (uint8_t)v;
      S.bl_cur = (float)v; S.bl_set = v;
      if (S.hal.backlight) S.hal.backlight(v);
      save_soon();
      break;
    }
    case 12: { /* Volume slider (0..100%) */
      int v = lv_slider_get_value(cc_vol_sl);
      if (v / 10 != S.last_vol_detent) { S.last_vol_detent = v / 10; haptic(12); }
      ctl_vol_visual(v);
      break;
    }
    case 13: if (S.hal.volume_set) S.hal.volume_set(lv_slider_get_value(cc_vol_sl)); break;
    case 30: /* Sleep (Screen Off until tap) */
      S.manual_sleep = true;
      haptic(20);
      go_sleep();
      break;
    case 31: /* Focus (Pomodoro Timer) */
      tick_snd(); haptic(18);
      open_pomo();
      break;
    case 32: /* Alarm quick toggle (tap = toggle next alarm On/Off, long-press = Alarms List) */
      if (alarm_long_flag) { alarm_long_flag = false; break; }
      {
        bool on = !S.cfg.alarm_on;
        haptic(20); tick_snd();
        bool ok = S.hal.alarm_switch ? S.hal.alarm_switch(on) : (S.cfg.alarm_on = on, S.fired_min = -1, save_soon(), true);
        if (!ok && on) { open_cards(); toast("Add an alarm first", NX_IC_ALARM); break; }
        ctl_refresh();
        toast(S.cfg.alarm_on ? "Next alarm armed" : "Next alarm off", S.cfg.alarm_on ? NX_IC_ALARM : NX_IC_OFF);
      }
      break;
    case 35: /* Long-press Alarm tile -> Alarms List */
      alarm_long_flag = true; haptic(25);
      open_cards();
      break;
    case 33: /* Wi-Fi / Pair tap */
      if (wifi_long_flag) { wifi_long_flag = false; break; }
      tick_snd(); open_wifi(M_CONTROLS); break;
    case 34: /* Long-press Wi-Fi -> Full Settings/Calendar QR/Test */
      wifi_long_flag = true; haptic(25);
      if (S.hal.open_more) S.hal.open_more(); break;
    case 39: /* Tap grab bar -> Pure Eyes */
      tick_snd(); go_rest(); break;
    case 9: tick_snd(); open_wifi(M_PAIR); break;
    case 20: /* Hello "Let's begin" */
      if (S.m != M_HELLO) break; tick_snd(); hidden(h_btn, true); nx_sp_snap(&h_btn_a, 0);
      nx_eyes_run(&E, NX_B_HOP, lv_tick_get()); nx_sp_set(&E.lidB, .42f, 220, 20); hello_say("Let's begin!", ""); after(1300, EV_H_GO, 0); break;
    case 210:
      if (S.m == M_CLOCK) { tick_snd(); open_cards(); }
      break;
    case 100: { /* Alarm Ringing: Huge Snooze */
      if (S.m != M_ALARM) break;
      bool preview = S.hal.previewing && S.hal.previewing();
      stop_alarm_sound();
      if (preview) { go_rest(); break; }
      int minutes = nx_snooze_minutes(S.hal.snooze_minutes ? S.hal.snooze_minutes() : 9);
      nx_snooze_start(&S.snooze, lv_tick_get(), minutes);
      S.manual_sleep = true; go_sleep();
      char msg[32]; snprintf(msg, sizeof msg, "Snoozed · %d min", minutes); toast(msg, NX_IC_ALARM); haptic(30); break;
    }
  }
}

/* ---- Safer 1.2s Hold-to-Stop on Alarm Ringing ---- */
static void on_stop_btn(lv_event_t *e) {
  if (S.m != M_ALARM) return;
  lv_event_code_t c = lv_event_get_code(e);
  if (c == LV_EVENT_PRESSED) {
    stop_holding = true; stop_hold_t0 = lv_tick_get();
    set_text(btn_stop_lbl, "Keep holding...");
  } else if (c == LV_EVENT_RELEASED || c == LV_EVENT_PRESS_LOST) {
    if (stop_holding) {
      stop_holding = false; size_if(btn_stop_fill, 0, 58); set_text(btn_stop_lbl, "Hold to stop");
    }
  }
}

/* ---- Upcoming-First Alarms List actions ---- */
static void on_card_event(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e); lv_event_code_t c = lv_event_get_code(e);
  if (c == LV_EVENT_CLICKED && swiped && id != 23) return;
  S.last_touch = lv_tick_get();
  if (id == 21) { /* + Add alarm */
    tick_snd(); haptic(16);
    if (S.hal.alarm_edit_slot) S.hal.alarm_edit_slot(-1);
    else if (S.hal.open_alarms) S.hal.open_alarms();
  } else if (id == 22) { /* Quick nap */
    tick_snd(); haptic(16);
    if (S.hal.open_nap) S.hal.open_nap();
    else if (S.hal.open_alarms) S.hal.open_alarms();
  } else if (id == 23) { /* Minimalist right chevron -> Bento Hub */
    tick_snd(); haptic(14);
    open_hub();
  } else if (id >= 40 && id < 40 + AL_LIST_MAX) { /* Tap alarm row -> edit */
    int idx = id - 40;
    if (idx < al_list_count) {
      tick_snd();
      if (S.hal.alarm_edit_slot) S.hal.alarm_edit_slot(al_row_slot[idx]);
      else if (S.hal.open_alarms) S.hal.open_alarms();
    }
  } else if (id >= 60 && id < 60 + AL_LIST_MAX) { /* Switch toggled inline -> save & re-sort upcoming first! */
    int idx = id - 60;
    if (idx < al_list_count && S.m == M_CARDS) {
      bool on = lv_obj_has_state(al_row_sw[idx], LV_STATE_CHECKED);
      haptic(18);
      if (S.hal.alarm_toggle_slot) S.hal.alarm_toggle_slot(al_row_slot[idx], on);
      else if (S.hal.alarm_switch) S.hal.alarm_switch(on);
      else { S.cfg.alarm_on = on; save_soon(); }
      cards_refresh();
      ctl_refresh();
    }
  }
}

/* ============================================================ jobs */
static void handle_job(int ev, int arg) {
  switch (ev) {
    case EV_BOOT_OPEN: {
      nx_pose2 p; nx_eyes_pose(&E, NX_PRE_IDLE, &p); nx_eyes_snap(&E, &p, 1, 0);
      eye_color(NX_EYE_DAY); S.eye_col = S.col->eye[NX_EYE_DAY];
      for (int i = 0; i < 2; i++) nx_sp_set(&E.op[i], 1, 70, 17); break;
    }
    case EV_BOOT_BLINK: nx_sp_set(&E.cl[0], 0, 70, 13); after(60, EV_CL_OPEN, 1); break;
    case EV_CL_OPEN: nx_sp_set(&E.cl[arg], 0, 70, 13); break;
    case EV_BOOT_END:
      if (S.hal.boot_complete && S.hal.boot_complete()) break;
      if (S.pair_code[0]) go_pair();
      else { go_rest(); if (S.m == M_IDLE) { nx_eyes_reset_timers(&E, lv_tick_get(), 600); E.prev_beh = NX_B_NONE; after(700, EV_BOOT_LOOK, 0); } }
      break;
    case EV_BOOT_LOOK: if (S.m == M_IDLE && !E.beh_on) nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); break;
    case EV_BRIEF_SAY:
      if (arg != S.brief_i) break;
      if (S.cfg.sound && S.hal.speak) { S.speaking = true; S.hal.speak(brief_say); }
      else { uint32_t el = lv_tick_get() - brief_t0; after(el >= BRIEF_MIN ? 0 : BRIEF_MIN - el, EV_BRIEF_ADV, S.brief_i); }
      break;
    case EV_BRIEF_ADV: brief_advance(arg); break;
    case EV_BRIEF_NEXT: next_brief(); break;
    case EV_LID_B: nx_sp_set(&E.lidB, arg ? .42f : 0, arg ? 220 : 140, arg ? 20 : 18); nx_sp_set(&E.lift, arg ? 5.f : 0, arg ? 200 : 240, 18); break;
    case EV_VOICE_THINK:
      S.listening = false; S.thinking = true;
      nx_sp_set(&E.gx, 11, 130, 18); nx_sp_set(&E.gy, -7, 130, 18); nx_sp_set(&E.tilt, 6, 150, 18); break;
    case EV_VOICE_ANSWER:
      S.listening = false; S.thinking = false;
      nx_sp_set(&E.gx, 0, 130, 18); nx_sp_set(&E.gy, 0, 130, 18); nx_sp_set(&E.tilt, 0, 150, 18);
      nx_sp_set(&vq_a, 0, 900, 55); set_va(S.qa_a); nx_sp_snap(&va_a, 0); nx_sp_set(&va_a, 1, 200, 24);
      if (S.cfg.sound && S.hal.speak && S.qa_say[0]) { S.speaking = true; S.hal.speak(S.qa_say); }
      else { int words = 1; for (const char *c = S.qa_a; *c; c++) if (*c == ' ') words++; after((uint32_t)(words * 330 + 1500), EV_VOICE_END, 0); }
      break;
    case EV_VOICE_END:
      if (ai_live && (ai_st != NX_AI_IDLE || (int32_t)(note_until - lv_tick_get()) > 0)) { after(800, EV_VOICE_END, 0); break; }
      nx_sp_set(&va_a, 0, 300, 30); go_rest(); break;
    case EV_TOAST_OFF: if (arg == toast_id) nx_sp_set(&island_a, 0, 260, 30); break;
    case EV_WF_SCAN_TIMEOUT: if (arg == wf_scan_id && wf_scanning) { wf_scanning = false; if (S.m == M_WIFI && wf_stage == WF_LIST) wf_fill(); } break;
    case EV_WF_JOIN_TIMEOUT: if (arg == wf_join_id && S.m == M_WIFI && wf_stage == WF_BUSY) wf_failed(); break;
    case EV_N_GRUMP:
      if (S.m != M_SLEEP) break;
      nx_sp_set(&E.wide, 0, 160, 18); nx_sp_set(&E.lidT, .3f, 160, 18); nx_sp_set(&E.gy, 3, 120, 16);
      nx_eyes_run(&E, NX_B_SHAKE, lv_tick_get()); break;
    case EV_N_GROGGY: if (S.m == M_SLEEP) nx_eyes_run(&E, NX_B_DROWSY, lv_tick_get()); break;
    case EV_N_BEH: if (S.m == M_IDLE) { nx_eyes_end_beh(&E); nx_eyes_run(&E, (nx_beh_id)arg, lv_tick_get()); } break;
    case EV_N_DOZE:
      if (S.m != M_SLEEP) break;
      nx_eyes_end_beh(&E); nx_sp_set(&E.wide, 0, 60, 14); nx_sp_set(&E.lidT, 0, 60, 14); nx_sp_set(&E.sq, 0, 60, 14); nx_sp_set(&E.gy, 0, 60, 14);
      eye_color(NX_EYE_NIGHT); eyes_to(NX_PRE_SLEEP, 40, 13, 80, 1, 30, 11); break;
    case EV_N_CALM: if (S.m == M_IDLE) { nx_eyes_end_beh(&E); nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); } break;
    case EV_H_STIR:
      for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], rnd(.35f, .7f), rnd(45, 75), 14);
      nx_sp_set(&E.gy, rnd(3, 8), 60, 14); nx_sp_set(&E.gx, rnd(-4, 4), 50, 14); break;
    case EV_H_DOZE: for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], .92f, 40, 12); break;
    case EV_H_WAKE: eye_color(NX_EYE_DAY); eyes_to(NX_PRE_IDLE, 120, 18, 60, 0, 90, 16); nx_sp_set(&E.gy, 0, 90, 16); nx_eyes_blink(&E, lv_tick_get()); break;
    case EV_H_LOOK: nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); break;
    case EV_H_NOTICE: nx_eyes_end_beh(&E); nx_eyes_run(&E, NX_B_NOTICE, lv_tick_get()); break;
    case EV_H_BEH: if (S.m == M_HELLO) { nx_eyes_end_beh(&E); nx_eyes_run(&E, (nx_beh_id)arg, lv_tick_get()); } break;
    case EV_H_TALK:
      nx_eyes_end_beh(&E); eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20);
      nx_sp_set(&E.lidB, .42f, 220, 20); nx_sp_set(&E.lift, 5.f, 200, 18);
      hello_say("Oh, hello!", ""); after(J(1300), EV_H_LINE2, 0); break;
    case EV_H_LINE2:
      nx_sp_set(&E.lidB, 0, 140, 18); nx_sp_set(&E.lift, 0, 240, 18); h_want_btn = true;
      hello_say("I'm NOCTIS.", "Your bedside companion. Calm nights and gentle mornings."); break;
    case EV_H_TYPE:
      if (S.m != M_HELLO || !h_line[h_typed]) {
        S.speaking = false; if (S.m == M_HELLO && h_want_btn) { h_want_btn = false; after(500, EV_H_BUTTON, 0); } break;
      }
      { char c = h_line[++h_typed]; h_line[h_typed] = 0; set_text(h_text, h_line); h_line[h_typed] = c; }
      after(h_line[h_typed - 1] == '.' ? 260 : 28, EV_H_TYPE, 0); break;
    case EV_H_BUTTON: if (S.m == M_HELLO && !h_bye) { hidden(h_btn, false); nx_sp_snap(&h_btn_a, 0); nx_sp_set(&h_btn_a, 1, 160, 22); } break;
    case EV_H_GO: if (S.hal.hello_done) S.hal.hello_done(); else go_rest(); break;
    case EV_H_REST: h_bye = false; nx_sp_set(&h_title_a, 0, 200, 26); nx_sp_set(&h_text_a, 0, 200, 26); go_rest(); break;
    case EV_STIR_CLOSE: if (S.m == M_SLEEP) { for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], 1, 30, 11); nx_sp_set(&E.gx, 0, 40, 12); } break;
  }
}

/* ============================================================ housekeeping & backlight */
static void housekeeping(void) {
  struct tm t; now_tm(&t); nx_phase ph = phase_at(&t); time_t ne = now_epoch();
  if (S.m != M_ALARM && S.m != M_BRIEF && S.m != M_BOOT && S.m != M_PAIR) {
    int64_t key = (int64_t)(ne / 60);
    if (!S.hal.external_alarms && nx_alarm_due_today(&S.cfg, &t) && t.tm_hour == S.cfg.alarm_h && t.tm_min == S.cfg.alarm_m && S.fired_min != key) { fire_alarm(); return; }
    if (!S.hal.external_alarms && nx_os_snooze_due()) { fire_alarm(); return; }
  }
  if (S.m == M_ALARM && lv_tick_elaps(alarm_t0) > 30u * 60 * 1000) { stop_alarm_sound(); S.manual_sleep = false; nx_snooze_clear(&S.snooze); go_rest(); }
  update_texts();
  if (ph != NX_PH_NIGHT) S.stay_awake = false;
  if (S.m == M_IDLE && ph == NX_PH_NIGHT && !S.stay_awake) go_sleep();
  else if (S.m == M_SLEEP && ph != NX_PH_NIGHT) { S.sleep_start = 0; go_idle(); }
  else if (S.m == M_IDLE && ph != S.last_phase) go_idle();

  if (lv_display_get_inactive_time(NULL) < 1500) S.last_touch = lv_tick_get();
  uint32_t idle = lv_tick_get() - S.last_touch;
  if (S.m == M_CONTROLS && idle > 18000u) go_rest();
  if (S.m == M_CARDS && idle > 22000u) go_rest();
  if (S.m == M_HUB && idle > 28000u) go_rest();
  if (S.m == M_POMO && !pomo_running && idle > 60000u) go_rest();
  if (S.m == M_WEATHER && idle > 45000u) go_rest();
  if (S.m == M_STOPWATCH && !sw_running && idle > 60000u) go_rest();
  if (S.m == M_WIFI) {
    if (lv_display_get_inactive_time(NULL) < 3000) S.last_touch = lv_tick_get();
    else if (idle > 180000u) { wf_clear(); go_rest(); if (S.hal.wifi_closed) S.hal.wifi_closed(); }
  }
  if (S.wifi != wf_wifi_seen) { wf_wifi_seen = S.wifi; ctl_refresh(); }
}

static void backlight_update(float dt) {
  nx_phase ph = cur_phase(); float f;
  if (S.m == M_CONTROLS) {
    /* Show exact selected brightness (5..100%) immediately while adjusting in Control Center! */
    float tgt = clampf((float)S.cfg.bright, 5.f, 100.f);
    S.bl_cur = tgt;
    int v = (int)(tgt + .5f);
    if (v != S.bl_set) { S.bl_set = v; if (S.hal.backlight) S.hal.backlight(v); }
    return;
  }
  if (S.m == M_ALARM || S.m == M_BRIEF || S.m == M_BOOT || S.m == M_PAIR || S.m == M_WIFI || S.m == M_HELLO ||
      S.m == M_HUB || S.m == M_POMO || S.m == M_WEATHER || S.m == M_STOPWATCH || S.m == M_CARDS) f = 1.f;
  else if (S.night_red) f = .32f; /* StandBy Red Night Mode dims gently for 3 AM */
  else if (ph == NX_PH_NIGHT) f = (S.m == M_SLEEP) ? .36f : .5f;
  else if (ph == NX_PH_EVENING) f = .78f;
  else f = 1.f;
  if (S.m == M_IDLE || S.m == M_CLOCK || S.m == M_SLEEP) f *= .86f;
  if (dawn_pre > 0 && f < dawn_pre) f = dawn_pre;
  /* Full perceptible range (no compressed 25% floor!) */
  float tgt = f * (float)S.cfg.bright;
  if (tgt < 3.f) tgt = 3.f;
  if (S.m == M_SLEEP && dawn_pre <= 0) {
    if (S.manual_sleep) { tgt = 0.f; S.bl_cur = 0.f; }
    else if (S.hal.night_display) {
      int display = S.hal.night_display();
      if (display == 2) tgt = 0.f; else if (display == 1) tgt = 5.f;
    }
  }
  S.bl_cur += (tgt - S.bl_cur) * (1.f - expf(-dt / .35f));
  if (tgt == 0.f && S.bl_cur < 0.8f) S.bl_cur = 0.f;
  int v = (int)(S.bl_cur + .5f); if (v != S.bl_set) { S.bl_set = v; if (S.hal.backlight) S.hal.backlight(v); }
}

/* ============================================================ LOCKED 60 FPS RENDERER */
static void render(float dt, uint32_t now) {
  const nx_colors *k = S.col;
  float a = 1.f - expf(-dt / .20f);
  S.eye_col = mix_snap(S.eye_col, k->eye[S.eye_key], a);

  /* 1. Eyes (Paused completely when covered by opaque Control Center / Cards / Wi-Fi / Pair / Alarm -> 0 ms!) */
  int64_t pe0 = PROF_NOW(); (void)pe0;
  bool eyes_vis = !on_opaque_sheet() && S.m != M_ALARM;
  bool dim_clock = (S.m == M_SLEEP && S.hal.night_display && S.hal.night_display() == 1);
  hidden(lbl_sleep_time, !dim_clock);

  if (eyes_vis && !dim_clock) {
    nx_eye_draw d[2]; nx_eyes_draw(&E, now, d);
    for (int i = 0; i < 2; i++) {
      eye_o *o = &EO[i]; nx_eye_draw *e = &d[i];
      bool on = e->body_a > .01f; hidden(o->body, !on);
      if (on) { ellipse(o->body, e->x, e->y, e->w, e->h); apply_bg_color(o->body, S.eye_col); apply_bg_opa(o->body, (lv_opa_t)(e->body_a * 255)); }
      hidden(o->halo, true); /* crisp pure-white OLED eyes with zero halo overdraw -> cuts render time in half for locked 60 FPS */
      bool arc = e->arc_a > .01f; hidden(o->arc, !arc);
      if (arc) {
        float aw = e->arc_w, D = aw * 1.054f; int di = (int)(D + .5f);
        size_if(o->arc, di, di); pos_if(o->arc, (int)(e->arc_x - D / 2), (int)(e->arc_y + .55f * .36f * aw - D));
        if (!lv_color_eq(lv_obj_get_style_arc_color(o->arc, LV_PART_MAIN), S.eye_col)) lv_obj_set_style_arc_color(o->arc, S.eye_col, LV_PART_MAIN);
        int awi = (int)clampf(aw * .075f, 4, 7);
        if (lv_obj_get_style_arc_width(o->arc, LV_PART_MAIN) != awi) lv_obj_set_style_arc_width(o->arc, awi, LV_PART_MAIN);
        lv_opa_t ao = (lv_opa_t)(e->arc_a * 255);
        if (lv_obj_get_style_arc_opa(o->arc, LV_PART_MAIN) != ao) lv_obj_set_style_arc_opa(o->arc, ao, LV_PART_MAIN);
      }
      bool lt = e->lid_t_on && on, lb = e->lid_b_on && on; hidden(o->lt, !lt); hidden(o->lb, !lb);
      if (lt) { int top = (int)(e->y - e->h / 2 - e->w * .6f), lw = (int)e->lid_w, lh = (int)(e->lid_t_edge - top); if (lh < 0) lh = 0; pos_if(o->lt, (int)(e->x - lw / 2.f), top); size_if(o->lt, lw, lh); apply_bg_color(o->lt, k->scr); }
      if (lb) { int bot = (int)(e->y + e->h / 2 + e->w * .6f), lw = (int)e->lid_w, y0 = (int)e->lid_b_edge, lh = bot - y0; if (lh < 0) lh = 0; pos_if(o->lb, (int)(e->x - lw / 2.f), y0); size_if(o->lb, lw, lh); apply_bg_color(o->lb, k->scr); }
    }
    bool glance_wx = (S.m == M_CLOCK && S.glance_i >= 0 && S.glance_i < S.glance_n && S.glance_seq[S.glance_i] == 2);
    fx_step_and_render(dt, now, d, (S.m == M_IDLE || glance_wx) && !emo_playing && !S.listening && !S.speaking && !S.thinking);
  } else {
    for (int i = 0; i < 2; i++) {
      hidden(EO[i].body, true); hidden(EO[i].halo, true);
      hidden(EO[i].arc, true); hidden(EO[i].lt, true); hidden(EO[i].lb, true);
    }
    fx_step_and_render(dt, now, NULL, false);
  }
  aurora_step(dt, now);
  PROF_ADD(4, pe0); pe0 = PROF_NOW();

  /* 2. Talking to AI: Dual-tone Bayer-dithered aurora glow (0 ms/frame once drawn!) + gentle pure-white eye motion */
  bool vg_on = (S.m == M_VOICE) && (S.listening || S.thinking || S.speaking) && !on_opaque_sheet();
  if (vg_on) {
    lv_color_t c1, c2;
    if (S.night_red)     { c1 = lv_color_hex(0x8A1610); c2 = lv_color_hex(0x520B08); }
    else if (S.thinking) { c1 = lv_color_hex(0x5E3CE6); c2 = lv_color_hex(0xC238B8); }
    else if (S.speaking) { c1 = lv_color_hex(0xFF7B38); c2 = lv_color_hex(0xE84E78); }
    else                 { c1 = lv_color_hex(0x1A74E8); c2 = lv_color_hex(0x6D3CE8); }
    vglow_render_duo(c1, c2);
    pos_if(vglow, 0, VGLOW_Y);
    hidden(vglow, !vglow_buf);
  } else {
    hidden(vglow, true);
  }
  /* Gentle conversational eye movement while talking to AI (only moves 2 capsules -> ~3 ms/frame -> 60 FPS!) */
  if (S.m == M_VOICE && !E.beh_on && (int32_t)(now - voice_move_next) >= 0) {
    if (S.thinking) {
      nx_sp_set(&E.gx, rnd(7.f, 13.f), 110, 16); nx_sp_set(&E.gy, rnd(-7.f, -3.f), 110, 16);
      voice_move_next = now + (uint32_t)rnd(1300, 2100);
    } else if (S.speaking) {
      nx_sp_set(&E.gx, rnd(-10.f, 10.f), 120, 18); nx_sp_set(&E.gy, rnd(-4.f, 3.f), 120, 18);
      nx_sp_set(&E.lift, rnd(0.f, 5.f), 140, 18);
      voice_move_next = now + (uint32_t)rnd(900, 1700);
    } else if (S.listening) {
      nx_sp_set(&E.gx, rnd(-7.f, 7.f), 100, 16); nx_sp_set(&E.gy, rnd(-3.f, 4.f), 100, 16);
      nx_sp_set(&E.lift, 0, 140, 18);
      voice_move_next = now + (uint32_t)rnd(1200, 2200);
    }
  }

  /* Dawn */
  bool dw = dawn_a.v > .01f && !on_opaque_sheet();
  if (dw) dawn_render(k->scr, nx_mix(k->scr, k->dawn, clampf(dawn_a.v, 0, 1)));
  hidden(dawn, !dw || !dawn_buf);
  PROF_ADD(5, pe0); pe0 = PROF_NOW();

  /* 3. Tap Glance Cycle (3.0s per step, 4 thin progress bars — NO container opa offscreen layer!) */
  bool gl_vis = (S.m == M_CLOCK);
  hidden(glance_root, !gl_vis);
  if (gl_vis) {
    uint32_t el = now - S.glance_t0;
    if (el >= GLANCE_STEP_MS) {
      advance_glance();
    } else {
      int pw = (int)(32 * el / GLANCE_STEP_MS);
      if (S.glance_i >= 0 && S.glance_i < 4) size_if(gl_segf[S.glance_i], pw, 3);
    }
  }
  PROF_ADD(6, pe0); pe0 = PROF_NOW();

  /* 5. Voice Captions (STRICTLY DIFF-GUARDED -> 0.00 ms when text hasn't changed!) */
  {
    float vqo = clampf(vq_a.v, 0, 1), vao = clampf(va_a.v, 0, 1);
    hidden(lbl_vq, vqo < .01f); hidden(lbl_va, vao < .01f);
    if (vqo >= .01f) { txt_opa(lbl_vq, vqo); apply_text_color(lbl_vq, k->fg2); }
    if (vao >= .01f) { txt_opa(lbl_va, vao); apply_text_color(lbl_va, k->fg); }
  }

  /* 6. Alarm Ringing 1.2s Hold-to-Stop Fill Bar (60 FPS smooth fill) */
  if (S.m == M_ALARM && stop_holding) {
    uint32_t el = now - stop_hold_t0;
    if (el >= STOP_HOLD_MS) {
      stop_holding = false;
      bool preview = S.hal.previewing && S.hal.previewing();
      stop_alarm_sound(); S.manual_sleep = false; nx_snooze_clear(&S.snooze);
      haptic(45);
      if (preview) go_rest();
      else { mark_awake(); hidden(alarm_root, true); briefing(); }
    } else {
      size_if(btn_stop_fill, (int)(416u * el / STOP_HOLD_MS), 58);
    }
  }

  /* 7. Morning Briefing, Boot, Hello, Sheets, Island Toast */
  hidden(brief_root, S.m != M_BRIEF);
  if (S.m == M_BRIEF) {
    if (brief_armed && S.brief_i >= 0 && S.brief_i < 4) {
      int pw = (int)(40 * clampf((now - brief_t0) / (float)BRIEF_MIN, 0, 1));
      size_if(segf[S.brief_i], pw, 3);
    }
  }
  {
    bool bv = (S.m == M_BOOT); hidden(boot_word, !bv);
    if (bv) { float bt = (now - boot_t0) / 2100.f, o = 0; if (bt <= 1) o = bt < .3f ? bt / .3f : (bt < .72f ? 1 : 1 - (bt - .72f) / .28f); txt_opa(boot_word, o); apply_text_color(boot_word, k->fg); }
  }
  {
    bool hv = (S.m == M_HELLO); float ht = hv ? clampf(h_title_a.v, 0, 1) : 0, hx = hv ? clampf(h_text_a.v, 0, 1) : 0, hb = hv ? clampf(h_btn_a.v, 0, 1) : 0;
    hidden(h_title, ht < .01f); hidden(h_text, hx < .01f);
    if (ht >= .01f) { txt_opa(h_title, ht); apply_text_color(h_title, k->fg); }
    if (hx >= .01f) { txt_opa(h_text, hx); apply_text_color(h_text, k->fg2); }
    if (!hv) hidden(h_btn, true); else if (!lv_obj_has_flag(h_btn, LV_OBJ_FLAG_HIDDEN)) { pos_if(h_btn, 90, 404 + (int)((1 - hb) * 16)); apply_opa(h_btn, (lv_opa_t)(hb * 255)); }
  }
  PROF_ADD(8, pe0); pe0 = PROF_NOW();

  hidden(controls, S.m != M_CONTROLS);
  hidden(cards_root, S.m != M_CARDS);
  hidden(hub_root, S.m != M_HUB);
  hidden(pomo_root, S.m != M_POMO);
  hidden(wx_root, S.m != M_WEATHER);
  hidden(sw_root, S.m != M_STOPWATCH);
  hidden(emo_root, S.m != M_EMO);
  hidden(pair_root, S.m != M_PAIR);
  hidden(wf_root, S.m != M_WIFI);
  if (S.m == M_WIFI && wf_stage == WF_BUSY && wf_prog) {
    uint32_t el = now - wf_busy_t0;
    int pct = 12 + (int)(el * 80u / 10000u);
    if (pct > 92) pct = 92;
    if (lv_bar_get_value(wf_prog) != pct) lv_bar_set_value(wf_prog, pct, LV_ANIM_OFF);
  }

  /* Island toast: crisp show/hide without container offscreen RGBA layer allocation */
  float ia = clampf(island_a.v, 0, 1.1f);
  hidden(island, ia < .25f && island_a.t == 0);
  PROF_ADD(9, pe0);
}

/* ============================================================ frame loop (60 Hz VSync-locked) */
static void step_springs(uint32_t now, float dt) {
  for (int i = 0; i < 32; i++) if (jobs[i].used && (int32_t)(now - jobs[i].due) >= 0) { job_t j = jobs[i]; jobs[i].used = false; if (j.tok == S.flow || j.tok == 0xFFFFFFFFu) handle_job(j.ev, j.arg); }
  int n = (int)ceilf(dt * 240); if (n < 1) n = 1; float h = dt / n;
  float dt_ = (S.m == M_ALARM) ? 1.f : dawn_pre;
  nx_sp_set(&dawn_a, dt_, (S.m == M_ALARM || dawn_pre > 0) ? 12 : 40, (S.m == M_ALARM || dawn_pre > 0) ? 7 : 14);
  for (int i = 0; i < n; i++) {
    nx_sp *sp[] = {&island_a, &abar_y, &dawn_a, &vq_a, &va_a, &brief_a, &edge_a, &glance_a, &show_t, &show_d, &h_title_a, &h_text_a, &h_btn_a};
    for (int k = 0; k < 13; k++) nx_sp_step(sp[k], h);
  }
}

static void frame_cb(lv_timer_t *tm) {
  uint32_t now = lv_tick_get(); float dt = (now - S.last_tick_ms) / 1000.f; if (dt > .05f) dt = .05f; if (dt < 0) dt = 0; S.last_tick_ms = now;
  static bool away; bool off = paused || (scr && lv_screen_active() != scr);
  if (off) { away = true; return; }
  if (away) { away = false; S.last_touch = now; }
  if (!S.ready) return;
  pomo_tick(now);
  sw_tick(now);
  emo_tick(now);
  if (nx_display_sliding()) return;   /* never mutate LVGL tree mid-scan-out slide */
  if (now - S.last_sec >= 1000) { S.last_sec = now; housekeeping(); }
  step_springs(now, dt);
  /* Hold on Pure Eyes or Glance -> Voice */
  if (pd.on && !pd.held && !pd.moved && !emo_playing && now - pd.t >= 450 && (S.m == M_IDLE || S.m == M_SLEEP || S.m == M_CLOCK || S.m == M_PAIR)) {
    pd.held = true; release_press(); on_gesture(NX_G_HOLD);
  }
  PROF_MARK(0);
  if (!on_opaque_sheet() && S.m != M_ALARM) nx_eyes_step(&E, dt, now);
  PROF_MARK(1);
  hidden(touch, on_opaque_sheet() || S.m == M_ALARM);
  render(dt, now);
  PROF_MARK(2);
  backlight_update(dt);
  PROF_MARK(3);
  if (S.save_due && (int32_t)(now - S.save_due) >= 0) { S.save_due = 0; if (S.hal.settings_save) S.hal.settings_save(&S.cfg); }
  (void)tm;
}
#if defined(ESP_PLATFORM) && NX_OS_PROF
volatile uint32_t nx_os_frame_us, nx_os_frame_n;
static void frame_cb_timed(lv_timer_t *tm) { int64_t t0 = esp_timer_get_time(); prof_t = t0; frame_cb(tm); nx_os_frame_us += (uint32_t)(esp_timer_get_time() - t0); nx_os_frame_n++; }
#define FRAME_CB frame_cb_timed
#else
#define FRAME_CB frame_cb
#endif
static void on_refr_start(lv_event_t *e) {
  (void)e;
  /* Prevent double-stepping springs against idle_tick in the same VSync window (eliminates judder). */
  if (lv_tick_elaps(S.last_tick_ms) < 20u) return;
  FRAME_CB(NULL);
}
static void idle_tick(lv_timer_t *t) {
  if (nx_display_sliding()) return;
  bool fast_anim = (S.m == M_CLOCK || S.m == M_STOPWATCH || S.m == M_VOICE || S.m == M_POMO ||
                    S.m == M_BRIEF || aurora_animating() ||
                    (S.m == M_IDLE && fx_rare_id > 0) ||
                    S.m == M_HELLO || (S.m == M_ALARM && stop_holding) || E.beh_on || E.blink_t >= 0);
  /* Consistent frame pacing: 33 ms (~30 fps) for active animations, 44 ms (~22.6 fps, exact 2-VSync lock) for idle! */
  uint32_t gap = fast_anim ? 33u : 44u;
  if (lv_tick_elaps(S.last_tick_ms) >= gap) FRAME_CB(t);
}

/* ============================================================ lifecycle & public API */
static void spring_init(void) {
  nx_sp_init(&island_a, 0, 300, 20); nx_sp_init(&abar_y, 0, 140, 20); nx_sp_init(&dawn_a, 0, 12, 7);
  nx_sp_init(&edge_a, 0, 140, 18); nx_sp_init(&vq_a, 0, 300, 30); nx_sp_init(&va_a, 0, 300, 30);
  nx_sp_init(&brief_a, 0, 200, 24); nx_sp_init(&glance_a, 0, 210, 24); nx_sp_init(&show_t, 0, 170, 22); nx_sp_init(&show_d, 0, 170, 22);
}
static void build_all(void) {
  lv_obj_clean(lv_screen_active());
  S.col = active_palette(); S.theme = S.cfg.theme; S.col_red = S.night_red;
  build_ui(); fx_build(); build_controls(); build_cards(); build_hub(); build_pomo(); build_weather(); build_stopwatch(); /* emo studio lazy-built on first open_emo() */
  build_wifi(); build_island_pair(); build_hello();
  lv_obj_set_style_bg_color(lv_screen_active(), S.col->scr, 0);
  aurora_render(S.col->aurora_a, S.col->aurora_b, 0.58f);
  update_texts(); ctl_refresh(); cards_refresh(); hub_refresh(); pomo_refresh(); wx_refresh(); sw_refresh();
}
/* Crash-free in-place palette update (NEVER calls lv_obj_clean inside an LVGL button callback!) */
static void apply_palette_live(void) {
  S.col = active_palette(); S.theme = S.cfg.theme; S.col_red = S.night_red;
  S.eye_col = S.col->eye[S.eye_key];
  const nx_colors *k = S.col;
  lv_obj_set_style_bg_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_INDICATOR);
  lv_obj_set_style_border_color(cc_bri_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN);
  lv_obj_set_style_bg_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_INDICATOR);
  lv_obj_set_style_border_color(cc_vol_sl, lv_color_hex(0xFFFFFF), LV_PART_MAIN);
  apply_bg_color(island, k->surface2); apply_border_color(island, k->border); apply_text_color(island_txt, k->fg);
  sync_sheet_aurora();
  ctl_refresh(); cards_refresh(); hub_refresh(); pomo_refresh(); wx_refresh(); sw_refresh(); glance_fill();
  lv_obj_invalidate(scr);
}

void nx_os_init(const nx_settings *s, const nx_hal *hal, const char *pair_code) {
  if (!S_p) { S_p = nx_big(sizeof *S_p); E_p = nx_big(sizeof *E_p); jobs = nx_big(32 * sizeof *jobs); }
  memset(&S, 0, sizeof S); memset(jobs, 0, 32 * sizeof *jobs);
  S.cfg = *s; S.cfg.sound = true; S.hal = *hal; S.fired_min = -1; S.last_min = -1; S.eye_key = NX_EYE_DAY; S.bl_cur = 60; S.bl_set = -1;
  S.night_red = false;
  S.quiet = hal->quiet_get ? hal->quiet_get() : false;
  S.last_bri_detent = S.cfg.bright / 10;
  S.last_vol_detent = (hal->volume_get ? hal->volume_get() : 60) / 10;
  if (pair_code) snprintf(S.pair_code, sizeof S.pair_code, "%s", pair_code);
  nx_eyes_init(&E, (uint32_t)(hal->epoch_ms() ^ 0xA5A5u) ^ hw_seed()); spring_init();
  S.col = active_palette(); S.eye_col = S.col->eye[NX_EYE_DAY];
  build_all(); S.last_tick_ms = lv_tick_get(); S.last_sec = lv_tick_get(); boot_t0 = lv_tick_get(); S.ready = true; boot();
  lv_display_add_event_cb(lv_display_get_default(), on_refr_start, LV_EVENT_REFR_START, NULL);
  lv_timer_create(idle_tick, 16, NULL);
}

nx_settings *nx_os_settings(void) { return &S.cfg; }
void nx_os_settings_changed(bool alarm_changed) {
  if (!S.ready) return;
  if (alarm_changed) { S.fired_min = -1; if (!S.hal.external_alarms) nx_snooze_clear(&S.snooze); }
  if (S.cfg.theme != S.theme || S.night_red != S.col_red) apply_palette_live();
  ctl_refresh(); cards_refresh(); update_texts();
}
void nx_os_set_weather(bool v, float t, const char *c, float hi, float lo) { S.wx.valid = v; S.wx.t = t; S.wx.hi = hi; S.wx.lo = lo; snprintf(S.wx.cond, sizeof S.wx.cond, "%s", c ? c : ""); if (S.ready) { update_texts(); wx_refresh(); if (S.m == M_HUB) hub_refresh(); } }
void nx_os_set_events(const nx_event *ev, int n) { S.nev = n > 8 ? 8 : n; memcpy(S.ev, ev, sizeof(nx_event) * (size_t)S.nev); if (S.ready) update_texts(); }
void nx_os_set_room(bool v, float t, float h) { if (!S_p) return; S.room.valid = v; S.room.t = t; S.room.h = h; }
void nx_os_set_snore(int m) { (void)m; }
void nx_os_set_brief_override(const nx_brief *b) { if (b) S.over = *b; else memset(&S.over, 0, sizeof S.over); }
void nx_os_set_conn(bool ble, bool wifi) { S.ble = ble; S.wifi = wifi; }
void nx_os_pair_done(void) { if (S.m == M_PAIR) { S.pair_code[0] = 0; go_rest(); } }

void nx_os_voice_result(const char *q, const char *a, const char *say) {
  if (!S.ready || S.m != M_VOICE) return;
  snprintf(S.qa_q, sizeof S.qa_q, "%s", q ? q : ""); snprintf(S.qa_a, sizeof S.qa_a, "%s", a ? a : ""); snprintf(S.qa_say, sizeof S.qa_say, "%s", (say && say[0]) ? say : (a ? a : ""));
  if (S.qa_q[0]) { set_vq(S.qa_q); nx_sp_snap(&vq_a, 0); nx_sp_set(&vq_a, 1, 200, 24); }
  after(S.qa_q[0] ? 600 : 100, EV_VOICE_THINK, 0); after(S.qa_q[0] ? 1200 : 450, EV_VOICE_ANSWER, 0);
}
void nx_os_ai_state(nx_ai_state st) {
  if (!S.ready) return;
  ai_live = true; if (st == ai_st) return; ai_st = st;
  if (st == NX_AI_IDLE) {
    S.listening = false; S.thinking = false; S.speaking = false; E.speaking = false;
    nx_sp_set(&E.gx, 0, 130, 18); nx_sp_set(&E.gy, 0, 130, 18); nx_sp_set(&E.tilt, 0, 150, 18);
    if (S.m == M_VOICE) after(1100, EV_VOICE_END, 0);
    return;
  }
  if (S.m == M_ALARM || S.m == M_BRIEF) return;
  if (S.m != M_VOICE) voice_enter();
  S.last_touch = lv_tick_get();
  S.listening = (st == NX_AI_LISTENING);
  S.thinking  = (st == NX_AI_CONNECTING);
  S.speaking  = (st == NX_AI_SPEAKING);
  E.speaking  = false; /* 60fps: audio motion stays in the ultra-light 5-bar strip */
  if (S.thinking) {
    eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_THINK);
    nx_sp_set(&E.gx, 8, 130, 18); nx_sp_set(&E.gy, -4, 130, 18); nx_sp_set(&E.tilt, 0, 150, 18);
  } else if (S.listening) {
    eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_THINK);
    nx_sp_set(&E.gx, 0, 150, 18); nx_sp_set(&E.gy, 0, 150, 18); nx_sp_set(&E.tilt, 0, 150, 18);
  } else if (S.speaking) {
    eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DAY);
    nx_sp_set(&E.gx, 0, 150, 18); nx_sp_set(&E.gy, 0, 150, 18); nx_sp_set(&E.tilt, 0, 150, 18);
  }
}
void nx_os_ai_emotion(const char *emotion) {
  if (!S.ready || !emotion || !emotion[0]) return;
  if (S.m != M_VOICE && S.m != M_IDLE) return;
  uint32_t now = lv_tick_get(); bool night = (cur_phase() == NX_PH_NIGHT || S.night_red);
  if (!strcmp(emotion, "happy") || !strcmp(emotion, "laughing") || !strcmp(emotion, "funny") || !strcmp(emotion, "excited")) {
    if (!night) eye_color(NX_EYE_HAPPY); nx_eyes_run(&E, NX_B_HAPPY, now);
  } else if (!strcmp(emotion, "loving") || !strcmp(emotion, "kissy") || !strcmp(emotion, "shy")) {
    if (!night) eye_color(NX_EYE_LOVE); nx_eyes_run(&E, NX_B_LOVE, now);
  } else if (!strcmp(emotion, "wink")) {
    if (!night) eye_color(NX_EYE_HAPPY); nx_eyes_run(&E, NX_B_WINK, now);
  } else if (!strcmp(emotion, "surprised") || !strcmp(emotion, "shocked")) {
    if (!night) eye_color(NX_EYE_DAY); nx_eyes_run(&E, NX_B_NOTICE, now);
  } else if (!strcmp(emotion, "thinking") || !strcmp(emotion, "confused") || !strcmp(emotion, "curious")) {
    if (!night) eye_color(NX_EYE_THINK); nx_eyes_run(&E, NX_B_THINK, now);
  } else if (!strcmp(emotion, "sad") || !strcmp(emotion, "crying")) {
    if (!night) eye_color(NX_EYE_THINK); nx_eyes_run(&E, NX_B_SAD, now);
  } else if (!strcmp(emotion, "sleepy") || !strcmp(emotion, "tired")) {
    if (!night) eye_color(NX_EYE_EVENING); nx_eyes_run(&E, NX_B_DROWSY, now);
  } else if (!strcmp(emotion, "angry")) {
    if (!night) eye_color(NX_EYE_LOVE); nx_eyes_run(&E, NX_B_SQUINT, now);
  } else if (!strcmp(emotion, "neutral") || !strcmp(emotion, "relaxed")) {
    eye_color(night ? NX_EYE_NIGHT : NX_EYE_DAY);
  }
}
bool nx_os_get_weather(float *temp, char *cond, size_t cond_n, float *hi, float *lo) {
  if (!S_p || !S.wx.valid) return false;
  if (temp) *temp = S.wx.t; if (hi) *hi = S.wx.hi; if (lo) *lo = S.wx.lo;
  if (cond && cond_n) snprintf(cond, cond_n, "%s", S.wx.cond);
  return true;
}
bool nx_os_get_room(float *temp, float *hum) {
  if (!S_p || !S.room.valid) return false;
  if (temp) *temp = S.room.t; if (hum) *hum = S.room.h;
  return true;
}
void nx_os_ai_text(const char *role, const char *text) {
  if (!S.ready || !role || !text) return;
  if (!text[0]) { set_text(lbl_vq, ""); set_text(lbl_va, ""); nx_sp_set(&vq_a, 0, 300, 30); nx_sp_set(&va_a, 0, 300, 30); return; }
  if (!strcmp(role, "user")) {
    snprintf(S.qa_q, sizeof S.qa_q, "%s", text); set_vq(S.qa_q);
    /* Shift into Thinking state smoothly without flat-chopping the eye capsule */
    S.listening = false; S.thinking = true;
    nx_sp_set(&E.gx, 8, 130, 18); nx_sp_set(&E.gy, -4, 130, 18); nx_sp_set(&E.tilt, 0, 150, 18);
    nx_sp_snap(&vq_a, 0); nx_sp_set(&vq_a, 1, 200, 24); nx_sp_set(&va_a, 0, 300, 30);
  } else if (!strcmp(role, "assistant")) {
    snprintf(S.qa_a, sizeof S.qa_a, "%s", text); set_va(S.qa_a);
    S.thinking = false;
    nx_sp_set(&E.gx, 0, 150, 18); nx_sp_set(&E.gy, 0, 150, 18); nx_sp_set(&E.tilt, 0, 150, 18);
    nx_sp_set(&vq_a, 0, 900, 55); nx_sp_snap(&va_a, 0); nx_sp_set(&va_a, 1, 200, 24);
  } else {
    if (S.m == M_ALARM || S.m == M_BRIEF) return;
    if (S.m != M_VOICE) { voice_enter(); S.listening = false; }
    snprintf(S.qa_a, sizeof S.qa_a, "%s", text); set_va(S.qa_a); set_text(lbl_vq, "");
    nx_sp_set(&vq_a, 0, 300, 30); nx_sp_snap(&va_a, 0); nx_sp_set(&va_a, 1, 200, 24);
    note_until = lv_tick_get() + 30000; after(1000, EV_VOICE_END, 0);
  }
}
void nx_os_speech_done(void) {
  if (!S.ready) return; S.speaking = false; E.speaking = false;
  if (S.m == M_BRIEF) { uint32_t el = lv_tick_get() - brief_t0; after(el + 900 >= BRIEF_MIN ? 900 : BRIEF_MIN - el, EV_BRIEF_ADV, S.brief_i); }
  else if (S.m == M_VOICE) after(1500, EV_VOICE_END, 0);
}
void nx_os_stir(void) { if (S.m != M_SLEEP) return; for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], .55f, 120, 14); nx_sp_set(&E.gx, (nx_eyes_rand(&E, 0, 1) < .5f ? -6.f : 6.f), 90, 16); after(1600, EV_STIR_CLOSE, 0); }
void nx_os_force(const char *w) {
  if (!strcmp(w, "idle")) go_idle();
  else if (!strcmp(w, "sleep")) { S.manual_sleep = true; go_sleep(); }
  else if (!strcmp(w, "clock")) start_glance();
  else if (!strcmp(w, "controls")) open_controls();
  else if (!strcmp(w, "cards") || !strcmp(w, "picker") || !strcmp(w, "alarms")) open_cards();
  else if (!strcmp(w, "hub")) open_hub();
  else if (!strcmp(w, "pomo")) open_pomo();
  else if (!strcmp(w, "weather")) open_weather();
  else if (!strcmp(w, "stopwatch")) open_stopwatch();
  else if (!strcmp(w, "emo")) open_emo();
  else if (!strcmp(w, "wx_clear")) { fx_wx_override = -1; fx_rare_id = 0; go_idle(); }
  else if (!strcmp(w, "wx_sun"))   { fx_wx_override = 1; fx_rare_id = 0; fx_shades_y = -110.f; fx_shades_landed = false; go_idle(); }
  else if (!strcmp(w, "wx_cloud")) { fx_wx_override = 2; fx_rare_id = 0; fx_sad_t0 = lv_tick_get(); go_idle(); }
  else if (!strcmp(w, "wx_rain"))  { fx_wx_override = 3; fx_rare_id = 0; go_idle(); }
  else if (!strcmp(w, "wx_storm")) { fx_wx_override = 4; fx_rare_id = 0; go_idle(); }
  else if (!strcmp(w, "wx_snow"))  { fx_wx_override = 5; fx_rare_id = 0; go_idle(); }
  else if (!strcmp(w, "rare_heart"))  { go_idle(); fx_start_rare(1, lv_tick_get()); }
  else if (!strcmp(w, "rare_star"))   { go_idle(); fx_start_rare(2, lv_tick_get()); }
  else if (!strcmp(w, "rare_dizzy"))  { go_idle(); fx_start_rare(3, lv_tick_get()); }
  else if (!strcmp(w, "rare_meteor")) { go_idle(); fx_start_rare(4, lv_tick_get()); }
  else if (!strcmp(w, "rare_blush"))  { go_idle(); fx_start_rare(5, lv_tick_get()); }
  else if (!strcmp(w, "alarm")) fire_alarm();
  else if (!strcmp(w, "end_night")) { mark_awake(); go_idle(); }
  else if (!strcmp(w, "brief")) briefing();
  else if (!strcmp(w, "voice")) ask();
  else if (!strcmp(w, "pair")) go_pair();
  else if (!strcmp(w, "wifi")) open_wifi(M_CONTROLS);
  else if (!strcmp(w, "boot")) boot();
  else if (!strcmp(w, "wifi_pass") && S.m == M_WIFI && wf_n > 0) wf_pick(0);
}
const char *nx_os_mode_name(void) { return MODE_NAME[S.m]; }
void nx_os_ring(const char *label) { if (!S.ready) return; dawn_pre = 0; fire_alarm(); set_text(al_ring_lbl, (label && label[0]) ? label : "Good morning"); }
time_t nx_os_snooze_time(void) {
  if (!S_p || !S.ready || !S.snooze.duration_ms) return 0;
  uint32_t rem = nx_snooze_remaining_ms(&S.snooze, lv_tick_get());
  return now_epoch() + (rem + 999u) / 1000u;
}
bool nx_os_snooze_due(void) { return S_p && S.ready && nx_snooze_due(&S.snooze, lv_tick_get()); }
void nx_os_dawn(float p) { dawn_pre = clampf(p, 0, 1); }
void nx_os_noise(void) {
  static uint32_t last; uint32_t now = lv_tick_get();
  if (!S.ready || paused || S.quiet || (last && now - last < 5000)) return;
  if (S.m == M_SLEEP) {
    static int prev = -1; last = now; nx_eyes_end_beh(&E);
    switch (pick_not(3, &prev)) {
      case 0: eye_color(NX_EYE_DAY); eyes_to(NX_PRE_IDLE, 260, 20, 0, 0, 260, 20); nx_sp_set(&E.wide, .3f, 260, 18); after(J(450), EV_N_GRUMP, 0); after(J(3600), EV_N_DOZE, 0); break;
      case 1: { int e = rnd(0, 1) < .5f; nx_sp_set(&E.cl[e], rnd(.25f, .45f), 160, 18); nx_sp_set(&E.gx, rnd(0, 1) < .5f ? -7.f : 7.f, 90, 15); after(J(1600), EV_N_DOZE, 0); break; }
      default: for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], rnd(.4f, .6f), 50, 13); after(J(700), EV_N_GROGGY, 0); after(J(2800), EV_N_DOZE, 0); break;
    }
  } else if (S.m == M_IDLE) {
    static int prev = -1; last = now; nx_eyes_end_beh(&E);
    switch (pick_not(3, &prev)) {
      case 0: nx_eyes_run(&E, NX_B_STARTLE, now); after(nx_eyes_beh_len(&E) + J(200), EV_N_CALM, 0); break;
      case 1: nx_eyes_run(&E, NX_B_NOTICE, now); after(nx_eyes_beh_len(&E) + J(150), EV_N_BEH, NX_B_GLANCE); break;
      default: nx_eyes_run(&E, NX_B_HOP, now); after(nx_eyes_beh_len(&E) + J(100), EV_N_BEH, NX_B_SQUINT); break;
    }
  }
}
void nx_os_hello(void) {
  if (!S.ready) return;
  cancel_flows(); S.follow = false; set_mode(M_HELLO); h_bye = false; E.blink_mode = 0; lv_obj_set_height(h_text, 64);
  nx_pose2 p; nx_eyes_pose(&E, NX_PRE_SLEEP, &p); nx_eyes_snap(&E, &p, 1, 1);
  eye_color(NX_EYE_NIGHT); S.eye_col = S.col->eye[NX_EYE_NIGHT];
  uint32_t t = J(800); after(t, EV_H_STIR, 0); t += J(900); after(t, EV_H_WAKE, 0); t += J(800);
  after(t, EV_H_BEH, NX_B_LOOK); t += J(1200); after(t, EV_H_BEH, NX_B_NOTICE); t += J(800); after(t, EV_H_TALK, 0);
}
void nx_os_hello_bye(void) {
  if (!S.ready) return;
  cancel_flows(); S.follow = false; set_mode(M_HELLO); h_bye = true; hidden(h_btn, true);
  eye_color(NX_EYE_DAY); eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20); nx_sp_set(&E.lidB, .42f, 220, 20); nx_sp_set(&E.lift, 5.f, 200, 18);
  lv_obj_set_height(h_text, 100);
  hello_say("All set — I'm NOCTIS.", "Tap for the time. Hold to talk. Swipe up for alarms or down for controls.");
  after(6500, EV_H_REST, 0);
}
void nx_os_pause(bool p) {
  if (paused == p) return;
  paused = p;
  if (!p) {
    S.last_tick_ms = lv_tick_get(); S.last_touch = lv_tick_get();
    if (S.m == M_CARDS) cards_refresh();
    else if (S.m == M_HUB) hub_refresh();
    else if (S.m == M_CONTROLS) ctl_refresh();
    lv_obj_invalidate(scr);
  }
}
void nx_os_tick_now(void) { frame_cb(NULL); }

#include "nx_hub.inc"
#include "nx_emo.inc"
#include "nx_face_fx.inc"
