#include "nx_theme.h"
#include "nx_fast.h"
#include <string.h>

#define C(h) lv_color_hex(h)
static nx_colors WHITE, WARM, NIGHT_RED; static bool pal_init;
static void pal(void) {
  if (pal_init) return; pal_init = true;
  WHITE = (nx_colors){
    .scr = C(0x000000), .fg = C(0xF5F5F7), .fg2 = C(0xA8A8B8), .fg3 = C(0x565668),
    .acc = C(0xFF9F0A), .acc_ink = C(0x0A0A0E),
    .tile = C(0x11111A), .surface2 = C(0x1B1A28), .border = C(0x2E2C44),
    .night_fg = C(0x8F887D), .night_fg2 = C(0x6E685F),
    .dot_off = C(0x272736), .dawn = C(0xFF9D48), .dawn_mid = C(0xFFD2A2), .edge = C(0x5AC8FA),
    .amber = C(0xFFB347), .indigo = C(0x8E7BFF), .sage = C(0x5AC8FA), .coral = C(0xFF7A70),
    .teal = C(0x4EE2C0), .red = C(0xFF453A), .green = C(0x34D399),
    .edge_listen = C(0x38A3FF), .edge_speak = C(0xFF9F43),
    .aurora_a = C(0x1E6FFF), .aurora_b = C(0x6B4CE6), .aurora_c = C(0xFF7E5F), .rim = C(0x3C3A5C),
    .eye = {C(0xFFFFFF), C(0xFFF1E2), C(0x8E8E93), C(0xFFFFFF), C(0xFFF4D4), C(0xDCEBFF), C(0xFFE0EB), C(0xE8E3FF)} };
  WARM = (nx_colors){
    .scr = C(0x000000), .fg = C(0xFAF6F0), .fg2 = C(0xC6B9A8), .fg3 = C(0x6D6256),
    .acc = C(0xFFA94D), .acc_ink = C(0x0E0B09),
    .tile = C(0x151115), .surface2 = C(0x211A20), .border = C(0x3A2E38),
    .night_fg = C(0xB89364), .night_fg2 = C(0x7A664D),
    .dot_off = C(0x342B30), .dawn = C(0xFF9D48), .dawn_mid = C(0xFFD2A2), .edge = C(0xFF9F0A),
    .amber = C(0xFFB347), .indigo = C(0xA194FF), .sage = C(0x6EC4A7), .coral = C(0xFF7E67),
    .teal = C(0x64D2FF), .red = C(0xFF453A), .green = C(0x32D74B),
    .edge_listen = C(0x64D2FF), .edge_speak = C(0xFF9F43),
    .aurora_a = C(0xE67E22), .aurora_b = C(0x7A3EC8), .aurora_c = C(0xFF6B6B), .rim = C(0x4D3B48),
    .eye = {C(0xFFF3E2), C(0xF6E6D0), C(0xA88459), C(0xFFF3E2), C(0xFFE8C2), C(0xE7DCFF), C(0xFFD6CC), C(0xFFF3E2)} };
  NIGHT_RED = (nx_colors){
    .scr = C(0x000000), .fg = C(0xFF3B30), .fg2 = C(0x9E241E), .fg3 = C(0x52120F),
    .acc = C(0xFF3B30), .acc_ink = C(0x000000),
    .tile = C(0x160505), .surface2 = C(0x240908), .border = C(0x3D100E),
    .night_fg = C(0xD8241C), .night_fg2 = C(0x7A1612),
    .dot_off = C(0x330B0A), .dawn = C(0xFF3B30), .dawn_mid = C(0xCC2920), .edge = C(0xFF3B30),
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

#define NFONT 40
static struct { int w, px; lv_font_t *f; } cache[NFONT]; static int ncache;
const lv_font_t *nx_font(int w, int px) {
  for (int i = 0; i < ncache; i++) if (cache[i].w == w && cache[i].px == px) return cache[i].f;
  lv_font_t *f = lv_tiny_ttf_create_data(FD(w), FL(w), px);
  if (!f) return &lv_font_montserrat_14;
  if (ncache < NFONT) { cache[ncache].w = w; cache[ncache].px = px; cache[ncache].f = f; ncache++; }
  return f;
}

/* ---- icons (24-unit grid) ---- */
static lv_obj_t *prim(lv_obj_t *p) { lv_obj_t *o = lv_obj_create(p); lv_obj_remove_style_all(o); lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE); return o; }
static void circ(lv_obj_t *o, float cx, float cy, float r, float s, bool ring, float bw) {
  lv_obj_set_size(o, (int)(r * 2 * s + .5f), (int)(r * 2 * s + .5f)); lv_obj_set_pos(o, (int)((cx - r) * s + .5f), (int)((cy - r) * s + .5f));
  lv_obj_set_style_radius(o, LV_RADIUS_CIRCLE, 0);
  if (ring) { lv_obj_set_style_bg_opa(o, LV_OPA_TRANSP, 0); lv_obj_set_style_border_width(o, (int)(bw * s + .5f) < 1 ? 1 : (int)(bw * s + .5f), 0); lv_obj_set_style_border_opa(o, LV_OPA_COVER, 0); }
  else { lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0); lv_obj_set_style_border_width(o, 0, 0); }
}
static void rect(lv_obj_t *o, float x, float y, float w, float h, float rad, float s) {
  lv_obj_set_size(o, (int)(w * s + .5f), (int)(h * s + .5f)); lv_obj_set_pos(o, (int)(x * s + .5f), (int)(y * s + .5f));
  lv_obj_set_style_radius(o, (int)(rad * s + .5f), 0); lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
}
static void stroke(nx_icon *ic, int idx, lv_obj_t *o, const float *xy, int n, float s, float w) {
  for (int i = 0; i < n; i++) { ic->pts[idx][i].x = xy[i * 2] * s; ic->pts[idx][i].y = xy[i * 2 + 1] * s; }
  lv_line_set_points(o, ic->pts[idx], n); lv_obj_set_style_line_width(o, (int)(w * s + .5f) < 2 ? 2 : (int)(w * s + .5f), 0); lv_obj_set_style_line_rounded(o, true, 0);
}

