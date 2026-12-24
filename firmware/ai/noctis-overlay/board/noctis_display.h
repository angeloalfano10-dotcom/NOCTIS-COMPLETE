// NOCTIS display: runs the SleepOS UI (face, clock, alarm, sunrise) on the 4" RGB panel and
// shows what the Xiaozhi assistant is doing on the face. Uses its own LVGL display driver:
// two PSRAM frame buffers in direct mode (no tearing) and 60 fps page slides done by copying
// rows of the old and new page into the hidden buffer at every refresh.
#pragma once

#include "display/display.h"

#include <esp_lcd_panel_ops.h>
#include <esp_lcd_touch.h>
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#include <lvgl.h>

class NoctisDisplay : public Display {
public:
    explicit NoctisDisplay(esp_lcd_panel_handle_t panel);
    static void WatchBuffers(esp_lcd_panel_handle_t panel);   // call before the panel is initialised

    void SetupUI() override;
    void SetStatus(const char* status) override {}
    void ShowNotification(const char* notification, int duration_ms = 3000) override;
    void ShowNotification(const std::string& notification, int duration_ms = 3000) override;
    bool SetEmotion(const char* emotion) override;
    void SetChatMessage(const char* role, const char* content) override;
    void ClearChatMessages() override;
    void SetTheme(Theme* theme) override {}
    void UpdateStatusBar(bool update_all = false) override {}
    void SetPowerSaveMode(bool on) override {}

    lv_display_t* lv_display() const { return disp_; }
    // the touch panel, read by its own task every 10 ms so a quick tap isn't lost while LVGL is busy drawing
    void AddTouch(esp_lcd_touch_handle_t tp);

protected:
    bool Lock(int timeout_ms = 0) override;
    void Unlock() override;

private:
    lv_display_t* disp_ = nullptr;
    bool ua_skipped_ = false;
};
