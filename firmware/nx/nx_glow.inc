/* ============================================================ NOCTIS OS — the flowing glow
 * Included directly by nx_os.c. The dome of light from the AI screen, larger and slowly moving: behind a ringing alarm,
 * the greeting after it and the big clock. The shape is worked out once, one byte a pixel; each step only makes a new
 * colour table and looks every pixel up in it, so the light can breathe without any gradient maths per frame. */

#define GLOW_H 280
#define GLOW_Y (W - GLOW_H)
#define GLOW_STOPS 7
enum { GLOW_NONE, GLOW_WAKE, GLOW_DAY, GLOW_EVENING, GLOW_NIGHT, GLOW_RED,
       GLOW_WX_SUN, GLOW_WX_RAIN, GLOW_WX_CLOUD, GLOW_WX_STORM, GLOW_WX_SNOW, GLOW_EVENT, GLOW_FREE, GLOW_KINDS };
/* from the dark edge of the dome to its brightest point at the bottom of the screen */
static const uint32_t GLOW_RAMP[GLOW_KINDS][GLOW_STOPS] = {
  {0, 0, 0, 0, 0, 0, 0},
  {0x000000, 0x1A0B38, 0x55259A, 0xB93A90, 0xF0585C, 0xFF8444, 0xFFB46C},   /* waking: violet, rose, coral, lamp amber */
  {0x000000, 0x081436, 0x123C9C, 0x2A6CF0, 0x5468FC, 0x7C6CFF, 0xB08CFF},   /* day: the listening blue into violet */
  {0x000000, 0x160B36, 0x442296, 0x8636C4, 0xCC4498, 0xF86C5C, 0xFFA070},   /* evening: violet into coral */
  {0x000000, 0x080A24, 0x141A4C, 0x262C7C, 0x3C3CA0, 0x5650BC, 0x7C74D0},   /* night: dim indigo */
  {0x000000, 0x140302, 0x2C0705, 0x4A0C08, 0x68120C, 0x861811, 0xA02018},   /* red night mode */
  /* the weather page takes the colour of the sky, the calendar page of the day ahead */
  {0x000000, 0x1E0810, 0x561828, 0xA03450, 0xE8556D, 0xFA8A68, 0xFFC46B},   /* clear and partly cloudy: rose into gold */
  {0x000000, 0x040C28, 0x0C2866, 0x1746A8, 0x1D5FD6, 0x2A9CD8, 0x3FE0D0},   /* rain, and wind: deep blue into teal */
  {0x000000, 0x0C1024, 0x222C56, 0x3A4A86, 0x5468A8, 0x7C90C4, 0xAEC4E0},   /* cloud and fog: slate blue */
  {0x000000, 0x10082A, 0x261456, 0x3E2288, 0x5A34B8, 0x7C58D8, 0xB49CFF},   /* storm: heavy violet */
  {0x000000, 0x081430, 0x183466, 0x2C5CA0, 0x4C8CD0, 0x84C0EC, 0xD4F0FF},   /* snow: ice */
  {0x000000, 0x0E0830, 0x241668, 0x3A26A8, 0x4B3BD6, 0x7462F0, 0xA98BFF},   /* something on the calendar: violet */
  {0x000000, 0x1E0824, 0x4C1650, 0x842878, 0xB83E8C, 0xE46A84, 0xFF9E7A},   /* a free day: plum into peach */
};
static uint8_t *glow_field;
static uint16_t *glow_buf, *glow_lut;                      /* the table: 16 dither steps of 256 levels */
static lv_image_dsc_t glow_dsc;
static lv_obj_t *glow_im;
static int glow_kind, glow_shown;
static float glow_amt, glow_mix[GLOW_STOPS][3];
static uint32_t glow_last;

/* NOCTIS merge: spread the expensive first-use geometry across the boot
 * animation. An alarm or a real page can finish any remaining rows immediately.
 * Never expose the image until its complete field is available. */
