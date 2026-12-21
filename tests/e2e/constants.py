"""Centralized constants, geometry, palette rules, removed symbols, and UI coordinates."""

from __future__ import annotations

from pathlib import Path

# Root of NOCTIS-COMPLETE workspace
WORKSPACE_ROOT = Path(__file__).resolve().parents[2]

# Display & Serial Hardware Constants (Waveshare ESP32-S3-Touch-LCD-4B)
SCREEN_WIDTH = 480
SCREEN_HEIGHT = 480
RGB565_BYTES = SCREEN_WIDTH * SCREEN_HEIGHT * 2  # 460800 bytes

DEFAULT_BAUD = 921600
DEFAULT_SERIAL_TIMEOUT = 0.2
DEFAULT_PORT = "COM3"
MAX_CONSOLE_CMD_BYTES = 63  # s_con_cmd[64] in noctis_display.cc

# Pure Eyes Geometry (nx_eyes.c: NX_PRE_IDLE 70x86 at CX +- 58, Y=234)
EYE_W = 70
EYE_H = 86
LEFT_EYE_CX = 182
RIGHT_EYE_CX = 298
EYE_CY = 234
# Bounding boxes with tolerance for blink/gaze micro-motion
EYE_BOXES = (
    (140, 185, 225, 285),
    (255, 185, 340, 285),
)
# Inner core capsule regions to check for absence of dark glimmer holes
EYE_CORE_BOXES = (
    (165, 212, 200, 256),
    (281, 212, 316, 256),
)

# Pure Eyes Pomodoro bottom footer ROI
POMO_FOOTER_ROI = (120, 395, 360, 470)

# Talking to AI Bayer-dithered bottom ambient glow ROI
VOICE_GLOW_ROI = (0, 340, 480, 480)

# Gesture IDs (nx_os.h: nx_gesture)
NX_G_TAP = 0
NX_G_LEFT = 1
NX_G_RIGHT = 2
NX_G_UP = 3
NX_G_DOWN = 4
NX_G_HOLD = 5

GESTURE_NAMES = {
    NX_G_TAP: "tap",
    NX_G_LEFT: "left",
    NX_G_RIGHT: "right",
    NX_G_UP: "up",
    NX_G_DOWN: "down",
    NX_G_HOLD: "hold",
}

# Debug Shot IDs (noctis.h)
SHOT_FACE = 0
SHOT_CLOCK = 1
SHOT_MENU = 2
SHOT_ALARM = 3
SHOT_RING = 5
SHOT_MORNING = 6
SHOT_TIME = 7
SHOT_AI_LISTEN = 8
SHOT_AI_SPEAK = 9

# Expected Dark-OLED Apple / Dieter-Rams Palette
DARK_OLED_CANVAS = 0x000000
DARK_OLED_TILE_HEXES = frozenset({0x141416, 0x151519, 0x121214})
DARK_OLED_SURFACE2_HEXES = frozenset({0x1E1E22, 0x1E1E24})
DARK_OLED_ACCENT_HEX = 0xFF9F0A
DARK_OLED_FG_HEXES = frozenset({0xFFFFFF, 0xF5F5F7})
DARK_OLED_MUTED_HEXES = frozenset({0x8E8E93, 0xA1A1AA, 0x929298})
DARK_OLED_GREEN_HEX = 0x30D158
DARK_OLED_RED_HEX = 0xFF453A

# Forbidden Legacy Purple / Indigo / Peach / Mint / Sky Hex Colors (case-insensitive)
FORBIDDEN_LEGACY_HEXES: tuple[str, ...] = (
    "0x5A3CC8",
    "0x8E7BFF",
    "0xA194FF",
    "0xB4C0FF",
    "0x9FB1FF",
    "0xFFD2A2",
    "0x2A1E17",
    "0x6EC4A7",
    "0x27397E",
    "0x45294F",
    "0x41377A",
    "0x8A6EA6",
    "0xBCC8FF",
    "0x121A3C",
    "0x000810",
    "0x1B2142",
    "0x151B36",
    "0x343B5E",
    "0x7E86A6",
    "0x8BA0FF",
    "0xFFD2A0",
    "0x0A1026",
    "0xE8B47E",
    "0xFFAD92",
)

# Forbidden Crimson NIGHT_RED Palette Hexes
FORBIDDEN_NIGHT_RED_HEXES: tuple[str, ...] = (
    "0x160505",
    "0x240908",
    "0x3D100E",
    "0x330B0A",
    "0xD8241C",
    "0x9E241E",
    "0x52120F",
    "0x7A1612",
    "0xB81E17",
    "0x8C1712",
    "0x8A1610",
)

ALL_FORBIDDEN_HEX_SET: frozenset[int] = frozenset(
    int(h, 16) for h in (*FORBIDDEN_LEGACY_HEXES, *FORBIDDEN_NIGHT_RED_HEXES)
)

