// NOCTIS merge. Included by noctis_board.cc. Only the LVGL timer touches the alarm book or night.
#include <mbedtls/base64.h>
#include <esp_random.h>
#include <cmath>
#include "noctis_night_meter.h"
#include "noctis_sync_id.h"

namespace bedside {
#ifdef NOCTIS_DEV_SYNC_HEADER
#if __has_include("../../../../../server/private-sync/sync.h")
#include "../../../../../server/private-sync/sync.h"
#else
static constexpr char route[] = "";
static constexpr uint8_t secret[32] = {};
#endif
#else
static constexpr char route[] = "";
static constexpr uint8_t secret[32] = {};
#endif

static char s_nvs_route[64];
static uint8_t s_nvs_secret[32];
static std::once_flag s_creds_once;
static std::atomic<bool> s_creds_loaded{false};

static void load_sync_creds() {
    std::call_once(s_creds_once, []() {
        nvs_handle_t h;
        if (nvs_open("sleepos", NVS_READONLY, &h) == ESP_OK) {
            size_t rlen = sizeof s_nvs_route;
            if (nvs_get_str(h, "sync_route", s_nvs_route, &rlen) != ESP_OK) s_nvs_route[0] = 0;
            size_t slen = sizeof s_nvs_secret;
            if (nvs_get_blob(h, "sync_secret", s_nvs_secret, &slen) != ESP_OK || slen != sizeof s_nvs_secret) {
                memset(s_nvs_secret, 0, sizeof s_nvs_secret);
            }
            uint8_t any = 0;
            for (uint8_t b : s_nvs_secret) any |= b;
            if (!s_nvs_route[0] || !any) {       // set up before 21 Dec: read only, the settings storage is nearly full
                uint8_t old[noctis_sync::kOldIdSize];
                size_t olen = sizeof old;
                if (nvs_get_blob(h, "fleet_id", old, &olen) == ESP_OK)
                    noctis_sync::from_old_id(old, olen, s_nvs_route, sizeof s_nvs_route, s_nvs_secret);
            }
            nvs_close(h);
        }
        if (!s_nvs_route[0]) ESP_LOGW("noctis", "no cloud line saved on this clock: the app can't sync with it");
        s_creds_loaded.store(true, std::memory_order_release);
    });
}

// Called eagerly from NoctisBoard() on the internal-RAM main task so PSRAM-stack tasks never read NVS.
static void init_creds() {
    load_sync_creds();
}

static const char* route_str() {
    if (!s_creds_loaded.load(std::memory_order_acquire)) load_sync_creds();
    if (s_nvs_route[0]) return s_nvs_route;
#ifdef NOCTIS_DEV_SYNC_HEADER
    return route;
#else
    return "";
#endif
}

static const uint8_t* secret_bytes() {
    if (!s_creds_loaded.load(std::memory_order_acquire)) load_sync_creds();
    uint8_t any = 0;
    for (size_t i = 0; i < sizeof s_nvs_secret; i++) any |= s_nvs_secret[i];
    if (any) return s_nvs_secret;
#ifdef NOCTIS_DEV_SYNC_HEADER
    return secret;
#else
    return s_nvs_secret;
#endif
}

static bool secret_is_valid() {
    const uint8_t* key = secret_bytes();
    uint8_t any = 0;
    for (size_t i = 0; i < 32; i++) any |= key[i];
    return any != 0;
}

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

static bool session(bool on) {
    if (!on) { tracking = false; return true; }
    if (tracking) return true;
    if (time(nullptr) < 1735689600) return false;
    if (!night) night = (Night*)heap_caps_calloc(1, sizeof(Night), MALLOC_CAP_SPIRAM);
    if (!night) return false;
    memset(night, 0, sizeof *night);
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

static int64_t num64(cJSON* obj, const char* name) {
    auto v = cJSON_GetObjectItemCaseSensitive(obj, name);
    if (!cJSON_IsNumber(v) || !std::isfinite(v->valuedouble)) return -1;
    double d = std::trunc(v->valuedouble);
    if (d != v->valuedouble || d < 0 || d > 9007199254740992.0) return -1;
    return static_cast<int64_t>(d);
}

static uint64_t unum64(cJSON* obj, const char* name) {
    auto v = cJSON_GetObjectItemCaseSensitive(obj, name);
    if (!cJSON_IsNumber(v) || !std::isfinite(v->valuedouble)) return 0;
    double d = std::trunc(v->valuedouble);
    if (d != v->valuedouble || d < 1 || d > 9007199254740992.0) return 0;
    return static_cast<uint64_t>(d);
}

static int epoch_to_yyyymmdd(time_t t) {
    struct tm tm{};
    localtime_r(&t, &tm);
    return (tm.tm_year + 1900) * 10000 + (tm.tm_mon + 1) * 100 + tm.tm_mday;
}

static bool replace(cJSON* req, time_t now) {
    auto old = alarm_book();
    auto list = cJSON_GetObjectItem(req, "rows");
    if (num(req, "rev") != (int)old->revision || !cJSON_IsArray(list) || cJSON_GetArraySize(list) > 8) return false;
    alarm_book_t next{};
    next.revision = old->revision;
    next.serial = old->serial;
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
            int h = num(row, "h"), m = num(row, "m"), d = num(row, "d"), w = num(row, "w"), on = num(row, "on");
            if (h < 0 || h > 23 || m < 0 || m > 59 || d < 0 || d > 127 || on < 0 || on > 1 ||
                !(w == 0 || w == 10 || w == 20 || w == 30 || w == 45)) return false;
            auto& a = next.rows[slot];
            if (!fresh) { a = old->rows[slot]; next.rang[slot] = old->rang[slot]; }
            bool date = fresh || a.days || h != a.hour || m != a.minute || (on && !a.enabled && noctis_alarm_is_past(&a, now));
            a.used = 1;
            a.enabled = on;
            a.hour = h;
            a.minute = m;
            a.days = d;
            int tdate = num(row, "targetDate");
            if (!d && tdate >= 20250101 && tdate <= 20991231) {
                int yr = tdate / 10000, mo = (tdate / 100) % 100, dy = tdate % 100;
                if (mo < 1 || mo > 12 || dy < 1 || dy > 31) return false;
                a.year = (uint16_t)yr;
                a.month = (uint8_t)mo;
                a.mday = (uint8_t)dy;
                if (on && noctis_alarm_is_past(&a, now)) return false;
            } else if (!d && date) {
                const char* when = "today";
                if (!fresh && !old->rows[slot].days && !noctis_alarm_is_past(&a, now)) when = nullptr;
                if (when && (!noctis_alarm_set_when(&a, when, now) || noctis_alarm_is_past(&a, now)))
                    if (!noctis_alarm_set_when(&a, "tomorrow", now)) return false;
            }
            strcpy(next.links[slot].id, id);
            next.links[slot].window = w;
            int tone = num(row, "tone"), light = num(row, "light");
            if (tone >= NOCTIS_TONE_COUNT || !(light == -1 || light == 0 || light == 5 || light == 10 || light == 20)) return false;
            next.tones[slot] = tone < 0 ? (fresh ? 0 : old->tones[slot]) : tone + 1;
            // No sunrise light hardware on shipping NOCTIS; keep field at 0 for compatibility.
            a.sunrise_min = 0;
        }
    }
    if (!alarm_replace(&next)) return false;
    // Apply or clear optional per-row skip ("omit": canonical YYYYMMDD; tolerates legacy epoch on read).
    int cur_skip_slot = -1;
    time_t cur_skip_when = noctis_alarm_skipped(now, &cur_skip_slot);
    bool cleared_existing = cur_skip_slot >= 0;
    cJSON* row;
    cJSON_ArrayForEach(row, list) {
        int64_t omit_raw = num64(row, "omit");
        int omit = 0;
        if (omit_raw >= 20250101 && omit_raw <= 20991231) {
            omit = static_cast<int>(omit_raw);
        } else if (omit_raw >= 1735689600LL) {
            omit = epoch_to_yyyymmdd(static_cast<time_t>(omit_raw));
        }
        auto id = str(row, "id");
        auto cur = alarm_book();
        if (omit < 20250101 || omit > 20991231) continue;
        for (int i = 0; i < 8; ++i) {
            if (!cur->rows[i].used || !cur->rows[i].days || strcmp(cur->links[i].id, id)) continue;
            struct tm tm = {};
            tm.tm_year = omit / 10000 - 1900;
            tm.tm_mon = (omit / 100) % 100 - 1;
            tm.tm_mday = omit % 100;
            tm.tm_hour = cur->rows[i].hour;
            tm.tm_min = cur->rows[i].minute;
            tm.tm_isdst = -1;
            time_t occ = mktime(&tm);
            if (occ > now) {
                if (i == cur_skip_slot && occ == cur_skip_when) cleared_existing = false;
                else {
                    if (cur_skip_when > 0) noctis_alarm_undo_skip(now);
                    noctis_alarm_skip(now, i, occ);
                    cleared_existing = false;
                }
            }
            break;
        }
    }
    if (cleared_existing) noctis_alarm_undo_skip(now);
    return true;
}

