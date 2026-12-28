// NOCTIS over-the-air updates. Read docs/OTA.md first; noctis_update.h says who calls what.
// Threads: noctis_update_tick / _request / _snapshot run in the LVGL timer (the same place that owns the alarm book),
// the round and the download run in the main task (the only place Xiaozhi writes flash from; a task with its stack in
// PSRAM must never write flash), the health watch uses an esp_timer.
#include "noctis_update.h"
#include "noctis_ota_verify.h"
#include "noctis_ota_key.h"
#include "noctis_ota_queue.h"

#include "application.h"
#include "board.h"
#include "system_info.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <mutex>

#include <esp_app_format.h>
#include <esp_heap_caps.h>
#include <esp_log.h>
#include <esp_ota_ops.h>
#include <esp_system.h>
#include <esp_timer.h>
#include <lwip/sockets.h>
#include <lwip/inet.h>
#include <fcntl.h>

extern "C" {
#include "hal.h"
#include "noctis.h"
#include "nx_os.h"
#include "nx_theme.h"
}

#define TAG "NoctisOta"

// Every snprintf here writes into a fixed text field on purpose: a longer text is cut, never overflowed.
#pragma GCC diagnostic ignored "-Wformat-truncation"

// Where the signed announcement lives. The bare offhours.tech redirects to www, and the board's HTTP client is not
// trusted with redirects, so this is the real address.
#ifndef NOCTIS_UPDATE_MANIFEST_URL
#define NOCTIS_UPDATE_MANIFEST_URL "https://www.offhours.tech/ota/noctis.json"
#endif

