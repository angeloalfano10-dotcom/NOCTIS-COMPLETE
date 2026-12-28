// NOCTIS bedside companion: Waveshare ESP32-S3-Touch-LCD-4B + NOCTIS hub v9.
// Hardware setup follows the Waveshare 4B board; the screen runs the SleepOS UI (NoctisDisplay)
// and this file also provides SleepOS's hardware layer (hal.h) on top of the Xiaozhi firmware.
#include "wifi_board.h"
#include "settings.h"
#include "noctis_display.h"
#include "esp_lcd_st7701.h"

#include "codecs/box_audio_codec.h"
#include "application.h"
#include "assets/lang_config.h"
#include "assets.h"
#include "button.h"
#include "mcp_server.h"
#include "system_info.h"
#include "config.h"
#include "axp2101.h"
#include "noctis_hw.h"
#include "noctis_update.h"

#include <esp_heap_caps.h>
#include <freertos/idf_additions.h>
#include <esp_log.h>
#include <esp_timer.h>
#include <esp_wifi.h>
#include <esp_lcd_panel_vendor.h>
#include <esp_lcd_panel_io.h>
#include <esp_lcd_panel_ops.h>
#include <esp_lcd_panel_io_additions.h>
#include <esp_lcd_touch_gt911.h>
#include <esp_lvgl_port.h>
#include <driver/gpio.h>
#include <driver/ledc.h>
#include <driver/i2c_master.h>
#include <soc/rtc_cntl_reg.h>
#include <soc/usb_serial_jtag_reg.h>
#include <nvs.h>
#include <esp_system.h>
#include <sys/time.h>
#include "esp_io_expander_tca9554.h"
#include "wifi_manager.h"
#include "ssid_manager.h"

// NOCTIS: where the bridge, the offhours app and this board meet: the NOCTIS bridge on Cloudflare (cloud/ in the repo),
// which answers the same requests ntfy.sh did. Uses HTTPS so feed metadata and commands are transport-encrypted,
// in addition to AES-256-GCM payload encryption using the per-board secret.
#ifndef NOCTIS_RELAY
#define NOCTIS_RELAY "https://noctis-bridge.noctis-bridge.workers.dev/"
#endif
#ifndef NOCTIS_GEOIP_URL
#define NOCTIS_GEOIP_URL "https://ipwho.is/?fields=success,city,latitude,longitude,timezone"
#endif
#ifndef NOCTIS_WEATHER_BASE_URL
#define NOCTIS_WEATHER_BASE_URL "https://api.open-meteo.com/v1/forecast"
#endif
#ifndef NOCTIS_WEATHER_API_KEY
#define NOCTIS_WEATHER_API_KEY ""
#endif

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <mutex>
#include <esp_tls.h>
#include <http.h>
#include <memory>
#include <psa/crypto.h>
#include <cJSON.h>
#include <lwip/sockets.h>

extern "C" {
#include "hal.h"
#include "noctis.h"
#include "ui.h"
#include "nx_os.h"
#include "nx_bridge.h"
}

#define TAG "Noctis"

// Fleet OTA marker verified by cloud/src/fleet.js inspectImage() so cloud/CI builds can be pushed wirelessly.
extern "C" __attribute__((used)) const char NOCTIS_FLEET_MARKER[] = "NOCTIS-FLEET-S3-4B-NVS-V1";

extern "C" void noctis_feeds_start(void);   // weather and calendar for the clock pages (end of file)

class Pmic : public Axp2101 {
public:
    Pmic(i2c_master_bus_handle_t i2c_bus, uint8_t addr) : Axp2101(i2c_bus, addr) {
        WriteReg(0x22, 0b110); // PWRON > OFFLEVEL as POWEROFF Source enable
        WriteReg(0x27, 0x10);  // hold 4s to power off
        WriteReg(0x80, 0x01);  // all DCs off but DC1
        WriteReg(0x90, 0x00);  // all LDOs off
        WriteReg(0x91, 0x00);
        WriteReg(0x82, (3300 - 1500) / 100);   // DC1 3.3 V
        WriteReg(0x92, (3300 - 500) / 100);    // ALDO1 3.3 V
        WriteReg(0x90, 0x01);  // ALDO1 on (microphones)
        // Only enable 4.1 V battery charging when a battery is actually detected (status reg 0x00 bit 3).
        uint8_t st0 = ReadReg(0x00);
        if (st0 & 0x08) {
            WriteReg(0x64, 0x02);  // charge to 4.1 V
            WriteReg(0x61, 0x02);  // precharge 50 mA
            WriteReg(0x62, 0x08);  // charge 200 mA
            WriteReg(0x63, 0x01);  // termination 25 mA
            ESP_LOGI("Noctis", "PMIC: battery detected (st0=0x%02X), 4.1 V charging enabled", st0);
        } else {
            WriteReg(0x62, 0x00);  // disable charge current when no battery is present
            ESP_LOGI("Noctis", "PMIC: no battery detected (st0=0x%02X), charging left disabled", st0);
        }
    }
};

static const st7701_lcd_init_cmd_t lcd_init_cmds[] = {
    {0x11, (uint8_t[]){0x00}, 0, 120},
    {0xFF, (uint8_t[]){0x77, 0x01, 0x00, 0x00, 0x10}, 5, 0},
    {0xC0, (uint8_t[]){0x3B, 0x00}, 2, 0},
    {0xC1, (uint8_t[]){0x0D, 0x02}, 2, 0},
    {0xC2, (uint8_t[]){0x21, 0x08}, 2, 0},
    {0xCD, (uint8_t[]){0x08}, 1, 0},
    {0xB0, (uint8_t[]){0x00, 0x11, 0x18, 0x0E, 0x11, 0x06, 0x07, 0x08, 0x07, 0x22, 0x04, 0x12, 0x0F, 0xAA, 0x31, 0x18}, 16, 0},
    {0xB1, (uint8_t[]){0x00, 0x11, 0x19, 0x0E, 0x12, 0x07, 0x08, 0x08, 0x08, 0x22, 0x04, 0x11, 0x11, 0xA9, 0x32, 0x18}, 16, 0},
    {0xFF, (uint8_t[]){0x77, 0x01, 0x00, 0x00, 0x11}, 5, 0},
    {0xB0, (uint8_t[]){0x60}, 1, 0},
    {0xB1, (uint8_t[]){0x30}, 1, 0},
    {0xB2, (uint8_t[]){0x87}, 1, 0},
    {0xB3, (uint8_t[]){0x80}, 1, 0},
    {0xB5, (uint8_t[]){0x49}, 1, 0},
    {0xB7, (uint8_t[]){0x85}, 1, 0},
    {0xB8, (uint8_t[]){0x21}, 1, 0},
    {0xC1, (uint8_t[]){0x78}, 1, 0},
    {0xC2, (uint8_t[]){0x78}, 1, 20},
    {0xE0, (uint8_t[]){0x00, 0x1B, 0x02}, 3, 0},
    {0xE1, (uint8_t[]){0x08, 0xA0, 0x00, 0x00, 0x07, 0xA0, 0x00, 0x00, 0x00, 0x44, 0x44}, 11, 0},
    {0xE2, (uint8_t[]){0x11, 0x11, 0x44, 0x44, 0xED, 0xA0, 0x00, 0x00, 0xEC, 0xA0, 0x00, 0x00}, 12, 0},
    {0xE3, (uint8_t[]){0x00, 0x00, 0x11, 0x11}, 4, 0},
    {0xE4, (uint8_t[]){0x44, 0x44}, 2, 0},
    {0xE5, (uint8_t[]){0x0A, 0xE9, 0xD8, 0xA0, 0x0C, 0xEB, 0xD8, 0xA0, 0x0E, 0xED, 0xD8, 0xA0, 0x10, 0xEF, 0xD8, 0xA0}, 16, 0},
    {0xE6, (uint8_t[]){0x00, 0x00, 0x11, 0x11}, 4, 0},
    {0xE7, (uint8_t[]){0x44, 0x44}, 2, 0},
    {0xE8, (uint8_t[]){0x09, 0xE8, 0xD8, 0xA0, 0x0B, 0xEA, 0xD8, 0xA0, 0x0D, 0xEC, 0xD8, 0xA0, 0x0F, 0xEE, 0xD8, 0xA0}, 16, 0},
    {0xEB, (uint8_t[]){0x02, 0x00, 0xE4, 0xE4, 0x88, 0x00, 0x40}, 7, 0},
    {0xEC, (uint8_t[]){0x3C, 0x00}, 2, 0},
    {0xED, (uint8_t[]){0xAB, 0x89, 0x76, 0x54, 0x02, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x20, 0x45, 0x67, 0x98, 0xBA}, 16, 0},
    {0xFF, (uint8_t[]){0x77, 0x01, 0x00, 0x00, 0x00}, 5, 0},
    {0x36, (uint8_t[]){0x00}, 1, 0},
    {0x3A, (uint8_t[]){0x66}, 1, 0},
    {0x21, (uint8_t[]){0x00}, 0, 120},
    {0x29, (uint8_t[]){0x00}, 0, 0},
};

/* ---------------------------------------------------------------- clock chip (PCF85063) */

static esp_io_expander_handle_t s_ioexp;   // for board_lcd_reinit
static esp_lcd_panel_handle_t s_panel = nullptr;   // for Display OFF (0x28) in Dark sleep

// Send the panel its setup again (optionally after a hardware reset), while the picture keeps streaming.
// For the "screen lit but blank" fault: if the picture comes back, the panel had lost its settings.
extern "C" int board_lcd_reinit(bool hw_reset) {
    if (!s_ioexp) return -1;
    if (hw_reset) {
        esp_io_expander_set_level(s_ioexp, IO_EXPANDER_PIN_NUM_5, 0);
        vTaskDelay(pdMS_TO_TICKS(10));
        esp_io_expander_set_level(s_ioexp, IO_EXPANDER_PIN_NUM_5, 1);
        vTaskDelay(pdMS_TO_TICKS(120));
    }
    spi_line_config_t line_config = {
        .cs_io_type = IO_TYPE_EXPANDER, .cs_expander_pin = BSP_LCD_IO_SPI_CS,
        .scl_io_type = IO_TYPE_EXPANDER, .scl_expander_pin = BSP_LCD_IO_SPI_SCL,
        .sda_io_type = IO_TYPE_EXPANDER, .sda_expander_pin = BSP_LCD_IO_SPI_SDA,
        .io_expander = s_ioexp,
    };
    esp_lcd_panel_io_3wire_spi_config_t io_config = ST7701_PANEL_IO_3WIRE_SPI_CONFIG(line_config, 0);
    esp_lcd_panel_io_handle_t io = nullptr;
    if (esp_lcd_new_panel_io_3wire_spi(&io_config, &io) != ESP_OK) return -2;
    int n = 0;
    for (const auto& c : lcd_init_cmds) {
        if (esp_lcd_panel_io_tx_param(io, c.cmd, c.data, c.data_bytes) == ESP_OK) n++;
        if (c.delay_ms) vTaskDelay(pdMS_TO_TICKS(c.delay_ms));
    }
    esp_lcd_panel_io_del(io);
    ESP_LOGW("LCD", "panel setup sent again%s: %d of %d commands", hw_reset ? " after reset" : "", n,
             static_cast<int>(sizeof lcd_init_cmds / sizeof lcd_init_cmds[0]));
    return n;
}
static i2c_master_dev_handle_t s_rtc;
static i2c_master_bus_handle_t s_i2c;   // the board bus, for the test pages

static uint8_t bcd2bin(uint8_t v) { return (v >> 4) * 10 + (v & 0x0F); }
static uint8_t bin2bcd(int v) { return static_cast<uint8_t>(((v / 10) << 4) | (v % 10)); }

// The firmware keeps local time as its system time (that's how the Xiaozhi server sends it),
// so the chip holds local time too.
static bool rtc_read(struct tm* t) {
    uint8_t reg = 0x04, d[7];
    if (!s_rtc || i2c_master_transmit_receive(s_rtc, &reg, 1, d, 7, 100) != ESP_OK) return false;
    if (d[0] & 0x80) return false;                       // oscillator stopped: time not valid
    *t = {};
    t->tm_sec = bcd2bin(d[0] & 0x7F);
    t->tm_min = bcd2bin(d[1] & 0x7F);
    t->tm_hour = bcd2bin(d[2] & 0x3F);
    t->tm_mday = bcd2bin(d[3] & 0x3F);
    t->tm_mon = bcd2bin(d[5] & 0x1F) - 1;
    t->tm_year = bcd2bin(d[6]) + 100;
    t->tm_isdst = -1;                                    // let POSIX TZ/DST rules determine daylight saving
    // Reject invalid BCD and impossible dates instead of normalising them into a false time.
    for (int i : {0, 1, 2, 3, 5, 6}) if ((d[i] & 15) > 9) return false;
    struct tm check = *t;
    return t->tm_year >= 125 && t->tm_year <= 199 && mktime(&check) != (time_t)-1 &&
           check.tm_mon == t->tm_mon && check.tm_mday == t->tm_mday && check.tm_hour == t->tm_hour &&
           check.tm_min == t->tm_min && check.tm_sec == t->tm_sec;
}

static void rtc_write(const struct tm* t) {
    if (!s_rtc) return;
    uint8_t d[8] = {0x04, bin2bcd(t->tm_sec), bin2bcd(t->tm_min), bin2bcd(t->tm_hour), bin2bcd(t->tm_mday),
                    static_cast<uint8_t>(t->tm_wday), bin2bcd(t->tm_mon + 1), bin2bcd(t->tm_year - 100)};
    i2c_master_transmit(s_rtc, d, sizeof d, 100);
}

/* ---------------------------------------------------------------- hub motor */
// Hub v10: a PCA9536 at HUB_MOTOR_EXP_ADDR switches the motor from its IO0, leaving IO19/IO20 to the back USB-C.
// Hub v9: the motor transistor hangs straight off IO19 (needs gpio_reset_pin to detach from USB PHY).
static esp_timer_handle_t s_motor_timer;
static std::mutex s_motor_mu;
static i2c_master_dev_handle_t s_motor_exp;   // set only when PCA9536 init fully succeeded
static bool s_motor_gpio_ready;

