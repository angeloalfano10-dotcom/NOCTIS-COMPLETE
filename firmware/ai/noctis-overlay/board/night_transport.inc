// NOCTIS merge. Use the existing short-request calendar worker, never the audio or drawing thread.
namespace bedside {
static std::string crypt(bool send, const std::string& topic, const std::string& input) {
    if (input.empty() || input.size() > 4096 || !secret_is_valid()) return {};
    std::string raw(send ? input.size() + 28 : input.size(), 0);
    auto bytes = (uint8_t*)raw.data();
    size_t n = 0;
    if (send) esp_fill_random(bytes, 12);
    else if (mbedtls_base64_decode(bytes, raw.size(), &n, (const uint8_t*)input.data(), input.size()) || n < 28) return {};
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_AES);
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_ENCRYPT | PSA_KEY_USAGE_DECRYPT);
    psa_set_key_algorithm(&attr, PSA_ALG_GCM);
    psa_key_id_t key;
    if (psa_import_key(&attr, secret_bytes(), 32, &key) != PSA_SUCCESS) return {};
    std::string plain(send ? 0 : n, 0);
    size_t len = 0;
    auto aad = (const uint8_t*)topic.data();
    auto status = send ?
        psa_aead_encrypt(key, PSA_ALG_GCM, bytes, 12, aad, topic.size(), (const uint8_t*)input.data(), input.size(),
                         bytes + 12, raw.size() - 12, &len) :
        psa_aead_decrypt(key, PSA_ALG_GCM, bytes, 12, aad, topic.size(), bytes + 12, n - 12, (uint8_t*)plain.data(), plain.size(), &len);
    psa_destroy_key(key);
    if (status != PSA_SUCCESS) return {};
    return send ? encode(bytes, len + 12) : plain.substr(0, len);
}

// Answers one authenticated command and posts the reply (with retries so confirmations never vanish on a TCP blip).
static void answer(const std::string& text, const std::string& down) {
    auto req = cJSON_Parse(text.c_str());
    if (!cJSON_IsNumber(cJSON_GetObjectItem(req, "seq"))) { cJSON_Delete(req); return; }
    uint32_t my_gen = 0;
    {
        std::lock_guard<std::mutex> lock(req_mu);
        my_gen = ++req_gen;
        req_done = false;
        result = nullptr;
        pending.store(req);
    }
    bool timed_out = true;
    for (int wait_i = 0; wait_i < 500; ++wait_i) {
        {
            std::lock_guard<std::mutex> lock(req_mu);
            if (req_done && my_gen == req_gen) { timed_out = false; break; }
        }
        vTaskDelay(pdMS_TO_TICKS(10));
    }
    cJSON* reply_tree = nullptr;
    {
        std::unique_lock<std::mutex> lock(req_mu);
        if (timed_out) {
            // Bump generation so tick() discards any late result instead of dereferencing freed req.
            ++req_gen;
            pending.store(nullptr);
            // Wait if tick() is actively holding req before deleting it.
            while (req_in_flight) {
                lock.unlock();
                vTaskDelay(pdMS_TO_TICKS(5));
                lock.lock();
            }
            cJSON_Delete(req);
            return;
        }
        reply_tree = result;
        result = nullptr;
        pending.store(nullptr);
    }
    cJSON_Delete(req);
    if (!reply_tree) return;
    char* json = cJSON_PrintUnformatted(reply_tree);
    cJSON_Delete(reply_tree);
    if (!json) return;
    auto box = crypt(true, down, json);
    cJSON_free(json);
    if (!box.empty() && box.size() < 4096) {
        std::string url = std::string(NOCTIS_RELAY) + down;
        for (int attempt = 0; attempt < 3; ++attempt) {
            if (feed_post(url, box.c_str())) break;
            vTaskDelay(pdMS_TO_TICKS(200 * (attempt + 1)));
        }
    }
}

// NOCTIS merge. Bounded polling keeps phone sync responsive without starving Core 0, Wi-Fi, or internal RAM.
static int64_t lastCommand;
static bool pollOK;
static bool fastPoll;
static bool interacting() { return lastCommand && esp_timer_get_time() - lastCommand < 12000000LL; }
static bool app_in_use() { return lastCommand && esp_timer_get_time() - lastCommand < 120000000LL; }
static int pollGapMs() {
    if (!pollOK) return 10000;
    // Someone has the app open: keep looking often for two minutes with short requests, so the next tap is quick too.
    // Only interacting() (12 s) may hold a request open; that costs internal RAM a conversation needs.
    if (app_in_use()) return relay_is_open() ? 1000 : 2000;
    return s_tls_quick ? 5000 : 15000;   // a look is cheap while the TLS session can be resumed
}

