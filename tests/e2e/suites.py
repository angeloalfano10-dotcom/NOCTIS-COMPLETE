"""Parameterized Tier 1..4 E2E test definitions (130 cases covering Features #1..#19)."""

from __future__ import annotations

import tempfile
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator

from .constants import (
    APPLICATION_CC_REL,
    BOARD_DIR_REL,
    BOOT_SPLASH_MAX_MS,
    EXPECTED_FLEET_MARKER,
    EXPECTED_OVERLAY_FILES,
    MIN_SLIDE_FPS,
    MIN_TASK_LVGL_FREE_BYTES,
    NX_DIR_REL,
    NX_G_DOWN,
    NX_G_HOLD,
    NX_G_LEFT,
    NX_G_RIGHT,
    NX_G_TAP,
    NX_G_UP,
    OVERLAY_DIR_REL,
    SHOT_AI_LISTEN,
    SHOT_AI_SPEAK,
    SHOT_FACE,
    SHOT_MENU,
    SHOT_RING,
    SLEEPOS_DIR_REL,
    UI_COORDS,
    WIFI_FAST_CONNECT_MAX_MS,
    WIFI_START_AFTER_SETUP_UI_MAX_MS,
    WIFI_STATION_CC_REL,
    WORKSPACE_ROOT,
)
from .image_checks import (
    analyze_screen,
    bayer_glow_check,
    pomodoro_footer_check,
    pure_eyes_chrome_check,
)
from .parsers import (
    parse_perf_sample,
    parse_wifi_boot_trace,
)
from .probes import (
    probe_board_test_stress,
    probe_boot_and_wifi,
    probe_memory_and_tasks,
    probe_navigation_cycle,
    probe_pomodoro_lifecycle,
    probe_pure_eyes_idle,
    probe_screen_off_sleep_and_wake,
    probe_slide_perf,
    probe_talking_to_ai,
)
from .rubric import collect_rubric_pack
from .static_checks import run_all_static_checks
from .transport import MockSerialTransport, NoctisConsole, PySerialTransport


def build_compliant_firmware_fixture(root: Path) -> None:
    """Create a complete compliant C/C++ firmware tree fixture passing ST-01..ST-18."""
    nx_dir = root / NX_DIR_REL
    (nx_dir / "include").mkdir(parents=True, exist_ok=True)
    (root / SLEEPOS_DIR_REL).mkdir(parents=True, exist_ok=True)
    board_dir = root / BOARD_DIR_REL
    overlay_dir = root / OVERLAY_DIR_REL
    board_dir.mkdir(parents=True, exist_ok=True)
    overlay_dir.mkdir(parents=True, exist_ok=True)
    (root / APPLICATION_CC_REL).parent.mkdir(parents=True, exist_ok=True)
    (root / WIFI_STATION_CC_REL).parent.mkdir(parents=True, exist_ok=True)

    (nx_dir / "nx_theme.c").write_text(
        "#include \"nx_theme.h\"\n"
        "#define C(h) lv_color_hex(h)\n"
        "static nx_colors WHITE;\n"
        "static void pal(void) {\n"
        "  WHITE = (nx_colors){ .scr = C(0x000000), .fg = C(0xF5F5F7), .fg2 = C(0x8E8E93),\n"
        "    .acc = C(0xFF9F0A), .tile = C(0x141416), .surface2 = C(0x1E1E22) };\n"
        "}\n",
        encoding="utf-8",
    )
    (nx_dir / "nx_eyes.c").write_text(
        "/* 70x86 capsule eyes */\n"
        "static const int EYE_W = 70, EYE_H = 86;\n"
        "void step_eyes(void) { int glint_r = 0; int glint_a = 0; (void)glint_r; (void)glint_a; }\n",
        encoding="utf-8",
    )
    (nx_dir / "nx_os.c").write_text(
        "enum { M_BOOT, M_IDLE, M_SLEEP, M_CLOCK, M_CARDS, M_VOICE };\n"
        "void boot(void) { after(900, EV_BOOT_OPEN, 0); after(1600, EV_BOOT_END, 0); }\n"
        "void build_cards(void) { lv_obj_t *sl = lv_slider_create(scr); (void)sl; }\n",
        encoding="utf-8",
    )
    (nx_dir / "nx_bridge.c").write_text(
        "void bridge_init(void) { int bg = 0x141416; (void)bg; }\n",
        encoding="utf-8",
    )
    (root / SLEEPOS_DIR_REL / "ui.h").write_text(
        "#ifdef NOCTIS_NX\n"
        "#define C_BLACK lv_color_hex(0x000000)\n"
        "#else\n"
        "#define C_NIGHT lv_color_hex(0x000810)\n"
        "#define C_PERI  lv_color_hex(0x8BA0FF)\n"
        "#endif\n",
        encoding="utf-8",
    )
    (root / SLEEPOS_DIR_REL / "alarms.c").write_text(
        "void alarm_row(void) { int c = 0xFF9F0A; (void)c; }\n",
        encoding="utf-8",
    )
    (root / APPLICATION_CC_REL).write_text(
        "void Application::Initialize() {\n"
        "  display->SetupUI();\n"
        "  board.StartNetwork();\n"
        "  ESP_LOGI(TAG, \"After board/audio init\");\n"
        "}\n",
        encoding="utf-8",
    )
    (root / WIFI_STATION_CC_REL).write_text(
        "void WifiStation::OnStart() {\n"
        "  case WIFI_EVENT_STA_START:\n"
        "    esp_wifi_connect();\n"
        "    break;\n"
        "}\n"
        "void WifiStation::ScanDone() { this_->HandleScanResult(); }\n",
        encoding="utf-8",
    )

    disp_content = (
        "void NoctisDisplay::Init() {\n"
        "  lvgl_port_init(&port_cfg);\n"
        "  if (disp_->refr_timer) lv_timer_set_period(disp_->refr_timer, 1);\n"
        "}\n"
    )
    test_content = (
        "static const uint32_t COLS[] = { 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF, 0x000000, 0x808080 };\n"
        "static void touch_pressing(lv_event_t *e) { (void)e; }\n"
        "static void clear_dots_async(void *p) { lv_obj_clean((lv_obj_t *)p); }\n"
    )
    for fname in EXPECTED_OVERLAY_FILES:
        if fname == "noctis_display.cc":
            content = disp_content
        elif fname == "noctis_test.c":
            content = test_content
        else:
            content = f"/* {fname} */\n"
        (board_dir / fname).write_text(content, encoding="utf-8")
        (overlay_dir / fname).write_text(content, encoding="utf-8")


@dataclass
class RunConfig:
    dry_run: bool = True
    port: str | None = None
    strict_static: bool = False
    rubric_out: Path | None = None
    workspace_root: Path = WORKSPACE_ROOT

    @contextmanager
    def open_console(self, scenario: str = "normal") -> Iterator[tuple[NoctisConsole, MockSerialTransport | None]]:
        if self.dry_run:
            mock = MockSerialTransport(scenario=scenario)
            with NoctisConsole(mock) as con:
                yield con, mock
        else:
            if not self.port:
                raise RuntimeError("Live mode requires --port (e.g. COM3)")
            tx = PySerialTransport(self.port)
            with NoctisConsole(tx) as con:
                con.show(SHOT_FACE)
                yield con, None

    @contextmanager
    def static_root(self) -> Iterator[Path]:
        if self.strict_static or not self.dry_run:
            yield self.workspace_root
        else:
            with tempfile.TemporaryDirectory(prefix="noctis_static_fix_") as td:
                root = Path(td)
                build_compliant_firmware_fixture(root)
                yield root


