#include "nx_theme.h"
#include "nx_fast.h"
#include <string.h>
#include <stdlib.h>

#define C(h) lv_color_hex(h)
static nx_colors WHITE, WARM, NIGHT_RED; static bool pal_init;
static void pal(void) {
  if (pal_init) return; pal_init = true;
  WHITE = (nx_colors){
    .scr = C(0x000000), .fg = C(0xFFFFFF), .fg2 = C(0xB0B0B6), .fg3 = C(0x5C5C62),
    .acc = C(0xFF9F0A), .acc_ink = C(0x0A0A0E),
    .tile = C(0x181820), .surface2 = C(0x292830), .border = C(0x313039),
    .night_fg = C(0x8F887D), .night_fg2 = C(0x6E685F),
    .dot_off = C(0x393842), .edge = C(0x5AC8FA),
    .amber = C(0xFFB36B), .indigo = C(0x8E7BFF), .sage = C(0x5AC8FA), .coral = C(0xFF7A70),
    .teal = C(0x4EE2C0), .red = C(0xFF453A), .green = C(0x30D158),
    .edge_listen = C(0x38A3FF), .edge_speak = C(0xFF9F43),
    .aurora_a = C(0x1E6FFF), .aurora_b = C(0x6B4CE6), .aurora_c = C(0xFF7E5F), .rim = C(0x393842),
    .eye = {C(0xFFFFFF), C(0xFFF1E2), C(0x8E8E93), C(0xFFFFFF), C(0xFFF4D4), C(0xDCEBFF), C(0xFFE0EB), C(0xE8E3FF)} };
  WARM = (nx_colors){
    .scr = C(0x000000), .fg = C(0xFAF6F0), .fg2 = C(0xC6B9A8), .fg3 = C(0x6D6256),
    .acc = C(0xFFA94D), .acc_ink = C(0x0E0B09),
    .tile = C(0x151115), .surface2 = C(0x211A20), .border = C(0x3A2E38),
    .night_fg = C(0xB89364), .night_fg2 = C(0x7A664D),
    .dot_off = C(0x342B30), .edge = C(0xFF9F0A),
    .amber = C(0xFFB36B), .indigo = C(0xA194FF), .sage = C(0x6EC4A7), .coral = C(0xFF7E67),
    .teal = C(0x64D2FF), .red = C(0xFF453A), .green = C(0x32D74B),
    .edge_listen = C(0x64D2FF), .edge_speak = C(0xFF9F43),
    .aurora_a = C(0xE67E22), .aurora_b = C(0x7A3EC8), .aurora_c = C(0xFF6B6B), .rim = C(0x4D3B48),
    .eye = {C(0xFFF3E2), C(0xF6E6D0), C(0xA88459), C(0xFFF3E2), C(0xFFE8C2), C(0xE7DCFF), C(0xFFD6CC), C(0xFFF3E2)} };
  NIGHT_RED = (nx_colors){
    .scr = C(0x000000), .fg = C(0xFF3B30), .fg2 = C(0x9E241E), .fg3 = C(0x52120F),
    .acc = C(0xFF3B30), .acc_ink = C(0x000000),
    .tile = C(0x160505), .surface2 = C(0x240908), .border = C(0x3D100E),
    .night_fg = C(0xD8241C), .night_fg2 = C(0x7A1612),
    .dot_off = C(0x330B0A), .edge = C(0xFF3B30),
    .amber = C(0xFF3B30), .indigo = C(0xCC2920), .sage = C(0xD8241C), .coral = C(0xFF453A),
    .teal = C(0xD8241C), .red = C(0xFF3B30), .green = C(0xCC2920),
    .edge_listen = C(0xFF3B30), .edge_speak = C(0xD8241C),
    .aurora_a = C(0x7A120D), .aurora_b = C(0x4A0906), .aurora_c = C(0xA01C16), .rim = C(0x4E1512),
    .eye = {C(0xD8241C), C(0xB81E17), C(0x8C1712), C(0xFF3B30), C(0xFF453A), C(0xFF3B30), C(0xFF453A), C(0xD8241C)} };
}
const nx_colors *nx_colors_for(nx_theme_id t) { pal(); return t == NX_THEME_WARM ? &WARM : &WHITE; }
const nx_colors *nx_colors_night_red(void) { pal(); return &NIGHT_RED; }

lv_color_t nx_mix(lv_color_t a, lv_color_t b, float t) {
  if (t < 0) t = 0; if (t > 1) t = 1;
  return lv_color_make((uint8_t)(a.red + (b.red - a.red) * t), (uint8_t)(a.green + (b.green - a.green) * t), (uint8_t)(a.blue + (b.blue - a.blue) * t));
}