# RGB proximity targets for purple pixel telemetry (HSV + RGB Euclidean <= 18)
PURPLE_REFERENCE_RGBS: tuple[tuple[int, int, int], ...] = (
    (0x5A, 0x3C, 0xC8),
    (0x8E, 0x7B, 0xFF),
    (0xA1, 0x94, 0xFF),
    (0xB4, 0xC0, 0xFF),
    (0x9F, 0xB1, 0xFF),
    (0x27, 0x39, 0x7E),
    (0x45, 0x29, 0x4F),
    (0x41, 0x37, 0x7A),
    (0x8A, 0x6E, 0xA6),
)

# Pure RGB / Grayscale diagnostic bar allowlist in noctis_test.c (COLS[])
DIAGNOSTIC_RGB_ALLOWLIST: frozenset[int] = frozenset({
    0xFF0000,
    0x00FF00,
    0x0000FF,
    0xFFFFFF,
    0x000000,
    0x808080,
})

# Safe sentinel hexes (canvas, ink, QR dark, magenta debug sentinel)
SAFE_SENTINEL_HEXES: frozenset[int] = frozenset({0x000000, 0xFFFFFF, 0x111114, 0xF81F})

# Removed R2 Symbols
REMOVED_CONTROLS_SYMBOLS: tuple[str, ...] = (
    "M_CONTROLS",
    "open_controls",
    "cc_bri_sl",
    "cc_vol_sl",
    '"controls"',
)

REMOVED_SLIDE_SYMBOLS: tuple[str, ...] = ("SL_TOP_IN",)

REMOVED_NIGHT_RED_SYMBOLS: tuple[str, ...] = (
    "NIGHT_RED",
    "nx_colors_night_red",
    "S.night_red",
    "night_red_get",
    "night_red_set",
    '"night_red"',
)

REMOVED_CALM_SYMBOLS: tuple[str, ...] = (
    "S.page == 2",
    "S.page==2",
    "cm_hit",
    "cm_ring",
    "open_ambient_page",
    "wind_down",
    "build_tonight",
    "ambient_info",
    "ambient_start",
    "ambient_stop",
    "Swipe up for alarms & calm",
)

# Relative Firmware Paths
NX_DIR_REL = Path("firmware/nx")
SLEEPOS_DIR_REL = Path("firmware/src/noctis")
BOARD_DIR_REL = Path("firmware/ai/xiaozhi-esp32/main/boards/noctis")
OVERLAY_DIR_REL = Path("firmware/ai/noctis-overlay/board")
APPLICATION_CC_REL = Path("firmware/ai/xiaozhi-esp32/main/application.cc")
WIFI_STATION_CC_REL = Path(
    "firmware/ai/xiaozhi-esp32/managed_components/78__esp-wifi-connect/wifi_station.cc"
)
NIGHT_SYNC_INC_REL = Path(
    "firmware/ai/xiaozhi-esp32/main/boards/noctis/night_sync.inc"
)

EXPECTED_OVERLAY_FILES: tuple[str, ...] = (
    "VERSION",
    "alarm_storage.inc",
    "config.h",
    "config.json",
    "night_sync.inc",
    "night_transport.inc",
    "noctis_board.cc",
    "noctis_display.cc",
    "noctis_display.h",
    "noctis_hw.h",
    "noctis_night_meter.h",
    "noctis_ota_key.h",
    "noctis_ota_queue.h",
    "noctis_ota_verify.c",
    "noctis_ota_verify.h",
    "noctis_test.c",
    "noctis_update.cc",
    "noctis_update.h",
    "sdkconfig.noctis",
)

# Fleet & Performance Thresholds
EXPECTED_FLEET_MARKER = "NOCTIS-FLEET-S3-4B-NVS-V1"
BOOT_SPLASH_MAX_MS = 1900
BOOT_SPLASH_TARGET_RANGE_MS = (1400, 1900)
WIFI_START_AFTER_SETUP_UI_MAX_MS = 250
WIFI_FAST_CONNECT_MAX_MS = 4500
MIN_SLIDE_FPS = 57.0
MAX_LATE_FILLS_650US = 0
MIN_TASK_LVGL_FREE_BYTES = 1024

