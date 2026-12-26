/* ============================================================ NOCTIS OS — Expressive Weather Props & 1/40 Rare Events
 * Included directly by nx_os.c (zero CMake changes required for both PC sim and ESP32-S3).
 * Uses 4x-supersampled flash sprites (nx_fx_art.inc) — 0 B internal RAM / PSRAM for artwork. */

#include "nx_fx_art.inc"

enum { RARE_NONE = 0, RARE_HEART = 1, RARE_STAR = 2, RARE_DIZZY = 3, RARE_METEOR = 4, RARE_BLUSH = 5 };

#define FX_RAIN_N  14
#define FX_SPL_N    4
#define FX_SNOW_N  16
#define FX_WIND_N   6

static uint32_t fx_rare_t0, fx_rare_dur = 4800u;
static uint32_t fx_last_bolt, fx_bolt_end;
static float fx_shades_vy = 0.f;

static lv_obj_t *fx_back;             /* behind eyes: sun glow, rain streaks, snow, wind, clouds */
static lv_obj_t *fx_layer;            /* above eyes: shades, tear, sigh, hearts, stars, spirals, meteor, blush */
static lv_obj_t *fx_sun_im;
static lv_obj_t *fx_shades_im;
static lv_obj_t *fx_cloud_im[2], *fx_cloud_dk_im[2], *fx_bolt_im;
static lv_obj_t *fx_parts;             /* every drop, ripple, flake and gust, drawn by one object */
static lv_obj_t *fx_tear_obj, *fx_sigh_obj;
static lv_obj_t *fx_heart_eye[2], *fx_heart_mini[3];
static lv_obj_t *fx_star_eye[2], *fx_star_mini[2];
static lv_obj_t *fx_spiral_eye[2];
static lv_obj_t *fx_meteor_im;
static lv_obj_t *fx_blush[2];

static struct { float x, y, spd; bool near; } fx_rain[FX_RAIN_N];
static struct { bool on; int x, y; uint32_t t0; } fx_spl[FX_SPL_N];
static struct { float x, y, spd, phase; int sz; } fx_snow[FX_SNOW_N];
static struct { float x, y, spd; int w; } fx_wind[FX_WIND_N];

/* Rain, ripples, snow and wind are drawn straight from their numbers. As 18 LVGL objects, moving each one twice a frame
 * filled LVGL's list of 32 changed areas, and then the whole screen was drawn again every frame. */
#define FX_PART_N 18                    /* FX_RAIN_N + FX_SPL_N */
static struct { bool on; int16_t x, y, w, h; lv_opa_t opa; } fx_part[FX_PART_N];
static int fx_part_wx;                 /* what they are: WX_FX_RAIN, WX_FX_SNOW or WX_FX_WIND */

static void fx_part_area(int i, lv_area_t *a) {
  a->x1 = fx_part[i].x; a->y1 = fx_part[i].y; a->x2 = a->x1 + fx_part[i].w - 1; a->y2 = a->y1 + fx_part[i].h - 1;
}
static void fx_put(int i, bool on, int x, int y, int w, int h, lv_opa_t opa) {
  /* NOCTIS merge: don't keep invalidating the translucent forecast and
   * drawing wind streaks through its text. Keep the weather above the card. */
  if (on && S.m == M_CLOCK && y + h > 278) on = false;
  lv_area_t was, is; bool had = fx_part[i].on;
  if (!had && !on) return;
  if (had && on && fx_part[i].x == x && fx_part[i].y == y && fx_part[i].w == w && fx_part[i].h == h && fx_part[i].opa == opa) return;
  fx_part_area(i, &was);
  fx_part[i].on = on;
  if (on) { fx_part[i].x = (int16_t)x; fx_part[i].y = (int16_t)y; fx_part[i].w = (int16_t)w; fx_part[i].h = (int16_t)h; fx_part[i].opa = opa; }
  fx_part_area(i, &is);
  if (!had) was = is;
  /* the step is small, so one area over where it was and where it is; a drop starting again at the top needs two */
  if (LV_ABS(was.y1 - is.y1) + LV_ABS(was.x1 - is.x1) < 60) {
    is.x1 = LV_MIN(is.x1, was.x1); is.y1 = LV_MIN(is.y1, was.y1); is.x2 = LV_MAX(is.x2, was.x2); is.y2 = LV_MAX(is.y2, was.y2);
  } else lv_obj_invalidate_area(fx_parts, &was);
  lv_obj_invalidate_area(fx_parts, &is);
}
static void fx_parts_clear(void) { for (int i = 0; i < FX_PART_N; i++) fx_put(i, false, 0, 0, 0, 0, 0); }