namespace {

constexpr time_t kClockOk = 1735689600;            // 2025-01-01: before that the clock isn't set
constexpr int kHealthySeconds = 180;               // a new image must run this long before it is marked good
constexpr int64_t kRollbackAfterUs = 600LL * 1000000;   // ... or it is thrown out after this long
constexpr int kIdleBeforeAuto = 900;               // seconds of nobody touching NOCTIS before an automatic update
constexpr long kUserLeadSeconds = 90 * 60;         // no install by request if an alarm rings within 90 minutes
constexpr long kAutoLeadSeconds = 3 * 3600;        //  ... and none by itself within 3 hours
constexpr long kHardLeadSeconds = 30 * 60;         // an alarm this close stops a download that is under way
constexpr int kAutoFromHour = 10, kAutoToHour = 18;   // automatic updates only in the daytime, when somebody is around
constexpr int kMaxTries = 3;
constexpr time_t kQueueRetrySeconds = 15 * 60;
// Local push intentionally stays off on customer firmware. Internet OTA
// uses the signed release; a developer may opt into LAN on dev builds.
#if defined(NOCTIS_DEV_LAN_OTA) || (defined(NOCTIS_LAN_DEV_UPDATES) && NOCTIS_LAN_DEV_UPDATES)
constexpr bool kLanDevUpdates = true;
#else
constexpr bool kLanDevUpdates = false;
#endif
constexpr uint8_t kMaxBadFailures = 3;   // only blacklist ota_bad after N consecutive hash/signature failures
constexpr size_t kMinInternalHeapForOta = 20480;   // minimum internal SRAM headroom before starting TLS OTA

enum Phase { P_IDLE, P_CHECKING, P_AVAILABLE, P_INSTALLING, P_UPTODATE };

struct Tries { char version[NOCTIS_OTA_VER_LEN]; uint8_t n; };

struct State {
    std::mutex mu;
    Phase phase = P_IDLE;
    noctis_ota_manifest_t m{};
    bool have = false;        // a manifest was fetched and its signature checked
    bool eligible = false;    // ... and it is a newer version this board may take
    bool cable = false;       // ... but this board is too old to jump to it by itself
    char current[NOCTIS_OTA_VER_LEN] = "0";
    char bad[NOCTIS_OTA_VER_LEN] = "";      // newest version that failed repeatedly on this board
    char bad_cand[NOCTIS_OTA_VER_LEN] = ""; // version currently accumulating consecutive integrity failures
    uint8_t bad_count = 0;
    Tries tries{};
    char last[96] = "";       // what happened last, in words for the owner
    char why[72] = "";        // why an install can't start right now
    time_t checked = 0;
    int progress = 0;
    bool auto_on = false;
    bool pending_verify = false;
    char requested[NOCTIS_OTA_VER_LEN] = "";
    char verified[NOCTIS_OTA_VER_LEN] = "";
    char rolled_back[NOCTIS_OTA_VER_LEN] = "";
    noctis_ota_queue::Plan queue{};
    bool try_immediately = false;
    bool boot_toast_pending = false;
    bool boot_toast_shown = false;
} S;

std::atomic<int> g_request{-1};          // noctis_update_mode_t asked for by the owner, -1 = none
std::atomic<bool> g_busy{false};
std::atomic<bool> g_scheduled{false};
std::atomic<bool> g_abort{false};
std::atomic<bool> g_gate_user{false};    // an install the owner asked for may start now
std::atomic<bool> g_gate_auto{false};    // an automatic install may start now
std::atomic<time_t> g_next_auto{0};
std::atomic<time_t> g_next_queue{0};
std::atomic<bool> g_gate_unattended{false};
std::atomic<bool> g_queue_run{false};
std::atomic<bool> g_queue_immediate{false};
std::atomic<bool> g_lan{false};          // the PC pushed a signed update: S.m already holds it, verified, with a LAN url
esp_timer_handle_t g_rollback_timer = nullptr;

bool key_set() { return noctis_ota_key_is_set(NOCTIS_OTA_PUBLIC_KEY); }



// ---- settings (NVS through the board's settings store) ----
void save_tries() { hal_settings_save("ota_try", &S.tries, sizeof S.tries); }

// Called under S.mu once initialized. Never acknowledge a queued request
// until storage confirms it: otherwise closing the app could drop it.
bool save_queue(const noctis_ota_queue::Plan& p) {
    noctis_ota_queue::Plan check{};
    hal_settings_save("ota_pending", &p, sizeof p);
    if (!hal_settings_load("ota_pending", &check, sizeof check) ||
        memcmp(&check, &p, sizeof p) != 0) return false;
    S.queue = p;
    return true;
}

void record_integrity_failure(const char* version) {
    // Only permanently blacklist a version after kMaxBadFailures consecutive hash/signature failures.
    // A newer version resets the counter automatically.
    if (strcmp(S.bad_cand, version) != 0) {
        snprintf(S.bad_cand, sizeof S.bad_cand, "%s", version);
        S.bad_count = 1;
    } else {
        S.bad_count++;
    }
    if (S.bad_count >= kMaxBadFailures) {
        if (!S.bad[0] || noctis_ota_version_cmp(version, S.bad) > 0) {
            snprintf(S.bad, sizeof S.bad, "%s", version);
            if (!hal_settings_save("ota_bad", S.bad, sizeof S.bad)) {
                ESP_LOGE(TAG, "failed to persist ota_bad=%s", S.bad);
            }
        }
    } else {
        ESP_LOGW(TAG, "integrity failure %u/%u for %s (not blacklisting yet)", S.bad_count, kMaxBadFailures, version);
    }
}

void block_release(const char* version) {
    if (!S.bad[0] || noctis_ota_version_cmp(version, S.bad) > 0) {
        snprintf(S.bad, sizeof S.bad, "%s", version);
        if (!hal_settings_save("ota_bad", S.bad, sizeof S.bad)) {
            ESP_LOGE(TAG, "failed to persist ota_bad=%s", S.bad);
        }
    }
}

void refund_download_attempt(const noctis_ota_manifest_t& m) {
    std::lock_guard<std::mutex> l(S.mu);
    if (noctis_ota_queue::matches(S.queue, m) && S.queue.download_attempts > 0) {
        auto next = S.queue;
        --next.download_attempts;
        if (!save_queue(next)) S.queue.download_attempts = next.download_attempts;
    }
}

void rollback_now(void*) {
    ESP_LOGE(TAG, "the new firmware was not marked good in time: going back to the old one");
    esp_ota_mark_app_invalid_rollback_and_reboot();
    esp_restart();   // only reached if that failed: a plain restart also makes the bootloader leave an image on trial
}

// Can an alarm be heard? The service says "ready" even when a task it needs could not be created for lack of memory.
bool sound_works() {
    return Application::GetInstance().GetAudioService().PlaybackReady() && xTaskGetHandle("audio_output") &&
           xTaskGetHandle("opus_codec");
}

void mark_valid() {
    esp_err_t e = esp_ota_mark_app_valid_cancel_rollback();
    if (e != ESP_OK) {
        ESP_LOGE(TAG, "firmware %s is still on trial (%s)", S.current, esp_err_to_name(e));
        return;                     // keep the rollback watchdog armed
    }
    if (g_rollback_timer) { esp_timer_stop(g_rollback_timer); esp_timer_delete(g_rollback_timer); g_rollback_timer = nullptr; }
    ESP_LOGI(TAG, "firmware %s marked good", S.current);
    std::lock_guard<std::mutex> l(S.mu);
    S.pending_verify = false;
    snprintf(S.verified, sizeof S.verified, "%s", S.current);
    S.rolled_back[0] = 0;
    memset(&S.tries, 0, sizeof S.tries);
    save_tries();
    snprintf(S.last, sizeof S.last, "Updated to %s", S.current);
    if (!S.boot_toast_shown) S.boot_toast_pending = true;
}

// Is `m` something this board may install, right now or later? Fills `reason` if not. Never looks at alarms or time.
bool evaluate(const noctis_ota_manifest_t& m, bool* cable, const char** reason) {
    *cable = false;
    *reason = "";
    if (strcmp(m.board, NOCTIS_OTA_BOARD) != 0) { *reason = "not for this board"; return false; }
    if (strcmp(m.channel, "stable") != 0) { *reason = "not the stable channel"; return false; }
    if (noctis_ota_version_cmp(m.version, S.current) <= 0) { *reason = "up to date"; return false; }
    if (m.pause) { *reason = "paused"; return false; }
    if (S.bad[0] && noctis_ota_version_cmp(m.version, S.bad) <= 0) { *reason = "that version failed on this NOCTIS"; return false; }
    if (!strcmp(S.tries.version, m.version) && S.tries.n >= kMaxTries) { *reason = "tried too often"; return false; }
    if (noctis_ota_version_cmp(S.current, m.min_version) < 0) { *cable = true; *reason = "needs a cable update first"; return false; }
    if (m.rollout < 100 && noctis_ota_bucket(SystemInfo::GetMacAddress().c_str()) >= m.rollout) {
        *reason = "not yet rolled out to this NOCTIS";
        return false;
    }
    return true;
}

}  // namespace

// ================================================================================================ start-up
extern "C" const char* noctis_update_version(void) { return S.current; }

