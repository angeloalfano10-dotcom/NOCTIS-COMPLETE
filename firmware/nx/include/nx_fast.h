/* Style setters that skip the write when the value is already set.
 * LVGL redraws an object on every style write, even an identical one. The frame loop re-applies colours and
 * opacities ~60 times a second, so without this every visible object is redrawn every frame.
 * Include after lvgl.h; the macros shadow LVGL's setters for the properties the OS animates. */
#pragma once
#include "lvgl.h"

static inline void nx_sty_num(lv_obj_t *o, lv_style_prop_t p, int32_t v, lv_style_selector_t s) {
  lv_style_value_t cur;
  if (lv_obj_get_local_style_prop(o, p, &cur, s) == LV_STYLE_RES_FOUND && cur.num == v) return;
  lv_style_value_t nv = {.num = v}; lv_obj_set_local_style_prop(o, p, nv, s);
}
static inline void nx_sty_col(lv_obj_t *o, lv_style_prop_t p, lv_color_t v, lv_style_selector_t s) {
  lv_style_value_t cur;
  if (lv_obj_get_local_style_prop(o, p, &cur, s) == LV_STYLE_RES_FOUND && lv_color_eq(cur.color, v)) return;
  lv_style_value_t nv = {.color = v}; lv_obj_set_local_style_prop(o, p, nv, s);
}

#define lv_obj_set_style_bg_color(o, v, s)        nx_sty_col(o, LV_STYLE_BG_COLOR, v, s)
#define lv_obj_set_style_bg_grad_color(o, v, s)   nx_sty_col(o, LV_STYLE_BG_GRAD_COLOR, v, s)
#define lv_obj_set_style_text_color(o, v, s)      nx_sty_col(o, LV_STYLE_TEXT_COLOR, v, s)
#define lv_obj_set_style_border_color(o, v, s)    nx_sty_col(o, LV_STYLE_BORDER_COLOR, v, s)
#define lv_obj_set_style_arc_color(o, v, s)       nx_sty_col(o, LV_STYLE_ARC_COLOR, v, s)
#define lv_obj_set_style_line_color(o, v, s)      nx_sty_col(o, LV_STYLE_LINE_COLOR, v, s)
#define lv_obj_set_style_bg_opa(o, v, s)          nx_sty_num(o, LV_STYLE_BG_OPA, v, s)
#define lv_obj_set_style_text_opa(o, v, s)        nx_sty_num(o, LV_STYLE_TEXT_OPA, v, s)
#define lv_obj_set_style_opa(o, v, s)             nx_sty_num(o, LV_STYLE_OPA, v, s)
#define lv_obj_set_style_border_opa(o, v, s)      nx_sty_num(o, LV_STYLE_BORDER_OPA, v, s)
#define lv_obj_set_style_arc_opa(o, v, s)         nx_sty_num(o, LV_STYLE_ARC_OPA, v, s)
#define lv_obj_set_style_arc_width(o, v, s)       nx_sty_num(o, LV_STYLE_ARC_WIDTH, v, s)
#define lv_obj_set_style_transform_scale(o, v, s) do { lv_obj_t *_o = (o); int32_t _v = (v); lv_style_selector_t _s = (s); \
    nx_sty_num(_o, LV_STYLE_TRANSFORM_SCALE_X, _v, _s); nx_sty_num(_o, LV_STYLE_TRANSFORM_SCALE_Y, _v, _s); } while (0)