static void fx_parts_draw(lv_event_t *e) {
  lv_layer_t *layer = lv_event_get_layer(e);
  for (int i = 0; i < FX_PART_N; i++) {
    if (!fx_part[i].on) continue;
    lv_area_t a, seen; fx_part_area(i, &a);
    const lv_area_t *c = &layer->_clip_area;
    seen.x1 = LV_MAX(a.x1, c->x1); seen.y1 = LV_MAX(a.y1, c->y1); seen.x2 = LV_MIN(a.x2, c->x2); seen.y2 = LV_MIN(a.y2, c->y2);
    if (seen.x1 > seen.x2 || seen.y1 > seen.y2) continue;
    if (fx_part_wx == WX_FX_RAIN && i < FX_RAIN_N) {
      lv_draw_image_dsc_t d; lv_draw_image_dsc_init(&d);
      d.src = &nx_fx_dsc_drop; d.opa = fx_part[i].opa; d.recolor_opa = LV_OPA_COVER;
      d.recolor = lv_color_hex(fx_rain[i].near ? 0x94D6FF : 0x476D96);
      lv_draw_image(layer, &d, &a);
    } else {
      lv_draw_rect_dsc_t d; lv_draw_rect_dsc_init(&d);
      d.bg_opa = fx_part[i].opa; d.radius = LV_RADIUS_CIRCLE;
      d.bg_color = lv_color_hex(fx_part_wx == WX_FX_RAIN ? 0x7CC8FF : fx_part_wx == WX_FX_WIND ? 0x90B6D8 : i % 3 == 0 ? 0xFFFFFF : 0xA9D2FF);
      lv_draw_rect(layer, &d, &a);
    }
  }
}

static int fx_detect_weather(void) {
  if (fx_wx_override >= 0) return fx_wx_override;
  if (!S.wx.valid) return WX_FX_NONE;
  const char *c = S.over.weather[0] ? S.over.weather : S.wx.cond;
  if (!c || !c[0]) return WX_FX_NONE;
  if (strstr(c, "Thunder") || strstr(c, "thunder") || strstr(c, "Storm") || strstr(c, "storm")) return WX_FX_STORM;
  if (strstr(c, "Rain") || strstr(c, "rain") || strstr(c, "Drizzle") || strstr(c, "drizzle") || strstr(c, "Shower")) return WX_FX_RAIN;
  if (strstr(c, "Snow") || strstr(c, "snow") || strstr(c, "Sleet") || strstr(c, "Hail")) return WX_FX_SNOW;
  if (strstr(c, "Wind") || strstr(c, "wind") || strstr(c, "Gale") || strstr(c, "Breez")) return WX_FX_WIND;
  if (strstr(c, "Cloud") || strstr(c, "cloud") || strstr(c, "Overcast") || strstr(c, "Fog") || strstr(c, "Mist") || strstr(c, "Haze")) return WX_FX_CLOUD;
  if (strstr(c, "Sun") || strstr(c, "sun") || strstr(c, "Clear") || strstr(c, "clear") || strstr(c, "Fair")) return WX_FX_SUN;
  return WX_FX_NONE;
}