extern "C" void noctis_update_init(void) {
    snprintf(S.current, sizeof S.current, "%s", esp_app_get_description()->version);
    uint8_t on = 0;
    if (hal_settings_load("ota_auto", &on, 1)) S.auto_on = on != 0;
    hal_settings_load("ota_bad", S.bad, sizeof S.bad);
    S.bad[sizeof S.bad - 1] = 0;
    hal_settings_load("ota_try", &S.tries, sizeof S.tries);
    S.tries.version[sizeof S.tries.version - 1] = 0;
    noctis_ota_queue::Plan p{};
    if (hal_settings_load("ota_pending", &p, sizeof p) && noctis_ota_queue::valid(p) &&
        noctis_ota_version_cmp(p.version, S.current) > 0 &&
        (!S.bad[0] || noctis_ota_version_cmp(p.version, S.bad) > 0))
        S.queue = p;
    if (!key_set()) ESP_LOGW(TAG, "no signing key in this firmware: over-the-air updates are OFF (tools/ota/make_keys.py)");

    const esp_partition_t* running = esp_ota_get_running_partition();
    esp_ota_img_states_t st;
    bool has_state = running && esp_ota_get_state_partition(running, &st) == ESP_OK;
    if (has_state && st == ESP_OTA_IMG_VALID)
        snprintf(S.verified, sizeof S.verified, "%s", S.current);
    if (has_state && st == ESP_OTA_IMG_PENDING_VERIFY) {
        // First start of a freshly installed image. Good after kHealthySeconds of the UI running; thrown out after
        // kRollbackAfterUs if it never gets there (stuck UI). A reset before then makes the bootloader go back by itself.
        S.pending_verify = true;
        esp_timer_create_args_t a = {};
        a.callback = rollback_now;
        a.name = "noctis_rollback";
        if (esp_timer_create(&a, &g_rollback_timer) != ESP_OK ||
            esp_timer_start_once(g_rollback_timer, kRollbackAfterUs) != ESP_OK) {
            rollback_now(nullptr);   // no trial is allowed without a recovery timer
            return;
        }
        ESP_LOGI(TAG, "new firmware %s on trial", S.current);
        return;
    }
    // Not on trial. Did the bootloader just take us back from a bad update?
    const esp_partition_t* bad = esp_ota_get_last_invalid_partition();
    esp_app_desc_t d;
    if (bad && esp_ota_get_partition_description(bad, &d) == ESP_OK) {
        d.version[sizeof d.version - 1] = 0;
        if (strcmp(d.version, S.current) != 0 && noctis_ota_version_cmp(d.version, S.current) > 0) {
            block_release(d.version);
            snprintf(S.rolled_back, sizeof S.rolled_back, "%s", d.version);
            if (noctis_ota_queue::same_version(S.queue, d.version)) {
                if (!save_queue({})) S.queue = {};     // don't retry a bad release even if storage is down
            }
            snprintf(S.last, sizeof S.last, "Update %s didn't work, NOCTIS went back to %s", d.version, S.current);
            S.boot_toast_pending = true;
            ESP_LOGW(TAG, "%s", S.last);
        }
    }
}

extern "C" bool noctis_update_busy(void) { return g_busy.load(); }


// ================================================================================================ the PC on the same Wi-Fi
// tools/ota/update_all.py finds every NOCTIS with a UDP broadcast ("NOCTIS?" -> a short status reply) and then sends
// each one the SAME signed announcement that lives on the website, plus the port of a small web server on the PC.
// Nothing here is trusted just because it arrived: the announcement must carry NOCTIS's signature, the version must be
// newer, and the image (fetched from the sender's address, over plain http) must match the signed size and SHA-256.
// Someone else on the Wi-Fi can therefore at worst make an update that NOCTIS itself published happen a bit earlier,
// or make one attempt fail. The socket is polled from the 1 s tick: no extra task, no extra stack.
static constexpr uint16_t kLanPort = 47821;
static int g_sock = -1;
static int64_t g_sock_retry_us = 0;

static void lan_status(char* out, size_t n) {
    std::lock_guard<std::mutex> l(S.mu);
    const char* state = g_busy ? (S.phase == P_INSTALLING ? "installing" : "checking")
                        : S.pending_verify ? "trial" : (S.have && S.eligible) ? "available" : "idle";
    // the last text is for people: keep it free of quotes and backslashes so this stays valid JSON
    char last[96];
    size_t j = 0;
    for (size_t i = 0; S.last[i] && j + 1 < sizeof last; i++) if (S.last[i] != '"' && S.last[i] != '\\' && static_cast<unsigned char>(S.last[i]) >= 32) last[j++] = S.last[i];
    last[j] = 0;
    snprintf(out, n, "{\"noctis\":1,\"v\":\"%s\",\"state\":\"%s\",\"pct\":%d,\"id\":\"%04x\",\"why\":\"%s\",\"last\":\"%s\"}", S.current, state,
             S.phase == P_INSTALLING ? S.progress : 0, noctis_ota_bucket(SystemInfo::GetMacAddress().c_str()) * 97 % 65536, S.why, last);
}

static void lan_reply(const sockaddr_in& to, const char* text) { sendto(g_sock, text, strlen(text), 0, reinterpret_cast<const sockaddr*>(&to), sizeof to); }

static void json_escape(const char* src, char* dst, size_t dst_len) {
    size_t j = 0;
    for (size_t i = 0; src && src[i] && j + 2 < dst_len; i++) {
        unsigned char c = static_cast<unsigned char>(src[i]);
        if (c == '"' || c == '\\') {
            if (j + 3 >= dst_len) break;
            dst[j++] = '\\';
            dst[j++] = static_cast<char>(c);
        } else if (c >= 0x20 && c < 0x7f) {
            dst[j++] = static_cast<char>(c);
        }
    }
    dst[j] = 0;
}

