/* ============================================================ NOCTIS OS — Aurora, Bento Hub, Pomodoro & Arcade
 * Included directly by nx_os.c (zero CMake/overlay changes required for both sim and ESP32-S3 builds).
 * Uses Bayer-dithered RGB565 PSRAM caches for the signature AI-gradient aesthetic at 0 ms/frame. */

#define AURORA_H 220
#define AURORA_Y (W - AURORA_H)
static uint16_t *aurora_buf;
static lv_image_dsc_t aurora_dsc;
static uint32_t aurora_key = 0xFFFFFFFFu;
static lv_obj_t *aurora_img[7]; /* controls, cards, hub, pomo, weather, stopwatch, brief */
static lv_color_t aurora_cur_c1, aurora_cur_c2, aurora_tgt_c1, aurora_tgt_c2;
static float aurora_cur_int, aurora_tgt_int;
static bool aurora_init, aurora_ctl_wait;
static uint32_t aurora_ctl_t0;

/* Dual-tone Bayer-dithered bottom aurora glow (inspired by the Talking to AI animation) */
static void aurora_render(lv_color_t c1, lv_color_t c2, float intensity) {
  int q = (int)(clampf(intensity, 0.f, 1.5f) * 32.f);
  if (q <= 0) {
    for (int i = 0; i < 7; i++) if (aurora_img[i]) hidden(aurora_img[i], true);
    aurora_key = 0;
    return;
  }
  uint32_t key = (((uint32_t)c1.red >> 3) << 25) ^ (((uint32_t)c1.green >> 3) << 20) ^ (((uint32_t)c1.blue >> 3) << 15)
               ^ (((uint32_t)c2.red >> 3) << 10) ^ (((uint32_t)c2.green >> 3) << 5) ^ ((uint32_t)c2.blue >> 3)
               ^ ((uint32_t)q * 2654435761u);
  if (key == aurora_key && aurora_buf) {
    for (int i = 0; i < 7; i++) if (aurora_img[i]) hidden(aurora_img[i], false);
    return;
  }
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
    /* Lush tall aurora curve: rises smoothly almost halfway up the OLED while staying pure #000000 at top */
    float vert = ny * ny * (1.85f - 0.85f * ny);
    const uint8_t *bay = BAYER8[y & 7];
    uint16_t *row = aurora_buf + y * W;
    for (int x = 0; x < W; x++) {
      float dx1 = ((float)x - 148.f) / 310.f;
      float dx2 = ((float)x - 332.f) / 310.f;
      float d1 = dx1 * dx1 + dy * dy * 0.92f;
      float d2 = dx2 * dx2 + dy * dy * 0.92f;
      float f1 = d1 < 1.f ? (1.f - d1) : 0.f;
      float f2 = d2 < 1.f ? (1.f - d2) : 0.f;
      f1 = f1 * f1 * vert * intensity;
      f2 = f2 * f2 * vert * intensity;
      float lum = f1 + f2;
      if (lum < 0.025f) { row[x] = 0; continue; }        /* zero speckle noise in pure OLED black zone! */
      float dith_amp = lum < 0.14f ? (lum - 0.025f) / 0.115f : 1.f;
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
  for (int i = 0; i < 7; i++) {
    if (aurora_img[i]) {
      hidden(aurora_img[i], false);
      lv_image_set_src(aurora_img[i], &aurora_dsc);
      if (!lv_obj_has_flag(lv_obj_get_parent(aurora_img[i]), LV_OBJ_FLAG_HIDDEN)) lv_obj_invalidate(aurora_img[i]);
    }
  }
}

static void aurora_set_target(lv_color_t c1, lv_color_t c2, float intensity, bool fade_from_zero) {
  aurora_tgt_c1 = c1;
  aurora_tgt_c2 = c2;
  aurora_tgt_int = intensity;
  if (!aurora_init) {
    aurora_init = true;
    aurora_cur_c1 = c1; aurora_cur_c2 = c2;
    aurora_cur_int = fade_from_zero ? 0.f : intensity;
  } else if (fade_from_zero) {
    /* Control Center: aurora stays hidden during top-down slide, then blooms cleanly in from the bottom! */
    aurora_cur_c1 = c1; aurora_cur_c2 = c2;
    aurora_cur_int = 0.f;
  }
  aurora_render(aurora_cur_c1, aurora_cur_c2, aurora_cur_int);
}

static bool aurora_animating(void) {
  if (!aurora_init || (!on_opaque_sheet() && S.m != M_BRIEF) || S.m == M_WIFI || S.m == M_PAIR) return false;
  if (aurora_ctl_wait) return true;
  return fabsf(aurora_tgt_int - aurora_cur_int) > 0.015f ||
         abs((int)aurora_cur_c1.red - (int)aurora_tgt_c1.red) > 4 ||
         abs((int)aurora_cur_c1.green - (int)aurora_tgt_c1.green) > 4 ||
         abs((int)aurora_cur_c1.blue - (int)aurora_tgt_c1.blue) > 4 ||
         abs((int)aurora_cur_c2.red - (int)aurora_tgt_c2.red) > 4 ||
         abs((int)aurora_cur_c2.green - (int)aurora_tgt_c2.green) > 4 ||
         abs((int)aurora_cur_c2.blue - (int)aurora_tgt_c2.blue) > 4;
}

static void aurora_step(float dt, uint32_t now) {
  if (!aurora_init || (!on_opaque_sheet() && S.m != M_BRIEF) || S.m == M_WIFI || S.m == M_PAIR) return;
  if (aurora_ctl_wait) {
    if (nx_display_sliding() || (int32_t)(now - aurora_ctl_t0) < 0) return;
    aurora_ctl_wait = false;
  }
  if (!aurora_animating()) return;
  static uint32_t last_aurora_ms;
  uint32_t el = now - last_aurora_ms;
  if (last_aurora_ms && el < 80u) return;
  float adt = (last_aurora_ms && el < 500u) ? ((float)el * 0.001f) : dt;
  last_aurora_ms = now;
  float k = 1.f - expf(-adt / 0.14f);
  aurora_cur_c1 = nx_mix(aurora_cur_c1, aurora_tgt_c1, k);
  aurora_cur_c2 = nx_mix(aurora_cur_c2, aurora_tgt_c2, k);
  aurora_cur_int += (aurora_tgt_int - aurora_cur_int) * (1.f - expf(-adt / 0.17f));
  if (fabsf(aurora_tgt_int - aurora_cur_int) < 0.015f) aurora_cur_int = aurora_tgt_int;
  aurora_render(aurora_cur_c1, aurora_cur_c2, aurora_cur_int);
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
  if (S.night_red) { aurora_set_target(k->aurora_a, k->aurora_b, 0.55f, false); return; }
  switch (S.m) {
    case M_CONTROLS:
      /* Fade aurora in at the bottom AFTER Control Center lands instead of sliding down with the top sheet! */
      aurora_ctl_wait = true;
      aurora_ctl_t0 = lv_tick_get() + 195u;
      aurora_set_target(k->aurora_a, k->aurora_b, 0.72f, true);
      break;
    case M_CARDS:    aurora_ctl_wait = false; aurora_set_target(k->amber, k->aurora_b, 0.58f, false); break;
    case M_HUB:      aurora_ctl_wait = false; aurora_set_target(k->aurora_b, k->aurora_a, 0.78f, false); break;
    case M_BRIEF: {
      aurora_ctl_wait = false;
      int bk = (S.brief_i >= 0 && S.brief_i < S.brief_n) ? S.brief_kind[S.brief_i] : 0;
      if (bk == 0)      aurora_set_target(lv_color_hex(0xFF9A3C), lv_color_hex(0x8C42C8), 0.78f, false);
      else if (bk == 1) aurora_set_target(wx_is_cool() ? lv_color_hex(0x2878F0) : lv_color_hex(0xFFB347),
                                          wx_is_cool() ? lv_color_hex(0x5E44D6) : lv_color_hex(0xF26A5B), 0.72f, false);
      else if (bk == 2) aurora_set_target(lv_color_hex(0x5A58E8), lv_color_hex(0x2A94F0), 0.68f, false);
      else              aurora_set_target(lv_color_hex(0x28B8A2), lv_color_hex(0x3B68D8), 0.66f, false);
      break;
    }
    case M_POMO:
      aurora_ctl_wait = false;
      if (pomo_phase == 0) aurora_set_target(k->coral, k->aurora_b, 0.68f, false);
      else if (pomo_phase == 1) aurora_set_target(k->edge_listen, k->teal, 0.66f, false);
      else aurora_set_target(k->indigo, k->aurora_b, 0.68f, false);
      break;
    case M_WEATHER: {
      aurora_ctl_wait = false;
      bool cool = !S.wx.valid || strstr(S.wx.cond, "Rain") || strstr(S.wx.cond, "rain") ||
                  strstr(S.wx.cond, "Drizzle") || strstr(S.wx.cond, "Cloud") || strstr(S.wx.cond, "cloud") ||
                  strstr(S.wx.cond, "Storm") || strstr(S.wx.cond, "Snow") || strstr(S.wx.cond, "Fog");
      if (cool) aurora_set_target(lv_color_hex(0x1B62E8), lv_color_hex(0x5240C8), 0.62f, false);
      else      aurora_set_target(k->amber, k->coral, 0.58f, false);
      break;
    }
    case M_STOPWATCH:
      aurora_ctl_wait = false;
      aurora_set_target(k->teal, lv_color_hex(0x1B62E8), sw_running ? 0.64f : 0.46f, false);
      break;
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

/* ============================================================ Weather Forecast View (uses live S.wx & S.room) */
static lv_obj_t *wx_city_lbl, *wx_temp_lbl, *wx_cond_lbl;
static lv_obj_t *wx_hi_lbl, *wx_lo_lbl, *wx_room_val, *wx_room_sub, *wx_note_lbl;
static nx_icon ic_wx_back, ic_wx_hero;

static bool wx_is_cool(void) {
  if (!S.wx.valid) return true;
  const char *c = S.wx.cond;
  return strstr(c, "Rain") || strstr(c, "rain") || strstr(c, "Drizzle") || strstr(c, "drizzle") ||
         strstr(c, "Cloud") || strstr(c, "cloud") || strstr(c, "Storm") || strstr(c, "Snow") || strstr(c, "Fog");
}

static void wx_refresh(void) {
  if (!wx_root) return;
  const nx_colors *k = S.col;
  bool cool = wx_is_cool();
  lv_color_t acc = !S.wx.valid ? k->fg2 : (cool ? k->edge_listen : k->amber);
  nx_icon_color(&ic_wx_hero, acc, k->scr);

  char buf[64];
  set_text(wx_city_lbl, S.cfg.city[0] ? S.cfg.city : "LOCAL WEATHER");
  if (S.wx.valid) {
    snprintf(buf, sizeof buf, "%d°", (int)lroundf(S.wx.t));
    set_text(wx_temp_lbl, buf);
    const char *cond = S.over.weather[0] ? S.over.weather : (S.wx.cond[0] ? S.wx.cond : "Clear");
    set_text(wx_cond_lbl, cond);
    apply_text_color(wx_cond_lbl, acc);
    snprintf(buf, sizeof buf, "%d°", (int)lroundf(S.wx.hi));
    set_text(wx_hi_lbl, buf);
    snprintf(buf, sizeof buf, "%d°", (int)lroundf(S.wx.lo));
    set_text(wx_lo_lbl, buf);
    int spread = (int)lroundf(S.wx.hi - S.wx.lo);
    if (spread < 0) spread = 0;
    snprintf(buf, sizeof buf, "Daily swing %d°  ·  Updated over Wi-Fi", spread);
    set_text(wx_note_lbl, buf);
  } else {
    set_text(wx_temp_lbl, "--");
    set_text(wx_cond_lbl, S.wifi ? "Fetching forecast…" : "Wi-Fi offline");
    apply_text_color(wx_cond_lbl, k->fg2);
    set_text(wx_hi_lbl, "--");
    set_text(wx_lo_lbl, "--");
    set_text(wx_note_lbl, S.wifi ? "Tap Refresh to request the latest weather" : "Connect Wi-Fi in Control Center for live weather");
  }
  if (S.room.valid) {
    snprintf(buf, sizeof buf, "%d°", (int)lroundf(S.room.t));
    set_text(wx_room_val, buf);
    snprintf(buf, sizeof buf, "%d%% RH", (int)lroundf(S.room.h));
    set_text(wx_room_sub, buf);
  } else {
    set_text(wx_room_val, S.wifi ? "Live" : "Off");
    set_text(wx_room_sub, S.wifi ? "Wi-Fi on" : "No link");
  }
  if (S.m == M_WEATHER) sync_sheet_aurora();
}

static void on_wx(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  S.last_touch = lv_tick_get();
  if (swiped && id != 0) return;
  tick_snd(); haptic(14);
  if (id == 0) { open_hub(); return; }
  if (id == 1) {
    if (S.hal.brief_hint) S.hal.brief_hint();
    toast(S.wifi ? "Refreshing weather…" : "Connect Wi-Fi first", NX_IC_CLOUD);
  }
}

static void build_weather(void) {
  const nx_colors *k = S.col;
  wx_root = mk(scr); lv_obj_set_size(wx_root, W, W);
  lv_obj_set_style_bg_color(wx_root, k->scr, 0); lv_obj_set_style_bg_opa(wx_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(wx_root, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(wx_root, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(wx_root, 4);

  lv_obj_t *back = lv_obj_create(wx_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 56); lv_obj_set_pos(back, 10, 8);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(back, on_wx, LV_EVENT_CLICKED, (void *)(intptr_t)0);
  nx_icon_create(&ic_wx_back, back, NX_IC_ARROW_L, 26); lv_obj_set_pos(ic_wx_back.root, 15, 15);
  nx_icon_color(&ic_wx_back, k->fg2, k->scr);

  lv_obj_t *title = mklabel(wx_root, NX_W_SEMIBOLD, 20, k->fg);
  lv_label_set_text(title, "Weather"); place(title, 0, W, 36);

  lv_obj_t *ref = lv_obj_create(wx_root); lv_obj_remove_style_all(ref);
  lv_obj_set_size(ref, 82, 34); lv_obj_set_pos(ref, 374, 19);
  tile_style(ref, 17); lv_obj_add_flag(ref, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(ref, on_wx, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  lv_obj_t *rl = mklabel(ref, NX_W_SEMIBOLD, 13, k->fg2); lv_label_set_text(rl, "Refresh"); place(rl, 0, 82, 17);

  wx_city_lbl = mklabel(wx_root, NX_W_SEMIBOLD, 13, k->fg2);
  lv_obj_set_style_text_letter_space(wx_city_lbl, 2, 0);
  place(wx_city_lbl, 0, W, 86);

  extern const lv_image_dsc_t *nx_wx_hero_dsc(void);
  ic_wx_hero.root = lv_image_create(wx_root);
  lv_obj_remove_flag(ic_wx_hero.root, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_image_set_src(ic_wx_hero.root, nx_wx_hero_dsc());
  lv_obj_set_size(ic_wx_hero.root, 56, 56);
  lv_obj_set_style_image_recolor_opa(ic_wx_hero.root, LV_OPA_COVER, 0);
  lv_obj_set_pos(ic_wx_hero.root, 146, 128);
  ic_wx_hero.has_col = false;
  nx_icon_color(&ic_wx_hero, k->edge_listen, k->scr);

  wx_temp_lbl = mklabel(wx_root, NX_W_SEMIBOLD, 64, k->fg);
  lv_obj_set_style_text_align(wx_temp_lbl, LV_TEXT_ALIGN_LEFT, 0);
  lv_obj_set_size(wx_temp_lbl, 160, 72);
  lv_obj_set_pos(wx_temp_lbl, 214, 120);

  wx_cond_lbl = mklabel(wx_root, NX_W_MEDIUM, 20, k->edge_listen);
  place(wx_cond_lbl, 0, W, 214);

  /* 3 crisp stat pills aligned with the Bento bottom row */
  static const char *const ST_LAB[3] = {"HIGH", "LOW", "ROOM"};
  for (int i = 0; i < 3; i++) {
    lv_obj_t *p = mk(wx_root); lv_obj_set_size(p, 136, 108); lv_obj_set_pos(p, 24 + i * 148, 254);
    lv_obj_set_style_radius(p, 24, 0);
    lv_obj_set_style_bg_color(p, i == 0 ? lv_color_hex(0x1A1510) : (i == 1 ? lv_color_hex(0x0E1628) : lv_color_hex(0x101822)), 0);
    lv_obj_set_style_bg_opa(p, LV_OPA_COVER, 0);
    lv_obj_set_style_border_width(p, 1, 0);
    lv_obj_set_style_border_color(p, i == 0 ? lv_color_hex(0x4E3A24) : (i == 1 ? lv_color_hex(0x2D4B7E) : lv_color_hex(0x2A475C)), 0);
    lv_obj_t *kl = mklabel(p, NX_W_SEMIBOLD, 11, k->fg2);
    lv_obj_set_style_text_letter_space(kl, 2, 0);
    lv_label_set_text(kl, ST_LAB[i]); place(kl, 0, 136, 26);
    if (i == 0) {
      wx_hi_lbl = mklabel(p, NX_W_SEMIBOLD, 34, k->amber); place(wx_hi_lbl, 0, 136, 66);
    } else if (i == 1) {
      wx_lo_lbl = mklabel(p, NX_W_SEMIBOLD, 34, k->edge_listen); place(wx_lo_lbl, 0, 136, 66);
    } else {
      wx_room_val = mklabel(p, NX_W_SEMIBOLD, 28, k->teal); place(wx_room_val, 0, 136, 58);
      wx_room_sub = mklabel(p, NX_W_MEDIUM, 12, k->fg2); place(wx_room_sub, 0, 136, 86);
    }
  }

  lv_obj_t *note = mk(wx_root); lv_obj_set_size(note, 432, 54); lv_obj_set_pos(note, 24, 386);
  lv_obj_set_style_radius(note, 27, 0); lv_obj_set_style_bg_color(note, lv_color_hex(0x11121A), 0);
  lv_obj_set_style_bg_opa(note, LV_OPA_90, 0); lv_obj_set_style_border_width(note, 1, 0);
  lv_obj_set_style_border_color(note, k->rim, 0);
  wx_note_lbl = mklabel(note, NX_W_MEDIUM, 13, k->fg2);
  place(wx_note_lbl, 16, 400, 27);

  hidden(wx_root, true);
}

/* ============================================================ Precision Stopwatch (runs in background across whole OS) */
#define SW_MAX_LAPS 32
static uint32_t sw_elapsed_ms, sw_last_ms, sw_last_draw_d = 0xFFFFFFFFu, sw_last_hub_s = 0xFFFFFFFFu;
static uint32_t sw_lap_total[SW_MAX_LAPS], sw_lap_split[SW_MAX_LAPS];
static int sw_lap_n;

static lv_obj_t *sw_dot, *sw_status_lbl, *sw_time_lbl, *sw_bar;
static lv_obj_t *sw_lap_row[3], *sw_lap_id[3], *sw_lap_split_lbl[3], *sw_lap_tot_lbl[3], *sw_empty_lbl;
static lv_obj_t *sw_btn_left, *sw_btn_left_lbl, *sw_btn_main, *sw_btn_main_lbl, *sw_btn_right;
static nx_icon ic_sw_back;

static void sw_fmt_tenth(char *out, size_t n, uint32_t ms) {
  uint32_t t = ms / 100u;
  uint32_t d = t % 10u;
  uint32_t s = (t / 10u) % 60u;
  uint32_t m = t / 600u;
  if (m >= 100u) m = 99u;
  snprintf(out, n, "%02u:%02u.%u", (unsigned)m, (unsigned)s, (unsigned)d);
}
static void sw_fmt_sec(char *out, size_t n, uint32_t ms) {
  uint32_t s = ms / 1000u;
  snprintf(out, n, "%02u:%02u", (unsigned)(s / 60u), (unsigned)(s % 60u));
}

static void sw_refresh(void) {
  if (!sw_root) return;
  const nx_colors *k = S.col;
  char b[32];
  sw_fmt_tenth(b, sizeof b, sw_elapsed_ms);
  set_text(sw_time_lbl, b);
  set_text(sw_status_lbl, sw_running ? "RUNNING" : (sw_elapsed_ms > 0 ? "PAUSED" : "READY"));
  apply_text_color(sw_status_lbl, sw_running ? k->teal : k->fg2);
  apply_bg_color(sw_dot, sw_running ? k->teal : k->dot_off);
  lv_bar_set_value(sw_bar, (int)((sw_elapsed_ms % 60000u) * 1000u / 60000u), LV_ANIM_OFF);

  /* Find fastest split across recorded laps when >= 2 laps exist */
  uint32_t best_split = 0xFFFFFFFFu;
  if (sw_lap_n >= 2) {
    for (int i = 0; i < sw_lap_n; i++) if (sw_lap_split[i] < best_split) best_split = sw_lap_split[i];
  }
  hidden(sw_empty_lbl, sw_lap_n > 0);
  for (int r = 0; r < 3; r++) {
    int idx = sw_lap_n - 1 - r;
    hidden(sw_lap_row[r], idx < 0);
    if (idx < 0) continue;
    bool best = (sw_lap_n >= 2 && sw_lap_split[idx] == best_split);
    snprintf(b, sizeof b, best ? "Lap %d  ·  Best" : "Lap %d", idx + 1);
    set_text(sw_lap_id[r], b);
    apply_text_color(sw_lap_id[r], best ? k->teal : k->fg);
    char spb[20], ttb[20];
    sw_fmt_tenth(spb, sizeof spb, sw_lap_split[idx]);
    sw_fmt_tenth(ttb, sizeof ttb, sw_lap_total[idx]);
    snprintf(b, sizeof b, "+%s", spb);
    set_text(sw_lap_split_lbl[r], b);
    set_text(sw_lap_tot_lbl[r], ttb);
    apply_border_color(sw_lap_row[r], best ? k->teal : k->border);
  }
  set_text(sw_btn_main_lbl, sw_running ? "Pause" : (sw_elapsed_ms > 0 ? "Resume" : "Start"));
  apply_bg_color(sw_btn_main, sw_running ? lv_color_hex(0x0E1B1E) : k->teal);
  apply_border_color(sw_btn_main, k->teal);
  apply_text_color(sw_btn_main_lbl, sw_running ? k->fg : k->acc_ink);
  set_text(sw_btn_left_lbl, "Lap");
  apply_text_color(sw_btn_left_lbl, sw_running ? k->fg : k->fg3);
  if (S.m == M_STOPWATCH) sync_sheet_aurora();
}

static void sw_tick(uint32_t now) {
  if (!sw_running) { sw_last_ms = now; return; }
  uint32_t el = now - sw_last_ms;
  sw_last_ms = now;
  if (el > 5000u) el = 5000u;
  sw_elapsed_ms += el;
  uint32_t d = sw_elapsed_ms / 100u;
  if (d != sw_last_draw_d) {
    sw_last_draw_d = d;
    if (S.m == M_STOPWATCH && !nx_display_sliding()) sw_refresh();
  }
  uint32_t s = sw_elapsed_ms / 1000u;
  if (s != sw_last_hub_s) {
    sw_last_hub_s = s;
    if (S.m == M_HUB && !nx_display_sliding()) hub_refresh();
  }
}

static void on_sw(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  S.last_touch = lv_tick_get();
  if (swiped && id != 0) return;
  tick_snd(); haptic(14);
  if (id == 0) { open_hub(); return; }
  if (id == 1) { /* Start / Pause */
    sw_running = !sw_running;
    sw_last_ms = lv_tick_get();
    sw_last_draw_d = 0xFFFFFFFFu;
    sw_refresh();
  } else if (id == 2) { /* Lap — snap to exact displayed tenth so prev_total + split == total */
    if (!sw_running) return;
    uint32_t cur_t = (sw_elapsed_ms / 100u) * 100u;
    uint32_t prev_t = sw_lap_n > 0 ? sw_lap_total[sw_lap_n - 1] : 0;
    if (sw_lap_n < SW_MAX_LAPS) {
      sw_lap_total[sw_lap_n] = cur_t;
      sw_lap_split[sw_lap_n] = cur_t - prev_t;
      sw_lap_n++;
    } else {
      memmove(sw_lap_total, sw_lap_total + 1, sizeof(uint32_t) * (SW_MAX_LAPS - 1));
      memmove(sw_lap_split, sw_lap_split + 1, sizeof(uint32_t) * (SW_MAX_LAPS - 1));
      sw_lap_total[SW_MAX_LAPS - 1] = cur_t;
      sw_lap_split[SW_MAX_LAPS - 1] = cur_t - prev_t;
    }
    sw_refresh();
  } else if (id == 3) { /* Reset */
    sw_running = false;
    sw_elapsed_ms = 0;
    sw_lap_n = 0;
    sw_last_draw_d = 0xFFFFFFFFu;
    sw_last_hub_s = 0xFFFFFFFFu;
    sw_refresh();
  }
}

static void build_stopwatch(void) {
  const nx_colors *k = S.col;
  sw_root = mk(scr); lv_obj_set_size(sw_root, W, W);
  lv_obj_set_style_bg_color(sw_root, k->scr, 0); lv_obj_set_style_bg_opa(sw_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(sw_root, LV_OBJ_FLAG_CLICKABLE); lv_obj_add_event_cb(sw_root, on_touch, LV_EVENT_ALL, NULL);
  attach_aurora(sw_root, 5);

  lv_obj_t *back = lv_obj_create(sw_root); lv_obj_remove_style_all(back);
  lv_obj_set_size(back, 56, 56); lv_obj_set_pos(back, 10, 8);
  lv_obj_add_flag(back, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(back, on_sw, LV_EVENT_CLICKED, (void *)(intptr_t)0);
  nx_icon_create(&ic_sw_back, back, NX_IC_ARROW_L, 26); lv_obj_set_pos(ic_sw_back.root, 15, 15);
  nx_icon_color(&ic_sw_back, k->fg2, k->scr);

  lv_obj_t *title = mklabel(sw_root, NX_W_SEMIBOLD, 20, k->fg);
  lv_label_set_text(title, "Stopwatch"); place(title, 0, W, 36);
  sw_dot = mk(sw_root); lv_obj_set_size(sw_dot, 8, 8); lv_obj_set_pos(sw_dot, 440, 32);
  lv_obj_set_style_radius(sw_dot, LV_RADIUS_CIRCLE, 0); lv_obj_set_style_bg_opa(sw_dot, LV_OPA_COVER, 0);

  lv_obj_t *card = mk(sw_root); lv_obj_set_size(card, 432, 138); lv_obj_set_pos(card, 24, 72);
  lv_obj_set_style_radius(card, 28, 0); lv_obj_set_style_bg_color(card, lv_color_hex(0x0B181A), 0);
  lv_obj_set_style_bg_opa(card, LV_OPA_COVER, 0); lv_obj_set_style_border_width(card, 1, 0);
  lv_obj_set_style_border_color(card, lv_color_hex(0x245658), 0);

  sw_status_lbl = mklabel(card, NX_W_SEMIBOLD, 11, k->fg2);
  lv_obj_set_style_text_letter_space(sw_status_lbl, 2, 0);
  place(sw_status_lbl, 0, 432, 24);
  sw_time_lbl = mklabel(card, NX_W_SEMIBOLD, 58, k->fg);
  place(sw_time_lbl, 0, 432, 68);

  sw_bar = lv_bar_create(card); lv_obj_set_size(sw_bar, 364, 5); lv_obj_set_pos(sw_bar, 34, 114);
  lv_bar_set_range(sw_bar, 0, 1000); lv_bar_set_value(sw_bar, 0, LV_ANIM_OFF);
  lv_obj_set_style_radius(sw_bar, 3, LV_PART_MAIN); lv_obj_set_style_radius(sw_bar, 3, LV_PART_INDICATOR);
  lv_obj_set_style_bg_color(sw_bar, lv_color_hex(0x163136), LV_PART_MAIN);
  lv_obj_set_style_bg_opa(sw_bar, LV_OPA_COVER, LV_PART_MAIN);
  lv_obj_set_style_bg_color(sw_bar, k->teal, LV_PART_INDICATOR);
  lv_obj_set_style_bg_opa(sw_bar, LV_OPA_COVER, LV_PART_INDICATOR);

  sw_empty_lbl = mklabel(sw_root, NX_W_MEDIUM, 14, k->fg2);
  lv_label_set_text(sw_empty_lbl, "Tap Lap while running to record splits");
  place(sw_empty_lbl, 0, W, 298);

  for (int r = 0; r < 3; r++) {
    lv_obj_t *row = sw_lap_row[r] = mk(sw_root);
    lv_obj_set_size(row, 432, 42); lv_obj_set_pos(row, 24, 228 + r * 49);
    lv_obj_set_style_radius(row, 14, 0); lv_obj_set_style_bg_color(row, lv_color_hex(0x10161C), 0);
    lv_obj_set_style_bg_opa(row, LV_OPA_COVER, 0); lv_obj_set_style_border_width(row, 1, 0);
    lv_obj_set_style_border_color(row, k->border, 0);
    sw_lap_id[r] = mklabel(row, NX_W_SEMIBOLD, 14, k->fg);
    lv_obj_set_style_text_align(sw_lap_id[r], LV_TEXT_ALIGN_LEFT, 0);
    lv_obj_set_size(sw_lap_id[r], 160, 20); lv_obj_set_pos(sw_lap_id[r], 18, 12);
    sw_lap_split_lbl[r] = mklabel(row, NX_W_MEDIUM, 14, k->fg2);
    lv_obj_set_size(sw_lap_split_lbl[r], 110, 20); lv_obj_set_pos(sw_lap_split_lbl[r], 180, 12);
    sw_lap_tot_lbl[r] = mklabel(row, NX_W_SEMIBOLD, 15, k->fg);
    lv_obj_set_style_text_align(sw_lap_tot_lbl[r], LV_TEXT_ALIGN_RIGHT, 0);
    lv_obj_set_size(sw_lap_tot_lbl[r], 116, 20); lv_obj_set_pos(sw_lap_tot_lbl[r], 298, 11);
    hidden(row, true);
  }

  sw_btn_left = lv_obj_create(sw_root); lv_obj_remove_style_all(sw_btn_left);
  lv_obj_set_size(sw_btn_left, 108, 56); lv_obj_set_pos(sw_btn_left, 32, 392);
  tile_style(sw_btn_left, 28); lv_obj_add_flag(sw_btn_left, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(sw_btn_left, on_sw, LV_EVENT_CLICKED, (void *)(intptr_t)2);
  sw_btn_left_lbl = mklabel(sw_btn_left, NX_W_SEMIBOLD, 16, k->fg3);
  lv_label_set_text(sw_btn_left_lbl, "Lap"); place(sw_btn_left_lbl, 0, 108, 28);

  sw_btn_main = lv_obj_create(sw_root); lv_obj_remove_style_all(sw_btn_main);
  lv_obj_set_size(sw_btn_main, 176, 56); lv_obj_set_pos(sw_btn_main, 152, 392);
  lv_obj_set_style_radius(sw_btn_main, 28, 0); lv_obj_set_style_bg_opa(sw_btn_main, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(sw_btn_main, 2, 0);
  lv_obj_add_flag(sw_btn_main, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(sw_btn_main, on_sw, LV_EVENT_CLICKED, (void *)(intptr_t)1);
  sw_btn_main_lbl = mklabel(sw_btn_main, NX_W_SEMIBOLD, 18, k->acc_ink); place(sw_btn_main_lbl, 0, 176, 28);

  sw_btn_right = lv_obj_create(sw_root); lv_obj_remove_style_all(sw_btn_right);
  lv_obj_set_size(sw_btn_right, 108, 56); lv_obj_set_pos(sw_btn_right, 340, 392);
  tile_style(sw_btn_right, 28); lv_obj_add_flag(sw_btn_right, LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_add_event_cb(sw_btn_right, on_sw, LV_EVENT_CLICKED, (void *)(intptr_t)3);
  lv_obj_t *rl = mklabel(sw_btn_right, NX_W_SEMIBOLD, 16, k->fg2); lv_label_set_text(rl, "Reset"); place(rl, 0, 108, 28);

  hidden(sw_root, true);
}

/* ============================================================ Bento Box Hub (Swipe right from Alarms!) */
static lv_obj_t *hub_tile[7], *hub_sub[7], *hub_badge[7], *hub_pomo_dot, *hub_sw_dot;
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
    apply_bg_color(hub_pomo_dot, k->dot_off);
  }
  if (S.wx.valid) {
    snprintf(b, sizeof b, "%d° · %.14s", (int)lroundf(S.wx.t), S.wx.cond[0] ? S.wx.cond : "Clear");
    set_text(hub_sub[2], b);
    apply_text_color(hub_sub[2], wx_is_cool() ? k->edge_listen : k->amber);
  } else {
    set_text(hub_sub[2], S.wifi ? "Loading forecast" : "Tap to view");
    apply_text_color(hub_sub[2], k->fg2);
  }
  if (sw_running) {
    char tb[16]; sw_fmt_sec(tb, sizeof tb, sw_elapsed_ms);
    snprintf(b, sizeof b, "%s · Running", tb);
    set_text(hub_sub[3], b);
    apply_text_color(hub_sub[3], k->teal);
    apply_bg_color(hub_sw_dot, k->teal);
  } else if (sw_elapsed_ms > 0) {
    char tb[16]; sw_fmt_sec(tb, sizeof tb, sw_elapsed_ms);
    snprintf(b, sizeof b, "%s · Paused", tb);
    set_text(hub_sub[3], b);
    apply_text_color(hub_sub[3], k->fg2);
    apply_bg_color(hub_sw_dot, k->dot_off);
  } else {
    set_text(hub_sub[3], "Laps · Splits");
    apply_text_color(hub_sub[3], k->fg2);
    apply_bg_color(hub_sw_dot, k->dot_off);
  }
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
    case 2:  open_weather(); break;
    case 3:  open_stopwatch(); break;
    case 4:  if (S.hal.open_wake_settings) S.hal.open_wake_settings(); else if (S.hal.open_alarms) S.hal.open_alarms(); break;
    case 5:  if (S.hal.open_display_settings) S.hal.open_display_settings(); else if (S.hal.open_more) S.hal.open_more(); break;
    case 6:  if (S.hal.open_device_settings) S.hal.open_device_settings(); else if (S.hal.open_more) S.hal.open_more(); break;
  }
}

static lv_obj_t *make_bento(int idx, int x, int y, int w, int h, lv_color_t bg, lv_color_t rim, lv_color_t acc,
                            nx_icon_kind ik, const char *title, const char *sub) {
  (void)bg; (void)rim; (void)acc;
  const nx_colors *k = S.col;
  lv_obj_t *t = hub_tile[idx] = lv_obj_create(hub_root); lv_obj_remove_style_all(t);
  lv_obj_set_size(t, w, h); lv_obj_set_pos(t, x, y);
  lv_obj_set_style_radius(t, 26, 0);
  /* Minimalist see-through glass: NO solid color fill — the aurora gradient shines cleanly right through! */
  lv_obj_set_style_bg_color(t, lv_color_hex(0xFFFFFF), 0);
  lv_obj_set_style_bg_opa(t, LV_OPA_TRANSP, 0);
  lv_obj_set_style_bg_color(t, lv_color_hex(0xFFFFFF), LV_STATE_PRESSED);
  lv_obj_set_style_bg_opa(t, LV_OPA_10, LV_STATE_PRESSED);
  lv_obj_set_style_border_width(t, 1, 0);
  lv_obj_set_style_border_color(t, lv_color_hex(0xFFFFFF), 0);
  lv_obj_set_style_border_opa(t, LV_OPA_20, 0);
  lv_obj_add_flag(t, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_EVENT_BUBBLE);
  lv_obj_remove_flag(t, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(t, on_hub, LV_EVENT_CLICKED, (void *)(intptr_t)idx);

  int bsz = h < 112 ? 32 : 36;
  lv_obj_t *bd = hub_badge[idx] = mk(t); lv_obj_set_size(bd, bsz, bsz); lv_obj_set_pos(bd, 16, 15);
  lv_obj_set_style_radius(bd, bsz / 2, 0);
  lv_obj_set_style_bg_opa(bd, LV_OPA_TRANSP, 0);
  lv_obj_set_style_border_width(bd, 1, 0);
  lv_obj_set_style_border_color(bd, lv_color_hex(0xFFFFFF), 0);
  lv_obj_set_style_border_opa(bd, LV_OPA_20, 0);
  int isz = h < 112 ? 17 : 20;
  nx_icon_create(&ic_hub[idx], bd, ik, isz);
  lv_obj_set_pos(ic_hub[idx].root, (bsz - isz) / 2, (bsz - isz) / 2);
  nx_icon_color(&ic_hub[idx], k->fg, k->scr);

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
             NX_IC_CLOUD, "Weather", "Tap to view");
  make_bento(3, 246, 206, 210, 118, lv_color_hex(0x0D1B1C), lv_color_hex(0x245658), k->teal,
             NX_IC_STOPWATCH, "Stopwatch", "Laps · Splits");
  hub_sw_dot = mk(hub_tile[3]); lv_obj_set_size(hub_sw_dot, 9, 9); lv_obj_set_pos(hub_sw_dot, 184, 20);
  lv_obj_set_style_radius(hub_sw_dot, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_bg_color(hub_sw_dot, k->dot_off, 0); lv_obj_set_style_bg_opa(hub_sw_dot, LV_OPA_COVER, 0);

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
  hidden(pomo_root, true); hidden(wx_root, true); hidden(sw_root, true);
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
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(wx_root, true); hidden(sw_root, true);
  hidden(pomo_root, false);
}
static void open_weather(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_WEATHER); wx_refresh(); swiped = false; sync_sheet_aurora();
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true); hidden(sw_root, true);
  hidden(wx_root, false);
}
static void open_stopwatch(void) {
  cancel_flows(); for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
  set_mode(M_STOPWATCH); sw_last_ms = lv_tick_get(); sw_refresh(); swiped = false; sync_sheet_aurora();
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true); hidden(pomo_root, true); hidden(wx_root, true);
  hidden(sw_root, false);
}