static void fx_start_rare(int id, uint32_t now) {
  fx_rare_id = id;
  fx_rare_t0 = now;
  fx_rare_dur = (id == RARE_METEOR) ? 4200u : (id == RARE_DIZZY) ? 4500u : 4800u;
  nx_eyes_end_beh(&E);
  if (id == RARE_HEART) {
    nx_sp_set(&E.sq, 0.14f, 260, 18); nx_sp_set(&E.lift, 6.f, 220, 18);
    haptic(18);
  } else if (id == RARE_STAR) {
    nx_sp_set(&E.wide, 0.35f, 300, 18); nx_sp_set(&E.lift, 8.f, 220, 18);
    haptic(12);
  } else if (id == RARE_DIZZY) {
    /* Keep both spirals level vertically while they spin in opposite directions! */
    nx_sp_snap(&E.tilt, 0.f);
    haptic(24);
  } else if (id == RARE_METEOR) {
    nx_sp_set(&E.wide, 0.42f, 320, 20);
    nx_sp_snap(&E.gy, -14.f);
    haptic(14);
  } else if (id == RARE_BLUSH) {
    nx_sp_set(&E.lidB, 0.48f, 260, 18); nx_sp_set(&E.lift, 7.f, 220, 18);
    nx_sp_set(&E.sq, 0.16f, 260, 18);
    haptic(16);
  }
}

static void fx_hide_all(void) {
  if (!fx_layer) return;
  hidden(fx_sun_im, true);
  hidden(fx_shades_im, true);
  for (int i = 0; i < 2; i++) { hidden(fx_cloud_im[i], true); hidden(fx_cloud_dk_im[i], true); }
  hidden(fx_bolt_im, true);
  fx_parts_clear();
  hidden(fx_tear_obj, true); hidden(fx_sigh_obj, true);
  for (int i = 0; i < 2; i++) {
    hidden(fx_heart_eye[i], true); hidden(fx_star_eye[i], true);
    hidden(fx_spiral_eye[i], true); hidden(fx_blush[i], true);
  }
  for (int i = 0; i < 3; i++) hidden(fx_heart_mini[i], true);
  for (int i = 0; i < 2; i++) hidden(fx_star_mini[i], true);
  hidden(fx_meteor_im, true);
}