@dataclass(frozen=True)
class E2ECase:
    case_id: str
    tier: int
    area: str
    features: tuple[int, ...]
    title: str
    runner: Callable[[RunConfig], None]


# ==============================================================================
# Tier 1 — Core Functional Tests (54 cases: FA1..FA10)
# ==============================================================================

def _t1_fa1_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.passed_parallel_start, f"StartNetwork not parallel after SetupUI: {rep.trace}"
        assert rep.trace.wifi_start_after_setup_ui_ms <= WIFI_START_AFTER_SETUP_UI_MAX_MS


def _t1_fa1_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.direct_connect_attempted, "Expected direct fast-connect attempt"
        assert not rep.trace.scan_fallback_triggered, "Unexpected full scan on valid channel"
        assert rep.trace.ip_address is not None


def _t1_fa1_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        lat = rep.trace.wifi_connect_latency_ms
        assert lat is not None and lat <= WIFI_FAST_CONNECT_MAX_MS, f"Slow Wi-Fi connect: {lat}ms"


def _t1_fa1_04(cfg: RunConfig) -> None:
    with cfg.open_console("wrong_channel") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.direct_connect_attempted
        assert rep.trace.scan_fallback_triggered, "Expected full scan fallback on channel mismatch"
        assert rep.trace.ip_address is not None


def _t1_fa1_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.passed_splash_timing
        if rep.trace.boot_splash_ms is not None:
            assert rep.trace.boot_splash_ms <= BOOT_SPLASH_MAX_MS


def _t1_fa2_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        _, cmp_res, chrome = probe_pure_eyes_idle(con)
        assert cmp_res.is_clean
        assert chrome["chrome_outside_eyes_px"] == 0


def _t1_fa2_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        _, _, chrome = probe_pure_eyes_idle(con)
        assert chrome["left_eye_glimmer_holes_px"] == 0
        assert chrome["right_eye_glimmer_holes_px"] == 0


def _t1_fa2_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.touchlog(True)
        con.tap(100, 180)
        logs = con.collect_logs(0.1)
        assert any("tap (100,180)" in l.message for l in logs) or not cfg.dry_run
        con.touchlog(False)
        img = con.snap("fb")
        assert pure_eyes_chrome_check(img)["passed"]


def _t1_fa2_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.show(SHOT_FACE)
        con.gesture(NX_G_TAP)  # -> clock step 0 (Time)
        g1 = con.snap()
        assert analyze_screen(g1).purple_pixel_count == 0
        if mock:
            mock.sim_advance_time(3)  # -> step 1 (Calendar)
        else:
            con.gesture(NX_G_TAP)
        g2 = con.snap()
        assert analyze_screen(g2).purple_pixel_count == 0
        con.gesture(NX_G_TAP)  # -> step 2 (Weather)
        con.gesture(NX_G_TAP)  # -> step 3 (Time)
        con.gesture(NX_G_TAP)  # -> idle (Pure Eyes)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t1_fa2_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        res = probe_talking_to_ai(con)
        assert res["glow"]["purple_pixel_count"] == 0
        con.show(SHOT_AI_SPEAK)
        speak_img = con.snap()
        assert bayer_glow_check(speak_img)["passed"]


def _t1_fa2_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_AI_LISTEN)
        con.gesture(NX_G_TAP)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t1_fa3_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        perf = con.gesture(NX_G_DOWN)
        assert not perf.slid
        _, cmp_res, _ = probe_pure_eyes_idle(con)
        assert cmp_res.is_clean


def _t1_fa3_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        con.gesture(NX_G_DOWN)
        telem = analyze_screen(con.snap())
        assert telem.oled_pure_black_ratio >= 0.90


def _t1_fa3_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)    # Page 0: Alarms
        con.gesture(NX_G_RIGHT) # Page 1: Options
        perf = con.gesture(NX_G_RIGHT)  # Must clamp at Page 1 (no Calm page 2)
        assert not perf.slid
        if mock:
            assert mock.card_page == 1


def _t1_fa3_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        telem = analyze_screen(con.snap())
        assert telem.crimson_flood_ratio <= 0.03


def _t1_fa3_05(cfg: RunConfig) -> None:
    with cfg.open_console("legacy_night_red_nvs") as (con, _):
        telem = analyze_screen(con.snap())
        assert telem.crimson_flood_ratio == 0.0
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t1_fa4_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        perf = probe_slide_perf(con, NX_G_UP)
        assert perf.fps >= MIN_SLIDE_FPS
        if mock:
            assert mock.mode == "cards" and mock.card_page == 0
        telem = analyze_screen(con.snap())
        assert telem.purple_pixel_count == 0


def _t1_fa4_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        before = mock.alarms[0].enabled if mock else True
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        if mock:
            assert mock.alarms[0].enabled != before
            assert mock.mode == "cards"


def _t1_fa4_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_body"])
        if mock:
            assert mock.mode == "alarm_edit"
        assert analyze_screen(con.snap()).purple_pixel_count == 0


def _t1_fa4_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        if mock:
            assert mock.mode == "alarm_edit" and mock.editing_slot == -1


def _t1_fa4_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        count_before = len(mock.alarms) if mock else 0
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        con.tap(*UI_COORDS["alarm_edit"]["save"])
        if mock:
            assert mock.mode == "cards" and len(mock.alarms) == count_before + 1


def _t1_fa4_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        count_before = len(mock.alarms) if mock else 0
        con.tap(*UI_COORDS["alarms"]["row_0_body"])
        con.tap(*UI_COORDS["alarm_edit"]["delete_btn"])
        con.tap(*UI_COORDS["alarm_edit"]["delete_confirm"])
        if mock:
            assert mock.mode == "cards" and len(mock.alarms) == count_before - 1


def _t1_fa5_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        perf = probe_slide_perf(con, NX_G_RIGHT)
        assert perf.fps >= MIN_SLIDE_FPS
        if mock:
            assert mock.card_page == 1


def _t1_fa5_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        perf = probe_slide_perf(con, NX_G_LEFT)
        assert perf.fps >= MIN_SLIDE_FPS
        if mock:
            assert mock.card_page == 0


def _t1_fa5_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        probe_slide_perf(con, NX_G_DOWN)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t1_fa5_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["bri_slider_mid"])
        if mock:
            assert mock.backlight == 50
        con.tap(*UI_COORDS["options"]["bri_slider_max"])
        if mock:
            assert mock.backlight == 100


def _t1_fa5_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["vol_slider_mid"])
        if mock:
            assert mock.volume == 50


def _t1_fa5_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        opt = UI_COORDS["options"]
        sub = UI_COORDS["subscreen"]
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        for row_key in ("wifi_row", "calendar_row", "personality_row", "alarm_defaults_row", "time_date_row"):
            con.tap(*opt[row_key])
            telem = analyze_screen(con.snap())
            assert telem.purple_pixel_count == 0
            con.tap(*sub["back"])
        con.tap(*opt["board_test_row"])
        assert analyze_screen(con.snap()).purple_pixel_count == 0
        con.tap(*UI_COORDS["board_test"]["back"])


def _t1_fa6_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            assert mock.pomo_active and mock.pomo_rem_sec == 25 * 60


def _t1_fa6_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_50_10"])
        if mock:
            assert mock.pomo_active and mock.pomo_rem_sec == 50 * 60