static bool motor_init_v10(void) {
    std::lock_guard<std::mutex> lock(s_motor_mu);
    if (s_motor_exp) return true;
    if (!s_i2c || i2c_master_probe(s_i2c, HUB_MOTOR_EXP_ADDR, 80) != ESP_OK) return false;
    i2c_device_config_t cfg = {};
    cfg.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    cfg.device_address = HUB_MOTOR_EXP_ADDR;
    cfg.scl_speed_hz = 100000;   // 100 kHz is reliable over hub cables/connectors
    i2c_master_dev_handle_t dev = nullptr;
    if (i2c_master_bus_add_device(s_i2c, &cfg, &dev) != ESP_OK) {
        return false;
    }
    uint8_t out[2] = {0x01, 0xFE};   // IO0 low before making it an output
    uint8_t pol[2] = {0x02, 0x00};   // normal polarity
    uint8_t dir[2] = {0x03, 0xFE};   // IO0 output, IO1-3 inputs
    if (i2c_master_transmit(dev, out, 2, 80) != ESP_OK ||
        i2c_master_transmit(dev, pol, 2, 80) != ESP_OK ||
        i2c_master_transmit(dev, dir, 2, 80) != ESP_OK) {
        ESP_LOGW(TAG, "hub v10 PCA9536 setup failed; will retry on next pulse");
        i2c_master_bus_rm_device(dev);
        return false;
    }
    s_motor_exp = dev;
    ESP_LOGI(TAG, "hub v10 motor ready (PCA9536 @ 0x%02x)", HUB_MOTOR_EXP_ADDR);
    return true;
}

static void motor_set(bool on) {
    std::lock_guard<std::mutex> lock(s_motor_mu);
    if (s_motor_exp) {
        uint8_t d[2] = {0x01, static_cast<uint8_t>(on ? 0xFF : 0xFE)};   // output port, bit 0 = IO0 = motor
        esp_err_t err = i2c_master_transmit(s_motor_exp, d, sizeof d, 80);
        if (err != ESP_OK) {
            ESP_LOGW(TAG, "hub v10 motor write (%s) failed: %s", on ? "on" : "off", esp_err_to_name(err));
        }
    } else if (s_motor_gpio_ready) {
        gpio_set_level(HUB_MOTOR_GPIO, on ? 1 : 0);
    }
}

static void motor_off(void*) { motor_set(false); }

/* ---------------------------------------------------------------- board */
/* ---------------------------------------------------------------- loud sounds */
// The microphone data on its way to the wake word engine also gives NOCTIS a sense of sudden loud sounds (a clap, a
// door): a peak well above the room's usual level. Only noted here (audio task); the display picks it up.
static std::atomic<bool> s_noise{false};
// NOCTIS merge: diagnostic indication from decoded speaker PCM, never microphone data.
static std::atomic<int> check_wake_output{-1};

#include "noctis_clock.h"
#include "noctis_update.h"
#include "alarm_storage.inc"
static void noctis_night_sampler_start(void);
#include "night_sync.inc"
extern "C" bool bedside_pending(void) { return bedside::pending.load() != nullptr; }
extern "C" bool bedside_active(void) { return bedside::tracking.load(); }
extern "C" bool bedside_session(bool on) {
    bool ok = bedside::session(on);
    if (on && ok) noctis_night_sampler_start();
    return ok;
}
extern "C" bool bedside_room_summary(int* observed, int* total, int* quiet) {
    return bedside::room_summary(time(nullptr), observed, total, quiet);
}
static std::mutex s_tz_mu;
static void boots_flush_if_dirty(void);

extern "C" void bedside_tick(time_t now, bool editable) {
    boots_flush_if_dirty();
    bedside::tick(now, editable);
}

class NoctisAudioCodec : public BoxAudioCodec {
public:
    using BoxAudioCodec::BoxAudioCodec;
    void Start() override {
        BoxAudioCodec::Start();
        // NOCTIS merge: the shared codec substitutes 10 for zero. Respect an
        // explicit saved mute without writing flash. Wake volume is separate.
        if (Settings("audio", false).GetInt("output_volume", -1) == 0) SetTemporaryVolume(0);
    }
    void EnableInput(bool enable) override {
        // Keep the microphone awake while local sleep tracking is active, even if Wi-Fi drops
        // or wake word is disabled and AudioService tries to power-down idle input.
        if (!enable && bedside::tracking.load(std::memory_order_relaxed)) return;
        BoxAudioCodec::EnableInput(enable);
    }
    bool InputData(std::vector<int16_t>& data) override {
        bool ok = BoxAudioCodec::InputData(data);
        if (!ok || data.empty()) return ok;
        last_input_us_.store(esp_timer_get_time(), std::memory_order_relaxed);
        int ch = input_channels() > 0 ? input_channels() : 1, peak = 0;
        for (size_t i = 0; i < data.size(); i += ch) {      // the microphone channel only (not the speaker reference)
            int v = data[i] < 0 ? -data[i] : data[i];
            if (v > peak) peak = v;
        }
        // the room's usual level, followed slowly (avoid integer truncation stall when |delta| < 64)
        int delta = peak - background_;
        int step = delta / 64;
        if (step == 0 && delta != 0) step = delta > 0 ? 1 : -1;
        background_ += step;
        if (background_ < 0) background_ = 0;
        int64_t now = esp_timer_get_time();
        uint32_t now_ms = static_cast<uint32_t>(now / 1000);
        bool own_output = noctis_night::own_speaker_active(now_ms, quiet_until_ms_.load(std::memory_order_relaxed));
        if (!own_output) bedside::sample(peak);
        if (peak > 18000 && peak > background_ * 5 && now - last_ > 4000000 && !own_output) { last_ = now; s_noise = true; }
        return ok;
    }
    void OutputData(std::vector<int16_t>& data) override {   // its own sounds (chimes, the voice) aren't noises
        // Ignore audible output, not empty/silent buffers. Input and output
        // can run in different audio tasks; publish a 32-bit atomic deadline.
        for (auto v : data) if (v > 150 || v < -150) {
            uint32_t now_ms = static_cast<uint32_t>(esp_timer_get_time() / 1000);
            quiet_until_ms_.store(now_ms + 1500u, std::memory_order_relaxed);
            if (check_wake_output.load() >= 0) {
                int tone = check_wake_output.exchange(-1);
                if (tone >= 0) ESP_LOGI(TAG, "Wake output: tone %d decoded", tone);
            }
            break;
        }
        BoxAudioCodec::OutputData(data);
    }
    void SampleRoomIfIdle() {
        if (!bedside::tracking.load(std::memory_order_relaxed)) return;
        if (Application::GetInstance().GetDeviceState() != kDeviceStateIdle) return;
        int64_t now_us = esp_timer_get_time();
        if (now_us - last_input_us_.load(std::memory_order_relaxed) < 700000) return;
        if (!input_enabled()) EnableInput(true);
        int ch = input_channels() > 0 ? input_channels() : 1;
        std::vector<int16_t> buf(160 * ch);
        InputData(buf);
    }
private:
    int background_ = 800;
    int64_t last_ = 0;
    std::atomic<uint32_t> quiet_until_ms_{0};
    std::atomic<int64_t> last_input_us_{0};
};

static NoctisAudioCodec* s_audio_codec = nullptr;
static std::atomic<bool> s_night_sampler_running{false};

static void noctis_night_sampler_task(void*) {
    while (bedside::tracking.load(std::memory_order_relaxed)) {
        if (s_audio_codec) s_audio_codec->SampleRoomIfIdle();
        vTaskDelay(pdMS_TO_TICKS(250));
    }
    s_night_sampler_running.store(false, std::memory_order_release);
    vTaskDeleteWithCaps(nullptr);
}

static void noctis_night_sampler_start(void) {
    if (s_night_sampler_running.exchange(true, std::memory_order_acq_rel)) return;
    if (xTaskCreatePinnedToCoreWithCaps(noctis_night_sampler_task, "night_mic", 3072, nullptr, 1,
                                        nullptr, 0, MALLOC_CAP_SPIRAM) != pdPASS) {
        s_night_sampler_running.store(false, std::memory_order_release);
    }
}

extern "C" bool noctis_take_noise(void) { return s_noise.exchange(false); }

// Match Waveshare's 4B backlight frequency and polarity. NX already animates
// each frame. A second 5 ms/step fade lagged behind drags and quick reversals.
// NOCTIS merge: lifetime is the board's. Avoid repeatedly taking the
// global C++ static initialization lock on the brightness and status paths.
class NoctisBacklight;
static NoctisBacklight* ui_light;
static WifiManager* ui_wifi;
class NoctisBacklight final : public PwmBacklight {
public:
    NoctisBacklight() : PwmBacklight(DISPLAY_BACKLIGHT_PIN, DISPLAY_BACKLIGHT_OUTPUT_INVERT, 5000) {}
    void ApplyFrame(uint8_t level) {
        if (esp_timer_is_active(transition_timer_)) esp_timer_stop(transition_timer_);
        // NOCTIS merge: the initial PWM duty is already zero. Do not detach
        // and reconnect the active-low pin just to request darkness again.
        if (!level && !brightness_) return;
        target_brightness_ = brightness_ = level > 100 ? 100 : level;
        if (brightness_ == 0) {
            if (!off_) {
                SetBrightnessImpl(0);
                ledc_stop(LEDC_LOW_SPEED_MODE, LEDC_CHANNEL_0, DISPLAY_BACKLIGHT_OUTPUT_INVERT ? 0 : 1);
                // Detach PWM and hard-drive the pin to the fully-OFF level (active-low backlight => HIGH).
                // (panel_io is deleted by auto_del_panel_io=1 after init, so do not call disp_on_off.)
                gpio_reset_pin(DISPLAY_BACKLIGHT_PIN);
                gpio_set_direction(DISPLAY_BACKLIGHT_PIN, GPIO_MODE_OUTPUT);
                gpio_set_level(DISPLAY_BACKLIGHT_PIN, DISPLAY_BACKLIGHT_OUTPUT_INVERT ? 1 : 0);   // dimmest level (active-low backlight)
                off_ = true;
            }
        } else {
            if (off_) {
                const ledc_channel_config_t ch = {
                    .gpio_num = DISPLAY_BACKLIGHT_PIN, .speed_mode = LEDC_LOW_SPEED_MODE, .channel = LEDC_CHANNEL_0,
                    .intr_type = LEDC_INTR_DISABLE, .timer_sel = LEDC_TIMER_0, .duty = 0, .hpoint = 0,
                    .flags = {.output_invert = DISPLAY_BACKLIGHT_OUTPUT_INVERT},
                };
                ledc_channel_config(&ch);
                off_ = false;
            }
            SetBrightnessImpl(brightness_);
        }
    }
private:
    bool off_ = false;
};

// The Wi-Fi radio's sleep. Xiaozhi's idle level (MAX_MODEM, listen interval 10) hears the router once a second, so every
// answer from the network waited up to 1 s. That level is for batteries and this clock runs from the wall: idle uses
// MIN_MODEM, and a request to our cloud keeps the radio awake.
static std::mutex s_radio_mu;
static PowerSaveLevel s_radio_want = PowerSaveLevel::LOW_POWER;
static bool s_radio_link;
static void radio_apply_locked() {
    WifiManager::GetInstance().SetPowerSaveLevel(
        s_radio_link || s_radio_want == PowerSaveLevel::PERFORMANCE ? WifiPowerSaveLevel::PERFORMANCE : WifiPowerSaveLevel::BALANCED);
}
static void radio_link(bool on) {
    std::lock_guard<std::mutex> lock(s_radio_mu);
    if (s_radio_link == on) return;
    s_radio_link = on;
    radio_apply_locked();
}

class NoctisBoard : public WifiBoard {
private:
    i2c_master_bus_handle_t i2c_bus_;
    Pmic* pmic_ = nullptr;
    Button boot_button_;
    NoctisDisplay* display_ = nullptr;
    esp_io_expander_handle_t io_expander_ = nullptr;

    void InitializeI2c() {
        ESP_LOGI(TAG, "%s", NOCTIS_FLEET_MARKER);
        i2c_master_bus_config_t cfg = {
            .i2c_port = I2C_NUM_0,
            .sda_io_num = AUDIO_CODEC_I2C_SDA_PIN,
            .scl_io_num = AUDIO_CODEC_I2C_SCL_PIN,
            .clk_source = I2C_CLK_SRC_DEFAULT,
            .glitch_ignore_cnt = 7,
            .trans_queue_depth = 0,
            .flags = {.enable_internal_pullup = 1},
        };
        ESP_ERROR_CHECK(i2c_new_master_bus(&cfg, &i2c_bus_));
        s_i2c = i2c_bus_;
    }

    void InitializeTca9554() {
        esp_err_t err = esp_io_expander_new_i2c_tca9554(i2c_bus_, I2C_ADDRESS, &io_expander_);
        if (err != ESP_OK || !io_expander_) {
            ESP_LOGE(TAG, "TCA9554 init failed (%s); speaker amp and panel reset unavailable", esp_err_to_name(err));
            s_ioexp = io_expander_ = nullptr;
            return;
        }
        s_ioexp = io_expander_;
        err = esp_io_expander_set_dir(io_expander_, IO_EXPANDER_PIN_NUM_3 | IO_EXPANDER_PIN_NUM_5 | IO_EXPANDER_PIN_NUM_6, IO_EXPANDER_OUTPUT);
        if (err != ESP_OK) ESP_LOGE(TAG, "TCA9554 set_dir failed: %s", esp_err_to_name(err));
        err = esp_io_expander_set_level(io_expander_, IO_EXPANDER_PIN_NUM_3, 1);   // speaker amp on
        if (err != ESP_OK) ESP_LOGE(TAG, "TCA9554 amp enable failed: %s", esp_err_to_name(err));
        err = esp_io_expander_set_level(io_expander_, IO_EXPANDER_PIN_NUM_6, 0);
        if (err != ESP_OK) ESP_LOGW(TAG, "TCA9554 EXIO6 low failed: %s", esp_err_to_name(err));
        vTaskDelay(pdMS_TO_TICKS(200));
        err = esp_io_expander_set_level(io_expander_, IO_EXPANDER_PIN_NUM_5, 0);   // panel reset
        if (err != ESP_OK) ESP_LOGE(TAG, "TCA9554 panel reset assert failed: %s", esp_err_to_name(err));
        vTaskDelay(pdMS_TO_TICKS(200));
        err = esp_io_expander_set_level(io_expander_, IO_EXPANDER_PIN_NUM_5, 1);
        if (err != ESP_OK) ESP_LOGE(TAG, "TCA9554 panel reset release failed: %s", esp_err_to_name(err));
        vTaskDelay(pdMS_TO_TICKS(200));
        err = esp_io_expander_set_dir(io_expander_, IO_EXPANDER_PIN_NUM_4 | IO_EXPANDER_PIN_NUM_6, IO_EXPANDER_INPUT);
        if (err != ESP_OK) ESP_LOGW(TAG, "TCA9554 input dir restore failed: %s", esp_err_to_name(err));
    }

    void InitializeClock() {
        i2c_device_config_t dev = {
            .dev_addr_length = I2C_ADDR_BIT_LEN_7,
            .device_address = RTC_I2C_ADDR,
            .scl_speed_hz = 400000,
        };
        if (i2c_master_bus_add_device(i2c_bus_, &dev, &s_rtc) != ESP_OK) s_rtc = nullptr;
        struct tm t;
        if (rtc_read(&t)) {
            struct timeval tv = {.tv_sec = mktime(&t), .tv_usec = 0};
            settimeofday(&tv, nullptr);
            ESP_LOGI(TAG, "clock from RTC: %02d:%02d %d/%d/%d", t.tm_hour, t.tm_min, t.tm_mday, t.tm_mon + 1, t.tm_year + 1900);
        }
    }

