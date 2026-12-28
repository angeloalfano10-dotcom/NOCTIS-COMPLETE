/* SleepOS alarms: up to eight, each either repeating on chosen weekdays or set for one date
 * ("Wednesday at 4:30", "30 minutes before the dentist"). A one-off alarm is removed once it has
 * rung. The wake-up itself (sunrise, chime, snooze) lives in os.c; this file keeps the list,
 * works out when the next one is due, and has the Alarms pages. */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "noctis.h"
#include "hal.h"
#include "ui.h"

static alarm_book_t book;
#define alarms book.rows
#define fired book.rang
static time_t early[8];       /* the ring time each slot last fired for */
static bool loaded;
/* NOCTIS merge: a ringing or snoozed occurrence is only reserved in RAM.
 * Saving a different alarm must not accidentally mark this one stopped. */
static time_t pending[NOCTIS_ALARM_MAX];
static bool handled(int i, time_t at) { return fired[i] == at || pending[i] == at; }
/* Kept separate so existing alarm blobs stay readable across upgrades. */
static struct { int64_t when; int32_t slot, reserved; } skip;
/* Erased, not overwritten: that works even when the settings storage is full, so an undone skip can't come back after
 * a restart and silence the alarm. */
static bool clear_skip(int slot)
{
    if (skip.when && skip.slot == slot) {
        if (!hal_settings_erase("skip_v1")) return false;
        skip.when = 0;
    }
    return true;
}

/* A power cut, a restart or a late clock must not lose a wake-up: an alarm missed by up to this long still rings.
 * rang[] marks an occurrence as handled, so nothing rings twice. */
#define LATE_S (30 * 60)

static const char *DAY_SHORT[] = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
static const char *DAY_LONG[] = { "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" };
static const char *MONTH_SHORT[] = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

/* ---------------------------------------------------------------- store */
/* NOCTIS merge: on/off changes use a single NVS entry. The upper word
 * identifies the exact full snapshot. A newer full save supersedes this
 * word without a second write or a window where both keys must change.
 * Bits 8..31 count edits for the phone's stale-write check. */
#define SWITCH_KEY "alarm_sw1"
static void restore_switches(alarm_book_t *dst)
{
    uint64_t word;
    if (!hal_settings_load(SWITCH_KEY, &word, sizeof word) ||
        (uint32_t)(word >> 32) != dst->revision) return;
    uint32_t edits = (uint32_t)word >> 8;
    if (!edits) return;
    for (int i = 0; i < NOCTIS_ALARM_MAX; ++i)
        if (dst->rows[i].used) dst->rows[i].enabled = (word >> i) & 1u;
    dst->revision += edits;
}

static bool switch_only(alarm_book_t *base, const alarm_book_t *next, uint64_t *word)
{
    if (!hal_settings_load("alarm_book3", base, sizeof *base)) return false;
    uint32_t edits = next->revision - base->revision;
    if (!edits || edits > 0xffffffu) return false;
    *word = ((uint64_t)base->revision << 32) | (edits << 8);
    base->revision = next->revision;
    for (int i = 0; i < NOCTIS_ALARM_MAX; ++i) {
        if (!base->rows[i].used) continue;
        base->rows[i].enabled = next->rows[i].enabled;
        if (next->rows[i].enabled) *word |= 1u << i;
    }
    /* Compare against flash, not the live book. A new date, label, tone,
     * ID or handled occurrence must always reach a full checkpoint. */
    return !memcmp(base, next, sizeof *base);
}

static bool persist(alarm_book_t *next)
{
    next->revision++;
    for (int i = 0; i < 8; ++i) {
        if (!next->rows[i].used) {
            memset(&next->links[i], 0, sizeof next->links[i]);
            next->rang[i] = 0;
            next->tones[i] = 0;
        } else if (!next->links[i].id[0]) {
            snprintf(next->links[i].id, 33, "n-%lu", (unsigned long)++next->serial);
        }
    }
    alarm_book_t check;
    uint64_t word, readback;
    bool ok;
    if (switch_only(&check, next, &word)) {
        ok = hal_settings_save(SWITCH_KEY, &word, sizeof word) &&
             hal_settings_load(SWITCH_KEY, &readback, sizeof readback) && word == readback;
    } else {
        ok = hal_settings_save("alarm_book3", next, sizeof *next) &&
             hal_settings_load("alarm_book3", &check, sizeof check) && !memcmp(&check, next, sizeof check);
    }
    if (!ok) next->revision--;   /* failed saves must not poison the draft or the phone revision */
    return ok;
}

static bool save_all(void) { return persist(&book); }

static time_t ring_on(const noctis_alarm_t *a, time_t now, int days_ahead);

/* A new or changed alarm starts from now: its time earlier today (or just before midnight) isn't a missed one. */
static void start_fresh(alarm_book_t *next, int i)
{
    struct tm t;
    hal_get_time(&t);
    if (!next->rows[i].used || !next->rows[i].enabled || t.tm_year < 125) return;
    time_t now = mktime(&t);
    for (int k = -1; k <= 0; k++) {
        time_t at = ring_on(&next->rows[i], now, k);
        if (at && at + 60 <= now && now < at + LATE_S && at > next->rang[i]) next->rang[i] = at;
    }
}

