// NOCTIS merge. The clock's link to our cloud: one secure connection for a whole exchange (look, answer, notices),
// kept open while the app is in use, and quick to open again.
//
// Measured 2026-12-26: a full handshake takes ~4.3 s even with the radio awake (it checks a chain of P-384
// certificates) and used to be paid for every look AND every answer. With a saved session it takes ~50 ms.

static constexpr const char* kRelayPrefix = NOCTIS_RELAY;
static bool is_relay(const std::string& url) { return url.rfind(kRelayPrefix, 0) == 0; }

// Resuming the last TLS session with the server skips the certificate checks and the key exchange. Only for our cloud's
// host, only in RAM, and a full check again at least every 12 hours. The server may refuse it: then mbedTLS does the
// full handshake by itself.
static std::mutex s_tls_session_mu;
static esp_tls_client_session_t* s_tls_session;
static int64_t s_tls_session_at;
static std::atomic<bool> s_tls_quick{false};                // the last connection was a quick one

static bool relay_host(const char* host, int len) {
    const char* at = strstr(kRelayPrefix, "://");
    if (!host || len <= 0 || !at) return false;
    at += 3;
    return strcspn(at, ":/") == static_cast<size_t>(len) && !strncmp(host, at, len);
}

extern "C" int __real_esp_tls_conn_new_sync(const char* host, int len, int port, const esp_tls_cfg_t* cfg, esp_tls_t* tls);
extern "C" int __wrap_esp_tls_conn_new_sync(const char* host, int len, int port, const esp_tls_cfg_t* cfg, esp_tls_t* tls) {
    if (!cfg || !relay_host(host, len)) return __real_esp_tls_conn_new_sync(host, len, port, cfg, tls);
    std::lock_guard<std::mutex> lock(s_tls_session_mu);
    if (s_tls_session && esp_timer_get_time() - s_tls_session_at > 12LL * 3600 * 1000000) {
        esp_tls_free_client_session(s_tls_session);
        s_tls_session = nullptr;
    }
    const bool resume = s_tls_session != nullptr;
    esp_tls_cfg_t own = *cfg;
    own.client_session = s_tls_session;
    // The full handshake is a lot of arithmetic: do it below everything else on this core, so no task that holds
    // the screen's lock is kept waiting behind it.
    const UBaseType_t prio = uxTaskPriorityGet(nullptr);
    if (!resume && prio > 1) vTaskPrioritySet(nullptr, 1);
    const int64_t t0 = esp_timer_get_time();
    const int ret = __real_esp_tls_conn_new_sync(host, len, port, &own, tls);
    if (!resume && prio > 1) vTaskPrioritySet(nullptr, prio);
    if (ret == 1) {
        if (auto* fresh = esp_tls_get_client_session(tls)) {
            if (s_tls_session) esp_tls_free_client_session(s_tls_session);
            else s_tls_session_at = esp_timer_get_time();
            s_tls_session = fresh;
        }
    } else if (s_tls_session) {                             // never let a bad session block the next try
        esp_tls_free_client_session(s_tls_session);
        s_tls_session = nullptr;
    }
    s_tls_quick = ret == 1 && resume && esp_timer_get_time() - t0 < 1500000;   // proven, not hoped for
    ESP_LOGI(TAG, "cloud link: %s in %d ms (%s)", ret == 1 ? "open" : "failed",
             static_cast<int>((esp_timer_get_time() - t0) / 1000), resume ? "saved session" : "full handshake");
    return ret;
}

// All below is guarded by s_feed_http_mu: at most one socket from here at any time.
static std::unique_ptr<Http> s_relay_http;
static bool s_relay_hold;                                   // keep it open after this request

static void relay_close_locked() {
    if (s_relay_http) {
        s_relay_http->Close();
        s_relay_http.reset();
    }
    radio_link(false);
}
static void relay_hold(bool on) {
    std::lock_guard<std::mutex> lock(s_feed_http_mu);
    s_relay_hold = on;
    if (!on) relay_close_locked();
}
static bool relay_is_open() {
    std::lock_guard<std::mutex> lock(s_feed_http_mu);
    return s_relay_http != nullptr;
}

// One request to our cloud. A kept connection may have been closed by the other side: then once more on a new one.
static int relay_request_locked(const char* method, const std::string& url, const std::string& auth, const char* content,
                                int timeout_ms, std::string& body, int64_t* utc) {
    int code = -1;
    for (int attempt = 0; attempt < 2; ++attempt) {
        const bool kept = s_relay_http != nullptr;
        radio_link(true);
        if (!kept) {
            s_relay_http = Board::GetInstance().GetNetwork()->CreateHttp(0);
            if (!s_relay_http) { radio_link(false); return -1; }
            s_relay_http->SetKeepAlive(true);
        }
        s_relay_http->SetTimeout(timeout_ms);
        if (!auth.empty()) s_relay_http->SetHeader("X-Board-Auth", auth);
        if (content) s_relay_http->SetContent(std::string(content));
        code = -1;
        if (s_relay_http->Open(method, url)) {
            auto status = s_relay_http->GetStatusCode();
            code = status ? *status : -1;
        }
        if (code > 0) {
            if (utc) *utc = noctis_clock::http_date(s_relay_http->GetResponseHeader("date").c_str());
            body = s_relay_http->ReadAll();
            break;
        }
        relay_close_locked();
        if (!kept) break;
    }
    if (!s_relay_hold) relay_close_locked();
    return code;
}