static void snapshot(cJSON* out, time_t now) {
    auto book = alarm_book();
    cJSON_AddNumberToObject(out, "rev", book->revision);
    cJSON_AddNumberToObject(out, "clockWall", (double)now);
    cJSON_AddBoolToObject(out, "datedAlarms", true);
    if (night && night->start) {
        cJSON_AddNumberToObject(out, "night", night->start);
        cJSON_AddBoolToObject(out, "active", tracking.load());
    }
    auto rows = cJSON_AddArrayToObject(out, "rows");
    int skip = -1;
    auto skipped = noctis_alarm_skipped(now, &skip);
    for (int i = 0; i < 8; ++i) {
        auto& a = book->rows[i];
        if (!a.used) continue;
        auto r = cJSON_CreateObject();
        cJSON_AddItemToArray(rows, r);
        cJSON_AddStringToObject(r, "id", book->links[i].id);
        int tone = noctis_tone(i);
        if (tone >= 0 && tone < NOCTIS_TONE_COUNT) cJSON_AddNumberToObject(r, "tone", tone);
        cJSON_AddNumberToObject(r, "light", 0);
        cJSON_AddNumberToObject(r, "h", a.hour);
        cJSON_AddNumberToObject(r, "m", a.minute);
        cJSON_AddNumberToObject(r, "d", a.days);
        cJSON_AddNumberToObject(r, "on", a.enabled);
        cJSON_AddNumberToObject(r, "w", book->links[i].window);
        if (!a.days) cJSON_AddNumberToObject(r, "date", a.year * 10000 + a.month * 100 + a.mday);
        if (skip == i || book->rang[i] > now) {
            // Canonical omit format: YYYYMMDD
            cJSON_AddNumberToObject(r, "omit", epoch_to_yyyymmdd(skip == i ? skipped : book->rang[i]));
        }
    }
    noctis_update_snapshot(out);
}

