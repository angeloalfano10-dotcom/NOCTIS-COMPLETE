// NOCTIS merge. Included by noctis_board.cc. Only the LVGL timer touches the alarm book or night.
#include <mbedtls/base64.h>
#include <esp_random.h>
#include <cmath>
#include "noctis_night_meter.h"

namespace bedside {
#if __has_include("../../../../../server/private-sync/sync.h")
#include "../../../../../server/private-sync/sync.h"
#else
static constexpr char route[] = "";
static constexpr uint8_t secret[32] = {};
#endif

// Audio task publishes only a peak. No samples, allocations, locks or network calls here.
static std::atomic<int> peak{-1};
static std::atomic<bool> tracking{false};
static void sample(int value) {
    if (!tracking.load()) return;
    int old = peak.load();
    while (old < value && !peak.compare_exchange_weak(old, value)) {}
}

static std::string encode(const uint8_t* bytes, size_t n) {
    std::string out(4 * ((n + 2) / 3) + 1, 0);
    size_t written = 0;
    if (mbedtls_base64_encode((uint8_t*)out.data(), out.size(), &written, bytes, n)) return {};
    out.resize(written);
    return out;
}

struct Night {
    uint8_t slices[noctis_night::kSlices]; // Upper nibble = relative level in 2 dB steps, lower = bursts.
    int start, wake, count, sum, samples, bursts, previous;
    int64_t began, last_second;
    float floor;
    bool floor_ready, loud;