bool alarm_replace(alarm_book_t *next)
{
    if (next->revision != book.revision) return false;
    for (int i = 0; i < 8; i++)
        if (memcmp(&book.rows[i], &next->rows[i], sizeof book.rows[i])) start_fresh(next, i);
    if (!persist(next)) return false;
    for (int i = 0; i < 8; i++) {
        if (memcmp(&book.rows[i], &next->rows[i], sizeof book.rows[i]) ||
            strcmp(book.links[i].id, next->links[i].id)) {
            clear_skip(i);
            early[i] = pending[i] = 0;
        }
    }
    book = *next;
    return true;
}

static void load(void)
{
    if (loaded) return;
    loaded = true;
    if (!hal_settings_load("skip_v1", &skip, sizeof skip) || skip.slot < 0 ||
        skip.slot >= NOCTIS_ALARM_MAX || skip.when < 1735689600) skip.when = 0;
    if (hal_settings_load("alarm_book3", &book, sizeof book)) {
        restore_switches(&book);
        return;
    }
    if (hal_settings_load("alarm_book2", &book, offsetof(alarm_book_t, tones))) {
        save_all();
        return;
    }
    if (hal_settings_load("alarms", alarms, sizeof alarms)) {
        for (int i = 0; i < NOCTIS_ALARM_MAX; i++)
            if (alarms[i].hour > 23 || alarms[i].minute > 59) alarms[i].used = 0;
        save_all();
        return;
    }
    /* first start, or SleepOS 0.2's single daily alarm */
    struct { uint8_t hour, minute, enabled, sunrise_min, volume, pad[3]; } old;
    noctis_alarm_t a = { 7, 0, 10, NOCTIS_EVERY_DAY, 0, 0, 0, 1, 1, "" };
#ifdef NOCTIS_NX
    a.enabled = 0;    /* never arm a fresh unit until the owner actually chooses a time */
#endif
    if (hal_settings_load("alarm", &old, sizeof old) && old.hour < 24 && old.minute < 60) {
        a.hour = old.hour;
        a.minute = old.minute;
        a.sunrise_min = old.sunrise_min;
        a.enabled = old.enabled;
    }
    alarms[0] = a;
    save_all();
}

const alarm_book_t *alarm_book(void) { load(); return &book; }

#ifndef ESP_PLATFORM
/* Simulator-only cold boot of the alarm engine, retaining the HAL store. */
void sim_alarm_reload(void)
{
    loaded = false;
    memset(&book, 0, sizeof book);
    memset(early, 0, sizeof early);
    memset(pending, 0, sizeof pending);
    memset(&skip, 0, sizeof skip);
    load();
}
#endif

const noctis_alarm_t *noctis_alarm_at(int slot)
{
    load();
    return slot >= 0 && slot < NOCTIS_ALARM_MAX && alarms[slot].used ? &alarms[slot] : NULL;
}

int noctis_alarm_save(int slot, const noctis_alarm_t *a)
{
    load();
    if (slot < 0)
        for (int i = 0; i < NOCTIS_ALARM_MAX && slot < 0; i++)
            if (!alarms[i].used) slot = i;
    if (slot < 0 || slot >= NOCTIS_ALARM_MAX) return NOCTIS_ALARM_NO_SLOT;
    alarm_book_t next = book;
    next.rows[slot] = *a;
    noctis_alarm_t *draft = &next.rows[slot];
    draft->used = 1;
    draft->label[sizeof draft->label - 1] = 0;
    /* No sunrise light hardware on shipping NOCTIS; keep sunrise_min at 0. */
    draft->sunrise_min = 0;
    if (!alarm_replace(&next)) return NOCTIS_ALARM_UNCONFIRMED;
    clear_skip(slot);
    early[slot] = 0;
    return slot;
}

bool noctis_alarm_remove(int slot)
{
    load();
    if (slot < 0 || slot >= NOCTIS_ALARM_MAX) return false;
    alarm_book_t next = book;
    next.rows[slot].used = 0;
    if (!alarm_replace(&next)) return false;          /* not stored: keep showing it, or it would be back after a restart */
    clear_skip(slot);
    early[slot] = 0;
    return true;
}

/* ---------------------------------------------------------------- when */
static bool on_day(const noctis_alarm_t *a, const struct tm *d)
{
    if (a->days) return (a->days >> d->tm_wday) & 1;
    return a->year == d->tm_year + 1900 && a->month == d->tm_mon + 1 && a->mday == d->tm_mday;
}

/* the ring time on the day `days_ahead` after now's date, or 0 if the alarm isn't on that day */
static time_t ring_on(const noctis_alarm_t *a, time_t now, int days_ahead)
{
    struct tm d = *localtime(&now);
    d.tm_mday += days_ahead;
    d.tm_hour = 12;                                   /* normalise the date away from DST edges */
    d.tm_min = d.tm_sec = 0;
    d.tm_isdst = -1;
    mktime(&d);
    if (!on_day(a, &d)) return 0;
    d.tm_hour = a->hour;
    d.tm_min = a->minute;
    d.tm_isdst = -1;
    return mktime(&d);
}

