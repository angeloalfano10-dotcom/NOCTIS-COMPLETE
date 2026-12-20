/* Design tokens (White = default, Warm = brand) + font cache + small drawing helpers. */
#pragma once
#include "lvgl.h"
#include "nx_logic.h"

typedef struct {
  lv_color_t scr, fg, fg2, fg3, acc, acc_ink, tile, surface2, border, night_fg, night_fg2, dot_off, dawn, dawn_mid, edge;
  lv_color_t amber, indigo, sage, coral, teal, red, green, edge_listen, edge_speak;
  lv_color_t aurora_a, aurora_b, aurora_c, rim;   /* AI-gradient aurora trio + soft luminous hairline */
  lv_color_t eye[8];   /* day, evening, night, digit, happy, listen/think, love, focus */
} nx_colors;

enum { NX_EYE_DAY, NX_EYE_EVENING, NX_EYE_NIGHT, NX_EYE_DIGIT, NX_EYE_HAPPY, NX_EYE_THINK, NX_EYE_LOVE, NX_EYE_FOCUS };
enum { NX_W_LIGHT, NX_W_REGULAR, NX_W_MEDIUM, NX_W_SEMIBOLD };

const nx_colors *nx_colors_for(nx_theme_id t);
const nx_colors *nx_colors_night_red(void);          /* StandBy crimson 3 AM OLED palette (zero CPU cost) */
const lv_font_t *nx_font(int weight, int px);        /* TinyTTF, cached, from the embedded font files */
lv_color_t nx_mix(lv_color_t a, lv_color_t b, float t);

/* icons drawn from primitives so we don't depend on an icon font */
typedef enum {
  NX_IC_ALARM, NX_IC_BED, NX_IC_MOON, NX_IC_BELL, NX_IC_OFF, NX_IC_CHECK,
  NX_IC_SUN, NX_IC_CAL, NX_IC_HOME, NX_IC_DOTS, NX_IC_SPEAKER, NX_IC_WIFI,
  NX_IC_ARROW_R, NX_IC_ARROW_L, NX_IC_TIMER, NX_IC_GAME, NX_IC_SNAKE, NX_IC_PLUS, NX_IC_SLIDERS
} nx_icon_kind;
typedef struct { lv_obj_t *root; lv_obj_t *part[10]; lv_point_precise_t pts[8][6]; int n; nx_icon_kind kind; int size; } nx_icon;
void nx_icon_create(nx_icon *ic, lv_obj_t *parent, nx_icon_kind k, int size);
void nx_icon_set_kind(nx_icon *ic, nx_icon_kind k);
void nx_icon_color(nx_icon *ic, lv_color_t c, lv_color_t cutout);   /* cutout = colour behind the icon (for the crescent) */
