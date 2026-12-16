/* Device-independent OS logic: time phases, bedtime, wording. */
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <time.h>

typedef enum { NX_PH_DAY, NX_PH_EVENING, NX_PH_NIGHT } nx_phase;
typedef enum { NX_THEME_WHITE, NX_THEME_WARM } nx_theme_id;

typedef struct {
  char name[24];
  uint8_t alarm_h, alarm_m; bool alarm_on; uint8_t alarm_days; /* bit0 = Monday .. bit6 = Sunday */
  bool ramp;
  uint8_t bright;   /* 5..100 */
  bool sound, clock24, record; /* record: snore estimate on */
  nx_theme_id theme;
  char tz[48];      /* POSIX TZ */
  char city[24]; float lat, lon;
  char ics_url[160];
  char voice_url[120];
  char wifi_ssid[33]; char wifi_pass[65];
} nx_settings;

void nx_settings_defaults(nx_settings *s);
int  nx_minutes(const struct tm *t);                       /* minutes since midnight */
int  nx_alarm_min(const nx_settings *s);
int  nx_wake_min(const nx_settings *s);                    /* alarm, or 07:00 when off */
int  nx_bed_min(const nx_settings *s);                     /* wake − 7 h 30 − 15 min */
bool nx_in_range(int x, int a, int b);                     /* [a,b) on a 24 h ring */
nx_phase nx_phase_of(const nx_settings *s, const struct tm *t, bool manual_sleep);
bool nx_alarm_due_today(const nx_settings *s, const struct tm *t);  /* honours weekday mask */
void nx_fmt_min(char *out, size_t n, int minutes, bool clock24);
void nx_fmt_dur(char *out, size_t n, int minutes);
void nx_spoken_clock(char *out, size_t n, int h, int m, bool clock24);
void nx_long_date(char *out, size_t n, const struct tm *t);   /* "Saturday 3 October" */
const char *nx_status(const nx_settings *s, const struct tm *t, nx_phase ph, int snooze_until_min, char *buf, size_t n, int *icon);
/* icon: 0 alarm, 1 bed, 2 moon, 3 off */
