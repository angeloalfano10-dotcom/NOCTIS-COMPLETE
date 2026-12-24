/* SleepOS shared UI pieces: fonts (Manrope via tiny_ttf), helpers, dithered skies and the face. */
#include "ui.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern const uint8_t manrope_medium_ttf[];
extern const size_t manrope_medium_ttf_len;
extern const uint8_t manrope_light_ttf[];
extern const size_t manrope_light_ttf_len;

lv_font_t *f_clock, *f_h1, *f_h2, *f_body, *f_small;
bool ui_no_anim;

#define W 480
#define H 480

/* kerning off: looking up pairs on every glyph of every line costs more than it shows at these sizes */
static lv_font_t *font(const uint8_t *ttf, size_t len, int px)
{
    return lv_tiny_ttf_create_data_ex(ttf, len, px, LV_FONT_KERNING_NONE, 256);
}

/* Glyphs are rasterised from the TTF the first time they are drawn: a 150 px clock digit takes tens
 * of ms, so the first clock tap and the first menu used to stall. After start-up, warm the caches a
 * few milliseconds at a time (the UI keeps running in between). */
#define WARM_TEXT " !'(),-./0123456789:?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
static const struct { lv_font_t **font; const char *chars; } WARM[] = {
    { &f_clock, "0123456789:" }, { &f_h1, "0123456789:" }, { &f_small, WARM_TEXT },
    { &f_body, WARM_TEXT },      { &f_h2, WARM_TEXT },
};
static unsigned warm_font, warm_char;

static void warm_tick(lv_timer_t *t)
{
    uint32_t start = lv_tick_get();
    while (lv_tick_elaps(start) < 6) {
        if (warm_font >= sizeof WARM / sizeof WARM[0]) {
            lv_timer_delete(t);
            return;
        }
        char ch = WARM[warm_font].chars[warm_char];
        if (!ch) {
            warm_font++;
            warm_char = 0;
            continue;
        }
        warm_char++;
        lv_font_glyph_dsc_t g;
        if (lv_font_get_glyph_dsc(*WARM[warm_font].font, &g, (uint32_t)ch, 0)) {
            lv_font_get_glyph_bitmap(&g, NULL);
            lv_font_glyph_release_draw_data(&g);
        }
    }
}

#ifdef NOCTIS_NX
#include "nx_theme.h"
#endif

void ui_fonts_init(void)
{
#ifdef NOCTIS_NX                          /* the NOCTIS UI's fonts */
    f_clock = (lv_font_t *)nx_font(NX_W_LIGHT, 140);
    f_h1 = (lv_font_t *)nx_font(NX_W_LIGHT, 64);
    f_h2 = (lv_font_t *)nx_font(NX_W_LIGHT, 32);
    f_body = (lv_font_t *)nx_font(NX_W_MEDIUM, 22);
    f_small = (lv_font_t *)nx_font(NX_W_MEDIUM, 17);
    lv_timer_create(warm_tick, 25, NULL);
    return;
#endif
    f_clock = font(manrope_light_ttf, manrope_light_ttf_len, 150);
    f_h1 = font(manrope_light_ttf, manrope_light_ttf_len, 64);
    f_h2 = font(manrope_light_ttf, manrope_light_ttf_len, 36);
    f_body = font(manrope_medium_ttf, manrope_medium_ttf_len, 26);
    f_small = font(manrope_medium_ttf, manrope_medium_ttf_len, 20);
    lv_timer_create(warm_tick, 25, NULL);
}

#define NIGHT_Y 300          /* the page sky is flat above this line (see night_sky) */

/* ---------------------------------------------------------------- dithered gradients */
/* RGB565 has 32 levels of red and blue, so a smooth sky turns into visible bands. Each channel is
 * worked out at 8.8 fixed point and an 8x8 ordered-dither pattern decides, pixel by pixel, whether
 * to round up or down. From viewing distance the bands disappear. */
static const uint8_t BAYER[8][8] = {
    { 0, 32, 8, 40, 2, 34, 10, 42 },  { 48, 16, 56, 24, 50, 18, 58, 26 },
    { 12, 44, 4, 36, 14, 46, 6, 38 }, { 60, 28, 52, 20, 62, 30, 54, 22 },
    { 3, 35, 11, 43, 1, 33, 9, 41 },  { 51, 19, 59, 27, 49, 17, 57, 25 },
    { 15, 47, 7, 39, 13, 45, 5, 37 }, { 63, 31, 55, 23, 61, 29, 53, 21 },
};

typedef struct { int32_t r, g, b; } c16_t;    /* 8.8 fixed point per channel */

static c16_t c16(uint32_t hex)
{
    return (c16_t){ (int32_t)(hex >> 16 & 0xFF) << 8, (int32_t)(hex >> 8 & 0xFF) << 8, (int32_t)(hex & 0xFF) << 8 };
}

static c16_t c16_mix(c16_t a, c16_t b, int32_t t, int32_t n)
{
    return (c16_t){ a.r + (b.r - a.r) * t / n, a.g + (b.g - a.g) * t / n, a.b + (b.b - a.b) * t / n };
}

static inline uint16_t dither565(int32_t r, int32_t g, int32_t b, int32_t t)
{
    int32_t r5 = (r + t * 32) >> 11, g6 = (g + t * 16) >> 10, b5 = (b + t * 32) >> 11;
    if (r5 > 31) r5 = 31;
    if (g6 > 63) g6 = 63;
    if (b5 > 31) b5 = 31;
    if (r5 < 0) r5 = 0;
    if (g6 < 0) g6 = 0;
    if (b5 < 0) b5 = 0;
    return (uint16_t)(r5 << 11 | g6 << 5 | b5);
}

typedef struct {
    c16_t top, mid, bot;     /* sky at the top, at MID_Y and at the bottom */
    c16_t sun;               /* sun and glow colour */
    int32_t amp;             /* glow strength 0..256 */
    int32_t sun_y;           /* sun centre, at or below the bottom edge */
} sky_t;