    void InitializePanel() {
        esp_lcd_panel_io_handle_t panel_io = nullptr;
        spi_line_config_t line_config = {
            .cs_io_type = IO_TYPE_EXPANDER,
            .cs_expander_pin = BSP_LCD_IO_SPI_CS,
            .scl_io_type = IO_TYPE_EXPANDER,
            .scl_expander_pin = BSP_LCD_IO_SPI_SCL,
            .sda_io_type = IO_TYPE_EXPANDER,
            .sda_expander_pin = BSP_LCD_IO_SPI_SDA,
            .io_expander = io_expander_,
        };
        esp_lcd_panel_io_3wire_spi_config_t io_config = ST7701_PANEL_IO_3WIRE_SPI_CONFIG(line_config, 0);
        ESP_ERROR_CHECK(esp_lcd_new_panel_io_3wire_spi(&io_config, &panel_io));
        esp_lcd_rgb_panel_config_t rgb_config = {
            .clk_src = LCD_CLK_SRC_DEFAULT,
            .timings = {
                .pclk_hz = DISPLAY_PCLK_HZ,    // see config.h (14.5 MHz = 54.7 Hz, 717 us per 20-row bounce buffer)
                .h_res = DISPLAY_WIDTH,
                .v_res = DISPLAY_HEIGHT,
                .hsync_pulse_width = 10,
                .hsync_back_porch = 10,
                .hsync_front_porch = 20,
                .vsync_pulse_width = 10,
                .vsync_back_porch = 10,
                .vsync_front_porch = 10,
                .flags = {.pclk_active_neg = true},
            },
            .data_width = 16,
            .in_color_format = LCD_COLOR_FMT_RGB565,
            .out_color_format = LCD_COLOR_FMT_RGB565,
            .num_fbs = 0,                         // no driver frame buffer: NoctisDisplay fills the rows itself (60 fps slides)
            .bounce_buffer_size_px = 480 * 20,
            .dma_burst_size = 64,
            .hsync_gpio_num = BSP_LCD_HSYNC,
            .vsync_gpio_num = BSP_LCD_VSYNC,
            .de_gpio_num = BSP_LCD_DE,
            .pclk_gpio_num = BSP_LCD_PCLK,
            .disp_gpio_num = BSP_LCD_DISP,
            .data_gpio_nums = {
                BSP_LCD_DATA0, BSP_LCD_DATA1, BSP_LCD_DATA2, BSP_LCD_DATA3,
                BSP_LCD_DATA4, BSP_LCD_DATA5, BSP_LCD_DATA6, BSP_LCD_DATA7,
                BSP_LCD_DATA8, BSP_LCD_DATA9, BSP_LCD_DATA10, BSP_LCD_DATA11,
                BSP_LCD_DATA12, BSP_LCD_DATA13, BSP_LCD_DATA14, BSP_LCD_DATA15},
            .flags = {.no_fb = 1},
        };
        st7701_vendor_config_t vendor_config = {
            .init_cmds = lcd_init_cmds,
            .init_cmds_size = sizeof(lcd_init_cmds) / sizeof(lcd_init_cmds[0]),
            .rgb_config = &rgb_config,
            .flags = {.mirror_by_cmd = 0, .auto_del_panel_io = 1},
        };
        esp_lcd_panel_dev_config_t panel_config = {};
        panel_config.rgb_ele_order = LCD_RGB_ELEMENT_ORDER_RGB;
        panel_config.bits_per_pixel = 18;
        panel_config.reset_gpio_num = GPIO_NUM_NC;
        panel_config.vendor_config = &vendor_config;
        esp_lcd_panel_handle_t panel = nullptr;
        ESP_ERROR_CHECK(esp_lcd_new_panel_st7701(panel_io, &panel_config, &panel));
        NoctisDisplay::WatchBuffers(panel);   // NOCTIS merge: before the panel starts sending
        ESP_ERROR_CHECK(esp_lcd_panel_init(panel));
        s_panel = panel;
        display_ = new NoctisDisplay(panel);
    }

    void InitializeTouch() {
        esp_lcd_touch_handle_t tp;
        esp_lcd_touch_config_t tp_cfg = {};
        tp_cfg.x_max = DISPLAY_WIDTH - 1;
        tp_cfg.y_max = DISPLAY_HEIGHT - 1;
        tp_cfg.rst_gpio_num = GPIO_NUM_NC;
        tp_cfg.int_gpio_num = GPIO_NUM_NC;
        esp_lcd_panel_io_handle_t tp_io = nullptr;
        esp_lcd_panel_io_i2c_config_t tp_io_config = {};
        tp_io_config.dev_addr = ESP_LCD_TOUCH_IO_I2C_GT911_ADDRESS;
        tp_io_config.control_phase_bytes = 1;
        tp_io_config.dc_bit_offset = 0;
        tp_io_config.lcd_cmd_bits = 16;
        tp_io_config.flags.disable_control_phase = 1;
        tp_io_config.scl_speed_hz = 400 * 1000;
        ESP_ERROR_CHECK(esp_lcd_new_panel_io_i2c(i2c_bus_, &tp_io_config, &tp_io));
        ESP_ERROR_CHECK(esp_lcd_touch_new_i2c_gt911(tp_io, &tp_cfg, &tp));
        display_->AddTouch(tp);   // not lvgl_port_add_touch: that reads only between LVGL's frames and lost quick taps
    }

    void InitializeButtons() {
        boot_button_.OnClick([this]() {
            auto& app = Application::GetInstance();
            if (app.GetDeviceState() == kDeviceStateStarting) {
                EnterWifiConfigMode();
                return;
            }
            app.ToggleChatState();
        });
    }

    // things the assistant can do on NOCTIS
    void InitializeTools() {
        auto& mcp = McpServer::GetInstance();
        mcp.AddTool("self.system.reconfigure_wifi",
            "End this conversation and enter Wi-Fi setup mode.\n"
            "**CAUTION** You must ask the user to confirm this action.",
            PropertyList(), [this](const PropertyList&) -> ReturnValue {
                EnterWifiConfigMode();
                return true;
            });
        mcp.AddTool("self.noctis.get_preferences",
            "Get the owner's NOCTIS settings: the personality (Warm, Calm or Professional) with how to "
            "speak in it, the chosen voice, the current local date and time (now) and whether Google "
            "Calendar is linked. Call this at the start of every conversation and "
            "follow how_to_speak. If voice_pending is true, switch the agent to that voice with "
            "noctis.apply_voice, then call self.noctis.voice_applied. last_conversation is the end of the "
            "previous conversation: carry on from it when the user refers to it.",
            PropertyList(), [](const PropertyList&) -> ReturnValue {
                lvgl_port_lock(0);
                noctis_style_t st = noctis_style();
                int v = noctis_voice();
                cJSON* j = cJSON_CreateObject();
                cJSON_AddStringToObject(j, "personality", noctis_style_name(st));
                cJSON_AddStringToObject(j, "how_to_speak", noctis_style_guide(st));
                cJSON_AddStringToObject(j, "voice", noctis_voice_name(v));
                cJSON_AddBoolToObject(j, "voice_pending", noctis_voice_pending());
                time_t now = time(nullptr);                     // the board keeps local time as its clock
                struct tm tm;
                {
                    std::lock_guard<std::mutex> tz_lock(s_tz_mu);
                    localtime_r(&now, &tm);
                }
                if (tm.tm_year >= 125) {
                    char b[48];
                    strftime(b, sizeof b, "%A %d %B %Y, %H:%M", &tm);
                    cJSON_AddStringToObject(j, "now", b);
                }
                char u[8];
                int cal = hal_calendar_link(u, sizeof u);
                cJSON_AddStringToObject(j, "google_calendar", cal == 1 ? "linked" : cal == 0 ? "not linked" : "unknown");
                int ago = -1;
                const char* chat = noctis_recent_chat(&ago);
                if (chat[0]) {
                    cJSON_AddStringToObject(j, "last_conversation", chat);
                    if (ago >= 0) cJSON_AddNumberToObject(j, "last_conversation_minutes_ago", ago);
                }
                lvgl_port_unlock();
                char* out = cJSON_PrintUnformatted(j);
                std::string r = out ? out : "{}";
                cJSON_free(out);
                cJSON_Delete(j);
                return r;
            });
        mcp.AddTool("self.noctis.set_personality",
            "Change how NOCTIS talks when the user asks (for example \"be more professional\" or "
            "\"talk more calmly\"). personality is one of: Warm, Calm, Professional. Follow the new "
            "personality straight away.",
            PropertyList({Property("personality", kPropertyTypeString)}),
            [](const PropertyList& p) -> ReturnValue {
                std::string v = p["personality"].value<std::string>();
                char c = v.empty() ? 0 : static_cast<char>(tolower(static_cast<unsigned char>(v[0])));
                noctis_style_t st = c == 'w' ? NOCTIS_STYLE_WARM : c == 'c' ? NOCTIS_STYLE_CALM
                                  : c == 'p' ? NOCTIS_STYLE_PRO : NOCTIS_STYLE_COUNT;
                if (st == NOCTIS_STYLE_COUNT) return std::string("Unknown personality; use Warm, Calm or Professional.");
                lvgl_port_lock(0);
                noctis_style_set(st);
                std::string r = noctis_style_guide(st);
                lvgl_port_unlock();
                return r;
            });
        mcp.AddTool("self.noctis.voice_applied",
            "Tell NOCTIS which voice the agent now uses, after noctis.apply_voice succeeded. voice is "
            "the voice name (Emily, Smith, Sarah, Dryw, Skye or Alvin).",
            PropertyList({Property("voice", kPropertyTypeString)}),
            [](const PropertyList& p) -> ReturnValue {
                std::string v = p["voice"].value<std::string>();
                lvgl_port_lock(0);
                for (int i = 0; i < noctis_voice_count(); i++)
                    if (strcasecmp(v.c_str(), noctis_voice_name(i)) == 0) noctis_voice_set(i);
                noctis_voice_applied();
                lvgl_port_unlock();
                return true;
            });
        mcp.AddTool("self.screen.show_qr",
            "Show a QR code on the NOCTIS screen so the user can open a link on their phone. Only for "
            "the exact url returned by calendar.connect; never make up a link. Pass the exact url, "
            "and a short caption such as \"Scan to connect Google Calendar.\"",
            PropertyList({Property("url", kPropertyTypeString), Property("caption", kPropertyTypeString, std::string(""))}),
            [](const PropertyList& p) -> ReturnValue {
                std::string url = p["url"].value<std::string>();
                std::string cap = p["caption"].value<std::string>();
                // only real connect links from the NOCTIS bridge: the model must not invent a link
                bool allowed = false;
                if (url.size() <= 400 && url.rfind("https://", 0) == 0) {
                    size_t auth_end = url.find_first_of("/?#", 8);
                    std::string auth = url.substr(8, auth_end == std::string::npos ? std::string::npos : auth_end - 8);
                    if (!auth.empty() && auth.find('@') == std::string::npos) {
                        std::string host = auth;
                        size_t colon = auth.rfind(':');
                        bool port_ok = true;
                        if (colon != std::string::npos) {
                            std::string port = auth.substr(colon + 1);
                            port_ok = !port.empty() && std::all_of(port.begin(), port.end(), [](unsigned char c) { return c >= '0' && c <= '9'; });
                            host = auth.substr(0, colon);
                        }
                        if (port_ok && !host.empty()) {
                            std::transform(host.begin(), host.end(), host.begin(), [](unsigned char c) { return static_cast<char>(tolower(c)); });
                            bool composio = host == "composio.dev" ||
                                            (host.size() > 13 && host.compare(host.size() - 13, 13, ".composio.dev") == 0);
                            bool bridge = host == "noctis-bridge.noctis-bridge.workers.dev";
                            bool offhours = host == "offhours.tech" ||
                                            (host.size() > 14 && host.compare(host.size() - 14, 14, ".offhours.tech") == 0);
                            allowed = composio || bridge || offhours;
                        }
                    }
                }
                if (!allowed)
                    return std::string("Refused: only a link returned by calendar.connect can be shown. If "
                                       "calendar.connect is not available, say Google Calendar isn't set up yet.");
                lvgl_port_lock(0);
                noctis_show_qr(url.c_str(), cap.c_str());
                lvgl_port_unlock();
                return true;
            });
        mcp.AddTool("self.alarm.list",
            "List the NOCTIS alarms. Each has an id, the time (24-hour), when it rings (a date for a "
            "one-off, or repeating days), whether it is on, and an optional label.",
            PropertyList(), [](const PropertyList&) -> ReturnValue {
                cJSON* arr = cJSON_CreateArray();
                lvgl_port_lock(0);
                for (int i = 0; i < NOCTIS_ALARM_MAX; i++) {
                    const noctis_alarm_t* a = noctis_alarm_at(i);
                    if (!a) continue;
                    char hm[8], when[32];
                    snprintf(hm, sizeof hm, "%02d:%02d", a->hour, a->minute);
                    noctis_alarm_describe(a, when, sizeof when);
                    cJSON* j = cJSON_CreateObject();
                    cJSON_AddNumberToObject(j, "id", i);
                    cJSON_AddStringToObject(j, "time", hm);
                    cJSON_AddStringToObject(j, "when", when);
                    cJSON_AddBoolToObject(j, "on", a->enabled);
                    if (a->label[0]) cJSON_AddStringToObject(j, "label", a->label);
                    cJSON_AddItemToArray(arr, j);
                }
                lvgl_port_unlock();
                char* out = cJSON_PrintUnformatted(arr);
                std::string r = out ? out : "[]";
                cJSON_free(out);
                cJSON_Delete(arr);
                return r;
            });
        mcp.AddTool("self.alarm.add",
            "Add a NOCTIS alarm. time is 24-hour HH:MM local time. when is one of: today, tomorrow, a "
            "weekday name (the next one, e.g. wednesday), a date YYYY-MM-DD, or repeating: every day, "
            "weekdays, weekends, mondays, mon,wed,fri. For an alarm before a calendar event, work out "
            "the time from the event and pass its date. label is optional (e.g. Dentist). NOCTIS wakes "
            "the user with sound and vibration. Say back the day and time from the reply.",
            PropertyList({Property("time", kPropertyTypeString),
                          Property("when", kPropertyTypeString, std::string("today")),
                          Property("label", kPropertyTypeString, std::string(""))}),
            [](const PropertyList& p) -> ReturnValue {
                std::string t = p["time"].value<std::string>();
                int h = -1, m = -1;
                if (sscanf(t.c_str(), "%d:%d", &h, &m) != 2 || h < 0 || h > 23 || m < 0 || m > 59)
                    return std::string("time must be HH:MM, 24-hour");
                noctis_alarm_t a = {};
                a.hour = static_cast<uint8_t>(h);
                a.minute = static_cast<uint8_t>(m);
                a.sunrise_min = 0;
                a.enabled = 1;
                snprintf(a.label, sizeof a.label, "%s", p["label"].value<std::string>().c_str());
                if (!noctis_alarm_set_when(&a, p["when"].value<std::string>().c_str(), time(nullptr)))
                    return std::string("I couldn't understand 'when'; use today, tomorrow, a weekday, a real date YYYY-MM-DD or every day");
                if (noctis_alarm_is_past(&a, time(nullptr)))
                    return std::string("That date and time have already passed; nothing was added. Use a later time or date.");
                lvgl_port_lock(0);
                // asked twice for the same alarm: one alarm (switched on, with the new label), not two rings
                int slot = noctis_alarm_save(noctis_alarm_find(&a), &a);
                char when[32] = "";
                if (slot >= 0) noctis_alarm_describe(noctis_alarm_at(slot), when, sizeof when);
                lvgl_port_unlock();
                if (slot == NOCTIS_ALARM_NO_SLOT) return std::string("All 8 alarms are in use; remove one first");
                if (slot < 0) return std::string("I couldn't confirm that alarm was saved. Check the clock, or try again.");
                char out[96];
                snprintf(out, sizeof out, "{\"id\":%d,\"time\":\"%02d:%02d\",\"when\":\"%s\"}", slot, h, m, when);
                return std::string(out);
            });
        mcp.AddTool("self.alarm.remove",
            "Delete a NOCTIS alarm by its id (from self.alarm.list).",
            PropertyList({Property("id", kPropertyTypeInteger, 0, NOCTIS_ALARM_MAX - 1)}),
            [](const PropertyList& p) -> ReturnValue {
                int id = p["id"].value<int>();
                lvgl_port_lock(0);
                bool had = noctis_alarm_at(id) != nullptr;
                bool gone = had && noctis_alarm_remove(id);
                lvgl_port_unlock();
                return gone ? std::string("removed") : had ? std::string("I couldn't delete that alarm; it is still set. Try again.")
                                                           : std::string("no alarm with that id");
            });
        mcp.AddTool("self.alarm.switch",
            "Turn a NOCTIS alarm on or off without deleting it (id from self.alarm.list).",
            PropertyList({Property("id", kPropertyTypeInteger, 0, NOCTIS_ALARM_MAX - 1),
                          Property("on", kPropertyTypeBoolean)}),
            [](const PropertyList& p) -> ReturnValue {
                int id = p["id"].value<int>();
                lvgl_port_lock(0);
                const noctis_alarm_t* cur = noctis_alarm_at(id);
                int saved = NOCTIS_ALARM_NO_SLOT;
                if (cur) {
                    noctis_alarm_t a = *cur;
                    a.enabled = p["on"].value<bool>();
                    saved = noctis_alarm_save(id, &a);
                }
                lvgl_port_unlock();
                if (saved == NOCTIS_ALARM_NO_SLOT) return std::string("no alarm with that id");
                if (saved < 0) return std::string("I couldn't confirm that alarm change. Check the clock.");
                return std::string("done");
            });
        // NOCTIS merge: expose only controls supported by the bedside OS.
        mcp.AddTool("self.noctis.set_night_mode",
            "Set NOCTIS night display mode (eyes, dim, or dark) and optionally enter sleep mode immediately.",
            PropertyList({Property("mode", kPropertyTypeString, std::string("dark")),
                          Property("sleep_now", kPropertyTypeBoolean, false)}),
            [](const PropertyList& p) -> ReturnValue {
                std::string m = p["mode"].value<std::string>();
                bool sl = p["sleep_now"].value<bool>();
                char c = m.empty() ? 'd' : static_cast<char>(tolower(static_cast<unsigned char>(m[0])));
                int mode = c == 'e' ? 0 : (m.size() >= 2 && tolower(static_cast<unsigned char>(m[1])) == 'i') ? 1 : 2;
                lvgl_port_lock(0);
                noctis_set_night_mode(mode, sl);
                lvgl_port_unlock();
                return std::string("done");
            });
        mcp.AddTool("self.noctis.set_theme",
            "Switch NOCTIS display color theme between crisp white and warm amber.",
            PropertyList({Property("theme", kPropertyTypeString, std::string("warm"))}),
            [](const PropertyList& p) -> ReturnValue {
                std::string th = p["theme"].value<std::string>();
                bool warm = !th.empty() && (tolower(static_cast<unsigned char>(th[0])) == 'w' &&
                            (th.size() < 2 || tolower(static_cast<unsigned char>(th[1])) == 'a'));
                lvgl_port_lock(0);
                noctis_set_theme(warm ? 1 : 0);
                lvgl_port_unlock();
                return std::string(warm ? "Warm Amber theme active" : "Crisp White theme active");
            });
        mcp.AddTool("self.noctis.get_environment",
            "Read live room temperature and humidity (if sensor attached), local weather and night display mode.",
            PropertyList(), [](const PropertyList&) -> ReturnValue {
                cJSON* j = cJSON_CreateObject();
                lvgl_port_lock(0);
                float rt = 0, rh = 0, wt = 0, whi = 0, wlo = 0; char cond[24] = "";
                if (nx_os_get_room(&rt, &rh)) {
                    cJSON_AddNumberToObject(j, "room_temp_c", rt);
                    cJSON_AddNumberToObject(j, "room_humidity_pct", rh);
                }
                if (nx_os_get_weather(&wt, cond, sizeof cond, &whi, &wlo)) {
                    cJSON_AddNumberToObject(j, "weather_temp_c", wt);
                    cJSON_AddStringToObject(j, "weather_cond", cond);
                    cJSON_AddNumberToObject(j, "weather_hi_c", whi);
                    cJSON_AddNumberToObject(j, "weather_lo_c", wlo);
                }
                static const char* const NM[] = {"eyes", "dim", "dark"};
                cJSON_AddStringToObject(j, "night_mode", NM[noctis_get_night_mode() % 3]);
                lvgl_port_unlock();
                char* out = cJSON_PrintUnformatted(j);
                std::string r = out ? out : "{}";
                cJSON_free(out);
                cJSON_Delete(j);
                return r;
            });
    }

public:
    NoctisBoard() : boot_button_(BOOT_BUTTON_GPIO) {
        // NOCTIS merge: set the active-low line high before enabling output,
        // before bus init, panel reset or the first RGB transfer.
        ESP_ERROR_CHECK(gpio_set_level(DISPLAY_BACKLIGHT_PIN, DISPLAY_BACKLIGHT_OUTPUT_INVERT ? 1 : 0));
        ESP_ERROR_CHECK(gpio_set_direction(DISPLAY_BACKLIGHT_PIN, GPIO_MODE_OUTPUT));
        ui_light = static_cast<NoctisBacklight*>(GetBacklight());  // LEDC starts with zero duty.
        ESP_LOGI("NoctisBoot", "backlight held off before panel init");
        // Reads the device-ID revision from NVS once and caches it (see NoctisIdRev in system_info.cc). It must happen
        // here, on the main task: later callers (events_task, the network tasks) have PSRAM stacks and may not read flash.
        (void)SystemInfo::GetMacAddress();
        // Early, so a new version that hangs anywhere below is still thrown out by its recovery timer.
        noctis_update_init();  // rollback bookkeeping and first-boot health watch
        bedside::init_creds();  // Eagerly load sync credentials on the internal-RAM main task (never from PSRAM events_task).
        reclaimLegacyAlarms();
        InitializeI2c();
        InitializeTca9554();
        pmic_ = new Pmic(i2c_bus_, 0x34);
        InitializeClock();
        InitializePanel();
        InitializeTouch();
        InitializeButtons();
        InitializeTools();
        ui_wifi = &WifiManager::GetInstance();
        noctis_feeds_start();
    }