static void poll_once() {
    const char* rt = route_str();
    if (!rt[0] || !secret_is_valid()) return;
    std::string up = std::string(rt) + "-in", down = std::string(rt) + "-out";
    static std::string seen;
    std::string body;
    static uint32_t reported;
    static uint32_t reportedState;
    const auto rev = alarmRevision.load();
    if (rev && rev != reported && time(nullptr) > 1735689600) {
        char msg[96];
        snprintf(msg, sizeof msg, "{\"alarmRevision\":%lu,\"wall\":%lld}", (unsigned long)rev, (long long)time(nullptr));
        auto box = crypt(true, down, msg);
        if (!box.empty()) {
            std::string url = std::string(NOCTIS_RELAY) + down;
            if (feed_post(url, box.c_str()) || feed_post(url, box.c_str())) reported = rev;
        }
    }
    const auto srev = stateRevision.load();
    if (srev && srev != reportedState && time(nullptr) > 1735689600) {
        char msg[112];
        snprintf(msg, sizeof msg, "{\"stateRevision\":%lu,\"tracking\":%s,\"wall\":%lld}",
                 (unsigned long)srev, tracking.load() ? "true" : "false", (long long)time(nullptr));
        auto box = crypt(true, down, msg);
        if (!box.empty()) {
            std::string url = std::string(NOCTIS_RELAY) + down;
            if (feed_post(url, box.c_str()) || feed_post(url, box.c_str())) reportedState = srev;
        }
    }
    size_t max_blk = heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    if (max_blk < 16384 && relay_is_open()) {   // give the kept connection's memory back first
        relay_hold(false);
        max_blk = heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    }
    // EspTcp spawns a 4 KB internal receive task + PCB; require >= 16 KB contiguous block so MQTT/TLS never starves.
    if (max_blk < 16384) {
        ESP_LOGW(TAG, "sync poll skipped: largest internal block %u B (< 16384 B)", static_cast<unsigned>(max_blk));
        pollOK = false;
        fastPoll = false;
        return;
    }
    const bool can_wait = interacting() && !seen.empty() && max_blk >= 20480;
    fastPoll = can_wait;
    // feed_get() timeout is 30000 ms, matching &wait=25 (~8x lower relay request cost).
    const char* wait_q = can_wait ? "&wait=25" : "";
    pollOK = feed_get(std::string(NOCTIS_RELAY) + up + "/json?poll=1&since=" +
        (seen.empty() ? "latest" : seen) + wait_q, body) == 200;
    if (!pollOK) return;
    if (body.size() > 5000) return;
    size_t pos = 0;
    for (int handled = 0; pos < body.size() && handled < 4;) {
        size_t nl = body.find('\n', pos);
        std::string line = body.substr(pos, nl == std::string::npos ? std::string::npos : nl - pos);
        pos = nl == std::string::npos ? body.size() : nl + 1;
        auto msg = cJSON_Parse(line.c_str());
        if (!msg) continue;
        std::string id = str(msg, "id");
        double sent = cJSON_GetNumberValue(cJSON_GetObjectItemCaseSensitive(msg, "time"));
        auto text = id.empty() || id == seen ? std::string{} : crypt(false, up, str(msg, "message"));
        cJSON_Delete(msg);
        if (id.empty()) continue;
        seen = id;
        if (text.empty()) continue;
        if (time(nullptr) > 1735689600 && sent > 0 && time(nullptr) - (time_t)sent > 60) continue;
        lastCommand = esp_timer_get_time();
        answer(text, down);
        handled++;
    }
}

// One connection for everything a round sends and fetches. It stays open between rounds only while the app is in use
// and enough internal RAM is left for a conversation; events_task drops it as soon as one starts.
static void poll() {
    relay_hold(true);
    poll_once();
    relay_hold(pollOK && app_in_use() &&
               heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT) >= 16384);
}
} // namespace bedside