/* a one-off alarm's ring time */
static time_t ring_once(const noctis_alarm_t *a)
{
    struct tm d = { 0 };
    d.tm_year = a->year - 1900;
    d.tm_mon = a->month - 1;
    d.tm_mday = a->mday;
    d.tm_hour = a->hour;
    d.tm_min = a->minute;
    d.tm_isdst = -1;
    return mktime(&d);
}

time_t noctis_alarm_skipped(time_t now, int *slot)
{
    load();
    if (now < 1735689600 || skip.when <= now) return 0;
    const noctis_alarm_t *a = noctis_alarm_at(skip.slot);
    if (!a || !a->enabled || !a->days) return 0;
    /* Compare calendar date/time in localtime instead of re-calling mktime(tm_isdst=-1) which can un-skip fall-back hour. */
    struct tm st = *localtime(&skip.when);
    if (st.tm_hour != a->hour || st.tm_min != a->minute || !on_day(a, &st)) return 0;
    if (slot) *slot = skip.slot;
    return skip.when;
}

bool noctis_alarm_undo_skip(time_t now)
{
    if (!noctis_alarm_skipped(now, NULL)) return false;
    return clear_skip(skip.slot);
}

bool noctis_alarm_skip(time_t now, int slot, time_t occurrence)
{
    int next; time_t when;
    load();
    if (now < 1735689600 || skip.when > now - 60 ||
        !noctis_alarm_next(now, &when, &next) || next != slot || when != occurrence ||
        !alarms[slot].days) return false;
    if (skip.when && skip.slot >= 0 && skip.slot < 8 && skip.when > fired[skip.slot]) {
        fired[skip.slot] = skip.when;                 /* the skip being replaced still counts for its own day */
        save_all();
    }
    struct { int64_t when; int32_t slot, reserved; } check = {0};
    int32_t old_slot = skip.slot;
    int64_t old_when = skip.when;
    skip.slot = slot;
    skip.when = when;
    if (!hal_settings_save("skip_v1", &skip, sizeof skip) || !hal_settings_load("skip_v1", &check, sizeof check) ||
        check.slot != skip.slot || check.when != skip.when) {
        skip.slot = old_slot;                         /* not stored: the owner is told so, and the alarm must ring */
        skip.when = old_when;
        return false;
    }
    return true;
}

bool noctis_alarm_next(time_t now, time_t *when, int *slot)
{
    load();
    bool found = false;
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
        const noctis_alarm_t *a = &alarms[i];
        if (!a->used || !a->enabled) continue;
        time_t t = 0;
        if (!a->days) t = ring_once(a);
        else
            for (int k = 0; k <= 14 && t <= now; k++) {
                t = ring_on(a, now, k);
                if ((skip.slot == i && skip.when == t) || handled(i, t)) t = 0;
            }
        if (t > now && (!found || t < *when)) {
            *when = t;
            if (slot) *slot = i;
            found = true;
        }
    }
    return found;
}

/* NULL selects the first eligible alarm for a local stirring event. */
bool alarm_early(const char *id, time_t now)
{
    load();
    if (now < 1735689600) return false;
    int pick = -1;
    time_t at = 0;
    for (int i = 0; i < 8; i++) {
        const alarm_link_t *link = &book.links[i];
        if (!alarms[i].used || !alarms[i].enabled || !link->window ||
            (id && strcmp(id, link->id))) continue;
        for (int k = 0; k < 2; k++) {
            time_t t = ring_on(&alarms[i], now, k);
            if (t <= now || t - now > link->window * 60 || handled(i, t) ||
                (skip.slot == i && skip.when == t)) continue;
            if (!at || t < at) { pick = i; at = t; }
        }
    }
    if (pick < 0) return false;
    early[pick] = at;
    return true;
}

/* Re-evaluate the earliest occurrence even during dawn. A second alarm can be
 * due before a long sunrise ends. Only consume it when ringing starts. */
static int due(time_t now, int *seconds_to_ring, bool reserve)
{
    load();
    if (now < 1735689600) return -1;  /* unset clock, before 2025 */
    time_t earliest = 0;
    int slot = -1;
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
        const noctis_alarm_t *a = &alarms[i];
        if (!a->used || !a->enabled) continue;
        for (int k = -1; k <= 1; k++) {  /* midnight may fall inside the late window */
            time_t t = ring_on(a, now, k);
            /* No sunrise light hardware on shipping NOCTIS: do not trigger phantom sunrise_min * 60 pre-ring window. */
            if (!t || (skip.slot == i && skip.when == t) || handled(i, t) || (early[i] != t && now < t) || now >= t + LATE_S) continue;
            if (early[i] == t || slot < 0 || (early[slot] != earliest && t < earliest)) { earliest = t; slot = i; }
        }
    }
    if (slot >= 0) {
        *seconds_to_ring = early[slot] != earliest && earliest > now ? (int)(earliest - now) : 0;
        if (reserve || !*seconds_to_ring) {
            if (reserve) fired[slot] = earliest;
            else pending[slot] = earliest;
            early[slot] = 0;
            /* several missed together: one wake-up is enough */
            for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
                if (i == slot || !alarms[i].used || !alarms[i].enabled) continue;
                for (int k = -1; k <= 0; k++) {
                    time_t t = ring_on(&alarms[i], now, k);
                    if (t && t <= now && now < t + LATE_S && t > fired[i] && !pending[i]) fired[i] = t;
                }
            }
        }
    }
    return slot;
}