static bool glow_prepare(int rows) {
  static int built;
  if (glow_buf) return true;
  if (!glow_field) glow_field = nx_big((size_t)W * GLOW_H);
  if (!glow_field) return false;
  int end = LV_MIN(built + rows, GLOW_H);
  for (int y = built; y < end; y++) {
    float dy = (float)(GLOW_H - 1 - y) / (float)GLOW_H;
    for (int x = 0; x < W; x++) {
      /* two overlapping lights, like the AI glow, close enough to read as one dome */
      float a = ((float)x - 158.f) / 372.f, c = ((float)x - 322.f) / 372.f, h = dy * dy * 1.04f;
      float p = 1.f - a * a - h, q = 1.f - c * c - h;
      if (p < 0) p = 0; if (q < 0) q = 0;
      float v = p * p * .59f + q * q * .59f;
      glow_field[y * W + x] = (uint8_t)clampf(v * 252.f + (float)BAYER8[y & 7][x & 7] / 64.f, 0, 255);
    }
  }
  built = end;
  if (built != GLOW_H) return false;
  if (!glow_lut) glow_lut = nx_big(16 * 256 * 2);
  if (!glow_lut) return false;
  uint16_t *b = nx_big((size_t)W * GLOW_H * 2);
  if (!b) return false;
  glow_dsc.header.magic = LV_IMAGE_HEADER_MAGIC; glow_dsc.header.cf = LV_COLOR_FORMAT_RGB565;
  glow_dsc.header.w = W; glow_dsc.header.h = GLOW_H; glow_dsc.header.stride = W * 2;
  glow_dsc.data_size = W * GLOW_H * 2; glow_dsc.data = (const uint8_t *)b;
  glow_buf = b;
  return true;
}

static void glow_table(float amt, float t) {
  float swell = 1.f + .055f * sinf(t * 1.25f), drift = .03f * sinf(t * .57f);
  for (int i = 0; i < 256; i++) {
    float u = (float)i / 255.f;
    u = u * amt * swell + drift * u * (1.f - u) * 4.f;
    u = clampf(u, 0, 1) * (GLOW_STOPS - 1);
    int s = (int)u; if (s > GLOW_STOPS - 2) s = GLOW_STOPS - 2;
    float f = u - (float)s, c[3];
    for (int j = 0; j < 3; j++) c[j] = glow_mix[s][j] + (glow_mix[s + 1][j] - glow_mix[s][j]) * f;
    bool dark = c[0] + c[1] + c[2] < 5.f;                  /* pure black stays black, no speckle */
    for (int d = 0; d < 16; d++) {
      float o = dark ? 0.f : ((float)d + .5f) / 16.f;
      int r = (int)(c[0] * 31.f / 255.f + o), g = (int)(c[1] * 63.f / 255.f + o), b = (int)(c[2] * 31.f / 255.f + o);
      if (r > 31) r = 31; if (g > 63) g = 63; if (b > 31) b = 31;
      glow_lut[d << 8 | i] = dark ? 0 : (uint16_t)(r << 11 | g << 5 | b);
    }
  }
}
static void glow_paint(uint16_t *out, int h) {
  static const uint8_t B4[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};
  for (int y = 0; y < h; y++) {
    const uint8_t *in = glow_field + (y * (GLOW_H - 1) / (h - 1)) * W, *bay = B4[y & 3];
    const uint16_t *l[4] = {glow_lut + (bay[0] << 8), glow_lut + (bay[1] << 8), glow_lut + (bay[2] << 8), glow_lut + (bay[3] << 8)};
    uint16_t *o = out + y * W;
    for (int x = 0; x < W; x += 4, in += 4, o += 4) { o[0] = l[0][in[0]]; o[1] = l[1][in[1]]; o[2] = l[2][in[2]]; o[3] = l[3][in[3]]; }
  }
}

static int glow_for_hour(void) {
  if (S.night_red) return GLOW_RED;
  nx_phase ph = cur_phase();
  if (ph == NX_PH_NIGHT) return GLOW_NIGHT;
  if (ph == NX_PH_EVENING) return GLOW_EVENING;
  struct tm t; now_tm(&t);
  return t.tm_hour < 10 ? GLOW_WAKE : GLOW_DAY;
}

