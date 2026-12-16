#pragma once
#include <stdbool.h>
#include <stdint.h>

/* Sleep/clock UI and the platform's alarm timer share this countdown. Keep
 * elapsed time separate from wall time so a time-zone/time-sync jump cannot
 * shorten a snooze or add an hour to it. LVGL's tick can wrap during a snooze. */
typedef struct {
    uint32_t started_ms;
    uint32_t duration_ms;
} nx_snooze;

static inline int nx_snooze_minutes(int minutes)
{
    return minutes == 5 || minutes == 15 ? minutes : 9;
}

static inline void nx_snooze_start(nx_snooze *s, uint32_t tick, int minutes)
{
    s->started_ms = tick;
    s->duration_ms = (uint32_t)nx_snooze_minutes(minutes) * 60000u;
}

static inline void nx_snooze_clear(nx_snooze *s)
{
    s->duration_ms = 0;
}

static inline uint32_t nx_snooze_remaining_ms(const nx_snooze *s, uint32_t tick)
{
    uint32_t elapsed = tick - s->started_ms;
    return elapsed < s->duration_ms ? s->duration_ms - elapsed : 0;
}

static inline bool nx_snooze_due(const nx_snooze *s, uint32_t tick)
{
    return s->duration_ms != 0 && nx_snooze_remaining_ms(s, tick) == 0;
}
