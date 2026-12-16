/* SleepOS hardware layer for the Waveshare ESP32-S3-Touch-LCD-4B.
 * Clock: PCF85063 RTC on I2C, kept in sync with the system clock.
 * Sound: ES8311 codec + amp, mic: ES7210, both on I2S at 16 kHz / 16 bit / stereo.
 * Backlight: LEDC on GPIO 4 (set up by the BSP, faded here). Settings: NVS. Motor: hub v9 on GPIO 19. */
#include <math.h>
#include <string.h>
#include <sys/time.h>
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_heap_caps.h"
#include "nvs_flash.h"
#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/ledc.h"
#include "esp_codec_dev.h"
#include "bsp/esp-bsp.h"
#include "board.h"
#include "hal.h"

static const char *TAG = "sleepos";

#define SR 16000
#define CH 2
#define TZ_CYPRUS "EET-2EEST,M3.5.0/3,M10.5.0/4"

/* ---------------------------------------------------------------- I2C */
#define MAX_DEV 8
static struct { uint8_t addr; i2c_master_dev_handle_t h; } devs[MAX_DEV];

static i2c_master_dev_handle_t dev(uint8_t addr)
{
    for (int i = 0; i < MAX_DEV; i++)
        if (devs[i].h && devs[i].addr == addr) return devs[i].h;
    for (int i = 0; i < MAX_DEV; i++)
        if (!devs[i].h) {
            i2c_device_config_t cfg = {
                .dev_addr_length = I2C_ADDR_BIT_LEN_7,
                .device_address = addr,
                .scl_speed_hz = 400000,
            };
            if (i2c_master_bus_add_device(bsp_i2c_get_handle(), &cfg, &devs[i].h) != ESP_OK) return NULL;
            devs[i].addr = addr;
            return devs[i].h;
        }
    return NULL;
}

bool board_i2c_probe(uint8_t addr) { return i2c_master_probe(bsp_i2c_get_handle(), addr, 30) == ESP_OK; }

esp_err_t board_i2c_read_reg(uint8_t addr, uint8_t reg, uint8_t *buf, size_t len)
{
    i2c_master_dev_handle_t h = dev(addr);
    return h ? i2c_master_transmit_receive(h, &reg, 1, buf, len, 100) : ESP_FAIL;
}

esp_err_t board_i2c_write(uint8_t addr, const uint8_t *buf, size_t len)
{
    i2c_master_dev_handle_t h = dev(addr);
    return h ? i2c_master_transmit(h, buf, len, 100) : ESP_FAIL;
}

esp_err_t board_i2c_read(uint8_t addr, uint8_t *buf, size_t len)
{
    i2c_master_dev_handle_t h = dev(addr);
    return h ? i2c_master_receive(h, buf, len, 100) : ESP_FAIL;
}

/* ---------------------------------------------------------------- RTC (PCF85063 at 0x51) */
#define RTC_ADDR 0x51
static uint8_t bcd2bin(uint8_t v) { return (v >> 4) * 10 + (v & 0x0F); }
static uint8_t bin2bcd(int v) { return (uint8_t)(((v / 10) << 4) | (v % 10)); }

bool board_rtc_read(struct tm *t)
{
    uint8_t r[7];
    if (board_i2c_read_reg(RTC_ADDR, 0x04, r, 7) != ESP_OK) return false;
    if (r[0] & 0x80) return false;                    /* oscillator stopped: time not valid */
    memset(t, 0, sizeof *t);
    t->tm_sec = bcd2bin(r[0] & 0x7F);
    t->tm_min = bcd2bin(r[1] & 0x7F);
    t->tm_hour = bcd2bin(r[2] & 0x3F);
    t->tm_mday = bcd2bin(r[3] & 0x3F);
    t->tm_wday = r[4] & 0x07;
    t->tm_mon = bcd2bin(r[5] & 0x1F) - 1;
    t->tm_year = bcd2bin(r[6]) + 100;
    t->tm_isdst = -1;
    return t->tm_year >= 125;
}

bool board_rtc_write(const struct tm *t)
{
    uint8_t w[8] = { 0x04, bin2bcd(t->tm_sec), bin2bcd(t->tm_min), bin2bcd(t->tm_hour), bin2bcd(t->tm_mday),
                     (uint8_t)(t->tm_wday & 7), bin2bcd(t->tm_mon + 1), bin2bcd(t->tm_year % 100) };
    return board_i2c_write(RTC_ADDR, w, sizeof w) == ESP_OK;
}

static void set_system_time(struct tm *t)
{
    struct timeval tv = { .tv_sec = mktime(t), .tv_usec = 0 };
    settimeofday(&tv, NULL);
}

