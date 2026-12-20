/* SleepOS shared UI pieces: colours, fonts, helpers, the night and sunrise skies and the face.
 *
 * Look: a bedside device in a dark room. Pages sit on a deep night sky that lifts slightly
 * towards the bottom (where the sun comes up at wake-up time), text is warm moonlight, and
 * only two accents are used: periwinkle for controls, ember peach for the alarm and waking up.
 * The panel is RGB565, so every gradient here is drawn by our own dithered renderer (LVGL's
 * would band into visible stripes). */
#pragma once
#include <stdbool.h>
#include "lvgl.h"

#ifdef NOCTIS_NX
/* the NOCTIS OS aurora palette (nx_theme.c): deep OLED black, crisp white, cool lavender-grey, obsidian-indigo tiles */
#define C_BLACK   lv_color_hex(0x000000)
#define C_NIGHT   lv_color_hex(0x000000)
#define C_TEXT    lv_color_hex(0xF5F5F7)
#define C_EYE     C_TEXT
#define C_DIM     lv_color_hex(0xA4A4B6)
#define C_FAINT   lv_color_hex(0x4E4E62)
#define C_LINE    lv_color_hex(0x27253B)
#define C_PRESS   lv_color_hex(0x232136)
#define C_PERI    lv_color_hex(0xA89AFF)
#define C_PEACH   lv_color_hex(0xFFB347)
#define C_NAVY    lv_color_hex(0x0A0A0E)
#define C_TILE    lv_color_hex(0x12111B)
#else
#define C_BLACK   lv_color_hex(0x000000)   /* the face: as little light as possible at night */
#define C_NIGHT   lv_color_hex(0x000810)   /* the night sky above the horizon glow (exact in RGB565) */
#define C_TEXT    lv_color_hex(0xF3ECE0)   /* moonlight */
#define C_EYE     C_TEXT
#define C_DIM     lv_color_hex(0x7E86A6)   /* secondary text */
#define C_FAINT   lv_color_hex(0x343B5E)   /* wheel rows away from the selection */
#define C_LINE    lv_color_hex(0x1B2142)   /* hairlines, tracks */
#define C_PRESS   lv_color_hex(0x151B36)   /* pressed rows */
#define C_PERI    lv_color_hex(0x8BA0FF)   /* controls */
#define C_PEACH   lv_color_hex(0xFFD2A0)   /* alarm, wake-up, the main action */
#define C_NAVY    lv_color_hex(0x0A1026)   /* text on peach / periwinkle */

#endif

extern lv_font_t *f_clock;   /* 150 px light: the big clock */
extern lv_font_t *f_h1;      /* 64 px light: wheels, wake-up time */
extern lv_font_t *f_h2;      /* 36 px light: page titles */
extern lv_font_t *f_body;    /* 26 px medium: rows, buttons */
extern lv_font_t *f_small;   /* 20 px medium: values, captions */
extern bool ui_no_anim;      /* screenshots: switch screens instantly */

extern const lv_image_dsc_t icon_bell, icon_sunrise, icon_clock, icon_sliders, icon_back, icon_down, icon_moon,
                            icon_calendar, icon_smile, icon_restart;

void ui_fonts_init(void);
void ui_plain(lv_obj_t *obj);          /* no background, border, padding, scrolling or clicks */

lv_obj_t *ui_screen(lv_color_t bg);    /* plain screen */
lv_obj_t *ui_page(void);               /* screen on the night sky */
lv_obj_t *ui_label(lv_obj_t *parent, const lv_font_t *font, lv_color_t color, const char *txt);
lv_obj_t *ui_icon(lv_obj_t *parent, const lv_image_dsc_t *icon, lv_color_t color);

lv_obj_t *ui_button(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, void *user);          /* quiet pill */
lv_obj_t *ui_button_main(lv_obj_t *parent, const char *txt, lv_event_cb_t cb, void *user);     /* peach pill */
lv_obj_t *ui_icon_button(lv_obj_t *parent, const lv_image_dsc_t *icon, lv_event_cb_t cb, void *user);
lv_obj_t *ui_header(lv_obj_t *scr, const char *title, lv_event_cb_t back, void *user);         /* back + title */