    virtual void SetPowerSaveLevel(PowerSaveLevel level) override {
        std::lock_guard<std::mutex> lock(s_radio_mu);
        s_radio_want = level;
        radio_apply_locked();
    }

    virtual AudioCodec* GetAudioCodec() override {
        static NoctisAudioCodec audio_codec(i2c_bus_, AUDIO_INPUT_SAMPLE_RATE, AUDIO_OUTPUT_SAMPLE_RATE,
                                         AUDIO_I2S_GPIO_MCLK, AUDIO_I2S_GPIO_BCLK, AUDIO_I2S_GPIO_WS,
                                         AUDIO_I2S_GPIO_DOUT, AUDIO_I2S_GPIO_DIN, AUDIO_CODEC_PA_PIN,
                                         AUDIO_CODEC_ES8311_ADDR, AUDIO_CODEC_ES7210_ADDR,
                                         AUDIO_INPUT_REFERENCE);
        s_audio_codec = &audio_codec;
        return &audio_codec;
    }

    virtual Display* GetDisplay() override { return display_; }

    virtual Backlight* GetBacklight() override {
        static NoctisBacklight backlight;
        return &backlight;
    }

    virtual bool GetBatteryLevel(int& level, bool& charging, bool& discharging) override {
        charging = pmic_->IsCharging();
        discharging = pmic_->IsDischarging();
        level = pmic_->GetBatteryLevel();
        return true;
    }
};

DECLARE_BOARD(NoctisBoard);

/* ---------------------------------------------------------------- setup code */
// The Xiaozhi code for linking this board to its agent (see Application::ShowActivationCode)
static char s_setup_code[16];

void NoctisSetSetupCode(const std::string& code) { snprintf(s_setup_code, sizeof s_setup_code, "%s", code.c_str()); }

extern "C" const char* board_setup_code(void) {
    return Application::GetInstance().GetDeviceState() == kDeviceStateActivating ? s_setup_code : "";
}

// Server sends local wall time. Mirror immediately, not ten minutes later.
// Once set, both ESP system time and the PCF85063 tick without the network.
void NoctisSyncClock(const struct timeval& tv) {
    struct tm t;
    {
        std::lock_guard<std::mutex> tz_lock(s_tz_mu);
        localtime_r(&tv.tv_sec, &t);
    }
    if (t.tm_year < 125 || t.tm_year > 199) return;
    if (settimeofday(&tv, nullptr) == 0) rtc_write(&t);
}

// PlaySound can wait for room in the 1.2 s decoder queue. Keep that wait off LVGL.
// A single short-lived producer uses PSRAM. Stop cancels pending and queued frames.
static std::atomic<bool> wake_busy{false}, wake_cancel{false};
// NOCTIS merge: never discard a new selection while the previous decoder is unwinding.
static std::mutex wake_mutex;
static std::string_view next_clip;
static void play_wake(void*) {
    for (;;) {
        std::string_view clip;
        {
            std::lock_guard<std::mutex> guard(wake_mutex);
            clip = next_clip;
            next_clip = {};
            if (clip.empty()) { wake_busy = false; break; }
            wake_cancel = false;
        }
        Application::GetInstance().GetAudioService().PlaySound(clip, &wake_cancel);
    }
    vTaskDeleteWithCaps(nullptr);
}