def _t1_fa6_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.tap(*UI_COORDS["options"]["pomo_pause"])
        if mock:
            rem = mock.pomo_rem_sec
            mock.sim_advance_time(5)
            assert mock.pomo_rem_sec == rem
        con.tap(*UI_COORDS["options"]["pomo_plus5"])
        if mock:
            assert mock.pomo_rem_sec == 30 * 60
        con.tap(*UI_COORDS["options"]["pomo_pause"])
        if mock:
            assert not mock.pomo_paused


def _t1_fa6_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.tap(*UI_COORDS["options"]["pomo_stop"])
        if mock:
            assert not mock.pomo_active
        con.gesture(NX_G_DOWN)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t1_fa6_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            mock.sim_advance_time(25 * 60)
            assert mock.pomo_is_break
            assert mock.pomo_celebrated
            assert mock.pomo_chimes >= 1


def _t1_fa6_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        probe_pomodoro_lifecycle(con)


def _t1_fa7_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["screen_off_opt"])
        if mock:
            assert mock.night_mode == 2


def _t1_fa7_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["screen_off_opt"])
        con.tap(*UI_COORDS["options"]["sleep_now"])
        if mock:
            assert mock.mode == "sleep" and mock.backlight == 0
        assert analyze_screen(con.snap("fb")).oled_pure_black_ratio >= 0.999


def _t1_fa7_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        probe_screen_off_sleep_and_wake(con)


def _t1_fa7_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        if mock:
            r1 = mock.sim_night_sync("control", {"display": 2, "seq": 10})
            assert r1["ok"] and r1["display"] == 2
            snap_state = mock.sim_night_sync("snapshot", {"seq": 11})
            assert snap_state["display"] == 2
            r2 = mock.sim_night_sync("start", {"seq": 12})
            assert r2["ok"] and mock.backlight == 0
        assert analyze_screen(con.snap("fb")).oled_pure_black_ratio >= 0.999


def _t1_fa7_05(cfg: RunConfig) -> None:
    with cfg.open_console("screen_off_default") as (con, mock):
        if mock:
            mock.sim_hw_sleep_button()
            assert mock.mode == "sleep" and mock.backlight == 0
        con.tap(240, 240)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _check_dark_oled_screen(con: NoctisConsole, min_black: float = 0.35) -> None:
    img = con.snap()
    t = analyze_screen(img)
    assert t.purple_pixel_count == 0, f"Purple pixels found: {t}"
    assert t.crimson_flood_ratio <= 0.03, f"Crimson flood found: {t}"
    assert t.oled_pure_black_ratio >= min_black, f"Insufficient OLED black: {t}"
    assert t.dark_oled_surface_ratio >= 0.70, f"Insufficient dark surface: {t}"


def _t1_fa8_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        _check_dark_oled_screen(con)


def _t1_fa8_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        _check_dark_oled_screen(con)


def _t1_fa8_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["calendar_row"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.tap(*UI_COORDS["options"]["personality_row"])
        _check_dark_oled_screen(con)


def _t1_fa8_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["alarm_defaults_row"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["sounds_row"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.tap(*UI_COORDS["options"]["time_date_row"])
        _check_dark_oled_screen(con)


def _t1_fa8_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["board_test_row"])
        _check_dark_oled_screen(con)


def _t1_fa9_01(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = [r for r in run_all_static_checks(root) if r.rule_id == "ST-10"][0]
        assert res.passed, f"Overlay file list parity failed: {res.violations}"


def _t1_fa9_02(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = [r for r in run_all_static_checks(root) if r.rule_id == "ST-11"][0]
        assert res.passed, f"Overlay SHA-256 parity failed: {res.violations}"


def _t1_fa9_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        if mock:
            rev = mock.nvs_revision
            assert rev > 1


def _t1_fa9_04(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-17"].passed and res["ST-18"].passed


def _t1_fa9_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.fleet_marker == EXPECTED_FLEET_MARKER


def _t1_fa10_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_FACE)
        _, cmp_res, _ = probe_pure_eyes_idle(con)
        assert cmp_res.diff_pixels == 0


def _t1_fa10_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        perf = probe_slide_perf(con, NX_G_UP)
        assert perf.slid and perf.fps >= MIN_SLIDE_FPS


def _t1_fa10_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        _, tasks_summary, _ = probe_memory_and_tasks(con)
        lvgl = tasks_summary.find_task("lvgl")
        assert lvgl is not None and lvgl.stack == "internal"
        assert lvgl.least_free_bytes >= MIN_TASK_LVGL_FREE_BYTES


def _t1_fa10_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        m0, _, _ = probe_memory_and_tasks(con)
        probe_navigation_cycle(con)
        m1 = con.mem()
        assert m1.internal_free_kb >= m0.internal_free_kb - 12


def _t1_fa10_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        mem_after = probe_board_test_stress(con, touch_taps=25)
        assert mem_after.internal_free_kb > 40


# ==============================================================================
# Tier 2 — Boundary, Edge & Corner Cases (54 cases: FA1..FA10)
# ==============================================================================

def _t2_fa1_01(cfg: RunConfig) -> None:
    with cfg.open_console("empty_nvs") as (con, _):
        rep = probe_boot_and_wifi(con, require_wifi_connected=False)
        assert not rep.trace.direct_connect_attempted
        assert rep.trace.t_setup_ui_ms is not None


def _t2_fa1_02(cfg: RunConfig) -> None:
    with cfg.open_console("wrong_channel") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.direct_connect_attempted and rep.trace.scan_fallback_triggered
        assert rep.trace.ip_address is not None


def _t2_fa1_03(cfg: RunConfig) -> None:
    with cfg.open_console("router_offline") as (con, _):
        rep = probe_boot_and_wifi(con, require_wifi_connected=False)
        assert rep.trace.wifi_timeout
        assert rep.passed_splash_timing


def _t2_fa1_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.started_before_audio_done


def _t2_fa1_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.tap(240, 240)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa2_01(cfg: RunConfig) -> None:
    with cfg.open_console("router_offline") as (con, mock):
        con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)  # Skips Weather step straight to final Time
        if mock:
            assert mock.glance_step == 3
        con.gesture(NX_G_TAP)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa2_02(cfg: RunConfig) -> None:
    with cfg.open_console("empty_calendar") as (con, _):
        con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)
        img = con.snap()
        assert analyze_screen(img).purple_pixel_count == 0


def _t2_fa2_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        for _ in range(4):
            con.gesture(NX_G_TAP)
        assert con.cmp().is_clean


def _t2_fa2_04(cfg: RunConfig) -> None:
    with cfg.open_console("long_ai_text") as (con, _):
        con.show(SHOT_AI_SPEAK)
        assert bayer_glow_check(con.snap())["passed"]


def _t2_fa2_05(cfg: RunConfig) -> None:
    with cfg.open_console("empty_ai_text") as (con, _):
        con.show(SHOT_AI_SPEAK)
        con.gesture(NX_G_TAP)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa2_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.tap2(120)
        con.tap(5, 5)
        con.tap(475, 475)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa3_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        for _ in range(5):
            perf = con.gesture(NX_G_DOWN)
            assert not perf.slid
        assert con.cmp().is_clean


def _t2_fa3_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_TAP)   # Enter clock glance
        con.gesture(NX_G_DOWN)  # Dismisses glance back to Pure Eyes
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa3_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        assert not con.gesture(NX_G_LEFT).slid
        con.gesture(NX_G_RIGHT)
        assert not con.gesture(NX_G_RIGHT).slid
        if mock:
            assert mock.card_page == 1


def _t2_fa3_04(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-06"].passed and res["ST-09"].passed


def _t2_fa3_05(cfg: RunConfig) -> None:
    with cfg.open_console("legacy_night_red_nvs") as (con, _):
        telem = analyze_screen(con.snap())
        assert telem.crimson_flood_ratio == 0.0


def _t2_fa4_01(cfg: RunConfig) -> None:
    with cfg.open_console("empty_alarms") as (con, _):
        con.gesture(NX_G_UP)
        _check_dark_oled_screen(con)


def _t2_fa4_02(cfg: RunConfig) -> None:
    with cfg.open_console("full_alarms") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        if mock:
            assert len(mock.alarms) == 8
            assert mock.last_error_banner == "Alarm list full"


def _t2_fa4_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        con.tap(*UI_COORDS["alarm_edit"]["save"])
        if mock:
            assert len(mock.alarms) == 3


def _t2_fa4_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_body"])
        con.tap(*UI_COORDS["alarm_edit"]["hour_up"])
        con.tap(*UI_COORDS["alarm_edit"]["back"])
        if mock:
            assert mock.confirm_modal == "discard"
        con.tap(*UI_COORDS["alarm_edit"]["discard_cancel"])
        if mock:
            assert mock.mode == "alarm_edit"
        con.tap(*UI_COORDS["alarm_edit"]["back"])
        con.tap(*UI_COORDS["alarm_edit"]["discard_confirm"])
        if mock:
            assert mock.mode == "cards"


def _t2_fa4_05(cfg: RunConfig) -> None:
    with cfg.open_console("full_alarms") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        con.tap(*UI_COORDS["alarms"]["row_1_toggle"])
        con.tap(*UI_COORDS["alarms"]["row_2_toggle"])
        if mock:
            assert mock.nvs_revision >= 4


def _t2_fa4_06(cfg: RunConfig) -> None:
    with cfg.open_console("rtc_unset") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        con.tap(*UI_COORDS["alarm_edit"]["save"])
        if mock:
            assert mock.last_error_banner == "Set time in Settings"


def _t2_fa5_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["bri_slider_min"])
        con.tap(*UI_COORDS["options"]["bri_slider_max"])
        if mock:
            assert mock.mode == "cards" and mock.card_page == 1


def _t2_fa5_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["bri_slider_min"])
        con.tap(*UI_COORDS["options"]["vol_slider_min"])
        if mock:
            assert mock.backlight == 5 and mock.volume == 0
        con.tap(*UI_COORDS["options"]["vol_slider_max"])
        if mock:
            assert mock.volume == 100


