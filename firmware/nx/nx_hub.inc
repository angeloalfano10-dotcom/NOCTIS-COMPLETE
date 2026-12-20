/* ============================================================ NOCTIS OS — Aurora, Bento Hub, Pomodoro & Arcade
 * Included directly by nx_os.c (zero CMake/overlay changes required for both sim and ESP32-S3 builds).
 * Uses Bayer-dithered RGB565 PSRAM caches for the signature AI-gradient aesthetic at 0 ms/frame. */

#define AURORA_H 136
#define AURORA_Y (W - AURORA_H)
static uint16_t *aurora_buf;
static lv_image_dsc_t aurora_dsc;
static uint32_t aurora_key = 0xFFFFFFFFu;
static lv_obj_t *aurora_img[6]; /* controls, cards, hub, pomo, invaders, snake */

/* Dual-tone Bayer-dithered bottom aurora glow (inspired by the Talking to AI animation) */
static void aurora_render(lv_color_t c1, lv_color_t c2, float intensity) {
  int q = (int)(clampf(intensity, 0.f, 1.5f) * 32.f);
  uint32_t key = (((uint32_t)c1.red >> 3) << 25) ^ (((uint32_t)c1.green >> 3) << 20) ^ (((uint32_t)c1.blue >> 3) << 15)
               ^ (((uint32_t)c2.red >> 3) << 10) ^ (((uint32_t)c2.green >> 3) << 5) ^ ((uint32_t)c2.blue >> 3)
               ^ ((uint32_t)q * 2654435761u);
  if (key == aurora_key && aurora_buf) return;
  if (!aurora_buf) {
    aurora_buf = nx_big((size_t)W * AURORA_H * 2);
    if (!aurora_buf) return;
    aurora_dsc.header.magic = LV_IMAGE_HEADER_MAGIC;
    aurora_dsc.header.cf = LV_COLOR_FORMAT_RGB565;
    aurora_dsc.header.w = W;
    aurora_dsc.header.h = AURORA_H;
    aurora_dsc.header.stride = W * 2;
    aurora_dsc.data_size = W * AURORA_H * 2;
    aurora_dsc.data = (const uint8_t *)aurora_buf;
  }
  aurora_key = key;
  for (int y = 0; y < AURORA_H; y++) {
    float ny = (float)y / (float)(AURORA_H - 1);          /* 0 top -> 1 bottom */
    float dy = 1.f - ny;
    float vert = ny * ny * ny;                           /* silky smoothstep cubic falloff into pure #000000 */
    const uint8_t *bay = BAYER8[y & 7];
    uint16_t *row = aurora_buf + y * W;
    for (int x = 0; x < W; x++) {
      float dx1 = ((float)x - 154.f) / 280.f;
      float dx2 = ((float)x - 326.f) / 280.f;
      float d1 = dx1 * dx1 + dy * dy * 1.15f;
      float d2 = dx2 * dx2 + dy * dy * 1.15f;
      float f1 = d1 < 1.f ? (1.f - d1) : 0.f;
      float f2 = d2 < 1.f ? (1.f - d2) : 0.f;
      f1 = f1 * f1 * vert * intensity;
      f2 = f2 * f2 * vert * intensity;
      float lum = f1 + f2;
      if (lum < 0.03f) { row[x] = 0; continue; }         /* zero speckle noise in pure OLED black zone! */
      float dith_amp = lum < 0.14f ? (lum - 0.03f) / 0.11f : 1.f;
      int32_t r = (int32_t)((c1.red * f1 + c2.red * f2) * 256.f);
      int32_t g = (int32_t)((c1.green * f1 + c2.green * f2) * 256.f);
      int32_t b = (int32_t)((c1.blue * f1 + c2.blue * f2) * 256.f);
      if (r > 65280) r = 65280;
      if (g > 65280) g = 65280;
      if (b > 65280) b = 65280;
      int32_t t = (int32_t)(bay[x & 7] * dith_amp);
      int32_t r5 = (r + t * 32) >> 11, g6 = (g + t * 16) >> 10, b5 = (b + t * 32) >> 11;
      if (r5 > 31) r5 = 31;
      if (g6 > 63) g6 = 63;
      if (b5 > 31) b5 = 31;
      row[x] = (uint16_t)((r5 << 11) | (g6 << 5) | b5);
    }
  }
  lv_image_cache_drop(&aurora_dsc);
  for (int i = 0; i < 6; i++) {
    if (aurora_img[i]) {
      lv_image_set_src(aurora_img[i], &aurora_dsc);
      if (!lv_obj_has_flag(aurora_img[i], LV_OBJ_FLAG_HIDDEN)) lv_obj_invalidate(aurora_img[i]);
    }
  }
}

