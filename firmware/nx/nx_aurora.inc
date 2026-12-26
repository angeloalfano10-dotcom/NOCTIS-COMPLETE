/* ============================================================ NOCTIS OS — the still glow behind Controls, Alarms and the morning cards
 * Included directly by nx_os.c (zero CMake/overlay changes required for both sim and ESP32-S3 builds).
 * Uses Bayer-dithered RGB565 PSRAM caches for the signature AI-gradient aesthetic at 0 ms/frame. */

#define AURORA_H 220
#define AURORA_Y (W - AURORA_H)
static uint16_t *aurora_buf;
static lv_image_dsc_t aurora_dsc;
static uint32_t aurora_key = 0xFFFFFFFFu;
static lv_obj_t *aurora_img[3]; /* controls, cards, brief */
/* Dual-tone Bayer-dithered bottom aurora glow (inspired by the Talking to AI animation) */
static void aurora_render(lv_color_t c1, lv_color_t c2, float intensity) {
  int q = (int)(clampf(intensity, 0.f, 1.5f) * 32.f);
  if (q <= 0) {
    for (int i = 0; i < 3; i++) if (aurora_img[i]) hidden(aurora_img[i], true);
    aurora_key = 0;
    return;
  }
  uint32_t key = (((uint32_t)c1.red >> 3) << 25) ^ (((uint32_t)c1.green >> 3) << 20) ^ (((uint32_t)c1.blue >> 3) << 15)
               ^ (((uint32_t)c2.red >> 3) << 10) ^ (((uint32_t)c2.green >> 3) << 5) ^ ((uint32_t)c2.blue >> 3)
               ^ ((uint32_t)q * 2654435761u);
  if (key == aurora_key && aurora_buf) {
    for (int i = 0; i < 3; i++) if (aurora_img[i]) hidden(aurora_img[i], false);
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
  for (int i = 0; i < 3; i++) {
    if (aurora_img[i]) {
      hidden(aurora_img[i], false);
      lv_image_set_src(aurora_img[i], &aurora_dsc);
      if (!lv_obj_has_flag(lv_obj_get_parent(aurora_img[i]), LV_OBJ_FLAG_HIDDEN)) lv_obj_invalidate(aurora_img[i]);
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
  /* NOCTIS merge: share the pre-rendered menu light. Interrupting a
   * slide never starts another 105,600-pixel background animation.
   * The greeting has its own light, so hide only its static layer. */
  if (S.m == M_BRIEF && S.brief_i >= 0 && S.brief_i < S.brief_n && !S.brief_kind[S.brief_i]) {
    hidden(aurora_img[2], true);
    return;
  }
  if (S.night_red) { aurora_render(k->aurora_a, k->aurora_b, 0.55f); return; }
  switch (S.m) {
    case M_CONTROLS:
    case M_CARDS:
      aurora_render(k->aurora_a, k->aurora_b, 0.58f);
      break;
    case M_BRIEF: {
      int bk = (S.brief_i >= 0 && S.brief_i < S.brief_n) ? S.brief_kind[S.brief_i] : 0;
      if (bk == 1) aurora_render(wx_is_cool() ? lv_color_hex(0x2878F0) : lv_color_hex(0xFFB347),
                                          wx_is_cool() ? lv_color_hex(0x5E44D6) : lv_color_hex(0xF26A5B), 0.72f);
      else if (bk == 2) aurora_render(lv_color_hex(0x5A58E8), lv_color_hex(0x2A94F0), 0.68f);
      else              aurora_render(lv_color_hex(0x28B8A2), lv_color_hex(0x3B68D8), 0.66f);
      break;
    }
    default: break;
  }
}

static bool wx_is_cool(void) {
  if (!S.wx.valid) return true;
  const char *c = S.wx.cond;
  return strstr(c, "Rain") || strstr(c, "rain") || strstr(c, "Drizzle") || strstr(c, "drizzle") ||
         strstr(c, "Cloud") || strstr(c, "cloud") || strstr(c, "Storm") || strstr(c, "Snow") || strstr(c, "Fog");
}
