/* SleepOS firmware entry point (Waveshare ESP32-S3-Touch-LCD-4B). */
#include "esp_log.h"
#include "bsp/esp-bsp.h"
#include "board.h"
#include "noctis.h"

static const char *TAG = "sleepos";

void app_main(void)
{
    board_init();
    if (!display_start()) {
        ESP_LOGE(TAG, "display start failed");
        return;
    }
    board_backlight(0, 0);                    /* dark until the first frame, then fade in */

    bsp_display_lock(0);
    noctis_start();
    bsp_display_unlock();
    devcon_start();
    ESP_LOGI(TAG, "SleepOS %s running", SLEEPOS_VERSION);
}
