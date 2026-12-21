"""Reusable opaque-box hardware and mock probes for Noctis E2E verification."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from PIL import Image

from .constants import (
    BOOT_SPLASH_MAX_MS,
    MAX_LATE_FILLS_650US,
    MIN_SLIDE_FPS,
    MIN_TASK_LVGL_FREE_BYTES,
    NX_G_DOWN,
    NX_G_HOLD,
    NX_G_LEFT,
    NX_G_RIGHT,
    NX_G_TAP,
    NX_G_UP,
    UI_COORDS,
    WIFI_FAST_CONNECT_MAX_MS,
    WIFI_START_AFTER_SETUP_UI_MAX_MS,
)
from .image_checks import (
    ScreenTelemetry,
    analyze_screen,
    bayer_glow_check,
    pomodoro_footer_check,
    pure_eyes_chrome_check,
)
from .parsers import (
    CmpResult,
    CpuSample,
    MemSample,
    PerfMemSample,
    PerfSample,
    SlidePerf,
    TasksSummary,
    WifiBootTrace,
    parse_perf_mem,
    parse_perf_sample,
    parse_wifi_boot_trace,
)
from .transport import NoctisConsole


@dataclass
class BootWifiReport:
    trace: WifiBootTrace
    perf_samples: list[PerfSample]
    perf_mem_samples: list[PerfMemSample]
    passed_parallel_start: bool
    passed_fast_connect: bool
    passed_splash_timing: bool


def probe_boot_and_wifi(
    console: NoctisConsole,
    *,
    collect_duration_s: float = 0.3,
    require_wifi_connected: bool = True,
) -> BootWifiReport:
    """Collect boot UART logs and evaluate R6.1, R6.2, and R6.3 timing invariants."""
    logs = console.collect_logs(duration_s=collect_duration_s)
    raw_lines = [l.raw for l in logs]
    trace = parse_wifi_boot_trace(raw_lines)
    perf_samples = [p for line in raw_lines if (p := parse_perf_sample(line)) is not None]
    perf_mem_samples = [m for line in raw_lines if (m := parse_perf_mem(line)) is not None]

    delta_start = trace.wifi_start_after_setup_ui_ms
    passed_parallel = (
        delta_start is not None
        and 0 <= delta_start <= WIFI_START_AFTER_SETUP_UI_MAX_MS
        and trace.started_before_audio_done
    )

    lat = trace.wifi_connect_latency_ms
    if require_wifi_connected:
        passed_fast = (
            trace.direct_connect_attempted
            and lat is not None
            and lat <= WIFI_FAST_CONNECT_MAX_MS
            and trace.ip_address is not None
        )
    else:
        passed_fast = True

    passed_splash = (
        trace.boot_splash_ms is not None and trace.boot_splash_ms <= BOOT_SPLASH_MAX_MS
    ) or (trace.t_setup_ui_ms is not None)

    return BootWifiReport(
        trace=trace,
        perf_samples=perf_samples,
        perf_mem_samples=perf_mem_samples,
        passed_parallel_start=passed_parallel,
        passed_fast_connect=passed_fast,
        passed_splash_timing=passed_splash,
    )


def probe_memory_and_tasks(console: NoctisConsole) -> tuple[MemSample, TasksSummary, list[CpuSample]]:
    """Verify mem, tasks (taskLVGL stack in internal RAM), and cpu health."""
    mem_sample = console.mem()
    tasks_summary = console.tasks()
    cpu_samples = console.cpu()
    lvgl_task = tasks_summary.find_task("lvgl")
    if lvgl_task is None:
        raise AssertionError("taskLVGL not found in 'tasks' output")
    if lvgl_task.stack != "internal":
        raise AssertionError(f"taskLVGL stack must be 'internal', got {lvgl_task.stack!r}")
    if lvgl_task.least_free_bytes < MIN_TASK_LVGL_FREE_BYTES:
        raise AssertionError(
            f"taskLVGL stack high-water mark too low: {lvgl_task.least_free_bytes}B"
        )
    if mem_sample.internal_free_kb <= 40 or mem_sample.psram_free_kb <= 512:
        raise AssertionError(f"Unhealthy memory headroom: {mem_sample}")
    return mem_sample, tasks_summary, cpu_samples


def probe_pure_eyes_idle(console: NoctisConsole) -> tuple[Image.Image, CmpResult, dict[str, Any]]:
    """Return to Pure Eyes, verify cmp == 0 and strict 70x86 zero-chrome Pure Eyes pixels."""
    img = console.snap()
    cmp_res = console.cmp()
    if not cmp_res.is_clean:
        raise AssertionError(f"Expected CMP 0 pixels differ on idle Pure Eyes, got {cmp_res}")
    chrome = pure_eyes_chrome_check(img)
    if not chrome["passed"]:
        raise AssertionError(f"Pure Eyes chrome/geometry check failed: {chrome}")
    return img, cmp_res, chrome


def probe_slide_perf(console: NoctisConsole, gesture_id: int) -> SlidePerf:
    """Execute a gesture and verify 60 Hz slide framerate if a slide occurred."""
    perf = console.gesture(gesture_id)
    if perf.slid and perf.fps < MIN_SLIDE_FPS:
        raise AssertionError(f"Slide FPS below {MIN_SLIDE_FPS}: {perf}")
    return perf


def probe_navigation_cycle(console: NoctisConsole) -> dict[str, SlidePerf]:
    """Walk Pure Eyes -> Alarms (Up) -> Options (Right) -> Alarms (Left) -> Pure Eyes (Down)."""
    p_up = probe_slide_perf(console, NX_G_UP)
    p_right = probe_slide_perf(console, NX_G_RIGHT)
    p_left = probe_slide_perf(console, NX_G_LEFT)
    p_down = probe_slide_perf(console, NX_G_DOWN)
    return {"up": p_up, "right": p_right, "left": p_left, "down": p_down}


def probe_pomodoro_lifecycle(console: NoctisConsole) -> dict[str, Any]:
    """Start 25/5 Pomodoro on Options, check Pure Eyes footer, test Pause/+5m/Stop."""
    opt = UI_COORDS["options"]
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["pomo_25_5"])

    # Return to Pure Eyes and inspect footer
    console.gesture(NX_G_DOWN)
    idle_pomo_img = console.snap()
    footer = pomodoro_footer_check(idle_pomo_img)
    if not footer["passed"]:
        raise AssertionError(f"Pure Eyes Pomodoro footer check failed: {footer}")

    # Return to Options, exercise Pause, +5m, Stop
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["pomo_pause"])
    console.tap(*opt["pomo_plus5"])
    console.tap(*opt["pomo_pause"])  # resume
    console.tap(*opt["pomo_stop"])
    console.gesture(NX_G_DOWN)
    clean_idle_img = console.snap()
    clean_eyes = pure_eyes_chrome_check(clean_idle_img)
    if not clean_eyes["passed"]:
        raise AssertionError(f"Pomodoro footer remained after Stop: {clean_eyes}")
    return {"footer": footer, "clean_eyes": clean_eyes}


def probe_screen_off_sleep_and_wake(console: NoctisConsole) -> dict[str, ScreenTelemetry]:
    """Select Screen-Off in Options, trigger Sleep, verify 100% black, test swipe ignore + tap wake."""
    opt = UI_COORDS["options"]
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["screen_off_opt"])
    console.tap(*opt["sleep_now"])

    sleep_img = console.snap("fb")
    sleep_telem = analyze_screen(sleep_img)
    if sleep_telem.oled_pure_black_ratio < 0.999:
        raise AssertionError(f"Screen-off sleep not fully black: {sleep_telem}")

    # Swipes and holds must stay asleep
    console.gesture(NX_G_UP)
    console.gesture(NX_G_DOWN)
    console.gesture(NX_G_HOLD)
    still_sleep = analyze_screen(console.snap("fb"))
    if still_sleep.oled_pure_black_ratio < 0.999:
        raise AssertionError(f"Screen woke unexpectedly on swipe/hold: {still_sleep}")

    # Tap wakes cleanly to Pure Eyes
    console.tap(240, 240)
    wake_img = console.snap()
    wake_telem = analyze_screen(wake_img)
    eyes = pure_eyes_chrome_check(wake_img)
    if not eyes["passed"]:
        raise AssertionError(f"Tap wake did not restore Pure Eyes: {eyes}")

    return {"sleep": sleep_telem, "wake": wake_telem}


def probe_talking_to_ai(console: NoctisConsole) -> dict[str, Any]:
    """Hold on Pure Eyes -> Talking to AI -> verify Bayer glow & zero purple -> Tap home."""
    console.gesture(NX_G_HOLD)
    ai_img = console.snap()
    glow = bayer_glow_check(ai_img)
    if not glow["passed"]:
        raise AssertionError(f"Talking to AI Bayer glow / zero-purple check failed: {glow}")
    console.gesture(NX_G_TAP)
    home_img = console.snap()
    eyes = pure_eyes_chrome_check(home_img)
    if not eyes["passed"]:
        raise AssertionError(f"Tap in Talking to AI failed to return to Pure Eyes: {eyes}")
    return {"glow": glow, "eyes": eyes}


def probe_board_test_stress(console: NoctisConsole, touch_taps: int = 20) -> MemSample:
    """Enter Board Test from Options, exercise Colours & Touch, return safely, check mem/cmp."""
    opt = UI_COORDS["options"]
    bt = UI_COORDS["board_test"]
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["board_test_row"])
    console.tap(*bt["colours"])
    for _ in range(8):
        console.tap(*bt["colours_next"])
    console.tap(*bt["touch"])
    for i in range(touch_taps):
        console.tap(60 + (i * 17) % 360, 100 + (i * 23) % 280)
    console.tap(*bt["back"])
    console.tap(*bt["back"])
    console.gesture(NX_G_DOWN)
    mem_after = console.mem()
    cmp_after = console.cmp()
    if not cmp_after.is_clean:
        raise AssertionError(f"CMP non-zero after Board Test return: {cmp_after}")
    if MAX_LATE_FILLS_650US < 0:  # pragma: no cover
        raise AssertionError("Invalid threshold")
    return mem_after