static void clock_init(void)
{
    setenv("TZ", TZ_CYPRUS, 1);
    tzset();
    struct tm t;
    if (board_rtc_read(&t)) {
        set_system_time(&t);
        ESP_LOGI(TAG, "clock from RTC: %02d:%02d:%02d %d/%d/%d", t.tm_hour, t.tm_min, t.tm_sec, t.tm_mday, t.tm_mon + 1, t.tm_year + 1900);
        return;
    }
    /* RTC empty: start from the time this firmware was built */
    static const char *mon = "JanFebMarAprMayJunJulAugSepOctNovDec";
    char m[4] = { 0 };
    int d, y, hh, mm, ss;
    sscanf(__DATE__, "%3s %d %d", m, &d, &y);
    sscanf(__TIME__, "%d:%d:%d", &hh, &mm, &ss);
    memset(&t, 0, sizeof t);
    t.tm_mon = (int)((strstr(mon, m) - mon) / 3);
    t.tm_mday = d;
    t.tm_year = y - 1900;
    t.tm_hour = hh;
    t.tm_min = mm;
    t.tm_sec = ss;
    t.tm_isdst = -1;
    set_system_time(&t);
    board_rtc_write(&t);
    ESP_LOGW(TAG, "RTC not set, using build time");
}

/* ---------------------------------------------------------------- audio */
enum { A_CHIME, A_TONE, A_SWEEP, A_PLAYBACK };
typedef struct { uint8_t kind, vol; uint16_t freq, ms; } audio_cmd_t;

static esp_codec_dev_handle_t spk, mic;
static QueueHandle_t audio_q;
static volatile bool audio_abort;
static int16_t *rec_buf;
static size_t rec_len, rec_cap, rec_pos;
static volatile bool rec_on, mic_mon;
static volatile float mic_db = -90;

static void out_frames(int16_t *buf, int frames)
{
    if (!audio_abort) esp_codec_dev_write(spk, buf, frames * CH * sizeof(int16_t));
}

/* a soft bell: fast attack, slow decay, a little second harmonic */
static void bell(float f, float dur, float amp)
{
    int16_t buf[256 * CH];
    int total = (int)(dur * SR);
    float ph = 0, inc = 2.0f * (float)M_PI * f / SR;
    for (int n = 0; n < total && !audio_abort;) {
        int k = total - n < 256 ? total - n : 256;
        for (int i = 0; i < k; i++, n++) {
            float t = (float)n / SR;
            float env = (t < 0.006f ? t / 0.006f : expf(-(t - 0.006f) / 0.28f));
            float s = amp * env * (sinf(ph) + 0.22f * sinf(2 * ph) + 0.08f * sinf(3 * ph));
            ph += inc;
            if (ph > 2 * (float)M_PI) ph -= 2 * (float)M_PI;
            int16_t v = (int16_t)(s * 32767);
            buf[i * 2] = buf[i * 2 + 1] = v;
        }
        out_frames(buf, k);
    }
}

static void tone(float f0, float f1, int ms, float amp)
{
    int16_t buf[256 * CH];
    int total = SR * ms / 1000, fade = SR / 100;
    float ph = 0;
    for (int n = 0; n < total && !audio_abort;) {
        int k = total - n < 256 ? total - n : 256;
        for (int i = 0; i < k; i++, n++) {
            float x = (float)n / total;
            float f = f0 * powf(f1 / f0, x);              /* exponential sweep when f1 != f0 */
            float env = n < fade ? (float)n / fade : (total - n < fade ? (float)(total - n) / fade : 1);
            int16_t v = (int16_t)(amp * env * sinf(ph) * 32767);
            ph += 2.0f * (float)M_PI * f / SR;
            if (ph > 2 * (float)M_PI) ph -= 2 * (float)M_PI;
            buf[i * 2] = buf[i * 2 + 1] = v;
        }
        out_frames(buf, k);
    }
}

static void playback(void)
{
    int16_t buf[256 * CH];
    for (size_t n = 0; n < rec_len && !audio_abort;) {
        int k = rec_len - n < 256 ? (int)(rec_len - n) : 256;
        for (int i = 0; i < k; i++, n++) buf[i * 2] = buf[i * 2 + 1] = rec_buf[n];
        out_frames(buf, k);
    }
}

static void silence(int ms)
{
    int16_t buf[256 * CH] = { 0 };
    for (int n = 0; n < SR * ms / 1000; n += 256) out_frames(buf, 256);
}