static lv_obj_t *fx_mk_img(lv_obj_t *parent, const lv_image_dsc_t *dsc, bool recolor, lv_color_t col) {
  lv_obj_t *im = lv_image_create(parent);
  lv_obj_remove_flag(im, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_image_set_src(im, dsc);
  lv_obj_set_size(im, dsc->header.w, dsc->header.h);
  if (recolor) {
    lv_obj_set_style_image_recolor_opa(im, LV_OPA_COVER, 0);
    lv_obj_set_style_image_recolor(im, col, 0);
  }
  hidden(im, true);
  return im;
}

static void fx_build(void) {
  /* Background ambient layer sits strictly BEHIND the white eyes (rain/snow/sun never cross over eyes!) */
  fx_back = mk(scr);
  lv_obj_set_size(fx_back, W, W);
  lv_obj_set_style_bg_opa(fx_back, LV_OPA_TRANSP, 0);
  lv_obj_move_background(fx_back);
  lv_obj_move_background(glow_im);   /* the page's glow sits under the rain and clouds */

  /* Foreground prop layer sits right OVER the eyes */
  fx_layer = mk(scr);
  lv_obj_set_size(fx_layer, W, W);
  lv_obj_set_style_bg_opa(fx_layer, LV_OPA_TRANSP, 0);

  /* Smooth radial golden sun halo (zero concentric ring banding!) */
  fx_sun_im = fx_mk_img(fx_back, &nx_fx_dsc_sun_glow, false, lv_color_black());
  lv_obj_set_pos(fx_sun_im, W - nx_fx_dsc_sun_glow.header.w, 0);

  /* Puffy drifting overcast clouds + brooding storm clouds (behind eyes cleanly) */
  for (int i = 0; i < 2; i++) {
    fx_cloud_im[i] = fx_mk_img(fx_back, &nx_fx_dsc_cloud, false, lv_color_black());
    fx_cloud_dk_im[i] = fx_mk_img(fx_back, &nx_fx_dsc_cloud_dark, false, lv_color_black());
    if (i == 1) {
      lv_obj_set_style_image_opa(fx_cloud_im[i], LV_OPA_60, 0);
      lv_obj_set_style_image_opa(fx_cloud_dk_im[i], LV_OPA_70, 0);
    }
  }
  fx_bolt_im = fx_mk_img(fx_back, &nx_fx_dsc_bolt, true, lv_color_hex(0xFFF3B0));

  /* True slanted diagonal raindrop streaks (behind eyes!) */
  for (int i = 0; i < FX_RAIN_N; i++) {
    bool near = (i >= FX_RAIN_N / 2);
    fx_rain[i].x = (float)((i * 73 + 28) % (W - 24));
    fx_rain[i].y = (float)((i * 97) % (W - 40));
    fx_rain[i].spd = near ? (320.f + (i % 4) * 36.f) : (215.f + (i % 3) * 26.f);
    fx_rain[i].near = near;
  }
  for (int i = 0; i < FX_SNOW_N; i++) {
    fx_snow[i].x = (float)((i * 61 + 15) % W);
    fx_snow[i].y = (float)((i * 83) % W);
    fx_snow[i].spd = 26.f + (i % 5) * 11.f;
    fx_snow[i].phase = i * 1.1f;
    fx_snow[i].sz = (i % 3 == 0) ? 7 : ((i % 2 == 0) ? 5 : 3);
  }
  for (int i = 0; i < FX_WIND_N; i++) {
    fx_wind[i].x = (float)((i * 113) % (W + 160)) - 120.f;
    fx_wind[i].y = 66.f + i * 64.f;
    fx_wind[i].spd = 260.f + (i % 3) * 85.f;
    fx_wind[i].w = 54 + (i % 3) * 28;
  }
  memset(fx_part, 0, sizeof fx_part);
  fx_parts = mk(fx_back);
  lv_obj_set_size(fx_parts, W, W);
  lv_obj_add_event_cb(fx_parts, fx_parts_draw, LV_EVENT_DRAW_MAIN, NULL);

  /* Overcast glossy teardrop + soft sigh puff */
  fx_tear_obj = fx_mk_img(fx_layer, &nx_fx_dsc_tear, false, lv_color_black());
  fx_sigh_obj = fx_mk_img(fx_layer, &nx_fx_dsc_sigh, true, lv_color_hex(0xB8C6DE));

  /* Iconic full-coverage Wayfarer sunglasses */
  fx_shades_im = fx_mk_img(fx_layer, &nx_fx_dsc_shades, false, lv_color_black());

  /* Rare Easter-egg sprites */
  for (int i = 0; i < 2; i++) {
    fx_heart_eye[i] = fx_mk_img(fx_layer, &nx_fx_dsc_heart, true, lv_color_hex(0xFF5D7A));
    fx_star_eye[i] = fx_mk_img(fx_layer, &nx_fx_dsc_star, true, lv_color_hex(0xFFE066));
    fx_spiral_eye[i] = fx_mk_img(fx_layer, &nx_fx_dsc_spiral, true, lv_color_hex(0x9BE7FF));
    lv_image_set_pivot(fx_spiral_eye[i], 34, 34);
    fx_blush[i] = fx_mk_img(fx_layer, &nx_fx_dsc_blush, false, lv_color_black());
  }
  for (int i = 0; i < 3; i++) {
    fx_heart_mini[i] = fx_mk_img(fx_layer, &nx_fx_dsc_heart, true, lv_color_hex(0xFF8AA0));
    lv_obj_set_size(fx_heart_mini[i], 20, 18);
    lv_image_set_inner_align(fx_heart_mini[i], LV_IMAGE_ALIGN_STRETCH);
  }
  for (int i = 0; i < 2; i++) {
    fx_star_mini[i] = fx_mk_img(fx_layer, &nx_fx_dsc_star, true, lv_color_hex(0xFFF3B0));
    lv_obj_set_size(fx_star_mini[i], 22, 22);
    lv_image_set_inner_align(fx_star_mini[i], LV_IMAGE_ALIGN_STRETCH);
  }

  /* Continuous silky shooting-star comet streak */
  fx_meteor_im = fx_mk_img(fx_back, &nx_fx_dsc_meteor, false, lv_color_black());

  if (touch) lv_obj_move_foreground(touch);
}

static void fx_step_and_render(float dt, uint32_t now, const nx_eye_draw eyes[2], bool active_idle) {
  if (!fx_layer) return;
  if (emo_playing) active_idle = false;

  if (E.rare_req && active_idle && S.m == M_IDLE) {
    int r = E.rare_req;
    E.rare_req = 0;
    fx_start_rare(r, now);
  } else if (!active_idle) {
    E.rare_req = 0;
  }

  if (!active_idle) {
    fx_hide_all();
    fx_shades_y = -120.f; fx_shades_vy = 0.f; fx_shades_landed = false;
    return;
  }

  /* Expire active rare event cleanly */
  if (fx_rare_id && (uint32_t)(now - fx_rare_t0) >= fx_rare_dur) {
    fx_rare_id = RARE_NONE;
    nx_eyes_end_beh(&E);
  }

  /* Hide weather props during rare special events so hearts/stars/meteor never collide with clouds! */
  /* Weather faces belong to the weather page (or a forced one, for tests): the resting face is just the eyes. */
  int wx = (fx_rare_id == RARE_NONE && (S.m == M_CLOCK || fx_wx_override >= 0)) ? fx_detect_weather() : WX_FX_NONE;
  float t_s = (float)now * 0.001f;

  bool is_sun   = (wx == WX_FX_SUN);
  bool is_cloud = (wx == WX_FX_CLOUD);
  bool is_rain  = (wx == WX_FX_RAIN || wx == WX_FX_STORM);
  bool is_storm = (wx == WX_FX_STORM);
  bool is_snow  = (wx == WX_FX_SNOW);
  bool is_wind  = (wx == WX_FX_WIND);

  /* The weather page has small eyes, so what they wear and what drifts past them shrinks with them. */
  float eye_s = eyes[0].w > 1.f && eyes[0].w < 50.f ? eyes[0].w / 70.f : 1.f;
  if (eye_s < 1.f && fx_wx_override < 0 && is_cloud) {   /* a partly cloudy sky is no reason to mope */
    const char *c = S.over.weather[0] ? S.over.weather : S.wx.cond;
    if (strstr(c, "Partly") || strstr(c, "partly")) is_cloud = false;
  }
  int shade_scale = (int)(256.f * eye_s), cloud_scale = eye_s < 1.f ? 160 : 256;
  if (lv_image_get_scale(fx_shades_im) != shade_scale) lv_image_set_scale(fx_shades_im, shade_scale);
  for (int i = 0; i < 2; i++) if (lv_image_get_scale(fx_cloud_im[i]) != cloud_scale) {
    lv_image_set_scale(fx_cloud_im[i], cloud_scale); lv_image_set_scale(fx_cloud_dk_im[i], cloud_scale);
  }

  /* ----- SUNNY: Smooth radial sun halo + full-coverage Wayfarer sunglasses! ----- */
  hidden(fx_sun_im, !is_sun);
  bool show_shades = is_sun;
  hidden(fx_shades_im, !show_shades);
  if (show_shades) {
    float eye_cx = (eyes[0].x + eyes[1].x) * 0.5f;
    float eye_cy = (eyes[0].y + eyes[1].y) * 0.5f;
    float target_y = eye_cy - 52.f + 2.f * eye_s;   /* the picture is 252x104 and scales about its middle */
    if (!fx_shades_landed) {
      float acc = 420.f * (target_y - fx_shades_y) - 19.f * fx_shades_vy;
      fx_shades_vy += acc * dt;
      fx_shades_y += fx_shades_vy * dt;
      if (fabsf(fx_shades_y - target_y) < 1.2f && fabsf(fx_shades_vy) < 12.f) {
        fx_shades_y = target_y; fx_shades_vy = 0.f; fx_shades_landed = true;
      }
    } else {
      fx_shades_y = target_y;
    }
    pos_if(fx_shades_im, (int)(eye_cx - 126.f), (int)fx_shades_y);
    /* Tuck eyes cleanly inside smoked lenses (zero white poking out below rim!) */
    if (!E.beh_on && !E.pressing) {
      nx_sp_set(&E.sq, 0.30f, 180, 20);
      nx_sp_set(&E.lidT, 0.16f, 140, 18);
      nx_sp_set(&E.lidB, 0.14f, 140, 18);
    }
  } else if (!is_sun) {
    fx_shades_y = -120.f; fx_shades_vy = 0.f; fx_shades_landed = false;
  }

  /* ----- CLOUDY: Volumetric clouds + mopey NOCTIS + glossy teardrop + sigh puff ----- */
  for (int i = 0; i < 2; i++) {
    hidden(fx_cloud_im[i], !is_cloud);
    if (is_cloud) {
      float speed = i == 0 ? 11.f : 6.f;
      int cx = (int)fmodf(t_s * speed + i * 260.f, W + 220.f) - 200;
      int cy = eye_s < 1.f ? (i == 0 ? 0 : 22) : (i == 0 ? 30 : 72);
      pos_if(fx_cloud_im[i], cx, cy + (int)(sinf(t_s * 0.7f + i * 2.f) * 4.f));
    }
  }
  bool sad_mood = is_cloud && !E.pressing && !pd.petted;
  if (sad_mood) {
    if (!E.beh_on) {
      nx_sp_set(&E.lidT, eye_s < 1.f ? 0.22f : 0.42f, 55, 13);
      nx_sp_set(&E.gy, 11.f + sinf(t_s * 0.65f) * 3.f, 48, 12);
      nx_sp_set(&E.sq, -0.06f, 60, 14);
    }
    /* Tapered glossy teardrop sliding gently down left cheek */
    uint32_t tear_cyc = (now - fx_sad_t0) % 6200u;
    if (tear_cyc < 2400u && eye_s >= 1.f) {
      float tp = (float)tear_cyc / 2400.f;
      hidden(fx_tear_obj, false);
      pos_if(fx_tear_obj, (int)(eyes[0].x - 24.f), (int)(eyes[0].y + 18.f + tp * 48.f));
      lv_obj_set_style_image_opa(fx_tear_obj, (lv_opa_t)((1.f - tp * 0.55f) * 245.f), 0);
    } else {
      hidden(fx_tear_obj, true);
    }
    /* Soft sigh puff drifting upward beside right eye (visible right from t=0.4s!) */
    uint32_t sigh_cyc = (now - fx_sad_t0 + 400u) % 5400u;
    if (sigh_cyc < 2200u && eye_s >= 1.f) {
      float sp = (float)sigh_cyc / 2200.f;
      hidden(fx_sigh_obj, false);
      pos_if(fx_sigh_obj, (int)(eyes[1].x + 42.f + sp * 26.f), (int)(eyes[1].y + 12.f - sp * 34.f));
      lv_obj_set_style_image_opa(fx_sigh_obj, (lv_opa_t)(sinf(sp * 3.14159f) * 210.f), 0);
    } else {
      hidden(fx_sigh_obj, true);
    }
  } else {
    hidden(fx_tear_obj, true);
    hidden(fx_sigh_obj, true);
  }

  /* ----- RAIN / STORM: Well-separated storm clouds + slanted rain behind eyes + soft ripples ----- */
  for (int i = 0; i < 2; i++) {
    hidden(fx_cloud_dk_im[i], !is_rain);
    if (is_rain) {
      int cx = (i == 0) ? (int)(148.f + sinf(t_s * 0.55f) * 14.f) : (int)(32.f + sinf(t_s * 0.35f + 1.f) * 12.f);
      int cy = eye_s < 1.f ? ((i == 0) ? 0 : 18) : ((i == 0) ? 26 : 54);
      pos_if(fx_cloud_dk_im[i], cx, cy);
    }
  }
  int part_wx = is_rain ? WX_FX_RAIN : is_snow ? WX_FX_SNOW : is_wind ? WX_FX_WIND : WX_FX_NONE;
  if (part_wx != fx_part_wx) { fx_parts_clear(); fx_part_wx = part_wx; }
  for (int i = 0; i < FX_RAIN_N; i++) {
    if (is_rain) {
      fx_rain[i].y += fx_rain[i].spd * dt;
      fx_rain[i].x -= fx_rain[i].spd * 0.28f * dt; /* matches exact 16° slant of drop sprite! */
      int floor_y = S.m == M_CLOCK ? 270 : W - 22;
      if (fx_rain[i].y > floor_y - (int)nx_fx_dsc_drop.header.h) {
        if (fx_rain[i].near) {
          for (int k = 0; k < FX_SPL_N; k++) {
            if (!fx_spl[k].on) {
              fx_spl[k].on = true;
              fx_spl[k].x = (int)clampf(fx_rain[i].x, 36.f, W - 36.f);
              fx_spl[k].y = floor_y;
              fx_spl[k].t0 = now;
              break;
            }
          }
        }
        fx_rain[i].y = (float)(42 + (i * 19) % 36);
        fx_rain[i].x = (float)((int)(fx_rain[i].x + 211.f) % (W - 20) + 10);
      }
      if (fx_rain[i].x < 0.f) fx_rain[i].x += W;
      fx_put(i, true, (int)fx_rain[i].x, (int)fx_rain[i].y, nx_fx_dsc_drop.header.w, nx_fx_dsc_drop.header.h, fx_rain[i].near ? LV_OPA_90 : LV_OPA_60);
    }
  }
  for (int i = 0; i < FX_SPL_N && is_rain; i++) {
    uint32_t el = now - fx_spl[i].t0;
    if (fx_spl[i].on && el >= 340u) fx_spl[i].on = false;
    float p = fx_spl[i].on ? (float)el / 340.f : 0.f;
    int rw = (int)(10 + p * 30), rh = (int)(3 + p * 3);
    fx_put(FX_RAIN_N + i, fx_spl[i].on, fx_spl[i].x - rw / 2, fx_spl[i].y - rh / 2, rw, rh, (lv_opa_t)((1.f - p) * 145.f));
  }
  if (is_storm) {
    if (!fx_last_bolt || (uint32_t)(now - fx_last_bolt) > 5800u) {
      fx_last_bolt = now;
      fx_bolt_end = now + 220u;
      pos_if(fx_bolt_im, 212 + (int)(sinf(t_s * 3.f) * 24.f), 84);
      if (!E.beh_on) nx_sp_set(&E.wide, 0.55f, 480, 24);
    }
    hidden(fx_bolt_im, (int32_t)(fx_bolt_end - now) <= 0);
  } else {
    hidden(fx_bolt_im, true);
  }
  if (is_rain && !E.beh_on && !E.pressing) {
    nx_sp_set(&E.lidT, 0.22f, 65, 14);
    nx_sp_set(&E.gy, -3.f, 55, 13);
  }

  /* ----- SNOW ----- */
  for (int i = 0; i < FX_SNOW_N; i++) {
    if (is_snow) {
      fx_snow[i].y += fx_snow[i].spd * dt;
      if (fx_snow[i].y > (S.m == M_CLOCK ? 278 : W)) { fx_snow[i].y = -8.f; fx_snow[i].x = (float)((i * 79 + (int)now) % W); }
      int sx = (int)(fx_snow[i].x + sinf(t_s * 1.4f + fx_snow[i].phase) * 14.f);
      if (sx < 0) sx += W; if (sx >= W) sx -= W;
      fx_put(i, true, sx, (int)fx_snow[i].y, fx_snow[i].sz, fx_snow[i].sz, (i % 3 == 0) ? LV_OPA_90 : LV_OPA_60);
    }
  }

  /* ----- WIND ----- */
  for (int i = 0; i < FX_WIND_N; i++) {
    if (is_wind) {
      fx_wind[i].x += fx_wind[i].spd * dt;
      if (fx_wind[i].x > W + 40.f) fx_wind[i].x = -(float)(fx_wind[i].w + 60);
      fx_put(i, true, (int)fx_wind[i].x, (int)fx_wind[i].y, fx_wind[i].w, 2, LV_OPA_60);
    }
  }

  /* ----- 1/40 RARE SPECIAL EASTER EGGS ----- */
  float rp = fx_rare_id ? clampf((float)(now - fx_rare_t0) / (float)fx_rare_dur, 0.f, 1.f) : 0.f;

  /* 1. Heart Eyes */
  bool r_heart = (fx_rare_id == RARE_HEART);
  for (int i = 0; i < 2; i++) {
    hidden(fx_heart_eye[i], !r_heart);
    if (r_heart) {
      hidden(EO[i].win, true); hidden(EO[i].arc, true);
      float beat = 1.f + 0.14f * fabsf(sinf(t_s * 6.5f));
      int hw = (int)(68.f * beat), hh = (int)(62.f * beat);
      size_if(fx_heart_eye[i], hw, hh);
      lv_image_set_inner_align(fx_heart_eye[i], LV_IMAGE_ALIGN_STRETCH);
      pos_if(fx_heart_eye[i], (int)(eyes[i].x - hw / 2.f), (int)(eyes[i].y - hh / 2.f));
    }
  }
  for (int i = 0; i < 3; i++) {
    hidden(fx_heart_mini[i], !r_heart);
    if (r_heart) {
      float f = fmodf(rp * 2.1f + i * 0.33f, 1.f);
      int mx = (int)(CX + (i - 1) * 112 + sinf(f * 6.28f + i) * 12.f);
      int my = (int)(164.f - f * 92.f);
      pos_if(fx_heart_mini[i], mx - 10, my - 9);
      lv_obj_set_style_image_opa(fx_heart_mini[i], (lv_opa_t)((1.f - f * 0.85f) * 240.f), 0);
    }
  }

  /* 2. Razor-sharp concave 4-point Sparkle Star Eyes (harmonized pulse!) */
  bool r_star = (fx_rare_id == RARE_STAR);
  for (int i = 0; i < 2; i++) {
    hidden(fx_star_eye[i], !r_star);
    if (r_star) {
      hidden(EO[i].win, true); hidden(EO[i].arc, true);
      float tw = 0.94f + 0.10f * sinf(t_s * 7.5f + i * 0.18f);
      int sz = (int)(70.f * tw);
      size_if(fx_star_eye[i], sz, sz);
      lv_image_set_inner_align(fx_star_eye[i], LV_IMAGE_ALIGN_STRETCH);
      pos_if(fx_star_eye[i], (int)(eyes[i].x - sz / 2.f), (int)(eyes[i].y - sz / 2.f));
    }
  }
  for (int i = 0; i < 2; i++) {
    hidden(fx_star_mini[i], !r_star);
    if (r_star) {
      int sx = i ? (CX + 136) : (CX - 158);
      int sy = (int)(140.f + sinf(t_s * 5.f + i * 2.1f) * 14.f);
      pos_if(fx_star_mini[i], sx, sy);
    }
  }

  /* 3. Level Spinning Dizzy Spirals */
  bool r_dizzy = (fx_rare_id == RARE_DIZZY);
  for (int i = 0; i < 2; i++) {
    hidden(fx_spiral_eye[i], !r_dizzy);
    if (r_dizzy) {
      hidden(EO[i].win, true); hidden(EO[i].arc, true);
      float level_y = (eyes[0].y + eyes[1].y) * 0.5f;
      pos_if(fx_spiral_eye[i], (int)(eyes[i].x - 34.f), (int)(level_y - 34.f));
      int deg10 = (int)((i ? -1 : 1) * t_s * 3400.f) % 3600;
      lv_image_set_rotation(fx_spiral_eye[i], deg10);
      nx_sp_set(&E.gx, sinf(t_s * 4.5f) * 10.f, 180, 18);
      nx_sp_set(&E.gy, cosf(t_s * 4.5f) * 6.f, 180, 18);
    }
  }

  /* 4. Continuous Silky Shooting-Star Comet Fly-By (eyes track it skyward!) */
  bool r_meteor = (fx_rare_id == RARE_METEOR);
  hidden(fx_meteor_im, !r_meteor);
  if (r_meteor) {
    float mp = clampf(rp * 1.45f, 0.f, 1.f);
    int mx = (int)(-150.f + mp * 640.f);
    int my = (int)(152.f - mp * 82.f);
    pos_if(fx_meteor_im, mx, my);
    float head_x = (float)(mx + 152);
    nx_sp_set(&E.gx, clampf((head_x - CX) * 0.16f, -32.f, 32.f), 210, 20);
    nx_sp_set(&E.gy, -18.f, 190, 18);
  }

  /* 5. Soft Feathered Warm Coral Blush */
  bool r_blush = (fx_rare_id == RARE_BLUSH);
  for (int i = 0; i < 2; i++) {
    hidden(fx_blush[i], !r_blush);
    if (r_blush) {
      pos_if(fx_blush[i], (int)(eyes[i].x + (i ? 2.f : -66.f)), (int)(eyes[i].y + 16.f));
    }
  }
}
