/* NOCTIS OS — screens, modes, gestures. Runs on the LVGL task; call everything with the display lock held. */
#pragma once
#include "lvgl.h"
#include "nx_logic.h"
#include "nx_proto.h"
#include "nx_ics.h"

typedef struct {
  int slot;                /* underlying alarm slot index (0..7) */
  uint8_t hour, minute;
  bool enabled, is_next;
  char label[24];          /* alarm label or "" */
  char meta[48];           /* e.g. "Every day · First Light" or "Off · Chimes" */
  char eta[32];            /* e.g. "in 7h 12m" or "Wed 28 Oct" */
} nx_alarm_item;

typedef struct {
  int64_t (*epoch_ms)(void);                          /* wall clock, ms since 1970 (UTC). Host sim may skew it. */
  void (*backlight)(int pct);                         /* 0..100 */
  void (*tick_sound)(void);                           /* tiny UI click */
  void (*alarm_sound)(bool on, bool ramp);
  void (*speak)(const char *text);                    /* async; platform calls nx_os_speech_done() */
  void (*speak_stop)(void);
  void (*voice_listen)(void);                         /* platform records + asks the service; calls nx_os_voice_result() */
  void (*voice_cancel)(void);
  void (*settings_save)(const nx_settings *s);        /* debounced */
  void (*brief_hint)(void);                           /* ask platform to refresh weather/calendar now */
  void (*wifi_scan)(void);                            /* async; platform answers with nx_os_wifi_scan_result() */
  void (*wifi_connect)(const char *ssid, const char *pass);   /* async; platform answers with nx_os_wifi_status() */
  void (*wifi_closed)(void);                                  /* the Wi-Fi screen was left without joining a network */
  void (*black_level)(void);                                  /* optional panel black-level calibration (long-press the Wi-Fi row) */
  bool (*sheet_slide)(lv_obj_t *obj, bool up);                /* optional 60 fps slide: obj rises over the screen (up), or
                                                                 (obj NULL) the screen is revealed as the old one drops away */
  bool (*sheet_slide_dir)(lv_obj_t *obj, int dir);            /* 1=rise from bottom, -1=drop to bottom, 2=drop from top, -2=lift to top */
  /* NOCTIS merge: the firmware's own alarms (several, by weekday or date) and pages. All optional. */
  bool external_alarms;                                       /* the platform rings alarms (nx_os_ring); cfg.alarm_* just shows the next one */
  void (*open_alarms)(void);                                  /* tap on the alarm tile: the platform's alarm list */
  bool (*alarm_switch)(bool on);                              /* the alarm tile's switch */
  void (*open_more)(void);                                    /* Settings / Device / Calendar QR / Test (long-press Link tile) */
  int (*volume_get)(void);                                    /* a volume slider next to brightness (0..100) */
  void (*volume_set)(int v);
  int (*wake_min)(void);                                     /* morning wake-up, minutes after midnight */
  void (*hello_done)(void);                                  /* first start: "Let's begin" */

  int (*night_display)(void);                                /* 0 eyes, 1 dim clock, 2 dark, 3 red dim */
  bool (*night_start)(void);                                /* begin room monitoring; false if not ready */
  bool (*room_summary)(int *observed, int *total, int *quiet); /* recent completed night, in seconds */
  void (*night_end)(void);                                   /* end a tracked night after a real alarm */
  bool (*previewing)(void);                                  /* a demo is not a scheduled alarm */
  bool (*boot_complete)(void);                               /* true if the platform chose the first screen */
  int (*snooze_minutes)(void);                               /* 5, 9 or 15; missing/invalid defaults to 9 */
  void (*haptic)(uint16_t ms);
  bool (*night_red_get)(void);
  void (*night_red_set)(bool on);
  bool (*quiet_get)(void);
  void (*quiet_set)(bool on);
  /* NOCTIS Hub: upcoming-first alarms list & direct Bento shortcuts */
  int (*alarm_list)(nx_alarm_item *out, int max_n);         /* returns count in slot order, UI sorts by time */
  bool (*alarm_toggle_slot)(int slot, bool on);
  void (*alarm_edit_slot)(int slot);                        /* slot = -1 to add a new alarm */
  void (*open_nap)(void);
  bool (*night_active)(void);                               /* following a night now */
} nx_hal;