static uint32_t state_fingerprint() {
    return tracking.load() ? 1u : 0u;
}

static bool apply_control(cJSON* req, time_t now, char* why, size_t why_len) {
    auto key = str(req, "key");
    auto val_item = cJSON_GetObjectItemCaseSensitive(req, "value");
    bool has_val = cJSON_IsNumber(val_item) && val_item->valuedouble == val_item->valueint;
    int val = has_val ? val_item->valueint : -999;
    if (!strcmp(key, "exception")) {
        if (val == 0) {
            if (!noctis_alarm_undo_skip(now)) { snprintf(why, why_len, "No skipped alarm to restore."); return false; }
            return true;
        }
        if (val == -1) {
            auto book = alarm_book();
            if (num(req, "rev") != (int)book->revision) { snprintf(why, why_len, "Alarms changed on NOCTIS. Refresh before skipping."); return false; }
            auto id = str(req, "id");
            auto at_item = cJSON_GetObjectItemCaseSensitive(req, "at");
            time_t occ = cJSON_IsNumber(at_item) ? (time_t)at_item->valuedouble : 0;
            int slot = -1;
            for (int i = 0; i < 8; ++i) if (book->rows[i].used && !strcmp(book->links[i].id, id)) { slot = i; break; }
            if (slot < 0 || occ <= now || !noctis_alarm_skip(now, slot, occ)) {
                snprintf(why, why_len, "Could not skip that alarm. Refresh and try again.");
                return false;
            }
            return true;
        }
        snprintf(why, why_len, "Unsupported alarm exception.");
        return false;
    }
    snprintf(why, why_len, "Unknown control on NOCTIS.");
    return false;
}

// One outstanding exchange, guarded by req_mu and generation counter so answer() can never
// cJSON_Delete(req) while LVGL tick() still holds or dereferences req (fixes use-after-free).
static std::mutex req_mu;
static std::atomic<cJSON*> pending{nullptr};
static cJSON* result;
static uint32_t req_gen;
static bool req_in_flight;
static bool req_done;
static uint64_t last_seq;
static uint64_t last_saved_seq;
static time_t last_seq_save_at;
static bool seq_loaded;
static uint32_t last_state_fp;
static bool state_fp_init;