static lv_obj_t *attach_aurora(lv_obj_t *parent, int slot) {
  lv_obj_t *im = lv_image_create(parent);
  lv_obj_remove_flag(im, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_size(im, W, AURORA_H);
  lv_obj_set_pos(im, 0, AURORA_Y);
  if (aurora_buf) lv_image_set_src(im, &aurora_dsc);
  aurora_img[slot] = im;
  return im;
}

static void sync_sheet_aurora(void) {
  const nx_colors *k = S.col;
  if (S.night_red) { aurora_render(k->aurora_a, k->aurora_b, 0.55f); return; }
  switch (S.m) {
    case M_CONTROLS: aurora_render(k->aurora_a, k->aurora_b, 0.58f); break;
    case M_CARDS:    aurora_render(k->amber, k->aurora_b, 0.48f); break;
    case M_HUB:      aurora_render(k->aurora_b, k->aurora_a, 0.62f); break;
    case M_POMO:
      if (pomo_phase == 0) aurora_render(k->coral, k->aurora_b, 0.68f);
      else if (pomo_phase == 1) aurora_render(k->edge_listen, k->teal, 0.66f);
      else aurora_render(k->indigo, k->aurora_b, 0.68f);
      break;
    case M_INVADERS: aurora_render(lv_color_hex(0x1D5CE0), lv_color_hex(0x7A3EE8), 0.52f); break;
    case M_SNAKE:    aurora_render(lv_color_hex(0x149E7A), lv_color_hex(0x1D6CE0), 0.50f); break;
    default: break;
  }
}

/* ============================================================ Pomodoro Timer (runs in background across whole OS) */
static int pomo_focus_min = 25, pomo_break_min = 5;
static int pomo_phase;            /* 0=Focus, 1=Short Break, 2=Long Break */
static int pomo_cycle;            /* completed focus sprints 0..4 */
static bool pomo_running;
static uint32_t pomo_total_ms = 25u * 60u * 1000u;
static uint32_t pomo_rem_ms = 25u * 60u * 1000u;
static uint32_t pomo_last_ms;

static lv_obj_t *pomo_arc, *pomo_phase_lbl, *pomo_time_lbl, *pomo_sub_lbl;
static lv_obj_t *pomo_dot[4], *pomo_pre[3], *pomo_pre_lbl[3], *pomo_btn_main, *pomo_btn_main_lbl;
static lv_obj_t *pomo_btn_reset, *pomo_btn_skip;
static nx_icon ic_pomo_back;

static int pomo_phase_minutes(int ph) {
  if (ph == 0) return pomo_focus_min;
  if (ph == 1) return pomo_break_min;
  return 15;
}
static lv_color_t pomo_accent(void) {
  const nx_colors *k = S.col;
  if (pomo_phase == 0) return k->coral;
  if (pomo_phase == 1) return k->teal;
  return k->indigo;
}
static uint32_t pomo_last_draw_s = 0xFFFFFFFFu;
static void pomo_set_phase(int ph, bool start) {
  pomo_phase = ph;
  int m = pomo_phase_minutes(ph);
  pomo_total_ms = (uint32_t)m * 60u * 1000u;
  pomo_rem_ms = pomo_total_ms;
  pomo_running = start;
  pomo_last_ms = lv_tick_get();
  pomo_last_draw_s = 0xFFFFFFFFu;
}
static void pomo_fmt_short(char *out, size_t n, uint32_t ms) {
  uint32_t s = (ms + 999u) / 1000u;
  snprintf(out, n, "%02u:%02u", (unsigned)(s / 60u), (unsigned)(s % 60u));
}
static void hub_refresh(void);
static void pomo_refresh(void) {
  if (!pomo_root) return;
  const nx_colors *k = S.col;
  lv_color_t acc = pomo_accent();
  char tb[16]; pomo_fmt_short(tb, sizeof tb, pomo_rem_ms);
  set_text(pomo_time_lbl, tb);
  apply_text_color(pomo_time_lbl, k->fg);
  set_text(pomo_phase_lbl, pomo_phase == 0 ? "FOCUS" : (pomo_phase == 1 ? "SHORT BREAK" : "LONG BREAK"));
  apply_text_color(pomo_phase_lbl, acc);
  char sb[32]; snprintf(sb, sizeof sb, "Round %d of 4", (pomo_cycle % 4) + 1);
  set_text(pomo_sub_lbl, sb);
  int pct = pomo_total_ms ? (int)((pomo_total_ms - pomo_rem_ms) * 1000u / pomo_total_ms) : 0;
  if ((pomo_running || pomo_rem_ms < pomo_total_ms) && pct < 18) pct = 18; /* always show crisp starting dot/arc */
  if (pct < 0) pct = 0; if (pct > 1000) pct = 1000;
  lv_arc_set_value(pomo_arc, pct);
  lv_obj_set_style_arc_color(pomo_arc, acc, LV_PART_INDICATOR);
  lv_obj_set_style_arc_color(pomo_arc, k->surface2, LV_PART_MAIN);
  for (int i = 0; i < 4; i++) {
    bool filled = i < (pomo_cycle % 4) || (pomo_phase == 0 && i == (pomo_cycle % 4) && pomo_running);
    apply_bg_color(pomo_dot[i], filled ? acc : k->dot_off);
  }
  static const int FPRE[3] = {15, 25, 45};
  static const int BPRE[3] = {5, 10, 15};
  const int *P = (pomo_phase == 0) ? FPRE : BPRE;
  int cur = pomo_phase_minutes(pomo_phase);
  for (int i = 0; i < 3; i++) {
    char pb[16]; snprintf(pb, sizeof pb, "%dm", P[i]); set_text(pomo_pre_lbl[i], pb);
    bool sel = (cur == P[i]);
    apply_bg_color(pomo_pre[i], sel ? nx_mix(k->tile, acc, 0.28f) : k->tile);
    apply_border_color(pomo_pre[i], sel ? acc : k->border);
    apply_text_color(pomo_pre_lbl[i], sel ? acc : k->fg2);
  }
  set_text(pomo_btn_main_lbl, pomo_running ? "Pause" : (pomo_rem_ms < pomo_total_ms ? "Resume" : "Start"));
  apply_bg_color(pomo_btn_main, pomo_running ? lv_color_hex(0x161220) : acc);
  apply_border_color(pomo_btn_main, acc);
  apply_text_color(pomo_btn_main_lbl, pomo_running ? k->fg : k->acc_ink);
  if (S.m == M_POMO) sync_sheet_aurora();
}
static void pomo_tick(uint32_t now) {
  if (!pomo_running) { pomo_last_ms = now; return; }
  uint32_t el = now - pomo_last_ms;
  pomo_last_ms = now;
  if (el > 5000u) el = 5000u;
  if (el < pomo_rem_ms) {
    pomo_rem_ms -= el;
  } else {
    haptic(60);
    if (S.hal.tick_sound) S.hal.tick_sound();
    if (pomo_phase == 0) {
      pomo_cycle++;
      bool long_b = (pomo_cycle % 4) == 0;
      pomo_set_phase(long_b ? 2 : 1, false);
      toast(long_b ? "Focus done! Long break" : "Focus done! Take a break", NX_IC_TIMER);
    } else {
      pomo_set_phase(0, false);
      toast("Break over! Ready to focus", NX_IC_TIMER);
    }
    if (S.m == M_POMO) pomo_refresh();
    if (S.m == M_HUB) hub_refresh();
    if (S.m == M_CONTROLS) ctl_refresh();
    return;
  }
  uint32_t sec = (pomo_rem_ms + 999u) / 1000u;
  if (sec != pomo_last_draw_s) {
    pomo_last_draw_s = sec;
    if (S.m == M_POMO) pomo_refresh();
    if (S.m == M_HUB) hub_refresh();
    if (S.m == M_CONTROLS) ctl_refresh();
  }
}

static void on_pomo(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  S.last_touch = lv_tick_get();
  if (swiped && id != 0) return;
  tick_snd(); haptic(14);
  if (id == 0) { open_hub(); return; }
  if (id == 1) { /* Start / Pause */
    pomo_running = !pomo_running;
    pomo_last_ms = lv_tick_get();
    pomo_last_draw_s = 0xFFFFFFFFu;
    pomo_refresh();
  } else if (id == 2) { /* Reset */
    pomo_set_phase(pomo_phase, false);
    pomo_refresh();
  } else if (id == 3) { /* Skip */
    if (pomo_phase == 0) pomo_set_phase(((pomo_cycle + 1) % 4) == 0 ? 2 : 1, false);
    else pomo_set_phase(0, false);
    pomo_refresh();
  } else if (id >= 10 && id < 13) {
    static const int FPRE[3] = {15, 25, 45};
    static const int BPRE[3] = {5, 10, 15};
    int val = (pomo_phase == 0) ? FPRE[id - 10] : BPRE[id - 10];
    if (pomo_phase == 0) pomo_focus_min = val; else pomo_break_min = val;
    pomo_set_phase(pomo_phase, false);
    pomo_refresh();
  }
}

static void build_pomo(void) {
  const nx_colors *k = S.col;
  pomo_root = mk(scr); lv_obj_set_size(pomo_root, W, W);
  lv_obj_set_style_bg_color(pomo_root, k->scr, 0); lv_obj_set_style_bg_opa(pomo_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(pomo_root, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(pomo_root, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(pomo_root, 3);

  lv_obj_t *back = lv_obj_create(pomo_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 56); lv_obj_set_pos(back, 10, 8);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(back, on_pomo, LV_EVENT_CLICKED, (void *)(intptr_t)0);
  nx_icon_create(&ic_pomo_back, back, NX_IC_ARROW_L, 26); lv_obj_set_pos(ic_pomo_back.root, 15, 15);
  nx_icon_color(&ic_pomo_back, k->fg2, k->scr);

  lv_obj_t *title = mklabel(pomo_root, NX_W_SEMIBOLD, 20, k->fg);
  lv_label_set_text(title, "Pomodoro"); place(title, 0, W, 36);
  for (int i = 0; i < 4; i++) {
    pomo_dot[i] = mk(pomo_root); lv_obj_set_size(pomo_dot[i], 7, 7); lv_obj_set_pos(pomo_dot[i], 412 + i * 13, 33);
    lv_obj_set_style_radius(pomo_dot[i], LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(pomo_dot[i], LV_OPA_COVER, 0);
  }

  pomo_arc = lv_arc_create(pomo_root);
  lv_obj_set_size(pomo_arc, 232, 232); lv_obj_set_pos(pomo_arc, (W - 232) / 2, 72);
  lv_arc_set_rotation(pomo_arc, 270); lv_arc_set_bg_angles(pomo_arc, 0, 360);
  lv_arc_set_range(pomo_arc, 0, 1000); lv_arc_set_value(pomo_arc, 0);
  lv_obj_remove_style(pomo_arc, NULL, LV_PART_KNOB);
  lv_obj_remove_flag(pomo_arc, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_style_arc_width(pomo_arc, 12, LV_PART_MAIN);
  lv_obj_set_style_arc_width(pomo_arc, 12, LV_PART_INDICATOR);
  lv_obj_set_style_arc_rounded(pomo_arc, true, LV_PART_INDICATOR);

  pomo_phase_lbl = mklabel(pomo_root, NX_W_SEMIBOLD, 13, k->coral);
  lv_obj_set_style_text_letter_space(pomo_phase_lbl, 2, 0);
  place(pomo_phase_lbl, 120, 240, 152);
  pomo_time_lbl = mklabel(pomo_root, NX_W_SEMIBOLD, 54, k->fg);
  place(pomo_time_lbl, 120, 240, 192);
  pomo_sub_lbl = mklabel(pomo_root, NX_W_MEDIUM, 14, k->fg2);
  place(pomo_sub_lbl, 120, 240, 232);

  for (int i = 0; i < 3; i++) {
    lv_obj_t *p = pomo_pre[i] = lv_obj_create(pomo_root); lv_obj_remove_style_all(p);
    lv_obj_set_size(p, 84, 38); lv_obj_set_pos(p, 102 + i * 96, 326);
    tile_style(p, 19); lv_obj_add_flag(p, LV_OBJ_FLAG_EVENT_BUBBLE);
    lv_obj_add_event_cb(p, on_pomo, LV_EVENT_CLICKED, (void *)(intptr_t)(10 + i));
    pomo_pre_lbl[i] = mklabel(p, NX_W_SEMIBOLD, 14, k->fg2);
    place(pomo_pre_lbl[i], 0, 84, 19);
  }

  pomo_btn_reset = lv_obj_create(pomo_root); lv_obj_remove_style_all(pomo_btn_reset);
  lv_obj_set_size(pomo_btn_reset, 108, 56); lv_obj_set_pos(pomo_btn_reset, 32, 392);
  tile_style(pomo_btn_reset, 28); lv_obj_add_flag(pomo_btn_reset, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(pomo_btn_reset, on_pomo, LV_EVENT_CLICKED, (void *)(intptr_t)2);
  lv_obj_t *rl = mklabel(pomo_btn_reset, NX_W_SEMIBOLD, 16, k->fg2); lv_label_set_text(rl, "Reset"); place(rl, 0, 108, 28);

  pomo_btn_main = lv_obj_create(pomo_root); lv_obj_remove_style_all(pomo_btn_main);
  lv_obj_set_size(pomo_btn_main, 176, 56); lv_obj_set_pos(pomo_btn_main, 152, 392);
  lv_obj_set_style_radius(pomo_btn_main, 28, 0); lv_obj_set_style_bg_opa(pomo_btn_main, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(pomo_btn_main, 2, 0);
  lv_obj_add_flag(pomo_btn_main, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(pomo_btn_main, on_pomo, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  pomo_btn_main_lbl = mklabel(pomo_btn_main, NX_W_SEMIBOLD, 18, k->acc_ink); place(pomo_btn_main_lbl, 0, 176, 28);

  pomo_btn_skip = lv_obj_create(pomo_root); lv_obj_remove_style_all(pomo_btn_skip);
  lv_obj_set_size(pomo_btn_skip, 108, 56); lv_obj_set_pos(pomo_btn_skip, 340, 392);
  tile_style(pomo_btn_skip, 28); lv_obj_add_flag(pomo_btn_skip, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(pomo_btn_skip, on_pomo, LV_EVENT_CLICKED, (void *)(intptr_t)3);
  lv_obj_t *sl = mklabel(pomo_btn_skip, NX_W_SEMIBOLD, 16, k->fg2); lv_label_set_text(sl, "Skip"); place(sl, 0, 108, 28);

  hidden(pomo_root, true);
}

/* ============================================================ Space Invaders (cheeky aurora arcade!) */
#define INV_ROWS 3
#define INV_COLS 6
#define INV_MAX_BUL 5
#define INV_MAX_EBUL 3
#define INV_SHIP_Y 378
#define INV_SHIP_W 42
#define INV_SHIP_H 14
#define INV_AW 36
#define INV_AH 22

static lv_obj_t *inv_score_lbl, *inv_best_lbl, *inv_wave_lbl, *inv_life[3];
static lv_obj_t *inv_alien_obj[INV_ROWS * INV_COLS], *inv_ship, *inv_ship_nose;
static lv_obj_t *inv_bul_obj[INV_MAX_BUL], *inv_ebul_obj[INV_MAX_EBUL];
static lv_obj_t *inv_over, *inv_over_score, *inv_over_btn;
static nx_icon ic_inv_back;

static bool inv_alive[INV_ROWS * INV_COLS];
static float inv_ax, inv_ay;
static int inv_dir = 1;
static int inv_score, inv_best, inv_wave = 1, inv_lives = 3;
static bool inv_over_flag;
static float inv_ship_x = 240.f;
static struct { bool on; float x, y; } inv_bul[INV_MAX_BUL], inv_ebul[INV_MAX_EBUL];
static uint32_t inv_next_step, inv_last_step_ms, inv_next_fire, inv_next_efire;
static int inv_move_dir; /* -1 left pad, 1 right pad, 0 idle */

static void inv_reset_wave(bool full) {
  if (full) { inv_score = 0; inv_wave = 1; inv_lives = 3; inv_over_flag = false; inv_ship_x = 240.f; }
  for (int i = 0; i < INV_ROWS * INV_COLS; i++) inv_alive[i] = true;
  for (int i = 0; i < INV_MAX_BUL; i++) inv_bul[i].on = false;
  for (int i = 0; i < INV_MAX_EBUL; i++) inv_ebul[i].on = false;
  inv_ax = 67.f; inv_ay = 84.f + (inv_wave - 1) * 10.f; if (inv_ay > 130.f) inv_ay = 130.f; /* exact center */
  inv_dir = 1;
  uint32_t now = lv_tick_get();
  inv_next_step = now + 33;
  inv_last_step_ms = now;
  inv_next_fire = now + 260;
  inv_next_efire = now + 1100;
  hidden(inv_over, true);
}
static void inv_sync_hud(void) {
  char b[24];
  snprintf(b, sizeof b, "%d", inv_score); set_text(inv_score_lbl, b);
  snprintf(b, sizeof b, "BEST %d", inv_best); set_text(inv_best_lbl, b);
  snprintf(b, sizeof b, "W%d", inv_wave); set_text(inv_wave_lbl, b);
  for (int i = 0; i < 3; i++) apply_bg_color(inv_life[i], i < inv_lives ? S.col->teal : S.col->dot_off);
}
static void inv_draw_objs(void) {
  for (int r = 0; r < INV_ROWS; r++) {
    for (int c = 0; c < INV_COLS; c++) {
      int idx = r * INV_COLS + c;
      hidden(inv_alien_obj[idx], !inv_alive[idx]);
      if (inv_alive[idx]) pos_if(inv_alien_obj[idx], (int)(inv_ax + c * 62), (int)(inv_ay + r * 44));
    }
  }
  pos_if(inv_ship, (int)(inv_ship_x - INV_SHIP_W / 2), INV_SHIP_Y);
  pos_if(inv_ship_nose, (int)(inv_ship_x - 4), INV_SHIP_Y - 8);
  for (int i = 0; i < INV_MAX_BUL; i++) {
    hidden(inv_bul_obj[i], !inv_bul[i].on);
    if (inv_bul[i].on) pos_if(inv_bul_obj[i], (int)(inv_bul[i].x - 2), (int)inv_bul[i].y);
  }
  for (int i = 0; i < INV_MAX_EBUL; i++) {
    hidden(inv_ebul_obj[i], !inv_ebul[i].on);
    if (inv_ebul[i].on) pos_if(inv_ebul_obj[i], (int)(inv_ebul[i].x - 3), (int)inv_ebul[i].y);
  }
  inv_sync_hud();
}
static void inv_step(uint32_t now) {
  if (S.m != M_INVADERS || inv_over_flag || (int32_t)(now - inv_next_step) < 0) return;
  float dt_s = clampf((float)(now - inv_last_step_ms) / 1000.f, 0.016f, 0.06f);
  inv_last_step_ms = now;
  float kdt = dt_s * 30.f;   /* dt-scaled for zero hitching across variable refresh rates */
  inv_next_step = now + 16u; /* silky 55+ fps! */
  S.last_touch = now;

  if (inv_move_dir != 0) {
    inv_ship_x = clampf(inv_ship_x + inv_move_dir * 8.5f * kdt, 36.f, W - 36.f);
  }
  /* Auto-fire plasma bolt */
  if ((int32_t)(now - inv_next_fire) >= 0) {
    for (int i = 0; i < INV_MAX_BUL; i++) {
      if (!inv_bul[i].on) {
        inv_bul[i].on = true; inv_bul[i].x = inv_ship_x; inv_bul[i].y = INV_SHIP_Y - 12;
        inv_next_fire = now + 310u;
        break;
      }
    }
  }
  /* Count alive aliens & move formation */
  int alive_n = 0; float min_x = 999, max_x = -1, max_y = 0;
  for (int r = 0; r < INV_ROWS; r++) for (int c = 0; c < INV_COLS; c++) {
    int idx = r * INV_COLS + c;
    if (!inv_alive[idx]) continue;
    alive_n++;
    float ax = inv_ax + c * 62, ay = inv_ay + r * 44;
    if (ax < min_x) min_x = ax;
    if (ax + INV_AW > max_x) max_x = ax + INV_AW;
    if (ay + INV_AH > max_y) max_y = ay + INV_AH;
  }
  if (alive_n == 0) {
    inv_wave++;
    inv_score += 50;
    if (inv_score > inv_best) inv_best = inv_score;
    inv_reset_wave(false);
    char wb[24]; snprintf(wb, sizeof wb, "Wave %d!", inv_wave);
    toast(wb, NX_IC_GAME);
    inv_draw_objs();
    return;
  }
  float spd = (0.95f + (18 - alive_n) * 0.14f + (inv_wave - 1) * 0.3f) * kdt * (float)inv_dir;
  inv_ax += spd;
  if (max_x + spd >= W - 20 || min_x + spd <= 20) {
    inv_dir = -inv_dir;
    inv_ay += 14.f;
  }
  if (max_y >= INV_SHIP_Y - 10) {
    inv_over_flag = true;
    char sb[40]; snprintf(sb, sizeof sb, "Score %d  ·  Best %d", inv_score, inv_best);
    set_text(inv_over_score, sb);
    hidden(inv_over, false); lv_obj_move_foreground(inv_over);
    inv_draw_objs();
    return;
  }
  /* Enemy fire */
  if ((int32_t)(now - inv_next_efire) >= 0) {
    for (int i = 0; i < INV_MAX_EBUL; i++) {
      if (!inv_ebul[i].on) {
        int pick = (int)rnd(0, INV_ROWS * INV_COLS - 0.01f);
        for (int tries = 0; tries < 18; tries++) {
          int idx = (pick + tries) % (INV_ROWS * INV_COLS);
          if (inv_alive[idx]) {
            int r = idx / INV_COLS, c = idx % INV_COLS;
            inv_ebul[i].on = true;
            inv_ebul[i].x = inv_ax + c * 62 + INV_AW * 0.5f;
            inv_ebul[i].y = inv_ay + r * 44 + INV_AH;
            break;
          }
        }
        inv_next_efire = now + (uint32_t)(950 - (inv_wave > 4 ? 320 : inv_wave * 70));
        break;
      }
    }
  }
  /* Move player bullets & collisions */
  for (int i = 0; i < INV_MAX_BUL; i++) {
    if (!inv_bul[i].on) continue;
    inv_bul[i].y -= 13.f * kdt;
    if (inv_bul[i].y < 52.f) { inv_bul[i].on = false; continue; }
    for (int r = 0; r < INV_ROWS; r++) for (int c = 0; c < INV_COLS; c++) {
      int idx = r * INV_COLS + c;
      if (!inv_alive[idx]) continue;
      float ax = inv_ax + c * 62, ay = inv_ay + r * 44;
      if (inv_bul[i].x >= ax - 3 && inv_bul[i].x <= ax + INV_AW + 3 &&
          inv_bul[i].y >= ay && inv_bul[i].y <= ay + INV_AH) {
        inv_alive[idx] = false;
        inv_bul[i].on = false;
        inv_score += (INV_ROWS - r) * 10;
        if (inv_score > inv_best) inv_best = inv_score;
        haptic(8);
        goto next_b;
      }
    }
    next_b:;
  }
  /* Move enemy bullets & player hit */
  for (int i = 0; i < INV_MAX_EBUL; i++) {
    if (!inv_ebul[i].on) continue;
    inv_ebul[i].y += (6.2f + inv_wave * 0.5f) * kdt;
    if (inv_ebul[i].y > 410.f) { inv_ebul[i].on = false; continue; }
    if (fabsf(inv_ebul[i].x - inv_ship_x) <= INV_SHIP_W * 0.5f + 2 &&
        inv_ebul[i].y >= INV_SHIP_Y - 6 && inv_ebul[i].y <= INV_SHIP_Y + INV_SHIP_H) {
      inv_ebul[i].on = false;
      inv_lives--;
      haptic(40);
      if (inv_lives <= 0) {
        inv_over_flag = true;
        char sb[40]; snprintf(sb, sizeof sb, "Score %d  ·  Best %d", inv_score, inv_best);
        set_text(inv_over_score, sb);
        hidden(inv_over, false); lv_obj_move_foreground(inv_over);
      }
    }
  }
  inv_draw_objs();
}
static void on_inv_touch(lv_event_t *e) {
  lv_event_code_t c = lv_event_get_code(e);
  lv_indev_t *in = lv_indev_active(); if (!in) return;
  lv_point_t p; lv_indev_get_point(in, &p);
  S.last_touch = lv_tick_get();
  if ((c == LV_EVENT_PRESSED || c == LV_EVENT_PRESSING) && p.y >= 54 && p.y <= 410) {
    inv_ship_x = clampf((float)p.x, 36.f, W - 36.f);
  }
}
static void on_inv_btn(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  lv_event_code_t c = lv_event_get_code(e);
  S.last_touch = lv_tick_get();
  if (id == 0 && c == LV_EVENT_CLICKED) { tick_snd(); open_hub(); }
  else if (id == 1 && c == LV_EVENT_CLICKED) { tick_snd(); inv_reset_wave(true); inv_draw_objs(); }
  else if (id == 2 || id == 3) {
    if (c == LV_EVENT_PRESSED || c == LV_EVENT_PRESSING) inv_move_dir = (id == 2) ? -1 : 1;
    else if (c == LV_EVENT_RELEASED || c == LV_EVENT_PRESS_LOST) inv_move_dir = 0;
  }
}
static void build_invaders(void) {
  const nx_colors *k = S.col;
  inv_root = mk(scr); lv_obj_set_size(inv_root, W, W);
  lv_obj_set_style_bg_color(inv_root, k->scr, 0); lv_obj_set_style_bg_opa(inv_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(inv_root, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(inv_root, on_inv_touch, LV_EVENT_ALL, NULL);
  attach_aurora(inv_root, 4);

  lv_obj_t *back = lv_obj_create(inv_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 52); lv_obj_set_pos(back, 8, 4);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(back, on_inv_btn, LV_EVENT_CLICKED, (void *)(intptr_t)0);
  nx_icon_create(&ic_inv_back, back, NX_IC_ARROW_L, 24); lv_obj_set_pos(ic_inv_back.root, 14, 14);
  nx_icon_color(&ic_inv_back, k->fg2, k->scr);

  inv_score_lbl = mklabel(inv_root, NX_W_SEMIBOLD, 22, k->fg);
  lv_obj_set_style_text_align(inv_score_lbl, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(inv_score_lbl, 90, 28); lv_obj_set_pos(inv_score_lbl, 66, 17);
  inv_wave_lbl = mklabel(inv_root, NX_W_SEMIBOLD, 14, k->indigo); place(inv_wave_lbl, 162, 70, 30);
  for (int i = 0; i < 3; i++) {
    inv_life[i] = mk(inv_root); lv_obj_set_size(inv_life[i], 10, 10); lv_obj_set_pos(inv_life[i], 246 + i * 16, 25);
    lv_obj_set_style_radius(inv_life[i], LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(inv_life[i], LV_OPA_COVER, 0);
  }
  inv_best_lbl = mklabel(inv_root, NX_W_SEMIBOLD, 13, k->fg2);
  lv_obj_set_style_text_align(inv_best_lbl, LV_TEXT_ALIGN_RIGHT, 0);
  lv_obj_set_size(inv_best_lbl, 100, 20); lv_obj_set_pos(inv_best_lbl, 360, 21);

  static const uint32_t RCOL[3] = {0xFF7A70, 0x9C7CFF, 0x45C8FF};
  for (int r = 0; r < INV_ROWS; r++) for (int c = 0; c < INV_COLS; c++) {
    lv_obj_t *a = inv_alien_obj[r * INV_COLS + c] = mk(inv_root);
    lv_obj_set_size(a, INV_AW, INV_AH); lv_obj_set_style_radius(a, 7, 0);
    lv_obj_set_style_bg_color(a, lv_color_hex(RCOL[r]), 0); lv_obj_set_style_bg_opa(a, LV_OPA_COVER, 0);
    for (int e = 0; e < 2; e++) {
      lv_obj_t *eye = mk(a); lv_obj_set_size(eye, 5, 5); lv_obj_set_pos(eye, 9 + e * 13, 6);
      lv_obj_set_style_radius(eye, 2, 0); lv_obj_set_style_bg_color(eye, lv_color_hex(0x090910), 0);
      lv_obj_set_style_bg_opa(eye, LV_OPA_COVER, 0);
    }
  }
  inv_ship_nose = mk(inv_root); lv_obj_set_size(inv_ship_nose, 8, 12); lv_obj_set_style_radius(inv_ship_nose, 4, 0);
  lv_obj_set_style_bg_color(inv_ship_nose, lv_color_hex(0x6CE5FF), 0); lv_obj_set_style_bg_opa(inv_ship_nose, LV_OPA_COVER, 0);
  inv_ship = mk(inv_root); lv_obj_set_size(inv_ship, INV_SHIP_W, INV_SHIP_H); lv_obj_set_style_radius(inv_ship, 7, 0);
  lv_obj_set_style_bg_color(inv_ship, k->fg, 0); lv_obj_set_style_bg_opa(inv_ship, LV_OPA_COVER, 0);

  for (int i = 0; i < INV_MAX_BUL; i++) {
    inv_bul_obj[i] = mk(inv_root); lv_obj_set_size(inv_bul_obj[i], 4, 14); lv_obj_set_style_radius(inv_bul_obj[i], 2, 0);
    lv_obj_set_style_bg_color(inv_bul_obj[i], lv_color_hex(0x6CE5FF), 0); lv_obj_set_style_bg_opa(inv_bul_obj[i], LV_OPA_COVER, 0);
    hidden(inv_bul_obj[i], true);
  }
  for (int i = 0; i < INV_MAX_EBUL; i++) {
    inv_ebul_obj[i] = mk(inv_root); lv_obj_set_size(inv_ebul_obj[i], 6, 12); lv_obj_set_style_radius(inv_ebul_obj[i], 3, 0);
    lv_obj_set_style_bg_color(inv_ebul_obj[i], k->amber, 0); lv_obj_set_style_bg_opa(inv_ebul_obj[i], LV_OPA_COVER, 0);
    hidden(inv_ebul_obj[i], true);
  }

  /* Bottom crisp L / R touch pads + hint */
  for (int i = 0; i < 2; i++) {
    lv_obj_t *pad = lv_obj_create(inv_root); lv_obj_remove_style_all(pad);
    lv_obj_set_size(pad, 132, 48); lv_obj_set_pos(pad, i ? 324 : 24, 418);
    tile_style(pad, 24);
    lv_obj_add_event_cb(pad, on_inv_btn, LV_EVENT_ALL, (void *)(intptr_t)(2 + i));
    lv_obj_t *pl = mklabel(pad, NX_W_SEMIBOLD, 18, k->fg2); lv_label_set_text(pl, i ? ">" : "<"); place(pl, 0, 132, 24);
  }
  lv_obj_t *hint = mklabel(inv_root, NX_W_MEDIUM, 13, k->fg2);
  lv_label_set_text(hint, "Drag to fly"); place(hint, 160, 160, 442);

  inv_over = mk(inv_root); lv_obj_set_size(inv_over, 320, 194); lv_obj_set_pos(inv_over, 80, 142);
  lv_obj_set_style_radius(inv_over, 28, 0); lv_obj_set_style_bg_color(inv_over, k->surface2, 0);
  lv_obj_set_style_bg_opa(inv_over, LV_OPA_COVER, 0); lv_obj_set_style_border_width(inv_over, 1, 0);
  lv_obj_set_style_border_color(inv_over, k->indigo, 0);
  lv_obj_t *ot = mklabel(inv_over, NX_W_SEMIBOLD, 28, k->fg); lv_label_set_text(ot, "Game Over"); place(ot, 0, 320, 48);
  inv_over_score = mklabel(inv_over, NX_W_MEDIUM, 16, k->fg2); place(inv_over_score, 0, 320, 88);
  inv_over_btn = lv_obj_create(inv_over); lv_obj_remove_style_all(inv_over_btn);
  lv_obj_set_size(inv_over_btn, 220, 50); lv_obj_set_pos(inv_over_btn, 50, 120);
  lv_obj_set_style_radius(inv_over_btn, 25, 0); lv_obj_set_style_bg_color(inv_over_btn, k->edge_listen, 0);
  lv_obj_set_style_bg_opa(inv_over_btn, LV_OPA_COVER, 0); lv_obj_add_flag(inv_over_btn, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(inv_over_btn, on_inv_btn, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  lv_obj_t *obl = mklabel(inv_over_btn, NX_W_SEMIBOLD, 16, k->acc_ink); lv_label_set_text(obl, "Play again"); place(obl, 0, 220, 25);
  hidden(inv_over, true);
  hidden(inv_root, true);
}

/* ============================================================ Snake (cheeky neon emerald/teal NOCTIS snake!) */
#define SNK_COLS 18
#define SNK_ROWS 15
#define SNK_CELL 24
#define SNK_OX 24
#define SNK_OY 66
#define SNK_MAX 64

static lv_obj_t *snk_board, *snk_score_lbl, *snk_best_lbl;
static lv_obj_t *snk_seg_obj[SNK_MAX], *snk_head_eye[2], *snk_food_obj;
static lv_obj_t *snk_over, *snk_over_score;
static nx_icon ic_snk_back;

static struct { int x, y; } snk_body[SNK_MAX], snk_food;
static int snk_len = 4, snk_dx = 1, snk_dy = 0, snk_ndx = 1, snk_ndy = 0;
static int snk_score, snk_best;
static bool snk_over_flag;
static uint32_t snk_next_step;
static struct { bool on; int x, y; } snk_pd;

static void snk_spawn_food(void) {
  for (int tries = 0; tries < 100; tries++) {
    int fx = (int)rnd(0, SNK_COLS - 0.01f), fy = (int)rnd(0, SNK_ROWS - 0.01f);
    bool hit = false;
    for (int i = 0; i < snk_len; i++) if (snk_body[i].x == fx && snk_body[i].y == fy) { hit = true; break; }
    if (!hit) { snk_food.x = fx; snk_food.y = fy; return; }
  }
  snk_food.x = 2; snk_food.y = 2;
}
static void snk_reset(void) {
  snk_len = 4; snk_dx = snk_ndx = 1; snk_dy = snk_ndy = 0;
  snk_score = 0; snk_over_flag = false;
  for (int i = 0; i < snk_len; i++) { snk_body[i].x = 8 - i; snk_body[i].y = 7; }
  snk_spawn_food();
  snk_next_step = lv_tick_get() + 200u;
  hidden(snk_over, true);
}
static void snk_draw(void) {
  char b[24];
  snprintf(b, sizeof b, "%d", snk_score); set_text(snk_score_lbl, b);
  snprintf(b, sizeof b, "BEST %d", snk_best); set_text(snk_best_lbl, b);
  pos_if(snk_food_obj, snk_food.x * SNK_CELL + 3, snk_food.y * SNK_CELL + 3);
  lv_color_t head_c = lv_color_hex(0x64F5C8);
  lv_color_t tail_c = lv_color_hex(0x1E6FFF);
  for (int i = 0; i < SNK_MAX; i++) {
    bool vis = i < snk_len;
    hidden(snk_seg_obj[i], !vis);
    if (!vis) continue;
    pos_if(snk_seg_obj[i], snk_body[i].x * SNK_CELL + 2, snk_body[i].y * SNK_CELL + 2);
    float t = snk_len > 1 ? (float)i / (float)(snk_len - 1) : 0.f;
    apply_bg_color(snk_seg_obj[i], nx_mix(head_c, tail_c, t));
  }
  int hx = snk_body[0].x * SNK_CELL + 2, hy = snk_body[0].y * SNK_CELL + 2;
  if (snk_dx != 0) {
    pos_if(snk_head_eye[0], hx + (snk_dx > 0 ? 12 : 4), hy + 4);
    pos_if(snk_head_eye[1], hx + (snk_dx > 0 ? 12 : 4), hy + 12);
  } else {
    pos_if(snk_head_eye[0], hx + 4, hy + (snk_dy > 0 ? 12 : 4));
    pos_if(snk_head_eye[1], hx + 12, hy + (snk_dy > 0 ? 12 : 4));
  }
}
static void snk_step(uint32_t now) {
  if (S.m != M_SNAKE || snk_over_flag || (int32_t)(now - snk_next_step) < 0) return;
  uint32_t gap = (uint32_t)(165 - (snk_score > 16 ? 80 : snk_score * 5));
  snk_next_step = now + gap;
  S.last_touch = now;
  snk_dx = snk_ndx; snk_dy = snk_ndy;
  int nx = (snk_body[0].x + snk_dx + SNK_COLS) % SNK_COLS;
  int ny = (snk_body[0].y + snk_dy + SNK_ROWS) % SNK_ROWS;
  for (int i = 0; i < snk_len - 1; i++) {
    if (snk_body[i].x == nx && snk_body[i].y == ny) {
      snk_over_flag = true;
      haptic(45);
      char sb[40]; snprintf(sb, sizeof sb, "Score %d  ·  Best %d", snk_score, snk_best);
      set_text(snk_over_score, sb);
      hidden(snk_over, false); lv_obj_move_foreground(snk_over);
      return;
    }
  }
  bool ate = (nx == snk_food.x && ny == snk_food.y);
  int new_len = (ate && snk_len < SNK_MAX) ? snk_len + 1 : snk_len;
  for (int i = new_len - 1; i > 0; i--) snk_body[i] = snk_body[i - 1];
  snk_body[0].x = nx; snk_body[0].y = ny;
  snk_len = new_len;
  if (ate) {
    snk_score++;
    if (snk_score > snk_best) snk_best = snk_score;
    haptic(14);
    snk_spawn_food();
  }
  snk_draw();
}
static void on_snk_touch(lv_event_t *e) {
  lv_event_code_t c = lv_event_get_code(e);
  lv_indev_t *in = lv_indev_active(); if (!in) return;
  lv_point_t p; lv_indev_get_point(in, &p);
  S.last_touch = lv_tick_get();
  if (c == LV_EVENT_PRESSED) { snk_pd.on = true; snk_pd.x = p.x; snk_pd.y = p.y; }
  else if ((c == LV_EVENT_PRESSING || c == LV_EVENT_RELEASED) && snk_pd.on) {
    int dx = p.x - snk_pd.x, dy = p.y - snk_pd.y;
    if (abs(dx) >= 20 || abs(dy) >= 20) {
      if (abs(dx) > abs(dy)) {
        if (dx > 0 && snk_dx != -1) { snk_ndx = 1; snk_ndy = 0; }
        else if (dx < 0 && snk_dx != 1) { snk_ndx = -1; snk_ndy = 0; }
      } else {
        if (dy > 0 && snk_dy != -1) { snk_ndx = 0; snk_ndy = 1; }
        else if (dy < 0 && snk_dy != 1) { snk_ndx = 0; snk_ndy = -1; }
      }
      snk_pd.x = p.x; snk_pd.y = p.y;
    }
    if (c == LV_EVENT_RELEASED) snk_pd.on = false;
  }
}
static void on_snk_btn(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  S.last_touch = lv_tick_get(); tick_snd();
  if (id == 0) open_hub();
  else if (id == 1) { snk_reset(); snk_draw(); }
}
static void build_snake(void) {
  const nx_colors *k = S.col;
  snk_root = mk(scr); lv_obj_set_size(snk_root, W, W);
  lv_obj_set_style_bg_color(snk_root, k->scr, 0); lv_obj_set_style_bg_opa(snk_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(snk_root, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(snk_root, on_snk_touch, LV_EVENT_ALL, NULL);
  attach_aurora(snk_root, 5);

  lv_obj_t *back = lv_obj_create(snk_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 52); lv_obj_set_pos(back, 8, 6);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(back, on_snk_btn, LV_EVENT_CLICKED, (void *)(intptr_t)0);
  nx_icon_create(&ic_snk_back, back, NX_IC_ARROW_L, 24); lv_obj_set_pos(ic_snk_back.root, 14, 14);
  nx_icon_color(&ic_snk_back, k->fg2, k->scr);

  snk_score_lbl = mklabel(snk_root, NX_W_SEMIBOLD, 22, k->fg);
  lv_obj_set_style_text_align(snk_score_lbl, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(snk_score_lbl, 80, 28); lv_obj_set_pos(snk_score_lbl, 68, 17);
  lv_obj_t *title = mklabel(snk_root, NX_W_SEMIBOLD, 18, k->fg); lv_label_set_text(title, "Snake"); place(title, 160, 160, 32);
  snk_best_lbl = mklabel(snk_root, NX_W_SEMIBOLD, 13, k->fg2);
  lv_obj_set_style_text_align(snk_best_lbl, LV_TEXT_ALIGN_RIGHT, 0);
  lv_obj_set_size(snk_best_lbl, 110, 20); lv_obj_set_pos(snk_best_lbl, 346, 22);

  snk_board = mk(snk_root);
  lv_obj_set_size(snk_board, SNK_COLS * SNK_CELL, SNK_ROWS * SNK_CELL);
  lv_obj_set_pos(snk_board, SNK_OX, SNK_OY);
  lv_obj_set_style_radius(snk_board, 20, 0);
  lv_obj_set_style_bg_color(snk_board, lv_color_hex(0x0B1016), 0);
  lv_obj_set_style_bg_opa(snk_board, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(snk_board, 1, 0);
  lv_obj_set_style_border_color(snk_board, lv_color_hex(0x2E5C6B), 0);

  snk_food_obj = mk(snk_board); lv_obj_set_size(snk_food_obj, SNK_CELL - 6, SNK_CELL - 6);
  lv_obj_set_style_radius(snk_food_obj, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_bg_color(snk_food_obj, k->coral, 0); lv_obj_set_style_bg_opa(snk_food_obj, LV_OPA_COVER, 0);
  lv_obj_t *fsheen = mk(snk_food_obj); lv_obj_set_size(fsheen, 5, 5); lv_obj_set_pos(fsheen, 4, 4);
  lv_obj_set_style_radius(fsheen, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_color(fsheen, lv_color_hex(0xFFE0D6), 0);
  lv_obj_set_style_bg_opa(fsheen, LV_OPA_80, 0);

  for (int i = SNK_MAX - 1; i >= 0; i--) {
    snk_seg_obj[i] = mk(snk_board); lv_obj_set_size(snk_seg_obj[i], SNK_CELL - 4, SNK_CELL - 4);
    lv_obj_set_style_radius(snk_seg_obj[i], i == 0 ? 8 : 6, 0);
    lv_obj_set_style_bg_opa(snk_seg_obj[i], LV_OPA_COVER, 0);
    hidden(snk_seg_obj[i], true);
  }
  for (int e = 0; e < 2; e++) {
    snk_head_eye[e] = mk(snk_board); lv_obj_set_size(snk_head_eye[e], 4, 4);
    lv_obj_set_style_radius(snk_head_eye[e], LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_bg_color(snk_head_eye[e], lv_color_hex(0x081412), 0);
    lv_obj_set_style_bg_opa(snk_head_eye[e], LV_OPA_COVER, 0);
  }
  lv_obj_t *hint = mklabel(snk_root, NX_W_MEDIUM, 13, k->fg2);
  lv_label_set_text(hint, "Swipe anywhere to steer  ·  Wrap-around walls"); place(hint, 0, W, 449);

  snk_over = mk(snk_root); lv_obj_set_size(snk_over, 320, 194); lv_obj_set_pos(snk_over, 80, 142);
  lv_obj_set_style_radius(snk_over, 28, 0); lv_obj_set_style_bg_color(snk_over, k->surface2, 0);
  lv_obj_set_style_bg_opa(snk_over, LV_OPA_COVER, 0); lv_obj_set_style_border_width(snk_over, 1, 0);
  lv_obj_set_style_border_color(snk_over, k->teal, 0);
  lv_obj_t *ot = mklabel(snk_over, NX_W_SEMIBOLD, 28, k->fg); lv_label_set_text(ot, "Bonk!"); place(ot, 0, 320, 48);
  snk_over_score = mklabel(snk_over, NX_W_MEDIUM, 16, k->fg2); place(snk_over_score, 0, 320, 88);
  lv_obj_t *ob = lv_obj_create(snk_over); lv_obj_remove_style_all(ob);
  lv_obj_set_size(ob, 220, 50); lv_obj_set_pos(ob, 50, 120);
  lv_obj_set_style_radius(ob, 25, 0); lv_obj_set_style_bg_color(ob, k->teal, 0);
  lv_obj_set_style_bg_opa(ob, LV_OPA_COVER, 0); lv_obj_add_flag(ob, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(ob, on_snk_btn, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  lv_obj_t *obl = mklabel(ob, NX_W_SEMIBOLD, 16, k->acc_ink); lv_label_set_text(obl, "Play again"); place(obl, 0, 220, 25);
  hidden(snk_over, true);
  hidden(snk_root, true);
}

/* ============================================================ Bento Box Hub (Swipe right from Alarms!) */
static lv_obj_t *hub_tile[7], *hub_sub[7], *hub_badge[7], *hub_pomo_dot;
static nx_icon ic_hub[7], ic_hub_back;

static void hub_refresh(void) {
  if (!hub_root) return;
  const nx_colors *k = S.col;
  char b[40];
  if (pomo_running) {
    char tb[16]; pomo_fmt_short(tb, sizeof tb, pomo_rem_ms);
    snprintf(b, sizeof b, "%s · %s", tb, pomo_phase == 0 ? "Focus" : "Break");
    set_text(hub_sub[0], b);
    apply_text_color(hub_sub[0], pomo_accent());
    apply_bg_color(hub_pomo_dot, pomo_accent());
  } else {
    snprintf(b, sizeof b, "%d min focus · %dm break", pomo_focus_min, pomo_break_min);
    set_text(hub_sub[0], b);
    apply_text_color(hub_sub[0], k->fg2);
    apply_bg_color(hub_pomo_dot, k->coral);
  }
  if (inv_best > 0) snprintf(b, sizeof b, "Best %d", inv_best);
  else strcpy(b, "Tap to play");
  set_text(hub_sub[2], b);
  if (snk_best > 0) snprintf(b, sizeof b, "Best %d", snk_best);
  else strcpy(b, "Swipe to steer");
  set_text(hub_sub[3], b);
}

static void on_hub(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  if (swiped) return;
  S.last_touch = lv_tick_get();
  tick_snd(); haptic(16);
  switch (id) {
    case 99: open_cards(); break;
    case 0:  open_pomo(); break;
    case 1:  if (S.hal.open_nap) S.hal.open_nap(); else toast("Quick nap unavailable", NX_IC_MOON); break;
    case 2:  open_invaders(); break;
    case 3:  open_snake(); break;
    case 4:  if (S.hal.open_wake_settings) S.hal.open_wake_settings(); else if (S.hal.open_alarms) S.hal.open_alarms(); break;
    case 5:  if (S.hal.open_display_settings) S.hal.open_display_settings(); else if (S.hal.open_more) S.hal.open_more(); break;
    case 6:  if (S.hal.open_device_settings) S.hal.open_device_settings(); else if (S.hal.open_more) S.hal.open_more(); break;
  }
}

static lv_obj_t *make_bento(int idx, int x, int y, int w, int h, lv_color_t bg, lv_color_t rim, lv_color_t acc,
                            nx_icon_kind ik, const char *title, const char *sub) {
  const nx_colors *k = S.col;
  lv_obj_t *t = hub_tile[idx] = lv_obj_create(hub_root); lv_obj_remove_style_all(t);
  lv_obj_set_size(t, w, h); lv_obj_set_pos(t, x, y);
  lv_obj_set_style_radius(t, 26, 0);
  lv_obj_set_style_bg_color(t, bg, 0); lv_obj_set_style_bg_opa(t, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(t, nx_mix(bg, acc, 0.22f), LV_STATE_PRESSED);
  lv_obj_set_style_border_width(t, 1, 0); lv_obj_set_style_border_color(t, rim, 0); lv_obj_set_style_border_opa(t, LV_OPA_80, 0);
  lv_obj_add_flag(t, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_remove_flag(t, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(t, on_hub, LV_EVENT_CLICKED, (void *)(intptr_t)idx);

  int bsz = h < 112 ? 34 : 40;
  lv_obj_t *bd = hub_badge[idx] = mk(t); lv_obj_set_size(bd, bsz, bsz); lv_obj_set_pos(bd, 16, 14);
  lv_obj_set_style_radius(bd, bsz / 2, 0);
  lv_obj_set_style_bg_color(bd, nx_mix(bg, acc, 0.24f), 0); lv_obj_set_style_bg_opa(bd, LV_OPA_COVER, 0);
  int isz = h < 112 ? 18 : 21;
  nx_icon_create(&ic_hub[idx], bd, ik, isz);
  lv_obj_set_pos(ic_hub[idx].root, (bsz - isz) / 2, (bsz - isz) / 2);
  nx_icon_color(&ic_hub[idx], acc, nx_mix(bg, acc, 0.24f));

  lv_obj_t *tl = mklabel(t, NX_W_SEMIBOLD, h < 112 ? 15 : 19, k->fg);
  lv_obj_set_style_text_align(tl, LV_TEXT_ALIGN_LEFT, 0);
  lv_label_set_text(tl, title);
  lv_obj_set_size(tl, w - 32, 24); lv_obj_set_pos(tl, 16, h - (h < 112 ? 44 : 52));

  lv_obj_t *sl = hub_sub[idx] = mklabel(t, NX_W_MEDIUM, h < 112 ? 11 : 13, k->fg2);
  lv_obj_set_style_text_align(sl, LV_TEXT_ALIGN_LEFT, 0);
  lv_label_set_text(sl, sub);
  lv_obj_set_size(sl, w - 32, 18); lv_obj_set_pos(sl, 16, h - (h < 112 ? 23 : 27));
  return t;
}

static void build_hub(void) {
  const nx_colors *k = S.col;
  hub_root = mk(scr); lv_obj_set_size(hub_root, W, W);
  lv_obj_set_style_bg_color(hub_root, k->scr, 0); lv_obj_set_style_bg_opa(hub_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(hub_root, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_add_event_cb(hub_root, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(hub_root, 2);

  /* Header: minimalist ‹ back arrow + title + 2-dot page indicator */
  lv_obj_t *back = lv_obj_create(hub_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 56); lv_obj_set_pos(back, 10, 8);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(back, on_hub, LV_EVENT_CLICKED, (void *)(intptr_t)99);
  nx_icon_create(&ic_hub_back, back, NX_IC_ARROW_L, 24); lv_obj_set_pos(ic_hub_back.root, 15, 16);
  nx_icon_color(&ic_hub_back, k->fg2, k->scr);

  lv_obj_t *title = mklabel(hub_root, NX_W_SEMIBOLD, 22, k->fg);
  lv_label_set_text(title, "Hub"); place(title, 0, W, 36);
  for (int i = 0; i < 2; i++) {
    lv_obj_t *d = mk(hub_root); lv_obj_set_size(d, i == 1 ? 18 : 6, 6);
    lv_obj_set_pos(d, i == 0 ? 416 : 428, 33);
    lv_obj_set_style_radius(d, 3, 0);
    lv_obj_set_style_bg_color(d, i == 1 ? k->fg : k->fg3, 0);
    lv_obj_set_style_bg_opa(d, LV_OPA_COVER, 0);
  }

  /* Asymmetric Bento Grid (7 features & non-Control-Center settings, zero scrolling) */
  make_bento(0, 24,  70, 264, 124, lv_color_hex(0x1C121B), lv_color_hex(0x523149), k->coral,
             NX_IC_TIMER, "Pomodoro", "25 min focus · 5m break");
  hub_pomo_dot = mk(hub_tile[0]); lv_obj_set_size(hub_pomo_dot, 10, 10); lv_obj_set_pos(hub_pomo_dot, 236, 20);
  lv_obj_set_style_radius(hub_pomo_dot, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_bg_color(hub_pomo_dot, k->coral, 0); lv_obj_set_style_bg_opa(hub_pomo_dot, LV_OPA_COVER, 0);

  make_bento(1, 300, 70, 156, 124, lv_color_hex(0x141226), lv_color_hex(0x3D356B), k->indigo,
             NX_IC_MOON, "Quick Nap", "15–90 min");

  make_bento(2, 24,  206, 210, 118, lv_color_hex(0x0E1628), lv_color_hex(0x2D4B7E), k->edge_listen,
             NX_IC_GAME, "Invaders", "Tap to play");
  make_bento(3, 246, 206, 210, 118, lv_color_hex(0x0D1B1C), lv_color_hex(0x245658), k->teal,
             NX_IC_SNAKE, "Snake", "Swipe to steer");

  /* Settings not on Control Center */
  make_bento(4, 24,  336, 136, 108, lv_color_hex(0x1A1510), lv_color_hex(0x4E3A24), k->amber,
             NX_IC_BELL, "Wake", "Tone · Snooze");
  make_bento(5, 172, 336, 136, 108, lv_color_hex(0x161326), lv_color_hex(0x41366C), k->indigo,
             NX_IC_SUN, "Display", "Eyes · Theme");
  make_bento(6, 320, 336, 136, 108, lv_color_hex(0x101822), lv_color_hex(0x2A475C), k->sage,
             NX_IC_SLIDERS, "Settings", "Time · AI · Cal");

  hidden(hub_root, true);
}

/* ============================================================ openers */
static void open_hub(void) {
  mode_t_ prev = S.m;
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_HUB); hub_refresh(); swiped = false; sync_sheet_aurora();
  hidden(controls, true); hidden(cards_root, true); hidden(wf_root, true); hidden(pair_root, true);
  hidden(pomo_root, true); hidden(inv_root, true); hidden(snk_root, true);
  if (prev == M_CARDS && S.hal.page_slide) {
    hidden(hub_root, false);
    lv_obj_update_layout(lv_screen_active());
    S.hal.page_slide(1);
  } else {
    hidden(hub_root, false);
  }
}
static void open_pomo(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_POMO); pomo_last_ms = lv_tick_get(); pomo_refresh(); swiped = false;
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(inv_root, true); hidden(snk_root, true);
  hidden(pomo_root, false);
}
static void open_invaders(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_INVADERS); inv_move_dir = 0; inv_reset_wave(inv_over_flag || inv_score == 0); inv_draw_objs(); sync_sheet_aurora();
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true); hidden(snk_root, true);
  hidden(inv_root, false);
}
static void open_snake(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_SNAKE); snk_pd.on = false; snk_reset(); snk_draw(); sync_sheet_aurora();
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true); hidden(inv_root, true);
  hidden(snk_root, false);
}