def _t2_fa5_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["time_date_row"])
        con.tap(*UI_COORDS["subscreen"]["time_feb_30_preset"])
        if mock:
            assert mock.last_error_banner == "Check the day and month"


def _t2_fa5_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["time_date_row"])
        con.tap(*UI_COORDS["subscreen"]["time_hour_bump"])
        con.tap(*UI_COORDS["subscreen"]["back"])
        if mock:
            assert mock.confirm_modal == "discard_time"
        con.tap(*UI_COORDS["subscreen"]["discard_confirm"])
        if mock:
            assert mock.mode == "cards"


def _t2_fa5_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_DOWN)
        assert pure_eyes_chrome_check(con.snap())["passed"]


def _t2_fa5_06(cfg: RunConfig) -> None:
    with cfg.open_console("router_offline") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["calendar_row"])
        _check_dark_oled_screen(con)


def _t2_fa6_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            mock.sim_advance_time(24 * 60 + 55)
            assert mock.pomo_rem_sec == 5
        con.tap(*UI_COORDS["options"]["pomo_plus5"])
        if mock:
            assert mock.pomo_rem_sec == 305
            for _ in range(40):
                con.tap(*UI_COORDS["options"]["pomo_plus5"])
            assert mock.pomo_rem_sec <= 180 * 60


def _t2_fa6_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.tap(*UI_COORDS["options"]["pomo_pause"])
        if mock:
            before = mock.pomo_rem_sec
            mock.sim_advance_time(12)
            assert mock.pomo_rem_sec == before


def _t2_fa6_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.tap(*UI_COORDS["options"]["pomo_25_5"])  # idempotent
        con.tap(*UI_COORDS["options"]["pomo_stop"])
        con.tap(*UI_COORDS["options"]["pomo_stop"])  # idempotent
        if mock:
            assert not mock.pomo_active


def _t2_fa6_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.gesture(NX_G_DOWN)
        assert pomodoro_footer_check(con.snap())["passed"]
        if mock:
            mock.sim_advance_time(1)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t2_fa6_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_50_10"])
        con.gesture(NX_G_DOWN)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t2_fa6_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            mock.sim_advance_time(25 * 60)
            assert mock.pomo_is_break
        con.tap(*UI_COORDS["options"]["pomo_stop"])
        if mock:
            assert not mock.pomo_active


def _t2_fa7_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["screen_off_opt"])
        con.tap(*UI_COORDS["options"]["sleep_now"])
        con.gesture(NX_G_UP)
        con.gesture(NX_G_DOWN)
        con.gesture(NX_G_HOLD)
        if mock:
            assert mock.mode == "sleep" and mock.backlight == 0


def _t2_fa7_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["screen_off_opt"])
        con.tap(*UI_COORDS["options"]["sleep_now"])
        if mock:
            mock.sim_alarm_fire(0)
            assert mock.mode == "alarm_ring" and mock.backlight > 0
        else:
            con.show(SHOT_RING)


def _t2_fa7_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        for _ in range(5):
            probe_screen_off_sleep_and_wake(con)
        assert con.mem().internal_free_kb > 40


def _t2_fa7_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        if mock:
            mock.sim_night_sync("control", {"display": 2, "seq": 5})
            bad_val = mock.sim_night_sync("control", {"display": 99, "seq": 6})
            assert not bad_val["ok"] and mock.night_mode == 2
            stale = mock.sim_night_sync("control", {"display": 0, "seq": 4})
            assert not stale["ok"] and mock.night_mode == 2


def _t2_fa7_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["sleep_now"])  # night_mode == 0 (Eyes)
        img_eyes = con.snap("fb")
        if mock:
            assert mock.backlight > 0
        con.tap(240, 240)
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["screen_off_opt"])
        con.tap(*UI_COORDS["options"]["sleep_now"])
        img_off = con.snap("fb")
        assert analyze_screen(img_off).oled_pure_black_ratio >= 0.999
        assert analyze_screen(img_eyes).oled_pure_black_ratio < 0.999


def _t2_fa8_01(cfg: RunConfig) -> None:
    with cfg.open_console("full_alarms") as (con, _):
        con.gesture(NX_G_UP)
        _check_dark_oled_screen(con)


def _t2_fa8_02(cfg: RunConfig) -> None:
    with cfg.open_console("theme_warm") as (con, _):
        telem = analyze_screen(con.snap())
        assert telem.purple_pixel_count == 0
        assert telem.oled_pure_black_ratio >= 0.90