/* ---------------------------------------------------------------- SleepOS hardware layer */
extern "C" {

void hal_get_time(struct tm* out) {
    time_t now = time(nullptr);
    std::lock_guard<std::mutex> tz_lock(s_tz_mu);
    localtime_r(&now, out);
}

void hal_set_time(const struct tm* t) {
    struct tm c = *t;
    time_t sec;
    {
        std::lock_guard<std::mutex> tz_lock(s_tz_mu);
        sec = mktime(&c);
    }
    struct timeval tv = {.tv_sec = sec, .tv_usec = 0};
    NoctisSyncClock(tv);
}

// NOCTIS merge: only the LVGL task changes these. Defer any positive level
// until a full UI frame has been accepted by scan-out.
static uint8_t pending_light;
static bool light_ready;
void hal_backlight(uint8_t percent) {
    pending_light = percent;
    if (!light_ready) return;
    static bool lit;
    if (percent && !lit) {
        lit = true;
        ESP_LOGI("NoctisBoot", "first light %u%%", static_cast<unsigned>(percent));
    }
    ui_light->ApplyFrame(percent);
}
void noctis_light_ready(void) {
    light_ready = true;
    hal_backlight(pending_light);
}
int hal_volume_get(void) { return Board::GetInstance().GetAudioCodec()->output_volume(); }
void hal_alarm_volume(int volume) {
    static_cast<NoctisAudioCodec*>(Board::GetInstance().GetAudioCodec())->SetTemporaryVolume(volume);
}
void hal_volume_set(int volume) { Board::GetInstance().GetAudioCodec()->SetOutputVolume(volume < 0 ? 0 : volume > 100 ? 100 : volume); }

// Board tests use the same cancellable playback path as alarms.
void hal_sound_chime(uint8_t volume) { hal_wake_sound(0, volume); }

void hal_wake_sound(uint8_t motif, uint8_t level) {
    using namespace Lang::Sounds;
    static const std::string_view chimes[3] = {OGG_NOCTIS_CHIME_1, OGG_NOCTIS_CHIME_2, OGG_NOCTIS_CHIME_3};
    // Distinct ambient asset fallbacks for Birds (First Light), Rain (River Lanterns), and Waves (Orbit)
    // when dedicated field recordings are not bundled in common/*.ogg.
    static const uint8_t ambient_track[4] = {0, 4, 11, 7};
    if (!Application::GetInstance().GetAudioService().PlaybackReady()) {
        // No speaker right now (starting up, or an update check that hangs): never a completely silent alarm.
        if (!strcmp(nx_os_mode_name(), "alarm")) hal_vibrate(600);
        return;
    }
    {
        std::lock_guard<std::mutex> guard(wake_mutex);
        check_wake_output = motif;
        auto load_asset = [&](uint8_t track, uint8_t phrase) -> bool {
            char name[20];
            snprintf(name, sizeof name, "wake%u_%u.ogg", track, phrase);
            void* ptr = nullptr;
            size_t len = 0;
            auto& pack = Assets::GetInstance();
            if (pack.partition_valid() && pack.GetAssetData(name, ptr, len) &&
                len > 32 && !memcmp(ptr, "OggS", 4)) {
                next_clip = std::string_view(static_cast<const char*>(ptr), len);
                return true;
            }
            return false;
        };
        if (motif >= NOCTIS_FIELD_COUNT && motif < NOCTIS_TONE_COUNT) {
            if (!load_asset(motif, level)) {
                ESP_LOGW(TAG, "Missing wake%u_%u.ogg, using chimes", motif, level);
                next_clip = chimes[2];
            }
        } else {
            uint8_t idx = level < 40 ? 0 : level < 70 ? 1 : 2;
            if (motif > 0 && motif < NOCTIS_FIELD_COUNT && load_asset(ambient_track[motif], idx)) {
                // loaded soothing ambient track from assets partition
            } else {
                next_clip = chimes[idx];
            }
        }
        if (wake_busy.exchange(true)) return;
    }
    if (xTaskCreatePinnedToCoreWithCaps(play_wake, "wake", 6144, nullptr, 2, nullptr,
                                      tskNO_AFFINITY, MALLOC_CAP_SPIRAM) != pdPASS) {
        wake_busy.store(false);
        ESP_LOGE(TAG, "alarm wake task alloc failed (OOM); starting repeating beep + vibration fallback");
        // Repeat a short cue and vibrate so a missed task allocation never turns into a silent alarm.
        static esp_timer_handle_t s_oom_timer = nullptr;
        static int s_oom_count = 0;
        s_oom_count = 0;
        Application::GetInstance().PlaySound(OGG_EXCLAMATION);
        hal_vibrate(600);
        if (!s_oom_timer) {
            esp_timer_create_args_t ta = {};
            ta.callback = [](void*) {
                if (++s_oom_count > 12 || strcmp(nx_os_mode_name(), "alarm") != 0) {
                    if (s_oom_timer) esp_timer_stop(s_oom_timer);
                    return;
                }
                Application::GetInstance().PlaySound(OGG_EXCLAMATION);
                hal_vibrate(500);
            };
            ta.name = "alarm_oom";
            if (esp_timer_create(&ta, &s_oom_timer) == ESP_OK) {
                esp_timer_start_periodic(s_oom_timer, 2500000ULL);
            }
        } else {
            esp_timer_stop(s_oom_timer);
            esp_timer_start_periodic(s_oom_timer, 2500000ULL);
        }
    }
}

void hal_sound_stop(void) {
    {
        std::lock_guard<std::mutex> guard(wake_mutex);
        next_clip = {};
        check_wake_output = -1;
        wake_cancel.store(true);
    }
    auto& audio = Application::GetInstance().GetAudioService();
    if (audio.PlaybackReady()) audio.ResetDecoder();
}

// Set up on first use: probe hub v10 PCA9536 once before falling back to hub v9 GPIO19 (never re-probe on every UI tick,
// because i2c_master_probe on the shared bus can collide with GT911 touch reads). Hub v9 detaches GPIO19 from both the
// USB Serial/JTAG pad and RTC USB pad, drives it in INPUT_OUTPUT mode at max drive strength for readback diagnostics, and
// applies a gentle 60 ms ERM spin-up floor for tiny 12-45 ms UI haptic calls.
void hal_vibrate(uint16_t ms) {
    if (!s_motor_timer) {
        esp_timer_create_args_t args = {};
        args.callback = motor_off;
        args.name = "motor";
        esp_timer_create(&args, &s_motor_timer);
    }
    if (ms == 0) {
        if (s_motor_timer) esp_timer_stop(s_motor_timer);
        motor_set(false);
        return;
    }
    if (!s_motor_exp && !s_motor_gpio_ready) {
        if (!motor_init_v10()) {
            CLEAR_PERI_REG_MASK(USB_SERIAL_JTAG_CONF0_REG, USB_SERIAL_JTAG_USB_PAD_ENABLE);
            CLEAR_PERI_REG_MASK(RTC_CNTL_USB_CONF_REG, RTC_CNTL_USB_PAD_ENABLE);
            gpio_reset_pin(HUB_MOTOR_GPIO);
            gpio_set_level(HUB_MOTOR_GPIO, 0);
            gpio_config_t io = {};
            io.pin_bit_mask = 1ULL << HUB_MOTOR_GPIO;
            io.mode = GPIO_MODE_INPUT_OUTPUT;
            io.pull_up_en = GPIO_PULLUP_DISABLE;
            io.pull_down_en = GPIO_PULLDOWN_DISABLE;
            io.intr_type = GPIO_INTR_DISABLE;
            if (gpio_config(&io) == ESP_OK) {
                gpio_set_drive_capability(HUB_MOTOR_GPIO, GPIO_DRIVE_CAP_3);
                s_motor_gpio_ready = true;
                ESP_LOGI(TAG, "hub v9 motor ready (GPIO%d, INPUT_OUTPUT, drv=3)", (int)HUB_MOTOR_GPIO);
            }
        }
    }
    if (ms < 60) ms = 60;   // ERM coin motor needs ~60 ms to overcome inertia
    motor_set(true);
    if (s_motor_gpio_ready && !s_motor_exp) {
        int lv = gpio_get_level(HUB_MOTOR_GPIO);
        if (lv != 1) {
            ESP_LOGW(TAG, "hub v9 GPIO%d driven HIGH but reads %d (clamped/shorted/loaded by USB D-?)",
                     (int)HUB_MOTOR_GPIO, lv);
        }
    }
    if (s_motor_timer) {
        esp_timer_stop(s_motor_timer);
        esp_timer_start_once(s_motor_timer, static_cast<uint64_t>(ms) * 1000);
    }
}

extern "C" bool board_motor_is_v10(void) { return s_motor_exp != nullptr; }
extern "C" int board_motor_readback(void) {
    if (s_motor_exp || !s_motor_gpio_ready) return -1;
    return gpio_get_level(HUB_MOTOR_GPIO);
}

bool hal_settings_load(const char* key, void* buf, size_t len) {
    nvs_handle_t h;
    if (nvs_open("sleepos", NVS_READONLY, &h) != ESP_OK) return false;
    size_t l = len;
    // NOCTIS merge: a native u64 is one NVS entry, with no blob index.
    bool ok;
    if (len == sizeof(uint64_t) && !strcmp(key, "alarm_sw1")) {
        uint64_t word;
        ok = nvs_get_u64(h, key, &word) == ESP_OK;
        if (ok) memcpy(buf, &word, sizeof word);
    } else {
        ok = nvs_get_blob(h, key, buf, &l) == ESP_OK && l == len;
    }
    nvs_close(h);
    return ok;
}

bool hal_settings_save(const char* key, const void* buf, size_t len) {
    nvs_handle_t h;
    esp_err_t err = nvs_open("sleepos", NVS_READWRITE, &h);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "hal_settings_save(%s): nvs_open failed: %s", key ? key : "?", esp_err_to_name(err));
        return false;
    }
    if (len == sizeof(uint64_t) && !strcmp(key, "alarm_sw1")) {
        uint64_t word;
        memcpy(&word, buf, sizeof word);
        err = nvs_set_u64(h, key, word);
    } else {
        err = nvs_set_blob(h, key, buf, len);
    }
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "hal_settings_save(%s): NVS write failed: %s", key ? key : "?", esp_err_to_name(err));
        nvs_close(h);
        return false;
    }
    err = nvs_commit(h);
    nvs_close(h);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "hal_settings_save(%s): nvs_commit failed: %s", key ? key : "?", esp_err_to_name(err));
        return false;
    }
    return true;
}

bool hal_settings_erase(const char* key) {
    nvs_handle_t h;
    if (nvs_open("sleepos", NVS_READWRITE, &h) != ESP_OK) return false;
    esp_err_t err = nvs_erase_key(h, key);
    if (err == ESP_OK) err = nvs_commit(h);
    else if (err == ESP_ERR_NVS_NOT_FOUND) err = ESP_OK;
    nvs_close(h);
    if (err != ESP_OK) ESP_LOGE(TAG, "hal_settings_erase(%s) failed: %s", key, esp_err_to_name(err));
    return err == ESP_OK;
}

// The board test (noctis_test.c) and its hardware helpers.
void hal_open_test_app(void) { app_test_open(); }

// I2C for the test pages: a short-lived device handle per call is fine at one read a second
static esp_err_t i2c_dev_do(uint8_t addr, const uint8_t* tx, size_t txn, uint8_t* rx, size_t rxn) {
    if (!s_i2c) return ESP_FAIL;
    i2c_device_config_t cfg = {};
    cfg.dev_addr_length = I2C_ADDR_BIT_LEN_7;
    cfg.device_address = addr;
    cfg.scl_speed_hz = 400000;
    i2c_master_dev_handle_t dev;
    esp_err_t err = i2c_master_bus_add_device(s_i2c, &cfg, &dev);
    if (err != ESP_OK) return err;
    if (tx && rx) err = i2c_master_transmit_receive(dev, tx, txn, rx, rxn, 100);
    else if (tx) err = i2c_master_transmit(dev, tx, txn, 100);
    else err = i2c_master_receive(dev, rx, rxn, 100);
    i2c_master_bus_rm_device(dev);
    return err;
}

bool board_i2c_probe(uint8_t addr) { return s_i2c && i2c_master_probe(s_i2c, addr, 50) == ESP_OK; }
esp_err_t board_i2c_read_reg(uint8_t addr, uint8_t reg, uint8_t* buf, size_t len) { return i2c_dev_do(addr, &reg, 1, buf, len); }
esp_err_t board_i2c_write(uint8_t addr, const uint8_t* buf, size_t len) { return i2c_dev_do(addr, buf, len, nullptr, 0); }
esp_err_t board_i2c_read(uint8_t addr, uint8_t* buf, size_t len) { return i2c_dev_do(addr, nullptr, 0, buf, len); }
bool board_rtc_read(struct tm* t) { return rtc_read(t); }
int board_backlight_get(void) { return Board::GetInstance().GetBacklight()->brightness(); }
void board_backlight_set(int percent) { hal_backlight(percent < 0 ? 0 : percent > 100 ? 100 : percent); }
int board_volume_get(void) { return Board::GetInstance().GetAudioCodec()->output_volume(); }
void board_volume_set(int volume) { Board::GetInstance().GetAudioCodec()->SetOutputVolume(volume); }

// Wi-Fi setup: the board goes into setup mode, and the NOCTIS UI opens its own list of networks (nx_bridge.c)
void board_change_wifi(void) {
    noctis_go_home();
    Application::GetInstance().Schedule([]() {
        static_cast<WifiBoard&>(Board::GetInstance()).EnterWifiConfigMode();
    });
}

const char* hal_name(void) { return "assistant"; }

/* ---------------------------------------------------------------- Wi-Fi for the onboarding
 * In setup mode the board runs Xiaozhi's Wi-Fi setup page for phones. The onboarding uses the
 * same page over loopback (GET /scan, POST /submit, POST /exit), so the screen and a phone work
 * the same way and nothing in the Wi-Fi component changes. Requests run in a short-lived task:
 * /submit waits until the board has tried the password. */
static std::atomic<int> s_scan_n{0}, s_join{-1};
static std::atomic<bool> s_busy{false};
static hal_wifi_net_t* s_nets;   // 16, in PSRAM (allocated with the first scan)
static char s_join_ssid[33], s_join_pw[65], s_wifi_name[33];

// one HTTP request to the setup page; the reply body (de-chunked) goes to out
static bool setup_http(const char* method, const char* path, const char* body, char* out, size_t out_len) {
    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) return false;
    struct timeval tv = {.tv_sec = 25, .tv_usec = 0};
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    struct sockaddr_in a = {};
    a.sin_family = AF_INET;
    a.sin_port = htons(80);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(sock, reinterpret_cast<struct sockaddr*>(&a), sizeof a) != 0) {
        close(sock);
        return false;
    }
    int bl = body ? strlen(body) : 0;
    char head[192];
    int hl = snprintf(head, sizeof head,
                      "%s %s HTTP/1.1\r\nHost: 192.168.4.1\r\nContent-Type: application/json\r\n"
                      "Content-Length: %d\r\nConnection: close\r\n\r\n", method, path, bl);
    bool ok = send(sock, head, hl, 0) == hl && (!bl || send(sock, body, bl, 0) == bl);
    size_t n = 0;
    int r;
    while (ok && n + 1 < out_len && (r = recv(sock, out + n, out_len - 1 - n, 0)) > 0) n += r;
    close(sock);
    out[n] = 0;
    char* b = strstr(out, "\r\n\r\n");
    if (!ok || !b) return false;
    b += 4;
    if (strcasestr(out, "transfer-encoding: chunked")) {
        char* w = out;
        char* out_end = out + out_len - 1;
        while (*b && w < out_end) {
            char* endp = nullptr;
            errno = 0;
            unsigned long len = strtoul(b, &endp, 16);
            if (endp == b || errno == ERANGE) return false;
            // Reject trailing garbage on the chunk-size line (only optional spaces/extensions ';' allowed before CRLF).
            while (*endp == ' ' || *endp == '\t') endp++;
            if (*endp != '\r' && *endp != ';') return false;
            char* crlf = strstr(endp, "\r\n");
            if (!crlf) return false;
            if (len == 0) break;
            b = crlf + 2;
            size_t avail = strlen(b);
            if (len > avail) return false;
            size_t room = static_cast<size_t>(out_end - w);
            if (len > room) len = room;
            memmove(w, b, len);
            w += len;
            b += len;
            if (b[0] == '\r' && b[1] == '\n') b += 2;
            else return false;
        }
        *w = 0;
    } else {
        memmove(out, b, strlen(b) + 1);
    }
    return true;
}

static void scan_task(void*) {
    const size_t len = 6144;
    char* buf = static_cast<char*>(heap_caps_malloc(len, MALLOC_CAP_SPIRAM));
    if (!s_nets) s_nets = static_cast<hal_wifi_net_t*>(heap_caps_calloc(16, sizeof *s_nets, MALLOC_CAP_SPIRAM));
    int n = 0;
    // the setup page scans every few seconds; just after it starts the list can still be empty
    for (int attempt = 0; buf && s_nets && attempt < 14 && n == 0; attempt++) {
        if (attempt) vTaskDelay(pdMS_TO_TICKS(1500));
        if (!setup_http("GET", "/scan", nullptr, buf, len)) continue;
        cJSON* j = cJSON_Parse(buf);
        cJSON* aps = j ? cJSON_GetObjectItem(j, "aps") : nullptr;
        cJSON* ap;
        cJSON_ArrayForEach(ap, aps) {
            const char* ssid = cJSON_GetStringValue(cJSON_GetObjectItem(ap, "ssid"));
            cJSON* jr = cJSON_GetObjectItem(ap, "rssi");
            cJSON* ja = cJSON_GetObjectItem(ap, "authmode");
            int rssi = jr ? jr->valueint : -100;
            int auth = ja ? ja->valueint : 1;
            if (!ssid || !ssid[0]) continue;
            int k = 0;
            while (k < n && strcmp(s_nets[k].ssid, ssid)) k++;   // same network on two channels
            if (k < n) {
                if (rssi > s_nets[k].rssi) s_nets[k].rssi = rssi;
                continue;
            }
            if (n == 16) continue;
            snprintf(s_nets[n].ssid, sizeof s_nets[n].ssid, "%s", ssid);
            s_nets[n].rssi = rssi;
            s_nets[n].secure = auth != 0;
            n++;
        }
        cJSON_Delete(j);
    }
    heap_caps_free(buf);
    for (int i = 1; i < n; i++)                                    // strongest first
        for (int k = i; k > 0 && s_nets[k].rssi > s_nets[k - 1].rssi; k--) std::swap(s_nets[k], s_nets[k - 1]);
    s_scan_n = n;
    s_busy = false;
    vTaskDeleteWithCaps(nullptr);
}