int noctis_alarm_due(time_t now, int *seconds_to_ring) { return due(now, seconds_to_ring, true); }
int noctis_alarm_poll(time_t now, int *seconds_to_ring) { return due(now, seconds_to_ring, false); }

bool noctis_alarm_is_past(const noctis_alarm_t *a, time_t now)
{
    return !a->days && a->year && ring_once(a) <= now;
}

int noctis_alarm_find(const noctis_alarm_t *a)
{
    load();
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
        const noctis_alarm_t *b = &alarms[i];
        if (b->used && b->hour == a->hour && b->minute == a->minute && b->days == a->days
            && (a->days || (b->year == a->year && b->month == a->month && b->mday == a->mday))) return i;
    }
    return -1;
}

/* One-off alarms whose time passed while the board was off (or the clock wasn't set yet) never ring and never
 * leave the list: remove them. Only with a real clock, and not the one ringing or about to. */
void noctis_alarm_tidy(time_t now)
{
    load();
    if (now < 1735689600) return;                     /* the clock isn't set */
    bool changed = false;
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
        noctis_alarm_t *a = &alarms[i];
        if (!a->used || a->days || !a->year) continue;
        if (ring_once(a) + 3600 < now) { a->used = 0; changed = true; }
    }
    if (changed) save_all();
}

bool noctis_alarm_pending(int slot)
{
    return slot >= 0 && slot < NOCTIS_ALARM_MAX && pending[slot] != 0;
}

bool noctis_alarm_rang(int slot)
{
    if (slot < 0 || slot >= NOCTIS_ALARM_MAX || !alarms[slot].used) return true;
    if (!alarms[slot].days) return noctis_alarm_remove(slot);
    if (pending[slot]) fired[slot] = pending[slot];
    if (!save_all()) return false;
    pending[slot] = 0;
    return true;
}

void noctis_alarm_describe(const noctis_alarm_t *a, char *buf, size_t n)
{
    if (a->days == NOCTIS_EVERY_DAY) snprintf(buf, n, "Every day");
    else if (a->days == 0x3E) snprintf(buf, n, "Weekdays");
    else if (a->days == 0x41) snprintf(buf, n, "Weekends");
    else if (a->days) {
        size_t len = 0;
        buf[0] = 0;
        for (int i = 1; i <= 7; i++) {                /* Monday first */
            int d = i % 7;
            if ((a->days >> d) & 1) len += snprintf(buf + len, len < n ? n - len : 0, "%s%s", len ? ", " : "", DAY_SHORT[d]);
        }
    } else if (!a->year) {
        snprintf(buf, n, "Once");
    } else {
        struct tm d = { 0 };
        d.tm_year = a->year - 1900;
        d.tm_mon = a->month - 1;
        d.tm_mday = a->mday;
        d.tm_hour = 12;
        d.tm_isdst = -1;
        mktime(&d);
        snprintf(buf, n, "%s %d %s", DAY_SHORT[d.tm_wday], d.tm_mday, MONTH_SHORT[d.tm_mon]);
    }
}

/* give a one-off alarm the first date, from `from_day` days ahead, when its time is still to come
 * (on weekday `wday`, or any day if wday < 0) */
static void next_date(noctis_alarm_t *a, time_t now, int from_day, int wday)
{
    for (int k = from_day; k < from_day + 15; k++) {
        struct tm d = *localtime(&now);
        d.tm_mday += k;
        d.tm_hour = a->hour;
        d.tm_min = a->minute;
        d.tm_sec = 0;
        d.tm_isdst = -1;
        time_t t = mktime(&d);
        if (t > now && (wday < 0 || d.tm_wday == wday)) {
            a->year = (uint16_t)(d.tm_year + 1900);
            a->month = (uint8_t)(d.tm_mon + 1);
            a->mday = (uint8_t)d.tm_mday;
            return;
        }
    }
}

bool noctis_alarm_set_when(noctis_alarm_t *a, const char *when, time_t now)
{
    char s[48];
    size_t n = 0;
    for (; when && *when && n + 1 < sizeof s; when++) s[n++] = (char)tolower((unsigned char)*when);
    s[n] = 0;
    a->days = 0;
    if (!n || !strcmp(s, "today") || !strcmp(s, "once") || !strcmp(s, "next")) { next_date(a, now, 0, -1); return true; }
    if (!strcmp(s, "tomorrow")) { next_date(a, now, 1, -1); return true; }
    if (strstr(s, "every day") || strstr(s, "daily") || !strcmp(s, "everyday")) { a->days = NOCTIS_EVERY_DAY; return true; }
    if (strstr(s, "weekday")) { a->days = 0x3E; return true; }
    if (strstr(s, "weekend")) { a->days = 0x41; return true; }
    if (isdigit((unsigned char)s[0])) {               /* YYYY-MM-DD */
        int y, m, d;
        if (sscanf(s, "%d-%d-%d", &y, &m, &d) != 3 || y < 2000 || y > 2099 || m < 1 || m > 12 || d < 1 || d > 31) return false;
        struct tm c = { 0 };                          /* a real date: "31 February" never came, so it never rang */
        c.tm_year = y - 1900;
        c.tm_mon = m - 1;
        c.tm_mday = d;
        c.tm_hour = 12;
        c.tm_isdst = -1;
        mktime(&c);
        if (c.tm_mon != m - 1 || c.tm_mday != d) return false;
        a->year = (uint16_t)y;
        a->month = (uint8_t)m;
        a->mday = (uint8_t)d;
        return true;
    }
    /* weekday names: "wednesday" = the next Wednesday; "every monday", "mondays", "mon, wed" repeat */
    uint8_t mask = 0;
    int count = 0;
    for (int d = 0; d < 7; d++) {
        char shortname[4] = { DAY_LONG[d][0], DAY_LONG[d][1], DAY_LONG[d][2], 0 };
        if (strstr(s, shortname)) { mask |= (uint8_t)(1 << d); count++; }
    }
    if (!mask) return false;
    bool repeat = count > 1 || strstr(s, "every") || (n >= 4 && !strcmp(s + n - 4, "days"));
    if (repeat) { a->days = mask; return true; }
    int target = 0;
    while (!((mask >> target) & 1)) target++;
    next_date(a, now, 0, target);                     /* today if it's that day and still to come */
    return true;
}