// "NOCTIS-UPDATE <port> <file>\n<announcement json>"  ->  true if an install is now scheduled
static bool lan_update(const sockaddr_in& from, char* msg, int len, bool truncated, char* refusal, size_t refusal_len) {
    auto no = [&](const char* s) { snprintf(refusal, refusal_len, "%s", s); return false; };
    if (truncated) return no("announcement truncated");
    if (!key_set()) return no("updates are off on this NOCTIS");
    if (g_busy || g_scheduled) return no("busy with an update");
    {
        std::lock_guard<std::mutex> ql(S.mu);
        if (noctis_ota_queue::pending(S.queue)) return no("cancel the scheduled app update first");
    }
    char* nl = static_cast<char*>(memchr(msg, '\n', len));
    if (!nl) return no("malformed");
    *nl = 0;
    unsigned port = 0;
    char file[72] = "";
    if (sscanf(msg + 14, "%u %70s", &port, file) != 2 || port < 1024 || port > 65535) return no("malformed");
    for (const char* c = file; *c; c++)
        if (!((*c >= '0' && *c <= '9') || (*c >= 'a' && *c <= 'z') || (*c >= 'A' && *c <= 'Z') || *c == '.' || *c == '-' || *c == '_')) return no("malformed");
    if (!file[0] || strstr(file, "..")) return no("malformed");

    noctis_ota_manifest_t m;
    if (noctis_ota_parse(nl + 1, static_cast<size_t>(len - (nl + 1 - msg)), &m) != NOCTIS_OTA_OK) return no("unreadable announcement");
    if (noctis_ota_verify(&m, NOCTIS_OTA_PUBLIC_KEY) != NOCTIS_OTA_OK) {
        ESP_LOGE(TAG, "LAN update: SIGNATURE CHECK FAILED for version %s", m.version);
        return no("not signed by NOCTIS");
    }
    // Preserve signed pause/rollout policy even on dev LAN pushes.
    char ip[16];
    inet_ntop(AF_INET, &from.sin_addr, ip, sizeof ip);
    snprintf(m.url, sizeof m.url, "http://%s:%u/%s", ip, port, file);

    std::lock_guard<std::mutex> l(S.mu);
    bool cable = false;
    const char* reason = "";
    if (!evaluate(m, &cable, &reason)) {
        S.cable = cable;
        return no(reason);
    }
    if (!g_gate_user) {
        snprintf(refusal, refusal_len, "not now: %s", S.why[0] ? S.why : "NOCTIS is busy");
        return false;
    }
    S.m = m;
    S.have = true;
    S.eligible = true;
    S.cable = false;
    S.checked = time(nullptr);
    snprintf(S.requested, sizeof S.requested, "%s", m.version);
    snprintf(S.last, sizeof S.last, "Update %s sent from your computer", m.version);
    g_lan = true;
    g_request = NOCTIS_UPDATE_INSTALL;
    ESP_LOGI(TAG, "LAN update %s accepted from %s", m.version, ip);
    return true;
}

static void lan_poll() {
    if (g_sock < 0) {
        int64_t now = esp_timer_get_time();
        if (now < g_sock_retry_us) return;
        g_sock_retry_us = now + 10 * 1000000LL;                          // Wi-Fi may not be up yet: try again in 10 s
        int s = socket(AF_INET, SOCK_DGRAM, IPPROTO_IP);
        if (s < 0) return;
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_port = htons(kLanPort);
        a.sin_addr.s_addr = htonl(INADDR_ANY);
        if (bind(s, reinterpret_cast<sockaddr*>(&a), sizeof a) < 0) { close(s); return; }
        fcntl(s, F_SETFL, fcntl(s, F_GETFL, 0) | O_NONBLOCK);
        g_sock = s;
        ESP_LOGI(TAG, "listening for the update tool on UDP %u", kLanPort);
    }
    static char buf[2048];
    for (int i = 0; i < 3; i++) {                                         // a few packets per tick, never more
        sockaddr_in from{};
        socklen_t fl = sizeof from;
        int n = recvfrom(g_sock, buf, sizeof buf - 1, MSG_TRUNC, reinterpret_cast<sockaddr*>(&from), &fl);
        if (n <= 0) return;
        bool truncated = n >= static_cast<int>(sizeof buf);
        int safe_n = truncated ? static_cast<int>(sizeof buf - 1) : n;
        buf[safe_n] = 0;
        char text[280];
        if (safe_n >= 7 && !strncmp(buf, "NOCTIS?", 7)) {
            lan_status(text, sizeof text);
            lan_reply(from, text);
        } else if (safe_n > 14 && !strncmp(buf, "NOCTIS-UPDATE ", 14)) {
            char refusal[72] = "", esc[144] = "";
            bool ok = lan_update(from, buf, safe_n, truncated, refusal, sizeof refusal);
            if (ok) snprintf(text, sizeof text, "{\"noctis\":1,\"accepted\":true}");
            else {
                json_escape(refusal, esc, sizeof esc);
                snprintf(text, sizeof text, "{\"noctis\":1,\"accepted\":false,\"why\":\"%s\"}", esc);
            }
            lan_reply(from, text);
        }
    }
}

// ================================================================================================ the 1 s tick
static void schedule_round(noctis_update_mode_t mode) {
    if (g_scheduled.exchange(true)) return;
    Application::GetInstance().Schedule([mode]() { Application::GetInstance().NoctisUpdateRound(static_cast<int>(mode)); });
}