static void tick(time_t now, bool editable) {
    if (night) night->tick(now);
    noctis_update_tick(now, editable, tracking.load());
    alarmRevision.store(alarm_book()->revision);
    uint32_t fp = state_fingerprint();
    if (!state_fp_init) { last_state_fp = fp; state_fp_init = true; }
    else if (fp != last_state_fp) { last_state_fp = fp; stateRevision.fetch_add(1); }

    cJSON* req = nullptr;
    uint32_t my_gen = 0;
    {
        std::lock_guard<std::mutex> lock(req_mu);
        if (!pending.load() || req_done) return;
        req = pending.load();
        my_gen = req_gen;
        req_in_flight = true;
    }

    auto out = cJSON_CreateObject();
    uint64_t seq = unum64(req, "seq");
    int64_t wall = num64(req, "wall");
    auto op = str(req, "op");
    // Enforce strictly monotonic in-RAM seq on ALL ops (including read) + reject zero secret.
    // Persist sync_seq to NVS on mutating ops, or at most once per 10 min on read polls to prevent flash wear.
    if (!seq_loaded) {
        uint64_t saved = 0;
        hal_settings_load("sync_seq", &saved, sizeof saved);
        if (saved > last_seq) last_seq = saved;
        last_saved_seq = saved;
        seq_loaded = true;
    }
    bool is_read = (strcmp(op, "read") == 0);
    bool full = false;
    bool valid = secret_is_valid() && now >= 1735689600 && wall >= 0 && llabs(static_cast<int64_t>(now) - wall) <= 90 && seq > last_seq;
    if (valid && (!is_read || last_seq_save_at == 0 || now - last_seq_save_at >= 600)) {
        uint64_t saved = 0;
        bool saved_ok = hal_settings_save("sync_seq", &seq, sizeof seq);
        valid = saved_ok && hal_settings_load("sync_seq", &saved, sizeof saved) && saved == seq;
        if (valid) {
            last_saved_seq = seq;
            last_seq_save_at = now;
        } else full = true;
    }
    if (full) cJSON_AddStringToObject(out, "error", "NOCTIS could not save this. Restart it and try again.");
    else if (!valid) cJSON_AddStringToObject(out, "error", "Check the clock and time zone on NOCTIS.");
    else {
        last_seq = seq;
        if (!strcmp(op, "read")) snapshot(out, now);
        else if (!strcmp(op, "control")) {
            char why[120] = "";
            if (!apply_control(req, now, why, sizeof why)) cJSON_AddStringToObject(out, "error", why);
            else { last_state_fp = state_fingerprint(); snapshot(out, now); }
        } else if (!strcmp(op, "alarms")) {
            if (!editable)
                cJSON_AddStringToObject(out, "error", "Close the screen on NOCTIS or dismiss the ringing alarm before saving.");
            else if (!replace(req, now))
                cJSON_AddStringToObject(out, "error", "NOCTIS could not validate or store this alarm. Refresh and check its date and time.");
            else snapshot(out, now);
        } else if (!strcmp(op, "fwcheck") || !strcmp(op, "fwinstall") || !strcmp(op, "fwcancel") || !strcmp(op, "fwauto")) {
            char why[100] = "";
            bool ok = true;
            if (!strcmp(op, "fwauto")) {
                const cJSON* on = cJSON_GetObjectItemCaseSensitive(req, "on");
                if (!cJSON_IsBool(on) && num(req, "on") != 0 && num(req, "on") != 1) {
                    ok = false;
                    snprintf(why, sizeof why, "Select whether automatic updates should be on or off.");
                } else {
                    ok = noctis_update_set_auto(num(req, "on") == 1 || cJSON_IsTrue(on));
                    if (!ok) snprintf(why, sizeof why, "Could not save your preference. Try again.");
                }
            } else ok = noctis_update_request(op + 2, str(req, "v"), why, sizeof why);
            if (!ok) cJSON_AddStringToObject(out, "error", why);
            else snapshot(out, now);
        } else if (!strcmp(op, "wake")) {
            if (wall >= 0 && llabs(static_cast<int64_t>(now) - wall) <= 10) alarm_early(str(req, "id"), now);
        } else if (!strcmp(op, "start") || !strcmp(op, "finish")) {
            int start = num(req, "start");
            if (!strcmp(op, "start")) {
                if (!session(true)) cJSON_AddStringToObject(out, "error", "Check the clock on NOCTIS.");
                else {
                    noctis_night_sampler_start();
                    noctis_remote_sleep(true);
                    last_state_fp = state_fingerprint();
                    cJSON_AddNumberToObject(out, "start", night->start);
                }
            } else if (!night || start != night->start || !start) {
                cJSON_AddStringToObject(out, "error", "That night is no longer on NOCTIS.");
            } else {
                tracking = false;
                noctis_remote_sleep(false);
                last_state_fp = state_fingerprint();
                cJSON_AddNumberToObject(out, "start", start);
                cJSON_AddNumberToObject(out, "wake", night->wake);
                cJSON_AddStringToObject(out, "data", encode(night->slices, night->count).c_str());
            }
        }
    }
    cJSON_AddNumberToObject(out, "seq", static_cast<double>(seq));
    alarmRevision.store(alarm_book()->revision);

    std::lock_guard<std::mutex> lock(req_mu);
    req_in_flight = false;
    if (my_gen == req_gen) {
        result = out;
        req_done = true;
        pending.store(nullptr);
    } else {
        // Caller timed out and bumped req_gen: discard result safely.
        cJSON_Delete(out);
    }
}
} // namespace bedside
