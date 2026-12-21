// NOCTIS merge. Runs before the display starts and before any alarm edits.
// NVS needs room for a complete second copy of the 608-byte alarm book.
static void reclaimLegacyAlarms() {
    alarm_book_t current{};
    if (!hal_settings_load("alarm_book3", &current, sizeof current) || !current.revision) return;
    for (int i = 0; i < 8; ++i) {
        const auto& a = current.rows[i];
        if (a.used && (a.hour > 23 || a.minute > 59 || !current.links[i].id[0] ||
            !memchr(current.links[i].id, 0, sizeof current.links[i].id))) return;
    }
    nvs_handle_t h;
    if (nvs_open("sleepos", NVS_READWRITE, &h) != ESP_OK) return;
    bool changed = false;
    for (auto key : {"alarm_book2", "alarms", "alarm"}) {
        auto err = nvs_erase_key(h, key);
        if (err == ESP_OK) changed = true;
        else if (err != ESP_ERR_NVS_NOT_FOUND) ESP_LOGW("NOCTIS", "Legacy alarm cleanup: %s", esp_err_to_name(err));
    }
    if (changed) ESP_ERROR_CHECK_WITHOUT_ABORT(nvs_commit(h));
    nvs_close(h);
}

namespace bedside {
static std::atomic<uint32_t> alarmRevision{0};
static std::atomic<uint32_t> stateRevision{0};
}