static void join_task(void*) {
    char out[256];
    cJSON* j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "ssid", s_join_ssid);
    cJSON_AddStringToObject(j, "password", s_join_pw);
    char* body = cJSON_PrintUnformatted(j);
    cJSON_Delete(j);
    memset(s_join_pw, 0, sizeof s_join_pw);
    bool ok = body && setup_http("POST", "/submit", body, out, sizeof out) && strstr(out, "\"success\":true");
    cJSON_free(body);
    if (ok) {
        snprintf(s_wifi_name, sizeof s_wifi_name, "%s", s_join_ssid);
        setup_http("POST", "/exit", "{}", out, sizeof out);       // leave setup mode and connect
    }
    s_join = ok ? 1 : 0;
    s_busy = false;
    vTaskDeleteWithCaps(nullptr);
}

static bool start_task(TaskFunction_t fn, const char* name) {
    bool expected = false;
    if (!s_busy.compare_exchange_strong(expected, true)) return false;
    if (xTaskCreatePinnedToCoreWithCaps(fn, name, 4096, nullptr, 4, nullptr, 0, MALLOC_CAP_SPIRAM) != pdPASS) {
        s_busy = false;
        return false;
    }
    return true;
}

int hal_wifi_status(void) {
    auto& wm = WifiManager::GetInstance();
    if (wm.IsConfigMode()) return 0;
    return wm.IsConnected() ? 2 : 1;
}

const char* hal_wifi_name(void) {
    std::string n = ui_wifi ? ui_wifi->GetSsid() : std::string();
    if (!n.empty()) snprintf(s_wifi_name, sizeof s_wifi_name, "%s", n.c_str());
    return s_wifi_name;
}

void hal_wifi_scan(void) {
    s_scan_n = -1;
    if (!start_task(scan_task, "wifi_scan")) s_scan_n = 0;
}

int hal_wifi_results(hal_wifi_net_t* out, int max) {
    int n = s_scan_n;
    if (n < 0) return -1;
    if (!s_nets) return 0;
    if (n > max) n = max;
    memcpy(out, s_nets, n * sizeof *out);
    return n;
}

void hal_wifi_join(const char* ssid, const char* password) {
    snprintf(s_join_ssid, sizeof s_join_ssid, "%s", ssid);
    snprintf(s_join_pw, sizeof s_join_pw, "%s", password);
    s_join = -1;
    if (!start_task(join_task, "wifi_join")) s_join = 0;
}

int hal_wifi_join_result(void) { return s_join; }

void hal_wifi_setup_mode(bool on) {
    if (on) {
        s_join = -1;
        Application::GetInstance().Schedule([]() {
            static_cast<WifiBoard&>(Board::GetInstance()).EnterWifiConfigMode();
        });
    } else if (WifiManager::GetInstance().IsConfigMode()) {
        xTaskCreatePinnedToCoreWithCaps([](void*) {                   // back to the saved network
            char out[128];
            setup_http("POST", "/exit", "{}", out, sizeof out);
            vTaskDeleteWithCaps(nullptr);
        }, "wifi_exit", 3072, nullptr, 4, nullptr, 0, MALLOC_CAP_SPIRAM);
    }
}

}  // extern "C"

/* ---------------------------------------------------------------- on-screen Wi-Fi (NOCTIS UI picker) */
// When connected, browse in station mode. First-boot setup and credential
// validation use the built-in setup server, which owns saving credentials.
// Serialize setup HTTP and teardown on workers. A scan already in flight must
// never fill a later picker or tear down its connection when Back is tapped.
static std::mutex picker_radio;
static std::atomic<uint32_t> picker_generation{0};
static std::atomic<bool> s_cfg_by_picker{false};  // protected by picker_radio. Leave the first-boot AP alone.
static char s_nx_join_ssid[33], s_nx_join_pass[65];

static WifiBoard& wifi_board() { return static_cast<WifiBoard&>(Board::GetInstance()); }

static bool ensure_config_mode(uint32_t generation) {
    if (wifi_board().IsInWifiConfigMode()) return true;
    for (int i = 0; i < 200; ++i) {
        if (generation != picker_generation.load()) return false;
        if (wifi_board().IsInWifiConfigMode()) {
            vTaskDelay(pdMS_TO_TICKS(300));
            return generation == picker_generation.load();
        }
        if (i % 20 == 0) {
            s_cfg_by_picker = true;
            Application::GetInstance().Schedule([generation]() {
                if (generation != picker_generation.load() || wifi_board().IsInWifiConfigMode()) return;
                // After a cancelled scan, the assistant can still be waiting for
                // its saved network. In that state the manager can directly
                // switch the station back to the setup AP.
                if (Application::GetInstance().GetDeviceState() == kDeviceStateWifiConfiguring)
                    WifiManager::GetInstance().StartConfigAp();
                else wifi_board().EnterWifiConfigMode();
            });
        }
        vTaskDelay(pdMS_TO_TICKS(100));
    }
    return false;
}

// one request to the setup web server on this device (through the firmware's own HTTP client); body length or -1
static int setup_request(const char* path, const char* post, char* out, int out_n) {
    auto http = Board::GetInstance().GetNetwork()->CreateHttp(0);
    if (!http) return -1;
    http->SetTimeout(post ? 25000 : 3000);    // joining waits for the router
    if (post) {
        http->SetHeader("Content-Type", "application/json");
        http->SetContent(std::string(post));
    }
    if (auto opened = http->Open(post ? "POST" : "GET", std::string("http://192.168.4.1") + path); !opened) return -1;
    std::string body = http->ReadAll();
    http->Close();
    int n = static_cast<int>(body.size() < static_cast<size_t>(out_n - 1) ? body.size() : out_n - 1);
    memcpy(out, body.data(), n);
    out[n] = 0;
    return n;
}

// The scan blocks only this worker. On this IDF build the station can
// also see SCAN_DONE, so the NOCTIS build reserves connected results
// for this picker and leaves disconnected scans to the reconnect handler.
static int scan_connected(nx_ap* ap) {
    constexpr uint16_t limit = 48;
    auto* found = static_cast<wifi_ap_record_t*>(heap_caps_calloc(limit, sizeof(wifi_ap_record_t), MALLOC_CAP_SPIRAM));
    if (!found) return 0;
    int count = 0;
    if (esp_wifi_scan_start(nullptr, true) == ESP_OK) {
        uint16_t n = limit;
        if (esp_wifi_scan_get_ap_records(&n, found) == ESP_OK) {
            // Records are in descending RSSI order. Keep the strongest radio per SSID.
            for (int i = 0; i < n && count < NX_WIFI_MAX_AP; ++i) {
                const char* name = reinterpret_cast<const char*>(found[i].ssid);
                if (!name[0]) continue;
                int j = 0;
                while (j < count && strcmp(ap[j].ssid, name)) ++j;
                if (j < count) continue;
                snprintf(ap[count].ssid, sizeof ap[count].ssid, "%.32s", name);
                ap[count].rssi = found[i].rssi;
                ap[count].secure = found[i].authmode != WIFI_AUTH_OPEN;
                ++count;
            }
        } else esp_wifi_clear_ap_list();
    }
    heap_caps_free(found);
    ESP_LOGI("Noctis", "Wi-Fi picker: %d networks", count);
    return count;
}

static void nx_scan_task(void* arg) {
    const auto generation = reinterpret_cast<uintptr_t>(arg);
    nx_ap* ap = static_cast<nx_ap*>(heap_caps_calloc(NX_WIFI_MAX_AP, sizeof(nx_ap), MALLOC_CAP_SPIRAM));
    picker_radio.lock();
    bool online = WifiManager::GetInstance().IsConnected();
    bool active = ap && generation == picker_generation.load();
    int cnt = active && online ? scan_connected(ap) : 0;
    bool ready = active && !online && ensure_config_mode(generation);
    const int body_n = 6144;
    char* body = ready ? static_cast<char*>(heap_caps_malloc(body_n, MALLOC_CAP_SPIRAM)) : nullptr;
    for (int tries = 0; ready && body && tries < 25 && cnt == 0; tries++) {   // its first scan lands a few seconds after it starts
        if (tries) vTaskDelay(pdMS_TO_TICKS(800));
        if (generation != picker_generation.load()) break;
        if (setup_request("/scan", nullptr, body, body_n) <= 0) continue;
        cJSON* j = cJSON_Parse(body);
        cJSON* a = nullptr;
        cJSON_ArrayForEach(a, cJSON_GetObjectItem(j, "aps")) {
            const char* ssid = cJSON_GetStringValue(cJSON_GetObjectItem(a, "ssid"));
            if (!ssid || !ssid[0]) continue;
            int rssi = static_cast<int>(cJSON_GetNumberValue(cJSON_GetObjectItem(a, "rssi")));
            bool secure = cJSON_GetNumberValue(cJSON_GetObjectItem(a, "authmode")) != 0;
            int i;
            for (i = 0; i < cnt; i++) if (!strcmp(ap[i].ssid, ssid)) break;          // one row per network name
            if (i < cnt) { if (rssi > ap[i].rssi) ap[i].rssi = static_cast<int8_t>(rssi); continue; }
            if (cnt == NX_WIFI_MAX_AP) continue;
            snprintf(ap[cnt].ssid, sizeof ap[cnt].ssid, "%s", ssid);
            ap[cnt].rssi = static_cast<int8_t>(rssi);
            ap[cnt].secure = secure;
            cnt++;
        }
        cJSON_Delete(j);
    }
    heap_caps_free(body);
    picker_radio.unlock();
    // Annotate which networks are currently connected or already saved in NVS so the picker never
    // asks the user to re-type a known password, and sorts Connected -> Saved -> strongest signal.
    const bool is_online = WifiManager::GetInstance().IsConnected();
    const std::string cur_ssid = is_online ? WifiManager::GetInstance().GetSsid() : std::string();
    const auto saved_list = SsidManager::GetInstance().GetSsidList();
    for (int i = 0; i < cnt; ++i) {
        ap[i].connected = (is_online && cur_ssid == ap[i].ssid) ? 1 : 0;
        ap[i].saved = 0;
        for (const auto& item : saved_list) {
            if (item.ssid == ap[i].ssid) { ap[i].saved = 1; break; }
        }
    }
    if (cnt > 1) std::sort(ap, ap + cnt, [](const nx_ap& x, const nx_ap& y) {
        if (x.connected != y.connected) return x.connected > y.connected;
        if (x.saved != y.saved) return x.saved > y.saved;
        return x.rssi > y.rssi;
    });
    lvgl_port_lock(0);
    if (generation == picker_generation.load()) nx_os_wifi_scan_result(ap, cnt);
    lvgl_port_unlock();
    heap_caps_free(ap);
    vTaskDeleteWithCaps(nullptr);
}

static std::atomic<bool> s_nx_join_busy{false};
static void nx_join_task(void*) {
    lvgl_port_lock(0);
    nx_os_wifi_status("connecting", s_nx_join_ssid);
    lvgl_port_unlock();
    // Auto-fill password for networks already saved in SsidManager so tapping a saved network
    // jumps straight to connecting without forcing the user to re-enter the password.
    if (!s_nx_join_pass[0]) {
        for (const auto& item : SsidManager::GetInstance().GetSsidList()) {
            if (item.ssid == s_nx_join_ssid && !item.password.empty()) {
                snprintf(s_nx_join_pass, sizeof s_nx_join_pass, "%s", item.password.c_str());
                break;
            }
        }
    }
    picker_radio.lock();
    bool ready = ensure_config_mode(picker_generation.load());
    cJSON* j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "ssid", s_nx_join_ssid);
    cJSON_AddStringToObject(j, "password", s_nx_join_pass);
    char* req = cJSON_PrintUnformatted(j);
    cJSON_Delete(j);
    char resp[160] = "";
    bool ok = ready && req && setup_request("/submit", req, resp, sizeof resp) > 0 && strstr(resp, "\"success\":true");
    if (req) { memset(req, 0, strlen(req)); cJSON_free(req); }
    memset(s_nx_join_pass, 0, sizeof s_nx_join_pass);
    picker_radio.unlock();
    lvgl_port_lock(0);
    nx_os_wifi_status(ok ? "connected" : "failed", s_nx_join_ssid);
    lvgl_port_unlock();
    if (ok) {                              // saved and verified: restart into normal mode on the new network
        vTaskDelay(pdMS_TO_TICKS(2500));
        Application::GetInstance().Schedule([]() { esp_restart(); });
    }
    s_nx_join_busy = false;
    vTaskDeleteWithCaps(nullptr);
}

static void close_picker(uint32_t generation) {
    std::lock_guard<std::mutex> guard(picker_radio);
    if (!s_cfg_by_picker || generation != picker_generation.load()) return;
    // EnterWifiConfigMode may have scheduled a delayed switch out of idle.
    for (int i=0; i<15 && !wifi_board().IsInWifiConfigMode(); ++i)
        vTaskDelay(pdMS_TO_TICKS(100));
    if (generation != picker_generation.load()) return;
    s_cfg_by_picker = false;
    // ConfigModeExit calls WifiBoard::TryWifiConnect(). Keep the UI, RTC
    // and alarm engine running through the entire return to station mode.
    WifiManager::GetInstance().StopConfigAp();
}

static void close_picker_task(void* arg) {
    close_picker(reinterpret_cast<uintptr_t>(arg));
    vTaskDeleteWithCaps(nullptr);
}

extern "C" {
void nxb_wifi_scan(void) {
    auto generation = ++picker_generation;
    if (xTaskCreatePinnedToCoreWithCaps(nx_scan_task, "nx_scan", 6144, reinterpret_cast<void*>(generation),
                                2, nullptr, 0, MALLOC_CAP_SPIRAM) != pdPASS)
        nx_os_wifi_scan_result(nullptr, 0);
}
void nxb_wifi_join(const char* ssid, const char* pass) {
    if (s_nx_join_busy.exchange(true)) return;
    snprintf(s_nx_join_ssid, sizeof s_nx_join_ssid, "%s", ssid ? ssid : "");
    snprintf(s_nx_join_pass, sizeof s_nx_join_pass, "%s", pass ? pass : "");
    if (xTaskCreatePinnedToCoreWithCaps(nx_join_task, "nx_join", 6144, nullptr, 2, nullptr,
                                        0, MALLOC_CAP_SPIRAM) != pdPASS) {
        memset(s_nx_join_pass, 0, sizeof s_nx_join_pass);
        s_nx_join_busy = false;
        nx_os_wifi_status("failed", s_nx_join_ssid);
    }
}
// Closing the status page without scanning does not touch the radio.
void nxb_wifi_closed(void) {
    auto generation = ++picker_generation;
    if (!s_cfg_by_picker.load()) return;
    if (xTaskCreatePinnedToCoreWithCaps(close_picker_task, "nx_close", 6144, reinterpret_cast<void*>(generation),
                                        2, nullptr, 0, MALLOC_CAP_SPIRAM) != pdPASS)
        Application::GetInstance().Schedule([generation]() { close_picker(generation); });
}
bool nxb_wifi_connected(void) { return ui_wifi && ui_wifi->IsConnected(); }
}

