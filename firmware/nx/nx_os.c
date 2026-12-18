#include "nx_os.h"
#include "nx_eyes.h"
#include "nx_theme.h"
#include "nx_fast.h"
#include "nx_snooze.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

/* ============================================================ state */
/* NOCTIS merge: the large state blocks are allocated in PSRAM at start (internal RAM is what the network stacks and
 * the display's DMA copies need); S, E, jobs and the cards keep their names through the macros below. */
#ifdef ESP_PLATFORM
#include "esp_heap_caps.h"
static void *nx_big(size_t n) { void *p = heap_caps_calloc(1, n, MALLOC_CAP_SPIRAM); return p ? p : calloc(1, n); }
#else
static void *nx_big(size_t n) { return calloc(1, n); }
#endif
#define DAWN_Y (W * 90 / 255)   /* NOCTIS merge: where the sunrise glow starts */
typedef enum { M_BOOT, M_IDLE, M_SLEEP, M_CLOCK, M_CONTROLS, M_PICKER, M_VOICE, M_ALARM, M_BRIEF, M_PAIR, M_WIFI, M_HELLO } mode_t_;
static const char *MODE_NAME[] = {"boot", "idle", "sleep", "clock", "controls", "picker", "voice", "alarm", "brief", "pair", "wifi", "hello"};
enum { PH_NONE = 0 };

typedef struct { float t; bool valid; char cond[20]; float hi, lo; } weather_t;
typedef struct { bool valid; float t, h; } room_t;

typedef struct {
  nx_settings cfg; nx_hal hal; bool ready;
  mode_t_ m; bool manual_sleep, stay_awake; nx_snooze snooze; int64_t fired_min;
  uint32_t flow, last_touch, last_tick_ms, last_sec;
  int page, brief_i, brief_n, brief_kind[4]; bool opening, show_time, alarm_ready, listening, speaking, follow;
  nx_phase last_phase;
  const nx_colors *col; nx_theme_id theme;
  weather_t wx; room_t room; nx_event ev[8]; int nev; int snore_min; nx_brief over; time_t sleep_start; bool ble, wifi;
  int eye_key; lv_color_t eye_col; float eye_t;           /* colour crossfade */
  char pair_code[16];
  char qa_q[240], qa_a[640], qa_say[640];   /* NOCTIS merge: long replies (was 96/200/220) */
  uint32_t save_due;
  float bl_cur; int bl_set;
  int last_min;
} nx_state_t;
static nx_state_t *S_p;
#define S (*S_p)

static nx_eyes *E_p;
#define E (*E_p)
static float dawn_pre; static bool paused;
static bool swiped;   /* NOCTIS merge: declared early so opening Controls can clear it */   /* NOCTIS merge: sunrise before an external alarm; another screen is up */
static nx_sp pg_in;   /* page change: the new page's text fades in (a full-screen slide can't hold 60 fps here) */
static nx_sp pageX, sheet, show_d, show_s, show_t, pg_vis, island_a, abar_y, dawn_a, edge_a, vq_a, va_a, brief_a;

/* ============================================================ scheduler */
enum { EV_NONE, EV_BOOT_OPEN, EV_BOOT_BLINK, EV_BOOT_END, EV_BOOT_LOOK, EV_SHOW_T, EV_SHOW_D, EV_SHOW_S, EV_ALARM_TIME,
       EV_BRIEF_SAY, EV_BRIEF_ADV, EV_BRIEF_NEXT, EV_LID_B, EV_LID_B_OFF, EV_VOICE_THINK, EV_VOICE_ANSWER, EV_VOICE_END, EV_GOCLOCK_BACK,
       EV_TOAST_OFF, EV_STIR_CLOSE, EV_ALARM_SOUND, EV_CL_OPEN, EV_LIFT_OFF, EV_WF_SCAN_TIMEOUT, EV_WF_JOIN_TIMEOUT,
       EV_N_GRUMP, EV_N_DOZE, EV_N_CALM, EV_N_BEH, EV_N_GROGGY, EV_H_BEH,
       EV_H_STIR, EV_H_DOZE, EV_H_WAKE, EV_H_LOOK, EV_H_NOTICE, EV_H_TALK, EV_H_TYPE, EV_H_LINE2, EV_H_BUTTON, EV_H_GO, EV_H_REST };
typedef struct { uint32_t due, tok; int ev, arg; bool used; } job_t;
static job_t *jobs;   /* 32 */
static void after_t(uint32_t ms, int ev, int arg, uint32_t tok) {
  for (int i = 0; i < 32; i++) if (!jobs[i].used) { jobs[i] = (job_t){lv_tick_get() + ms, tok, ev, arg, true}; return; }
}
static void after(uint32_t ms, int ev, int arg) { after_t(ms, ev, arg, S.flow); }
static void after_any(uint32_t ms, int ev, int arg) { after_t(ms, ev, arg, 0xFFFFFFFFu); }
static void handle_job(int ev, int arg);

/* ============================================================ ui objects */
static lv_obj_t *scr, *touch, *dawn, *pages, *edge[4][4], *vbar[3];   /* NOCTIS merge: 4 layers x 4 strips + 3-bar voice pill */
typedef struct { lv_obj_t *halo[2], *body, *arc, *lt, *lb, *ring; } eye_o;
static eye_o EO[2];
static lv_obj_t *lbl_date, *lbl_alabel, *lbl_hh, *lbl_mm, *lbl_sleep_time, *status_row, *lbl_status; static nx_icon ic_status;
static lv_obj_t *pdots[4], *homebar;
typedef struct { lv_obj_t *lab, *big, *t1, *t2; nx_icon ic; bool has_icon; } card_t;
static card_t *pg_p;  /* weather, next, room pages */
#define pg_w (pg_p[0])
#define pg_n (pg_p[1])
#define pg_r (pg_p[2])
static lv_obj_t *brief_root, *b_hello, *b_date; static card_t *bc;   /* 3 */ static lv_obj_t *segs[4], *segf[4];
static lv_obj_t *lbl_vq, *lbl_va;
static lv_obj_t *alarm_actions, *btn_snooze, *btn_stop;
static lv_obj_t *boot_word;
static lv_obj_t *c_sleep_txt, *c_vol_slider, *c_vol;   /* NOCTIS merge */
static nx_icon ic_c_vol;
static lv_obj_t *controls, *grab, *tile_alarm, *c_circ, *c_time, *c_label, *c_switch, *c_slider, *c_bright, *tile_sleep, *tile_more, *c_more_circ, *c_sleep_circ;
static nx_icon ic_c_alarm, ic_c_sun, ic_c_moon, ic_c_more;
static lv_obj_t *picker, *pk_band, *roller_h, *roller_m, *pk_dot[2], *pk_title, *pk_cancel, *pk_save;
static lv_obj_t *island, *island_circ, *island_txt; static nx_icon ic_island;
static lv_obj_t *pair_root, *pair_card, *pair_qr, *pair_code_lbl, *pair_title, *pair_cap;
static lv_obj_t *conn_dot;
/* on-device Wi-Fi setup */
enum { WF_LIST, WF_PASS, WF_BUSY };
static lv_obj_t *wf_root, *wf_title, *wf_back_l, *wf_act_l, *wf_scroll, *wf_hint, *wf_ta, *wf_eye_l, *wf_kb, *wf_err;
static lv_obj_t *wf_row[NX_WIFI_MAX_AP], *wf_row_name[NX_WIFI_MAX_AP], *wf_row_open[NX_WIFI_MAX_AP], *wf_row_bar[NX_WIFI_MAX_AP][4];
static lv_obj_t *tile_wifi, *c_wifi_txt, *pair_wifi_btn;
static nx_ap wf_ap[NX_WIFI_MAX_AP]; static int wf_n, wf_stage; static bool wf_scanning, wf_show_pw, wf_secure, wf_wifi_seen;
static mode_t_ wf_from = M_CONTROLS; static int wf_scan_id, wf_join_id;
static char wf_ssid[33], wf_pass[65];

#define W 480
#define CX 240
#ifndef NX_HALO
#define NX_HALO 1   /* glow halo around the eyes (measured: ~1 ms/frame) */
#endif
/* frame profiler (serial perf line): [0] jobs+springs, [1] eye physics, [2] render(), [3] backlight; parts of render(): [4] eyes,
 * [5] edge glow + dawn, [6] clock texts, [7] cards + page dots, [8] briefing/voice/alarm/hello texts, [9] sheets + island */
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
static float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
static lv_obj_t *mk(lv_obj_t *p) { lv_obj_t *o = lv_obj_create(p); lv_obj_remove_style_all(o); lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE); return o; }
static lv_obj_t *mklabel(lv_obj_t *p, int weight, int px, lv_color_t c) {
  lv_obj_t *l = lv_label_create(p); lv_label_set_text(l, ""); lv_obj_set_style_text_font(l, nx_font(weight, px), 0); lv_obj_set_style_text_color(l, c, 0);
  lv_obj_set_style_text_align(l, LV_TEXT_ALIGN_CENTER, 0); lv_label_set_long_mode(l, LV_LABEL_LONG_CLIP); lv_obj_remove_flag(l, LV_OBJ_FLAG_CLICKABLE); return l;
}
/* centre a one-line label horizontally in [x0,x0+w) and vertically around cy */
static void place(lv_obj_t *l, int x0, int w, float cy) {
  const lv_font_t *f = lv_obj_get_style_text_font(l, 0); int lh = lv_font_get_line_height(f);
  lv_obj_set_width(l, w); lv_obj_set_pos(l, x0, (int)(cy - lh / 2.f + .5f));
}
/* centre digits (cap-height ~0.7 em) on cy */
static void place_digits(lv_obj_t *l, int x0, int w, float cy, int px) {
  const lv_font_t *f = lv_obj_get_style_text_font(l, 0); int lh = lv_font_get_line_height(f); int baseline = lh - f->base_line;
  lv_obj_set_width(l, w); lv_obj_set_pos(l, x0, (int)(cy - (baseline - .35f * px) + .5f));
}
static void set_text(lv_obj_t *l, const char *t) { if (strcmp(lv_label_get_text(l), t)) lv_label_set_text(l, t); }

/* NOCTIS merge: long text from the assistant fits its box: the biggest of `px` that fits, and if even the smallest
 * doesn't, the latest sentences (with "..." in front) */
static bool fits(const char *t, const lv_font_t *f, int w, int h, int ls) {
  lv_point_t sz; lv_text_get_size(&sz, t, f, 0, ls, w, LV_TEXT_FLAG_NONE); return sz.y <= h;
}
static void fit_text(lv_obj_t *l, const char *t, int weight, const int *px, int n) {
  int w = lv_obj_get_width(l), h = lv_obj_get_height(l), ls = lv_obj_get_style_text_line_space(l, 0);
  const lv_font_t *f = NULL;
  for (int i = 0; i < n; i++) { f = nx_font(weight, px[i]); if (fits(t, f, w, h, ls)) break; }
  if (lv_obj_get_style_text_font(l, 0) != f) lv_obj_set_style_text_font(l, f, 0);
  if (fits(t, f, w, h, ls)) { set_text(l, t); return; }
  static char tail[700];
  for (const char *p = t; *p; p++) {
    if ((p[0] == '.' || p[0] == '!' || p[0] == '?' || p[0] == ',') && p[1] == ' ') {
      snprintf(tail, sizeof tail, "...%s", p + 2);
      if (fits(tail, f, w, h, ls)) { set_text(l, tail); return; }
    }
  }
  set_text(l, t);   /* one huge sentence: the label's own "..." cuts it */
}
static const int VA_PX[] = {26, 23, 20, 18}, VQ_PX[] = {19, 17, 15};
static void set_va(const char *t) { if (t[0]) fit_text(lbl_va, t, NX_W_SEMIBOLD, VA_PX, 4); else set_text(lbl_va, t); }
static void set_vq(const char *t) { if (t[0]) fit_text(lbl_vq, t, NX_W_MEDIUM, VQ_PX, 3); else set_text(lbl_vq, t); }
static void txt_opa(lv_obj_t *l, float a) { lv_obj_set_style_text_opa(l, (lv_opa_t)clampf(a * 255, 0, 255), 0); }
/* only touch the flag when it changes: showing an already-visible object still makes LVGL redraw it */
static void hidden(lv_obj_t *o, bool h) { if (lv_obj_has_flag(o, LV_OBJ_FLAG_HIDDEN) == h) return; if (h) lv_obj_add_flag(o, LV_OBJ_FLAG_HIDDEN); else lv_obj_remove_flag(o, LV_OBJ_FLAG_HIDDEN); }

static void card_make(lv_obj_t *parent, card_t *c, int xoff, bool icon, nx_icon_kind ik, int labpx, int labw, float labcy) {
  const nx_colors *k = S.col;
  c->lab = mklabel(parent, labpx > 20 ? NX_W_MEDIUM : NX_W_SEMIBOLD, labpx, k->fg2);
  c->has_icon = icon; if (icon) nx_icon_create(&c->ic, parent, ik, 16);
  place(c->lab, xoff, W, labcy);
  c->big = mklabel(parent, NX_W_LIGHT, 112, k->fg); c->t1 = mklabel(parent, NX_W_SEMIBOLD, 26, k->fg); c->t2 = mklabel(parent, NX_W_MEDIUM, 18, k->fg2);
}
static void card_layout(card_t *c, int xoff, int bigpx, float bigcy, float t1cy, int t1px, float t2cy) {
  lv_obj_set_style_text_font(c->big, nx_font(NX_W_LIGHT, bigpx), 0); place_digits(c->big, xoff, W, bigcy, bigpx);
  lv_obj_set_style_text_font(c->t1, nx_font(NX_W_SEMIBOLD, t1px), 0); place(c->t1, xoff, W, t1cy); place(c->t2, xoff, W, t2cy);
  lv_obj_t *one[2] = {c->t1, c->t2};   /* NOCTIS merge: one line each, ending in "..." (a long event title ran off both edges) */
  for (int i = 0; i < 2; i++) { lv_obj_set_width(one[i], W - 48); lv_obj_set_x(one[i], xoff + 24);
    lv_obj_set_height(one[i], lv_font_get_line_height(lv_obj_get_style_text_font(one[i], 0))); lv_label_set_long_mode(one[i], LV_LABEL_LONG_DOT); }
}
/* lab + icon side by side, centred */
static void card_lab(card_t *c, int xoff, const char *text) {
  set_text(c->lab, text); lv_obj_set_width(c->lab, LV_SIZE_CONTENT); lv_obj_update_layout(c->lab);
  int tw = lv_obj_get_width(c->lab), total = tw + (c->has_icon ? 16 + 7 : 0), x0 = xoff + (W - total) / 2;
  int ly = lv_obj_get_y(c->lab);
  if (c->has_icon) { lv_obj_set_pos(c->ic.root, x0, ly + lv_obj_get_height(c->lab) / 2 - 8); lv_obj_set_pos(c->lab, x0 + 23, ly); } else lv_obj_set_pos(c->lab, xoff + (W - tw) / 2, ly);
}

