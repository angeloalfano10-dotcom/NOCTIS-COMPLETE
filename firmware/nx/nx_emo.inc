/* ============================================================ NOCTIS OS — Secret Emotion Studio & Sequencer
 * Hidden admin panel opened by swiping LEFT on the resting eyes home screen (M_IDLE).
 * 34 distinct spring-physics emotions + ordered sequence builder (up to 12 steps, 0.5s–8.0s intervals)
 * with 3s film countdown, loop mode, and pure full-screen #000000 eye playback for marketing videos.
 * Included directly by nx_os.c (zero CMake/overlay changes required). */

typedef struct { nx_beh_id id; const char *name; int eye_key; } emo_def_t;

static const emo_def_t EMO_LIST[] = {
  /* Top comedy / marketing faces (instant zero-scroll access!) */
  { NX_B_FOCUSED,    "Focused",     NX_EYE_DAY },
  { NX_B_JUDGING,    "Judging",     NX_EYE_EVENING },
  { NX_B_DEADPAN,    "Deadpan",     NX_EYE_DAY },
  { NX_B_SHOCKED,    "Shocked",     NX_EYE_DAY },
  { NX_B_EYEROLL,    "Eye Roll",    NX_EYE_EVENING },
  { NX_B_ANGRY,      "Angry",       NX_EYE_NIGHT },
  /* Core emotions */
  { NX_B_HAPPY,      "Happy",       NX_EYE_HAPPY },
  { NX_B_SAD,        "Sad",         NX_EYE_EVENING },
  { NX_B_CONFUSED,   "Confused",    NX_EYE_DAY },
  { NX_B_CURIOUS,    "Curious",     NX_EYE_DAY },
  { NX_B_SUSPICIOUS, "Suspicious",  NX_EYE_EVENING },
  { NX_B_THINK,      "Think",       NX_EYE_DAY },
  { NX_B_LOVE,       "Love",        NX_EYE_HAPPY },
  { NX_B_SHY,        "Shy",         NX_EYE_HAPPY },
  { NX_B_WINK,       "Wink",        NX_EYE_HAPPY },
  { NX_B_EXCITED,    "Excited",     NX_EYE_HAPPY },
  { NX_B_GIGGLE,     "Giggle",      NX_EYE_HAPPY },
  { NX_B_PROUD,      "Proud",       NX_EYE_DAY },
  { NX_B_SIGH,       "Sigh",        NX_EYE_EVENING },
  { NX_B_YAWN,       "Yawn",        NX_EYE_EVENING },
  { NX_B_DROWSY,     "Drowsy",      NX_EYE_EVENING },
  { NX_B_DOZE_NOD,   "Doze Nod",    NX_EYE_EVENING },
  { NX_B_STARTLE,    "Startle",     NX_EYE_DAY },
  { NX_B_DOUBLETAKE, "Doubletake",  NX_EYE_DAY },
  { NX_B_NOTICE,     "Notice",      NX_EYE_DAY },
  { NX_B_SQUINT,     "Squint",      NX_EYE_EVENING },
  { NX_B_SHAKE,      "Shake",       NX_EYE_NIGHT },
  { NX_B_GLANCE,     "Glance",      NX_EYE_DAY },
  { NX_B_LOOK,       "Look",        NX_EYE_DAY },
  { NX_B_PEEK,       "Peek",        NX_EYE_DAY },
  { NX_B_HOP,        "Hop",         NX_EYE_HAPPY },
  { NX_B_UP,         "Look Up",     NX_EYE_DAY },
  { NX_B_FLY,        "Fly",         NX_EYE_DAY },
  { NX_B_BOP,        "Bop",         NX_EYE_HAPPY },
};
#define EMO_COUNT ((int)(sizeof(EMO_LIST) / sizeof(EMO_LIST[0])))
#define EMO_SEQ_MAX 12

typedef struct { uint8_t emo_idx; uint16_t ms; } emo_step_t;