    void tick(time_t now) {
        if (!tracking) return;
        int64_t elapsed = esp_timer_get_time() - began;
        int completed = noctis_night::completed_slices(elapsed);
        int value = peak.exchange(-1);
        if (completed > count) {
            // Finish the elapsed bucket before consuming fresh audio. If tasks
            // stalled, explicitly insert missing slices rather than stretching
            // current activity back in time or setting off a late smart wake.
            uint8_t done = noctis_night::pack(samples, sum, bursts);
            bool contiguous = completed == count + 1;
            slices[count++] = done;
            if (contiguous && !wake && done != noctis_night::kMissing &&
                bursts + previous >= 2 && alarm_early(nullptr, now))
                wake = start + count * noctis_night::kSliceSeconds;
            previous = contiguous && done != noctis_night::kMissing ? bursts : 0;
            bursts = samples = sum = 0;
            if (!contiguous || done == noctis_night::kMissing) loud = false;
            while (count < completed) slices[count++] = noctis_night::kMissing;
            if (count == noctis_night::kSlices) { tracking = false; return; }
            // Do not assign a maximum accumulated over two or more buckets to
            // the newly opened one. Collect fresh samples on the next tick.
            if (!contiguous) return;
        }
        if (value < 0 || !noctis_night::new_second(elapsed, last_second)) return;
        float db = 20.f * log10f(1.f + value);
        if (!floor_ready) { floor = db; floor_ready = true; }
        floor += (db - floor) * (db < floor ? .25f : .012f);
        int above = std::max(0, int(db - floor));
        if (!loud && above >= 10) bursts++;
        loud = above >= 6;
        sum += above;
        samples++;
    }
};
static Night* night;

static bool room_summary(time_t now, int* observed, int* total, int* quiet) {
    if (!night || tracking || night->count < 4) return false;
    *total = night->count * noctis_night::kSliceSeconds;
    time_t ended = night->start + *total;
    if (now < ended || now - ended > 6 * 3600) return false;
    noctis_night::room_summary(night->slices, night->count, *observed, *quiet);
    return true;
}

// All starts use board wall time. The bridge converts the session identifier
// to UTC for the app, even when the owner started offline.
static bool session(bool on) {
    if (!on) { tracking = false; return true; }
    if (tracking) return true;
    if (time(nullptr) < 1735689600) return false;
    if (!night) night = (Night*)heap_caps_calloc(1,sizeof(Night),MALLOC_CAP_SPIRAM);
    if (!night) return false;
    memset(night,0,sizeof *night);
    night->start = time(nullptr);
    night->began = esp_timer_get_time();
    night->last_second = -1;
    peak = -1;
    tracking = true;
    return true;
}
static const char* str(cJSON* obj, const char* name) {
    auto s = cJSON_GetStringValue(cJSON_GetObjectItemCaseSensitive(obj, name));
    return s ? s : "";
}
static int num(cJSON* obj, const char* name) {
    auto v = cJSON_GetObjectItemCaseSensitive(obj, name);
    return cJSON_IsNumber(v) && v->valuedouble == v->valueint ? v->valueint : -1;
}

static bool replace(cJSON* req, time_t now) {
    auto old = alarm_book();
    auto list = cJSON_GetObjectItem(req, "rows");
    if (num(req, "rev") != (int)old->revision || !cJSON_IsArray(list) || cJSON_GetArraySize(list) > 8) return false;
    alarm_book_t next{};
    next.revision = old->revision;
    next.serial = old->serial;
    // Keep existing slots (including skip, label, date, sunrise and fired occurrence).
    for (int pass = 0; pass < 2; pass++) {
        cJSON* row;
        cJSON_ArrayForEach(row, list) {
            auto id = str(row, "id");
            if (!*id || strlen(id) > 32) return false;
            int slot = 0;
            while (slot < 8 && strcmp(old->links[slot].id, id)) slot++;
            bool fresh = slot == 8;
            if (fresh != bool(pass)) continue;
            if (fresh) {
                if (!strncmp(id, "n-", 2)) return false;
                for (int i = 0; i < 8; i++) if (!strcmp(next.links[i].id, id)) return false;
                slot = 0;
                while (slot < 8 && next.rows[slot].used) slot++;
            }
            if (slot == 8 || next.rows[slot].used) return false;
            int h = num(row,"h"), m = num(row,"m"), d = num(row,"d"), w = num(row,"w"), on = num(row,"on");
            if (h < 0 || h > 23 || m < 0 || m > 59 || d < 0 || d > 127 || on < 0 || on > 1 ||
                !(w == 0 || w == 10 || w == 20 || w == 30 || w == 45)) return false;
            auto& a = next.rows[slot];
            if (!fresh) { a = old->rows[slot]; next.rang[slot] = old->rang[slot]; }
            bool date = fresh || a.days || h != a.hour || m != a.minute || (on && !a.enabled && noctis_alarm_is_past(&a,now));
            a.used = 1;
            a.enabled = on;
            a.hour = h;
            a.minute = m;
            a.days = d;
            if (!d && date) {
                const char* when = "today";
                if (!fresh && !old->rows[slot].days && !noctis_alarm_is_past(&a, now)) when = nullptr;
                if (when && (!noctis_alarm_set_when(&a, when, now) || noctis_alarm_is_past(&a, now)))
                    if (!noctis_alarm_set_when(&a, "tomorrow", now)) return false;
            }
            strcpy(next.links[slot].id, id);
            next.links[slot].window = w;
            int tone = num(row,"tone"), light = num(row,"light");
            if (tone >= NOCTIS_TONE_COUNT || !(light == -1 || light == 0 || light == 5 || light == 10 || light == 20)) return false;
            next.tones[slot] = tone < 0 ? (fresh ? 0 : old->tones[slot]) : tone+1;
            if (light >= 0) a.sunrise_min = light;
            else if (fresh) a.sunrise_min = 10;
        }
    }
    return alarm_replace(&next);
}

static void snapshot(cJSON* out, time_t now) {
    auto book = alarm_book();
    cJSON_AddNumberToObject(out, "rev", book->revision);
    if (night && night->start) {
        cJSON_AddNumberToObject(out,"night",night->start);
        cJSON_AddBoolToObject(out,"active",tracking.load());
    }
    auto rows = cJSON_AddArrayToObject(out, "rows");
    int skip = -1;
    auto skipped = noctis_alarm_skipped(now, &skip);
    for (int i = 0; i < 8; ++i) {
        auto& a = book->rows[i];
        if (!a.used) continue;
        auto r = cJSON_CreateObject();
        cJSON_AddItemToArray(rows, r);
        cJSON_AddStringToObject(r,"id",book->links[i].id);
        // Legacy bridges validate only the four field IDs. Absent tone on a
        // subsequent write preserves the board's music choice in replace().
        int tone = noctis_tone(i);
        if (tone < NOCTIS_FIELD_COUNT) cJSON_AddNumberToObject(r,"tone",tone);
        cJSON_AddNumberToObject(r,"light",a.sunrise_min);
        cJSON_AddNumberToObject(r,"h",a.hour);
        cJSON_AddNumberToObject(r,"m",a.minute);
        cJSON_AddNumberToObject(r,"d",a.days);
        cJSON_AddNumberToObject(r,"on",a.enabled);
        cJSON_AddNumberToObject(r,"w",book->links[i].window);
        if (!a.days) cJSON_AddNumberToObject(r,"date",a.year*10000 + a.month*100 + a.mday);
        if (skip == i || book->rang[i] > now)
            cJSON_AddNumberToObject(r,"omit",skip == i ? skipped : book->rang[i]);
    }
    noctis_update_snapshot(out);
}

// One outstanding exchange. Network worker owns both trees except during the LVGL handoff.
static std::atomic<cJSON*> pending{nullptr};
static cJSON* result;
static int64_t last_seq;
static void tick(time_t now, bool editable) {
    if (night) night->tick(now);
    noctis_update_tick(now, editable, tracking.load());
    alarmRevision.store(alarm_book()->revision);
    auto req = pending.load();
    if (!req) return;
    auto out = result = cJSON_CreateObject();
    int64_t seq = (int64_t)cJSON_GetNumberValue(cJSON_GetObjectItem(req,"seq"));
    auto op = str(req,"op");
    bool valid = now >= 1735689600 && llabs(now - num(req,"wall")) <= 18 && seq > last_seq;
    if (valid && strcmp(op,"read")) {
        int64_t saved = 0;
        hal_settings_load("sync_seq", &saved, sizeof saved);
        valid = seq > saved;
        if (valid) {
            hal_settings_save("sync_seq",&seq,sizeof seq);
            valid = hal_settings_load("sync_seq",&saved,sizeof saved) && saved == seq;
        }
    }
    if (!valid) cJSON_AddStringToObject(out,"error","Check the clock and time zone on NOCTIS.");
    else {
        last_seq = seq;
        if (!strcmp(op,"read")) snapshot(out,now);
        else if (!strcmp(op,"alarms")) {
            if (!editable)
                cJSON_AddStringToObject(out,"error","Close the screen on NOCTIS or dismiss the ringing alarm before saving.");
            else if (!replace(req,now))
                cJSON_AddStringToObject(out,"error","NOCTIS could not validate or store this alarm. Refresh and check its date and time.");
            else snapshot(out,now);
        } else if (!strcmp(op,"fwcheck") || !strcmp(op,"fwinstall") || !strcmp(op,"fwcancel") || !strcmp(op,"fwauto")) {
            // over-the-air updates (docs/OTA.md): look for one, install the one the phone saw, switch automatic on/off
            char why[100] = "";
            bool ok = true;
            if (!strcmp(op,"fwauto")) {
                const cJSON* on = cJSON_GetObjectItemCaseSensitive(req,"on");
                if (!cJSON_IsBool(on) && num(req,"on") != 0 && num(req,"on") != 1) {
                    ok = false;
                    snprintf(why, sizeof why, "Select whether automatic updates should be on or off.");
                } else {
                    ok = noctis_update_set_auto(num(req,"on") == 1 || cJSON_IsTrue(on));
                    if (!ok) snprintf(why, sizeof why, "Could not save your preference. Try again.");
                }
            } else ok = noctis_update_request(op + 2, str(req,"v"), why, sizeof why);
            if (!ok) cJSON_AddStringToObject(out,"error",why);
            else snapshot(out,now);
        } else if (!strcmp(op,"wake")) {
            if (llabs(now - num(req,"wall")) <= 10) alarm_early(str(req,"id"),now);
        } else if (!strcmp(op,"start") || !strcmp(op,"finish")) {
            int start = num(req,"start");
            if (!strcmp(op,"start")) {
                if (!session(true)) cJSON_AddStringToObject(out,"error","Check the clock on NOCTIS.");
                else cJSON_AddNumberToObject(out,"start",night->start);
            } else if (!night || start != night->start || !start) {
                cJSON_AddStringToObject(out,"error","That night is no longer on NOCTIS.");
            } else {
                tracking = false;
                cJSON_AddNumberToObject(out,"start",start);
                cJSON_AddNumberToObject(out,"wake",night->wake);
                cJSON_AddStringToObject(out,"data",encode(night->slices,night->count).c_str());
            }
        }
    }
    cJSON_AddNumberToObject(out,"seq",seq);
    alarmRevision.store(alarm_book()->revision);
    pending = nullptr;
}
} // namespace bedside