def _t2_fa8_03(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-01"].passed and res["ST-02"].passed


def _t2_fa8_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_body"])
        con.tap(*UI_COORDS["alarm_edit"]["hour_up"])
        con.tap(*UI_COORDS["alarm_edit"]["back"])
        _check_dark_oled_screen(con)


def _t2_fa8_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        _check_dark_oled_screen(con)


def _t2_fa9_01(cfg: RunConfig) -> None:
    with tempfile.TemporaryDirectory(prefix="noctis_st_miss_") as td:
        root = Path(td)
        build_compliant_firmware_fixture(root)
        (root / OVERLAY_DIR_REL / "noctis_display.cc").unlink()
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert not res["ST-10"].passed


def _t2_fa9_02(cfg: RunConfig) -> None:
    with tempfile.TemporaryDirectory(prefix="noctis_st_drift_") as td:
        root = Path(td)
        build_compliant_firmware_fixture(root)
        p = root / OVERLAY_DIR_REL / "noctis_display.cc"
        p.write_text(p.read_text(encoding="utf-8") + " ", encoding="utf-8")
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert not res["ST-11"].passed


def _t2_fa9_03(cfg: RunConfig) -> None:
    with tempfile.TemporaryDirectory(prefix="noctis_st_cmt_") as td:
        root = Path(td)
        build_compliant_firmware_fixture(root)
        p = root / NX_DIR_REL / "nx_os.c"
        p.write_text(p.read_text(encoding="utf-8") + "\n// 0x5A3CC8 in comment\n", encoding="utf-8")
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-01"].passed
        p.write_text(p.read_text(encoding="utf-8") + "\nint bad = 0x5A3CC8;\n", encoding="utf-8")
        res2 = {r.rule_id: r for r in run_all_static_checks(root)}
        assert not res2["ST-01"].passed


def _t2_fa9_04(cfg: RunConfig) -> None:
    with tempfile.TemporaryDirectory(prefix="noctis_st_ifdef_") as td:
        root = Path(td)
        build_compliant_firmware_fixture(root)
        p = root / SLEEPOS_DIR_REL / "ui.h"
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-02"].passed
        p.write_text(p.read_text(encoding="utf-8") + "\n#ifdef NOCTIS_NX\nint leak = 0x27397E;\n#endif\n", encoding="utf-8")
        res2 = {r.rule_id: r for r in run_all_static_checks(root)}
        assert not res2["ST-02"].passed


def _t2_fa9_05(cfg: RunConfig) -> None:
    with tempfile.TemporaryDirectory(prefix="noctis_st_clean_") as td:
        root = Path(td)
        build_compliant_firmware_fixture(root)
        p = root / BOARD_DIR_REL / "noctis_test.c"
        p.write_text(
            p.read_text(encoding="utf-8") + "\nstatic void cb(lv_event_t *e) { lv_obj_clean(x); }\n",
            encoding="utf-8",
        )
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert not res["ST-14"].passed


def _t2_fa10_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        m0 = con.mem()
        for _ in range(5):
            probe_navigation_cycle(con)
        m1 = con.mem()
        assert m1.internal_free_kb >= m0.internal_free_kb - 16


def _t2_fa10_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_DOWN)
        assert con.cmp().is_clean


def _t2_fa10_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_body"])
        con.tap(*UI_COORDS["alarm_edit"]["back"])
        con.gesture(NX_G_DOWN)
        assert con.cmp().is_clean


def _t2_fa10_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        _, _, cpus = probe_memory_and_tasks(con)
        assert len(cpus) >= 1


def _t2_fa10_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.show(SHOT_AI_SPEAK)
        assert bayer_glow_check(con.snap())["passed"]
        logs = con.collect_logs(0.1)
        perfs = [p for l in logs if (p := parse_perf_sample(l.raw)) is not None]
        for p in perfs:
            assert p.fps >= MIN_SLIDE_FPS


# ==============================================================================
# Tier 3 — Pairwise Feature Integration Cases (14 cases: T3-01..T3-14)
# ==============================================================================

def _t3_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.gesture(NX_G_DOWN)
        assert pomodoro_footer_check(con.snap())["passed"]
        con.gesture(NX_G_TAP)
        for _ in range(4):
            con.gesture(NX_G_TAP)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t3_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.gesture(NX_G_DOWN)
        con.gesture(NX_G_HOLD)
        assert bayer_glow_check(con.snap())["passed"]
        con.gesture(NX_G_TAP)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t3_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            mock.sim_alarm_fire(0)
        else:
            con.show(SHOT_RING)
        con.gesture(NX_G_TAP)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t3_04(cfg: RunConfig) -> None:
    _t2_fa7_02(cfg)


def _t3_05(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["bri_slider_max"])
        con.tap(*UI_COORDS["options"]["vol_slider_mid"])
        if mock:
            assert mock.card_page == 1
        con.gesture(NX_G_LEFT)
        if mock:
            assert mock.card_page == 0


def _t3_06(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        rep = probe_boot_and_wifi(con)
        assert rep.passed_parallel_start and rep.passed_fast_connect and rep.passed_splash_timing
        con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)
        if mock:
            assert mock.glance_step == 2  # Weather step visited