extern "C" void noctis_update_tick(time_t now, bool face_idle, bool tracking) {
    static int ticks = 0, idle_s = 0;
    ticks++;
    if (S.pending_verify && ticks >= kHealthySeconds && ticks % 15 == 0) {
        // An alarm clock that can't make a sound isn't healthy: it stays on trial and goes back after kRollbackAfterUs.
        if (sound_works()) mark_valid();   // keep retrying if the bootloader couldn't confirm the slot
        else ESP_LOGE(TAG, "firmware %s stays on trial: no sound", S.current);
    }
    bool assistant_idle = Application::GetInstance().GetDeviceState() == kDeviceStateIdle;
    {
        const char* mode = nx_os_mode_name();
        bool ui_idle = face_idle && !tracking && assistant_idle &&
                       mode && (!strcmp(mode, "idle") || !strcmp(mode, "clock"));
        if (ui_idle) {
            char toast_msg[64] = "";
            int toast_icon = NX_IC_CHECK;
            {
                std::lock_guard<std::mutex> l(S.mu);
                if (S.boot_toast_pending && !S.boot_toast_shown && S.last[0]) {
                    if (S.rolled_back[0]) {
                        snprintf(toast_msg, sizeof toast_msg, "Rolled back to %s", S.current);
                        toast_icon = NX_IC_OFF;
                    } else {
                        snprintf(toast_msg, sizeof toast_msg, "%s", S.last);
                        toast_icon = NX_IC_CHECK;
                    }
                    S.boot_toast_pending = false;
                    S.boot_toast_shown = true;
                }
            }
            if (toast_msg[0]) nx_os_toast(toast_msg, toast_icon);
        }
    }
    if (!key_set()) return;

    idle_s = (face_idle && assistant_idle && !tracking) ? idle_s + 1 : 0;

    // ---- when is an install allowed? ----
    const char* why = nullptr;
    bool hard = false;
    long left = -1;
    time_t when = 0;
    if (S.pending_verify) why = "the clock is checking the new software";
    else if (tracking) { why = "NOCTIS is tracking tonight's sleep"; hard = true; }
    else if (nx_os_snooze_time() || !strcmp(nx_os_mode_name(), "alarm")) {
        why = "an alarm is ringing or snoozed"; hard = true;
    }
    else if (now < kClockOk) { why = "NOCTIS's clock isn't set"; hard = true; }
    else if (noctis_alarm_next(now, &when, nullptr)) {
        left = static_cast<long>(when - now);
        if (left < kHardLeadSeconds) { why = "an alarm is about to ring"; hard = true; }
        else if (left < kUserLeadSeconds) why = "an alarm rings within 90 minutes";
    }
    if (!why && !(face_idle && assistant_idle)) why = "NOCTIS is in use right now";
    bool user_ok = !why;
    bool window = false;
    if (now >= kClockOk) {
        struct tm lt;
        localtime_r(&now, &lt);
        window = lt.tm_hour >= kAutoFromHour && lt.tm_hour < kAutoToHour;
    }
    bool unattended_ok = user_ok && window && idle_s >= kIdleBeforeAuto && (left < 0 || left >= kAutoLeadSeconds);
    bool auto_ok = unattended_ok && S.auto_on;
    g_gate_user = user_ok;
    g_gate_auto = auto_ok;
    g_gate_unattended = unattended_ok;
    {
        std::lock_guard<std::mutex> l(S.mu);
        snprintf(S.why, sizeof S.why, "%s", why ? why : "");
    }
    if (kLanDevUpdates) lan_poll();   // dev builds, after the gates are known
    if (g_busy && hard) g_abort = true;

    if (g_busy || g_scheduled) return;
    int req = g_request.exchange(-1);
    if (req == NOCTIS_UPDATE_CHECK && user_ok) { schedule_round(NOCTIS_UPDATE_CHECK); return; }
    if (req == NOCTIS_UPDATE_CHECK && !user_ok) g_request = req; // defer instead of disrupting sleep/alarms
    if (req == NOCTIS_UPDATE_INSTALL && g_lan) {
        if (user_ok) schedule_round(NOCTIS_UPDATE_INSTALL);
        else g_lan = false;   // the local sender can retry once it is safe
        return;
    }
    {
        std::lock_guard<std::mutex> l(S.mu);
        if (noctis_ota_queue::pending(S.queue)) {
            if (noctis_ota_queue::may_start(S.queue, now, g_next_queue.load(),
                                           user_ok, unattended_ok, S.try_immediately)) {
                g_queue_run = true;
                g_queue_immediate = S.try_immediately;
                S.try_immediately = false;
                g_next_queue = now + kQueueRetrySeconds;
            } else {
                // A missed immediate slot becomes an unattended daytime update.
                if (!user_ok) S.try_immediately = false;
                return;
            }
        }
    }
    if (g_queue_run) { schedule_round(NOCTIS_UPDATE_INSTALL); return; }
    // Discover releases in the background even if the owner chose manual
    // installation. Only opt-in lets a background round actually install.
    if (unattended_ok && now >= g_next_auto.load()) {
        g_next_auto = now + 6 * 3600;          // fetch backs off appropriately
        schedule_round(auto_ok ? NOCTIS_UPDATE_AUTO : NOCTIS_UPDATE_CHECK);
    }
}

// ================================================================================================ asked by the owner
extern "C" bool noctis_update_request(const char* op, const char* version, char* why, size_t n) {
    auto fail = [&](const char* s) { if (why && n) snprintf(why, n, "%s", s); return false; };
    if (!key_set()) return fail("Updates aren't set up on this NOCTIS yet.");
    std::lock_guard<std::mutex> l(S.mu);
    bool installing = !strcmp(op, "install");
    if (installing && noctis_ota_queue::same_version(S.queue, version)) return true;
    if (g_busy || g_scheduled || S.pending_verify) return fail("NOCTIS is busy with an update.");
    if (!strcmp(op, "check")) { g_request = NOCTIS_UPDATE_CHECK; return true; }
    if (!strcmp(op, "cancel")) {
        if (!noctis_ota_queue::pending(S.queue)) return true;
        if (!noctis_ota_queue::can_cancel(S.queue, version)) return fail("The scheduled update has changed.");
        if (!save_queue({})) return fail("Could not confirm the cancellation. Try again.");
        S.try_immediately = false;
        snprintf(S.last, sizeof S.last, "Scheduled update cancelled");
        return true;
    }
    if (installing) {
        if (noctis_ota_queue::pending(S.queue)) return fail("Cancel the current schedule before picking another version.");
        if (!version || !*version || !S.have || !S.eligible) return fail("Check for an update and choose its version first.");
        if (strcmp(version, S.m.version) != 0) return fail("A different version is available now. Check again.");
        if (!save_queue(noctis_ota_queue::from(S.m))) return fail("Could not save the update schedule. Try again.");
        S.try_immediately = g_gate_user;
        g_next_queue = 0;
        snprintf(S.last, sizeof S.last, "Update %s requested", version);
        return true;
    }
    return fail("Unknown update request.");
}