static void audio_task(void *arg)
{
    (void)arg;
    audio_cmd_t c;
    for (;;) {
        xQueueReceive(audio_q, &c, portMAX_DELAY);
        audio_abort = false;
        esp_codec_dev_set_out_vol(spk, c.vol);
        bsp_audio_poweramp_enable(true);
        switch (c.kind) {
        case A_CHIME:
            bell(880.0f, 0.42f, 0.30f);
            bell(1318.5f, 0.95f, 0.26f);
            break;
        case A_TONE: tone(c.freq, c.freq, c.ms, 0.35f); break;
        case A_SWEEP: tone(150, 6000, 3500, 0.30f); break;
        case A_PLAYBACK: playback(); break;
        }
        audio_abort = false;
        silence(60);
        if (uxQueueMessagesWaiting(audio_q) == 0) bsp_audio_poweramp_enable(false);
    }
}

static void audio_send(audio_cmd_t c)
{
    if (audio_q) xQueueSend(audio_q, &c, 0);
}

void board_chime(uint8_t vol) { audio_send((audio_cmd_t){ A_CHIME, vol, 0, 0 }); }
void board_tone(uint16_t freq, uint16_t ms, uint8_t vol) { audio_send((audio_cmd_t){ A_TONE, vol, freq, ms }); }
void board_sweep(uint8_t vol) { audio_send((audio_cmd_t){ A_SWEEP, vol, 0, 0 }); }
void board_play_recording(uint8_t vol) { if (rec_len) audio_send((audio_cmd_t){ A_PLAYBACK, vol, 0, 0 }); }

void board_sound_stop(void)
{
    if (audio_q) xQueueReset(audio_q);
    audio_abort = true;
}

static void mic_task(void *arg)
{
    (void)arg;
    static int16_t buf[512 * CH];
    for (;;) {
        if (!mic_mon && !rec_on) {
            vTaskDelay(pdMS_TO_TICKS(50));
            continue;
        }
        if (esp_codec_dev_read(mic, buf, sizeof buf) != ESP_CODEC_DEV_OK) {
            vTaskDelay(pdMS_TO_TICKS(20));
            continue;
        }
        double sum = 0;
        for (int i = 0; i < 512; i++) {
            int s = (buf[i * 2] + buf[i * 2 + 1]) / 2;
            sum += (double)s * s;
            if (rec_on && rec_pos < rec_cap) rec_buf[rec_pos++] = (int16_t)s;
        }
        float rms = sqrtf((float)(sum / 512));
        mic_db = rms < 1 ? -90 : 20 * log10f(rms / 32768.0f);
        if (rec_on && rec_pos >= rec_cap) {
            rec_on = false;
            rec_len = rec_pos;
        }
    }
}

void board_mic_monitor(bool on) { mic_mon = on; }
float board_mic_level_db(void) { return mic_db; }
bool board_mic_recording(void) { return rec_on; }
bool board_has_recording(void) { return rec_len > 0; }

bool board_mic_record(uint32_t ms)
{
    if (rec_on || !rec_buf) return false;
    size_t n = (size_t)SR * ms / 1000;
    rec_cap = n > SR * 5 ? SR * 5 : n;
    rec_pos = 0;
    rec_len = 0;
    rec_on = true;
    return true;
}

static void audio_init(void)
{
    spk = bsp_audio_codec_speaker_init();
    mic = bsp_audio_codec_microphone_init();
    if (!spk || !mic) {
        ESP_LOGE(TAG, "audio codecs not found");
        return;
    }
    esp_codec_dev_sample_info_t fs = { .sample_rate = SR, .channel = CH, .bits_per_sample = 16 };
    esp_codec_dev_open(spk, &fs);
    esp_codec_dev_open(mic, &fs);
    esp_codec_dev_set_in_gain(mic, 30.0f);
    esp_codec_dev_set_out_vol(spk, 60);
    bsp_audio_poweramp_enable(false);
    rec_buf = heap_caps_malloc(SR * 5 * sizeof(int16_t), MALLOC_CAP_SPIRAM);
    audio_q = xQueueCreate(4, sizeof(audio_cmd_t));
    xTaskCreatePinnedToCore(audio_task, "audio", 6144, NULL, 5, NULL, 0);
    xTaskCreatePinnedToCore(mic_task, "mic", 4096, NULL, 4, NULL, 0);
}

/* ---------------------------------------------------------------- motor */
static esp_timer_handle_t motor_timer;
static bool motor_ready;

static void motor_off(void *arg) { (void)arg; gpio_set_level(HUB_MOTOR_GPIO, 0); }