/* ---------------------------------------------------------------- weather and calendar for the clock pages */
// Weather: every 30 minutes while the assistant is connected and idle, the location from the internet connection
// (ip-api.com) and the weather there (open-meteo.com, no key). Plain HTTP (no TLS memory on the board), and only once
// the assistant's own TLS connection is up: at start-up the two together ran internal RAM out.
// Calendar: the NOCTIS bridge (server/noctis_bridge.py) publishes this board's next events to its private ntfy.sh topic
// whenever they change. The board reads the latest list with one short request when the clock pages are opened, after
// a conversation (the assistant may have changed the calendar) and every 30 minutes. A connection held open to wait
// for changes cost more internal RAM than the assistant could spare (its MQTT task then couldn't start).
// Serialize short background HTTP requests so events_task and feeds_task never hold two sockets
// open at once (which dropped internal SRAM from ~16 KB to <1 KB during concurrent fetches).
static std::mutex s_feed_http_mu;

static std::string feed_auth_header(const std::string& topic) {
    if (topic.empty() || !bedside::secret_is_valid()) return {};
    int64_t ts = static_cast<int64_t>(time(nullptr));
    char msg[160];
    int n = snprintf(msg, sizeof msg, "feed:%s:%lld", topic.c_str(), static_cast<long long>(ts));
    if (n <= 0 || n >= static_cast<int>(sizeof msg)) return {};
    uint8_t mac[32] = {};
    size_t ml = 0;
    psa_crypto_init();
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_HMAC);
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_SIGN_MESSAGE);
    psa_set_key_algorithm(&attr, PSA_ALG_HMAC(PSA_ALG_SHA_256));
    psa_key_id_t key = 0;
    if (psa_import_key(&attr, bedside::secret_bytes(), 32, &key) != PSA_SUCCESS) return {};
    psa_status_t st = psa_mac_compute(key, PSA_ALG_HMAC(PSA_ALG_SHA_256),
                                      reinterpret_cast<const uint8_t*>(msg), static_cast<size_t>(n),
                                      mac, sizeof mac, &ml);
    psa_destroy_key(key);
    if (st != PSA_SUCCESS || ml != 32) return {};
    char sig_hex[65];
    for (int i = 0; i < 32; i++) snprintf(sig_hex + i * 2, 3, "%02x", mac[i]);
    char hdr[96];
    snprintf(hdr, sizeof hdr, "%lld.%s", static_cast<long long>(ts), sig_hex);
    return std::string(hdr);
}

#include "relay_link.inc"

static int feed_get(const std::string& url, std::string& body, int64_t* utc = nullptr) {
    std::lock_guard<std::mutex> lock(s_feed_http_mu);
    if (is_relay(url)) {
        // Per-board HMAC auth ONLY for our relay URLs, never third-party weather/geoip URLs.
        std::string auth;
        if (bedside::secret_is_valid()) {
            const size_t prefix_len = strlen(kRelayPrefix);
            size_t end = url.find_first_of("/?#", prefix_len);
            auth = feed_auth_header(url.substr(prefix_len, end == std::string::npos ? std::string::npos : end - prefix_len));
        }
        return relay_request_locked("GET", url, auth, nullptr, 30000, body, utc);
    }
    relay_close_locked();                                   // never two sockets at once
    auto http = Board::GetInstance().GetNetwork()->CreateHttp(0);
    if (!http) return -1;
    http->SetTimeout(30000);
    if (!http->Open("GET", url)) return -1;
    auto status = http->GetStatusCode();
    int code = status ? *status : -1;
    if (utc) *utc = noctis_clock::http_date(http->GetResponseHeader("date").c_str());
    body = http->ReadAll();
    http->Close();
    return code;
}

static const char* wmo_text(int c) {
    if (c == 0) return "Clear";
    if (c <= 2) return "Partly cloudy";
    if (c == 3) return "Cloudy";
    if (c <= 48) return "Fog";
    if (c <= 57) return "Drizzle";
    if (c <= 67) return "Rain";
    if (c <= 77) return "Snow";
    if (c <= 82) return "Showers";
    if (c <= 86) return "Snow showers";
    return "Thunderstorm";
}

static bool assistant_idle() { return Application::GetInstance().GetDeviceState() == kDeviceStateIdle; }

// NOCTIS merge: opening a TLS connection is expensive on the S3. Defer
// routine requests until touch settles. Never interrupt a reply or a call.
extern "C" bool noctis_recent_touch(void);
static void wait_for_quiet_ui() {
    while (noctis_recent_touch()) vTaskDelay(pdMS_TO_TICKS(100));
}

static void feeds_task(void*) {
    float lat = 0, lon = 0;
    char city[24] = "";
    int round = 0;
    vTaskDelay(pdMS_TO_TICKS(10000));                      // the UI is up by then
    for (;; round++) {
        wait_for_quiet_ui();
        // online, the assistant connected (it has been idle once) and not in a conversation
        if (!WifiManager::GetInstance().IsConnected() || !assistant_idle() || noctis_update_busy()) { vTaskDelay(pdMS_TO_TICKS(5000)); round = -1; continue; }
        if (round == 0) {                                   // first time online: let the assistant finish connecting
            static bool settled;
            if (!settled) { settled = true; vTaskDelay(pdMS_TO_TICKS(30000)); round = -1; continue; }
        }
        std::string body;
        if (!city[0] || round % 36 == 0) {                 // where we are: at start, then every 3 hours (HTTPS)
            if (feed_get(NOCTIS_GEOIP_URL, body) == 200) {
                cJSON* j = cJSON_Parse(body.c_str());
                const char* c = j ? cJSON_GetStringValue(cJSON_GetObjectItem(j, "city")) : nullptr;
                if (c) {
                    snprintf(city, sizeof city, "%s", c);
                    cJSON* lat_j = cJSON_GetObjectItem(j, "latitude");
                    if (!lat_j) lat_j = cJSON_GetObjectItem(j, "lat");
                    cJSON* lon_j = cJSON_GetObjectItem(j, "longitude");
                    if (!lon_j) lon_j = cJSON_GetObjectItem(j, "lon");
                    lat = static_cast<float>(cJSON_GetNumberValue(lat_j));
                    lon = static_cast<float>(cJSON_GetNumberValue(lon_j));
                    lvgl_port_lock(0);
                    nx_settings* st = nx_os_settings();
                    if (strcmp(st->city, city)) { snprintf(st->city, sizeof st->city, "%s", city); st->lat = lat; st->lon = lon; nx_os_settings_changed(false); }
                    lvgl_port_unlock();
                }
                cJSON_Delete(j);
            }
        }
        if (city[0] && round % 6 == 0) {                  // the weather: every 30 minutes (HTTPS, optional base/key override)
            char url[320];
            if (NOCTIS_WEATHER_API_KEY[0]) {
                snprintf(url, sizeof url, "%s?latitude=%.3f&longitude=%.3f"
                         "&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=1&apikey=%s",
                         NOCTIS_WEATHER_BASE_URL, lat, lon, NOCTIS_WEATHER_API_KEY);
            } else {
                snprintf(url, sizeof url, "%s?latitude=%.3f&longitude=%.3f"
                         "&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=1",
                         NOCTIS_WEATHER_BASE_URL, lat, lon);
            }
            int64_t utc = 0;
            if (feed_get(url, body, &utc) == 200) {
                const int64_t replied = esp_timer_get_time();
                cJSON* j = cJSON_Parse(body.c_str());
                // The clock itself holds local time (TZ stays UTC0): put right a drift and follow summer and winter time.
                static noctis_clock::Zone zone;
                const cJSON* off = j ? cJSON_GetObjectItem(j, "utc_offset_seconds") : nullptr;
                if (cJSON_IsNumber(off)) {
                    struct timeval now_tv;
                    gettimeofday(&now_tv, nullptr);
                    const int64_t add = noctis_clock::correction(zone, cJSON_GetStringValue(cJSON_GetObjectItem(j, "timezone")),
                                                                 static_cast<int>(off->valuedouble),
                                                                 utc ? utc + (esp_timer_get_time() - replied) / 1000000 : 0, now_tv.tv_sec);
                    if (add) {
                        now_tv.tv_sec += add;
                        NoctisSyncClock(now_tv);
                        ESP_LOGI(TAG, "clock corrected by %lld s", static_cast<long long>(add));
                    }
                }
                cJSON* cur = j ? cJSON_GetObjectItem(j, "current") : nullptr;
                cJSON* day = j ? cJSON_GetObjectItem(j, "daily") : nullptr;
                if (cur && day) {
                    float t = static_cast<float>(cJSON_GetNumberValue(cJSON_GetObjectItem(cur, "temperature_2m")));
                    int code = static_cast<int>(cJSON_GetNumberValue(cJSON_GetObjectItem(cur, "weather_code")));
                    cJSON* hi = cJSON_GetArrayItem(cJSON_GetObjectItem(day, "temperature_2m_max"), 0);
                    cJSON* lo = cJSON_GetArrayItem(cJSON_GetObjectItem(day, "temperature_2m_min"), 0);
                    lvgl_port_lock(0);
                    nx_os_set_weather(true, t, wmo_text(code), hi ? static_cast<float>(hi->valuedouble) : t, lo ? static_cast<float>(lo->valuedouble) : t);
                    lvgl_port_unlock();
                }
                cJSON_Delete(j);
            }
        }
        vTaskDelay(pdMS_TO_TICKS(5 * 60 * 1000));
    }
}

// {"linked":..,"events":[{"start":"YYYY-MM-DD HH:MM","allday":..,"title":..}]} -> the clock's "Up next" page
static std::atomic<int> s_cal_state{-1};    // hal_calendar_link: -1 unknown, 0 not linked, 1 linked
static char s_cal_url[200], s_cal_account[64];
static std::atomic<bool> s_cal_watch{false}, s_cal_unlink{false};

static void apply_events(const char* json) {
    static nx_event ev[8];
    cJSON* j = cJSON_Parse(json);
    if (!j) return;
    bool linked = cJSON_IsTrue(cJSON_GetObjectItem(j, "linked"));
    const char* url = cJSON_GetStringValue(cJSON_GetObjectItem(j, "connect_url"));
    const char* who = cJSON_GetStringValue(cJSON_GetObjectItem(j, "account"));
    snprintf(s_cal_url, sizeof s_cal_url, "%s", url && !linked ? url : "");
    snprintf(s_cal_account, sizeof s_cal_account, "%s", who && linked ? who : "");
    s_cal_state = linked ? 1 : 0;
    int n = 0;
    cJSON* e;
    cJSON_ArrayForEach(e, cJSON_GetObjectItem(j, "events")) {
        if (n == 8) break;
        const char* start = cJSON_GetStringValue(cJSON_GetObjectItem(e, "start"));   // local "YYYY-MM-DD HH:MM"
        const char* title = cJSON_GetStringValue(cJSON_GetObjectItem(e, "title"));
        struct tm tm = {};
        if (!start || sscanf(start, "%d-%d-%d %d:%d", &tm.tm_year, &tm.tm_mon, &tm.tm_mday, &tm.tm_hour, &tm.tm_min) < 3) continue;
        tm.tm_year -= 1900; tm.tm_mon -= 1; tm.tm_isdst = -1;
        ev[n].start = mktime(&tm);                          // the board keeps local time as its clock
        ev[n].allday = cJSON_IsTrue(cJSON_GetObjectItem(e, "allday"));
        snprintf(ev[n].title, sizeof ev[n].title, "%s", title ? title : "Event");
        n++;
    }
    cJSON_Delete(j);
    lvgl_port_lock(0);
    nx_settings* st = nx_os_settings();
    const char* mark = linked ? "noctis-bridge" : "";       // the page says "Nothing planned" rather than "No calendar linked"
    if (strcmp(st->ics_url, mark)) snprintf(st->ics_url, sizeof st->ics_url, "%s", mark);
    nx_os_set_events(ev, n);
    lvgl_port_unlock();
    ESP_LOGI(TAG, "calendar: %d upcoming events", n);
}

// Derive calendar feed topic via HMAC-SHA256(board_secret, mac) so bare MAC never reveals or grants access to the topic.
static std::string feed_topic() {
    if (!bedside::secret_is_valid()) return {};
    std::string m;
    for (char c : SystemInfo::GetMacAddress()) if (isxdigit(static_cast<unsigned char>(c))) m += static_cast<char>(tolower(static_cast<unsigned char>(c)));
    uint8_t h[32] = {};
    size_t hl = 0;
    psa_crypto_init();
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_HMAC);
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_SIGN_MESSAGE);
    psa_set_key_algorithm(&attr, PSA_ALG_HMAC(PSA_ALG_SHA_256));
    psa_key_id_t key = 0;
    if (psa_import_key(&attr, bedside::secret_bytes(), 32, &key) != PSA_SUCCESS) return {};
    psa_mac_compute(key, PSA_ALG_HMAC(PSA_ALG_SHA_256), reinterpret_cast<const uint8_t*>(m.data()), m.size(), h, sizeof h, &hl);
    psa_destroy_key(key);
    char hex[25];
    for (int i = 0; i < 12; i++) snprintf(hex + i * 2, 3, "%02x", h[i]);
    return std::string("noctis-") + hex;
}

static std::string feed_sign_cmd(const char* cmd, int64_t ts) {
    if (!bedside::secret_is_valid()) return {};
    char msg[128];
    int n = snprintf(msg, sizeof msg, "%s:%lld", cmd, static_cast<long long>(ts));
    if (n <= 0 || n >= static_cast<int>(sizeof msg)) return {};
    uint8_t mac[32] = {};
    size_t ml = 0;
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_HMAC);
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_SIGN_MESSAGE);
    psa_set_key_algorithm(&attr, PSA_ALG_HMAC(PSA_ALG_SHA_256));
    psa_key_id_t key = 0;
    if (psa_import_key(&attr, bedside::secret_bytes(), 32, &key) != PSA_SUCCESS) return {};
    psa_status_t st = psa_mac_compute(key, PSA_ALG_HMAC(PSA_ALG_SHA_256), reinterpret_cast<const uint8_t*>(msg), static_cast<size_t>(n), mac, sizeof mac, &ml);
    psa_destroy_key(key);
    if (st != PSA_SUCCESS || ml != 32) return {};
    char sig_hex[65];
    for (int i = 0; i < 32; i++) snprintf(sig_hex + i * 2, 3, "%02x", mac[i]);
    char out[224];
    snprintf(out, sizeof out, "{\"cmd\":\"%s\",\"ts\":%lld,\"sig\":\"%s\"}", cmd, static_cast<long long>(ts), sig_hex);
    return std::string(out);
}