static emo_step_t emo_seq[EMO_SEQ_MAX];
static int emo_seq_n = 0;
static int emo_tab = 0;        /* 0 = FACES grid, 1 = SEQ builder */
static bool emo_queue_mode = false;
static bool emo_loop = false;
static int emo_preset_i = 0;

/* Playback state (runs cleanly on pure #000000 eyes screen) */
static bool emo_playing;
static bool emo_single_shot;
static bool emo_cd_on;
static uint32_t emo_cd_t0 = 0;
static int emo_cd_last = 0;
static int emo_play_i = 0;
static uint32_t emo_step_t0 = 0;
static uint32_t emo_step_ms = 2000;

/* UI widgets */
static lv_obj_t *emo_root;
static lv_obj_t *emo_tab_faces, *emo_tab_seq, *emo_mode_btn, *emo_mode_lbl;
static lv_obj_t *emo_grid_wrap, *emo_seq_wrap, *emo_seq_list, *emo_loop_lbl, *emo_preset_lbl;
static lv_obj_t *emo_row[EMO_SEQ_MAX], *emo_row_name[EMO_SEQ_MAX], *emo_row_ms[EMO_SEQ_MAX];
static lv_obj_t *emo_cd_lbl;

static void emo_load_preset(int idx) {
  static const struct { const char *name; uint8_t ids[6]; uint16_t ms[6]; uint8_t n; } P[] = {
    { "Mood Swing", { 6, 7, 8 },             { 2000, 2000, 2000 },             3 }, /* Happy -> Sad -> Confused */
    { "Therapist",  { 0, 11, 2, 1, 4 },      { 2500, 2000, 2500, 2000, 2000 }, 5 }, /* Focused -> Think -> Deadpan -> Judging -> Eye Roll */
    { "2 AM Roast", { 3, 23, 5, 18 },        { 1500, 1800, 2000, 2000 },       4 }, /* Shocked -> Doubletake -> Angry -> Sigh */
    { "Wake Cycle", { 20, 19, 22, 6 },       { 2000, 2500, 1500, 2000 },       4 }, /* Drowsy -> Yawn -> Startle -> Happy */
  };
  int np = (int)(sizeof(P) / sizeof(P[0]));
  emo_preset_i = idx % np;
  emo_seq_n = P[emo_preset_i].n;
  for (int i = 0; i < emo_seq_n; i++) {
    emo_seq[i].emo_idx = P[emo_preset_i].ids[i];
    emo_seq[i].ms = P[emo_preset_i].ms[i];
  }
  if (emo_preset_lbl) set_text(emo_preset_lbl, P[emo_preset_i].name);
}

static void emo_refresh(void) {
  if (!emo_root) return;
  char buf[32];
  snprintf(buf, sizeof buf, "SEQ (%d)", emo_seq_n);
  lv_obj_t *sl = lv_obj_get_child(emo_tab_seq, 0);
  if (sl) set_text(sl, buf);

  lv_obj_set_style_bg_color(emo_tab_faces, lv_color_hex(emo_tab == 0 ? 0xFFB36B : 0x1C1C22), 0);
  lv_obj_t *fl = lv_obj_get_child(emo_tab_faces, 0);
  if (fl) lv_obj_set_style_text_color(fl, lv_color_hex(emo_tab == 0 ? 0x0B0A0C : 0xEAE6DE), 0);

  lv_obj_set_style_bg_color(emo_tab_seq, lv_color_hex(emo_tab == 1 ? 0xFFB36B : 0x1C1C22), 0);
  if (sl) lv_obj_set_style_text_color(sl, lv_color_hex(emo_tab == 1 ? 0x0B0A0C : 0xEAE6DE), 0);

  lv_obj_set_style_bg_color(emo_mode_btn, lv_color_hex(emo_queue_mode ? 0xFFFFFF : 0x26262E), 0);
  lv_obj_set_style_text_color(emo_mode_lbl, lv_color_hex(emo_queue_mode ? 0x0B0A0C : 0xFFB36B), 0);
  set_text(emo_mode_lbl, emo_queue_mode ? "+ QUEUE" : "PLAY 1");

  hidden(emo_grid_wrap, emo_tab != 0);
  hidden(emo_seq_wrap, emo_tab != 1);

  if (emo_loop_lbl) set_text(emo_loop_lbl, emo_loop ? "LOOP: ON" : "LOOP: OFF");

  for (int i = 0; i < EMO_SEQ_MAX; i++) {
    if (i >= emo_seq_n) { hidden(emo_row[i], true); continue; }
    hidden(emo_row[i], false);
    const emo_def_t *d = &EMO_LIST[emo_seq[i].emo_idx % EMO_COUNT];
    char nb[40]; snprintf(nb, sizeof nb, "%d. %s", i + 1, d->name);
    set_text(emo_row_name[i], nb);
    char mb[16]; snprintf(mb, sizeof mb, "%.1fs", emo_seq[i].ms / 1000.f);
    set_text(emo_row_ms[i], mb);
  }
}

