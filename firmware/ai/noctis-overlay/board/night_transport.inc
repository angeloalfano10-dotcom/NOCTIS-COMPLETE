// NOCTIS merge. Use the existing short-request calendar worker, never the audio or drawing thread.
namespace bedside {
static std::string crypt(bool send, const std::string& topic, const std::string& input) {
    if (input.empty() || input.size() > 4096) return {};
    std::string raw(send ? input.size()+28 : input.size(), 0);
    auto bytes = (uint8_t*)raw.data();
    size_t n = 0;
    if (send) esp_fill_random(bytes,12);
    else if (mbedtls_base64_decode(bytes,raw.size(),&n,(const uint8_t*)input.data(),input.size()) || n < 28) return {};
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr,PSA_KEY_TYPE_AES);
    psa_set_key_bits(&attr,256);
    psa_set_key_usage_flags(&attr,PSA_KEY_USAGE_ENCRYPT | PSA_KEY_USAGE_DECRYPT);
    psa_set_key_algorithm(&attr,PSA_ALG_GCM);
    psa_key_id_t key;
    if (psa_import_key(&attr,secret,sizeof secret,&key) != PSA_SUCCESS) return {};
    std::string plain(send ? 0 : n,0);
    size_t len = 0;
    auto aad = (const uint8_t*)topic.data();
    auto status = send ?
        psa_aead_encrypt(key,PSA_ALG_GCM,bytes,12,aad,topic.size(),(const uint8_t*)input.data(),input.size(),
                         bytes+12,raw.size()-12,&len) :
        psa_aead_decrypt(key,PSA_ALG_GCM,bytes,12,aad,topic.size(),bytes+12,n-12,(uint8_t*)plain.data(),plain.size(),&len);
    psa_destroy_key(key);
    if (status != PSA_SUCCESS) return {};
    return send ? encode(bytes,len+12) : plain.substr(0,len);
}
// Answers one authenticated command and posts the reply.
static void answer(const std::string& text, const std::string& down) {
    auto req = cJSON_Parse(text.c_str());
    if (!cJSON_IsNumber(cJSON_GetObjectItem(req,"seq"))) { cJSON_Delete(req); return; }
    pending = req;
    while (pending.load()) vTaskDelay(1);
    cJSON_Delete(req);
    char* json = cJSON_PrintUnformatted(result);
    cJSON_Delete(result);
    if (!json) return;
    auto box = crypt(true,down,json);
    cJSON_free(json);
    if (!box.empty() && box.size()<4096) feed_post(std::string(NOCTIS_RELAY)+down,box.c_str());
}
// NOCTIS merge. Short bounded waits only during interaction. Release the socket
// between polls and fall back to the idle interval if the network fails.
static int64_t lastCommand;
static bool pollOK;
static bool interacting() { return lastCommand && esp_timer_get_time()-lastCommand < 60000000LL; }
static int pollGapMs() { return pollOK && interacting() ? 160 : 2000; }
static void poll() {
    if (!route[0]) return;
    std::string up = std::string(route)+"-in", down = std::string(route)+"-out";
    // Ask for everything after the last message handled, so two commands sent close together are both answered
    // (the first visit asks for the newest one).
    static std::string seen;
    std::string body;
    static uint32_t reported;
    const auto rev = alarmRevision.load();
    if (rev && rev != reported && time(nullptr) > 1735689600) {
        char msg[96];
        snprintf(msg,sizeof msg,"{\"alarmRevision\":%lu,\"wall\":%lld}",(unsigned long)rev,(long long)time(nullptr));
        auto box = crypt(true,down,msg);
        if (!box.empty() && feed_post(std::string(NOCTIS_RELAY)+down,box.c_str())) reported = rev;
    }
    const bool fast = interacting() && !seen.empty() &&
        heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT) >= 6144;
    pollOK = feed_get(std::string(NOCTIS_RELAY)+up+"/json?poll=1&since="+
        (seen.empty() ? "latest" : seen)+(fast ? "&wait=1" : ""),body)==200;
    if (!pollOK) return;
    if (body.size()>5000) { seen.clear(); return; }
    size_t pos = 0;
    for (int handled=0; pos<body.size() && handled<4;) {
        size_t nl = body.find('\n',pos);
        std::string line = body.substr(pos, nl==std::string::npos ? std::string::npos : nl-pos);
        pos = nl==std::string::npos ? body.size() : nl+1;
        auto msg = cJSON_Parse(line.c_str());
        if (!msg) continue;
        std::string id = str(msg,"id");
        double sent = cJSON_GetNumberValue(cJSON_GetObjectItemCaseSensitive(msg,"time"));
        auto text = id.empty() || id == seen ? std::string{} : crypt(false,up,str(msg,"message"));
        cJSON_Delete(msg);
        if (id.empty()) continue;
        seen = id;
        if (text.empty()) continue;
        // a command its sender gave up on long ago is not run (it would only answer an error nobody is waiting for)
        if (time(nullptr) > 1735689600 && sent > 0 && time(nullptr) - (time_t)sent > 45) continue;
        lastCommand = esp_timer_get_time();
        answer(text,down);
        handled++;
    }
}
} // namespace bedside