/* ---------------------------------------------------------------- pages */
static int edit_slot;
static noctis_alarm_t edit;
static lv_obj_t *e_caption, *e_h, *e_m, *e_on, *e_days[7];
static uint8_t edit_light, edit_tone, edit_window;
#ifdef NOCTIS_NX
/* NOCTIS merge: share the same gallery with Defaults. */
static lv_obj_t *tone_title;
#endif
#ifndef NOCTIS_NX
static const char *SUN_MAP[] = { "Off", "5 min", "10 min", "20 min", "" };
static const uint8_t SUN_VAL[] = { 0, 5, 10, 20 };
#endif

static void show_list(ui_anim_t anim);

#ifndef NOCTIS_NX
static void list_back(lv_event_t *e) { (void)e; noctis_go_menu(); }
#endif
static void edit_back(lv_event_t *e) { (void)e; show_list(UI_RIGHT); }

static noctis_alarm_t read_editor(void)
{
    noctis_alarm_t a = edit;
    a.hour = (uint8_t)lv_roller_get_selected(e_h);
    a.minute = (uint8_t)lv_roller_get_selected(e_m);
    a.enabled = lv_obj_has_state(e_on, LV_STATE_CHECKED);
    a.sunrise_min = edit_light;
    a.days = 0;
    for (int i = 0; i < 7; i++)
        if (lv_obj_has_state(e_days[i], LV_STATE_CHECKED)) a.days |= (uint8_t)(1 << ((i + 1) % 7));
    return a;
}

static void alarm_back(lv_event_t *e)
{
    noctis_alarm_t a = read_editor();
    if (edit.hour != a.hour || edit.minute != a.minute || edit.days != a.days ||
#ifdef NOCTIS_NX
        edit_tone != noctis_tone(edit_slot) || edit_window != (edit_slot >= 0 ? book.links[edit_slot].window : 0) ||
#endif
        edit.sunrise_min != a.sunrise_min || edit.enabled != a.enabled)   /* NX: sunrise_min is always 0 */
        ui_confirm_loss("Discard alarm changes?", "Discard changes", edit_back);
    else edit_back(e);
}

static void edit_save(lv_event_t *e)
{
    (void)e;
    noctis_alarm_t a = read_editor();
    if (!a.days) {                                    /* once: keep its date if that is still to come */
        struct tm t;
        hal_get_time(&t);
        if (t.tm_year < 125) {
            lv_label_set_text(e_caption, "Set time in Settings");
            return;
        }
        time_t now = mktime(&t);
        if (!(edit_slot >= 0 && !edit.days && edit.year && ring_once(&a) > now)) next_date(&a, now, 0, -1);
    }
    int slot = edit_slot;
    if (slot < 0) for (int i = 0; i < 8; ++i) if (!book.rows[i].used) { slot = i; break; }
    if (slot < 0) { lv_label_set_text(e_caption, "Alarm list full"); return; }
    alarm_book_t draft = book;
    draft.rows[slot] = a;
    draft.rows[slot].used = 1;
    draft.tones[slot] = edit_tone + 1;
    draft.links[slot].window = edit_window;
    if (!alarm_replace(&draft)) { lv_label_set_text(e_caption, "Could not save"); return; }
    clear_skip(slot);
    show_list(UI_RIGHT);
}

static void edit_delete(lv_event_t *e)
{
    (void)e;
    bool gone = noctis_alarm_remove(edit_slot);
    show_list(UI_RIGHT);
#ifdef NOCTIS_NX
    if (!gone) lv_obj_align(ui_label(lv_screen_active(), f_small, C_PERI, "Could not delete, try again"), LV_ALIGN_BOTTOM_MID, 0, -86);
#else
    (void)gone;
#endif
}

static void confirm_delete(lv_event_t *e)
{
    (void)e;
    char question[48];
    snprintf(question, sizeof question, "Delete the %02d:%02d alarm?", edit.hour, edit.minute);
    ui_confirm_loss(question, "Delete alarm", edit_delete);
}