static TaskHandle_t s_events_task;

extern "C" void noctis_feeds_kick(void) {
    if (s_events_task) xTaskNotifyGive(s_events_task);
}

extern "C" int hal_calendar_link(char* url, size_t n) {
    int st = s_cal_state;
    if (n) {                                    // callers that only want the state pass a small buffer
        const char* src = st == 0 ? s_cal_url : "";
        size_t k = strnlen(src, n - 1);
        memcpy(url, src, k);
        url[k] = 0;
    }
    return st;
}

extern "C" void hal_calendar_watch(bool on) {
    s_cal_watch = on;
    if (on) noctis_feeds_kick();
}

extern "C" const char* hal_calendar_account(void) { return s_cal_account; }

// Settings > Google Calendar > Disconnect: the bridge listens on this board's topic + "-cmd" (it can't be reached
// directly) and publishes the unlinked state back on the feed
extern "C" void hal_calendar_disconnect(void) {
    s_cal_unlink = true;
    noctis_feeds_kick();
}

static bool feed_post(const std::string& url, const char* body) {   // only ever to our cloud
    std::lock_guard<std::mutex> lock(s_feed_http_mu);
    std::string reply;
    return relay_request_locked("POST", url, {}, body, 8000, reply, nullptr) == 200;
}

#include "night_transport.inc"

static void events_task(void*) {
    std::string topic = feed_topic();
    std::string url = std::string(NOCTIS_RELAY) + topic + "/json?poll=1&since=latest";
    bool settled = false;
    bool calendar_due = true;
    int64_t deferred_at = 0;
    for (;;) {
        // online and the assistant connected (its own TLS start-up needs the memory first), not in a conversation
        if (!WifiManager::GetInstance().IsConnected() || noctis_update_busy()) { relay_hold(false); vTaskDelay(pdMS_TO_TICKS(2000)); continue; }
        if (!assistant_idle()) { relay_hold(false); vTaskDelay(pdMS_TO_TICKS(500)); continue; }
        if (s_cal_unlink && !topic.empty()) {
            std::string cmd_body = feed_sign_cmd("calendar_disconnect", static_cast<int64_t>(time(nullptr)));
            if (!cmd_body.empty() && feed_post(std::string(NOCTIS_RELAY) + topic + "-cmd", cmd_body.c_str())) s_cal_unlink = false;
            ESP_LOGI(TAG, "calendar: disconnect %s", s_cal_unlink ? "not sent (retrying)" : "sent to the bridge");
        }
        if (!settled) { settled = true; if (!s_cal_watch) { vTaskDelay(pdMS_TO_TICKS(4000)); continue; } }
        // Do not block an active phone exchange or Calendar linking.
        // Keep the request pending and recheck connectivity after a delay.
        if (!s_cal_watch && !bedside::interacting() && noctis_recent_touch()) {
            const auto now = esp_timer_get_time();
            if (!deferred_at) deferred_at = now;
            if (now - deferred_at < 15000000LL) {  // cap delay for a newly opened phone
                vTaskDelay(pdMS_TO_TICKS(100));
                continue;
            }
        }
        deferred_at = 0;
        bedside::poll();
        static int64_t next_calendar;
        if (!calendar_due && !s_cal_watch && esp_timer_get_time() < next_calendar) {
            calendar_due = ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(bedside::pollGapMs()));
            continue;
        }
        // Leave a pending calendar fetch queued while the user is tapping.
        // Continue polling for phone commands even in a prolonged burst.
        if (!s_cal_watch && noctis_recent_touch()) {
            calendar_due = true;
            ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(2000));
            continue;
        }
        if (!assistant_idle() || noctis_update_busy()) continue;
        next_calendar = esp_timer_get_time() + 1800000000LL;
        std::string body;
        if (!topic.empty() && feed_get(url, body) == 200) {
            size_t pos = 0;
            while (pos < body.size()) {                     // one JSON object per line; the last message wins
                size_t nl = body.find('\n', pos);
                std::string line = body.substr(pos, nl == std::string::npos ? std::string::npos : nl - pos);
                pos = nl == std::string::npos ? body.size() : nl + 1;
                cJSON* j = cJSON_Parse(line.c_str());
                const char* ev = j ? cJSON_GetStringValue(cJSON_GetObjectItem(j, "event")) : nullptr;
                const char* msg = j ? cJSON_GetStringValue(cJSON_GetObjectItem(j, "message")) : nullptr;
                if (ev && msg && !strcmp(ev, "message")) {
                    // Decrypt AES-256-GCM calendar feed payload using board secret + topic AAD.
                    std::string plain = bedside::crypt(false, topic, msg);
                    if (!plain.empty()) apply_events(plain.c_str());
                    else ESP_LOGW(TAG, "calendar: dropped unauthenticated or corrupt feed payload");
                }
                cJSON_Delete(j);
            }
        }
        calendar_due = ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(bedside::pollGapMs()));   // until asked, or 30 minutes
    }
}

// Boot history ("black box"): why each of the last 8 starts happened and how long the run before lasted.
// Printed at every boot, so a power-off can be diagnosed later over USB.
// "power on" also covers the ESP32's EN pin (the USB serial chip's reset line, or the power chip resetting it), so each
// start also keeps the AXP2101 power chip's record of why it last switched its outputs off (reg 0x21).
struct boot_rec { uint8_t reason; uint8_t pmic_off; uint16_t up_min; };
static boot_rec s_boots[8];

static void pmic_bits(uint8_t v, const char* const* names, int n, char* out, size_t len) {
    out[0] = 0;
    for (int b = 0; b < n; b++)
        if (v & (1 << b)) snprintf(out + strlen(out), len - strlen(out), "%s%s", out[0] ? ", " : "", names[b]);
    if (!out[0]) snprintf(out, len, "nothing recorded");
}

static std::atomic<bool> s_boots_dirty{false};

static void boots_save(void) {
    nvs_handle_t h;
    if (nvs_open("noctis_diag", NVS_READWRITE, &h) != ESP_OK) return;
    nvs_set_blob(h, "boots", s_boots, sizeof s_boots);
    nvs_commit(h);
    nvs_close(h);
}

static void boots_flush_if_dirty(void) {
    if (s_boots_dirty.exchange(false, std::memory_order_acq_rel)) {
        boots_save();
    }
}

static void boots_start(void) {
    static const char* const R[] = {"unknown", "power on", "external pin", "software restart", "crash (panic)", "interrupt watchdog",
                                    "task watchdog", "other watchdog", "deep sleep", "BROWNOUT (voltage dip)", "SDIO", "USB", "JTAG", "eFuse", "power glitch", "CPU lockup"};
    nvs_handle_t h;
    size_t n = sizeof s_boots;
    if (nvs_open("noctis_diag", NVS_READONLY, &h) == ESP_OK) { nvs_get_blob(h, "boots", s_boots, &n); nvs_close(h); }
    // AXP2101: 0x00 status (bit5 VBUS good, bit3 battery present), 0x20 what switched it on, 0x21 what last switched it off
    static const char* const ON[] = {"power key", "IRQ pin", "USB power plugged in", "battery charging", "battery inserted", "EN mode"};
    static const char* const OFF[] = {"power key held", "software", "power key (EN mode)", "VSYS too low",
                                      "USB voltage too high", "3.3 V rail too low (overload)", "3.3 V rail too high", "overheating"};
    uint8_t st0 = 0, on = 0, off = 0;
    esp_err_t e_st0 = board_i2c_read_reg(0x34, 0x00, &st0, 1);
    esp_err_t e_on = board_i2c_read_reg(0x34, 0x20, &on, 1);
    esp_err_t e_off = board_i2c_read_reg(0x34, 0x21, &off, 1);
    if (e_st0 != ESP_OK) { st0 = 0; ESP_LOGW("BOOTLOG", "AXP2101 reg 0x00 read failed: %s", esp_err_to_name(e_st0)); }
    if (e_on != ESP_OK)  { on = 0;  ESP_LOGW("BOOTLOG", "AXP2101 reg 0x20 read failed: %s", esp_err_to_name(e_on)); }
    if (e_off != ESP_OK) { off = 0; ESP_LOGW("BOOTLOG", "AXP2101 reg 0x21 read failed: %s", esp_err_to_name(e_off)); }
    memmove(&s_boots[1], &s_boots[0], sizeof s_boots - sizeof s_boots[0]);
    s_boots[0] = {static_cast<uint8_t>(esp_reset_reason()), off, 0};
    boots_save();
    char b1[96];
    for (int i = 7; i >= 1; i--) {   // oldest first; each run, then how the next start happened
        if (!s_boots[i].reason) continue;
        int r = s_boots[i].reason < 16 ? s_boots[i].reason : 0;
        pmic_bits(s_boots[i].pmic_off, OFF, 8, b1, sizeof b1);
        ESP_LOGW("BOOTLOG", "run -%d: started by %s (power chip's last off: %s), ran %u min", i, R[r], b1, s_boots[i].up_min);
    }
    ESP_LOGW("BOOTLOG", "this start: %s", R[s_boots[0].reason < 16 ? s_boots[0].reason : 0]);
    pmic_bits(on, ON, 6, b1, sizeof b1);
    ESP_LOGW("BOOTLOG", "power chip: on by %s; USB power %s, battery %s", b1, (st0 & 0x20) ? "good" : "NOT good",
             (st0 & 0x08) ? "present" : "none");
    pmic_bits(off, OFF, 8, b1, sizeof b1);
    ESP_LOGW("BOOTLOG", "power chip: last switched off by %s", b1);
#ifdef NOCTIS_DIAG_HDRCHK
    // Header check: the screen's setup lines (EXIO0 CS, EXIO1 SDA, EXIO2 SCK) come out on H3 pins 6/8/10.
    // Gated behind NOCTIS_DIAG_HDRCHK so customer boots never toggle live LCD SPI pins.
    {
        uint8_t reg = 0x01, out = 0, cfg = 0, in = 0;
        board_i2c_read_reg(0x20, 0x01, &out, 1);
        board_i2c_read_reg(0x20, 0x03, &cfg, 1);
        board_i2c_read_reg(0x20, 0x00, &in, 1);
        ESP_LOGW("HDRCHK", "expander out=%02X cfg=%02X in=%02X (CS=EXIO0 should read 1)", out, cfg, in);
        uint8_t c2[2] = {0x03, static_cast<uint8_t>(cfg & ~0x07)};   // EXIO0-2 as outputs for the test
        board_i2c_write(0x20, c2, 2);
        static const uint8_t pat[] = {0x00, 0x02, 0x04, 0x06};
        for (uint8_t p : pat) {
            uint8_t o = (out & ~0x06) | p | 0x01, w[2] = {reg, o};
            board_i2c_write(0x20, w, 2);
            vTaskDelay(pdMS_TO_TICKS(2));
            board_i2c_read_reg(0x20, 0x00, &in, 1);
            ESP_LOGW("HDRCHK", "drive CS=1 SDA=%d SCK=%d -> read CS=%d SDA=%d SCK=%d%s", (p >> 1) & 1, (p >> 2) & 1,
                     in & 1, (in >> 1) & 1, (in >> 2) & 1, ((in & 0x07) == (o & 0x07)) ? "" : "  <-- MISMATCH (short on the header?)");
        }
        uint8_t w[2] = {reg, out};
        board_i2c_write(0x20, w, 2);
        c2[1] = cfg;
        board_i2c_write(0x20, c2, 2);
    }
#endif
    // Track uptime in RAM to avoid NVS flash wear (~262,800 writes/yr at 2 min).
    // Persist only on boot (above), graceful shutdown, after the first hour and then every 12 hours.
    esp_register_shutdown_handler([]() {
        s_boots[0].up_min = static_cast<uint16_t>(std::min<int64_t>(esp_timer_get_time() / 60000000, 65535));
        boots_save();
    });
    esp_timer_create_args_t a = {};
    a.callback = [](void*) {
        static uint16_t s_last_saved_min = 0;
        uint16_t cur_min = static_cast<uint16_t>(std::min<int64_t>(esp_timer_get_time() / 60000000, 65535));
        s_boots[0].up_min = cur_min;
        // Once after an hour, then twice a day: each write to flash can make the picture jump.
        if (cur_min - s_last_saved_min >= (s_last_saved_min ? 720 : 60)) {
            s_last_saved_min = cur_min;
            // Never block the shared esp_timer task with NVS I/O; flush on the internal-RAM LVGL task.
            s_boots_dirty.store(true, std::memory_order_release);
        }
    };
    a.name = "bootlog";
    esp_timer_handle_t t;
    if (esp_timer_create(&a, &t) == ESP_OK) esp_timer_start_periodic(t, 60ULL * 60ULL * 1000000ULL);
}

// the hub's SHT40 (0x44) feeds the Bedroom page; no sensor, no page
static void room_task(void*) {
    vTaskDelay(pdMS_TO_TICKS(15000));   // after the UI is up
    for (;;) {
        bool ok = false;
        float tc = 0, rh = 0;
        if (board_i2c_probe(0x44)) {
            uint8_t cmd = 0xFD, d[6];   // high precision measurement
            if (board_i2c_write(0x44, &cmd, 1) == ESP_OK) {
                vTaskDelay(pdMS_TO_TICKS(12));
                if (board_i2c_read(0x44, d, 6) == ESP_OK) {
                    tc = -45 + 175.0f * ((d[0] << 8) | d[1]) / 65535.0f;
                    rh = std::clamp(-6 + 125.0f * ((d[3] << 8) | d[4]) / 65535.0f, 0.0f, 100.0f);
                    ok = true;
                }
            }
        }
        lvgl_port_lock(0);
        nx_os_set_room(ok, tc, rh);
        lvgl_port_unlock();
        vTaskDelay(pdMS_TO_TICKS(ok ? 60000 : 300000));
    }
}

extern "C" void noctis_feeds_start(void) {
    // stacks in PSRAM: internal RAM is short while the assistant is connected
    boots_start();
    xTaskCreatePinnedToCoreWithCaps(room_task, "noctis_room", 3072, nullptr, 2, nullptr, 0, MALLOC_CAP_SPIRAM);
    xTaskCreatePinnedToCoreWithCaps(feeds_task, "noctis_feeds", 8192, nullptr, 2, nullptr, 0, MALLOC_CAP_SPIRAM);
    xTaskCreatePinnedToCoreWithCaps(events_task, "noctis_events", 12288, nullptr, 2, &s_events_task, 0, MALLOC_CAP_SPIRAM);
}