static void open_emo(void) {
  if (!emo_root) build_emo();
  emo_playing = false; emo_cd_on = false; emo_single_shot = false;
  if (emo_cd_lbl) hidden(emo_cd_lbl, true);
  cancel_flows(); S.follow = false;
  set_mode(M_EMO);
  emo_refresh();
  hidden(controls, true); hidden(cards_root, true); hidden(hub_root, true);
  hidden(pomo_root, true); hidden(wx_root, true); hidden(sw_root, true);
  hidden(wf_root, true); hidden(pair_root, true);
  hidden(emo_root, false);
  S.last_touch = lv_tick_get();
}

static void emo_fire_idx(int emo_idx, uint32_t now) {
  const emo_def_t *d = &EMO_LIST[emo_idx % EMO_COUNT];
  eye_color(d->eye_key);
  eyes_to(NX_PRE_IDLE, 200, 24, 0, 0, 140, 20);
  nx_eyes_run_exact(&E, d->id, now);
}

static void emo_enter_stage(void) {
  cancel_flows(); S.follow = false;
  set_mode(M_IDLE);
  E.allow_beh = false;
  E.blink_mode = 0;
  hidden(emo_root, true);
  E.rare_req = 0; fx_rare_id = 0;
  nx_sp_snap(&island_a, 0); hidden(island, true);
  hidden(vglow, true); hidden(dawn, true);
  nx_pose2 p; nx_eyes_pose(&E, NX_PRE_IDLE, &p); nx_eyes_snap(&E, &p, 0, 1);
}

static void emo_play_single(int emo_idx) {
  emo_enter_stage();
  emo_playing = true; emo_single_shot = true; emo_cd_on = false;
  uint32_t now = lv_tick_get();
  emo_step_t0 = now; emo_step_ms = 3200;
  emo_fire_idx(emo_idx, now);
}

static void emo_play_seq(bool with_countdown) {
  if (emo_seq_n <= 0) { toast("Add an emotion first", NX_IC_OFF); return; }
  emo_enter_stage();
  emo_playing = true; emo_single_shot = false; emo_play_i = 0;
  uint32_t now = lv_tick_get();
  if (with_countdown) {
    emo_cd_on = true; emo_cd_t0 = now; emo_cd_last = 3;
    for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 0);
    set_text(emo_cd_lbl, "3");
    hidden(emo_cd_lbl, false);
  } else {
    emo_cd_on = false;
    hidden(emo_cd_lbl, true);
    emo_step_t0 = now; emo_step_ms = emo_seq[0].ms;
    emo_fire_idx(emo_seq[0].emo_idx, now);
  }
}

static void emo_stop_to_studio(void) {
  if (!emo_playing) return;
  emo_playing = false; emo_cd_on = false; emo_single_shot = false;
  if (emo_cd_lbl) hidden(emo_cd_lbl, true);
  open_emo();
}