extern "C" bool noctis_update_set_auto(bool on) {
    std::lock_guard<std::mutex> l(S.mu);
    if (S.auto_on == on) return true;
    uint8_t v = on, check = 0;
    hal_settings_save("ota_auto", &v, 1);
    if (!hal_settings_load("ota_auto", &check, 1) || check != v) return false;
    S.auto_on = on;
    return true;
}

extern "C" void noctis_update_snapshot(cJSON* out) {
    if (!key_set()) return;      // an old-style state: the phone then doesn't offer updates for this NOCTIS
    std::lock_guard<std::mutex> l(S.mu);
    cJSON* fw = cJSON_AddObjectToObject(out, "fw");
    cJSON_AddStringToObject(fw, "v", S.current);
    bool queued = noctis_ota_queue::pending(S.queue);
    const char* state = g_busy ? (S.phase == P_INSTALLING ? "installing" : "checking")
                        : S.pending_verify ? "trial" : queued ? "queued" :
                          g_request == NOCTIS_UPDATE_CHECK ? "checking" :
                          (S.have && S.eligible) ? "available" : "idle";
    cJSON_AddStringToObject(fw, "state", state);
    cJSON_AddBoolToObject(fw, "auto", S.auto_on);
    cJSON_AddBoolToObject(fw, "can_queue", true);
    if (queued) cJSON_AddStringToObject(fw, "queued", S.queue.version);
    if (S.verified[0]) cJSON_AddStringToObject(fw, "verified", S.verified);
    if (S.rolled_back[0]) cJSON_AddStringToObject(fw, "rolled_back", S.rolled_back);
    if (S.checked) cJSON_AddNumberToObject(fw, "checked", static_cast<double>(S.checked));
    if (S.have && S.eligible) {
        cJSON_AddStringToObject(fw, "latest", S.m.version);
        if (S.m.notes[0]) cJSON_AddStringToObject(fw, "notes", S.m.notes);
        cJSON_AddNumberToObject(fw, "size", S.m.size);
    }
    if (queued && S.queue.download_attempts >= noctis_ota_queue::max_downloads)
        cJSON_AddStringToObject(fw, "why", "Could not install after three attempts. Cancel and check again to retry.");
    else if (S.why[0] && (queued || (S.have && S.eligible) || g_request == NOCTIS_UPDATE_CHECK))
        cJSON_AddStringToObject(fw, "why", S.why);
    else if (queued && !g_busy)
        cJSON_AddStringToObject(fw, "why", "Waiting for a safe daytime slot. You can close the app.");
    if (S.cable) cJSON_AddBoolToObject(fw, "cable", true);
    if (S.phase == P_INSTALLING) cJSON_AddNumberToObject(fw, "pct", S.progress);
    if (S.last[0]) cJSON_AddStringToObject(fw, "last", S.last);
}

// ================================================================================================ the round
extern "C" bool noctis_update_round_begin(noctis_update_mode_t* mode) {
    (void)mode;
    if (!key_set()) return false;
    g_busy = true;
    g_abort = false;
    std::lock_guard<std::mutex> l(S.mu);
    S.phase = P_CHECKING;
    return true;
}

extern "C" void noctis_update_round_end(bool installing) {
    (void)installing;     // on success the board reboots; this only runs when nothing was installed
    if (g_busy && !sound_works()) {
        // The check stopped the audio and it did not come back. No alarm is near (checked before the round started).
        ESP_LOGE(TAG, "no sound after the update check: restarting so the next alarm can be heard");
        esp_restart();
    }
    {
        std::lock_guard<std::mutex> l(S.mu);
        S.phase = S.have ? (S.eligible ? P_AVAILABLE : P_UPTODATE) : P_IDLE;
        S.progress = 0;
    }
    g_abort = false;
    g_lan = false;
    g_queue_run = false;
    g_queue_immediate = false;
    g_busy = false;
    g_scheduled = false;
}