#define MID_Y 264
#define SUN_R 110
#define SUN_Y_MAX (H + 260)
#define LUT_SHIFT 6
#define LUT_N ((((W / 2) * (W / 2) + SUN_Y_MAX * SUN_Y_MAX) >> LUT_SHIFT) + 1)

static uint16_t *glow_lut;   /* glow 0..4096 by squared distance from the sun's centre */
static int32_t *dx2;   /* W entries, allocated with the first sky (PSRAM) */

static void glow_lut_init(void)
{
    if (glow_lut) return;
    glow_lut = malloc(LUT_N * sizeof(uint16_t));
    if (!glow_lut) return;
    for (int i = 0; i < LUT_N; i++) {
        float e = sqrtf((float)(i << LUT_SHIFT)) - SUN_R;        /* distance outside the disc */
        float edge = e < -0.75f ? 1.0f : (e > 0.75f ? 0.0f : (0.75f - e) / 1.5f);
        float o = e > 0 ? e : 0;
        float halo = 0.55f * expf(-(o * o) / (170.0f * 170.0f)) + 0.3f * expf(-o / 45.0f);
        glow_lut[i] = (uint16_t)((edge + (1 - edge) * halo) * 4096.0f);
    }
    if (!dx2) dx2 = lv_malloc(W * sizeof *dx2);
    for (int x = 0; x < W; x++) dx2[x] = (x - W / 2) * (x - W / 2);
}

static c16_t sky_row(const sky_t *s, int y)
{
    return y < MID_Y ? c16_mix(s->top, s->mid, y, MID_Y) : c16_mix(s->mid, s->bot, y - MID_Y, H - 1 - MID_Y);
}

static void sky_render(uint16_t *buf, const sky_t *s)
{
    bool glow = s->amp > 0 && glow_lut;
    for (int y = 0; y < H; y++) {
        c16_t c = sky_row(s, y);
        uint16_t *row = buf + y * W;
        const uint8_t *bay = BAYER[y & 7];
        if (!glow) {
            uint16_t pat[8];
            for (int i = 0; i < 8; i++) pat[i] = dither565(c.r, c.g, c.b, bay[i]);
            for (int x = 0; x < W; x += 8) memcpy(row + x, pat, sizeof pat);
            continue;
        }
        int32_t dy = y - s->sun_y, dy2 = dy * dy;
        int32_t dr = s->sun.r - c.r, dg = s->sun.g - c.g, db = s->sun.b - c.b;
        for (int x = 0; x < W; x++) {
            int32_t a = (int32_t)glow_lut[(dx2[x] + dy2) >> LUT_SHIFT] * s->amp >> 8;
            row[x] = dither565(c.r + (dr * a >> 12), c.g + (dg * a >> 12), c.b + (db * a >> 12), bay[x & 7]);
        }
    }
}

static void image_dsc_rgb565(lv_image_dsc_t *d, uint16_t *buf)
{
    memset(d, 0, sizeof *d);
    d->header.magic = LV_IMAGE_HEADER_MAGIC;
    d->header.cf = LV_COLOR_FORMAT_RGB565;
    d->header.w = W;
    d->header.h = H;
    d->header.stride = W * 2;
    d->data_size = W * H * 2;
    d->data = (const uint8_t *)buf;
}

/* The night sky behind every page: flat C_NIGHT down to NIGHT_Y, then lifting towards the bottom.
 * Only the lower part is an image (rendered once, shared); the top is a plain fill, which costs
 * far less per frame than copying image pixels. The image's first row is exactly C_NIGHT, so
 * there is no seam. */
#ifndef NOCTIS_NX
static lv_image_dsc_t night_dsc;

static const lv_image_dsc_t *night_sky(void)
{
    if (!night_dsc.data) {
        int h = H - NIGHT_Y;
        uint16_t *buf = malloc(W * h * 2);
        if (!buf) return NULL;
        for (int y = 0; y < h; y++) {
            c16_t c = c16_mix(c16(0x000810), c16(0x121A3C), y, h - 1);
            const uint8_t *bay = BAYER[(y + NIGHT_Y) & 7];
            uint16_t pat[8];
            for (int i = 0; i < 8; i++) pat[i] = dither565(c.r, c.g, c.b, bay[i]);
            for (int x = 0; x < W; x += 8) memcpy(buf + y * W + x, pat, sizeof pat);
        }
        image_dsc_rgb565(&night_dsc, buf);
        night_dsc.header.h = h;
        night_dsc.data_size = W * h * 2;
    }
    return &night_dsc;
}

static void night_draw(lv_event_t *e)
{
    lv_obj_t *scr = lv_event_get_current_target(e);
    lv_area_t a;
    lv_obj_get_coords(scr, &a);
    a.y1 += NIGHT_Y;
    lv_draw_image_dsc_t d;
    lv_draw_image_dsc_init(&d);
    d.src = &night_dsc;
    lv_draw_image(lv_event_get_layer(e), &d, &a);
}
#endif

/* Wheels fade out towards their top and bottom edges. An overlay in the page colour does it
 * cheaply, but only matches exactly on the flat part of the sky (above NIGHT_Y); an alpha mask
 * on the wheel itself would work anywhere but costs a full layer pass every frame. */
void ui_wheel_fade(lv_obj_t *wheel)
{
    lv_obj_update_layout(wheel);
    lv_area_t a;
    lv_obj_get_coords(wheel, &a);
#ifndef NOCTIS_NX                         /* the NOCTIS UI's pages are one colour all the way down */
    if (a.y2 >= NIGHT_Y) return;
#endif
    lv_obj_t *parent = lv_obj_get_parent(wheel);
    int w = lv_area_get_width(&a), h = lv_area_get_height(&a), fh = h * 3 / 10;
    for (int i = 0; i < 2; i++) {
        lv_obj_t *o = lv_obj_create(parent);
        ui_plain(o);
        lv_obj_set_size(o, w, fh);
        lv_obj_set_pos(o, a.x1, i ? a.y2 + 1 - fh : a.y1);
        lv_obj_set_style_bg_color(o, C_NIGHT, 0);
        lv_obj_set_style_bg_grad_color(o, C_NIGHT, 0);
        lv_obj_set_style_bg_grad_dir(o, LV_GRAD_DIR_VER, 0);
        lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
        lv_obj_set_style_bg_main_opa(o, i ? 0 : 255, 0);      /* gone at the edge: a half-cut digit looked like a glitch */
        lv_obj_set_style_bg_grad_opa(o, i ? 255 : 0, 0);
        lv_obj_set_style_bg_main_stop(o, i ? 0 : 60, 0);
        lv_obj_set_style_bg_grad_stop(o, i ? 195 : 255, 0);
    }
}

