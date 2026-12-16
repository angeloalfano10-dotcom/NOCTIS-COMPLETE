/* SleepOS public entry points. Call with the LVGL lock held. */
#pragma once
#include <stdbool.h>
#include "lvgl.h"

void noctis_start(void);        /* fonts, alarm settings, home screen, 1 s tick */
void noctis_go_home(void);      /* back to the face */
void noctis_go_menu(void);      /* back to the menu (used by the test app) */
void noctis_wake_demo(void);    /* run a fast wake-up: 20 s sunrise, then the alarm */

/* the alarm, for the assistant's tools ("wake me at 6:30"). Call with the LVGL lock held. */
typedef struct { int hour, minute, sunrise_min; bool enabled; } noctis_alarm_t;
noctis_alarm_t noctis_alarm_get(void);
void noctis_alarm_set(noctis_alarm_t a);    /* saved at once; sunrise_min is 0, 5, 10 or 20 */

/* The voice assistant tells the face what it is doing. Call with the LVGL lock held. */
typedef enum { NOCTIS_AI_IDLE, NOCTIS_AI_CONNECTING, NOCTIS_AI_LISTENING, NOCTIS_AI_SPEAKING } noctis_ai_t;
void noctis_ai_state(noctis_ai_t state);
void noctis_ai_text(const char *role, const char *text);   /* "user", "assistant" or "system"; "" clears */
void noctis_ai_emotion(const char *emotion);                /* "happy", "sad", "surprised", ... */

/* screenshots and timing: show one screen in a fixed state.
 * anim = false: switch instantly; true: the normal transition into that screen */
enum { SHOT_FACE, SHOT_CLOCK, SHOT_MENU, SHOT_ALARM, SHOT_SUNRISE, SHOT_RING, SHOT_MORNING, SHOT_TIME,
       SHOT_AI_LISTEN, SHOT_AI_SPEAK, SHOT_COUNT };
void noctis_debug_show(int shot, bool anim);
