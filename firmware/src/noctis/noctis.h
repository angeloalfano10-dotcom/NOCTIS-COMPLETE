/* SleepOS public entry points. Call with the LVGL lock held. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "lvgl.h"

void noctis_start(void);        /* fonts, alarm settings, home screen, 1 s tick */
void noctis_go_home(void);      /* back to the face */
void noctis_go_menu(void);      /* back to the menu (used by the test app) */
void noctis_view_other(void);   /* another app or page owns the screen (the face stops updating) */
void noctis_wake_demo(void);    /* run a fast wake-up: 20 s sunrise, then the alarm */

/* Alarms (alarms.c): up to NOCTIS_ALARM_MAX, each repeating on some weekdays or set for one date.
 * Used by the menu and the assistant's tools. Call with the LVGL lock held. */
#include <time.h>
#define NOCTIS_ALARM_MAX 8
#define NOCTIS_EVERY_DAY 0x7F
typedef struct {
    uint8_t hour, minute, sunrise_min;   /* sunrise_min: 0, 5, 10 or 20 minutes of light before it */
    uint8_t days;                        /* bit 0 = Sunday .. bit 6 = Saturday; 0 = once, on the date */
    uint16_t year;
    uint8_t month, mday;                 /* the date, for a one-off alarm */
    uint8_t enabled, used;
    char label[22];                      /* shown when it rings, e.g. "Dentist" */
} noctis_alarm_t;
/* NOCTIS merge: never change the legacy alarm blob layout. */
typedef struct {
    char id[33];
    uint8_t window;
} alarm_link_t;
typedef struct {
    noctis_alarm_t rows[8];
    alarm_link_t links[8];
    int64_t rang[8];
    uint32_t revision, serial;
    uint8_t tones[8]; /* 0 follows defaults. 1..13 are explicit choices. */
} alarm_book_t;
const alarm_book_t *alarm_book(void);
bool alarm_replace(alarm_book_t *next);
/* NOCTIS merge: stored order is append-only. */
#define NOCTIS_FIELD_COUNT 4
#define NOCTIS_TONE_COUNT 13
extern const char *const noctis_sounds[NOCTIS_TONE_COUNT];
void noctis_gallery(int selected, void (*pick)(int));
int noctis_tone(int slot);
void noctis_preview(int tone);
void noctis_preview_stop(void);
bool alarm_early(const char *id, time_t now);
const noctis_alarm_t *noctis_alarm_at(int slot);           /* NULL if the slot is empty */
#define NOCTIS_ALARM_NO_SLOT (-1)
#define NOCTIS_ALARM_UNCONFIRMED (-2)
int noctis_alarm_save(int slot, const noctis_alarm_t *a);  /* slot -1 adds; returns the slot only after read-back */
bool noctis_alarm_remove(int slot);
/* A skip belongs to exactly one upcoming repeat. Editing that slot clears it. */
time_t noctis_alarm_skipped(time_t now, int *slot);
bool noctis_alarm_skip(time_t now, int slot, time_t occurrence);
bool noctis_alarm_undo_skip(time_t now);
bool noctis_alarm_next(time_t now, time_t *when, int *slot);
void noctis_alarm_describe(const noctis_alarm_t *a, char *buf, size_t n);   /* "Every day", "Wed 28 Oct" */
/* when: "today", "tomorrow", "wednesday" (the next one), "every day", "weekdays", "weekends",
 * "mondays" / "every monday" / "mon, wed", or "YYYY-MM-DD". Uses a->hour and a->minute. */