/* Page-local confirmation: cancel returns to the editor; confirm navigates away. */
void ui_confirm_loss(const char *question, const char *action, lv_event_cb_t confirm);

/* list rows: icon (or NULL), label, value on the right (or NULL); hairline under all but the last */
lv_obj_t *ui_list(lv_obj_t *parent, int y, int h);
lv_obj_t *ui_row(lv_obj_t *list, const lv_image_dsc_t *icon, const char *label, const char *value,
                 lv_event_cb_t cb, void *user);
lv_obj_t *ui_row_value(lv_obj_t *row);

lv_obj_t *ui_wheel(lv_obj_t *parent, const char *opts, int sel, int w, bool big, bool loop);
void ui_wheel_fade(lv_obj_t *wheel);   /* after sizing: rows fade out towards the edges */
lv_obj_t *ui_switch(lv_obj_t *parent, bool on);
lv_obj_t *ui_segmented(lv_obj_t *parent, const char **map, int sel, int w);
/* hour and minute wheels with a colon between them, centred (alarm and time pages) */
void ui_time_wheels(lv_obj_t *scr, int y, int h, int hour, int minute, lv_obj_t **wh, lv_obj_t **wm);

/* screen changes: UP slides the new screen in from the bottom (menu), DOWN slides the old one
 * away (back to the face), LEFT/RIGHT go deeper / back. No cross-fades: they cost a full-screen
 * blend per frame on this chip. */
typedef enum { UI_CUT, UI_UP, UI_DOWN, UI_LEFT, UI_RIGHT } ui_anim_t;
void ui_load(lv_obj_t *scr, ui_anim_t anim);  /* happens right after the current event */
void ui_load_flush(void);                      /* do a queued screen change now (not from an event) */
extern lv_obj_t *ui_keep_scr;                  /* a screen that is left alive when another loads (the NOCTIS UI's) */
/* set by the board's display driver: does the slide itself (at 60 fps) and loads scr; returns
 * false to fall back to LVGL's screen animation (the simulator) */
extern bool (*ui_slide_hook)(lv_obj_t *scr, ui_anim_t anim);

/* Sunrise sky: full-screen dithered render with a sun glow rising from below.
 * progress 0 = night, 1000 = full morning. Owns a 480x480 buffer, freed with the object. */
lv_obj_t *ui_sky(lv_obj_t *parent);
void ui_sky_set(lv_obj_t *sky, int progress);

/* The NOCTIS face: two glowing eyes and a small smile. */
typedef enum { MOOD_NEUTRAL, MOOD_HAPPY, MOOD_SAD, MOOD_SURPRISED, MOOD_SLEEPY } face_mood_t;

typedef struct {
    lv_obj_t *root;
    lv_obj_t *glow[2];
    lv_obj_t *eye[2];
    lv_obj_t *happy[2];
    lv_obj_t *mouth;
    lv_obj_t *talk;                    /* the open mouth while speaking */
    int open;                          /* 0 = closed line, 100 = fully open */
    int eye_h;                         /* full eye height for the current mood */
    face_mood_t mood;
    lv_timer_t *blink_timer, *talk_timer;
} face_t;

void face_create(face_t *f, lv_obj_t *parent);
void face_delete_timers(face_t *f);          /* before the face's screen goes */
void face_set_open(face_t *f, int pct);
void face_set_happy(face_t *f, bool happy);
void face_set_mood(face_t *f, face_mood_t mood);
void face_set_tint(face_t *f, lv_color_t c); /* eye colour: C_EYE normally, periwinkle while listening */
void face_set_talking(face_t *f, bool on);   /* mouth moves while the assistant speaks */
void face_blink(face_t *f);
void face_auto_blink(face_t *f, bool on);    /* blinks now and then, and glances to the side */
void face_glance(face_t *f, int dx);         /* look to the side for a moment (0 = random) */