static void emo_tick(uint32_t now) {
  if (!emo_playing) return;
  if (!emo_single_shot && emo_seq_n <= 0) { emo_stop_to_studio(); return; }
  S.last_touch = now; /* prevent 2-min idle screen return while filming */
  if (emo_cd_on) {
    uint32_t el = now - emo_cd_t0;
    int left = 3 - (int)(el / 1000u);
    if (left <= 0) {
      emo_cd_on = false;
      hidden(emo_cd_lbl, true);
      for (int i = 0; i < 2; i++) nx_sp_snap(&E.op[i], 1);
      emo_step_t0 = now; emo_step_ms = emo_seq[0].ms;
      emo_fire_idx(emo_seq[0].emo_idx, now);
    } else if (left != emo_cd_last) {
      emo_cd_last = left;
      char b[4]; snprintf(b, sizeof b, "%d", left);
      set_text(emo_cd_lbl, b);
    }
    return;
  }
  if (emo_single_shot) return; /* hold cleanly on pure black face until user taps */
  if (now - emo_step_t0 >= emo_step_ms) {
    emo_play_i++;
    if (emo_play_i >= emo_seq_n) {
      if (emo_loop) emo_play_i = 0;
      else { emo_stop_to_studio(); return; }
    }
    emo_step_t0 = now;
    emo_step_ms = emo_seq[emo_play_i].ms;
    emo_fire_idx(emo_seq[emo_play_i].emo_idx, now);
  }
}

/* ---- Callbacks ---- */
static void on_emo_grid_btn(lv_event_t *e) {
  int idx = (int)(intptr_t)lv_event_get_user_data(e);
  if (idx < 0 || idx >= EMO_COUNT) return;
  S.last_touch = lv_tick_get();
  haptic(14);
  if (emo_queue_mode) {
    if (emo_seq_n >= EMO_SEQ_MAX) { toast("Max 12 steps", NX_IC_OFF); return; }
    emo_seq[emo_seq_n].emo_idx = (uint8_t)idx;
    emo_seq[emo_seq_n].ms = 2000;
    emo_seq_n++;
    char msg[40]; snprintf(msg, sizeof msg, "#%d %s (2.0s)", emo_seq_n, EMO_LIST[idx].name);
    toast(msg, NX_IC_CHECK);
    emo_refresh();
  } else {
    emo_play_single(idx);
  }
}

static void on_emo_ctrl(lv_event_t *e) {
  int id = (int)(intptr_t)lv_event_get_user_data(e);
  S.last_touch = lv_tick_get();
  haptic(14);
  if (id == 1) { emo_tab = 0; emo_refresh(); }
  else if (id == 2) { emo_tab = 1; emo_refresh(); }
  else if (id == 3) { emo_queue_mode = !emo_queue_mode; emo_refresh(); }
  else if (id == 4) { go_rest(); }
  else if (id == 5) { emo_loop = !emo_loop; emo_refresh(); }
  else if (id == 6) { emo_load_preset(emo_preset_i + 1); emo_refresh(); }
  else if (id == 7) { emo_seq_n = 0; emo_refresh(); }
  else if (id == 8) { emo_play_seq(true); }
  else if (id >= 100 && id < 100 + EMO_SEQ_MAX) {
    int s = id - 100;
    if (s < emo_seq_n && emo_seq[s].ms > 500) { emo_seq[s].ms -= 500; emo_refresh(); }
  } else if (id >= 120 && id < 120 + EMO_SEQ_MAX) {
    int s = id - 120;
    if (s < emo_seq_n && emo_seq[s].ms < 8000) { emo_seq[s].ms += 500; emo_refresh(); }
  } else if (id >= 140 && id < 140 + EMO_SEQ_MAX) {
    int s = id - 140;
    if (s < emo_seq_n) {
      for (int i = s; i < emo_seq_n - 1; i++) emo_seq[i] = emo_seq[i + 1];
      emo_seq_n--;
      emo_refresh();
    }
  }
}