static void on_touch(lv_event_t *e);
static void on_ctl(lv_event_t *e);
static void on_wifi(lv_event_t *e);
static lv_color_t tile2(void);
static void tile_style(lv_obj_t *o, int radius) {
  lv_obj_set_style_radius(o, radius, 0); lv_obj_set_style_bg_color(o, S.col->tile, 0); lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0); lv_obj_set_style_border_width(o, 0, 0);
  lv_obj_add_flag(o, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(o, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_style_transform_pivot_x(o, lv_pct(50), 0); lv_obj_set_style_transform_pivot_y(o, lv_pct(50), 0);
  lv_obj_set_style_transform_scale(o, 244, LV_STATE_PRESSED);
}

static void build_eyes(void) {
  for (int i = 0; i < 2; i++) {
    eye_o *o = &EO[i];
    for (int h = 0; h < 2; h++) { o->halo[h] = mk(scr); lv_obj_set_style_radius(o->halo[h], LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(o->halo[h], 0, 0); }
    o->ring = mk(scr); lv_obj_set_style_radius(o->ring, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(o->ring, 0, 0); lv_obj_set_style_border_width(o->ring, 2, 0); lv_obj_set_style_border_opa(o->ring, 0, 0);
    o->body = mk(scr); lv_obj_set_style_radius(o->body, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(o->body, LV_OPA_COVER, 0);
    lv_obj_t *el[4] = {o->halo[0], o->halo[1], o->body, o->ring};
    for (int q = 0; q < 4; q++) { lv_obj_set_style_transform_pivot_x(el[q], lv_pct(50), 0); lv_obj_set_style_transform_pivot_y(el[q], lv_pct(50), 0); }
    o->arc = lv_arc_create(scr); lv_obj_remove_flag(o->arc, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_style(o->arc, NULL, LV_PART_KNOB);
    lv_obj_set_style_arc_opa(o->arc, 0, LV_PART_INDICATOR); lv_arc_set_bg_angles(o->arc, 19, 161); lv_obj_set_style_arc_rounded(o->arc, true, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(o->arc, 0, 0); lv_obj_set_style_arc_opa(o->arc, 0, LV_PART_MAIN);
    o->lt = mk(scr); lv_obj_set_style_bg_opa(o->lt, LV_OPA_COVER, 0); hidden(o->lt, true);
    o->lb = mk(scr); lv_obj_set_style_bg_opa(o->lb, LV_OPA_COVER, 0); hidden(o->lb, true);
  }
}

static void build_ui(void) {
  const nx_colors *k = S.col;
  scr = lv_screen_active(); lv_obj_set_style_bg_color(scr, k->scr, 0); lv_obj_set_style_bg_opa(scr, LV_OPA_COVER, 0); lv_obj_remove_flag(scr, LV_OBJ_FLAG_SCROLLABLE);
  /* gesture layer */
  touch = lv_obj_create(scr); lv_obj_remove_style_all(touch); lv_obj_set_size(touch, W, W); lv_obj_add_flag(touch, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(touch, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(touch, on_touch, LV_EVENT_ALL, NULL);
  /* alarm dawn glow: vertical gradient scr → dawn (opaque; equal to a translucent glow on a solid ground) */
  /* NOCTIS merge: drawn by dawn_render (dithered) instead of an LVGL gradient, which bands into lines on RGB565 */
  dawn = lv_image_create(scr); lv_obj_remove_flag(dawn, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_pos(dawn, 0, DAWN_Y); lv_obj_set_size(dawn, W, W - DAWN_Y); hidden(dawn, true);
  /* pages */
  pages = mk(scr); lv_obj_set_size(pages, 4 * W, W);
  lbl_date = mklabel(pages, NX_W_MEDIUM, 20, k->fg2); place(lbl_date, 0, W, 108);
  lbl_alabel = mklabel(pages, NX_W_MEDIUM, 20, k->fg2); set_text(lbl_alabel, "Alarm"); place(lbl_alabel, 0, W, 108);
  lbl_hh = mklabel(pages, NX_W_SEMIBOLD, 140, k->fg); lv_obj_set_style_text_align(lbl_hh, LV_TEXT_ALIGN_RIGHT, 0);
  lbl_mm = mklabel(pages, NX_W_SEMIBOLD, 140, k->fg); lv_obj_set_style_text_align(lbl_mm, LV_TEXT_ALIGN_LEFT, 0);
  lbl_sleep_time = mklabel(scr, NX_W_MEDIUM, 45, k->night_fg);
  place(lbl_sleep_time, 0, W, 210); hidden(lbl_sleep_time, true);
  status_row = mk(pages); lv_obj_set_size(status_row, W, 30); lv_obj_set_pos(status_row, 0, 319);
  lv_obj_set_flex_flow(status_row, LV_FLEX_FLOW_ROW); lv_obj_set_flex_align(status_row, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER); lv_obj_set_style_pad_column(status_row, 7, 0);
  nx_icon_create(&ic_status, status_row, NX_IC_ALARM, 17);
  lbl_status = mklabel(status_row, NX_W_SEMIBOLD, 17, k->fg2); lv_obj_set_width(lbl_status, LV_SIZE_CONTENT);
  /* page 1 weather */
  card_make(pages, &pg_w, W, false, NX_IC_SUN, 28, W, 104);
  card_layout(&pg_w, W, 150, 202, 300, 21, 332); lv_obj_set_style_text_font(pg_w.t2, nx_font(NX_W_SEMIBOLD, 21), 0); lv_obj_set_style_text_color(pg_w.t2, k->fg, 0);
  lv_obj_set_height(pg_w.t2, lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 21)));
  /* page 2 next event */
  card_make(pages, &pg_n, 2 * W, true, NX_IC_CAL, 15, W, 104); card_layout(&pg_n, 2 * W, 112, 192, 290, 26, 326);
  /* page 3 room */
  card_make(pages, &pg_r, 3 * W, true, NX_IC_HOME, 15, W, 104); card_layout(&pg_r, 3 * W, 132, 201, 300, 26, 334);
  /* 1-tap floating bottom dock: jump straight to Clock, Weather, Calendar, or Controls with zero endless swiping */
  for (int i = 0; i < 4; i++) {
    pdots[i] = lv_obj_create(scr);
    lv_obj_remove_style_all(pdots[i]);
    lv_obj_set_size(pdots[i], 52, 34);
    lv_obj_set_style_radius(pdots[i], 17, 0);
    lv_obj_set_style_bg_opa(pdots[i], LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(pdots[i], k->tile, 0);
    lv_obj_set_style_border_width(pdots[i], 1, 0);
    lv_obj_set_style_border_color(pdots[i], k->fg3, 0);
    lv_obj_set_style_border_opa(pdots[i], LV_OPA_40, 0);
    lv_obj_set_pos(pdots[i], 240 - 116 + i * 60, 418);
    lv_obj_add_flag(pdots[i], LV_OBJ_FLAG_CLICKABLE);
    lv_obj_remove_flag(pdots[i], LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_add_event_cb(pdots[i], on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)(200 + i));
    lv_obj_t *dl = mklabel(pdots[i], NX_W_SEMIBOLD, 11, k->fg2);
    static const char *const DN[4] = {"Time", "Sky", "Plan", "More"};
    lv_label_set_text(dl, DN[i]);
    lv_obj_set_width(dl, 52);
    lv_obj_set_pos(dl, 0, 10);
  }
  homebar = mk(scr); lv_obj_set_size(homebar, 120, 5); lv_obj_set_pos(homebar, 180, 463); lv_obj_set_style_radius(homebar, 3, 0); lv_obj_set_style_bg_opa(homebar, LV_OPA_COVER, 0);
  /* briefing */
  brief_root = mk(scr); lv_obj_set_size(brief_root, W, W);
  b_hello = mklabel(brief_root, NX_W_SEMIBOLD, 34, k->fg); place(b_hello, 0, W, 322);
  b_date = mklabel(brief_root, NX_W_MEDIUM, 18, k->fg2); place(b_date, 0, W, 360);
  card_make(brief_root, &bc[0], 0, true, NX_IC_SUN, 15, W, 104); card_layout(&bc[0], 0, 112, 192, 290, 26, 326);
  card_make(brief_root, &bc[1], 0, true, NX_IC_CAL, 15, W, 104); card_layout(&bc[1], 0, 112, 192, 290, 26, 326);
  card_make(brief_root, &bc[2], 0, true, NX_IC_BED, 15, W, 104); card_layout(&bc[2], 0, 112, 192, 290, 26, 326);
  for (int i = 0; i < 4; i++) {
    segs[i] = mk(brief_root); lv_obj_set_size(segs[i], 40, 3); lv_obj_set_style_radius(segs[i], 2, 0); lv_obj_set_style_bg_opa(segs[i], LV_OPA_COVER, 0);
    segf[i] = mk(segs[i]); lv_obj_set_size(segf[i], 0, 3); lv_obj_set_style_bg_opa(segf[i], LV_OPA_COVER, 0); lv_obj_set_pos(segf[i], 0, 0);
  }
  hidden(brief_root, true);
  /* edge glow (soft frame while listening) */
  /* NOCTIS merge: each glow layer is four thin strips. A full-screen bordered object made LVGL redraw the whole
   * screen on every frame of the pulse (the lag when a conversation started). */
  for (int i = 0; i < 4; i++) {
    int o = i * 4, len = W - 2 * o;
    const int R[4][4] = {{o, o, len, 4}, {o, W - o - 4, len, 4}, {o, o + 4, 4, len - 8}, {W - o - 4, o + 4, 4, len - 8}};
    for (int j = 0; j < 4; j++) { edge[i][j] = mk(scr); lv_obj_set_pos(edge[i][j], R[j][0], R[j][1]); lv_obj_set_size(edge[i][j], R[j][2], R[j][3]);
      lv_obj_set_style_bg_opa(edge[i][j], 0, 0); hidden(edge[i][j], true); }
  }
  build_eyes();
  /* voice */
  lbl_vq = mklabel(scr, NX_W_MEDIUM, 19, k->fg2); lv_obj_set_size(lbl_vq, 368, 150); lv_obj_set_pos(lbl_vq, 56, 316); lv_label_set_long_mode(lbl_vq, LV_LABEL_LONG_WRAP);
  lbl_va = mklabel(scr, NX_W_SEMIBOLD, 26, k->fg); lv_obj_set_size(lbl_va, 384, 170); lv_obj_set_pos(lbl_va, 48, 296); lv_label_set_long_mode(lbl_va, LV_LABEL_LONG_DOT);   /* long replies end in "..." instead of running off the screen */
  lv_obj_set_style_text_line_space(lbl_va, 4, 0);
  txt_opa(lbl_vq, 0); txt_opa(lbl_va, 0);
  /* 3-bar Siri-style voice pill under the eyes (replaces heavy full-screen border glow) */
  for (int i = 0; i < 3; i++) {
    vbar[i] = mk(scr);
    lv_obj_set_size(vbar[i], 8, 10);
    lv_obj_set_pos(vbar[i], 240 - 19 + i * 15, 268);
    lv_obj_set_style_radius(vbar[i], 4, 0);
    lv_obj_set_style_bg_color(vbar[i], k->edge_listen, 0);
    lv_obj_set_style_bg_opa(vbar[i], LV_OPA_COVER, 0);
    hidden(vbar[i], true);
  }
  /* alarm buttons */
  alarm_actions = mk(scr); lv_obj_set_size(alarm_actions, W, 80); lv_obj_set_pos(alarm_actions, 0, 372); hidden(alarm_actions, true);
  btn_snooze = lv_obj_create(alarm_actions); btn_stop = lv_obj_create(alarm_actions);
  lv_obj_t *bs[2] = {btn_snooze, btn_stop}; const char *bt[2] = {"Snooze", "I’m up"};
  for (int i = 0; i < 2; i++) { lv_obj_remove_style_all(bs[i]); lv_obj_set_size(bs[i], 193, 68); lv_obj_set_pos(bs[i], 40 + i * 207, 0); tile_style(bs[i], 34);
    lv_obj_set_style_bg_color(bs[i], i ? k->amber : k->tile, 0);
    lv_obj_set_style_bg_color(bs[i], i ? nx_mix(k->amber, k->scr, .25f) : nx_mix(k->tile, k->indigo, .25f), LV_STATE_PRESSED);
    if (!i) { lv_obj_set_style_border_width(bs[i], 1, 0); lv_obj_set_style_border_color(bs[i], k->indigo, 0); lv_obj_set_style_border_opa(bs[i], LV_OPA_50, 0); }
    lv_obj_add_event_cb(bs[i], on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)(100 + i));
    lv_obj_t *l = mklabel(bs[i], NX_W_SEMIBOLD, 19, i ? k->acc_ink : k->fg); lv_obj_set_width(l, 193); lv_obj_set_pos(l, 0, 34 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 19)) / 2); lv_label_set_text(l, bt[i]); }
  /* boot */
  boot_word = mklabel(scr, NX_W_MEDIUM, 28, k->fg); lv_label_set_text(boot_word, "NOCTIS"); lv_obj_set_style_text_letter_space(boot_word, 6, 0); place(boot_word, 0, W, 240); txt_opa(boot_word, 0);
}

/* NOCTIS merge: the sheet's rows start 8 px higher, so the Wi-Fi row isn't pressed against the bottom edge (4 px) */
enum { CY0 = 44, CY1 = 170 };
static void build_controls(void) {
  const nx_colors *k = S.col;
  controls = mk(scr); lv_obj_set_size(controls, W, W); lv_obj_set_style_bg_color(controls, k->scr, 0); lv_obj_set_style_bg_opa(controls, LV_OPA_COVER, 0);
  lv_obj_add_flag(controls, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(controls, on_touch, LV_EVENT_ALL, NULL);
  grab = mk(controls); lv_obj_set_size(grab, 40, 5); lv_obj_set_pos(grab, 220, 12); lv_obj_set_style_radius(grab, 3, 0); lv_obj_set_style_bg_opa(grab, LV_OPA_COVER, 0); lv_obj_set_style_bg_color(grab, k->fg3, 0);
  /* alarm tile */
  tile_alarm = lv_obj_create(controls); lv_obj_remove_style_all(tile_alarm); lv_obj_set_size(tile_alarm, 432, 112); lv_obj_set_pos(tile_alarm, 24, CY0); tile_style(tile_alarm, 30);
  lv_obj_remove_flag(tile_alarm, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_t *hit = lv_obj_create(tile_alarm); lv_obj_remove_style_all(hit); lv_obj_set_size(hit, 330, 112); lv_obj_add_flag(hit, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(hit, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  c_circ = mk(hit); lv_obj_set_size(c_circ, 52, 52); lv_obj_set_pos(c_circ, 18, 30); lv_obj_set_style_radius(c_circ, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(c_circ, LV_OPA_COVER, 0);
  nx_icon_create(&ic_c_alarm, c_circ, NX_IC_ALARM, 24); lv_obj_set_pos(ic_c_alarm.root, 14, 14);
  c_label = mklabel(hit, NX_W_SEMIBOLD, 15, k->fg2); lv_obj_set_style_text_align(c_label, LV_TEXT_ALIGN_LEFT, 0); lv_obj_set_width(c_label, 240); lv_obj_set_pos(c_label, 84, 24);
  c_time = mklabel(hit, NX_W_SEMIBOLD, 44, k->fg); lv_obj_set_style_text_align(c_time, LV_TEXT_ALIGN_LEFT, 0); lv_obj_set_width(c_time, 240); lv_obj_set_pos(c_time, 84, 46);
  c_switch = lv_switch_create(tile_alarm); lv_obj_set_size(c_switch, 64, 39); lv_obj_set_pos(c_switch, 432 - 22 - 64, 36);
  lv_obj_set_style_bg_color(c_switch, lv_color_hex(0x2A2D3D), 0); lv_obj_set_style_bg_color(c_switch, k->amber, LV_PART_INDICATOR | LV_STATE_CHECKED);
  lv_obj_set_style_bg_color(c_switch, lv_color_hex(0xE8E5DF), LV_PART_KNOB); lv_obj_set_style_bg_color(c_switch, k->acc_ink, LV_PART_KNOB | LV_STATE_CHECKED);
  lv_obj_set_style_pad_all(c_switch, 3, LV_PART_KNOB);
  lv_obj_set_style_bg_opa(c_switch, LV_OPA_COVER, LV_PART_MAIN); lv_obj_set_style_bg_color(c_switch, lv_color_hex(0x2A2D3D), LV_PART_MAIN);
  lv_obj_add_event_cb(c_switch, on_ctl, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)2);
  /* brightness slider */
  int bw = S.hal.volume_set ? 100 : 209;   /* NOCTIS merge: half width when there is a volume slider */
  c_slider = lv_slider_create(controls); lv_obj_set_size(c_slider, bw, 252); lv_obj_set_pos(c_slider, 24, CY1); lv_slider_set_range(c_slider, 5, 100);
  lv_obj_set_style_radius(c_slider, 30, LV_PART_MAIN); lv_obj_set_style_radius(c_slider, 30, LV_PART_INDICATOR); lv_obj_set_style_bg_color(c_slider, k->tile, LV_PART_MAIN);
  lv_obj_set_style_bg_opa(c_slider, LV_OPA_COVER, LV_PART_MAIN); lv_obj_set_style_bg_color(c_slider, k->amber, LV_PART_INDICATOR); lv_obj_set_style_bg_opa(c_slider, LV_OPA_COVER, LV_PART_INDICATOR);
  lv_obj_set_style_bg_opa(c_slider, 0, LV_PART_KNOB); lv_obj_set_style_pad_all(c_slider, 0, LV_PART_KNOB); lv_obj_set_style_border_width(c_slider, 0, LV_PART_KNOB);
  lv_obj_set_style_clip_corner(c_slider, true, 0);
  lv_obj_add_event_cb(c_slider, on_ctl, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)3);
  c_bright = mklabel(controls, NX_W_SEMIBOLD, 15, k->fg2); lv_obj_set_pos(c_bright, 24, CY1 + 20); lv_obj_set_width(c_bright, bw);
  lv_obj_set_style_text_color(c_bright, k->fg2, 0); lv_obj_remove_flag(c_bright, LV_OBJ_FLAG_CLICKABLE);
  nx_icon_create(&ic_c_sun, controls, NX_IC_SUN, 28); lv_obj_set_pos(ic_c_sun.root, 24 + bw / 2 - 14, CY1 + 252 - 22 - 28);
  if (S.hal.volume_set) {   /* NOCTIS merge: volume */
    c_vol_slider = lv_slider_create(controls); lv_obj_set_size(c_vol_slider, 100, 252); lv_obj_set_pos(c_vol_slider, 133, CY1); lv_slider_set_range(c_vol_slider, 0, 100);
    lv_obj_set_style_radius(c_vol_slider, 30, LV_PART_MAIN); lv_obj_set_style_radius(c_vol_slider, 30, LV_PART_INDICATOR); lv_obj_set_style_bg_color(c_vol_slider, k->tile, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(c_vol_slider, LV_OPA_COVER, LV_PART_MAIN); lv_obj_set_style_bg_color(c_vol_slider, k->indigo, LV_PART_INDICATOR); lv_obj_set_style_bg_opa(c_vol_slider, LV_OPA_COVER, LV_PART_INDICATOR);
    lv_obj_set_style_bg_opa(c_vol_slider, 0, LV_PART_KNOB); lv_obj_set_style_pad_all(c_vol_slider, 0, LV_PART_KNOB); lv_obj_set_style_border_width(c_vol_slider, 0, LV_PART_KNOB);
    lv_obj_set_style_clip_corner(c_vol_slider, true, 0);
    lv_obj_add_event_cb(c_vol_slider, on_ctl, LV_EVENT_VALUE_CHANGED, (void *)(intptr_t)12);
    lv_obj_add_event_cb(c_vol_slider, on_ctl, LV_EVENT_RELEASED, (void *)(intptr_t)13);
    c_vol = mklabel(controls, NX_W_SEMIBOLD, 15, k->fg2); lv_obj_set_pos(c_vol, 133, CY1 + 20); lv_obj_set_width(c_vol, 100); lv_obj_remove_flag(c_vol, LV_OBJ_FLAG_CLICKABLE);
    nx_icon_create(&ic_c_vol, controls, NX_IC_SPEAKER, 26); lv_obj_set_pos(ic_c_vol.root, 133 + 50 - 13, CY1 + 252 - 22 - 26);
  }
  /* sleep + More tiles (sound is always on: no switch for it) */
  tile_sleep = lv_obj_create(controls); lv_obj_remove_style_all(tile_sleep); lv_obj_set_size(tile_sleep, 209, 119); lv_obj_set_pos(tile_sleep, 247, CY1); tile_style(tile_sleep, 30);
  lv_obj_add_event_cb(tile_sleep, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)4);
  c_sleep_circ = mk(tile_sleep); lv_obj_set_size(c_sleep_circ, 44, 44); lv_obj_set_pos(c_sleep_circ, 18, 16); lv_obj_set_style_radius(c_sleep_circ, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(c_sleep_circ, LV_OPA_COVER, 0);
  nx_icon_create(&ic_c_moon, c_sleep_circ, NX_IC_MOON, 20); lv_obj_set_pos(ic_c_moon.root, 12, 12);
  lv_obj_t *l1 = mklabel(tile_sleep, NX_W_SEMIBOLD, 16, k->fg); lv_obj_set_style_text_align(l1, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_text(l1, "Sleep"); lv_obj_set_pos(l1, 18, 66); lv_obj_set_width(l1, 170);
  lv_obj_t *l2 = mklabel(tile_sleep, NX_W_MEDIUM, 14, k->fg2); lv_obj_set_style_text_align(l2, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_text(l2, "Start now"); lv_obj_set_pos(l2, 18, 88); lv_obj_set_width(l2, 170);
  c_sleep_txt = l2;
  if (S.hal.open_more) {   /* NOCTIS merge: More (alarms, personality, Google Calendar, board test) */
    tile_more = lv_obj_create(controls); lv_obj_remove_style_all(tile_more); lv_obj_set_size(tile_more, 209, 119); lv_obj_set_pos(tile_more, 247, CY1 + 133); tile_style(tile_more, 30);
    lv_obj_add_event_cb(tile_more, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)11);
    c_more_circ = mk(tile_more); lv_obj_set_size(c_more_circ, 44, 44); lv_obj_set_pos(c_more_circ, 18, 16); lv_obj_set_style_radius(c_more_circ, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(c_more_circ, LV_OPA_COVER, 0);
    nx_icon_create(&ic_c_more, c_more_circ, NX_IC_DOTS, 20); lv_obj_set_pos(ic_c_more.root, 12, 12);
    lv_obj_t *l3 = mklabel(tile_more, NX_W_SEMIBOLD, 16, k->fg); lv_obj_set_style_text_align(l3, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_text(l3, "More"); lv_obj_set_pos(l3, 18, 66); lv_obj_set_width(l3, 170);
    lv_obj_t *l4 = mklabel(tile_more, NX_W_MEDIUM, 14, k->fg2); lv_obj_set_style_text_align(l4, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_text(l4, "Alarms, calendar"); lv_obj_set_pos(l4, 18, 88); lv_obj_set_width(l4, 170);
  }
  /* wi-fi row */
  int wifi_w = 432;
  tile_wifi = lv_obj_create(controls); lv_obj_remove_style_all(tile_wifi); lv_obj_set_size(tile_wifi, wifi_w, 36); lv_obj_set_pos(tile_wifi, 24, CY1 + 262); tile_style(tile_wifi, 18);
  lv_obj_add_event_cb(tile_wifi, on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)8);
  lv_obj_add_event_cb(tile_wifi, on_ctl, LV_EVENT_LONG_PRESSED, (void *)(intptr_t)10);   /* hidden: panel black-level calibration */
  lv_obj_t *l4 = mklabel(tile_wifi, NX_W_SEMIBOLD, 16, k->fg); lv_obj_set_style_text_align(l4, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_text(l4, "Wi-Fi"); lv_obj_set_width(l4, 120);
  lv_obj_set_pos(l4, 20, 18 - lv_font_get_line_height(nx_font(NX_W_SEMIBOLD, 16)) / 2);
  c_wifi_txt = mklabel(tile_wifi, NX_W_MEDIUM, 14, k->fg2); lv_obj_set_style_text_align(c_wifi_txt, LV_TEXT_ALIGN_RIGHT, 0); lv_label_set_long_mode(c_wifi_txt, LV_LABEL_LONG_DOT);
  int wtw = wifi_w == 432 ? 260 : 100;
  lv_obj_set_width(c_wifi_txt, wtw); lv_obj_set_pos(c_wifi_txt, wifi_w - 20 - wtw, 18 - lv_font_get_line_height(nx_font(NX_W_MEDIUM, 14)) / 2);
  /* NOCTIS merge: a swipe down that starts on a tile closes the sheet too (only the gaps between the tiles did):
   * the tiles pass their touches on to the sheet. Not the sliders and the switch, which use the drag themselves. */
  lv_obj_t *pass[] = {hit, tile_alarm, tile_sleep, tile_more, tile_wifi};
  for (int i = 0; i < 5; i++) if (pass[i]) lv_obj_add_flag(pass[i], LV_OBJ_FLAG_EVENT_BUBBLE);
  hidden(controls, true);
}

static void build_picker(void) {
  const nx_colors *k = S.col;
  picker = mk(scr); lv_obj_set_size(picker, W, W); lv_obj_set_style_bg_color(picker, k->scr, 0); lv_obj_set_style_bg_opa(picker, LV_OPA_COVER, 0);
  pk_band = mk(picker); lv_obj_set_size(pk_band, 392, 84); lv_obj_set_pos(pk_band, 44, 224); lv_obj_set_style_radius(pk_band, 20, 0); lv_obj_set_style_bg_color(pk_band, k->tile, 0); lv_obj_set_style_bg_opa(pk_band, LV_OPA_COVER, 0);
  pk_title = mklabel(picker, NX_W_SEMIBOLD, 18, k->fg); lv_label_set_text(pk_title, "Alarm"); place(pk_title, 0, W, 42);
  pk_cancel = lv_obj_create(picker); pk_save = lv_obj_create(picker);
  lv_obj_t *bb[2] = {pk_cancel, pk_save}; const char *bt[2] = {"Cancel", "Save"};
  for (int i = 0; i < 2; i++) { lv_obj_remove_style_all(bb[i]); lv_obj_set_size(bb[i], 110, 56); lv_obj_set_pos(bb[i], i ? W - 16 - 110 : 16, 14); lv_obj_add_flag(bb[i], LV_OBJ_FLAG_CLICKABLE);
    lv_obj_add_event_cb(bb[i], on_ctl, LV_EVENT_CLICKED, (void *)(intptr_t)(6 + i));
    lv_obj_t *l = mklabel(bb[i], i ? NX_W_SEMIBOLD : NX_W_MEDIUM, 18, i ? k->acc : k->fg2); lv_label_set_text(l, bt[i]); lv_obj_set_width(l, 110);
    lv_obj_set_style_text_align(l, i ? LV_TEXT_ALIGN_RIGHT : LV_TEXT_ALIGN_LEFT, 0); lv_obj_set_pos(l, 0, 28 - lv_font_get_line_height(nx_font(NX_W_MEDIUM, 18)) / 2); }
  static char hopt[24 * 3 + 1], mopt[12 * 3 + 1]; hopt[0] = mopt[0] = 0;
  for (int i = 0; i < 24; i++) { char t[8]; snprintf(t, sizeof t, i < 23 ? "%02d\n" : "%02d", i); strcat(hopt, t); }
  for (int i = 0; i < 12; i++) { char t[8]; snprintf(t, sizeof t, i < 11 ? "%02d\n" : "%02d", i * 5); strcat(mopt, t); }
  lv_obj_t *rr[2];
  for (int i = 0; i < 2; i++) {
    lv_obj_t *r = lv_roller_create(picker); rr[i] = r;
    lv_roller_set_options(r, i ? mopt : hopt, LV_ROLLER_MODE_INFINITE); lv_obj_set_size(r, 150, 336); lv_obj_set_pos(r, i ? 276 : 54, 98);
    const lv_font_t *f = nx_font(NX_W_SEMIBOLD, 64); lv_obj_set_style_text_font(r, f, 0); lv_obj_set_style_text_line_space(r, 84 - lv_font_get_line_height(f), 0);
    lv_obj_set_style_bg_opa(r, 0, 0); lv_obj_set_style_border_width(r, 0, 0); lv_obj_set_style_pad_all(r, 0, 0); lv_obj_set_style_text_align(r, LV_TEXT_ALIGN_CENTER, 0);
    lv_obj_set_style_text_color(r, k->fg3, LV_PART_MAIN); lv_obj_set_style_text_color(r, k->fg, LV_PART_SELECTED); lv_obj_set_style_bg_opa(r, 0, LV_PART_SELECTED);
    lv_obj_set_style_outline_width(r, 0, 0);
  }
  roller_h = rr[0]; roller_m = rr[1];
  for (int i = 0; i < 2; i++) { pk_dot[i] = mk(picker); lv_obj_set_size(pk_dot[i], 12, 12); lv_obj_set_style_radius(pk_dot[i], LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(pk_dot[i], LV_OPA_COVER, 0); lv_obj_set_style_bg_color(pk_dot[i], k->fg, 0); lv_obj_set_pos(pk_dot[i], 234, 250 + i * 36); }
  hidden(picker, true);
}

/* NOCTIS merge: the password keyboard is our own key maps in the UI's font, like the setup's (onboard.c). LVGL's
 * keyboard needs its built-in symbol font and paints every control key in the accent colour. */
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
  else { lv_textarea_add_text(wf_ta, k); if (kb_mode == 1) kb_set(0); }   /* one capital, like a phone */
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
  lv_obj_add_flag(wf_root, LV_OBJ_FLAG_CLICKABLE);   /* swallow stray touches */
  wf_title = mklabel(wf_root, NX_W_SEMIBOLD, 18, k->fg); lv_label_set_text(wf_title, "Wi-Fi"); place(wf_title, 100, W - 200, 42); lv_label_set_long_mode(wf_title, LV_LABEL_LONG_DOT);
  wf_button(wf_root, 16, 110, "Back", false, false, 200, &wf_back_l);
  wf_button(wf_root, W - 16 - 110, 110, "Scan", true, true, 201, &wf_act_l);

  /* stage 1: networks */
  wf_scroll = lv_obj_create(wf_root); lv_obj_remove_style_all(wf_scroll); lv_obj_set_size(wf_scroll, W, W - 80); lv_obj_set_pos(wf_scroll, 0, 80);
  lv_obj_add_flag(wf_scroll, LV_OBJ_FLAG_SCROLLABLE); lv_obj_set_scroll_dir(wf_scroll, LV_DIR_VER); lv_obj_set_scrollbar_mode(wf_scroll, LV_SCROLLBAR_MODE_OFF);
  lv_obj_set_style_pad_bottom(wf_scroll, 20, 0);
  const lv_font_t *nf = nx_font(NX_W_MEDIUM, 22), *of = nx_font(NX_W_MEDIUM, 14);
  for (int i = 0; i < NX_WIFI_MAX_AP; i++) {
    lv_obj_t *r = lv_obj_create(wf_scroll); lv_obj_remove_style_all(r); wf_row[i] = r; lv_obj_set_size(r, 432, 60); lv_obj_set_pos(r, 24, 4 + i * 68);
    lv_obj_set_style_radius(r, 20, 0); lv_obj_set_style_bg_color(r, k->tile, 0); lv_obj_set_style_bg_opa(r, LV_OPA_COVER, 0); lv_obj_set_style_bg_color(r, tile2(), LV_STATE_PRESSED);
    lv_obj_add_flag(r, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(r, LV_OBJ_FLAG_SCROLLABLE); lv_obj_add_event_cb(r, on_wifi, LV_EVENT_CLICKED, (void *)(intptr_t)(210 + i));
    lv_obj_t *n = mklabel(r, NX_W_MEDIUM, 22, k->fg); wf_row_name[i] = n; lv_obj_set_style_text_align(n, LV_TEXT_ALIGN_LEFT, 0); lv_label_set_long_mode(n, LV_LABEL_LONG_DOT);
    lv_obj_set_width(n, 290); lv_obj_set_pos(n, 22, 30 - lv_font_get_line_height(nf) / 2);
    lv_obj_t *o = mklabel(r, NX_W_MEDIUM, 14, k->fg2); wf_row_open[i] = o; lv_label_set_text(o, "Open"); lv_obj_set_style_text_align(o, LV_TEXT_ALIGN_RIGHT, 0);
    lv_obj_set_width(o, 60); lv_obj_set_pos(o, 432 - 22 - 48 - 60 - 8, 30 - lv_font_get_line_height(of) / 2);
    for (int b = 0; b < 4; b++) {
      lv_obj_t *bar = mk(r); wf_row_bar[i][b] = bar; int h = 8 + b * 5; lv_obj_set_size(bar, 6, h); lv_obj_set_pos(bar, 432 - 22 - 48 + b * 12, 40 - h);
      lv_obj_set_style_radius(bar, 3, 0); lv_obj_set_style_bg_opa(bar, LV_OPA_COVER, 0); lv_obj_set_style_bg_color(bar, k->fg3, 0);
    }
    hidden(r, true);
  }
  wf_hint = mklabel(wf_root, NX_W_REGULAR, 18, k->fg2); lv_label_set_long_mode(wf_hint, LV_LABEL_LONG_WRAP); lv_obj_set_width(wf_hint, 380); lv_obj_set_pos(wf_hint, 50, 200);

  /* stage 2: password */
  wf_ta = lv_textarea_create(wf_root); lv_obj_set_size(wf_ta, 336, 60); lv_obj_set_pos(wf_ta, 24, 88);
  lv_textarea_set_one_line(wf_ta, true); lv_textarea_set_password_mode(wf_ta, true); lv_textarea_set_max_length(wf_ta, 64); lv_textarea_set_placeholder_text(wf_ta, "Password");
  lv_obj_set_style_text_font(wf_ta, nx_font(NX_W_MEDIUM, 22), 0); lv_obj_set_style_text_color(wf_ta, k->fg, 0); lv_obj_set_style_text_color(wf_ta, k->fg3, LV_PART_TEXTAREA_PLACEHOLDER);
  lv_obj_set_style_bg_color(wf_ta, k->tile, 0); lv_obj_set_style_bg_opa(wf_ta, LV_OPA_COVER, 0); lv_obj_set_style_radius(wf_ta, 20, 0); lv_obj_set_style_border_width(wf_ta, 0, 0);
  lv_obj_set_style_pad_left(wf_ta, 20, 0); lv_obj_set_style_pad_right(wf_ta, 14, 0); lv_obj_set_style_pad_top(wf_ta, 16, 0); lv_obj_set_style_outline_width(wf_ta, 0, 0);
  /* NOCTIS merge: a thin line cursor (the block covered the first letter of "Password") */
  lv_obj_set_style_bg_opa(wf_ta, 0, LV_PART_CURSOR); lv_obj_set_style_border_side(wf_ta, LV_BORDER_SIDE_LEFT, LV_PART_CURSOR);
  lv_obj_set_style_border_width(wf_ta, 2, LV_PART_CURSOR); lv_obj_set_style_border_color(wf_ta, k->acc, LV_PART_CURSOR); lv_obj_set_style_border_opa(wf_ta, LV_OPA_COVER, LV_PART_CURSOR);
  lv_obj_add_state(wf_ta, LV_STATE_FOCUSED);   /* shows the cursor */
  lv_obj_remove_flag(wf_ta, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_t *eye = lv_obj_create(wf_root); lv_obj_remove_style_all(eye); lv_obj_set_size(eye, 84, 60); lv_obj_set_pos(eye, 372, 88); lv_obj_set_style_radius(eye, 20, 0);
  lv_obj_set_style_bg_color(eye, k->tile, 0); lv_obj_set_style_bg_opa(eye, LV_OPA_COVER, 0); lv_obj_set_style_bg_color(eye, tile2(), LV_STATE_PRESSED);
  lv_obj_add_flag(eye, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(eye, on_wifi, LV_EVENT_CLICKED, (void *)(intptr_t)202);
  wf_eye_l = mklabel(eye, NX_W_MEDIUM, 18, k->fg2); lv_label_set_text(wf_eye_l, "Show"); lv_obj_set_width(wf_eye_l, 84); lv_obj_set_pos(wf_eye_l, 0, 30 - lv_font_get_line_height(nx_font(NX_W_MEDIUM, 18)) / 2);
  wf_err = mklabel(wf_root, NX_W_REGULAR, 16, k->fg2); lv_obj_set_width(wf_err, 432); lv_obj_set_pos(wf_err, 24, 160); lv_label_set_text(wf_err, "");
  wf_kb = lv_buttonmatrix_create(wf_root); lv_obj_set_size(wf_kb, 472, 286); lv_obj_set_pos(wf_kb, 4, 190);   /* NOCTIS merge: see KB_LOWER */
  lv_obj_set_style_bg_opa(wf_kb, 0, LV_PART_MAIN); lv_obj_set_style_border_width(wf_kb, 0, LV_PART_MAIN); lv_obj_set_style_pad_all(wf_kb, 4, LV_PART_MAIN);
  lv_obj_set_style_pad_row(wf_kb, 8, LV_PART_MAIN); lv_obj_set_style_pad_column(wf_kb, 6, LV_PART_MAIN); lv_obj_set_style_outline_width(wf_kb, 0, LV_PART_MAIN);
  lv_obj_set_style_text_font(wf_kb, nx_font(NX_W_MEDIUM, 20), LV_PART_ITEMS);
  lv_obj_set_style_bg_color(wf_kb, k->tile, LV_PART_ITEMS); lv_obj_set_style_bg_opa(wf_kb, LV_OPA_COVER, LV_PART_ITEMS); lv_obj_set_style_text_color(wf_kb, k->fg, LV_PART_ITEMS);
  lv_obj_set_style_radius(wf_kb, 14, LV_PART_ITEMS); lv_obj_set_style_border_width(wf_kb, 0, LV_PART_ITEMS); lv_obj_set_style_shadow_width(wf_kb, 0, LV_PART_ITEMS);
  lv_obj_set_style_outline_width(wf_kb, 0, LV_PART_ITEMS);
  lv_obj_set_style_bg_color(wf_kb, tile2(), LV_PART_ITEMS | LV_STATE_PRESSED); lv_obj_set_style_bg_color(wf_kb, k->acc, LV_PART_ITEMS | LV_STATE_CHECKED);
  lv_obj_set_style_bg_color(wf_kb, nx_mix(k->acc, k->scr, .18f), LV_PART_ITEMS | LV_STATE_CHECKED | LV_STATE_PRESSED);
  lv_obj_set_style_text_color(wf_kb, k->acc_ink, LV_PART_ITEMS | LV_STATE_CHECKED);
  kb_set(0); lv_obj_add_event_cb(wf_kb, on_key, LV_EVENT_VALUE_CHANGED, NULL);
  hidden(wf_root, true);
  wf_stage = WF_LIST; wf_n = 0; wf_scanning = false;
}

/* ---- NOCTIS merge: first start ("hello"): NOCTIS wakes up, looks around and introduces itself ---- */
static lv_obj_t *h_title, *h_text, *h_btn, *h_btn_l;
static nx_sp h_title_a, h_text_a, h_btn_a;
static char h_line[200]; static int h_typed;
static bool h_bye, h_want_btn;
static float rnd(float a, float b) { return nx_eyes_rand(&E, a, b); }
static uint32_t J(uint32_t ms) { return (uint32_t)(ms * rnd(.8f, 1.25f)); }          /* timing, never twice the same */
static int pick_not(int n, int *last) { int v = (int)rnd(0, (float)n - .001f); if (n > 1 && v == *last) v = (v + 1 + (int)rnd(0, (float)n - 1.001f)) % n; *last = v; return v; }
static const char *any(const char *const *l, int n, int *last) { return l[pick_not(n, last)]; }

/* NOCTIS merge: before the clock is set epoch_ms is the same every boot; the hardware RNG makes each start different */
#ifdef ESP_PLATFORM
#include "esp_random.h"
static uint32_t hw_seed(void) { return esp_random(); }
#else
static uint32_t hw_seed(void) { return 0; }
#endif

/* NOCTIS merge: the sunrise glow, dithered. RGB565 has only 32 steps of red and blue, so a plain gradient over
 * 300 px shows as stripes. Each pixel rounds up or down by an 8x8 ordered pattern instead; from a step back the
 * stripes vanish. Re-rendered only when the colour actually changes. */
static const uint8_t BAYER8[8][8] = {
  {0, 32, 8, 40, 2, 34, 10, 42}, {48, 16, 56, 24, 50, 18, 58, 26}, {12, 44, 4, 36, 14, 46, 6, 38}, {60, 28, 52, 20, 62, 30, 54, 22},
  {3, 35, 11, 43, 1, 33, 9, 41}, {51, 19, 59, 27, 49, 17, 57, 25}, {15, 47, 7, 39, 13, 45, 5, 37}, {63, 31, 55, 23, 61, 29, 53, 21}};
void lv_image_cache_drop(const void *src);   /* not exported by lvgl.h on the board build */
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

static void build_hello(void) {
  const nx_colors *k = S.col;
  h_title = mklabel(scr, NX_W_SEMIBOLD, 34, k->fg); place(h_title, 0, W, 298); txt_opa(h_title, 0);
  h_text = mklabel(scr, NX_W_REGULAR, 20, k->fg2); lv_label_set_long_mode(h_text, LV_LABEL_LONG_WRAP); lv_obj_set_size(h_text, 400, 64); lv_obj_set_pos(h_text, 40, 324);
  lv_obj_set_style_text_line_space(h_text, 4, 0); txt_opa(h_text, 0);
  h_btn = lv_obj_create(scr); lv_obj_remove_style_all(h_btn); lv_obj_set_size(h_btn, 300, 60); lv_obj_set_pos(h_btn, 90, 404);
  lv_obj_set_style_radius(h_btn, 30, 0); lv_obj_set_style_bg_color(h_btn, k->acc, 0); lv_obj_set_style_bg_opa(h_btn, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(h_btn, nx_mix(k->acc, k->scr, .18f), LV_STATE_PRESSED); lv_obj_add_flag(h_btn, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(h_btn, LV_OBJ_FLAG_SCROLLABLE);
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
  island = mk(scr); lv_obj_set_height(island, 42); lv_obj_set_width(island, LV_SIZE_CONTENT); lv_obj_set_style_radius(island, 21, 0); lv_obj_set_style_bg_color(island, lv_color_hex(0x181A26), 0); lv_obj_set_style_bg_opa(island, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(island, 1, 0); lv_obj_set_style_border_color(island, k->fg3, 0); lv_obj_set_style_border_opa(island, LV_OPA_40, 0);
  lv_obj_set_flex_flow(island, LV_FLEX_FLOW_ROW); lv_obj_set_flex_align(island, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
  lv_obj_set_style_pad_left(island, 12, 0); lv_obj_set_style_pad_right(island, 18, 0); lv_obj_set_style_pad_column(island, 9, 0);
  lv_obj_set_style_transform_pivot_x(island, lv_pct(50), 0); lv_obj_set_style_transform_pivot_y(island, lv_pct(50), 0);
  island_circ = mk(island); lv_obj_set_size(island_circ, 24, 24); lv_obj_set_style_radius(island_circ, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(island_circ, LV_OPA_COVER, 0);
  nx_icon_create(&ic_island, island_circ, NX_IC_CHECK, 14); lv_obj_set_pos(ic_island.root, 5, 5);
  island_txt = mklabel(island, NX_W_SEMIBOLD, 15, k->fg); lv_obj_set_width(island_txt, LV_SIZE_CONTENT); hidden(island, true);
  /* first setup */
  pair_root = mk(scr); lv_obj_set_size(pair_root, W, W); lv_obj_set_style_bg_color(pair_root, k->scr, 0); lv_obj_set_style_bg_opa(pair_root, LV_OPA_COVER, 0);
  pair_title = mklabel(pair_root, NX_W_LIGHT, 30, k->fg); lv_label_set_text(pair_title, "Set up with your phone"); place(pair_title, 0, W, 70);
  pair_card = mk(pair_root); lv_obj_set_size(pair_card, 196, 196); lv_obj_set_pos(pair_card, 142, 118); lv_obj_set_style_radius(pair_card, 18, 0); lv_obj_set_style_bg_color(pair_card, lv_color_hex(0xFAF8F4), 0); lv_obj_set_style_bg_opa(pair_card, LV_OPA_COVER, 0);
#if LV_USE_QRCODE
  pair_qr = lv_qrcode_create(pair_card); lv_qrcode_set_size(pair_qr, 168); lv_qrcode_set_dark_color(pair_qr, lv_color_hex(0x171816)); lv_qrcode_set_light_color(pair_qr, lv_color_hex(0xFAF8F4)); lv_obj_set_pos(pair_qr, 14, 14);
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
  conn_dot = mk(scr); hidden(conn_dot, true);
}

/* ============================================================ helpers */
static time_t now_epoch(void) { return (time_t)(S.hal.epoch_ms() / 1000); }
static void now_tm(struct tm *t) { time_t e = now_epoch(); localtime_r(&e, t); }
/* NOCTIS merge: night and evening follow the morning wake-up the platform reports (cfg.alarm_* is the next alarm,
 * which can be in the afternoon) */
static nx_phase phase_at(const struct tm *t) {
  if (!S.hal.wake_min) return nx_phase_of(&S.cfg, t, S.manual_sleep);
  nx_settings c = S.cfg; int w = S.hal.wake_min(); c.alarm_on = true; c.alarm_h = (uint8_t)(w / 60); c.alarm_m = (uint8_t)(w % 60);
  return nx_phase_of(&c, t, S.manual_sleep);
}
static nx_phase cur_phase(void) { struct tm t; now_tm(&t); return phase_at(&t); }
static void save_soon(void) { S.save_due = lv_tick_get() + 1500; if (!S.save_due) S.save_due = 1; }
static void tick_snd(void) { if (S.cfg.sound && S.hal.tick_sound) S.hal.tick_sound(); }
static lv_color_t tile2(void) { return nx_mix(S.col->tile, S.col->fg, .16f); }

static void eye_color(int key) { S.eye_key = key; }
static void eyes_to(nx_preset p, float k, float c, int stagger, float closed, float ck, float cc) {
  nx_pose2 pose; nx_eyes_pose(&E, p, &pose); nx_goto_opts o = {.k = k, .c = c, .ck = ck, .cc = cc, .closed = closed, .op = 1, .stagger_ms = stagger};
  nx_eyes_to(&E, &pose, &o, lv_tick_get());
}
static void stop_alarm_sound(void);
static void set_mode(mode_t_ m) {
  /* NOCTIS merge: whatever takes the alarm off the screen also ends its sound (it rang on with nothing to tap) */
  if (S.m == M_ALARM && m != M_ALARM) { stop_alarm_sound(); if (alarm_actions) hidden(alarm_actions, true); }
  S.m = m; S.last_touch = lv_tick_get();
  nx_eyes_end_beh(&E); nx_eyes_reset_timers(&E, lv_tick_get(), (uint32_t)nx_eyes_rand(&E, 2500, 4500));
  E.allow_beh = m == M_IDLE; E.breathe = m == M_IDLE; E.bob = m == M_SLEEP; E.face = !S.follow;
  E.blink_mode = (m == M_IDLE || m == M_VOICE || m == M_BRIEF || m == M_ALARM || m == M_HELLO) ? 1 : (m == M_CLOCK ? 2 : 0);
  if (m == M_ALARM) E.blink_mode = 1;
  E.evening = false; E.pressing = false; E.speaking = false;
  S.listening = false; S.speaking = false;
}
static void cancel_flows(void) {
  S.flow++; S.show_time = false; S.alarm_ready = false; S.opening = false; S.listening = false; S.speaking = false;
  if (S.hal.speak_stop) S.hal.speak_stop();
  if (S.hal.voice_cancel && S.m == M_VOICE) S.hal.voice_cancel();
  nx_sp_set(&show_t, 0, 400, 40); nx_sp_set(&show_d, 0, 400, 40); nx_sp_set(&show_s, 0, 400, 40);
  nx_sp_set(&vq_a, 0, 300, 30); nx_sp_set(&va_a, 0, 300, 30);
}

static void update_texts(void);
static void ctl_refresh(void);
static void toast(const char *msg, nx_icon_kind ic);

/* ============================================================ modes */
static void render(float dt, uint32_t now);
/* a full-screen sheet in or out through the platform's row-copy slide (60 fps); false if there is none */
static bool sheet_slide(lv_obj_t *obj, bool up) {
  if (!S.hal.sheet_slide || paused || lv_screen_active() != scr) return false;
  if (up) { nx_sp_snap(&sheet, 1); lv_obj_set_y(obj, 0); hidden(obj, false); }
  else {   /* the screen being revealed: eyes already showing, everything laid out as the next frame would draw it */
    nx_sp_snap(&sheet, 0); hidden(controls, true); hidden(picker, true); hidden(wf_root, true);
    for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 1);
    render(0, lv_tick_get());
  }
  lv_obj_update_layout(lv_screen_active());
  return S.hal.sheet_slide(obj, up);
}
static bool on_sheet(void) { return S.m == M_CONTROLS || S.m == M_PICKER || S.m == M_WIFI; }
static bool page_slide(int dir);   /* NOCTIS merge: sideways page slides (below, next to frame_cb) */
static void go_idle(void) {
  bool drop = on_sheet();
  cancel_flows(); S.follow = false; S.page = 0; nx_sp_snap(&pageX, 0);
  nx_phase ph = cur_phase(); eye_color(ph == NX_PH_EVENING ? NX_EYE_EVENING : NX_EYE_DAY); set_mode(M_IDLE); E.evening = ph == NX_PH_EVENING;
  eyes_to(ph == NX_PH_EVENING ? NX_PRE_IDLE_EVENING : NX_PRE_IDLE, 150, 21, 55, 0, 120, 20); S.last_phase = ph; update_texts();
  if (drop) sheet_slide(NULL, false);
}
static void go_sleep(void) {
  S.stay_awake = false;
  bool drop = on_sheet();
  cancel_flows(); S.follow = false; S.page = 0; nx_sp_snap(&pageX, 0);
  eye_color(NX_EYE_NIGHT); set_mode(M_SLEEP); eyes_to(NX_PRE_SLEEP, 60, 15, 80, 1, 40, 13); S.last_phase = NX_PH_NIGHT;
  if (!S.sleep_start) S.sleep_start = now_epoch();
  update_texts();
  if (drop) sheet_slide(NULL, false);
}
static void go_rest(void) { if (cur_phase() == NX_PH_NIGHT && !S.stay_awake) go_sleep(); else go_idle(); }
static void mark_awake(void) {
  S.manual_sleep = false; S.sleep_start = 0;
  /* Night hours can dim the face, but cannot undo an explicit Wake Up. */
  S.stay_awake = cur_phase() == NX_PH_NIGHT;
  if (S.hal.night_end) S.hal.night_end();
}
static int npages(void) { return S.room.valid ? 4 : 3; }
static void go_clock(int p) {
  mode_t_ from = S.m;
  if (S.hal.brief_hint) S.hal.brief_hint();   /* NOCTIS merge: the pages' calendar is fetched when they're looked at */
  cancel_flows(); eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DIGIT); S.follow = true; S.page = p;
  nx_sp_snap(&pageX, p * 480.f); set_mode(M_CLOCK); S.show_time = true;
  eyes_to(NX_PRE_COLON, 210, 23, 45, 0, 170, 24);
  /* digits once the eyes have mostly become the colon: the two heavy repaints don't share frames */
  after(150, EV_SHOW_T, 0); after(230, EV_SHOW_D, 0); after(280, EV_SHOW_S, 0); update_texts();   /* NOCTIS merge: was 260/380/440 ms, felt delayed */
  if (from == M_IDLE || from == M_SLEEP) page_slide(1);   /* NOCTIS merge: from the face, the clock slides in at 60 fps */
}
/* jump to page p and fade its text in: only the text repaints, so it stays at 60 fps */
static void page_jump(int p) { nx_sp_snap(&pageX, p * 480.f); nx_sp_snap(&pg_in, 0); nx_sp_set(&pg_in, 1, 260, 30); }
static void go_page(int dir) {
  int n = (int)clampf((float)(S.page + dir), 0, (float)npages() - 1);
  if (n == S.page) {   /* NOCTIS merge: to the right of the first clock page is the face */
    if (dir < 0 && S.page == 0 && S.m == M_CLOCK) { tick_snd(); go_rest(); page_slide(-1); }
    return;
  }
  S.page = n; S.last_touch = lv_tick_get(); tick_snd();
  nx_sp_snap(&pageX, n * 480.f);
  if (!page_slide(dir)) page_jump(n);   /* NOCTIS merge: a 60 fps slide where the platform has one, else the fade */
}
static void open_controls(void) {
  bool rise = !on_sheet();   /* from the face or the clock: the sheet slides up over it */
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_set(&E.op[i], 0, 300, 30);
  set_mode(M_CONTROLS); ctl_refresh();
  swiped = false;   /* NOCTIS merge: the swipe that opened Controls made its first taps count as swipes */
  if (rise) sheet_slide(controls, true);
}
static void open_picker(void) {
  lv_roller_set_selected(roller_h, S.cfg.alarm_h, LV_ANIM_OFF); lv_roller_set_selected(roller_m, (S.cfg.alarm_m / 5) % 12, LV_ANIM_OFF);
  set_mode(M_PICKER);
}
static void go_pair(void) {
  cancel_flows(); S.follow = false; for (int i = 0; i < 2; i++) nx_sp_set(&E.op[i], 0, 300, 30);
  set_mode(M_PAIR);
  if (S.pair_code[0]) { lv_label_set_text(pair_code_lbl, S.pair_code);
#if LV_USE_QRCODE
    if (pair_qr) { char pl[64]; snprintf(pl, sizeof pl, "noctis://pair?c=%s", S.pair_code); lv_qrcode_update(pair_qr, pl, strlen(pl)); }
#endif
  }
}

static void boot(void) {
  cancel_flows(); set_mode(M_BOOT); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  S.last_tick_ms = lv_tick_get(); S.listening = false;
  after(2250, EV_BOOT_OPEN, 0); after(2900, EV_BOOT_BLINK, 0); after(3800, EV_BOOT_END, 0);
}
static uint32_t boot_t0;

/* ---- alarm ---- */
static uint32_t alarm_t0;   /* NOCTIS merge: when it started ringing */
static void fire_alarm(void) {
  alarm_t0 = lv_tick_get();
  cancel_flows(); S.manual_sleep = false; nx_snooze_clear(&S.snooze); S.fired_min = (int64_t)(now_epoch() / 60); S.follow = false; S.page = 0; nx_sp_snap(&pageX, 0);
  eye_color(NX_EYE_DAY); set_mode(M_ALARM); S.opening = true; E.blink_mode = 0;
  eyes_to(NX_PRE_IDLE, 46, 13, 120, 0, 20, 8);
  /* The alarm sound and its controls start together. Never make the owner
     wait for the face animation to finish before stopping a ringing alarm. */
  S.alarm_ready = true;
  nx_sp_snap(&abar_y, 1);
  lv_obj_set_y(alarm_actions, 372);
  lv_obj_set_style_opa(alarm_actions, LV_OPA_COVER, 0);
  hidden(alarm_actions, false);
  lv_obj_move_foreground(alarm_actions);
  if (S.hal.alarm_sound && S.cfg.sound) S.hal.alarm_sound(true, S.cfg.ramp);
  after(2000, EV_ALARM_TIME, 0); update_texts();
}
static void stop_alarm_sound(void) { if (S.hal.alarm_sound) S.hal.alarm_sound(false, false); }

/* ---- briefing ---- */
static void briefing(void);
static void next_brief(void);
static const char *BR_NAMES[] = {"hello", "weather", "next", "sleep"};
static void fmt_int_deg(char *o, size_t n, float t) { snprintf(o, n, "%d°", (int)lroundf(t)); }

/* NOCTIS merge: the next event. A timed one still to come; an all-day one counts for its whole day, but a timed
 * event later today goes first. *days: 0 today, 1 tomorrow, ... (was: today or not, and all-day events at 00:00) */
static bool next_event(const struct tm *now, nx_event *out, int *days, int *left_min) {
  time_t ne = now_epoch(), day0 = ne - (now->tm_hour * 3600 + now->tm_min * 60 + now->tm_sec); int pick = -1, pd = 0;
  for (int i = 0; i < S.nev; i++) {
    time_t st = S.ev[i].start;
    if (S.ev[i].allday ? st + 86400 <= ne : st <= ne) continue;                       /* over */
    int d = st < day0 ? 0 : (int)((st - day0) / 86400);
    if (pick < 0) { pick = i; pd = d; if (!S.ev[i].allday || d > 0) break; continue; }   /* an all-day one today: look on */
    if (!S.ev[i].allday && d == 0) { pick = i; pd = d; }
    break;
  }
  if (pick < 0) return false;
  *out = S.ev[pick]; *days = pd; *left_min = S.ev[pick].allday ? 0 : (int)((S.ev[pick].start - ne) / 60); return true;
}
/* what the event card shows: the caption ("Up next", "Tomorrow", "Friday"), the big text and the line under the title */
static void event_texts(const nx_event *ev, int days, int left, char *lab, size_t ln, char *big, size_t bn, char *sub, size_t sn) {
  static const char *D[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
  static const char *M[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
  struct tm a; time_t st = ev->start; localtime_r(&st, &a);
  if (days == 0) snprintf(lab, ln, ev->allday ? "Today" : "Up next"); else if (days == 1) snprintf(lab, ln, "Tomorrow");
  else if (days < 7) snprintf(lab, ln, "%s", D[a.tm_wday % 7]); else snprintf(lab, ln, "%.3s %d %s", D[a.tm_wday % 7], a.tm_mday, M[a.tm_mon % 12]);
  if (ev->allday) snprintf(big, bn, "All day"); else nx_fmt_min(big, bn, nx_minutes(&a), S.cfg.clock24);
  if (ev->allday) sub[0] = 0;
  else if (days == 0) { char d[24]; nx_fmt_dur(d, sizeof d, left); snprintf(sub, sn, "in %s", d); }
  else snprintf(sub, sn, "First event of the day");
}
static void card_fill(int idx, int kind, char *say, size_t sn) {
  struct tm t; now_tm(&t); char a[48], b[48]; card_t *c = &bc[kind - 1];
  if (kind == 1) {
    fmt_int_deg(a, sizeof a, S.wx.t); set_text(c->big, a); card_lab(c, 0, S.cfg.city);
    const char *cond = S.over.weather[0] ? S.over.weather : S.wx.cond;
    const char *tip = "";
    if (cond[0] && (strstr(cond, "Rain") || strstr(cond, "rain") || strstr(cond, "Drizzle") || strstr(cond, "Storm"))) tip = " Bring an umbrella.";
    else if (S.wx.t < 14.f) tip = " Cool morning — grab a jacket.";
    else if (S.wx.t > 25.f) tip = " Warm day ahead.";
    set_text(c->t1, cond); snprintf(b, sizeof b, "H:%d°  L:%d°", (int)lroundf(S.wx.hi), (int)lroundf(S.wx.lo)); set_text(c->t2, b);
    snprintf(say, sn, "%s. %d degrees now, up to %d.%s", cond[0] ? cond : "Weather", (int)lroundf(S.wx.t), (int)lroundf(S.wx.hi), tip);
    nx_icon_set_kind(&c->ic, NX_IC_SUN); nx_icon_color(&c->ic, S.col->amber, S.col->scr);
    lv_obj_set_style_text_color(c->lab, S.col->amber, 0);
  } else if (kind == 2) {
    nx_event ev; int days, left; if (next_event(&t, &ev, &days, &left)) {
      char lab[24]; struct tm a2; time_t st = ev.start; localtime_r(&st, &a2);
      event_texts(&ev, days, left, lab, sizeof lab, a, sizeof a, b, sizeof b);
      set_text(c->big, a); set_text(c->t1, ev.title); card_lab(c, 0, lab); set_text(c->t2, b);
      char sp[24]; nx_spoken_clock(sp, sizeof sp, a2.tm_hour, a2.tm_min, S.cfg.clock24);
      if (ev.allday) snprintf(say, sn, "%s, %s.", lab, ev.title); else snprintf(say, sn, "%s, %s at %s.", days ? lab : "First up", ev.title, sp);
    } else { set_text(c->big, "Free"); set_text(c->t1, "Nothing planned"); set_text(c->t2, "A clear morning ahead"); card_lab(c, 0, "Today"); snprintf(say, sn, "Nothing planned today. Enjoy the morning."); }
    nx_icon_color(&c->ic, S.col->indigo, S.col->scr);
    lv_obj_set_style_text_color(c->lab, S.col->indigo, 0);
  } else {
    int observed = 0, total = 0, quiet = 0;
    bool valid = S.hal.room_summary && S.hal.room_summary(&observed, &total, &quiet);
    card_lab(c, 0, "Last night · room sound");
    if (valid && observed >= 120) {
      /* Quiet is a fraction of measured room time, not a percentage asleep. */
      snprintf(a, sizeof a, "%d%% quiet", (100 * quiet + observed / 2) / observed);
      set_text(c->big, a);
      nx_fmt_dur(b, sizeof b, observed / 60);
      snprintf(a, sizeof a, "Of %.30s observed", b); set_text(c->t1, a);
      int missing_min = (total - observed) / 60;
      if (missing_min) { nx_fmt_dur(b, sizeof b, missing_min); snprintf(a, sizeof a, "%.30s not measured", b); }
      else snprintf(a, sizeof a, "Not a sleep measurement");
      set_text(c->t2, a);
      snprintf(say, sn, "The room was quiet for roughly %d percent of the time I could measure. This is room sound, not time asleep.", (100 * quiet + observed / 2) / observed);
    } else {
      set_text(c->big, "No reading");
      set_text(c->t1, "Not enough sound readings");
      set_text(c->t2, "Unmeasured is not quiet");
      snprintf(say, sn, "I didn't get enough room sound readings to show an estimate.");
    }
    nx_icon_set_kind(&c->ic, NX_IC_BED); nx_icon_color(&c->ic, S.col->sage, S.col->scr);
    lv_obj_set_style_text_color(c->lab, S.col->sage, 0);
  }
  (void)idx; (void)BR_NAMES;
}
static char brief_say[260];
static void show_card(void) {
  int kind = S.brief_kind[S.brief_i]; struct tm t; now_tm(&t);
  set_text(b_hello, ""); set_text(b_date, "");
  for (int i = 0; i < 3; i++) { hidden(bc[i].lab, true); hidden(bc[i].big, true); hidden(bc[i].t1, true); hidden(bc[i].t2, true); hidden(bc[i].ic.root, true); }
  if (kind == 0) {
    char sp[24], d[40]; nx_spoken_clock(sp, sizeof sp, t.tm_hour, t.tm_min, S.cfg.clock24); nx_long_date(d, sizeof d, &t);
    const char *g = S.over.greeting[0] ? S.over.greeting : (t.tm_hour < 12 ? "Good morning." : t.tm_hour < 18 ? "Good afternoon." : "Good evening.");
    set_text(b_hello, g); set_text(b_date, S.over.date[0] ? S.over.date : d);
    if (S.over.speech[0]) snprintf(brief_say, sizeof brief_say, "%s", S.over.speech); else snprintf(brief_say, sizeof brief_say, "%s It's %s.", g, sp);
    eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20);
    after(600, EV_LID_B, 1); after(1700, EV_LID_B, 0);
  } else {
    card_t *c = &bc[kind - 1]; card_fill(S.brief_i, kind, brief_say, sizeof brief_say);
    hidden(c->lab, false); hidden(c->big, false); hidden(c->t1, false); hidden(c->t2, false); hidden(c->ic.root, false);
    nx_sp_set(&E.lidB, 0, 0, 0); nx_sp_set(&E.lift, 0, 0, 0); eyes_to(NX_PRE_HEADER, 170, 24, 40, 0, 120, 20);
  }
  /* segments */
  int n = S.brief_n, tw = n * 40 + (n - 1) * 6, x0 = (W - tw) / 2;
  for (int i = 0; i < 4; i++) { hidden(segs[i], i >= n); lv_obj_set_pos(segs[i], x0 + i * 46, 447); lv_obj_set_style_bg_color(segs[i], S.col->dot_off, 0); lv_obj_set_style_bg_color(segf[i], S.col->amber, 0);
    lv_obj_set_width(segf[i], i < S.brief_i ? 40 : 0); }
  nx_sp_snap(&brief_a, 0); nx_sp_set(&brief_a, 1, 200, 24);
  S.last_touch = lv_tick_get();
}
static uint32_t brief_t0; static bool brief_armed; static const uint32_t BRIEF_MIN = 4400;
static void next_brief(void) {
  S.brief_i++; if (S.hal.speak_stop) S.hal.speak_stop();
  if (S.brief_i >= S.brief_n) { S.manual_sleep = false; S.sleep_start = 0; go_rest(); return; }
  show_card(); brief_t0 = lv_tick_get(); brief_armed = true;
  after(350, EV_BRIEF_SAY, S.brief_i); after(16000, EV_BRIEF_ADV, S.brief_i);
}
static void brief_advance(int idx) {
  if (idx != S.brief_i || !brief_armed) return; brief_armed = false;
  if (S.brief_i >= 0 && S.brief_i < 4) lv_obj_set_width(segf[S.brief_i], 40);
  after(320, EV_BRIEF_NEXT, 0);
}
static void briefing(void) {
  cancel_flows(); S.follow = false; eye_color(NX_EYE_DAY); set_mode(M_BRIEF); S.brief_n = 0; S.brief_kind[S.brief_n++] = 0;
  nx_sp_set(&dawn_a, .35f, 100, 18);
  if (S.wx.valid) S.brief_kind[S.brief_n++] = 1;
  { struct tm t; now_tm(&t); nx_event ev; int dd, l; if (next_event(&t, &ev, &dd, &l) && dd <= 1) S.brief_kind[S.brief_n++] = 2; }   /* NOCTIS merge: today's or tomorrow's */
  int observed = 0, total = 0, quiet = 0;
  if (S.hal.room_summary && S.brief_n < 4 && S.hal.room_summary(&observed, &total, &quiet))
    S.brief_kind[S.brief_n++] = 3;
  S.brief_i = -1; if (S.hal.brief_hint) S.hal.brief_hint();
  next_brief();
}

/* ---- voice ---- */
static void voice_enter(void) {
  cancel_flows(); S.follow = false; S.page = 0; nx_sp_snap(&pageX, 0);
  eye_color(cur_phase() == NX_PH_NIGHT ? NX_EYE_NIGHT : NX_EYE_DAY); set_mode(M_VOICE); S.listening = true;
  eyes_to(NX_PRE_VOICE, 170, 20, 40, 0, 140, 20);
  set_text(lbl_vq, ""); set_text(lbl_va, ""); S.qa_q[0] = S.qa_a[0] = S.qa_say[0] = 0;
}
static void ask(void) {
  voice_enter();
  nx_sp_snap(&edge_a, 0.7f);   /* instant periwinkle glow feedback on tap */
  if (S.hal.voice_listen) S.hal.voice_listen(); else nx_os_voice_result("", "Voice isn't set up yet.", "");
}
/* live assistant (Xiaozhi): it reports its state and the conversation; the voice screen follows it */
static bool ai_live; static nx_ai_state ai_st; static uint32_t note_until;
static int toast_id;
static void toast(const char *msg, nx_icon_kind ic) {
  const nx_colors *k = S.col;
  lv_color_t badge = ic == NX_IC_CHECK ? k->sage : (ic == NX_IC_MOON || ic == NX_IC_BED ? k->indigo : k->amber);
  set_text(island_txt, msg); nx_icon_set_kind(&ic_island, ic);
  lv_obj_set_style_bg_color(island_circ, badge, 0);
  nx_icon_color(&ic_island, k->acc_ink, badge);
  lv_obj_set_pos(ic_island.root, 5, 5); hidden(island, false); lv_obj_update_layout(island);
  int iw = lv_obj_get_width(island);
  lv_obj_set_pos(island, (W - iw) / 2, S.m == M_CONTROLS ? 1 : 14);
  lv_obj_move_foreground(island);
  nx_sp_snap(&island_a, 0); nx_sp_set(&island_a, 1, 300, 20);
  after_any(2600, EV_TOAST_OFF, ++toast_id);
}
void nx_os_toast(const char *msg, int icon) { if (S.ready) toast(msg, (nx_icon_kind)icon); }

/* ============================================================ wi-fi setup */
static int rssi_bars(int rssi) { return rssi > -55 ? 4 : rssi > -67 ? 3 : rssi > -78 ? 2 : 1; }

static void wf_stage_show(int st) {
  wf_stage = st; bool list = st == WF_LIST, pass = st == WF_PASS, busy = st == WF_BUSY;
  hidden(wf_scroll, !list); hidden(wf_ta, !pass); hidden(wf_kb, !pass); hidden(wf_err, !pass); hidden(lv_obj_get_parent(wf_eye_l), !pass);
  hidden(wf_hint, pass); hidden(lv_obj_get_parent(wf_act_l), busy);
  set_text(wf_title, list ? "Wi-Fi" : wf_ssid); set_text(wf_act_l, list ? "Scan" : "Join");
}
static void wf_fill(void) {
  for (int i = 0; i < NX_WIFI_MAX_AP; i++) {
    if (i >= wf_n) { hidden(wf_row[i], true); continue; }
    hidden(wf_row[i], false); set_text(wf_row_name[i], wf_ap[i].ssid); hidden(wf_row_open[i], wf_ap[i].secure);
    int nb = rssi_bars(wf_ap[i].rssi);
    for (int b = 0; b < 4; b++) lv_obj_set_style_bg_color(wf_row_bar[i][b], b < nb ? S.col->fg : S.col->fg3, 0);
  }
  if (wf_stage != WF_LIST) return;
  if (wf_scanning && !wf_n) set_text(wf_hint, "Looking for networks...");
  else if (!wf_n) set_text(wf_hint, "No networks found.\nTap Scan to try again.");
  else set_text(wf_hint, "");
  hidden(wf_hint, wf_n > 0); set_text(wf_act_l, wf_scanning ? "Scanning" : "Scan");
}
static void wf_start_scan(void) {
  wf_n = 0; wf_scanning = true; lv_obj_scroll_to_y(wf_scroll, 0, LV_ANIM_OFF); wf_fill();
  after_any(30000, EV_WF_SCAN_TIMEOUT, ++wf_scan_id);   /* NOCTIS merge: setup mode's first scan can take ~20 s (was 12) */
  if (S.hal.wifi_scan) S.hal.wifi_scan(); else { wf_scanning = false; wf_fill(); }
}
static void open_wifi(mode_t_ from) {
  wf_from = from; cancel_flows(); S.follow = false; for (int i = 0; i < 2; i++) nx_sp_set(&E.op[i], 0, 300, 30);
  set_mode(M_WIFI); wf_ssid[0] = 0; wf_stage_show(WF_LIST); wf_start_scan();
}
static void wf_clear(void) { memset(wf_pass, 0, sizeof wf_pass); lv_textarea_set_text(wf_ta, ""); wf_join_id++; }
static void wf_leave(void) {
  wf_clear(); if (S.hal.wifi_closed) S.hal.wifi_closed();
  if (wf_from == M_PAIR && S.pair_code[0]) go_pair(); else if (wf_from == M_CONTROLS) { set_mode(M_CONTROLS); ctl_refresh(); } else go_rest();
}
static void wf_join(const char *pass) {
  snprintf(wf_pass, sizeof wf_pass, "%s", pass ? pass : "");
  char b[64]; snprintf(b, sizeof b, "Connecting to\n%s", wf_ssid);
  wf_stage_show(WF_BUSY); set_text(wf_hint, b); hidden(wf_hint, false);
  after_any(35000, EV_WF_JOIN_TIMEOUT, ++wf_join_id);
  if (S.hal.wifi_connect) S.hal.wifi_connect(wf_ssid, wf_pass); else nx_os_wifi_status("failed", wf_ssid);
}
static void wf_failed(void) {
  if (wf_secure) { wf_stage_show(WF_PASS); lv_label_set_text(wf_err, "Couldn't connect. Check the password and try again."); }
  else { wf_stage_show(WF_LIST); wf_fill(); toast("Couldn't connect", NX_IC_OFF); }
}
static void wf_pick(int i) {
  snprintf(wf_ssid, sizeof wf_ssid, "%s", wf_ap[i].ssid); wf_secure = wf_ap[i].secure;
  if (!wf_secure) { wf_join(""); return; }
  lv_textarea_set_text(wf_ta, ""); wf_show_pw = false; lv_textarea_set_password_mode(wf_ta, true); set_text(wf_eye_l, "Show"); lv_label_set_text(wf_err, "");
  kb_set(0); wf_stage_show(WF_PASS);
}
static void wf_try_join(void) {
  const char *p = lv_textarea_get_text(wf_ta);
  if (!p[0]) { lv_label_set_text(wf_err, "Enter the password first."); return; }
  wf_join(p);
}
static void on_wifi(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e); S.last_touch = lv_tick_get();
  if (id >= 210 && id < 210 + NX_WIFI_MAX_AP) { if (wf_stage == WF_LIST && id - 210 < wf_n) { tick_snd(); wf_pick(id - 210); } return; }
  switch (id) {
    case 200: tick_snd(); if (wf_stage == WF_LIST) wf_leave(); else { wf_join_id++; wf_stage_show(WF_LIST); wf_fill(); } break;
    case 201: tick_snd(); if (wf_stage == WF_LIST) { if (!wf_scanning) wf_start_scan(); } else if (wf_stage == WF_PASS) wf_try_join(); break;
    case 202: wf_show_pw = !wf_show_pw; lv_textarea_set_password_mode(wf_ta, !wf_show_pw); set_text(wf_eye_l, wf_show_pw ? "Hide" : "Show"); break;
  }
}
void nx_os_wifi_scan_result(const nx_ap *ap, int n) {
  if (!S.ready) return;
  if (n > NX_WIFI_MAX_AP) n = NX_WIFI_MAX_AP; if (n < 0 || !ap) n = 0;
  if (n) memcpy(wf_ap, ap, sizeof(nx_ap) * (size_t)n);
  wf_n = n; wf_scanning = false;
  if (S.m == M_WIFI && wf_stage == WF_LIST) wf_fill();
}
void nx_os_wifi_status(const char *state, const char *ssid) {
  if (!S.ready || S.m != M_WIFI || !state) return;
  bool saved = !strcmp(state, "saved");
  if (saved || !strcmp(state, "connected")) {
    if (!wf_ssid[0] || (ssid && strcmp(ssid, wf_ssid))) return;
    snprintf(S.cfg.wifi_ssid, sizeof S.cfg.wifi_ssid, "%s", wf_ssid); snprintf(S.cfg.wifi_pass, sizeof S.cfg.wifi_pass, "%s", wf_pass);
    if (!saved) S.wifi = true;
    S.pair_code[0] = 0; save_soon();
    char b[64]; snprintf(b, sizeof b, saved ? "Saved. Restarting to join %s" : "Connected to %s", wf_ssid);
    wf_clear(); go_rest(); toast(b, NX_IC_CHECK);
  } else if (!strcmp(state, "failed")) {
    if (wf_stage == WF_BUSY) { wf_join_id++; wf_failed(); }
  }
}

/* ============================================================ jobs */
static void handle_job(int ev, int arg) {
  switch (ev) {
    case EV_BOOT_OPEN: { nx_pose2 p; nx_eyes_pose(&E, NX_PRE_IDLE, &p); nx_eyes_snap(&E, &p, 1, 0); eye_color(NX_EYE_DAY); S.eye_col = S.col->eye[NX_EYE_DAY];
      for (int i = 0; i < 2; i++) nx_sp_set(&E.op[i], 1, 70, 17); break; }
    case EV_BOOT_BLINK: nx_sp_set(&E.cl[0], 0, 70, 13); after(60, EV_CL_OPEN, 1); break;
    case EV_CL_OPEN: nx_sp_set(&E.cl[arg], 0, 70, 13); break;
    case EV_BOOT_END:
      if (S.hal.boot_complete && S.hal.boot_complete()) break;
      if (S.pair_code[0]) go_pair();
      else { go_rest(); if (S.m == M_IDLE) { nx_eyes_reset_timers(&E, lv_tick_get(), 600); E.prev_beh = NX_B_NONE; after(700, EV_BOOT_LOOK, 0); } }
      break;
    case EV_BOOT_LOOK: if (S.m == M_IDLE && !E.beh_on) nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); break;
    case EV_SHOW_T: nx_sp_set(&show_t, 1, 170, 22); break;
    case EV_SHOW_D: nx_sp_set(&show_d, 1, 170, 22); break;
    case EV_SHOW_S: nx_sp_set(&show_s, 1, 170, 22); break;
    case EV_ALARM_TIME: S.opening = false; E.blink_mode = 1; eye_color(NX_EYE_DIGIT); S.follow = true; E.face = false; S.show_time = true;
      eyes_to(NX_PRE_COLON, 190, 22, 50, 0, 120, 20); nx_sp_set(&show_t, 1, 170, 22); nx_sp_set(&show_d, 1, 170, 22); break;
    case EV_BRIEF_SAY:
      if (arg != S.brief_i) break;
      if (S.cfg.sound && S.hal.speak) { S.speaking = true; E.speaking = true; S.hal.speak(brief_say); }
      else { uint32_t el = lv_tick_get() - brief_t0; after(el >= BRIEF_MIN ? 0 : BRIEF_MIN - el, EV_BRIEF_ADV, S.brief_i); }
      break;
    case EV_BRIEF_ADV: brief_advance(arg); break;
    case EV_BRIEF_NEXT: next_brief(); break;
    case EV_LID_B: nx_sp_set(&E.lidB, arg ? .42f : 0, arg ? 220 : 140, arg ? 20 : 18); nx_sp_set(&E.lift, arg ? 5.f : 0, arg ? 200 : 240, 18); break;
    case EV_VOICE_THINK: nx_sp_set(&E.lidT, .22f, 200, 24); nx_sp_set(&E.gy, -5, 110, 16); nx_sp_set(&E.gx, 5, 110, 16); break;
    case EV_VOICE_ANSWER: nx_sp_set(&E.lidT, 0, 200, 24); nx_sp_set(&E.gx, 0, 110, 16); nx_sp_set(&E.gy, 0, 110, 16); S.listening = false;
      nx_sp_set(&vq_a, 0, 900, 55); set_va(S.qa_a); nx_sp_snap(&va_a, 0); nx_sp_set(&va_a, 1, 200, 24);
      if (S.cfg.sound && S.hal.speak && S.qa_say[0]) { S.speaking = true; E.speaking = true; S.hal.speak(S.qa_say); }
      else { int words = 1; for (const char *c = S.qa_a; *c; c++) if (*c == ' ') words++; after((uint32_t)(words * 330 + 1500), EV_VOICE_END, 0); }
      break;
    case EV_VOICE_END:   /* a live assistant may still be talking, or a notice (activation code) may still be up */
      if (ai_live && (ai_st != NX_AI_IDLE || (int32_t)(note_until - lv_tick_get()) > 0)) { after(800, EV_VOICE_END, 0); break; }
      nx_sp_set(&va_a, 0, 300, 30); go_rest(); break;
    case EV_TOAST_OFF: if (arg == toast_id) nx_sp_set(&island_a, 0, 260, 30); break;
    case EV_GOCLOCK_BACK: if (S.m == M_CLOCK) go_rest(); break;
    case EV_LIFT_OFF: nx_sp_set(&E.lift, 0, 300, 16); break;
    case EV_WF_SCAN_TIMEOUT: if (arg == wf_scan_id && wf_scanning) { wf_scanning = false; if (S.m == M_WIFI && wf_stage == WF_LIST) wf_fill(); } break;
    case EV_WF_JOIN_TIMEOUT: if (arg == wf_join_id && S.m == M_WIFI && wf_stage == WF_BUSY) wf_failed(); break;
    /* NOCTIS merge: woken by a noise */
    case EV_N_GRUMP:  /* cross: lids down, a head shake */
      if (S.m != M_SLEEP) break;
      nx_sp_set(&E.wide, 0, 160, 18); nx_sp_set(&E.lidT, .3f, 160, 18); nx_sp_set(&E.gy, 3, 120, 16);   /* half-lidded: not impressed */
      nx_eyes_run(&E, NX_B_SHAKE, lv_tick_get());
      { static const char *const SAY[] = {"I was sleeping...", "Shh... sleeping.", "Five more minutes...", "Hmph. Too loud.", "Really? Now?"};
        static int last = -1; toast(any(SAY, 5, &last), NX_IC_MOON); }
      break;
    case EV_N_GROGGY: /* didn't quite wake: a drowsy look, a mumble */
      if (S.m != M_SLEEP) break;
      nx_eyes_run(&E, NX_B_DROWSY, lv_tick_get());
      { static const char *const SAY[] = {"Hmm...?", "What was that...", "Mm... zzz"}; static int last = -1;
        if (rnd(0, 1) < .6f) toast(any(SAY, 3, &last), NX_IC_MOON); }
      break;
    case EV_N_BEH:    /* awake: a behaviour from the reaction */
      if (S.m != M_IDLE) break;
      nx_eyes_end_beh(&E); nx_eyes_run(&E, (nx_beh_id)arg, lv_tick_get()); break;
    case EV_N_DOZE:   /* ...and back to sleep */
      if (S.m != M_SLEEP) break;
      nx_eyes_end_beh(&E); nx_sp_set(&E.wide, 0, 60, 14); nx_sp_set(&E.lidT, 0, 60, 14); nx_sp_set(&E.sq, 0, 60, 14); nx_sp_set(&E.gy, 0, 60, 14);
      eye_color(NX_EYE_NIGHT); eyes_to(NX_PRE_SLEEP, 40, 13, 80, 1, 30, 11); break;
    case EV_N_CALM:   /* after a fright: a careful look around, then normal */
      if (S.m != M_IDLE) break;
      nx_eyes_end_beh(&E); nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); break;
    /* NOCTIS merge: first start */
    case EV_H_STIR:   /* half opens its eyes, still sleepy */
      for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], rnd(.35f, .7f), rnd(45, 75), 14);
      nx_sp_set(&E.gy, rnd(3, 8), 60, 14); nx_sp_set(&E.gx, rnd(-4, 4), 50, 14); break;
    case EV_H_DOZE:   /* ...and they drift shut again */
      for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], .92f, 40, 12); break;
    case EV_H_WAKE:   /* wakes properly: open, blink twice */
      eye_color(NX_EYE_DAY); eyes_to(NX_PRE_IDLE, 120, 18, 60, 0, 90, 16); nx_sp_set(&E.gy, 0, 90, 16);
      nx_eyes_blink(&E, lv_tick_get()); break;
    case EV_H_LOOK:   /* where am I? */
      nx_eyes_run(&E, NX_B_LOOK, lv_tick_get()); break;
    case EV_H_NOTICE: /* oh, someone's there */
      nx_eyes_end_beh(&E); nx_eyes_run(&E, NX_B_NOTICE, lv_tick_get()); break;
    case EV_H_BEH:
      if (S.m != M_HELLO) break;
      nx_eyes_end_beh(&E); nx_eyes_run(&E, (nx_beh_id)arg, lv_tick_get()); break;
    case EV_H_TALK: {
      nx_eyes_end_beh(&E); eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20);
      nx_sp_set(&E.lidB, .42f, 220, 20); nx_sp_set(&E.lift, 5.f, 200, 18);   /* smiling eyes */
      static const char *const HI[] = {"Oh, hello!", "Oh! Hi there.", "Hmm? Oh, hello!", "Oh, someone's here!", "Hi! Hello!"};
      static int last = -1; hello_say(any(HI, 5, &last), ""); after(J(1300), EV_H_LINE2, 0); break; }
    case EV_H_LINE2:
      nx_sp_set(&E.lidB, 0, 140, 18); nx_sp_set(&E.lift, 0, 240, 18);
      h_want_btn = true;
      { static const char *const INTRO[] = {"Your bedside companion. I'll help you wind down at night and wake up gently.",
                                            "I'm here to help you sleep well, and to wake you up gently in the morning.",
                                            "Your bedside friend. Calm nights and gentle mornings, that's my thing."};
        static int last = -1; hello_say("I'm NOCTIS.", any(INTRO, 3, &last)); }
      break;
    case EV_H_TYPE:
      if (S.m != M_HELLO || !h_line[h_typed]) {   /* done typing */
        E.speaking = false; S.speaking = false;
        if (S.m == M_HELLO && h_want_btn) { h_want_btn = false; after(500, EV_H_BUTTON, 0); }
        break; }
      { char c = h_line[++h_typed]; h_line[h_typed] = 0; set_text(h_text, h_line); h_line[h_typed] = c; }
      after(h_line[h_typed - 1] == '.' ? 260 : 28, EV_H_TYPE, 0); break;
    case EV_H_BUTTON:
      if (S.m == M_HELLO && !h_bye) { hidden(h_btn, false); nx_sp_snap(&h_btn_a, 0); nx_sp_set(&h_btn_a, 1, 160, 22); } break;
    case EV_H_GO:
      if (S.hal.hello_done) S.hal.hello_done(); else go_rest(); break;
    case EV_H_REST:
      h_bye = false; nx_sp_set(&h_title_a, 0, 200, 26); nx_sp_set(&h_text_a, 0, 200, 26); go_rest(); break;
    case EV_STIR_CLOSE: if (S.m == M_SLEEP) { for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], 1, 30, 11); nx_sp_set(&E.gx, 0, 40, 12); } break;
  }
}

/* ============================================================ texts */
static const char *days_txt(void) { uint8_t d = S.cfg.alarm_days; return d == 0x1F ? "weekdays" : d == 0x7F ? "every day" : d == 0x60 ? "weekends" : "custom days"; }
static void ctl_refresh(void) {
  if (!controls) return; const nx_colors *k = S.col; char b[32];
  nx_fmt_min(b, sizeof b, nx_alarm_min(&S.cfg), S.cfg.clock24); set_text(c_time, b); lv_obj_set_style_text_color(c_time, S.cfg.alarm_on ? k->fg : k->fg3, 0);
  char l[48]; snprintf(l, sizeof l, "Alarm · %s", days_txt());
  if (S.hal.alarm_label) snprintf(l, sizeof l, "%s", S.hal.alarm_label());   /* NOCTIS merge */
  set_text(c_label, l);
  lv_obj_set_style_bg_color(c_circ, S.cfg.alarm_on ? k->acc : tile2(), 0); nx_icon_color(&ic_c_alarm, S.cfg.alarm_on ? k->acc_ink : k->fg, k->tile);
  if (S.cfg.alarm_on) lv_obj_add_state(c_switch, LV_STATE_CHECKED); else lv_obj_remove_state(c_switch, LV_STATE_CHECKED);
  snprintf(b, sizeof b, "%d%%", S.cfg.bright); set_text(c_bright, b); lv_slider_set_value(c_slider, S.cfg.bright, LV_ANIM_OFF);
  lv_obj_set_style_bg_color(c_sleep_circ, S.manual_sleep ? k->acc : tile2(), 0); nx_icon_color(&ic_c_moon, S.manual_sleep ? k->acc_ink : k->fg, S.manual_sleep ? k->acc : tile2());
  if (c_sleep_txt) set_text(c_sleep_txt, S.manual_sleep ? "On · tap to wake" : "Start now");   /* NOCTIS merge */
  if (c_more_circ) { lv_obj_set_style_bg_color(c_more_circ, tile2(), 0); nx_icon_color(&ic_c_more, k->fg, tile2()); }
  nx_icon_color(&ic_c_sun, k->acc_ink, k->fg); lv_obj_set_style_opa(ic_c_sun.root, 140, 0);
  if (c_vol_slider && S.hal.volume_get) {   /* NOCTIS merge */
    int v = S.hal.volume_get(); snprintf(b, sizeof b, "%d%%", v); set_text(c_vol, b); lv_slider_set_value(c_vol_slider, v, LV_ANIM_OFF);
    nx_icon_color(&ic_c_vol, k->acc_ink, k->fg); lv_obj_set_style_opa(ic_c_vol.root, 140, 0);
  }
  set_text(c_wifi_txt, S.wifi ? (S.cfg.wifi_ssid[0] ? S.cfg.wifi_ssid : "Connected") : (S.cfg.wifi_ssid[0] ? "Not connected" : "Tap to set up"));
}

static void update_texts(void) {
  if (!lbl_hh) return; struct tm t; now_tm(&t); char b[64];
  if (S.cfg.clock24) snprintf(b, sizeof b, "%02d", t.tm_hour); else { int h = t.tm_hour % 12; snprintf(b, sizeof b, "%d", h ? h : 12); }
  set_text(lbl_hh, b); snprintf(b, sizeof b, "%02d", t.tm_min); set_text(lbl_mm, b);
  nx_long_date(b, sizeof b, &t); set_text(lbl_date, b);
  if (S.m == M_SLEEP && S.hal.night_display && S.hal.night_display() == 1) {
    nx_fmt_min(b, sizeof b, nx_minutes(&t), S.cfg.clock24);
    set_text(lbl_sleep_time, b);
  }
  nx_phase ph = phase_at(&t); int icon = 0; int sn = -1;
  time_t se = nx_os_snooze_time();
  if (se) { struct tm s2; if (localtime_r(&se, &s2)) sn = nx_minutes(&s2); }
  nx_status(&S.cfg, &t, ph, sn, b, sizeof b, &icon);
  if (!se && icon == 0 && S.hal.next_status) S.hal.next_status(b, sizeof b);
  set_text(lbl_status, b);
  static const nx_icon_kind IK[] = {NX_IC_ALARM, NX_IC_BED, NX_IC_MOON, NX_IC_OFF}; static int last_ik = -1;
  if (last_ik != icon) { nx_icon_set_kind(&ic_status, IK[icon]); last_ik = icon; }
  /* weather page */
  if (S.wx.valid) { fmt_int_deg(b, sizeof b, S.wx.t); set_text(pg_w.big, b); set_text(pg_w.t1, S.wx.cond); snprintf(b, sizeof b, "H:%d°  L:%d°", (int)lroundf(S.wx.hi), (int)lroundf(S.wx.lo)); set_text(pg_w.t2, b); }
  else { set_text(pg_w.big, "--°"); set_text(pg_w.t1, S.wifi ? "Fetching weather" : "Not connected"); set_text(pg_w.t2, S.wifi ? "" : "Swipe up and tap Wi-Fi"); }
  set_text(pg_w.lab, S.cfg.city); lv_obj_set_width(pg_w.lab, W);
  /* next page */
  { nx_event ev; int days, left; char tb[16], lab[24];
    if (next_event(&t, &ev, &days, &left)) { event_texts(&ev, days, left, lab, sizeof lab, tb, sizeof tb, b, sizeof b);
      set_text(pg_n.big, tb); set_text(pg_n.t1, ev.title); card_lab(&pg_n, 2 * W, lab); set_text(pg_n.t2, b); }
    else { bool linked = S.cfg.ics_url[0];   /* NOCTIS merge: the calendar is linked on the device (More), there is no app */
      set_text(pg_n.big, linked ? "Free" : "--"); set_text(pg_n.t1, linked ? "Nothing planned" : "No calendar linked");
      set_text(pg_n.t2, linked ? "" : S.wifi ? "Swipe up, then More" : "Swipe up and tap Wi-Fi first"); card_lab(&pg_n, 2 * W, linked ? "Coming up" : "Calendar"); } }
  /* room */
  if (S.room.valid) { snprintf(b, sizeof b, "%.1f°", S.room.t); set_text(pg_r.big, b); snprintf(b, sizeof b, "Humidity %d%%", (int)lroundf(S.room.h)); set_text(pg_r.t1, b);
    set_text(pg_r.t2, S.room.t >= 16 && S.room.t <= 22.5f ? "Comfortable for sleep" : (S.room.t > 22.5f ? "Warmer than ideal" : "Cooler than ideal")); card_lab(&pg_r, 3 * W, "Bedroom"); }
  if (S.m == M_CLOCK && t.tm_min != S.last_min && S.last_min >= 0) { nx_sp_set(&E.lift, 7, 380, 18); after(150, EV_LIFT_OFF, 0); }
  S.last_min = t.tm_min;
}

/* ============================================================ touch */
static struct { bool on, held, drag, moved; int x, y; uint32_t t; } pd;
static bool swiped;
static uint32_t last_tap;   /* NOCTIS merge: double-tap */
int nx_os_dbg_touch;        /* NOCTIS merge: devcon "touchlog 1" prints every touch decision */

static void on_gesture(nx_gesture g) {
  S.last_touch = lv_tick_get();
  if (g == NX_G_TAP) tick_snd();
  switch (S.m) {
    case M_IDLE: case M_SLEEP:
      if (g == NX_G_TAP || g == NX_G_LEFT) go_clock(0);
      else if (g == NX_G_UP) open_controls();
      else if (g == NX_G_DOWN && S.hal.open_tonight) S.hal.open_tonight();
      else if (g == NX_G_HOLD) ask();
      break;
    case M_CLOCK:
      if (g == NX_G_TAP) { go_rest(); page_slide(-1); }   /* NOCTIS merge: the face slides back in from the left */
      else if (g == NX_G_LEFT) go_page(1); else if (g == NX_G_RIGHT) go_page(-1); else if (g == NX_G_UP) open_controls();
      else if (g == NX_G_DOWN && S.hal.open_tonight) S.hal.open_tonight();
      else if (g == NX_G_HOLD) ask();
      break;
    case M_CONTROLS: if (g == NX_G_DOWN) go_rest(); break;
    case M_VOICE: if (g == NX_G_TAP) go_rest(); break;
    case M_BRIEF: if (g == NX_G_TAP && brief_armed) brief_advance(S.brief_i); break;
    case M_ALARM: break;
    case M_PAIR: if (g == NX_G_HOLD) { S.pair_code[0] = 0; go_rest(); } break;
    default: break;
  }
}
void nx_os_gesture(nx_gesture g) { on_gesture(g); }

static void release_press(void) { if (E.pressing) { E.pressing = false; nx_sp_set(&E.sq, 0, 260, 18); } }

static void on_touch(lv_event_t *e) {
  lv_event_code_t c = lv_event_get_code(e); lv_indev_t *in = lv_indev_active(); if (!in) return;
  bool own = lv_event_get_target(e) == lv_event_get_current_target(e);   /* NOCTIS merge: not passed on by a tile (its tap is the tile's) */
  lv_point_t p; lv_indev_get_point(in, &p); uint32_t now = lv_tick_get();
  if (nx_os_dbg_touch && (c == LV_EVENT_PRESSED || c == LV_EVENT_RELEASED || c == LV_EVENT_PRESS_LOST))
    printf("TOUCH %s at %u (%d,%d) mode %d\n", c == LV_EVENT_PRESSED ? "down" : c == LV_EVENT_RELEASED ? "up" : "lost", (unsigned)now, (int)p.x, (int)p.y, (int)S.m);
  if (c == LV_EVENT_PRESSED) {
    pd.on = true; pd.held = pd.drag = pd.moved = false; pd.x = p.x; pd.y = p.y; pd.t = now; swiped = false;
    if (S.m == M_IDLE) { nx_eyes_end_beh(&E); E.pressing = true; nx_sp_set(&E.sq, .16f, 300, 20); }
  } else if (c == LV_EVENT_PRESSING && pd.on) {
    float dx = (float)(p.x - pd.x), dy = (float)(p.y - pd.y);
    if (hypotf(dx, dy) > 12) { pd.moved = true; release_press(); }
    if (S.m == M_CLOCK && (pd.drag || (fabsf(dx) > 10 && fabsf(dx) > fabsf(dy)))) {
      pd.drag = true;   /* the page changes on release; following the finger repainted the whole screen every frame */
    }
    S.last_touch = now;
  } else if ((c == LV_EVENT_RELEASED || c == LV_EVENT_PRESS_LOST) && pd.on) {
    pd.on = false; release_press(); if (pd.held) return;
    float dx = (float)(p.x - pd.x), dy = (float)(p.y - pd.y), ax = fabsf(dx), ay = fabsf(dy); uint32_t dt = now - pd.t; if (!dt) dt = 1;
    if (ax > 14 || ay > 14) swiped = true;
    if (c == LV_EVENT_PRESS_LOST) return;
    if (pd.drag) {
      bool fast = ax / dt > .45f; int dir = (ax > 110 || (fast && ax > 30)) ? (dx < 0 ? 1 : -1) : 0;
      if (dir) go_page(dir); S.last_touch = now; return;
    }
    if (ax > 44 && ax > ay) on_gesture(dx < 0 ? NX_G_LEFT : NX_G_RIGHT);
    else if (ay > 44 && ay > ax) on_gesture(dy < 0 ? NX_G_UP : NX_G_DOWN);
    else if (ax < 14 && ay < 14 && own) {
      /* NOCTIS merge: a second tap within 400 ms starts a conversation from the face or the clock */
      bool dbl = last_tap && now - last_tap < 400 && (S.m == M_IDLE || S.m == M_SLEEP || S.m == M_CLOCK);
      if (nx_os_dbg_touch) printf("TOUCH tap at %u, %u ms after the last, mode %d, double %d\n", (unsigned)now, (unsigned)(last_tap ? now - last_tap : 0), (int)S.m, dbl);
      last_tap = dbl ? 0 : now;
      if (dbl) { S.last_touch = now; ask(); } else on_gesture(NX_G_TAP);
    }
  }
}

static bool wifi_long;   /* the Wi-Fi row was long-pressed: its release isn't a tap */
static void on_ctl(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e); lv_event_code_t c = lv_event_get_code(e);
  if ((id == 100 || id == 101) && S.m != M_ALARM) return;
  /* Alarm controls are a separate top-layer target from the previous page's
     swipe. Neither the first alarm tap nor 9 (the setup button) inherits it. */
  if (c == LV_EVENT_CLICKED && swiped && id != 9 && id < 100) return;
  S.last_touch = lv_tick_get();
  switch (id) {
    case 1: tick_snd(); if (S.hal.open_alarms) S.hal.open_alarms(); else open_picker(); break;   /* NOCTIS merge: the alarm list */
    case 11: tick_snd(); if (S.hal.open_more) S.hal.open_more(); break;                            /* NOCTIS merge */
    case 20: if (S.m != M_HELLO) break; tick_snd(); hidden(h_btn, true); nx_sp_snap(&h_btn_a, 0);   /* NOCTIS merge: "Let's begin" */
      nx_eyes_run(&E, NX_B_HOP, lv_tick_get()); nx_sp_set(&E.lidB, .42f, 220, 20); hello_say("Let's begin!", ""); after(1300, EV_H_GO, 0); break;
    case 8: if (wifi_long) { wifi_long = false; break; } tick_snd(); open_wifi(M_CONTROLS); break;   /* release after a long-press */
    case 10: if (S.hal.black_level) { wifi_long = true; tick_snd(); S.hal.black_level(); } break;
    case 9: tick_snd(); open_wifi(M_PAIR); break;
    case 2: { bool on = lv_obj_has_state(c_switch, LV_STATE_CHECKED); if (on == S.cfg.alarm_on) break;
      if (S.hal.alarm_switch) {
        bool saved = S.hal.alarm_switch(on);
        ctl_refresh(); tick_snd();
        toast(saved ? (on ? "Alarm on" : "Alarm off") : "Could not confirm alarm", on ? NX_IC_ALARM : NX_IC_OFF);
        break;
      }
      S.cfg.alarm_on = on; S.fired_min = -1; ctl_refresh(); tick_snd(); save_soon();
      char b[40], t[16]; nx_fmt_min(t, sizeof t, nx_alarm_min(&S.cfg), S.cfg.clock24); snprintf(b, sizeof b, on ? "Alarm on · %s" : "Alarm off", t); toast(b, on ? NX_IC_ALARM : NX_IC_OFF); break; }
    case 12: { int v = lv_slider_get_value(c_vol_slider); char b[8]; snprintf(b, sizeof b, "%d%%", v); set_text(c_vol, b); break; }   /* NOCTIS merge: volume (set on release: it's saved) */
    case 13: if (S.hal.volume_set) S.hal.volume_set(lv_slider_get_value(c_vol_slider)); break;
    case 3: { int v = lv_slider_get_value(c_slider); if (v == S.cfg.bright) break; S.cfg.bright = (uint8_t)v; char b[8]; snprintf(b, sizeof b, "%d%%", v); set_text(c_bright, b); save_soon(); break; }
    case 4:
      if (S.manual_sleep) { mark_awake(); tick_snd(); go_idle(); toast("Good morning", NX_IC_SUN); break; }
      if (S.hal.night_start && !S.hal.night_start()) { toast("Set the clock first", NX_IC_MOON); break; }
      S.manual_sleep = true; tick_snd(); go_sleep(); { char b[40], t[16]; nx_fmt_min(t, sizeof t, nx_alarm_min(&S.cfg), S.cfg.clock24); snprintf(b, sizeof b, S.cfg.alarm_on ? "Good night · %s" : "Good night", t); toast(b, NX_IC_MOON); } break;
    case 6: tick_snd(); set_mode(M_CONTROLS); break;
    case 7: { S.cfg.alarm_h = (uint8_t)lv_roller_get_selected(roller_h); S.cfg.alarm_m = (uint8_t)(lv_roller_get_selected(roller_m) * 5); S.cfg.alarm_on = true; S.fired_min = -1;
      ctl_refresh(); tick_snd(); set_mode(M_CONTROLS); save_soon(); char b[40], t[16]; nx_fmt_min(t, sizeof t, nx_alarm_min(&S.cfg), S.cfg.clock24); snprintf(b, sizeof b, "Alarm set for %s", t); toast(b, NX_IC_ALARM); break; }
    case 100: {
      bool preview = S.hal.previewing && S.hal.previewing();
      stop_alarm_sound();
      if (preview) { go_rest(); break; }
      int minutes = nx_snooze_minutes(S.hal.snooze_minutes ? S.hal.snooze_minutes() : 9);
      nx_snooze_start(&S.snooze, lv_tick_get(), minutes);
      S.manual_sleep = true; go_sleep();
      char msg[32]; snprintf(msg, sizeof msg, "Snoozed · %d min left", minutes);
      toast(msg, NX_IC_ALARM); tick_snd(); break;
    }
    case 200: tick_snd(); if (S.m == M_CLOCK && S.page == 0) break; go_clock(0); break;
    case 201: tick_snd(); go_clock(1); break;
    case 202: tick_snd(); go_clock(2); break;
    case 203: tick_snd(); set_mode(M_CONTROLS); break;
    case 101: {
      bool preview = S.hal.previewing && S.hal.previewing();
      stop_alarm_sound(); S.manual_sleep = false; nx_snooze_clear(&S.snooze);
      if (preview) { go_rest(); break; }
      mark_awake();
      nx_eyes_run(&E, NX_B_HOP, lv_tick_get());
      tick_snd(); hidden(alarm_actions, true); briefing(); break;
    }
  }
}

/* ============================================================ frame */
static void housekeeping(void) {
  struct tm t; now_tm(&t); nx_phase ph = phase_at(&t); time_t ne = now_epoch();
  if (S.m != M_ALARM && S.m != M_BRIEF && S.m != M_BOOT && S.m != M_PAIR) {
    int64_t key = (int64_t)(ne / 60);
    if (!S.hal.external_alarms && nx_alarm_due_today(&S.cfg, &t) && t.tm_hour == S.cfg.alarm_h && t.tm_min == S.cfg.alarm_m && S.fired_min != key) { fire_alarm(); return; }
    if (!S.hal.external_alarms && nx_os_snooze_due()) { fire_alarm(); return; }
  }
  /* NOCTIS merge: nobody home: an alarm rang (chime, buzz, full backlight) until someone came back. Half an hour is enough. */
  if (S.m == M_ALARM && lv_tick_elaps(alarm_t0) > 30u * 60 * 1000) { stop_alarm_sound(); S.manual_sleep = false; nx_snooze_clear(&S.snooze); hidden(alarm_actions, true); go_rest(); }
  update_texts();
  if (ph != NX_PH_NIGHT) S.stay_awake = false;
  if (S.m == M_IDLE && ph == NX_PH_NIGHT && !S.stay_awake) go_sleep();
  else if (S.m == M_SLEEP && ph != NX_PH_NIGHT) { S.sleep_start = 0; go_idle(); }
  else if (S.m == M_IDLE && ph != S.last_phase) go_idle();
  if (lv_display_get_inactive_time(NULL) < 1500) S.last_touch = lv_tick_get();   /* any touch counts, also on overlays (calibration) */
  uint32_t idle = lv_tick_get() - S.last_touch; bool night = ph == NX_PH_NIGHT;
  if (S.m == M_CLOCK && idle > (night ? 6000u : 9000u)) { if (S.page) { S.page = 0; page_jump(0); S.last_touch = lv_tick_get() - 6500; } else go_rest(); }
  if (S.m == M_CONTROLS && idle > 15000) go_rest();
  if (S.m == M_PICKER && idle > 30000) go_rest();
  if (S.m == M_WIFI) {   /* keyboard taps don't reach on_touch: use LVGL's own input clock */
    if (lv_display_get_inactive_time(NULL) < 3000) S.last_touch = lv_tick_get();
    else if (idle > 180000u) { wf_clear(); go_rest(); if (S.hal.wifi_closed) S.hal.wifi_closed(); }
  }
  if (S.wifi != wf_wifi_seen) { wf_wifi_seen = S.wifi; ctl_refresh(); }   /* the radio task flips S.wifi without the display lock */
}

static void backlight_update(float dt) {
  nx_phase ph = cur_phase(); float f;
  if (S.m == M_ALARM || S.m == M_BRIEF || S.m == M_BOOT || S.m == M_PAIR || S.m == M_WIFI || S.m == M_HELLO) f = 1; else if (ph == NX_PH_NIGHT) f = S.m == M_SLEEP ? .36f : .5f; else if (ph == NX_PH_EVENING) f = .74f; else f = 1;
  /* mostly-black screens run the backlight a little lower: on an IPS panel the backlight is what makes black grey */
  if (S.m == M_IDLE || S.m == M_CLOCK || S.m == M_SLEEP) f *= .8f;
  if (dawn_pre > 0 && f < dawn_pre) f = dawn_pre;   /* NOCTIS merge: sunrise before an alarm */
  float tgt = f * (.3f + .7f * S.cfg.bright / 100.f) * 100.f; if (tgt < 3) tgt = 3;
  if (S.m == M_SLEEP && dawn_pre <= 0 && S.hal.night_display) {
    int display = S.hal.night_display();
    if (display == 2) tgt = 0;
    else if (display == 1) tgt = 5;
  }
  S.bl_cur += (tgt - S.bl_cur) * (1 - expf(-dt / .6f));
  if (tgt == 0 && S.bl_cur < 0.8f) S.bl_cur = 0;
  int v = (int)(S.bl_cur + .5f); if (v != S.bl_set) { S.bl_set = v; if (S.hal.backlight) S.hal.backlight(v); }
}


/* "ellipse" drawn as a capsule (w×h box, fully rounded ends). A real ellipse needs a transformed layer per shape,
 * which LVGL renders off-screen every frame; the capsule is a plain rounded rectangle and reads the same on eyes. */
static void ellipse(lv_obj_t *o, float cx, float cy, float w, float h) {
  int iw = (int)(w + .5f), ih = (int)(h + .5f); if (iw < 2) iw = 2; if (ih < 2) ih = 2;
  int nx = (int)(cx - iw / 2.f + .5f), ny = (int)(cy - ih / 2.f + .5f);
  if (lv_obj_get_width(o) != iw || lv_obj_get_height(o) != ih) lv_obj_set_size(o, iw, ih);
  if (lv_obj_get_x(o) != nx || lv_obj_get_y(o) != ny) lv_obj_set_pos(o, nx, ny);
}
static lv_color_t q8(lv_color_t c) { return lv_color_make(c.red & 0xF8, c.green & 0xF8, c.blue & 0xF8); }
static void apply_color(lv_obj_t *o, lv_color_t c) {
  if (!lv_color_eq(lv_obj_get_style_bg_color(o, 0), c)) lv_obj_set_style_bg_color(o, c, 0);
}
static void apply_bg_opa(lv_obj_t *o, lv_opa_t opa) {
  if (lv_obj_get_style_bg_opa(o, 0) != opa) lv_obj_set_style_bg_opa(o, opa, 0);
}

static void render(float dt, uint32_t now) {
  const nx_colors *k = S.col; nx_phase ph = cur_phase(); bool night = ph == NX_PH_NIGHT && S.m != M_ALARM && S.m != M_BRIEF;
  /* colour crossfades */
  float a = 1 - expf(-dt / .25f);
  S.eye_col = nx_mix(S.eye_col, k->eye[S.eye_key], a);
  static lv_color_t dig, stc, dotc; static bool init;
  if (!init) { dig = k->fg; stc = k->fg2; dotc = k->fg; init = true; }
  dig = nx_mix(dig, night ? k->night_fg : k->fg, a); stc = nx_mix(stc, night ? k->night_fg2 : k->fg2, a); dotc = nx_mix(dotc, night ? k->night_fg : k->fg, a);

  /* eyes */
  int64_t pe0 = PROF_NOW(); (void)pe0;
  E.page_off = pageX.v; nx_eye_draw d[2]; nx_eyes_draw(&E, now, d);
  bool dim_clock = S.m == M_SLEEP && S.hal.night_display && S.hal.night_display() == 1;
  hidden(lbl_sleep_time, !dim_clock);
  if (dim_clock) { d[0].body_a = d[1].body_a = d[0].arc_a = d[1].arc_a = 0; }
  float pulse = fmodf(now / 1500.f, 1.f);
  for (int i = 0; i < 2; i++) {
    eye_o *o = &EO[i]; nx_eye_draw *e = &d[i]; int w = (int)(e->w + .5f), h = (int)(e->h + .5f);
    bool on = e->body_a > .01f; hidden(o->body, !on);
    if (on) { ellipse(o->body, e->x, e->y, e->w, e->h); apply_color(o->body, S.eye_col); apply_bg_opa(o->body, (lv_opa_t)(e->body_a * 255)); }
    float lidf = fmaxf(E.lidT.v, E.lidB.v); float hf = clampf(1 - lidf * 5, 0, 1);
    bool faceish = S.m == M_IDLE || S.m == M_SLEEP || S.m == M_VOICE || S.m == M_BOOT || S.m == M_HELLO;   /* the glow belongs to the face, not the clock */
    bool halo = NX_HALO && faceish && on && e->w > 30 && hf > .02f;
    hidden(o->halo[0], true);   /* the faint 1.5x outer glow (7 %) doubled the pixels redrawn per frame; the 1.2x halo carries the glow */
    for (int hI = 1; hI < 2; hI++) {
      hidden(o->halo[hI], !halo);
      if (halo) { float sc = hI ? 1.14f : 1.5f, op = (hI ? .09f : .07f) * (e->glow / .5f) * e->body_a * hf;   /* faint, tight glow: OLED-like */
        ellipse(o->halo[hI], e->x, e->y, e->w * sc, e->h * sc); apply_color(o->halo[hI], q8(nx_mix(k->scr, S.eye_col, clampf(op, 0, 1)))); lv_obj_set_style_bg_opa(o->halo[hI], LV_OPA_COVER, 0); }
    }
    bool arc = e->arc_a > .01f; hidden(o->arc, !arc);
    if (arc) { float aw = e->arc_w, D = aw * 1.054f; int di = (int)(D + .5f); lv_obj_set_size(o->arc, di, di); lv_obj_set_pos(o->arc, (int)(e->arc_x - D / 2), (int)(e->arc_y + .55f * .36f * aw - D));
      lv_obj_set_style_arc_color(o->arc, S.eye_col, LV_PART_MAIN); lv_obj_set_style_arc_width(o->arc, (int)clampf(aw * .075f, 4, 7), LV_PART_MAIN); lv_obj_set_style_arc_opa(o->arc, (lv_opa_t)(e->arc_a * 255), LV_PART_MAIN); }
    bool lt = e->lid_t_on && on, lb = e->lid_b_on && on; hidden(o->lt, !lt); hidden(o->lb, !lb);
    if (lt) { int top = (int)(e->y - e->h / 2 - e->w * .6f), lw = (int)e->lid_w; lv_obj_set_pos(o->lt, (int)(e->x - lw / 2.f), top); lv_obj_set_size(o->lt, lw, (int)(e->lid_t_edge - top)); apply_color(o->lt, k->scr); }
    if (lb) { int bot = (int)(e->y + e->h / 2 + e->w * .6f), lw = (int)e->lid_w, y0 = (int)e->lid_b_edge; lv_obj_set_pos(o->lb, (int)(e->x - lw / 2.f), y0); lv_obj_set_size(o->lb, lw, bot - y0); apply_color(o->lb, k->scr); }
    bool ring = S.listening && on; hidden(o->ring, !ring);
    if (ring) { float sc = 1 + .6f * pulse; ellipse(o->ring, e->ring_x, e->ring_y, e->ring_w * sc, e->ring_h * sc);
      lv_obj_set_style_border_color(o->ring, S.eye_col, 0); lv_obj_set_style_border_opa(o->ring, (lv_opa_t)(255 * .55f * (1 - pulse)), 0); }
  }
  PROF_ADD(4, pe0); pe0 = PROF_NOW();
  /* voice indicator: 3 silky-smooth bouncing bars (periwinkle listening / warm amber speaking).
   * Footprint is only ~44x28 px (~200x fewer pixels than the old full-screen edge border). */
  nx_sp_set(&edge_a, S.listening ? 1 : (S.speaking ? 1 : 0), 120, 16);
  bool eg = S.listening || S.speaking || edge_a.v > .05f;
  lv_color_t vcol = S.listening ? k->edge_listen : k->edge_speak;
  for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) hidden(edge[i][j], true);
  for (int i = 0; i < 3; i++) {
    hidden(vbar[i], !eg);
    if (!eg) continue;
    float phase = now / (S.listening ? 220.f : 160.f) + i * 1.15f;
    float amp = S.listening ? (0.45f + 0.55f * fabsf(sinf(phase))) : (0.35f + 0.65f * fabsf(sinf(phase)));
    int bh = (int)(8 + amp * 20 * clampf(edge_a.v, 0, 1));
    int by = 274 - bh / 2;
    if (lv_obj_get_height(vbar[i]) != bh) lv_obj_set_height(vbar[i], bh);
    if (lv_obj_get_y(vbar[i]) != by) lv_obj_set_y(vbar[i], by);
    apply_color(vbar[i], vcol);
    apply_bg_opa(vbar[i], (lv_opa_t)clampf(edge_a.v * 255, 0, 255));
  }
  /* dawn */
  bool dw = dawn_a.v > .01f; if (dw) dawn_render(k->scr, nx_mix(k->scr, k->dawn, clampf(dawn_a.v, 0, 1))); hidden(dawn, !dw || !dawn_buf);
  PROF_ADD(5, pe0); pe0 = PROF_NOW();
  /* pages */
  static int last_pages_x = -9999;
  int cur_pages_x = -(int)(pageX.v + (pageX.v < 0 ? -.5f : .5f));
  if (cur_pages_x != last_pages_x) { lv_obj_set_x(pages, cur_pages_x); last_pages_x = cur_pages_x; }
  bool clockish = S.m == M_CLOCK || S.m == M_ALARM; bool alarm = S.m == M_ALARM;
  float pg = clampf(pg_in.v, 0, 1);
  float st = clampf(show_t.v, 0, 1) * pg, sd = clampf(show_d.v, 0, 1) * pg, ss = clampf(show_s.v, 0, 1) * pg, pv = clampf(pg_vis.v, 0, 1) * pg;
  hidden(lbl_hh, !(clockish && st > .01f)); hidden(lbl_mm, !(clockish && st > .01f));
  if (clockish) {
    /* the clock text fades in place: sliding it repainted its old and new spot every frame, next to the eye morph */
    place_digits(lbl_hh, 8, 200, E.colon_cy, 140); place_digits(lbl_mm, 272, 200, E.colon_cy, 140);
    txt_opa(lbl_hh, st); txt_opa(lbl_mm, st); lv_obj_set_style_text_color(lbl_hh, dig, 0); lv_obj_set_style_text_color(lbl_mm, dig, 0);
    float dop = night || alarm ? 0 : sd; hidden(lbl_date, dop < .01f); txt_opa(lbl_date, dop); place(lbl_date, 0, W, 108);
    hidden(lbl_alabel, !(alarm && sd > .01f)); txt_opa(lbl_alabel, alarm ? sd : 0); place(lbl_alabel, 0, W, 108);
    float sop = alarm ? 0 : ss; hidden(status_row, sop < .01f); lv_obj_set_y(status_row, 319); txt_opa(lbl_status, sop); lv_obj_set_style_text_color(lbl_status, stc, 0);
    nx_icon_color(&ic_status, stc, k->scr); lv_obj_set_style_opa(ic_status.root, (lv_opa_t)(sop * 255), 0);
  } else { hidden(lbl_date, true); hidden(lbl_alabel, true); hidden(status_row, true); }
  PROF_ADD(6, pe0); pe0 = PROF_NOW();
  card_t *cs[3] = {&pg_w, &pg_n, &pg_r};
  lv_color_t card_acc[3] = {k->amber, k->indigo, k->sage};
  for (int i = 0; i < 3; i++) { card_t *c = cs[i]; bool v = S.m == M_CLOCK && pv > .01f; lv_color_t cb = night ? k->night_fg : k->fg, c2 = night ? k->night_fg2 : k->fg2, ca = night ? k->night_fg2 : card_acc[i];
    hidden(c->lab, !v); hidden(c->big, !v); hidden(c->t1, !v); hidden(c->t2, !v); if (c->has_icon) hidden(c->ic.root, !v || (c == &pg_r && !S.room.valid));   /* NOCTIS merge: no sensor, no bedroom icon */
    if (v) { txt_opa(c->lab, pv); txt_opa(c->big, pv); txt_opa(c->t1, pv); txt_opa(c->t2, pv); lv_obj_set_style_text_color(c->big, dig, 0); lv_obj_set_style_text_color(c->t1, cb, 0);
      lv_obj_set_style_text_color(c->t2, i == 0 ? cb : c2, 0); lv_obj_set_style_text_color(c->lab, ca, 0); if (c->has_icon) { nx_icon_color(&c->ic, ca, k->scr); lv_obj_set_style_opa(c->ic.root, (lv_opa_t)(pv * 255), 0); } } }
  /* 1-tap bottom dock (Time / Sky / Plan / More): color-coded active pill, hidden in night/alarm/briefing */
  int np = 4;
  float pvd = clampf(pg_vis.v, 0, 1);
  static const int dock_x[4] = {124, 184, 244, 304};
  lv_color_t dock_acc[4] = {k->fg, k->amber, k->indigo, k->sage};
  for (int i = 0; i < 4; i++) {
    bool v = S.m == M_CLOCK && i < np && pvd > .01f;
    hidden(pdots[i], !v);
    if (v) {
      bool act = (i == S.page);
      if (lv_obj_get_x(pdots[i]) != dock_x[i] || lv_obj_get_y(pdots[i]) != 418) lv_obj_set_pos(pdots[i], dock_x[i], 418);
      apply_color(pdots[i], act ? dock_acc[i] : k->tile);
      apply_bg_opa(pdots[i], (lv_opa_t)(pvd * 255));
      lv_obj_t *dl = lv_obj_get_child(pdots[i], 0);
      if (dl) {
        lv_color_t tc = act ? k->acc_ink : k->fg2;
        if (!lv_color_eq(lv_obj_get_style_text_color(dl, 0), tc)) lv_obj_set_style_text_color(dl, tc, 0);
      }
    }
  }
  hidden(homebar, !(S.m == M_CLOCK && pvd > .01f)); lv_obj_set_style_bg_color(homebar, k->fg3, 0); lv_obj_set_style_bg_opa(homebar, (lv_opa_t)(pvd * 255), 0);
  PROF_ADD(7, pe0); pe0 = PROF_NOW();
  /* briefing */
  hidden(brief_root, S.m != M_BRIEF);
  if (S.m == M_BRIEF) {
    float ba = clampf(brief_a.v, 0, 1); int kind = S.brief_i >= 0 && S.brief_i < S.brief_n ? S.brief_kind[S.brief_i] : -1;
    txt_opa(b_hello, kind == 0 ? ba : 0); txt_opa(b_date, kind == 0 ? ba : 0);
    lv_color_t brief_acc[3] = {k->amber, k->indigo, k->sage};
    for (int i = 0; i < 3; i++) { bool me = kind == i + 1; txt_opa(bc[i].lab, me ? ba : 0); txt_opa(bc[i].big, me ? ba : 0); txt_opa(bc[i].t1, me ? ba : 0); txt_opa(bc[i].t2, me ? ba : 0); lv_obj_set_style_text_color(bc[i].big, k->fg, 0); lv_obj_set_style_text_color(bc[i].t1, k->fg, 0);
      lv_obj_set_style_text_color(bc[i].t2, k->fg2, 0); lv_obj_set_style_text_color(bc[i].lab, brief_acc[i], 0); lv_obj_set_style_opa(bc[i].ic.root, (lv_opa_t)(me ? ba * 255 : 0), 0); }
    lv_obj_set_style_text_color(b_hello, k->fg, 0); lv_obj_set_style_text_color(b_date, k->fg2, 0);
    if (brief_armed && S.brief_i >= 0 && S.brief_i < 4) { float p = clampf((now - brief_t0) / (float)BRIEF_MIN, 0, 1); lv_obj_set_width(segf[S.brief_i], (int)(40 * p)); }
  }
  /* voice text */
  txt_opa(lbl_vq, clampf(vq_a.v, 0, 1)); txt_opa(lbl_va, clampf(va_a.v, 0, 1));
  lv_obj_set_style_text_color(lbl_vq, k->fg2, 0); lv_obj_set_style_text_color(lbl_va, k->fg, 0);
  /* alarm buttons */
  if (alarm || abar_y.v > .01f) { float ab = clampf(abar_y.v, 0, 1); lv_obj_set_y(alarm_actions, 372 + (int)((1 - ab) * 18)); lv_obj_set_style_opa(alarm_actions, (lv_opa_t)(ab * 255), 0); }
  if (!alarm && abar_y.v < .02f) hidden(alarm_actions, true);
  /* boot word */
  { float bt = (now - boot_t0) / 2300.f, o = 0; if (S.m == M_BOOT && bt <= 1) o = bt < .3f ? bt / .3f : (bt < .72f ? 1 : 1 - (bt - .72f) / .28f); txt_opa(boot_word, o); lv_obj_set_style_text_color(boot_word, k->fg, 0); }
  /* NOCTIS merge: first start texts */
  { bool hv = S.m == M_HELLO; float ht = hv ? clampf(h_title_a.v, 0, 1) : 0, hx = hv ? clampf(h_text_a.v, 0, 1) : 0, hb = hv ? clampf(h_btn_a.v, 0, 1) : 0;
    hidden(h_title, ht < .01f); hidden(h_text, hx < .01f); txt_opa(h_title, ht); txt_opa(h_text, hx);
    if (!hv) hidden(h_btn, true); else if (!lv_obj_has_flag(h_btn, LV_OBJ_FLAG_HIDDEN)) { lv_obj_set_style_opa(h_btn, (lv_opa_t)(hb * 255), 0); lv_obj_set_y(h_btn, 404 + (int)((1 - hb) * 16)); }
    lv_obj_set_style_text_color(h_title, k->fg, 0); lv_obj_set_style_text_color(h_text, k->fg2, 0); }
  PROF_ADD(8, pe0); pe0 = PROF_NOW();
  /* sheets */
  float sh = clampf(sheet.v, 0, 1.02f); bool cv = sh > .005f || S.m == M_CONTROLS || S.m == M_PICKER; hidden(controls, !cv);
  static int last_ctl_y = -9999;
  int ctl_y = (int)((1 - sh) * 480);
  if (cv && ctl_y != last_ctl_y) { lv_obj_set_y(controls, ctl_y); last_ctl_y = ctl_y; }
  hidden(picker, S.m != M_PICKER); hidden(pair_root, S.m != M_PAIR); hidden(wf_root, S.m != M_WIFI);
  /* island: avoid per-frame move_foreground / update_layout / transform_scale which invalidated the whole screen */
  float ia = clampf(island_a.v, 0, 1.1f);
  if (ia < .02f && island_a.t == 0) hidden(island, true);
  else {
    lv_opa_t io = (lv_opa_t)clampf(ia * 255 * 1.6f, 0, 255);
    if (lv_obj_get_style_opa(island, 0) != io) lv_obj_set_style_opa(island, io, 0);
  }
  /* dots (picker) / misc themes */
  PROF_ADD(9, pe0);
  /* touch layer only when not covered */
  (void)dt;
}

/* NOCTIS merge: the timed steps and the springs, split out of frame_cb so page_slide can run them ahead */
static void step_springs(uint32_t now, float dt) {
  for (int i = 0; i < 32; i++) if (jobs[i].used && (int32_t)(now - jobs[i].due) >= 0) { job_t j = jobs[i]; jobs[i].used = false; if (j.tok == S.flow || j.tok == 0xFFFFFFFFu) handle_job(j.ev, j.arg); }
  int n = (int)ceilf(dt * 240); if (n < 1) n = 1; float h = dt / n;
  nx_sp_set(&sheet, (S.m == M_CONTROLS || S.m == M_PICKER) ? 1.f : 0.f, 150, 24);
  nx_sp_set(&pg_vis, S.m == M_CLOCK ? 1.f : 0.f, S.m == M_CLOCK ? 200 : 600, 40);
  { float dt_ = S.m == M_ALARM ? 1.f : dawn_pre;   /* NOCTIS merge: sunrise */
    nx_sp_set(&dawn_a, dt_, S.m == M_ALARM || dawn_pre > 0 ? 12 : 40, S.m == M_ALARM || dawn_pre > 0 ? 7 : 14); }
  if (S.m == M_BRIEF || S.m == M_ALARM || S.m == M_CLOCK) {} else { if (abar_y.t != 0) nx_sp_set(&abar_y, 0, 200, 30); }
  if (S.m != M_CLOCK && S.m != M_ALARM) { nx_sp_set(&show_t, 0, 400, 40); nx_sp_set(&show_d, 0, 400, 40); nx_sp_set(&show_s, 0, 400, 40); }
  for (int i = 0; i < n; i++) { nx_sp *sp[] = {&pageX, &sheet, &show_t, &show_d, &show_s, &pg_vis, &island_a, &abar_y, &dawn_a, &vq_a, &va_a, &brief_a, &edge_a, &pg_in, &h_title_a, &h_text_a, &h_btn_a}; for (int k = 0; k < 17; k++) nx_sp_step(sp[k], h); }
}

/* NOCTIS merge: a page change as a pre-drawn sideways slide through the platform's scan-out, at the panel's 60 Hz
 * (redrawing the whole screen every frame here only reaches ~14 fps). The new state is run ~0.7 s ahead first (its
 * timed steps, springs and eyes come to rest), drawn once, then slid in. False if the platform has none. */
static bool page_slide(int dir) {
  if (!S.hal.page_slide || paused || !S.ready || lv_screen_active() != scr) return false;
  uint32_t t = lv_tick_get();
  int64_t p0 = PROF_NOW();
  for (int i = 0; i < 45; i++) { t += 16; step_springs(t, .016f); E.speaking = S.speaking; nx_eyes_step(&E, .016f, t); }
  int64_t p1 = PROF_NOW();
  render(0, t);
  int64_t p2 = PROF_NOW();
  lv_obj_update_layout(scr);
  int64_t p3 = PROF_NOW();
  bool ok = S.hal.page_slide(dir);
  int64_t p4 = PROF_NOW();
  S.last_tick_ms = lv_tick_get();
  if (nx_os_dbg_touch) printf("TOUCH page slide set up in %u ms: run ahead %u, render %u, layout %u, snapshot %u\n",
                              (unsigned)((p4 - p0) / 1000), (unsigned)((p1 - p0) / 1000), (unsigned)((p2 - p1) / 1000),
                              (unsigned)((p3 - p2) / 1000), (unsigned)((p4 - p3) / 1000));
  return ok;
}

static void frame_cb(lv_timer_t *tm) {
  uint32_t now = lv_tick_get(); float dt = (now - S.last_tick_ms) / 1000.f; if (dt > .05f) dt = .05f; if (dt < 0) dt = 0; S.last_tick_ms = now;
  /* NOCTIS merge: another screen (a platform page) is showing: no frames, timeouts or slides until it's back */
  static bool away; bool off = paused || (scr && lv_screen_active() != scr);
  if (off) { away = true; return; }
  if (away) { away = false; S.last_touch = now; }
  if (!S.ready) return;
  if (now - S.last_sec >= 1000) { S.last_sec = now; housekeeping(); }
  step_springs(now, dt);   /* timed steps and springs */
  /* hold */
  if (pd.on && !pd.held && !pd.drag && !pd.moved && now - pd.t >= 450 && (S.m == M_IDLE || S.m == M_SLEEP || S.m == M_CLOCK || S.m == M_PAIR)) { pd.held = true; release_press(); on_gesture(NX_G_HOLD); }
  PROF_MARK(0); E.speaking = S.speaking; nx_eyes_step(&E, dt, now); PROF_MARK(1);
  /* touch layer under sheets */
  hidden(touch, S.m == M_CONTROLS || S.m == M_PICKER || S.m == M_PAIR || S.m == M_WIFI);   /* via hidden(): re-showing it each frame redrew the whole screen */
  render(dt, now); PROF_MARK(2); backlight_update(dt); PROF_MARK(3);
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
/* Frame pacing: the OS steps exactly once per display refresh, at its start (changes made here land in that same
 * frame), so motion advances in lockstep with the vsync-locked panel instead of beating against a free-running timer.
 * While nothing is being drawn the display doesn't refresh, so a light timer keeps the OS ticking to start the next
 * animation (a blink, the clock minute...). */
static void on_refr_start(lv_event_t *e) { (void)e; FRAME_CB(NULL); }
static void idle_tick(lv_timer_t *t) { if (lv_tick_elaps(S.last_tick_ms) >= 24) FRAME_CB(t); }

/* ============================================================ API */
static void spring_init(void) {
  nx_sp_init(&pageX, 0, 170, 26); nx_sp_init(&pg_in, 1, 260, 30); nx_sp_init(&sheet, 0, 150, 24); nx_sp_init(&show_t, 0, 170, 22); nx_sp_init(&show_d, 0, 170, 22); nx_sp_init(&show_s, 0, 170, 22);
  nx_sp_init(&pg_vis, 0, 200, 40); nx_sp_init(&island_a, 0, 300, 20); nx_sp_init(&abar_y, 0, 140, 20); nx_sp_init(&dawn_a, 0, 12, 7); nx_sp_init(&edge_a, 0, 90, 14);
  nx_sp_init(&vq_a, 0, 300, 30); nx_sp_init(&va_a, 0, 300, 30); nx_sp_init(&brief_a, 0, 200, 24);
}
static void build_all(void) {
  lv_obj_clean(lv_screen_active()); S.col = nx_colors_for(S.cfg.theme); S.theme = S.cfg.theme;
  build_ui(); build_controls(); build_picker(); build_wifi(); build_island_pair(); build_hello();
  lv_obj_t *sheet_objs[] = {controls}; (void)sheet_objs;
  E.colon_cy = 152 + 140 * 0.52f;
  lv_obj_set_style_bg_color(lv_screen_active(), S.col->scr, 0);
  update_texts(); ctl_refresh();
}
void nx_os_init(const nx_settings *s, const nx_hal *hal, const char *pair_code) {
  if (!S_p) { S_p = nx_big(sizeof *S_p); E_p = nx_big(sizeof *E_p); jobs = nx_big(32 * sizeof *jobs); pg_p = nx_big(3 * sizeof *pg_p); bc = nx_big(3 * sizeof *bc); }
  memset(&S, 0, sizeof S); memset(jobs, 0, 32 * sizeof *jobs); S.cfg = *s; S.cfg.sound = true; /* always on: no switch any more */ S.hal = *hal; S.fired_min = -1; S.last_min = -1; S.eye_key = NX_EYE_DAY; S.bl_cur = 60; S.bl_set = -1;
  if (pair_code) snprintf(S.pair_code, sizeof S.pair_code, "%s", pair_code);
  nx_eyes_init(&E, (uint32_t)(hal->epoch_ms() ^ 0xA5A5u) ^ hw_seed()); spring_init();
  S.col = nx_colors_for(S.cfg.theme); S.eye_col = S.col->eye[NX_EYE_DAY];
  build_all(); S.last_tick_ms = lv_tick_get(); S.last_sec = lv_tick_get(); boot_t0 = lv_tick_get(); S.ready = true; boot();
  lv_display_add_event_cb(lv_display_get_default(), on_refr_start, LV_EVENT_REFR_START, NULL);
  lv_timer_create(idle_tick, 8, NULL);
}
nx_settings *nx_os_settings(void) { return &S.cfg; }
void nx_os_settings_changed(bool alarm_changed) {
  if (!S.ready) return;
  if (alarm_changed) {
    S.fired_min = -1;
    if (!S.hal.external_alarms) nx_snooze_clear(&S.snooze);
  }
  if (S.cfg.theme != S.theme) { mode_t_ m = S.m; build_all(); S.eye_col = S.col->eye[S.eye_key]; if (m == M_CONTROLS) set_mode(M_CONTROLS); }
  ctl_refresh(); update_texts();
}
void nx_os_set_weather(bool v, float t, const char *c, float hi, float lo) { S.wx.valid = v; S.wx.t = t; S.wx.hi = hi; S.wx.lo = lo; snprintf(S.wx.cond, sizeof S.wx.cond, "%s", c ? c : ""); if (S.ready) update_texts(); }
void nx_os_set_events(const nx_event *ev, int n) { S.nev = n > 8 ? 8 : n; memcpy(S.ev, ev, sizeof(nx_event) * (size_t)S.nev); if (S.ready) update_texts(); }
void nx_os_set_room(bool v, float t, float h) { if (!S_p) return; S.room.valid = v; S.room.t = t; S.room.h = h; if (S.ready) update_texts(); }
void nx_os_set_snore(int m) { (void)m; } /* Legacy callback: room sound cannot identify snoring. */
void nx_os_set_brief_override(const nx_brief *b) { if (b) S.over = *b; else memset(&S.over, 0, sizeof S.over); }
void nx_os_set_conn(bool ble, bool wifi) { S.ble = ble; S.wifi = wifi; }
void nx_os_pair_done(void) { if (S.m == M_PAIR) { S.pair_code[0] = 0; go_rest(); } }
void nx_os_voice_result(const char *q, const char *a, const char *say) {
  if (!S.ready || S.m != M_VOICE) return;
  snprintf(S.qa_q, sizeof S.qa_q, "%s", q ? q : ""); snprintf(S.qa_a, sizeof S.qa_a, "%s", a ? a : ""); snprintf(S.qa_say, sizeof S.qa_say, "%s", (say && say[0]) ? say : (a ? a : ""));
  uint32_t tok = S.flow;
  if (S.qa_q[0]) { set_vq(S.qa_q); nx_sp_snap(&vq_a, 0); nx_sp_set(&vq_a, 1, 200, 24); }
  (void)tok; after(S.qa_q[0] ? 700 : 100, EV_VOICE_THINK, 0); after(S.qa_q[0] ? 1300 : 500, EV_VOICE_ANSWER, 0);
}
void nx_os_ai_state(nx_ai_state st) {
  if (!S.ready) return;
  ai_live = true; if (st == ai_st) return; ai_st = st;
  if (st == NX_AI_IDLE) { S.listening = false; S.speaking = false; E.speaking = false; if (S.m == M_VOICE) after(1200, EV_VOICE_END, 0); return; }
  if (S.m == M_ALARM || S.m == M_BRIEF) return;            /* never pull the alarm off the screen */
  if (S.m != M_VOICE) voice_enter();
  S.listening = st != NX_AI_SPEAKING; S.speaking = st == NX_AI_SPEAKING; E.speaking = S.speaking; S.last_touch = lv_tick_get();
}
void nx_os_ai_text(const char *role, const char *text) {
  if (!S.ready || !role || !text) return;
  if (!text[0]) { set_text(lbl_vq, ""); set_text(lbl_va, ""); nx_sp_set(&vq_a, 0, 300, 30); nx_sp_set(&va_a, 0, 300, 30); return; }
  if (!strcmp(role, "user")) {
    snprintf(S.qa_q, sizeof S.qa_q, "%s", text); set_vq(S.qa_q);
    nx_sp_snap(&vq_a, 0); nx_sp_set(&vq_a, 1, 200, 24); nx_sp_set(&va_a, 0, 300, 30);
  } else if (!strcmp(role, "assistant")) {
    snprintf(S.qa_a, sizeof S.qa_a, "%s", text); set_va(S.qa_a);
    nx_sp_set(&vq_a, 0, 900, 55); nx_sp_snap(&va_a, 0); nx_sp_set(&va_a, 1, 200, 24);
  } else {                                                  /* system / note, e.g. the activation code: hold it on screen */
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
  else if (S.m == M_VOICE) after(1700, EV_VOICE_END, 0);
}
void nx_os_stir(void) { if (S.m != M_SLEEP) return; for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], .55f, 120, 14); nx_sp_set(&E.gx, (nx_eyes_rand(&E, 0, 1) < .5f ? -6.f : 6.f), 90, 16); after(1600, EV_STIR_CLOSE, 0); }
void nx_os_force(const char *w) {
  if (!strcmp(w, "idle")) go_idle(); else if (!strcmp(w, "sleep")) { S.manual_sleep = true; go_sleep(); } else if (!strcmp(w, "clock")) go_clock(0);
  else if (!strcmp(w, "controls")) open_controls(); else if (!strcmp(w, "picker")) { open_controls(); open_picker(); } else if (!strcmp(w, "alarm")) fire_alarm();
  else if (!strcmp(w, "end_night")) { mark_awake(); go_idle(); }
  else if (!strcmp(w, "brief")) briefing(); else if (!strcmp(w, "voice")) ask(); else if (!strcmp(w, "pair")) go_pair(); else if (!strcmp(w, "wifi")) open_wifi(M_CONTROLS);
  else if (!strcmp(w, "weather")) { go_clock(1); } else if (!strcmp(w, "next")) { go_clock(2); }
  else if (!strcmp(w, "wifi_pass") && S.m == M_WIFI && wf_n > 0) wf_pick(0);   /* NOCTIS merge: screenshots */
}
const char *nx_os_mode_name(void) { return MODE_NAME[S.m]; }

/* ============================================================ NOCTIS merge: platform alarms */
void nx_os_ring(const char *label) {
  if (!S.ready) return;
  dawn_pre = 0; fire_alarm();
  set_text(lbl_alabel, label && label[0] ? label : "Alarm");
}
time_t nx_os_snooze_time(void) {
  if (!S_p || !S.ready || !S.snooze.duration_ms) return 0;
  uint32_t remaining_ms = nx_snooze_remaining_ms(&S.snooze, lv_tick_get());
  return now_epoch() + (remaining_ms + 999u) / 1000u;
}
bool nx_os_snooze_due(void) {
  return S_p && S.ready && nx_snooze_due(&S.snooze, lv_tick_get());
}
void nx_os_dawn(float p) { dawn_pre = clampf(p, 0, 1); }
void nx_os_noise(void) {
  static uint32_t last; uint32_t now = lv_tick_get();
  if (!S.ready || paused || (last && now - last < 5000)) return;
  if (S.m == M_SLEEP) {
    static int prev = -1; last = now; nx_eyes_end_beh(&E);
    switch (pick_not(3, &prev)) {
    case 0:   /* woken: eyes snap open, then cross, then back to sleep */
      eye_color(NX_EYE_DAY); eyes_to(NX_PRE_IDLE, 260, 20, 0, 0, 260, 20); nx_sp_set(&E.wide, .3f, 260, 18);
      after(J(450), EV_N_GRUMP, 0); after(J(3600), EV_N_DOZE, 0); break;
    case 1: { /* one eye peeks open, looks, and shuts again */
      int e = rnd(0, 1) < .5f; nx_sp_set(&E.cl[e], rnd(.25f, .45f), 160, 18); nx_sp_set(&E.gx, rnd(0, 1) < .5f ? -7.f : 7.f, 90, 15);
      after(J(1600), EV_N_DOZE, 0); break; }
    default:  /* groggy: half opens, mumbles, drifts off */
      for (int i = 0; i < 2; i++) nx_sp_set(&E.cl[i], rnd(.4f, .6f), 50, 13);
      after(J(700), EV_N_GROGGY, 0); after(J(2800), EV_N_DOZE, 0); break;
    }
  } else if (S.m == M_IDLE) {
    static int prev = -1; last = now; nx_eyes_end_beh(&E);
    switch (pick_not(3, &prev)) {
    case 0:   /* a fright, then a careful look around */
      nx_eyes_run(&E, NX_B_STARTLE, now); after(nx_eyes_beh_len(&E) + J(200), EV_N_CALM, 0); break;
    case 1:   /* "what was that?": notices, glances that way */
      nx_eyes_run(&E, NX_B_NOTICE, now); after(nx_eyes_beh_len(&E) + J(150), EV_N_BEH, NX_B_GLANCE); break;
    default:  /* a jump, then a suspicious squint */
      nx_eyes_run(&E, NX_B_HOP, now); after(nx_eyes_beh_len(&E) + J(100), EV_N_BEH, NX_B_SQUINT);
      if (rnd(0, 1) < .5f) toast("What was that?", NX_IC_BELL); break;
    }
  }
}
void nx_os_hello(void) {
  if (!S.ready) return;
  cancel_flows(); S.follow = false; S.page = 0; nx_sp_snap(&pageX, 0);   /* replaces the normal boot */
  set_mode(M_HELLO); h_bye = false; E.blink_mode = 0; lv_obj_set_height(h_text, 64);
  nx_pose2 p; nx_eyes_pose(&E, NX_PRE_SLEEP, &p); nx_eyes_snap(&E, &p, 1, 1);   /* asleep */
  eye_color(NX_EYE_NIGHT); S.eye_col = S.col->eye[NX_EYE_NIGHT];
  /* never the same wake-up twice: how it stirs, what it does once awake, and when */
  uint32_t t = J(900); static int wake = -1;
  switch (pick_not(3, &wake)) {
  case 0: after(t, EV_H_STIR, 0); t += J(950); after(t, EV_H_DOZE, 0); t += J(800); break;          /* stirs, briefly settles */
  case 1: after(t, EV_H_STIR, 0); t += J(1050); break;                                                /* one crisp stir, then up */
  default: after(t, EV_H_STIR, 0); t += J(800); after(t, EV_H_DOZE, 0); t += J(650);
           after(t, EV_H_STIR, 0); t += J(850); break;
  }
  after(t, EV_H_WAKE, 0); t += J(850);
  static const int BEH[] = {NX_B_LOOK, NX_B_PEEK, NX_B_GLANCE, NX_B_UP, NX_B_SQUINT, NX_B_FLY};
  static int b = -1; int n = 1 + (int)rnd(0, 1.99f);
  for (int i = 0; i < n; i++) { after(t, EV_H_BEH, BEH[pick_not(6, &b)]); t += J(1300); }   /* playful look around */
  after(t, EV_H_BEH, rnd(0, 1) < .65f ? NX_B_NOTICE : NX_B_STARTLE); t += J(850);           /* notices you right away */
  after(t, EV_H_TALK, 0);
}
void nx_os_hello_bye(void) {
  if (!S.ready) return;
  cancel_flows(); S.follow = false; set_mode(M_HELLO); h_bye = true; hidden(h_btn, true);
  eye_color(NX_EYE_DAY); eyes_to(NX_PRE_HELLO, 150, 20, 40, 0, 120, 20); nx_sp_set(&E.lidB, .42f, 220, 20); nx_sp_set(&E.lift, 5.f, 200, 18);
  lv_obj_set_height(h_text, 100);   /* three lines: there is no button under it here (it was cut after two) */
  hello_say("Good morning — I'm NOCTIS.", S.wifi ? "Double-tap my face to talk. Swipe up for alarms, sounds, and settings."
                               : "Swipe up for alarms and Wi-Fi. Once online, double-tap my face to talk.");
  after(7000, EV_H_REST, 0);
}
void nx_os_pause(bool p) {
  if (paused == p) return;
  paused = p;
  if (!p) { S.last_tick_ms = lv_tick_get(); S.last_touch = lv_tick_get(); lv_obj_invalidate(scr); }
}
void nx_os_tick_now(void) { frame_cb(NULL); }
