/* NOCTIS UI on the Xiaozhi assistant: what the bridge (nx_bridge.c) needs from the board (noctis_board.cc). */
#pragma once
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Wi-Fi through Xiaozhi's own setup mode (its /scan and /submit), so its connection logic stays in charge.
 * Results come back to the UI with nx_os_wifi_scan_result() / nx_os_wifi_status(), under the LVGL lock. */
void nxb_wifi_scan(void);
void nxb_wifi_join(const char *ssid, const char *pass);
void nxb_wifi_closed(void);       /* the picker was left without joining: back to normal mode */
bool nxb_wifi_connected(void);
void noctis_feeds_kick(void);     /* fetch the calendar now (throttled to once a minute) */
/* noctis_display.cc: 60 fps slides composed while the panel is fed (see there): a sheet up or down, a page sideways */
typedef struct _lv_obj_t lv_obj_t;
bool nx_display_sheet(lv_obj_t *obj, bool up);
bool nx_display_sheet_dir(lv_obj_t *obj, int dir);
bool nx_display_page(int dir);

/* NOCTIS merge: night display, theme, and phone-bridge sleep sync, called under the LVGL lock. */
void noctis_set_night_mode(int mode, bool sleep_now);
int noctis_get_night_mode(void);
void noctis_set_theme(int warm);
void noctis_remote_sleep(bool on);
#ifdef __cplusplus
}
#endif