// Fetches the manifest with a small TLS request, checks it, and says whether to go on and install.
extern "C" bool noctis_update_fetch(noctis_update_mode_t mode, char* url, size_t url_len, char* version, size_t version_len) {
    if (!key_set()) return false;
    if (g_lan.exchange(false)) {
        // The PC pushed a signed announcement, checked when it arrived (lan_update). No internet needed.
        std::lock_guard<std::mutex> l(S.mu);
        if (mode != NOCTIS_UPDATE_INSTALL || !S.have || !S.eligible || !g_gate_user) return false;
        snprintf(url, url_len, "%s", S.m.url);
        snprintf(version, version_len, "%s", S.m.version);
        S.phase = P_INSTALLING;
        S.progress = 0;
        return true;
    }
    auto network = Board::GetInstance().GetNetwork();
    auto http = network ? network->CreateHttp(0) : nullptr;
    auto failed = [&](const char* text) {
        ESP_LOGW(TAG, "update check failed: %s", text);
        std::lock_guard<std::mutex> l(S.mu);
        snprintf(S.last, sizeof S.last, "Couldn't check for updates (%s)", text);
        g_next_auto = time(nullptr) + 3 * 3600;
        return false;
    };
    if (!http) return failed("no network");
    http->SetTimeout(10000);
    http->SetHeader("User-Agent", std::string("NOCTIS/") + S.current);       // the version only: no MAC, no serial
    http->SetHeader("Cache-Control", "no-cache");
    auto opened = http->Open("GET", NOCTIS_UPDATE_MANIFEST_URL);
    if (!opened) { http->Close(); return failed("can't connect"); }
    auto code = http->GetStatusCode();
    if (!code || *code != 200) { http->Close(); return failed("server said no"); }
    std::string body;
    char chunk[512];
    bool oversized = false;
    while (true) {
        size_t want = sizeof chunk;
        if (body.size() >= 4096) want = 1;   // detect overflow instead of silently truncating
        auto n = http->Read(chunk, want);
        if (!n || *n <= 0) break;
        if (body.size() + static_cast<size_t>(*n) > 4096) { oversized = true; break; }
        body.append(chunk, *n);
    }
    http->Close();
    if (oversized) return failed("announcement too large");

    noctis_ota_manifest_t m;
    if (noctis_ota_parse(body.data(), body.size(), &m) != NOCTIS_OTA_OK) return failed("unreadable announcement");
    if (noctis_ota_verify(&m, NOCTIS_OTA_PUBLIC_KEY) != NOCTIS_OTA_OK) {
        ESP_LOGE(TAG, "SIGNATURE CHECK FAILED for version %s: ignoring it", m.version);
        return failed("announcement not signed by NOCTIS");
    }

    bool cable = false;
    const char* reason = "";
    bool ok;
    {
        std::lock_guard<std::mutex> l(S.mu);
        S.m = m;
        S.have = true;
        S.checked = time(nullptr);
        ok = evaluate(m, &cable, &reason);
        S.eligible = ok;
        S.cable = cable;
        S.phase = ok ? P_AVAILABLE : P_UPTODATE;
        if (noctis_ota_queue::pending(S.queue) && !noctis_ota_queue::matches(S.queue, m)) {
            // A changed signed release always needs a new owner action instead
            // of silently substituting a new image for the scheduled one.
            if (save_queue({})) snprintf(S.last, sizeof S.last, "The release changed. Check and pick an update again.");
            else snprintf(S.last, sizeof S.last, "The release changed. Could not clear the old schedule.");
            S.try_immediately = false;
        } else if (!ok && noctis_ota_queue::pending(S.queue)) {
            snprintf(S.last, sizeof S.last, "Update %s is waiting: %s", S.queue.version, reason);
        } else if (ok) snprintf(S.last, sizeof S.last, "Update %s is ready", m.version);
        else if (S.last[0] && strncmp(S.last, "Couldn't", 8) == 0) S.last[0] = 0;
        g_next_auto = S.checked + 24 * 3600;
    }
    ESP_LOGI(TAG, "manifest %s (running %s): %s", m.version, S.current, ok ? "update available" : reason);
    if (!ok || mode == NOCTIS_UPDATE_CHECK) return false;

    if (mode == NOCTIS_UPDATE_INSTALL) {
        std::lock_guard<std::mutex> l(S.mu);
        if (!g_queue_run || !noctis_ota_queue::matches(S.queue, m) || !g_gate_user ||
            (!g_queue_immediate && !g_gate_unattended)) return false;
        auto next = S.queue;
        if (next.download_attempts >= noctis_ota_queue::max_downloads) return false;
        ++next.download_attempts;
        if (!save_queue(next)) {
            snprintf(S.last, sizeof S.last, "Could not reserve an update attempt. Try again.");
            return false;
        }
    } else if (!g_gate_auto) {
        return false;                                                   // the conditions changed during the check
    }
    snprintf(url, url_len, "%s", m.url);
    snprintf(version, version_len, "%s", m.version);
    std::lock_guard<std::mutex> l(S.mu);
    S.phase = P_INSTALLING;
    S.progress = 0;
    return true;
}

