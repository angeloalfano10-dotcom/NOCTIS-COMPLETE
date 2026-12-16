/* Minimal iCalendar reader: next events from a calendar feed URL (Google/Apple/Outlook "secret address").
 * Handles folded lines, UTC / floating / TZID times (TZID is treated as the device's local zone),
 * all-day events, and simple DAILY/WEEKLY recurrence with BYDAY and UNTIL. */
#pragma once
#include <stdbool.h>
#include <time.h>
typedef struct { time_t start; bool allday; char title[48]; } nx_event;
/* events starting in [from, to), sorted by start. Returns count (<= max). Uses localtime() / mktime() for the device zone. */
int nx_ics_parse(const char *text, time_t from, time_t to, nx_event *out, int max);