bool noctis_alarm_set_when(noctis_alarm_t *a, const char *when, time_t now);
int noctis_alarm_poll(time_t now, int *seconds_to_ring); /* NX: consume at ring time */
int noctis_alarm_due(time_t now, int *seconds_to_ring);    /* os.c's tick: the slot whose sunrise starts now */
bool noctis_alarm_pending(int slot);
bool noctis_alarm_rang(int slot);                          /* a one-off has rung: remove it */
bool noctis_alarm_is_past(const noctis_alarm_t *a, time_t now);   /* a one-off whose date and time are over */
int noctis_alarm_find(const noctis_alarm_t *a);            /* the slot of an alarm at the same time on the same days, or -1 */
void noctis_alarm_tidy(time_t now);                        /* drop one-off alarms whose time passed unrung */
void noctis_alarms_page(void);
void noctis_alarm_edit_page(int slot);
bool noctis_alarm_editing(void);
void noctis_nap_page(void);

/* Personality: how NOCTIS talks, chosen during onboarding (and in the menu). The assistant reads it
 * through a device tool, so changing it here changes the next conversation. */
typedef enum { NOCTIS_STYLE_WARM, NOCTIS_STYLE_CALM, NOCTIS_STYLE_PRO, NOCTIS_STYLE_COUNT } noctis_style_t;
noctis_style_t noctis_style(void);
void noctis_style_set(noctis_style_t style);
const char *noctis_style_name(noctis_style_t style);    /* "Warm", "Calm", "Professional" */
const char *noctis_style_guide(noctis_style_t style);   /* how the assistant should speak */

/* Voice: who NOCTIS sounds like (a xiaozhi.me voice), changed by asking NOCTIS (there is no page for it). The
 * assistant's agent holds the real setting; after a change it stays "pending" until the NOCTIS server has switched
 * the agent. */
int noctis_voice(void);
int noctis_voice_count(void);
const char *noctis_voice_name(int voice);   /* "Emily", "Sarah", ... */
const char *noctis_voice_id(int voice);     /* the xiaozhi.me voice id */
void noctis_voice_set(int voice);
bool noctis_voice_pending(void);
void noctis_voice_applied(void);

/* onboarding (onboard.c): first-start setup, and its pages reused from the menu */
bool noctis_onboarding_needed(void);
void noctis_onboarding_start(void);
void noctis_onboarding_begin(void);      /* the steps after NOCTIS's own welcome (NOCTIS UI) */
void noctis_onboarding_finished(void);   /* NOCTIS UI: the bridge takes it from there ("All set") */
void noctis_personality_settings(void);
void noctis_wifi_settings(void);
void noctis_calendar_settings(void);    /* Google Calendar: link it (QR code) or disconnect it */
void noctis_show_qr(const char *url, const char *caption);   /* a link for the phone, e.g. Google Calendar */

/* The voice assistant tells the face what it is doing. Call with the LVGL lock held. */
typedef enum { NOCTIS_AI_IDLE, NOCTIS_AI_CONNECTING, NOCTIS_AI_LISTENING, NOCTIS_AI_SPEAKING } noctis_ai_t;
void noctis_ai_state(noctis_ai_t state);
void noctis_ai_text(const char *role, const char *text);   /* "user", "assistant" or "system"; "" clears */
void noctis_ai_emotion(const char *emotion);                /* "happy", "sad", "surprised", ... */
/* the last conversation ("User: ... / NOCTIS: ..." lines, newest last) and how long ago it ended, so the
 * assistant can carry on from it; "" if there was none */
const char *noctis_recent_chat(int *minutes_ago);
void noctis_noise(void);   /* a sudden loud sound in the room (the board's microphone) */

/* screenshots and timing: show one screen in a fixed state.
 * anim = false: switch instantly; true: the normal transition into that screen */
enum { SHOT_FACE, SHOT_CLOCK, SHOT_MENU, SHOT_ALARM, SHOT_SUNRISE, SHOT_RING, SHOT_MORNING, SHOT_TIME,
       SHOT_AI_LISTEN, SHOT_AI_SPEAK, SHOT_COUNT };
void noctis_debug_show(int shot, bool anim);
void noctis_onboarding_show(int step);   /* screenshots: 0 welcome .. 5 done, 6 QR code, 8 calendar step, 9 calendar settings */
