// NOCTIS over-the-air updates (see docs/OTA.md for the whole picture in plain words).
//
//  tick (LVGL timer, 1 s)  decides WHEN an update round may run (nothing at night, nothing near an alarm) and asks the
//                          main task to run it
//  round (main task)       quiets the audio like Xiaozhi's own upgrade does, fetches and verifies the signed manifest,
//                          and if allowed hands the image to Application::UpgradeFirmware -> Ota::Upgrade ->
//                          noctis_update_download(), which only accepts the image the signed manifest names
//  health                  a freshly installed image must run 3 minutes before it is marked good; a crash, a reset or
//                          a stuck UI in the first 10 minutes sends the board back to the old slot (bootloader rollback)
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <time.h>
#include <cJSON.h>

#ifdef __cplusplus
extern "C" {
#endif

// What a round was asked to do.
typedef enum { NOCTIS_UPDATE_AUTO = 0, NOCTIS_UPDATE_CHECK = 1, NOCTIS_UPDATE_INSTALL = 2 } noctis_update_mode_t;

void noctis_update_init(void);   // once at start-up, after NVS and the clock chip: rollback bookkeeping + health watch
void noctis_update_tick(time_t now, bool face_idle, bool tracking);   // LVGL timer, about once a second
// The owner asked (phone or device): "check", version-pinned "install", or "cancel". Returns false and a reason if it could not be saved.
bool noctis_update_request(const char* op, const char* version, char* why, size_t why_len);
bool noctis_update_set_auto(bool on);
void noctis_update_snapshot(cJSON* out);     // adds "fw": {...} for the phone
const char* noctis_update_version(void);     // the running firmware's version, e.g. "1.0.0"

// ---- used by the patched Xiaozhi files (application.cc, ota.cc) ----
bool noctis_update_busy(void);               // a round is running: other network tasks should wait
bool noctis_update_round_begin(noctis_update_mode_t* mode);   // main task: false = nothing to do after all
// Fetches and verifies the manifest over HTTPS. True if there is an update that may be installed now.
bool noctis_update_fetch(noctis_update_mode_t mode, char* url, size_t url_len, char* version, size_t version_len);
void noctis_update_round_end(bool installing);

#ifdef __cplusplus
}

#include <functional>
#include <string>
// Ota::Upgrade for NOCTIS: only the image of the verified manifest, only from its URL. True = written and ready to boot.
bool noctis_update_download(const std::string& url, const std::function<void(int progress, size_t speed)>& progress);
#endif