# Parameterized Touch Coordinates (480x480 screen; updated if M3 shifts exact widgets)
UI_COORDS: dict[str, dict[str, tuple[int, int]]] = {
    "alarms": {
        "header_back": (52, 42),
        "header_options": (412, 42),
        "row_0_body": (190, 128),
        "row_0_toggle": (412, 128),
        "row_1_body": (190, 198),
        "row_1_toggle": (412, 198),
        "row_2_body": (190, 268),
        "row_2_toggle": (412, 268),
        "add_alarm": (240, 426),
    },
    "alarm_edit": {
        "back": (52, 42),
        "save": (412, 42),
        "hour_up": (165, 130),
        "hour_down": (165, 240),
        "min_up": (315, 130),
        "sounds_btn": (240, 345),
        "delete_btn": (240, 426),
        "discard_confirm": (330, 310),
        "discard_cancel": (150, 310),
        "delete_confirm": (330, 310),
    },
    "options": {
        "header_alarms": (68, 42),
        "header_done": (412, 42),
        "pomo_25_5": (132, 134),
        "pomo_50_10": (348, 134),
        "pomo_pause": (90, 134),
        "pomo_plus5": (240, 134),
        "pomo_stop": (406, 134),
        "bri_slider_min": (70, 224),
        "bri_slider_mid": (240, 224),
        "bri_slider_max": (410, 224),
        "vol_slider_min": (70, 286),
        "vol_slider_mid": (240, 286),
        "vol_slider_max": (410, 286),
        "screen_off_opt": (150, 346),
        "sleep_now": (350, 346),
        "wifi_row": (120, 405),
        "calendar_row": (240, 405),
        "personality_row": (360, 405),
        "alarm_defaults_row": (120, 448),
        "time_date_row": (240, 448),
        "board_test_row": (360, 448),
    },
    "subscreen": {
        "back": (52, 42),
        "done": (412, 42),
        "save": (412, 42),
        "sounds_row": (240, 190),
        "sound_item_0": (240, 150),
        "theme_toggle": (240, 240),
        "time_feb_30_preset": (240, 260),
        "time_hour_bump": (165, 160),
        "time_set_btn": (240, 420),
        "discard_confirm": (330, 310),
    },
    "board_test": {
        "back": (52, 42),
        "colours": (240, 118),
        "touch": (240, 174),
        "brightness": (240, 230),
        "speaker": (240, 286),
        "sensors": (240, 342),
        "wifi": (240, 398),
        "colours_next": (240, 240),
    },
}

# 11 Required Agent-as-Judge Rubric Screens
RUBRIC_SCREENS: tuple[dict[str, object], ...] = (
    {
        "screen_id": "pure_eyes",
        "display_name": "Pure Eyes",
        "source_files": ["firmware/nx/nx_os.c", "firmware/nx/nx_eyes.c", "firmware/nx/nx_theme.c"],
        "min_oled_black_ratio": 0.90,
        "min_dark_surface_ratio": 0.90,
    },
    {
        "screen_id": "pure_eyes_pomodoro",
        "display_name": "Pure Eyes + Pomodoro",
        "source_files": ["firmware/nx/nx_os.c", "firmware/nx/nx_eyes.c", "firmware/nx/nx_bridge.c"],
        "min_oled_black_ratio": 0.85,
        "min_dark_surface_ratio": 0.85,
    },
    {
        "screen_id": "talking_to_ai",
        "display_name": "Talking to AI",
        "source_files": ["firmware/nx/nx_os.c", "firmware/nx/nx_theme.c"],
        "min_oled_black_ratio": 0.55,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "alarms",
        "display_name": "Alarms",
        "source_files": ["firmware/nx/nx_os.c", "firmware/nx/nx_bridge.c", "firmware/nx/nx_theme.c"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "options",
        "display_name": "Options",
        "source_files": ["firmware/nx/nx_os.c", "firmware/nx/nx_bridge.c", "firmware/nx/nx_theme.c"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "alarm_edit",
        "display_name": "Alarm add/edit",
        "source_files": ["firmware/src/noctis/alarms.c", "firmware/src/noctis/ui.c", "firmware/src/noctis/ui.h"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "calendar_link",
        "display_name": "Calendar link",
        "source_files": ["firmware/src/noctis/onboard.c", "firmware/src/noctis/ui.c", "firmware/src/noctis/ui.h"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.70,
    },
    {
        "screen_id": "personality",
        "display_name": "Personality",
        "source_files": ["firmware/src/noctis/onboard.c", "firmware/src/noctis/ui.c", "firmware/src/noctis/ui.h"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "alarm_defaults",
        "display_name": "Alarm sounds/defaults",
        "source_files": ["firmware/nx/nx_bridge.c", "firmware/src/noctis/ui.c", "firmware/src/noctis/ui.h"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "time_date",
        "display_name": "Time & Date",
        "source_files": ["firmware/nx/nx_bridge.c", "firmware/src/noctis/ui.c", "firmware/src/noctis/ui.h"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
    {
        "screen_id": "board_test",
        "display_name": "Board Test",
        "source_files": ["firmware/ai/xiaozhi-esp32/main/boards/noctis/noctis_test.c", "firmware/src/noctis/ui.c"],
        "min_oled_black_ratio": 0.35,
        "min_dark_surface_ratio": 0.75,
    },
)