// ================================================================================================ the download
bool noctis_update_download(const std::string& url, const std::function<void(int progress, size_t speed)>& progress) {
    noctis_ota_manifest_t m;
    {
        std::lock_guard<std::mutex> l(S.mu);
        if (!S.have || !S.eligible || url != S.m.url) {
            ESP_LOGE(TAG, "refusing to flash %s: it is not the update a signed announcement named", url.c_str());
            return false;
        }
        m = S.m;
    }
    auto fail = [&](const char* text, bool invalid_image = false, bool refund = false) {
        ESP_LOGE(TAG, "update failed: %s", text);
        if (refund) refund_download_attempt(m);
        std::lock_guard<std::mutex> l(S.mu);
        snprintf(S.last, sizeof S.last, "Update %s failed (%s)", m.version, text);
        if (invalid_image) {
            record_integrity_failure(m.version);
            if (S.bad[0] && noctis_ota_version_cmp(m.version, S.bad) <= 0) {
                S.eligible = false;
                if (noctis_ota_queue::matches(S.queue, m) && !save_queue({})) S.queue = {};
            }
        }
        if (S.eligible) S.phase = P_AVAILABLE;
        return false;
    };

    const size_t free_internal = heap_caps_get_free_size(MALLOC_CAP_INTERNAL);
    const size_t max_internal = heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    ESP_LOGI(TAG, "OTA SRAM headroom before TLS: free=%u B, largest=%u B",
             static_cast<unsigned>(free_internal), static_cast<unsigned>(max_internal));
    if (free_internal < kMinInternalHeapForOta) return fail("low memory", false, true);

    const esp_partition_t* slot = esp_ota_get_next_update_partition(nullptr);
    if (!slot || m.size > slot->size) return fail("no room");
    auto network = Board::GetInstance().GetNetwork();
    auto http = network ? network->CreateHttp(0) : nullptr;
    if (!http) return fail("no network", false, true);
    http->SetTimeout(15000);
    if (!http->Open("GET", url)) { http->Close(); return fail("can't connect", false, true); }
    auto code = http->GetStatusCode();
    if (!code || *code != 200) { http->Close(); return fail("download refused", false, true); }
    // Support chunked transfers (GetBodyLength() == 0) while enforcing exact signed m.size during/after read.
    size_t body_len = http->GetBodyLength();
    if (body_len != 0 && body_len != m.size) { http->Close(); return fail("wrong size announced"); }

    size_t buf_cap = 4096;
    char* buf = static_cast<char*>(heap_caps_malloc(buf_cap, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT));
    if (!buf) {
        buf_cap = 1024;
        buf = static_cast<char*>(heap_caps_malloc(buf_cap, MALLOC_CAP_INTERNAL));
    }
    if (!buf) { http->Close(); return fail("out of memory", false, true); }
    noctis_ota_hash_t hash;
    if (!noctis_ota_hash_start(&hash)) { heap_caps_free(buf); http->Close(); return fail("crypto", false, true); }
    esp_ota_handle_t handle = 0;
    bool begun = false;
    auto cleanup = [&]() {
        if (begun) esp_ota_abort(handle);
        noctis_ota_hash_abort(&hash);
        heap_caps_free(buf);
        http->Close();
    };

    size_t fill = 0, total = 0, recent = 0;
    size_t min_free_during = free_internal;
    int64_t tick = esp_timer_get_time();
    for (;;) {
        if (g_abort) { cleanup(); return fail("stopped, an alarm or the night is near", false, true); }
        auto r = http->Read(buf + fill, buf_cap - fill);
        if (!r || *r < 0 || static_cast<size_t>(*r) > buf_cap - fill) {
            cleanup(); return fail("connection lost", false, true);
        }
        size_t cur_free = heap_caps_get_free_size(MALLOC_CAP_INTERNAL);
        if (cur_free < min_free_during) min_free_during = cur_free;
        size_t n = static_cast<size_t>(*r);
        fill += n;
        total += n;
        recent += n;
        if (total > m.size) { cleanup(); return fail("more data than announced"); }

        constexpr size_t kImageDescription = sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t) + sizeof(esp_app_desc_t);
        if (!begun && fill >= kImageDescription) {
            // what the image says about itself must match what the signed announcement says
            esp_app_desc_t d;
            memcpy(&d, buf + sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t), sizeof d);
            uint16_t chip;
            memcpy(&chip, buf + 12, 2);
            bool good = static_cast<uint8_t>(buf[0]) == 0xE9 && chip == ESP_CHIP_ID_ESP32S3 && d.magic_word == ESP_APP_DESC_MAGIC_WORD &&
                        strncmp(d.version, m.version, sizeof d.version) == 0 &&
                        strncmp(d.project_name, esp_app_get_description()->project_name, sizeof d.project_name) == 0;
            if (!good) { cleanup(); return fail("image doesn't match its announcement", true); }
            if (esp_ota_begin(slot, OTA_WITH_SEQUENTIAL_WRITES, &handle) != ESP_OK) { cleanup(); return fail("can't start writing"); }
            begun = true;
        }
        bool last = n == 0;
        if (fill == buf_cap || (last && fill > 0)) {
            if (!begun) { cleanup(); return fail("image too short"); }
            noctis_ota_hash_add(&hash, buf, fill);
            if (esp_ota_write(handle, buf, fill) != ESP_OK) { cleanup(); return fail("flash write"); }
            fill = 0;
        }
        int64_t nowus = esp_timer_get_time();
        if (nowus - tick >= 1000000 || last) {
            int pct = static_cast<int>(total * 100 / m.size);
            { std::lock_guard<std::mutex> l(S.mu); S.progress = pct; }
            if (progress) progress(pct, recent);
            tick = nowus;
            recent = 0;
        }
        if (last) break;
    }
    ESP_LOGI(TAG, "OTA SRAM peak usage: min_free_internal=%u B (buf_cap=%u B)",
             static_cast<unsigned>(min_free_during), static_cast<unsigned>(buf_cap));
    heap_caps_free(buf);
    http->Close();
    if (total != m.size) { if (begun) esp_ota_abort(handle); noctis_ota_hash_abort(&hash); return fail("short download", false, true); }
    if (!noctis_ota_hash_matches(&hash, m.sha256)) { if (begun) esp_ota_abort(handle); return fail("checksum differs from the announcement", true); }
    if (esp_ota_end(handle) != ESP_OK) return fail("image not valid", true);
    if (g_abort) return fail("stopped, an alarm or the night is near", false, true);
    {   // count the try BEFORE switching, so a version that keeps failing is given up on
        std::lock_guard<std::mutex> l(S.mu);
        if (strcmp(S.tries.version, m.version) != 0) { memset(&S.tries, 0, sizeof S.tries); snprintf(S.tries.version, sizeof S.tries.version, "%s", m.version); }
        S.tries.n++;
        save_tries();
    }
    if (esp_ota_set_boot_partition(slot) != ESP_OK) return fail("can't switch slots");
    ESP_LOGI(TAG, "NOCTIS %s written and verified (%u bytes): restarting into it", m.version, static_cast<unsigned>(total));
    return true;
}