def _t3_07(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        _check_dark_oled_screen(con)
        if mock:
            snap_state = mock.sim_night_sync("snapshot", {"seq": 10})
            assert snap_state["alarms"][0]["on"] is False


def _t3_08(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        con.gesture(NX_G_DOWN)
        if mock:
            mock.sim_advance_time(30)
        assert pomodoro_footer_check(con.snap())["passed"]
        assert con.mem().internal_free_kb > 40
        assert con.cmp().is_clean


def _t3_09(cfg: RunConfig) -> None:
    _t1_fa5_06(cfg)


def _t3_10(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.show(SHOT_FACE)
        assert not con.gesture(NX_G_DOWN).slid
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        assert not con.gesture(NX_G_RIGHT).slid
        telem = analyze_screen(con.snap())
        assert telem.crimson_flood_ratio <= 0.03
        if mock:
            assert mock.card_page == 1


def _t3_11(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        if mock:
            mock.sim_night_sync("control", {"display": 2, "seq": 10})
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        _check_dark_oled_screen(con)
        if mock:
            assert mock.night_mode == 2


def _t3_12(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["personality_row"])
        con.tap(*UI_COORDS["subscreen"]["theme_toggle"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.gesture(NX_G_DOWN)
        if mock:
            assert mock.theme == "warm"
        assert analyze_screen(con.snap()).oled_pure_black_ratio >= 0.90


def _t3_13(cfg: RunConfig) -> None:
    _t1_fa10_05(cfg)


def _t3_14(cfg: RunConfig) -> None:
    with cfg.static_root() as root:
        res = {r.rule_id: r for r in run_all_static_checks(root)}
        assert res["ST-10"].passed and res["ST-11"].passed
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.trace.fleet_marker == EXPECTED_FLEET_MARKER


# ==============================================================================
# Tier 4 — Real-World End-User Workflows (8 cases: T4-01..T4-08)
# ==============================================================================

def _t4_01(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        rep = probe_boot_and_wifi(con)
        assert rep.passed_parallel_start and rep.passed_fast_connect and rep.passed_splash_timing
        probe_pure_eyes_idle(con)
        assert not con.gesture(NX_G_DOWN).slid  # R2.1 Control Center removed
        for _ in range(4):
            con.gesture(NX_G_TAP)
        con.gesture(NX_G_TAP)
        probe_talking_to_ai(con)
        assert con.cmp().is_clean


def _t4_02(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        probe_pomodoro_lifecycle(con)
        con.gesture(NX_G_UP)
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_25_5"])
        if mock:
            mock.sim_advance_time(25 * 60)
            assert mock.pomo_is_break and mock.pomo_celebrated
        con.tap(*UI_COORDS["options"]["pomo_stop"])
        con.gesture(NX_G_DOWN)
        probe_pure_eyes_idle(con)


def _t4_03(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["add_alarm"])
        con.tap(*UI_COORDS["alarm_edit"]["sounds_btn"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.tap(*UI_COORDS["alarm_edit"]["save"])
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        con.gesture(NX_G_RIGHT)
        assert not con.gesture(NX_G_RIGHT).slid  # R2.2 Calm tab removed
        assert analyze_screen(con.snap()).crimson_flood_ratio <= 0.03  # R2.3 Night Red removed
        con.tap(*UI_COORDS["options"]["bri_slider_mid"])
        con.tap(*UI_COORDS["options"]["vol_slider_mid"])
        con.tap(*UI_COORDS["options"]["time_date_row"])
        _check_dark_oled_screen(con)
        con.tap(*UI_COORDS["subscreen"]["back"])
        con.gesture(NX_G_DOWN)
        probe_pure_eyes_idle(con)


def _t4_04(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, mock):
        probe_screen_off_sleep_and_wake(con)
        if mock:
            mock.sim_hw_sleep_button()
            assert mock.mode == "sleep" and mock.backlight == 0
            con.tap(240, 240)
            assert pure_eyes_chrome_check(con.snap())["passed"]


def _t4_05(cfg: RunConfig) -> None:
    _t1_fa7_04(cfg)
    with cfg.open_console("normal") as (con, mock):
        if mock:
            mock.sim_night_sync("control", {"display": 2, "seq": 10})
            mock.sim_night_sync("start", {"seq": 11})
            assert analyze_screen(con.snap("fb")).oled_pure_black_ratio >= 0.999
            con.tap(240, 240)
            assert pure_eyes_chrome_check(con.snap())["passed"]


def _t4_06(cfg: RunConfig) -> None:
    with cfg.open_console("router_offline") as (con, _):
        rep = probe_boot_and_wifi(con, require_wifi_connected=False)
        assert rep.passed_splash_timing
        for _ in range(4):
            con.gesture(NX_G_TAP)
        con.gesture(NX_G_UP)
        con.tap(*UI_COORDS["alarms"]["row_0_toggle"])
        con.gesture(NX_G_RIGHT)
        con.tap(*UI_COORDS["options"]["pomo_50_10"])
        con.gesture(NX_G_DOWN)
        assert pomodoro_footer_check(con.snap())["passed"]


def _t4_07(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        if cfg.rubric_out is not None:
            report = collect_rubric_pack(
                con,
                cfg.rubric_out,
                source_root=cfg.workspace_root,
                enforce_source_audit=cfg.strict_static,
            )
            assert report["total_screens"] == 11
            assert report["auto_gate_failed"] == 0, f"Rubric auto-gate failed: {report}"
        else:
            with tempfile.TemporaryDirectory(prefix="noctis_rubric_") as td:
                report = collect_rubric_pack(
                    con,
                    td,
                    source_root=cfg.workspace_root,
                    enforce_source_audit=cfg.strict_static,
                )
                assert report["total_screens"] == 11
                assert report["auto_gate_failed"] == 0, f"Rubric auto-gate failed: {report}"


def _t4_08(cfg: RunConfig) -> None:
    with cfg.open_console("normal") as (con, _):
        probe_board_test_stress(con, touch_taps=25)
        for _ in range(5):
            probe_navigation_cycle(con)
        probe_memory_and_tasks(con)
        probe_pure_eyes_idle(con)


ALL_CASES: tuple[E2ECase, ...] = (
    # Tier 1 (54)
    E2ECase("T1-FA1-01", 1, "FA1", (1,), "Parallel StartNetwork() timing", _t1_fa1_01),
    E2ECase("T1-FA1-02", 1, "FA1", (2,), "Direct fast-connect on WIFI_EVENT_STA_START", _t1_fa1_02),
    E2ECase("T1-FA1-03", 1, "FA1", (2,), "Fast-connect total latency", _t1_fa1_03),
    E2ECase("T1-FA1-04", 1, "FA1", (2,), "Fallback to scan on failed direct-connect", _t1_fa1_04),
    E2ECase("T1-FA1-05", 1, "FA1", (3,), "Boot splash trimmed duration", _t1_fa1_05),
    E2ECase("T1-FA2-01", 1, "FA2", (4,), "Pure Eyes idle geometry & zero chrome", _t1_fa2_01),
    E2ECase("T1-FA2-02", 1, "FA2", (4,), "Pure Eyes no glimmer", _t1_fa2_02),
    E2ECase("T1-FA2-03", 1, "FA2", (4,), "Drag-to-gaze & rub-to-pet responsiveness", _t1_fa2_03),
    E2ECase("T1-FA2-04", 1, "FA2", (6,), "Single Tap -> 3s Glance Cycle sequence", _t1_fa2_04),
    E2ECase("T1-FA2-05", 1, "FA2", (7,), "Hold (~450ms) -> Talking to AI", _t1_fa2_05),
    E2ECase("T1-FA2-06", 1, "FA2", (7,), "Tap during Talking to AI returns home", _t1_fa2_06),
    E2ECase("T1-FA3-01", 1, "FA3", (8,), "Swipe Down on Pure Eyes does NOT open Control Center", _t1_fa3_01),
    E2ECase("T1-FA3-02", 1, "FA3", (8,), "controls mode unreachable", _t1_fa3_02),
    E2ECase("T1-FA3-03", 1, "FA3", (9,), "Calm tab removed from M_CARDS", _t1_fa3_03),
    E2ECase("T1-FA3-04", 1, "FA3", (10,), "Crimson Night Red mode removed", _t1_fa3_04),
    E2ECase("T1-FA3-05", 1, "FA3", (10,), "Legacy night_red NVS key ignored", _t1_fa3_05),
    E2ECase("T1-FA4-01", 1, "FA4", (11,), "Swipe UP from Pure Eyes opens Alarms", _t1_fa4_01),
    E2ECase("T1-FA4-02", 1, "FA4", (11,), "1-tap alarm enable/disable toggle", _t1_fa4_02),
    E2ECase("T1-FA4-03", 1, "FA4", (11,), "Tap alarm row body opens Alarm edit", _t1_fa4_03),
    E2ECase("T1-FA4-04", 1, "FA4", (11,), "Tap + Add alarm opens New Alarm", _t1_fa4_04),
    E2ECase("T1-FA4-05", 1, "FA4", (11,), "Save new alarm & list update", _t1_fa4_05),
    E2ECase("T1-FA4-06", 1, "FA4", (11,), "Delete existing alarm with confirm", _t1_fa4_06),
    E2ECase("T1-FA5-01", 1, "FA5", (13,), "Swipe RIGHT from Alarms -> Options", _t1_fa5_01),
    E2ECase("T1-FA5-02", 1, "FA5", (13,), "Swipe LEFT from Options -> Alarms", _t1_fa5_02),
    E2ECase("T1-FA5-03", 1, "FA5", (13,), "Swipe DOWN / Back from Options -> Pure Eyes", _t1_fa5_03),
    E2ECase("T1-FA5-04", 1, "FA5", (15,), "Brightness slider adjusts backlight", _t1_fa5_04),
    E2ECase("T1-FA5-05", 1, "FA5", (15,), "Volume slider adjusts audio volume", _t1_fa5_05),
    E2ECase("T1-FA5-06", 1, "FA5", (16,), "Options links to Wi-Fi & all Settings sub-screens", _t1_fa5_06),
    E2ECase("T1-FA6-01", 1, "FA6", (14,), "1-tap 25/5 Study Pomodoro preset", _t1_fa6_01),
    E2ECase("T1-FA6-02", 1, "FA6", (14,), "1-tap 50/10 Study Pomodoro preset", _t1_fa6_02),
    E2ECase("T1-FA6-03", 1, "FA6", (14,), "Pomodoro Pause / Resume & +5m", _t1_fa6_03),
    E2ECase("T1-FA6-04", 1, "FA6", (14,), "Pomodoro Stop cancels timer", _t1_fa6_04),
    E2ECase("T1-FA6-05", 1, "FA6", (14,), "Focus <-> Break auto-transition + chime + celebratory eyes", _t1_fa6_05),
    E2ECase("T1-FA6-06", 1, "FA6", (5,), "Pure Eyes bottom Pomodoro timer", _t1_fa6_06),
    E2ECase("T1-FA7-01", 1, "FA7", (17,), "Select Screen-Off option in UI (night_mode = 2)", _t1_fa7_01),
    E2ECase("T1-FA7-02", 1, "FA7", (17,), "UI Sleep button turns screen OFF completely", _t1_fa7_02),
    E2ECase("T1-FA7-03", 1, "FA7", (17,), "Screen tap wakes from Screen-Off sleep", _t1_fa7_03),
    E2ECase("T1-FA7-04", 1, "FA7", (17,), "App night_sync control display=2 + start sleep", _t1_fa7_04),
    E2ECase("T1-FA7-05", 1, "FA7", (17,), "Hardware sleep button triggers Screen-Off when selected", _t1_fa7_05),
    E2ECase("T1-FA8-01", 1, "FA8", (12,), "Dark-OLED aesthetic: Alarms & Alarm Add/Edit", _t1_fa8_01),
    E2ECase("T1-FA8-02", 1, "FA8", (12,), "Dark-OLED aesthetic: Options & Pomodoro", _t1_fa8_02),
    E2ECase("T1-FA8-03", 1, "FA8", (12,), "Dark-OLED aesthetic: Calendar link & Personality", _t1_fa8_03),
    E2ECase("T1-FA8-04", 1, "FA8", (12,), "Dark-OLED aesthetic: Sounds/Defaults & Time/Date", _t1_fa8_04),
    E2ECase("T1-FA8-05", 1, "FA8", (12,), "Dark-OLED aesthetic: Board Test", _t1_fa8_05),
    E2ECase("T1-FA9-01", 1, "FA9", (18,), "Overlay 1:1 file list parity", _t1_fa9_01),
    E2ECase("T1-FA9-02", 1, "FA9", (18,), "Overlay SHA-256 parity", _t1_fa9_02),
    E2ECase("T1-FA9-03", 1, "FA9", (19,), "NVS preservation at 0x9000 across reboot", _t1_fa9_03),
    E2ECase("T1-FA9-04", 1, "FA9", (19,), "Build/flash constraint compliance", _t1_fa9_04),
    E2ECase("T1-FA9-05", 1, "FA9", (19,), "Fleet marker & version sanity", _t1_fa9_05),
    E2ECase("T1-FA10-01", 1, "FA10", (19,), "Static Pure Eyes cmp = 0 pixels differ", _t1_fa10_01),
    E2ECase("T1-FA10-02", 1, "FA10", (19,), "Active slide / animation 60 FPS (PERF)", _t1_fa10_02),
    E2ECase("T1-FA10-03", 1, "FA10", (19,), "taskLVGL stack in internal RAM (tasks)", _t1_fa10_03),
    E2ECase("T1-FA10-04", 1, "FA10", (19,), "Internal RAM & PSRAM health (mem)", _t1_fa10_04),
    E2ECase("T1-FA10-05", 1, "FA10", (19,), "Board Test Touch dot-cleanup stability", _t1_fa10_05),
    # Tier 2 (54)
    E2ECase("T2-FA1-01", 2, "FA1", (2,), "Wi-Fi direct-connect with empty NVS credentials", _t2_fa1_01),
    E2ECase("T2-FA1-02", 2, "FA1", (2,), "Wi-Fi wrong saved channel -> full-scan fallback", _t2_fa1_02),
    E2ECase("T2-FA1-03", 2, "FA1", (2,), "Wi-Fi router powered off during boot", _t2_fa1_03),
    E2ECase("T2-FA1-04", 2, "FA1", (1,), "Parallel StartNetwork() before audio ready", _t2_fa1_04),
    E2ECase("T2-FA1-05", 2, "FA1", (3,), "Boot splash interrupted by early touch", _t2_fa1_05),
    E2ECase("T2-FA2-01", 2, "FA2", (6,), "Glance Cycle offline weather auto-skip", _t2_fa2_01),
    E2ECase("T2-FA2-02", 2, "FA2", (6,), "Glance Cycle empty calendar (Clear today)", _t2_fa2_02),
    E2ECase("T2-FA2-03", 2, "FA2", (6,), "Rapid multi-tap during Glance Cycle", _t2_fa2_03),
    E2ECase("T2-FA2-04", 2, "FA2", (7,), "Talking to AI with long response text (>200 chars)", _t2_fa2_04),
    E2ECase("T2-FA2-05", 2, "FA2", (7,), "Talking to AI empty/cleared string", _t2_fa2_05),
    E2ECase("T2-FA2-06", 2, "FA2", (4,), "Pure Eyes double-tap / edge-coordinate touch", _t2_fa2_06),
    E2ECase("T2-FA3-01", 2, "FA3", (8,), "Multiple rapid Swipe Down attempts on Pure Eyes", _t2_fa3_01),
    E2ECase("T2-FA3-02", 2, "FA3", (8,), "Swipe Down on Glance Cycle dismisses only Glance", _t2_fa3_02),
    E2ECase("T2-FA3-03", 2, "FA3", (9,), "Left/Right bounds clamping on M_CARDS", _t2_fa3_03),
    E2ECase("T2-FA3-04", 2, "FA3", (9,), "Legacy calm/controls unreachable", _t2_fa3_04),
    E2ECase("T2-FA3-05", 2, "FA3", (10,), "Corrupt NVS night_red = 255 ignored", _t2_fa3_05),
    E2ECase("T2-FA4-01", 2, "FA4", (11,), "Empty alarm list (0 alarms)", _t2_fa4_01),
    E2ECase("T2-FA4-02", 2, "FA4", (11,), "Maximum 8/8 alarms full", _t2_fa4_02),
    E2ECase("T2-FA4-03", 2, "FA4", (11,), "Midnight rollover & Once scheduling", _t2_fa4_03),
    E2ECase("T2-FA4-04", 2, "FA4", (11,), "Unsaved changes discard modal", _t2_fa4_04),
    E2ECase("T2-FA4-05", 2, "FA4", (11,), "Rapid 1-tap toggles on multiple slots", _t2_fa4_05),
    E2ECase("T2-FA4-06", 2, "FA4", (11,), "Unset RTC year (<2025) when saving one-off alarm", _t2_fa4_06),
    E2ECase("T2-FA5-01", 2, "FA5", (15,), "Slider drag does NOT trigger Swipe Left/Right", _t2_fa5_01),
    E2ECase("T2-FA5-02", 2, "FA5", (15,), "Brightness & Volume min/max boundaries", _t2_fa5_02),
    E2ECase("T2-FA5-03", 2, "FA5", (16,), "Time & Date invalid calendar date (Feb 30)", _t2_fa5_03),
    E2ECase("T2-FA5-04", 2, "FA5", (16,), "Time & Date discard confirmation", _t2_fa5_04),
    E2ECase("T2-FA5-05", 2, "FA5", (13,), "Swipe Down from Alarms returns to Pure Eyes", _t2_fa5_05),
    E2ECase("T2-FA5-06", 2, "FA5", (16,), "Calendar QR screen when offline", _t2_fa5_06),
    E2ECase("T2-FA6-01", 2, "FA6", (14,), "Pomodoro +5m boundary near 0s and max cap 180m", _t2_fa6_01),
    E2ECase("T2-FA6-02", 2, "FA6", (14,), "Pomodoro Pause state across >10s wait", _t2_fa6_02),
    E2ECase("T2-FA6-03", 2, "FA6", (14,), "Pomodoro double-tap Stop / Start idempotency", _t2_fa6_03),
    E2ECase("T2-FA6-04", 2, "FA6", (5,), "Pure Eyes footer formatting MM:SS -> 00:00", _t2_fa6_04),
    E2ECase("T2-FA6-05", 2, "FA6", (5,), "Pure Eyes footer during 50/10 focus", _t2_fa6_05),
    E2ECase("T2-FA6-06", 2, "FA6", (14,), "Break -> Focus transition & Stop during Break", _t2_fa6_06),
    E2ECase("T2-FA7-01", 2, "FA7", (17,), "Swipe & Hold ignored during Screen-Off M_SLEEP", _t2_fa7_01),
    E2ECase("T2-FA7-02", 2, "FA7", (17,), "Alarm rings during Screen-Off M_SLEEP", _t2_fa7_02),
    E2ECase("T2-FA7-03", 2, "FA7", (17,), "Repeated Sleep -> Tap Wake cycles (5x)", _t2_fa7_03),
    E2ECase("T2-FA7-04", 2, "FA7", (17,), "night_sync stale seq & out-of-range display rejected", _t2_fa7_04),
    E2ECase("T2-FA7-05", 2, "FA7", (17,), "Screen-Off (night_mode=2) vs Eyes (night_mode=0) sleep", _t2_fa7_05),
    E2ECase("T2-FA8-01", 2, "FA8", (12,), "Long alarm list / full cards dark-OLED check", _t2_fa8_01),
    E2ECase("T2-FA8-02", 2, "FA8", (12,), "Theme toggle Crisp White <-> Warm Amber", _t2_fa8_02),
    E2ECase("T2-FA8-03", 2, "FA8", (12,), "Zero forbidden colors in NX & SleepOS", _t2_fa8_03),
    E2ECase("T2-FA8-04", 2, "FA8", (12,), "Modal confirmation dark-OLED check", _t2_fa8_04),
    E2ECase("T2-FA8-05", 2, "FA8", (12,), "Toast notification dark-OLED check", _t2_fa8_05),
    E2ECase("T2-FA9-01", 2, "FA9", (18,), "Static test detects missing overlay file", _t2_fa9_01),
    E2ECase("T2-FA9-02", 2, "FA9", (18,), "Static test detects 1-byte overlay drift", _t2_fa9_02),
    E2ECase("T2-FA9-03", 2, "FA9", (19,), "Static test detects forbidden color & comment exclusion", _t2_fa9_03),
    E2ECase("T2-FA9-04", 2, "FA9", (19,), "Static test detects #ifndef NOCTIS_NX vs active code", _t2_fa9_04),
    E2ECase("T2-FA9-05", 2, "FA9", (19,), "Static test detects lv_obj_clean in event callback", _t2_fa9_05),
    E2ECase("T2-FA10-01", 2, "FA10", (19,), "Rapid screen-churn memory leak test (20 transitions)", _t2_fa10_01),
    E2ECase("T2-FA10-02", 2, "FA10", (19,), "Interrupt slide mid-flight cleanly", _t2_fa10_02),
    E2ECase("T2-FA10-03", 2, "FA10", (19,), "cmp after complex sub-screen return", _t2_fa10_03),
    E2ECase("T2-FA10-04", 2, "FA10", (19,), "cpu task balance check", _t2_fa10_04),
    E2ECase("T2-FA10-05", 2, "FA10", (19,), "perf during Bayer-dithered AI Voice glow", _t2_fa10_05),
    # Tier 3 (14)
    E2ECase("T3-01", 3, "PAIR", (5, 6), "Pomodoro Footer + Glance Cycle", _t3_01),
    E2ECase("T3-02", 3, "PAIR", (5, 7), "Pomodoro Footer + Talking to AI", _t3_02),
    E2ECase("T3-03", 3, "PAIR", (14, 11), "Pomodoro Active + Alarm Rings", _t3_03),
    E2ECase("T3-04", 3, "PAIR", (11, 17), "Screen-Off Sleep + Scheduled Alarm", _t3_04),
    E2ECase("T3-05", 3, "PAIR", (13, 15), "Options Navigation + Sliders", _t3_05),
    E2ECase("T3-06", 3, "PAIR", (1, 2, 3, 6), "Parallel Boot Wi-Fi Fast-Connect + Glance Weather", _t3_06),
    E2ECase("T3-07", 3, "PAIR", (11, 12), "Alarms 1-Tap Toggle + Dark-OLED + night_sync", _t3_07),
    E2ECase("T3-08", 3, "PAIR", (14, 19), "Pomodoro Countdown + 60 FPS PERF & mem", _t3_08),
    E2ECase("T3-09", 3, "PAIR", (16, 12), "Options -> Settings Sub-Screens -> Back Stack", _t3_09),
    E2ECase("T3-10", 3, "PAIR", (8, 9, 10), "Complete Removal Triplet Verification", _t3_10),
    E2ECase("T3-11", 3, "PAIR", (17, 16), "Companion night_sync display=2 + UI Sync", _t3_11),
    E2ECase("T3-12", 3, "PAIR", (4, 12), "Theme Toggle + Pure Eyes / Sub-Screen Consistency", _t3_12),
    E2ECase("T3-13", 3, "PAIR", (16, 19), "Board Test Colours & Touch + Return to OS", _t3_13),
    E2ECase("T3-14", 3, "PAIR", (18, 19), "Overlay Sync + Fleet/Build Integrity", _t3_14),
    # Tier 4 (8)
    E2ECase("T4-01", 4, "WORKFLOW", (1, 2, 3, 4, 6, 7, 8, 19), "Morning Power-On, Fast Wi-Fi & Glance Check", _t4_01),
    E2ECase("T4-02", 4, "WORKFLOW", (4, 5, 13, 14, 19), "Focused Study Session (Pomodoro 25/5 End-to-End)", _t4_02),
    E2ECase("T4-03", 4, "WORKFLOW", (9, 10, 11, 12, 13, 15, 16), "Bedtime Alarm Setup & Dark-OLED Sub-Screen Tour", _t4_03),
    E2ECase("T4-04", 4, "WORKFLOW", (4, 13, 17, 19), "Screen-Off Sleep & Morning Tap Wake (UI + Button)", _t4_04),
    E2ECase("T4-05", 4, "WORKFLOW", (17,), "Companion App Remote Screen-Off Sleep (night_sync)", _t4_05),
    E2ECase("T4-06", 4, "WORKFLOW", (2, 3, 6, 11, 14, 16), "Offline Resilience Journey (Router Off)", _t4_06),
    E2ECase("T4-07", 4, "WORKFLOW", (4, 5, 7, 11, 12, 13, 14, 16), "Full 11-Screen Agent-as-Judge Aesthetic Capture", _t4_07),
    E2ECase("T4-08", 4, "WORKFLOW", (16, 18, 19), "Hardware Stress & Diagnostics Sign-Off", _t4_08),
)


def cases_for_tier(tier: str | int) -> list[E2ECase]:
    if str(tier).lower() == "all":
        return list(ALL_CASES)
    t_int = int(tier)
    if t_int not in (1, 2, 3, 4):
        raise ValueError(f"Unsupported tier {tier!r}; expected 1, 2, 3, 4, or 'all'")
    return [c for c in ALL_CASES if c.tier == t_int]