/* ---- fonts ---- */
#ifdef ESP_PLATFORM
extern const uint8_t f0s[] asm("_binary_font_light_ttf_start");    extern const uint8_t f0e[] asm("_binary_font_light_ttf_end");
extern const uint8_t f1s[] asm("_binary_font_regular_ttf_start");  extern const uint8_t f1e[] asm("_binary_font_regular_ttf_end");
extern const uint8_t f2s[] asm("_binary_font_medium_ttf_start");   extern const uint8_t f2e[] asm("_binary_font_medium_ttf_end");
extern const uint8_t f3s[] asm("_binary_font_semibold_ttf_start"); extern const uint8_t f3e[] asm("_binary_font_semibold_ttf_end");
#define FD(i) (i == 0 ? f0s : i == 1 ? f1s : i == 2 ? f2s : f3s)
#define FL(i) (size_t)((i == 0 ? f0e : i == 1 ? f1e : i == 2 ? f2e : f3e) - FD(i))
#else
extern const unsigned char nx_ttf_0[], nx_ttf_1[], nx_ttf_2[], nx_ttf_3[]; extern const unsigned nx_ttf_0_len, nx_ttf_1_len, nx_ttf_2_len, nx_ttf_3_len;
#define FD(i) (i == 0 ? nx_ttf_0 : i == 1 ? nx_ttf_1 : i == 2 ? nx_ttf_2 : nx_ttf_3)
#define FL(i) (size_t)(i == 0 ? nx_ttf_0_len : i == 1 ? nx_ttf_1_len : i == 2 ? nx_ttf_2_len : nx_ttf_3_len)
#endif

#define NFONT 64
static struct { int w, px; lv_font_t *f; } cache[NFONT]; static int ncache;
const lv_font_t *nx_font(int w, int px) {
  for (int i = 0; i < ncache; i++) if (cache[i].w == w && cache[i].px == px) return cache[i].f;
  /* NOCTIS merge: a font that isn't kept is made again on every redraw and never freed. That ate the UI's memory and
   * ~35 KB of internal RAM once the sizes in use outgrew the table, so a full table hands out the nearest size it has. */
  if (ncache == NFONT) {
    int best = 0;
    for (int i = 1; i < NFONT; i++)
      if (abs(cache[i].px - px) * 4 + abs(cache[i].w - w) < abs(cache[best].px - px) * 4 + abs(cache[best].w - w)) best = i;
    LV_LOG_WARN("font table full (%d): raise NFONT", NFONT);
    return cache[best].f;
  }
  lv_font_t *f = lv_tiny_ttf_create_data(FD(w), FL(w), px);
  if (!f) return &lv_font_montserrat_14;
  cache[ncache].w = w; cache[ncache].px = px; cache[ncache].f = f; ncache++;
  return f;
}

/* ---- icons (4x-supersampled A8 alpha bitmaps — Lucide/SF-Symbols quality, 1 LVGL object per icon!) ---- */
#include "nx_icons.inc"

void nx_icon_set_kind(nx_icon *ic, nx_icon_kind k) {
  if (!ic || !ic->root) return;
  if (ic->kind == k && lv_image_get_src(ic->root)) return;
  ic->kind = k;
  lv_image_set_src(ic->root, NX_ICON_DSC[k]);
}

void nx_icon_create(nx_icon *ic, lv_obj_t *parent, nx_icon_kind k, int size) {
  memset(ic, 0, sizeof *ic);
  ic->size = size;
  ic->kind = (nx_icon_kind)-1;
  lv_obj_t *im = lv_image_create(parent);
  lv_obj_remove_flag(im, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_size(im, size, size);
  lv_image_set_inner_align(im, LV_IMAGE_ALIGN_STRETCH);
  lv_obj_set_style_image_recolor_opa(im, LV_OPA_COVER, 0);
  ic->root = im;
  nx_icon_set_kind(ic, k);
}

void nx_icon_color(nx_icon *ic, lv_color_t c, lv_color_t cutout) {
  (void)cutout;
  if (!ic || !ic->root) return;
  if (ic->has_col && lv_color_eq(ic->col, c)) return;
  ic->col = c;
  ic->has_col = true;
  lv_obj_set_style_image_recolor(ic->root, c, 0);
}

const lv_image_dsc_t *nx_wx_hero_dsc(void) { return &nx_ic_dsc_wx_hero; }