static void day_style(lv_obj_t *b)
{
    bool on = lv_obj_has_state(b, LV_STATE_CHECKED);
    /* also for the checked state: LVGL's theme has its own colour there (red), which won over the plain style */
    static const lv_style_selector_t SEL[] = { 0, LV_STATE_CHECKED, LV_STATE_CHECKED | LV_STATE_PRESSED };
    for (int i = 0; i < 3; i++) {
        lv_obj_set_style_bg_color(b, on ? C_TEXT : C_TEXT, SEL[i]);
        lv_obj_set_style_bg_opa(b, on ? LV_OPA_COVER : 22, SEL[i]);
    }
    lv_obj_set_style_text_color(lv_obj_get_child(b, 0), on ? C_NAVY : C_TEXT, 0);
}

static void update_caption(void)
{
    int mask = 0;
    for (int i = 0; i < 7; i++)
        if (lv_obj_has_state(e_days[i], LV_STATE_CHECKED)) mask |= 1 << ((i + 1) % 7);
    noctis_alarm_t schedule = edit;
    schedule.days = mask;
    char text[48] = "Once";
    if (mask || (!edit.days && edit.year)) noctis_alarm_describe(&schedule, text, sizeof text);
    lv_label_set_text_fmt(e_caption, "%s", text);
}

static void day_clicked(lv_event_t *e)
{
    lv_obj_t *b = lv_event_get_target(e);
    if (lv_obj_has_state(b, LV_STATE_CHECKED)) lv_obj_remove_state(b, LV_STATE_CHECKED);
    else lv_obj_add_state(b, LV_STATE_CHECKED);
    day_style(b);
    update_caption();
}