/* sunrise keyframes: deep night, first violet, warm dawn, full morning */
static const struct {
    int p;
    uint32_t top, mid, bot, sun;
    int amp, sun_y;
} SKY[] = {
    { 0, 0x02030A, 0x05070F, 0x0B0E22, 0xFF7A50, 0, H + 250 },
    { 300, 0x05081A, 0x141737, 0x45294F, 0xFF7A50, 70, H + 200 },
    { 620, 0x101A45, 0x41377A, 0xC0645A, 0xFF9A68, 160, H + 130 },
    { 1000, 0x27397E, 0x8A6EA6, 0xFFB27A, 0xFFE4BC, 236, H + 45 },
};

static void sky_at(sky_t *s, int p)
{
    if (p < 0) p = 0;
    if (p > 1000) p = 1000;
    int k = 0;
    while (k < (int)(sizeof SKY / sizeof SKY[0]) - 2 && p > SKY[k + 1].p) k++;
    int t = p - SKY[k].p, n = SKY[k + 1].p - SKY[k].p;
    s->top = c16_mix(c16(SKY[k].top), c16(SKY[k + 1].top), t, n);
    s->mid = c16_mix(c16(SKY[k].mid), c16(SKY[k + 1].mid), t, n);
    s->bot = c16_mix(c16(SKY[k].bot), c16(SKY[k + 1].bot), t, n);
    s->sun = c16_mix(c16(SKY[k].sun), c16(SKY[k + 1].sun), t, n);
    s->amp = SKY[k].amp + (SKY[k + 1].amp - SKY[k].amp) * t / n;
    s->sun_y = SKY[k].sun_y + (SKY[k + 1].sun_y - SKY[k].sun_y) * t / n;
    if (s->sun_y > SUN_Y_MAX) s->sun_y = SUN_Y_MAX;
    if (s->sun_y < H) s->sun_y = H;
}

static void sky_deleted(lv_event_t *e)
{
    lv_image_dsc_t *d = lv_event_get_user_data(e);
    free((void *)d->data);
    free(d);
}