void nx_icon_set_kind(nx_icon *ic, nx_icon_kind k) {
  ic->kind = k; float s = ic->size / 24.f;
  for (int i = 0; i < 10; i++) if (ic->part[i]) { lv_obj_delete(ic->part[i]); ic->part[i] = NULL; }
  ic->n = 0;
  lv_obj_t *r = ic->root;
#define P() (ic->part[ic->n++] = prim(r))
#define L() (ic->part[ic->n++] = lv_line_create(r))
  switch (k) {
    case NX_IC_ALARM: { lv_obj_t *a = P(); circ(a, 12, 13, 7.5f, s, true, 2.2f);
      lv_obj_t *h = L(); float hp[] = {12, 9.5f, 12, 13, 14.5f, 14.5f}; stroke(ic, 0, h, hp, 3, s, 2.2f);
      lv_obj_t *e1 = L(); float p1[] = {5, 3.5f, 2.5f, 6}; stroke(ic, 1, e1, p1, 2, s, 2.2f);
      lv_obj_t *e2 = L(); float p2[] = {19, 3.5f, 21.5f, 6}; stroke(ic, 2, e2, p2, 2, s, 2.2f); break; }
    case NX_IC_BED: { lv_obj_t *a = P(); rect(a, 3, 12.5f, 18, 5.5f, 1.5f, s);
      lv_obj_t *b = P(); rect(b, 3, 8.5f, 18, 2.2f, 1.1f, s); lv_obj_t *c = P(); rect(c, 4.5f, 5, 6, 4.5f, 2, s); lv_obj_t *d = P(); rect(d, 13, 5, 6, 4.5f, 2, s); break; }
    case NX_IC_MOON: { lv_obj_t *a = P(); circ(a, 12, 12, 8.5f, s, false, 0); lv_obj_t *b = P(); circ(b, 17, 8, 7, s, false, 0); break; } /* b = cutout colour */
    case NX_IC_BELL: { lv_obj_t *a = P(); rect(a, 5.5f, 4, 13, 12, 6.5f * 1.0f, s); lv_obj_t *b = P(); rect(b, 3.5f, 14.5f, 17, 2.8f, 1.4f, s); lv_obj_t *c = P(); circ(c, 12, 19.5f, 2, s, false, 0); break; }
    case NX_IC_OFF: { lv_obj_t *a = P(); rect(a, 5.5f, 4, 13, 12, 6.5f, s); lv_obj_t *b = P(); rect(b, 3.5f, 14.5f, 17, 2.8f, 1.4f, s); lv_obj_t *c = P(); circ(c, 12, 19.5f, 2, s, false, 0);
      lv_obj_t *l = L(); float lp[] = {4, 4, 20, 20}; stroke(ic, 0, l, lp, 2, s, 2.4f); break; }
    case NX_IC_CHECK: { lv_obj_t *l = L(); float p[] = {5, 12.5f, 9.5f, 17, 19, 7.5f}; stroke(ic, 0, l, p, 3, s, 3); break; }
    case NX_IC_SUN: { lv_obj_t *a = P(); circ(a, 12, 12, 4.2f, s, true, 2.2f);
      static const float R[8][4] = {{12,2.5f,12,4.7f},{12,19.3f,12,21.5f},{2.5f,12,4.7f,12},{19.3f,12,21.5f,12},{5.3f,5.3f,6.8f,6.8f},{17.2f,17.2f,18.7f,18.7f},{5.3f,18.7f,6.8f,17.2f},{17.2f,6.8f,18.7f,5.3f}};
      for (int i = 0; i < 8; i++) { lv_obj_t *l = L(); stroke(ic, i, l, R[i], 2, s, 2.2f); } break; }
    case NX_IC_CAL: { lv_obj_t *a = P(); rect(a, 3.5f, 5, 17, 15.5f, 3, s); lv_obj_set_style_bg_opa(a, LV_OPA_TRANSP, 0); lv_obj_set_style_border_width(a, 2, 0); lv_obj_set_style_border_opa(a, LV_OPA_COVER, 0);
      lv_obj_t *l = L(); float p[] = {3.5f, 10, 20.5f, 10}; stroke(ic, 0, l, p, 2, s, 2); break; }
    case NX_IC_HOME: { lv_obj_t *l = L(); float p[] = {3.5f, 11, 12, 4, 20.5f, 11}; stroke(ic, 0, l, p, 3, s, 2);
      lv_obj_t *b = P(); rect(b, 6, 9.5f, 12, 10.5f, 2, s); lv_obj_set_style_bg_opa(b, LV_OPA_TRANSP, 0); lv_obj_set_style_border_width(b, 2, 0); lv_obj_set_style_border_opa(b, LV_OPA_COVER, 0); break; }
    case NX_IC_DOTS: for (int i = 0; i < 3; i++) { lv_obj_t *a = P(); circ(a, 5 + 7 * i, 12, 2.2f, s, false, 0); } break;
    case NX_IC_WIFI: {
      static const float arcs[][10] = {{2,8, 7,5.5f, 12,5, 17,5.5f, 22,8},
                                       {5,12, 8,10.5f, 12,10, 16,10.5f, 19,12},
                                       {8,16, 10,15, 12,14.7f, 14,15, 16,16}};
      for (int i = 0; i < 3; ++i) { lv_obj_t *l = L(); stroke(ic, i, l, arcs[i], 5, s, 2); }
      lv_obj_t *dot = P(); circ(dot, 12, 19.5f, 1.5f, s, false, 0); break; }
    case NX_IC_SPEAKER: { lv_obj_t *a = P(); rect(a, 3, 9, 5.5f, 6, 1.2f, s);                      /* NOCTIS merge: volume */
      lv_obj_t *c = L(); float cp[] = {8, 9.5f, 12.5f, 5.5f, 12.5f, 18.5f, 8, 14.5f}; stroke(ic, 0, c, cp, 4, s, 2.2f);
      lv_obj_t *w1 = L(); float p1[] = {16, 9, 17.3f, 12, 16, 15}; stroke(ic, 1, w1, p1, 3, s, 2);
      lv_obj_t *w2 = L(); float p2[] = {19.3f, 6.5f, 21.3f, 12, 19.3f, 17.5f}; stroke(ic, 2, w2, p2, 3, s, 2); break; }
    case NX_IC_ARROW_R: { lv_obj_t *l = L(); float p[] = {9, 5, 16, 12, 9, 19}; stroke(ic, 0, l, p, 3, s, 2.4f); break; }
    case NX_IC_ARROW_L: { lv_obj_t *l = L(); float p[] = {15, 5, 8, 12, 15, 19}; stroke(ic, 0, l, p, 3, s, 2.4f); break; }
    case NX_IC_TIMER: {
      lv_obj_t *a = P(); circ(a, 12, 13.5f, 7.2f, s, true, 2.2f);
      lv_obj_t *cap = L(); float cp[] = {9.5f, 3.2f, 14.5f, 3.2f}; stroke(ic, 0, cap, cp, 2, s, 2.2f);
      lv_obj_t *h = L(); float hp[] = {12, 13.5f, 15.2f, 10.3f}; stroke(ic, 1, h, hp, 2, s, 2.2f);
      break; }
    case NX_IC_GAME: { /* minimal space-invader alien silhouette */
      lv_obj_t *b = P(); rect(b, 5, 9, 14, 7, 2.2f, s);
      lv_obj_t *h1 = P(); rect(h1, 8, 5.5f, 8, 4.5f, 1.4f, s);
      lv_obj_t *a1 = L(); float p1[] = {5, 12, 2.5f, 14.5f}; stroke(ic, 0, a1, p1, 2, s, 2.2f);
      lv_obj_t *a2 = L(); float p2[] = {19, 12, 21.5f, 14.5f}; stroke(ic, 1, a2, p2, 2, s, 2.2f);
      lv_obj_t *l1 = L(); float q1[] = {8.5f, 16, 7, 19}; stroke(ic, 2, l1, q1, 2, s, 2.2f);
      lv_obj_t *l2 = L(); float q2[] = {15.5f, 16, 17, 19}; stroke(ic, 3, l2, q2, 2, s, 2.2f);
      break; }
    case NX_IC_SNAKE: { /* sleek S-curve snake + apple dot */
      lv_obj_t *l = L(); float p[] = {5, 17, 14, 17, 14, 12, 7, 12, 7, 7, 15, 7}; stroke(ic, 0, l, p, 6, s, 3.0f);
      lv_obj_t *d = P(); circ(d, 19.5f, 7, 2.2f, s, false, 0);
      break; }
    case NX_IC_PLUS: {
      lv_obj_t *h = L(); float hp[] = {5, 12, 19, 12}; stroke(ic, 0, h, hp, 2, s, 2.5f);
      lv_obj_t *v = L(); float vp[] = {12, 5, 12, 19}; stroke(ic, 1, v, vp, 2, s, 2.5f);
      break; }
    case NX_IC_SLIDERS: {
      lv_obj_t *l1 = L(); float p1[] = {4, 7, 20, 7}; stroke(ic, 0, l1, p1, 2, s, 2.0f);
      lv_obj_t *l2 = L(); float p2[] = {4, 12, 20, 12}; stroke(ic, 1, l2, p2, 2, s, 2.0f);
      lv_obj_t *l3 = L(); float p3[] = {4, 17, 20, 17}; stroke(ic, 2, l3, p3, 2, s, 2.0f);
      lv_obj_t *k1 = P(); circ(k1, 9, 7, 2.3f, s, false, 0);
      lv_obj_t *k2 = P(); circ(k2, 16, 12, 2.3f, s, false, 0);
      lv_obj_t *k3 = P(); circ(k3, 10, 17, 2.3f, s, false, 0);
      break; }
  }
}

void nx_icon_create(nx_icon *ic, lv_obj_t *parent, nx_icon_kind k, int size) {
  memset(ic, 0, sizeof *ic); ic->size = size;
  ic->root = prim(parent); lv_obj_set_size(ic->root, size, size);
  nx_icon_set_kind(ic, k);
}

void nx_icon_color(nx_icon *ic, lv_color_t c, lv_color_t cutout) {
  for (int i = 0; i < ic->n; i++) {
    lv_obj_t *o = ic->part[i]; if (!o) continue;
    bool line = lv_obj_check_type(o, &lv_line_class);
    if (line) lv_obj_set_style_line_color(o, c, 0);
    else { lv_obj_set_style_bg_color(o, c, 0); lv_obj_set_style_border_color(o, c, 0); }
  }
  if (ic->kind == NX_IC_MOON && ic->part[1]) lv_obj_set_style_bg_color(ic->part[1], cutout, 0);
}