/* NOCTIS merge: keep the time wheels and unsaved days alive below the sheet. */
#ifdef NOCTIS_NX
static void tone_deleted(lv_event_t *e) { (void)e; noctis_preview_stop(); }
static lv_obj_t *gallery, *tiles[NOCTIS_TONE_COUNT];
static void (*gallery_pick)(int);
static int selected;
static void gallery_close(lv_event_t *e)
{
    (void)e;
    lv_obj_delete(gallery);
}
static void gallery_select(lv_event_t *e)
{
    if (e) selected = (int)(intptr_t)lv_event_get_user_data(e);
    for (int i=0; i<NOCTIS_TONE_COUNT; i++) {
        bool on = i == selected;
        lv_obj_set_style_bg_color(tiles[i], on ? C_TEXT : C_TILE, 0);
        lv_obj_set_style_text_color(lv_obj_get_child(tiles[i],0), on ? C_NAVY : C_TEXT, 0);
    }
    if (e) {
        gallery_pick(selected);
        noctis_preview(selected);
    }
}
void noctis_gallery(int current, void (*pick)(int))
{
    gallery_pick = pick;
    selected = current;
    lv_obj_t *s = gallery = lv_obj_create(lv_screen_active());
    ui_plain(s);
    lv_obj_add_flag(s, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_size(s, 480, 480);
    lv_obj_set_style_bg_opa(s, LV_OPA_COVER, 0);
    lv_obj_set_style_bg_color(s, C_NIGHT, 0);
    lv_obj_add_event_cb(s, tone_deleted, LV_EVENT_DELETE, NULL);
    ui_header(s, "Sounds", gallery_close, NULL);
    lv_obj_align(ui_label(s, f_small, C_DIM, "Tap to hear"), LV_ALIGN_TOP_RIGHT, -36, 32);
    for (int i=0; i<=NOCTIS_TONE_COUNT; i++) {
        lv_obj_t *b;
        if (i==NOCTIS_TONE_COUNT) b=ui_button_main(s,"Done",gallery_close,NULL);
        else b=tiles[i]=ui_button(s,noctis_sounds[i],gallery_select,(void *)(intptr_t)i);
        lv_obj_set_style_text_font(lv_obj_get_child(b,0), f_small, 0);
        lv_obj_set_size(b, 204, 48);
        lv_obj_set_pos(b, 32+212*(i%2), 80+55*(i/2));
    }
    gallery_select(NULL);
}
static void edit_pick(int id) {
    edit_tone = id;
    lv_label_set_text_fmt(tone_title, "Sound: %s", noctis_sounds[id]);
}
static void edit_gallery(lv_event_t *e) {
    (void)e;
    noctis_gallery(edit_tone, edit_pick);
}
#else
static lv_obj_t *e_sun;
static void legacy_light(lv_event_t *e) {
    for (int i=0;i<4;i++) if (lv_buttonmatrix_has_button_ctrl(e_sun, i, LV_BUTTONMATRIX_CTRL_CHECKED)) edit_light=SUN_VAL[i];
}
#endif

/* NOCTIS merge: let a sleepy hand step a single digit without spinning the wheel. */
static void step_clock(lv_event_t *e)
{
    int step = (int)(intptr_t)lv_event_get_user_data(e);
    lv_obj_t *roller = abs(step) == 1 ? e_h : e_m;
    int n = roller == e_h ? 24 : 60;
    int index = (lv_roller_get_selected(roller) + n + (step > 0 ? 1 : -1)) % n;
    lv_roller_set_selected(roller, index, LV_ANIM_ON);
}
static lv_obj_t *edit_scr;
static void edit_scr_deleted(lv_event_t *e) { if (edit_scr == lv_event_get_target(e)) edit_scr = NULL; }
bool noctis_alarm_editing(void) { return edit_scr && lv_screen_active() == edit_scr; }

static void show_edit(int slot)
{
    static const char *LETTER[] = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" };
    edit_slot = slot;
    const noctis_alarm_t *a = noctis_alarm_at(slot);
    noctis_alarm_t blank = { 7, 0, 10, 0, 0, 0, 0, 1, 1, "" };
    edit = a ? *a : blank;
#ifdef NOCTIS_NX
    edit.sunrise_min = 0;
#endif
    edit_light = edit.sunrise_min;
    edit_window = a ? book.links[slot].window : 0;
#ifdef NOCTIS_NX
    edit_tone = noctis_tone(slot);
#endif

    lv_obj_t *scr = ui_page();
    edit_scr = scr;
    lv_obj_add_event_cb(scr, edit_scr_deleted, LV_EVENT_DELETE, NULL);
    ui_header(scr, a ? "Alarm" : "New alarm", alarm_back, NULL);
    e_on = ui_switch(scr, edit.enabled);
    lv_obj_align(e_on, LV_ALIGN_TOP_RIGHT, -32, 27);
    ui_time_wheels(scr, 78, 168, edit.hour, edit.minute, &e_h, &e_m);
    for (int i=0; i<4; ++i) {
        int step = (i<2 ? 1 : 2) * (i%2 ? -1 : 1);
        lv_obj_t *key = ui_button(scr, step>0 ? "+" : "-", step_clock, (void *)(intptr_t)step);
        lv_obj_set_style_pad_hor(key, 0, 0);
        lv_obj_set_size(key, 52, 52);
        lv_obj_set_pos(key, i<2 ? 32 : 396, 102+(i%2)*64);
    }

    for (int i = 0; i < 7; i++) {                     /* Monday first */
        lv_obj_t *b = lv_button_create(scr);
        e_days[i] = b;
        lv_obj_set_size(b, 50, 50);
        lv_obj_set_pos(b, 34 + i * 60, 258);
        lv_obj_set_style_radius(b, LV_RADIUS_CIRCLE, 0);
        lv_obj_set_style_shadow_width(b, 0, 0);
        lv_obj_set_style_pad_all(b, 0, 0);
        lv_obj_t *l = ui_label(b, f_small, C_TEXT, LETTER[i]);
        lv_obj_center(l);
        if ((edit.days >> ((i + 1) % 7)) & 1) lv_obj_add_state(b, LV_STATE_CHECKED);
        day_style(b);
        lv_obj_add_event_cb(b, day_clicked, LV_EVENT_CLICKED, NULL);
    }
    e_caption = ui_label(scr, f_small, C_DIM, "");
    lv_obj_set_pos(ui_label(scr, f_small, C_DIM, "Repeat"), 36, 313);
    lv_obj_align(e_caption, LV_ALIGN_TOP_RIGHT, -36, 313);
    lv_obj_set_style_text_color(e_caption, C_PERI, 0);
    update_caption();
#ifdef NOCTIS_NX
    lv_obj_t *tone = ui_button(scr, "", edit_gallery, NULL);
    lv_obj_set_size(tone, 412, 54);
    lv_obj_set_pos(tone, 34, 344);
    tone_title = lv_obj_get_child(tone, 0);
    edit_pick(edit_tone);
#else
    int sel = 2;
    for (int i = 0; i < 4; i++) if (SUN_VAL[i] == edit.sunrise_min) sel = i;
    e_sun = ui_segmented(scr, SUN_MAP, sel, 412);
    lv_obj_set_pos(e_sun, 34, 344);
    lv_obj_add_event_cb(e_sun, legacy_light, LV_EVENT_VALUE_CHANGED, NULL);
#endif

    lv_obj_t *save = ui_button_main(scr, "Save", edit_save, NULL);
    lv_obj_set_style_bg_color(save, C_TEXT, 0);
    if (a) {
        lv_obj_t *del = ui_button(scr, "Delete", confirm_delete, NULL);
        lv_obj_set_size(del, 140, 60);
        lv_obj_set_pos(del, 34, 410);
        lv_obj_set_size(save, 262, 60);
        lv_obj_set_pos(save, 184, 410);
    } else {
        lv_obj_set_width(save, 412);
        lv_obj_set_pos(save, 34, 410);
    }
    ui_load(scr, UI_LEFT);
}

#ifndef NOCTIS_NX
static void row_clicked(lv_event_t *e) { show_edit((int)(intptr_t)lv_event_get_user_data(e)); }
static void add_clicked(lv_event_t *e) { (void)e; show_edit(-1); }
#endif

#ifdef NOCTIS_NX
/* Naps are ordinary one-off alarms. They survive a reset with a valid RTC and
 * can be reviewed or removed in the same list. Never replace a scheduled wake. */
static const char *nap_lengths[] = {"15", "20", "30", "60", "90", ""};
static const int nap_minutes[] = {15, 20, 30, 60, 90};
static lv_obj_t *nap_end, *nap_note, *nap_choices;
static time_t nap_target;

static void nap_update(lv_event_t *e)
{
    (void)e;
    struct tm t;
    hal_get_time(&t);
    time_t now = mktime(&t);
    unsigned i = 0;
    while (i < 5 && !lv_buttonmatrix_has_button_ctrl(nap_choices, i, LV_BUTTONMATRIX_CTRL_CHECKED)) ++i;
    if (i >= 5) return;
    nap_target = ((now + 59) / 60 + nap_minutes[i]) * 60;
    struct tm end = *localtime(&nap_target);
    lv_label_set_text_fmt(nap_end, "%02d:%02d", end.tm_hour, end.tm_min);
    time_t other;
    if (noctis_alarm_next(now, &other, NULL) && other <= nap_target) {
        struct tm existing = *localtime(&other);
        lv_label_set_text_fmt(nap_note, "Alarm already set for %02d:%02d", existing.tm_hour, existing.tm_min);
    } else lv_label_set_text(nap_note, "Rings once");
}

static void nap_start(lv_event_t *e)
{
    (void)e;
    struct tm t;
    hal_get_time(&t);
    time_t now = mktime(&t);
    if (t.tm_year < 125 || nap_target <= now) {
        lv_label_set_text(nap_note, "Check time and pick a duration again");
        return;
    }
    struct tm end = *localtime(&nap_target);
    noctis_alarm_t a = { .hour=end.tm_hour, .minute=end.tm_min, .year=end.tm_year+1900,
                         .month=end.tm_mon+1, .mday=end.tm_mday, .enabled=1, .used=1, .label="Nap" };
    for (int i = 0; i < NOCTIS_ALARM_MAX; ++i) {
        const noctis_alarm_t *other = noctis_alarm_at(i);
        if (other && other->enabled && ring_on(other, nap_target, 0) == nap_target &&
            !(skip.slot == i && skip.when == nap_target)) {
            lv_label_set_text(nap_note, "Already set. Choose a different time.");
            return;
        }
    }
    int slot = noctis_alarm_save(-1, &a);
    if (slot < 0) {
        lv_label_set_text(nap_note, slot == NOCTIS_ALARM_NO_SLOT ? "All eight slots are full" : "Could not confirm the nap");
        return;
    }
    show_list(UI_RIGHT);
}

static void nap_page(lv_event_t *e)
{
    (void)e;
    lv_obj_t *scr = ui_page();
    ui_header(scr, "Quick nap", edit_back, NULL);
    lv_obj_align(ui_label(scr, f_small, C_PERI, "Wake at"), LV_ALIGN_TOP_MID, 0, 94);
    nap_end = ui_label(scr, f_h1, C_TEXT, "");
    lv_obj_align(nap_end, LV_ALIGN_TOP_MID, 0, 124);
    nap_note = ui_label(scr, f_small, C_DIM, "");
    lv_obj_align(nap_note, LV_ALIGN_TOP_MID, 0, 212);
    lv_obj_set_pos(ui_label(scr, f_small, C_DIM, "Minutes"), 36, 265);
    nap_choices = ui_segmented(scr, nap_lengths, 1, 412);
    lv_obj_set_pos(nap_choices, 34, 296);
    lv_obj_add_event_cb(nap_choices, nap_update, LV_EVENT_VALUE_CHANGED, NULL);
    nap_update(NULL);
    lv_obj_t *start = ui_button_main(scr, "Set nap alarm", nap_start, NULL);
    lv_obj_set_size(start, 412, 64);
    lv_obj_set_pos(start, 34, 394);
    ui_load(scr, UI_LEFT);
}
#endif

#ifdef NOCTIS_NX
/* the NOCTIS UI has the one alarm list (swipe up): back to it */
static void show_list(ui_anim_t anim) { (void)anim; noctis_alarms_page(); }
#else
static void show_list(ui_anim_t anim)
{
    load();
    lv_obj_t *scr = ui_page();
    ui_header(scr, "Alarms", list_back, NULL);
    int count = 0;
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) count += alarms[i].used;
    lv_obj_t *list = ui_list(scr, 84, count < NOCTIS_ALARM_MAX ? 300 : 396);   /* a full list has no Add button under it */
    count = 0;
    for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
        const noctis_alarm_t *a = &alarms[i];
        if (!a->used) continue;
        char hm[40], d[32];
        snprintf(hm, sizeof hm, "%02d:%02d%s%s", a->hour, a->minute, a->label[0] ? "  " : "", a->label);
        if (a->enabled) {
            noctis_alarm_describe(a, d, sizeof d);
        }
        else snprintf(d, sizeof d, "Off");
        ui_row(list, &icon_bell, hm, d, row_clicked, (void *)(intptr_t)i);
        count++;
    }
    if (!count) {
        lv_obj_t *l = ui_label(scr, f_body, C_DIM, "No alarms yet.");
        lv_obj_align(l, LV_ALIGN_TOP_MID, 0, 180);
    }
    if (count < NOCTIS_ALARM_MAX) {
        lv_obj_t *add = ui_button_main(scr, "Add alarm", add_clicked, NULL);
        lv_obj_set_width(add, 412);
        lv_obj_set_pos(add, 34, 400);
    }
    ui_load(scr, anim);
}

void noctis_alarms_page(void) { show_list(UI_LEFT); }
#endif
void noctis_alarm_edit_page(int slot) { show_edit(slot); }
#ifdef NOCTIS_NX
void noctis_nap_page(void) { nap_page(NULL); }
#endif