lv_obj_t *ui_sky(lv_obj_t *parent)
{
    glow_lut_init();
    lv_image_dsc_t *d = malloc(sizeof *d);
    uint16_t *buf = malloc(W * H * 2);
    lv_obj_t *img = lv_image_create(parent);
    lv_obj_remove_flag(img, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_pos(img, 0, 0);
    if (!d || !buf) {                    /* out of memory: a flat sky still works */
        free(d);
        free(buf);
        lv_obj_set_size(img, W, H);
        lv_obj_set_style_bg_color(img, lv_color_hex(0x27397E), 0);
        lv_obj_set_style_bg_opa(img, LV_OPA_COVER, 0);
        return img;
    }
    image_dsc_rgb565(d, buf);
    lv_obj_set_user_data(img, d);
    lv_obj_add_event_cb(img, sky_deleted, LV_EVENT_DELETE, d);
    ui_sky_set(img, 0);
    lv_image_set_src(img, d);
    return img;
}

void ui_sky_set(lv_obj_t *img, int progress)
{
    lv_image_dsc_t *d = lv_obj_get_user_data(img);
    if (!d) return;
    sky_t s;
    sky_at(&s, progress);
    sky_render((uint16_t *)d->data, &s);
    lv_obj_invalidate(img);
}

/* ---------------------------------------------------------------- basics */
void ui_plain(lv_obj_t *obj)
{
    lv_obj_set_style_bg_opa(obj, LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_width(obj, 0, 0);
    lv_obj_set_style_pad_all(obj, 0, 0);
    lv_obj_set_style_radius(obj, 0, 0);
    lv_obj_set_style_shadow_width(obj, 0, 0);
    lv_obj_remove_flag(obj, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_remove_flag(obj, LV_OBJ_FLAG_CLICKABLE);
}

lv_obj_t *ui_screen(lv_color_t bg)
{
    lv_obj_t *scr = lv_obj_create(NULL);
    lv_obj_set_style_bg_color(scr, bg, 0);
    lv_obj_set_style_bg_opa(scr, LV_OPA_COVER, 0);
    lv_obj_set_style_text_color(scr, C_TEXT, 0);
    lv_obj_set_style_text_font(scr, f_body, 0);
    lv_obj_remove_flag(scr, LV_OBJ_FLAG_SCROLLABLE);
    return scr;
}

lv_obj_t *ui_page(void)
{
    lv_obj_t *scr = ui_screen(C_NIGHT);
#ifdef NOCTIS_NX                          /* black, with the NOCTIS glow along the bottom */
    extern const lv_image_dsc_t *nx_page_glow(void);
    const lv_image_dsc_t *glow = nx_page_glow();
    if (glow) {
        lv_obj_t *im = lv_image_create(scr);
        lv_image_set_src(im, glow);
        lv_obj_remove_flag(im, LV_OBJ_FLAG_CLICKABLE);
        lv_obj_align(im, LV_ALIGN_BOTTOM_MID, 0, 0);
    }
#else
    if (night_sky()) lv_obj_add_event_cb(scr, night_draw, LV_EVENT_DRAW_MAIN_END, NULL);
#endif
    return scr;
}

lv_obj_t *ui_label(lv_obj_t *parent, const lv_font_t *font, lv_color_t color, const char *txt)
{
    lv_obj_t *l = lv_label_create(parent);
    lv_obj_set_style_text_font(l, font, 0);
    lv_obj_set_style_text_color(l, color, 0);
    lv_label_set_text(l, txt);
    return l;
}

lv_obj_t *ui_icon(lv_obj_t *parent, const lv_image_dsc_t *icon, lv_color_t color)
{
    lv_obj_t *i = lv_image_create(parent);
    lv_image_set_src(i, icon);
    lv_obj_set_style_image_recolor(i, color, 0);
    lv_obj_set_style_image_recolor_opa(i, LV_OPA_COVER, 0);
    lv_obj_remove_flag(i, LV_OBJ_FLAG_CLICKABLE);
    return i;
}

static lv_obj_t *pill(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, void *user)
{
    lv_obj_t *b = lv_button_create(parent);
    lv_obj_set_height(b, 60);
    lv_obj_set_style_radius(b, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(b, 0, 0);
    lv_obj_set_style_shadow_width(b, 0, 0);
    lv_obj_set_style_pad_hor(b, 30, 0);
    lv_obj_set_style_pad_ver(b, 0, 0);
    lv_obj_t *l = ui_label(b, f_body, C_TEXT, txt);
    lv_obj_center(l);
    if (cb) lv_obj_add_event_cb(b, cb, LV_EVENT_CLICKED, user);
    return b;
}

lv_obj_t *ui_button(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, void *user)
{
    lv_obj_t *b = pill(parent, txt, cb, user);
#ifdef NOCTIS_NX
    lv_obj_set_style_bg_color(b, C_TILE, 0);
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(b, C_PRESS, LV_STATE_PRESSED);
#else
    lv_obj_set_style_bg_color(b, C_TEXT, 0);
    lv_obj_set_style_bg_opa(b, 22, 0);
#endif
    lv_obj_set_style_bg_opa(b, 48, LV_STATE_PRESSED);
    lv_obj_set_style_bg_opa(b, 8, LV_STATE_DISABLED);
    lv_obj_set_style_text_opa(b, LV_OPA_40, LV_STATE_DISABLED);
    return b;
}

lv_obj_t *ui_button_main(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, void *user)
{
    lv_obj_t *b = pill(parent, txt, cb, user);
#ifdef NOCTIS_NX
    lv_obj_set_style_bg_color(b, C_TEXT, 0);
#else
    lv_obj_set_style_bg_color(b, C_PEACH, 0);
#endif
    lv_obj_set_style_bg_opa(b, LV_OPA_COVER, 0);
#ifdef NOCTIS_NX
    lv_obj_set_style_bg_color(b, lv_color_hex(0xD8D8DC), LV_STATE_PRESSED);
#else
    lv_obj_set_style_bg_color(b, lv_color_hex(0xE8B47E), LV_STATE_PRESSED);
#endif
    lv_obj_set_style_text_color(lv_obj_get_child(b, 0), C_NAVY, 0);
    return b;
}

lv_obj_t *ui_icon_button(lv_obj_t *parent, const lv_image_dsc_t *icon, lv_event_cb_t cb, void *user)
{
    lv_obj_t *b = lv_button_create(parent);
    lv_obj_set_size(b, 56, 56);
    lv_obj_set_style_radius(b, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(b, 0, 0);
    lv_obj_set_style_shadow_width(b, 0, 0);
    lv_obj_set_style_pad_all(b, 0, 0);
    lv_obj_set_style_bg_color(b, C_TEXT, 0);
    lv_obj_set_style_bg_opa(b, LV_OPA_TRANSP, 0);
    lv_obj_set_style_bg_opa(b, 36, LV_STATE_PRESSED);
    lv_obj_set_ext_click_area(b, 10);
    lv_obj_t *i = ui_icon(b, icon, C_TEXT);
    lv_obj_center(i);
    if (cb) lv_obj_add_event_cb(b, cb, LV_EVENT_CLICKED, user);
    return b;
}

lv_obj_t *ui_header(lv_obj_t *scr, const char *title, lv_event_cb_t back, void *user)
{
    lv_obj_t *b = ui_icon_button(scr, &icon_back, back, user);
    lv_obj_set_pos(b, 14, 18);
    lv_obj_t *t = ui_label(scr, f_h2, C_TEXT, title);
    lv_obj_align_to(t, b, LV_ALIGN_OUT_RIGHT_MID, 4, -2);
    return t;
}

static void cancel_loss(lv_event_t *e)
{
    lv_obj_delete(lv_event_get_user_data(e));
}

void ui_confirm_loss(const char *question, const char *action, lv_event_cb_t confirm)
{
    /* Keep the editor and all its draft values alive underneath. A real alarm
     * can still replace this page: the prompt must never sit on lv_layer_top. */
    lv_obj_t *modal = lv_obj_create(lv_screen_active());
    ui_plain(modal);
    lv_obj_set_size(modal, W, H);
    lv_obj_add_flag(modal, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_style_bg_color(modal, C_NIGHT, 0);
    lv_obj_set_style_bg_opa(modal, LV_OPA_COVER, 0);

    lv_obj_t *title = ui_label(modal, f_h2, C_TEXT, question);
    lv_obj_set_width(title, 412);
    lv_obj_set_style_text_align(title, LV_TEXT_ALIGN_CENTER, 0);
    lv_obj_align(title, LV_ALIGN_CENTER, 0, -84);
    lv_obj_t *cancel = ui_button_main(modal, "Cancel", cancel_loss, modal);
    lv_obj_set_width(cancel, 412);
    lv_obj_set_pos(cancel, 34, 248);
    lv_obj_t *ok = ui_button(modal, action, confirm, NULL);
    lv_obj_set_width(ok, 412);
    lv_obj_set_pos(ok, 34, 324);
    lv_obj_set_style_text_color(lv_obj_get_child(ok, 0), lv_color_hex(0xFFAD92), 0);
}

/* ---------------------------------------------------------------- lists */
#define ROW_H 76
#define ROW_TEXT_X 58

lv_obj_t *ui_list(lv_obj_t *parent, int y, int h)
{
    lv_obj_t *l = lv_obj_create(parent);
    ui_plain(l);
    lv_obj_set_size(l, W, h);
    lv_obj_set_pos(l, 0, y);
    lv_obj_add_flag(l, LV_OBJ_FLAG_SCROLLABLE);
    lv_obj_set_scrollbar_mode(l, LV_SCROLLBAR_MODE_OFF);
    lv_obj_set_style_pad_hor(l, 22, 0);
    lv_obj_set_style_pad_bottom(l, 16, 0);
    lv_obj_set_flex_flow(l, LV_FLEX_FLOW_COLUMN);
    lv_obj_set_style_pad_row(l, 0, 0);
    return l;
}

lv_obj_t *ui_row(lv_obj_t *list, const lv_image_dsc_t *icon, const char *label, const char *value,
                 lv_event_cb_t cb, void *user)
{
    if (lv_obj_get_child_count(list) > 0) {
        lv_obj_t *line = lv_obj_create(list);
        ui_plain(line);
        lv_obj_set_size(line, W - 44 - ROW_TEXT_X - 12, 1);
        lv_obj_set_style_translate_x(line, ROW_TEXT_X + 12, 0);
        lv_obj_set_style_bg_color(line, C_LINE, 0);
        lv_obj_set_style_bg_opa(line, LV_OPA_COVER, 0);
    }
    lv_obj_t *r = lv_button_create(list);
    lv_obj_set_size(r, LV_PCT(100), ROW_H);
    lv_obj_set_style_bg_opa(r, LV_OPA_TRANSP, 0);
    lv_obj_set_style_bg_color(r, C_PRESS, LV_STATE_PRESSED);
    lv_obj_set_style_bg_opa(r, LV_OPA_COVER, LV_STATE_PRESSED);
    lv_obj_set_style_radius(r, 20, 0);
    lv_obj_set_style_border_width(r, 0, 0);
    lv_obj_set_style_shadow_width(r, 0, 0);
    lv_obj_set_style_pad_hor(r, 12, 0);
    lv_obj_set_style_pad_ver(r, 0, 0);
    if (icon) {
        lv_obj_t *i = ui_icon(r, icon, C_DIM);
        lv_obj_align(i, LV_ALIGN_LEFT_MID, 0, 0);
    }
    lv_obj_t *t = ui_label(r, f_body, C_TEXT, label);
    lv_obj_align(t, LV_ALIGN_LEFT_MID, icon ? ROW_TEXT_X : 4, -1);
    lv_obj_t *v = ui_label(r, f_small, C_DIM, value ? value : "");
    lv_obj_align(v, LV_ALIGN_RIGHT_MID, 0, 0);
    /* a long label ends in "..." before the value instead of running under it */
    lv_obj_update_layout(v);
    int room = W - 44 - 24 - (icon ? ROW_TEXT_X : 4) - (value && value[0] ? lv_obj_get_width(v) + 14 : 0);
    lv_obj_update_layout(t);
    if (lv_obj_get_width(t) > room) {
        lv_label_set_long_mode(t, LV_LABEL_LONG_DOT);
        lv_obj_set_size(t, room, lv_font_get_line_height(f_body));
    }
    lv_obj_set_user_data(r, v);
    if (cb) lv_obj_add_event_cb(r, cb, LV_EVENT_CLICKED, user);
    return r;
}

lv_obj_t *ui_row_value(lv_obj_t *row) { return lv_obj_get_user_data(row); }

/* ---------------------------------------------------------------- shared: hour and minute wheels */
static char opts_h[24 * 3 + 1], opts_m[60 * 3 + 1];

void ui_time_wheels(lv_obj_t *scr, int y, int h, int hour, int minute, lv_obj_t **wh, lv_obj_t **wm)
{
    if (!opts_h[0]) {
        char *p = opts_h;
        for (int i = 0; i < 24; i++) p += sprintf(p, i ? "\n%02d" : "%02d", i);
        p = opts_m;
        for (int i = 0; i < 60; i++) p += sprintf(p, i ? "\n%02d" : "%02d", i);
    }
    *wh = ui_wheel(scr, opts_h, hour, 128, true, false);
    lv_obj_set_height(*wh, h);
    lv_obj_align(*wh, LV_ALIGN_TOP_MID, -78, y);
    *wm = ui_wheel(scr, opts_m, minute, 128, true, false);
    lv_obj_set_height(*wm, h);
    lv_obj_align(*wm, LV_ALIGN_TOP_MID, 78, y);
    lv_obj_t *colon = ui_label(scr, f_h1, C_DIM, ":");
    lv_obj_update_layout(scr);
    lv_obj_align(colon, LV_ALIGN_TOP_MID, 0, y + h / 2 - lv_obj_get_height(colon) / 2 - 4);
    ui_wheel_fade(*wh);
    ui_wheel_fade(*wm);
}

/* ---------------------------------------------------------------- controls */
/* styles go on before the options: every text-related style change re-measures all the rows */
lv_obj_t *ui_wheel(lv_obj_t *parent, const char *opts, int sel, int w, bool big, bool loop)
{
    lv_obj_t *r = lv_roller_create(parent);
    lv_roller_set_options(r, "", LV_ROLLER_MODE_NORMAL);
    lv_obj_set_width(r, w);
    const lv_font_t *font = big ? f_h1 : f_body;
    lv_obj_set_style_text_font(r, font, 0);
    lv_obj_set_style_text_font(r, font, LV_PART_SELECTED);
    lv_obj_set_style_text_line_space(r, big ? -4 : 14, 0);
    lv_obj_set_style_text_color(r, C_FAINT, 0);
    lv_obj_set_style_text_color(r, C_TEXT, LV_PART_SELECTED);
    lv_obj_set_style_text_align(r, LV_TEXT_ALIGN_CENTER, 0);
    lv_obj_set_style_bg_opa(r, LV_OPA_TRANSP, 0);
    lv_obj_set_style_border_width(r, 0, 0);
    lv_obj_set_style_outline_width(r, 0, LV_STATE_FOCUS_KEY);
    lv_obj_set_style_pad_all(r, 0, 0);
    lv_obj_set_style_anim_duration(r, 180, 0);
    lv_obj_set_style_bg_opa(r, LV_OPA_TRANSP, LV_PART_SELECTED);
    lv_obj_set_style_border_side(r, LV_BORDER_SIDE_TOP | LV_BORDER_SIDE_BOTTOM, LV_PART_SELECTED);
    lv_obj_set_style_border_width(r, 1, LV_PART_SELECTED);
    lv_obj_set_style_border_color(r, C_LINE, LV_PART_SELECTED);
    lv_roller_set_options(r, opts, loop ? LV_ROLLER_MODE_INFINITE : LV_ROLLER_MODE_NORMAL);
    lv_roller_set_visible_row_count(r, 3);        /* after the font: the height depends on it */
    lv_roller_set_selected(r, sel, LV_ANIM_OFF);
    return r;
}

lv_obj_t *ui_switch(lv_obj_t *parent, bool on)
{
    lv_obj_t *s = lv_switch_create(parent);
    lv_obj_set_size(s, 70, 38);
    lv_obj_set_style_bg_color(s, C_LINE, 0);
    lv_obj_set_style_bg_opa(s, LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(s, C_PERI, LV_PART_INDICATOR | LV_STATE_CHECKED);
    lv_obj_set_style_bg_color(s, C_TEXT, LV_PART_KNOB);
#ifdef NOCTIS_NX   /* the same switch as in the alarm list and the app */
    lv_obj_set_style_bg_color(s, lv_color_hex(0x393842), 0);
    lv_obj_set_style_bg_color(s, lv_color_hex(0x30D158), LV_PART_INDICATOR | LV_STATE_CHECKED);
#endif
    lv_obj_set_style_pad_all(s, -4, LV_PART_KNOB);
    lv_obj_set_style_anim_duration(s, 160, 0);
    lv_obj_set_ext_click_area(s, 12);
    if (on) lv_obj_add_state(s, LV_STATE_CHECKED);
    return s;
}

lv_obj_t *ui_segmented(lv_obj_t *parent, const char **map, int sel, int w)
{
    lv_obj_t *m = lv_buttonmatrix_create(parent);
    lv_buttonmatrix_set_map(m, map);
    lv_buttonmatrix_set_button_ctrl_all(m, LV_BUTTONMATRIX_CTRL_CHECKABLE);
    lv_buttonmatrix_set_one_checked(m, true);
    lv_buttonmatrix_set_button_ctrl(m, sel, LV_BUTTONMATRIX_CTRL_CHECKED);
    lv_buttonmatrix_set_selected_button(m, sel);
    lv_obj_set_size(m, w, 54);
    lv_obj_set_style_bg_color(m, C_LINE, 0);
    lv_obj_set_style_bg_opa(m, LV_OPA_COVER, 0);
    lv_obj_set_style_radius(m, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(m, 0, 0);
    lv_obj_set_style_pad_all(m, 4, 0);
    lv_obj_set_style_pad_gap(m, 4, 0);
    lv_obj_set_style_outline_width(m, 0, LV_STATE_FOCUS_KEY);
    lv_obj_set_style_bg_opa(m, LV_OPA_TRANSP, LV_PART_ITEMS);
    lv_obj_set_style_bg_color(m, C_PERI, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_bg_opa(m, LV_OPA_COVER, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_text_color(m, C_DIM, LV_PART_ITEMS);
    lv_obj_set_style_text_color(m, C_NAVY, LV_PART_ITEMS | LV_STATE_CHECKED);
    lv_obj_set_style_text_font(m, f_small, LV_PART_ITEMS);
    lv_obj_set_style_radius(m, LV_RADIUS_CIRCLE, LV_PART_ITEMS);
    lv_obj_set_style_border_width(m, 0, LV_PART_ITEMS);
    lv_obj_set_style_shadow_width(m, 0, LV_PART_ITEMS);
    lv_obj_set_style_outline_width(m, 0, LV_PART_ITEMS | LV_STATE_FOCUS_KEY);
    return m;
}

bool (*ui_slide_hook)(lv_obj_t *scr, ui_anim_t anim);

lv_obj_t *ui_keep_scr;

static void load_now(lv_obj_t *scr, ui_anim_t anim)
{
    static const lv_screen_load_anim_t MAP[] = { LV_SCR_LOAD_ANIM_NONE, LV_SCR_LOAD_ANIM_OVER_TOP,
                                                 LV_SCR_LOAD_ANIM_OUT_BOTTOM, LV_SCR_LOAD_ANIM_MOVE_LEFT,
                                                 LV_SCR_LOAD_ANIM_MOVE_RIGHT };
    bool del = lv_screen_active() != ui_keep_scr;
    if (anim == UI_CUT) lv_screen_load_anim(scr, LV_SCR_LOAD_ANIM_NONE, 0, 0, del);
    else if (ui_slide_hook && ui_slide_hook(scr, anim)) return;
    else lv_screen_load_anim(scr, MAP[anim], anim == UI_UP || anim == UI_DOWN ? 250 : 200, 0, del);
}

/* Screens change just after the current event, never inside it: a tap or swipe on the old screen
 * is usually what asks for the change, and LVGL is still handling that touch when the handler
 * returns. Deleting the screen under it (and, on the board, running a whole slide inside it)
 * crashed. */
static lv_obj_t *pending_scr;
static ui_anim_t pending_anim;

void ui_load_flush(void)
{
    lv_obj_t *scr = pending_scr;
    if (!scr) return;
    pending_scr = NULL;
    load_now(scr, pending_anim);
}

static void load_async(void *unused)
{
    (void)unused;
    ui_load_flush();
}

void ui_load(lv_obj_t *scr, ui_anim_t anim)
{
    if (pending_scr) {                             /* two changes in one go: skip to the first */
        lv_obj_t *prev = pending_scr;
        pending_scr = NULL;
        load_now(prev, UI_CUT);
    }
    pending_scr = scr;
    pending_anim = ui_no_anim ? UI_CUT : anim;
    lv_async_call(load_async, NULL);
}

/* ---------------------------------------------------------------- face */
#define EYE_W 64
#define EYE_H 112
#define EYE_MIN 12
#define EYE_GAP 120
#define GLOW_M 30

/* soft light around each eye, worked out once (cheaper than LVGL's blurred shadow, which is
 * recalculated every frame while the eyes blink) */
static lv_image_dsc_t glow_dsc;

static void glow_init(void)
{
    if (glow_dsc.data) return;
    int w = EYE_W + 2 * GLOW_M, h = EYE_H + 2 * GLOW_M;
    uint8_t *a = malloc(w * h);
    if (!a) return;
    float r = EYE_W / 2.0f, cx = w / 2.0f, top = GLOW_M + r, bot = h - GLOW_M - r;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            float px = x + 0.5f, py = y + 0.5f;
            float sy = py < top ? top : (py > bot ? bot : py);
            float d = hypotf(px - cx, py - sy) - r;
            float v = d <= 0 ? 1.0f : (d >= GLOW_M ? 0.0f : powf(1.0f - d / GLOW_M, 2.4f));
            a[y * w + x] = (uint8_t)(v * 105.0f + 0.5f);
        }
    }
    glow_dsc.header.magic = LV_IMAGE_HEADER_MAGIC;
    glow_dsc.header.cf = LV_COLOR_FORMAT_A8;
    glow_dsc.header.w = w;
    glow_dsc.header.h = h;
    glow_dsc.header.stride = w;
    glow_dsc.data_size = w * h;
    glow_dsc.data = a;
}

static lv_obj_t *arc_line(lv_obj_t *parent, int size, int a0, int a1, int width)
{
    lv_obj_t *a = lv_arc_create(parent);
    lv_obj_set_size(a, size, size);
    lv_arc_set_bg_angles(a, a0, a1);
    lv_obj_remove_style(a, NULL, LV_PART_KNOB);
    lv_obj_set_style_arc_opa(a, LV_OPA_TRANSP, LV_PART_INDICATOR);
    lv_obj_set_style_arc_color(a, C_EYE, LV_PART_MAIN);
    lv_obj_set_style_arc_width(a, width, LV_PART_MAIN);
    lv_obj_set_style_arc_rounded(a, true, LV_PART_MAIN);
    lv_obj_set_style_bg_opa(a, LV_OPA_TRANSP, 0);
    lv_obj_set_style_pad_all(a, 0, 0);
    lv_obj_remove_flag(a, LV_OBJ_FLAG_CLICKABLE);
    return a;
}

static void eyes_height(face_t *f, int h)
{
    /* the glow is drawn for a fully open eye, so fade it out fast as the eye closes */
    int o = 100 * (h - EYE_MIN) / (EYE_H - EYE_MIN);
    if (o < 0) o = 0;
    if (o > 100) o = 100;
    int opa = 255 * o * o / 10000 * o / 100;
    for (int i = 0; i < 2; i++) {
        lv_obj_set_height(f->eye[i], h);
        if (f->glow[i]) lv_obj_set_style_image_opa(f->glow[i], (lv_opa_t)opa, 0);
    }
}

void face_create(face_t *f, lv_obj_t *parent)
{
    glow_init();
    f->root = lv_obj_create(parent);
    ui_plain(f->root);
    lv_obj_set_size(f->root, 360, 290);
    lv_obj_center(f->root);
    for (int i = 0; i < 2; i++) {
        int x = i ? EYE_GAP / 2 + EYE_W / 2 : -(EYE_GAP / 2 + EYE_W / 2);
        f->glow[i] = NULL;
        if (glow_dsc.data) {
            f->glow[i] = ui_icon(f->root, &glow_dsc, C_EYE);
            lv_obj_align(f->glow[i], LV_ALIGN_CENTER, x, -26);
        }
        f->eye[i] = lv_obj_create(f->root);
        ui_plain(f->eye[i]);
        lv_obj_set_style_bg_color(f->eye[i], C_EYE, 0);
        lv_obj_set_style_bg_opa(f->eye[i], LV_OPA_COVER, 0);
        lv_obj_set_style_radius(f->eye[i], LV_RADIUS_CIRCLE, 0);
        lv_obj_set_size(f->eye[i], EYE_W, EYE_H);
        lv_obj_align(f->eye[i], LV_ALIGN_CENTER, x, -26);
        /* happy eyes: upside-down arcs, hidden until morning */
        f->happy[i] = arc_line(f->root, 78, 200, 340, 12);
        lv_obj_align(f->happy[i], LV_ALIGN_CENTER, x, -6);
        lv_obj_add_flag(f->happy[i], LV_OBJ_FLAG_HIDDEN);
    }
    f->mouth = arc_line(f->root, 54, 30, 150, 7);
    lv_obj_align(f->mouth, LV_ALIGN_CENTER, 0, 70);
    f->talk = lv_obj_create(f->root);
    ui_plain(f->talk);
    lv_obj_set_size(f->talk, 34, 10);
    lv_obj_set_style_radius(f->talk, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_bg_color(f->talk, C_EYE, 0);
    lv_obj_set_style_bg_opa(f->talk, LV_OPA_COVER, 0);
    lv_obj_align(f->talk, LV_ALIGN_CENTER, 0, 74);
    lv_obj_add_flag(f->talk, LV_OBJ_FLAG_HIDDEN);
    f->open = 100;
    f->eye_h = EYE_H;
    f->mood = MOOD_NEUTRAL;
    f->blink_timer = NULL;
    f->talk_timer = NULL;
}

void face_set_open(face_t *f, int pct)
{
    if (pct < 0) pct = 0;
    if (pct > 100) pct = 100;
    if (pct == f->open) return;                  /* called every second: don't cut a blink short */
    f->open = pct;
    eyes_height(f, EYE_MIN + (f->eye_h - EYE_MIN) * pct / 100);
    bool hide = pct < 30 || f->talk_timer;
    if (hide) lv_obj_add_flag(f->mouth, LV_OBJ_FLAG_HIDDEN);
    else lv_obj_remove_flag(f->mouth, LV_OBJ_FLAG_HIDDEN);
}

void face_set_mood(face_t *f, face_mood_t mood)
{
    if (mood == f->mood) return;
    f->mood = mood;
    face_set_happy(f, mood == MOOD_HAPPY);
    f->eye_h = mood == MOOD_SURPRISED ? EYE_H + 18 : (mood == MOOD_SAD ? EYE_H - 34 : EYE_H);
    for (int i = 0; i < 2; i++) {
        lv_obj_set_style_translate_y(f->eye[i], mood == MOOD_SAD ? 14 : 0, 0);
        if (f->glow[i]) lv_obj_set_style_translate_y(f->glow[i], mood == MOOD_SAD ? 14 : 0, 0);
    }
    /* a sad face turns the smile over */
    lv_arc_set_bg_angles(f->mouth, mood == MOOD_SAD ? 215 : 30, mood == MOOD_SAD ? 325 : 150);
    lv_obj_align(f->mouth, LV_ALIGN_CENTER, 0, mood == MOOD_SAD ? 94 : 70);
    int open = mood == MOOD_SLEEPY ? 36 : 100;
    f->open = -1;
    face_set_open(f, open);
}

void face_set_tint(face_t *f, lv_color_t c)
{
    for (int i = 0; i < 2; i++) {
        lv_obj_set_style_bg_color(f->eye[i], c, 0);
        if (f->glow[i]) lv_obj_set_style_image_recolor(f->glow[i], c, 0);
    }
}

static void talk_exec(void *var, int32_t v) { lv_obj_set_height(var, v); }

static void talk_timer_cb(lv_timer_t *t)
{
    face_t *f = lv_timer_get_user_data(t);
    lv_anim_t a;
    lv_anim_init(&a);
    lv_anim_set_var(&a, f->talk);
    lv_anim_set_exec_cb(&a, talk_exec);
    lv_anim_set_values(&a, lv_obj_get_height(f->talk), 6 + rand() % 22);
    lv_anim_set_duration(&a, 90);
    lv_anim_set_path_cb(&a, lv_anim_path_ease_out);
    lv_anim_start(&a);
    lv_timer_set_period(t, 100 + rand() % 70);
}

void face_set_talking(face_t *f, bool on)
{
    if (on && !f->talk_timer) {
        lv_obj_remove_flag(f->talk, LV_OBJ_FLAG_HIDDEN);
        lv_obj_add_flag(f->mouth, LV_OBJ_FLAG_HIDDEN);
        f->talk_timer = lv_timer_create(talk_timer_cb, 120, f);
    } else if (!on && f->talk_timer) {
        lv_timer_delete(f->talk_timer);
        f->talk_timer = NULL;
        lv_anim_delete(f->talk, NULL);
        lv_obj_set_height(f->talk, 10);
        lv_obj_add_flag(f->talk, LV_OBJ_FLAG_HIDDEN);
        if (f->open >= 30) lv_obj_remove_flag(f->mouth, LV_OBJ_FLAG_HIDDEN);
    }
}

void face_delete_timers(face_t *f)
{
    face_auto_blink(f, false);
    face_set_talking(f, false);
}

void face_set_happy(face_t *f, bool happy)
{
    for (int i = 0; i < 2; i++) {
        if (happy) {
            lv_obj_add_flag(f->eye[i], LV_OBJ_FLAG_HIDDEN);
            if (f->glow[i]) lv_obj_add_flag(f->glow[i], LV_OBJ_FLAG_HIDDEN);
            lv_obj_remove_flag(f->happy[i], LV_OBJ_FLAG_HIDDEN);
        } else {
            lv_obj_remove_flag(f->eye[i], LV_OBJ_FLAG_HIDDEN);
            if (f->glow[i]) lv_obj_remove_flag(f->glow[i], LV_OBJ_FLAG_HIDDEN);
            lv_obj_add_flag(f->happy[i], LV_OBJ_FLAG_HIDDEN);
        }
    }
}

static void blink_exec(void *var, int32_t v)
{
    face_t *f = var;
    int h = EYE_MIN + (f->eye_h - EYE_MIN) * f->open / 100;
    eyes_height(f, EYE_MIN + (h - EYE_MIN) * v / 100);
}

void face_blink(face_t *f)
{
    if (f->open < 50) return;
    lv_anim_t a;
    lv_anim_init(&a);
    lv_anim_set_var(&a, f);
    lv_anim_set_exec_cb(&a, blink_exec);
    lv_anim_set_values(&a, 100, 0);
    lv_anim_set_duration(&a, 80);
    lv_anim_set_playback_duration(&a, 140);
    lv_anim_set_path_cb(&a, lv_anim_path_ease_in_out);
    lv_anim_start(&a);
}

static void glance_exec(void *var, int32_t v)
{
    face_t *f = var;
    lv_obj_set_style_translate_x(f->root, v, 0);
}

void face_glance(face_t *f, int dx)
{
    if (f->open < 50) return;
    if (!dx) dx = (rand() % 2 ? 1 : -1) * (12 + rand() % 8);
    lv_anim_t a;
    lv_anim_init(&a);
    lv_anim_set_var(&a, f);
    lv_anim_set_exec_cb(&a, glance_exec);
    lv_anim_set_values(&a, 0, dx);
    lv_anim_set_duration(&a, 260);
    lv_anim_set_playback_delay(&a, 900 + rand() % 1500);
    lv_anim_set_playback_duration(&a, 320);
    lv_anim_set_path_cb(&a, lv_anim_path_ease_in_out);
    lv_anim_start(&a);
}

static void blink_timer_cb(lv_timer_t *t)
{
    face_t *f = lv_timer_get_user_data(t);
    if (rand() % 6 == 0) {
        face_glance(f, 0);
        lv_timer_set_period(t, 4000 + rand() % 3000);
        return;
    }
    face_blink(f);
    if (rand() % 4 == 0) lv_timer_set_period(t, 260);    /* sometimes a quick double blink */
    else lv_timer_set_period(t, 2600 + rand() % 3600);
}

void face_auto_blink(face_t *f, bool on)
{
    if (on && !f->blink_timer) {
        f->blink_timer = lv_timer_create(blink_timer_cb, 3000, f);
    } else if (!on && f->blink_timer) {
        lv_timer_delete(f->blink_timer);
        f->blink_timer = NULL;
    }
}