void nx_os_init(const nx_settings *s, const nx_hal *hal, const char *pair_code /* NULL: skip first-setup screen */);
nx_settings *nx_os_settings(void);
void nx_os_settings_changed(bool alarm_changed);       /* phone/BLE changed the settings: re-apply theme, refresh texts */

/* data pushed by the platform */
void nx_os_set_weather(bool valid, float temp, const char *cond, float hi, float lo);
void nx_os_set_events(const nx_event *ev, int n);       /* upcoming, sorted */
void nx_os_set_room(bool valid, float t, float h);
void nx_os_set_snore(int minutes);
void nx_os_set_brief_override(const nx_brief *b);       /* phone-supplied briefing lines */
void nx_os_set_conn(bool ble_connected, bool wifi_connected);
void nx_os_pair_done(void);

/* on-device Wi-Fi setup (Controls → Wi-Fi, or "Set up on this screen" during first setup) */
#define NX_WIFI_MAX_AP 16
void nx_os_wifi_scan_result(const nx_ap *ap, int n);   /* answer to hal.wifi_scan; strongest first, unique SSIDs */
void nx_os_wifi_status(const char *state, const char *ssid);   /* "connecting" | "connected" | "failed" | "saved" (platform restarts to join) */

/* live voice assistant (Xiaozhi): the platform reports what the assistant is doing; the voice screen follows it.
 * hal.voice_listen / hal.voice_cancel start and stop a conversation from the face (hold / tap). */
typedef enum { NX_AI_IDLE, NX_AI_CONNECTING, NX_AI_LISTENING, NX_AI_SPEAKING } nx_ai_state;
void nx_os_ai_state(nx_ai_state st);
void nx_os_ai_text(const char *role, const char *text);   /* "user" | "assistant" | anything else = notice; "" clears */
void nx_os_ai_emotion(const char *emotion);               /* live assistant emotion -> expressive eyes & mood color */
bool nx_os_get_weather(float *temp, char *cond, size_t cond_n, float *hi, float *lo);
bool nx_os_get_room(float *temp, float *hum);

/* platform callbacks */
void nx_os_voice_result(const char *question, const char *answer, const char *say);
void nx_os_speech_done(void);
void nx_os_stir(void);                                  /* a sound in the room: sleeping eyes stir */
void nx_os_toast(const char *msg, int icon);
const char *nx_os_toast_text(void);      /* the message on screen now, "" when there is none */

/* host/sim only */
typedef enum { NX_G_TAP, NX_G_LEFT, NX_G_RIGHT, NX_G_UP, NX_G_DOWN, NX_G_HOLD } nx_gesture;
void nx_os_gesture(nx_gesture g);
void nx_os_force(const char *what);                     /* "idle","sleep","clock","controls","picker","alarm","brief","voice","pair","wifi" */
void nx_os_tick_now(void);                              /* run one frame immediately (headless render) */
const char *nx_os_mode_name(void);
int nx_os_glance_index(void); /* NOCTIS merge: 0 time, 1 weather, 2 calendar, -1 outside */

/* NOCTIS merge: driven by the platform when hal.external_alarms is set */
void nx_os_ring(const char *label);                     /* ring now (label shown above the time; NULL/"" = "Alarm") */
time_t nx_os_snooze_time(void);                         /* projected wall time, 0 if not snoozing */
void nx_os_cancel_snooze(void);                         /* NOCTIS merge: removed or moved while snoozing */
bool nx_os_snooze_due(void);                            /* elapsed countdown, not wall clock */
void nx_os_pause(bool paused);                          /* another LVGL screen is showing: stop frames, timeouts and slides */
void nx_os_hello(void);                                 /* first start: NOCTIS wakes up, looks around, introduces itself, "Let's begin" */
void nx_os_hello_bye(void);
void nx_os_noise(void);                                 /* a sudden loud sound: asleep, NOCTIS wakes up cross; awake, it startles and looks around */                             /* the setup is done: NOCTIS says so, then rests */
