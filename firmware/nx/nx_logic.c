#include "nx_logic.h"
#include <stdio.h>
#include <string.h>

void nx_settings_defaults(nx_settings *s) {
  memset(s, 0, sizeof *s);
  strcpy(s->name, "NOCTIS"); s->alarm_h = 7; s->alarm_m = 0; s->alarm_on = true; s->alarm_days = 0x1F; s->ramp = true;
  s->bright = 80; s->sound = true; s->clock24 = true; s->record = false; s->theme = NX_THEME_WHITE;
  strcpy(s->tz, "EET-2EEST,M3.5.0/3,M10.5.0/4");
  strcpy(s->city, "Limassol"); s->lat = 34.68f; s->lon = 33.04f;
}
int nx_minutes(const struct tm *t) { return t->tm_hour * 60 + t->tm_min; }
int nx_alarm_min(const nx_settings *s) { return s->alarm_h * 60 + s->alarm_m; }
int nx_wake_min(const nx_settings *s) { return s->alarm_on ? nx_alarm_min(s) : 420; }
int nx_bed_min(const nx_settings *s) { return ((nx_wake_min(s) - 465) % 1440 + 1440) % 1440; }
bool nx_in_range(int x, int a, int b) { return a <= b ? (x >= a && x < b) : (x >= a || x < b); }
nx_phase nx_phase_of(const nx_settings *s, const struct tm *t, bool manual) {
  int m = nx_minutes(t), bed = nx_bed_min(s), wake = nx_wake_min(s);
  if (manual || nx_in_range(m, bed, wake)) return NX_PH_NIGHT;
  if (nx_in_range(m, (bed - 180 + 1440) % 1440, bed)) return NX_PH_EVENING;
  return NX_PH_DAY;
}
bool nx_alarm_due_today(const nx_settings *s, const struct tm *t) {
  int dow = (t->tm_wday + 6) % 7; /* Monday = 0 */
  return s->alarm_on && (s->alarm_days & (1 << dow));
}
void nx_fmt_min(char *o, size_t n, int m, bool c24) {
  m = ((m % 1440) + 1440) % 1440;
  if (c24) snprintf(o, n, "%02d:%02d", m / 60, m % 60);
  else { int h = m / 60 % 12; if (!h) h = 12; snprintf(o, n, "%d:%02d %s", h, m % 60, m / 60 >= 12 ? "PM" : "AM"); }
}
void nx_fmt_dur(char *o, size_t n, int m) {
  if (m < 60) snprintf(o, n, "%d min", m);
  else if (m % 60) snprintf(o, n, "%d h %d min", m / 60, m % 60);
  else snprintf(o, n, "%d h", m / 60);
}
void nx_spoken_clock(char *o, size_t n, int h, int m, bool c24) {
  if (c24) { if (m) snprintf(o, n, "%d:%02d", h, m); else snprintf(o, n, "%d o'clock", h); return; }
  int hh = h % 12; if (!hh) hh = 12;
  if (m) snprintf(o, n, "%d:%02d", hh, m); else snprintf(o, n, "%d o'clock", hh);
}
void nx_long_date(char *o, size_t n, const struct tm *t) {
  static const char *D[] = {"Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"};
  static const char *M[] = {"January","February","March","April","May","June","July","August","September","October","November","December"};
  snprintf(o, n, "%s %d %s", D[t->tm_wday % 7], t->tm_mday, M[t->tm_mon % 12]);
}
const char *nx_status(const nx_settings *s, const struct tm *t, nx_phase ph, int snooze, char *b, size_t n, int *icon) {
  int m = nx_minutes(t); char a[16], d[24];
  if (snooze >= 0) { nx_fmt_min(a, sizeof a, snooze, s->clock24); snprintf(b, n, "Snoozing until %s", a); *icon = 2; }
  else if (ph == NX_PH_EVENING) { nx_fmt_min(a, sizeof a, nx_bed_min(s), s->clock24); nx_fmt_dur(d, sizeof d, (nx_bed_min(s) - m + 1440) % 1440); snprintf(b, n, "Bed by %s  ·  %s", a, d); *icon = 1; }
  else if (s->alarm_on) { nx_fmt_min(a, sizeof a, nx_alarm_min(s), s->clock24);
    if (ph == NX_PH_NIGHT) { nx_fmt_dur(d, sizeof d, (nx_alarm_min(s) - m + 1440) % 1440); snprintf(b, n, "%s  ·  in %s", a, d); } else snprintf(b, n, "%s", a); *icon = 0; }
  else { snprintf(b, n, "No alarm"); *icon = 3; }
  return b;
}