void board_vibrate(uint16_t ms)
{
    if (!motor_ready) {
        gpio_reset_pin(HUB_MOTOR_GPIO);
        gpio_set_direction(HUB_MOTOR_GPIO, GPIO_MODE_OUTPUT);
        const esp_timer_create_args_t a = { .callback = motor_off, .name = "motor" };
        esp_timer_create(&a, &motor_timer);
        motor_ready = true;
    }
    gpio_set_level(HUB_MOTOR_GPIO, 1);
    esp_timer_stop(motor_timer);
    esp_timer_start_once(motor_timer, (uint64_t)ms * 1000);
}

/* ---------------------------------------------------------------- init */
void board_init(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        nvs_flash_erase();
        nvs_flash_init();
    }
    bsp_i2c_init();
    clock_init();
    audio_init();
}

/* ---------------------------------------------------------------- hal.h */
void hal_get_time(struct tm *out)
{
    time_t now = time(NULL);
    localtime_r(&now, out);
}

void hal_set_time(const struct tm *t)
{
    struct tm c = *t;
    set_system_time(&c);
    time_t now = time(NULL);
    struct tm l;
    localtime_r(&now, &l);
    board_rtc_write(&l);
}

/* ---------------------------------------------------------------- backlight */
/* The BSP sets up LEDC on the backlight pin (inverted: duty 0 = full on). We drive the duty
 * ourselves so brightness changes glide instead of jumping. */
#define BL_CH ((ledc_channel_t)CONFIG_BSP_DISPLAY_BRIGHTNESS_LEDC_CH)
static int bl_percent = 100;
static bool bl_fade_ready;

void board_backlight(int percent, int fade_ms)
{
    if (percent < 0) percent = 0;
    if (percent > 100) percent = 100;
    bl_percent = percent;
    uint32_t duty = 1023u * (uint32_t)(100 - percent) / 100;
    if (!bl_fade_ready) bl_fade_ready = ledc_fade_func_install(0) == ESP_OK;
    if (bl_fade_ready) ledc_fade_stop(LEDC_LOW_SPEED_MODE, BL_CH);
    if (fade_ms > 0 && bl_fade_ready) {
        ledc_set_fade_with_time(LEDC_LOW_SPEED_MODE, BL_CH, duty, fade_ms);
        ledc_fade_start(LEDC_LOW_SPEED_MODE, BL_CH, LEDC_FADE_NO_WAIT);
    } else {
        ledc_set_duty(LEDC_LOW_SPEED_MODE, BL_CH, duty);
        ledc_update_duty(LEDC_LOW_SPEED_MODE, BL_CH);
    }
}

int board_backlight_get(void) { return bl_percent; }

void hal_backlight(uint8_t percent)
{
    int step = percent > bl_percent ? percent - bl_percent : bl_percent - percent;
    board_backlight(percent, step >= 20 ? 600 : 220);
}
void hal_sound_chime(uint8_t volume) { board_chime(volume); }
void hal_sound_stop(void) { board_sound_stop(); }
void hal_vibrate(uint16_t ms) { board_vibrate(ms); }

bool hal_settings_load(const char *key, void *buf, size_t len)
{
    nvs_handle_t h;
    if (nvs_open("sleepos", NVS_READONLY, &h) != ESP_OK) return false;
    size_t l = len;
    bool ok = nvs_get_blob(h, key, buf, &l) == ESP_OK && l == len;
    nvs_close(h);
    return ok;
}

void hal_settings_save(const char *key, const void *buf, size_t len)
{
    nvs_handle_t h;
    if (nvs_open("sleepos", NVS_READWRITE, &h) != ESP_OK) return;
    nvs_set_blob(h, key, buf, len);
    nvs_commit(h);
    nvs_close(h);
}

void hal_open_test_app(void) { app_test_open(); }
const char *hal_name(void) { return "board"; }

int hal_calendar_link(char *url, size_t n) { if (n) url[0] = 0; return -1; }
void hal_calendar_watch(bool on) { (void)on; }
const char *hal_calendar_account(void) { return ""; }
void hal_calendar_disconnect(void) {}
int hal_volume_get(void) { return 70; }
void hal_volume_set(int volume) { (void)volume; }

/* no voice assistant in this build (see ai/ for the Xiaozhi one) */
void hal_ai_toggle(void) {}
void hal_ai_talk(bool pressed) { (void)pressed; }

/* no Wi-Fi setup in this build either: the onboarding skips that step */
int hal_wifi_status(void) { return -1; }
const char *hal_wifi_name(void) { return ""; }
void hal_wifi_scan(void) {}
int hal_wifi_results(hal_wifi_net_t *out, int max) { (void)out; (void)max; return 0; }
void hal_wifi_join(const char *ssid, const char *password) { (void)ssid; (void)password; }
int hal_wifi_join_result(void) { return 0; }
void hal_wifi_setup_mode(bool on) { (void)on; }