static lv_obj_t *emo_pill(lv_obj_t *p, int w, int h, int x, int y, uint32_t bg, uint32_t fg, const char *txt, int cb_id) {
  lv_obj_t *b = lv_obj_create(p); lv_obj_remove_style_all(b);
  lv_obj_set_size(b, w, h); lv_obj_set_pos(b, x, y);
  lv_obj_set_style_radius(b, h / 2, 0);
  lv_obj_set_style_bg_color(b, lv_color_hex(bg), 0);
  lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0);
  lv_obj_add_flag(b, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(b, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_add_event_cb(b, on_emo_ctrl, LV_EVENT_CLICKED, (void *)(intptr_t)cb_id);
  lv_obj_t *l = mklabel(b, NX_W_SEMIBOLD, 15, lv_color_hex(fg));
  lv_label_set_text(l, txt); lv_obj_center(l);
  return b;
}

static void build_emo(void) {
  emo_root = mk(scr); lv_obj_set_size(emo_root, W, W); lv_obj_set_pos(emo_root, 0, 0);
  lv_obj_set_style_bg_color(emo_root, lv_color_hex(0x070709), 0);
  lv_obj_set_style_bg_opa(emo_root, LV_OPA_COVER, 0);
  lv_obj_add_flag(emo_root, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_remove_flag(emo_root, LV_OBJ_FLAG_SCROLLABLE);

  /* Header tabs */
  lv_obj_t *hdr = mklabel(emo_root, NX_W_SEMIBOLD, 13, lv_color_hex(0xFFB36B));
  lv_label_set_text(hdr, "STUDIO"); lv_obj_set_pos(hdr, 18, 22);
  emo_tab_faces = emo_pill(emo_root, 108, 38, 86, 12, 0xFFB36B, 0x0B0A0C, "34 FACES", 1);
  emo_tab_seq   = emo_pill(emo_root, 100, 38, 202, 12, 0x1C1C22, 0xEAE6DE, "SEQ (3)", 2);
  emo_mode_btn  = emo_pill(emo_root, 96, 38, 310, 12, 0x26262E, 0xFFB36B, "PLAY 1", 3);
  emo_mode_lbl  = lv_obj_get_child(emo_mode_btn, 0);
  emo_pill(emo_root, 46, 38, 418, 12, 0x26262E, 0xFFFFFF, "X", 4);

  /* ---- TAB 0: 34-Emotion scrollable 3-column grid ---- */
  emo_grid_wrap = lv_obj_create(emo_root); lv_obj_remove_style_all(emo_grid_wrap);
  lv_obj_set_size(emo_grid_wrap, W - 20, W - 68); lv_obj_set_pos(emo_grid_wrap, 10, 58);
  lv_obj_set_scroll_dir(emo_grid_wrap, LV_DIR_VER);
  lv_obj_set_scrollbar_mode(emo_grid_wrap, LV_SCROLLBAR_MODE_OFF);
  for (int i = 0; i < EMO_COUNT; i++) {
    int col = i % 3, row = i / 3;
    int bw = 146, bh = 52, gap = 8;
    int bx = 3 + col * (bw + gap), by = 4 + row * (bh + gap);
    lv_obj_t *b = lv_obj_create(emo_grid_wrap); lv_obj_remove_style_all(b);
    lv_obj_set_size(b, bw, bh); lv_obj_set_pos(b, bx, by);
    lv_obj_set_style_radius(b, 14, 0);
    lv_obj_set_style_bg_color(b, lv_color_hex(i < 6 ? 0x261E16 : 0x16161B), 0);
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0);
    lv_obj_set_style_border_width(b, 1, 0);
    lv_obj_set_style_border_color(b, lv_color_hex(i < 6 ? 0xFFB36B : 0x2E2E38), 0);
    lv_obj_add_flag(b, LV_OBJ_FLAG_CLICKABLE); lv_obj_remove_flag(b, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_add_event_cb(b, on_emo_grid_btn, LV_EVENT_CLICKED, (void *)(intptr_t)i);
    lv_obj_t *l = mklabel(b, NX_W_SEMIBOLD, 16, lv_color_hex(i < 6 ? 0xFFB36B : 0xF5F2EC));
    lv_label_set_text(l, EMO_LIST[i].name); lv_obj_center(l);
  }

  /* ---- TAB 1: Ordered Sequence Builder ---- */
  emo_seq_wrap = mk(emo_root); lv_obj_set_size(emo_seq_wrap, W, W - 58); lv_obj_set_pos(emo_seq_wrap, 0, 58);
  emo_seq_list = lv_obj_create(emo_seq_wrap); lv_obj_remove_style_all(emo_seq_list);
  lv_obj_set_size(emo_seq_list, W - 20, 294); lv_obj_set_pos(emo_seq_list, 10, 4);
  lv_obj_set_scroll_dir(emo_seq_list, LV_DIR_VER);
  lv_obj_set_scrollbar_mode(emo_seq_list, LV_SCROLLBAR_MODE_OFF);
  for (int i = 0; i < EMO_SEQ_MAX; i++) {
    lv_obj_t *r = emo_row[i] = lv_obj_create(emo_seq_list); lv_obj_remove_style_all(r);
    lv_obj_set_size(r, W - 28, 48); lv_obj_set_pos(r, 4, i * 54);
    lv_obj_set_style_radius(r, 14, 0);
    lv_obj_set_style_bg_color(r, lv_color_hex(0x16161B), 0);
    lv_obj_set_style_bg_opa(r, LV_OPA_COVER, 0);
    lv_obj_remove_flag(r, LV_OBJ_FLAG_SCROLLABLE);

    emo_row_name[i] = mklabel(r, NX_W_SEMIBOLD, 17, lv_color_hex(0xF5F2EC));
    lv_obj_set_style_text_align(emo_row_name[i], LV_TEXT_ALIGN_LEFT, 0);
    lv_obj_set_pos(emo_row_name[i], 14, 14); lv_obj_set_width(emo_row_name[i], 195);

    emo_pill(r, 42, 34, 212, 7, 0x2A2A34, 0xFFFFFF, "-", 100 + i);
    emo_row_ms[i] = mklabel(r, NX_W_SEMIBOLD, 16, lv_color_hex(0xFFB36B));
    lv_obj_set_size(emo_row_ms[i], 58, 22); lv_obj_set_pos(emo_row_ms[i], 258, 13);
    emo_pill(r, 42, 34, 320, 7, 0x2A2A34, 0xFFFFFF, "+", 120 + i);
    emo_pill(r, 40, 34, 378, 7, 0x3A1E1E, 0xFF8A8A, "x", 140 + i);
  }

  /* Bottom sequence controls */
  lv_obj_t *pb = emo_pill(emo_seq_wrap, 152, 42, 16, 308, 0x23232C, 0xF5F2EC, "Mood Swing", 6);
  emo_preset_lbl = lv_obj_get_child(pb, 0);
  lv_obj_t *lb = emo_pill(emo_seq_wrap, 128, 42, 178, 308, 0x23232C, 0xF5F2EC, "LOOP: OFF", 5);
  emo_loop_lbl = lv_obj_get_child(lb, 0);
  emo_pill(emo_seq_wrap, 148, 42, 316, 308, 0x23232C, 0xFF9A9A, "CLEAR", 7);

  emo_pill(emo_seq_wrap, 448, 52, 16, 358, 0xFFB36B, 0x0B0A0C, "PLAY  (3s COUNTDOWN)", 8);

  /* Countdown label shown cleanly on pure #000000 before step 1 */
  emo_cd_lbl = mklabel(scr, NX_W_SEMIBOLD, 120, lv_color_hex(0xFFB36B));
  place(emo_cd_lbl, 0, W, 170);
  hidden(emo_cd_lbl, true);

  emo_load_preset(0);
  hidden(emo_root, true);
}