static int glance_kind(void) {   /* 0 time, 1 calendar, 2 weather, -1 no tap page open */
  return S.m == M_CLOCK && S.glance_i >= 0 && S.glance_i < S.glance_n ? S.glance_seq[S.glance_i] : -1;
}
static int glow_for_page(int page) {
  if (S.night_red) return GLOW_RED;
  if (cur_phase() == NX_PH_NIGHT) return GLOW_NIGHT;   /* a dark room stays dim, whatever the sky does */
  if (page == 1) { struct tm t; now_tm(&t); nx_event ev; int d, left; return next_event(&t, &ev, &d, &left) && d == 0 ? GLOW_EVENT : GLOW_FREE; }
  if (!S.wx.valid) return GLOW_WX_CLOUD;
  switch (fx_detect_weather()) {
    case WX_FX_RAIN: case WX_FX_WIND: return GLOW_WX_RAIN;
    case WX_FX_STORM: return GLOW_WX_STORM;
    case WX_FX_SNOW: return GLOW_WX_SNOW;
    case WX_FX_CLOUD: {   /* "Partly cloudy" still has the sun in it */
      const char *c = S.over.weather[0] ? S.over.weather : S.wx.cond;
      return strstr(c, "Partly") || strstr(c, "partly") ? GLOW_WX_SUN : GLOW_WX_CLOUD;
    }
    default: return GLOW_WX_SUN;
  }
}
static void glow_step(uint32_t now) {
  static int cached_clock;
  bool warm = S.m == M_BOOT;
  if (warm && (cached_clock || !glow_prepare(14))) return;
  int want = GLOW_NONE;
  if (S.m == M_ALARM) want = GLOW_WAKE;
  else if (S.m == M_BRIEF && S.brief_i >= 0 && S.brief_i < S.brief_n && S.brief_kind[S.brief_i] == 0) want = glow_from_ring ? GLOW_WAKE : glow_for_hour();
  else if (warm || glance_kind() == 0) want = glow_for_hour();
  else if (glance_kind() > 0) want = glow_for_page(glance_kind());
  else if (S.m == M_HELLO) want = GLOW_DAY;
  if (want == GLOW_NONE) { glow_kind = GLOW_NONE; glow_amt = 0; hidden(glow_im, true); return; }
  /* NOCTIS merge: keep the current 134,400-pixel light while Stop fills
   * and the greeting lands. The eyes and progress bar still animate. */
  if (glow_kind == want && ((S.m == M_ALARM && stop_holding) ||
      (S.m == M_BRIEF && glow_from_ring && (int32_t)(now - glow_resume) < 0))) return;
  /* NOCTIS merge: keep a still clock dome in the existing image. The alarm,
   * greeting and onboarding share this buffer and invalidate the cache on use. */
  bool clock = warm || S.m == M_CLOCK;
  if (clock && cached_clock == want && glow_shown) {
    hidden(glow_im, false);
    return;
  }
  if (!glow_prepare(GLOW_H)) return;
  bool fresh = clock || glow_kind == GLOW_NONE;
  uint32_t el = now - glow_last;
  if (!fresh && el < 90u) return;                          /* 11 steps a second: slow light, and the alarm's sound comes first */
  glow_last = now;
  if (fresh || el > 500u) el = 90u;
  for (int i = 0; i < GLOW_STOPS; i++) {
    uint32_t c = GLOW_RAMP[want][i];
    for (int j = 0; j < 3; j++) { float v = (float)(c >> (16 - 8 * j) & 255); glow_mix[i][j] = fresh ? v : glow_mix[i][j] + (v - glow_mix[i][j]) * .25f; }
  }
  glow_kind = want;
  float full = S.m == M_ALARM ? 1.f : glance_kind() == 0 ? .86f : .74f;    /* lower where words sit on it */
  glow_amt += (full - glow_amt) * (1.f - expf(-(float)el / (S.m == M_ALARM ? 900.f : 260.f)));
  if (clock) glow_amt = full;
  glow_table(glow_amt, (float)(now % 600000u) * .001f);
  glow_paint(glow_buf, GLOW_H);
  cached_clock = clock ? want : GLOW_NONE;
  if (clock) { glow_kind = GLOW_NONE; glow_amt = 0; }
  lv_image_cache_drop(&glow_dsc);
  if (!glow_shown) { glow_shown = 1; lv_image_set_src(glow_im, &glow_dsc); }
  if (warm) return;  /* First visible frame is still the clock. */
  hidden(glow_im, false);
  lv_obj_invalidate(glow_im);
}

/* The same light, still and low, along the bottom of the settings pages (ui_page). */
const lv_image_dsc_t *nx_page_glow(void) {
  enum { H = 176 };
  static lv_image_dsc_t dsc; static uint16_t *buf; static int made = -1;
  if (!S.ready || !glow_prepare(GLOW_H)) return NULL;
  int kind = S.night_red ? GLOW_RED : cur_phase() == NX_PH_NIGHT ? GLOW_NIGHT : GLOW_DAY;
  if (!buf && !(buf = nx_big((size_t)W * H * 2))) return NULL;
  if (made != kind) {
    float keep[GLOW_STOPS][3]; memcpy(keep, glow_mix, sizeof keep);
    for (int i = 0; i < GLOW_STOPS; i++) for (int j = 0; j < 3; j++) glow_mix[i][j] = (float)(GLOW_RAMP[kind][i] >> (16 - 8 * j) & 255);
    glow_table(.62f, 0); glow_paint(buf, H);               /* the whole dome, squeezed */
    memcpy(glow_mix, keep, sizeof keep);
    dsc = glow_dsc; dsc.header.h = H; dsc.data_size = W * H * 2; dsc.data = (const uint8_t *)buf;
    lv_image_cache_drop(&dsc);
    made = kind;
  }
  return &dsc;
}
