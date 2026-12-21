"""Serial transport layer, fixed devcon wrapper, and stateful MockSerialTransport."""

from __future__ import annotations

import time
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol, runtime_checkable

from PIL import Image, ImageDraw

from .constants import (
    DEFAULT_BAUD,
    DEFAULT_SERIAL_TIMEOUT,
    EYE_CY,
    EYE_H,
    EYE_W,
    EXPECTED_FLEET_MARKER,
    LEFT_EYE_CX,
    MAX_CONSOLE_CMD_BYTES,
    NX_G_DOWN,
    NX_G_HOLD,
    NX_G_LEFT,
    NX_G_RIGHT,
    NX_G_TAP,
    NX_G_UP,
    POMO_FOOTER_ROI,
    RIGHT_EYE_CX,
    SCREEN_HEIGHT,
    SCREEN_WIDTH,
    SHOT_AI_LISTEN,
    SHOT_AI_SPEAK,
    SHOT_ALARM,
    SHOT_CLOCK,
    SHOT_FACE,
    SHOT_MENU,
    SHOT_MORNING,
    SHOT_RING,
    SHOT_TIME,
    UI_COORDS,
    VOICE_GLOW_ROI,
)
from .image_checks import image_to_rgb565_le, rgb565_le_to_image
from .parsers import (
    CmpResult,
    CpuSample,
    LcdStatus,
    LogLine,
    MemSample,
    PmicStatus,
    SlidePerf,
    TasksSummary,
    parse_cmp,
    parse_cpu,
    parse_lcd,
    parse_log_line,
    parse_mem_command,
    parse_pmic,
    parse_slide_perf,
    parse_tasks,
    strip_ansi,
)


class ConsoleError(RuntimeError):
    """Raised when the board dev console returns an ERR response or malformed framing."""


@runtime_checkable
class SerialTransport(Protocol):
    def open(self) -> None: ...
    def close(self) -> None: ...
    def read(self, size: int = 4096) -> bytes: ...
    def write(self, data: bytes) -> int: ...
    def reset_input_buffer(self) -> None: ...


class PySerialTransport:
    """Hardware UART0 transport matching firmware/tools/devcon.py parameters."""

    def __init__(
        self,
        port: str,
        baudrate: int = DEFAULT_BAUD,
        timeout: float = DEFAULT_SERIAL_TIMEOUT,
    ) -> None:
        self.port = port
        self.baudrate = baudrate
        self.timeout = timeout
        self._ser = None

    def open(self) -> None:
        import serial  # Deferred so --dry-run has zero port dependency

        s = serial.Serial()
        s.port = self.port
        s.baudrate = self.baudrate
        s.timeout = self.timeout
        s.dtr = False
        s.rts = False
        s.open()
        time.sleep(0.1)
        s.reset_input_buffer()
        self._ser = s

    def close(self) -> None:
        if self._ser is not None:
            self._ser.close()
            self._ser = None

    def read(self, size: int = 4096) -> bytes:
        if self._ser is None:
            raise RuntimeError("Serial port is not open")
        return self._ser.read(size)

    def write(self, data: bytes) -> int:
        if self._ser is None:
            raise RuntimeError("Serial port is not open")
        return int(self._ser.write(data))

    def reset_input_buffer(self) -> None:
        if self._ser is not None:
            self._ser.reset_input_buffer()


class NoctisConsole:
    """Protocol-accurate devcon wrapper fixing devcon.py's framing and token bugs."""

    def __init__(self, transport: SerialTransport) -> None:
        self.transport = transport
        self._rx_buf = bytearray()
        self._async_logs: list[LogLine] = []
        self._opened = False

    def open(self) -> "NoctisConsole":
        if not self._opened:
            self.transport.open()
            self._rx_buf.clear()
            self._async_logs.clear()
            self._opened = True
        return self

    def close(self) -> None:
        if self._opened:
            self.transport.close()
            self._rx_buf.clear()
            self._async_logs.clear()
            self._opened = False

    def __enter__(self) -> "NoctisConsole":
        return self.open()

    def __exit__(self, exc_type, exc_val, exc_tb) -> None:
        self.close()

    def _capture_async_logs(self, raw_bytes: bytes) -> None:
        if not raw_bytes:
            return
        text = strip_ansi(raw_bytes.decode(errors="replace"))
        for line in text.splitlines():
            parsed = parse_log_line(line)
            if parsed is not None:
                self._async_logs.append(parsed)

    def _send_cmd(self, cmd: str) -> None:
        encoded = cmd.encode("ascii")
        if len(encoded) > MAX_CONSOLE_CMD_BYTES:
            raise ValueError(
                f"Command exceeds {MAX_CONSOLE_CMD_BYTES}-byte s_con_cmd limit: {len(encoded)}B ({cmd!r})"
            )
        self.transport.write(encoded + b"\n")

    def _read_until_any(
        self,
        tokens: tuple[bytes, ...],
        timeout: float = 10.0,
    ) -> tuple[bytes, bytes]:
        deadline = time.monotonic() + timeout
        while True:
            best_idx = -1
            best_tok = b""
            for tok in tokens:
                idx = self._rx_buf.find(tok)
                if idx >= 0 and (best_idx < 0 or idx < best_idx):
                    best_idx = idx
                    best_tok = tok
            if best_idx >= 0:
                before = bytes(self._rx_buf[:best_idx])
                del self._rx_buf[: best_idx + len(best_tok)]
                self._capture_async_logs(before)
                return before, best_tok
            if time.monotonic() >= deadline:
                raise TimeoutError(f"Timed out waiting for any of {tokens!r} from board")
            chunk = self.transport.read(4096)
            if chunk:
                self._rx_buf.extend(chunk)
            else:
                time.sleep(0.005)

    def _read_line_tail(self, timeout: float = 5.0) -> bytes:
        deadline = time.monotonic() + timeout
        while True:
            nl = self._rx_buf.find(b"\n")
            if nl >= 0:
                line = bytes(self._rx_buf[:nl])
                del self._rx_buf[: nl + 1]
                return line.rstrip(b"\r")
            if time.monotonic() >= deadline:
                raise TimeoutError("Timed out waiting for newline from board")
            chunk = self.transport.read(4096)
            if chunk:
                self._rx_buf.extend(chunk)
            else:
                time.sleep(0.005)

    def _expect_matching_line(self, parser_fn, timeout: float = 10.0):
        """Read complete lines until parser_fn(cleaned_line) returns non-None or ERR is seen."""
        deadline = time.monotonic() + timeout
        while True:
            rem = max(0.05, deadline - time.monotonic())
            raw_line = self._read_line_tail(timeout=rem).decode(errors="replace")
            cleaned = strip_ansi(raw_line).strip()
            if not cleaned:
                if time.monotonic() >= deadline:
                    raise TimeoutError("Timed out waiting for matching board reply")
                continue
            if cleaned.startswith("ERR "):
                raise ConsoleError(cleaned)
            parsed = parser_fn(cleaned)
            if parsed is not None:
                return parsed
            env = parse_log_line(cleaned)
            if env is not None:
                self._async_logs.append(env)
            if time.monotonic() >= deadline:
                raise TimeoutError(f"Timed out waiting for matching reply (last line: {cleaned!r})")

    def _read_exact(self, nbytes: int, timeout: float = 30.0) -> bytes:
        deadline = time.monotonic() + timeout
        while len(self._rx_buf) < nbytes:
            if time.monotonic() >= deadline:
                raise TimeoutError(
                    f"Short read from board: got {len(self._rx_buf)} of {nbytes} bytes"
                )
            chunk = self.transport.read(max(4096, nbytes - len(self._rx_buf)))
            if chunk:
                self._rx_buf.extend(chunk)
            else:
                time.sleep(0.005)
        out = bytes(self._rx_buf[:nbytes])
        del self._rx_buf[:nbytes]
        return out

    def _expect_ok(self, timeout: float = 10.0) -> None:
        _, tok = self._read_until_any((b"OK", b"ERR "), timeout=timeout)
        if tok == b"ERR ":
            tail = self._read_line_tail(timeout=timeout)
            raise ConsoleError("ERR " + tail.decode(errors="replace"))
        if b"\n" in self._rx_buf or len(self._rx_buf) == 0:
            self._read_line_tail(timeout=min(1.0, timeout))

    def show(self, shot: int, anim: bool = False) -> None:
        cmd = f"show {shot} anim" if anim else f"show {shot}"
        self._send_cmd(cmd)
        self._expect_ok()

    def time_shot(self, shot: int) -> SlidePerf:
        self._send_cmd(f"time {shot}")
        return self._expect_matching_line(parse_slide_perf, timeout=10.0)

    def gesture(self, g: int) -> SlidePerf:
        self._send_cmd(f"g {g}")
        return self._expect_matching_line(parse_slide_perf, timeout=10.0)

    def tap(self, x: int, y: int) -> None:
        self._send_cmd(f"tap {x} {y}")
        self._expect_ok()

    def tap2(self, gap_ms: int) -> None:
        self._send_cmd(f"tap2 {gap_ms}")
        self._expect_ok()

    def touchlog(self, enabled: bool) -> None:
        self._send_cmd(f"touchlog {1 if enabled else 0}")
        self._expect_ok()

    def magenta(self, enabled: bool) -> None:
        self._send_cmd(f"magenta {1 if enabled else 0}")
        self._expect_ok()

    def cap(self, progress_per_mille: int) -> None:
        self._send_cmd(f"cap {progress_per_mille}")
        _, tok = self._read_until_any((b"OK", b"CAP ", b"ERR "), timeout=10.0)
        tail = self._read_line_tail(timeout=2.0)
        if tok != b"OK":
            raise ConsoleError((tok + tail).decode(errors="replace"))

    def wake(self) -> None:
        self._send_cmd("wake")
        self._expect_ok()

    def mem(self) -> MemSample:
        self._send_cmd("mem")
        return self._expect_matching_line(parse_mem_command, timeout=10.0)

    def cmp(self) -> CmpResult:
        self._send_cmd("cmp")
        return self._expect_matching_line(parse_cmp, timeout=10.0)

    def tasks(self) -> TasksSummary:
        self._send_cmd("tasks")
        before, tok = self._read_until_any((b"TASK end", b"ERR "), timeout=10.0)
        tail = self._read_line_tail(timeout=5.0)
        if tok == b"ERR ":
            raise ConsoleError("ERR " + tail.decode(errors="replace"))
        full_text = (before + tok + tail).decode(errors="replace")
        return parse_tasks(full_text.splitlines())

    def cpu(self) -> list[CpuSample]:
        self._send_cmd("cpu")
        before, tok = self._read_until_any((b"CPU end", b"CPU no memory", b"ERR "), timeout=12.0)
        tail = self._read_line_tail(timeout=5.0)
        if tok == b"ERR ":
            raise ConsoleError("ERR " + tail.decode(errors="replace"))
        full_text = (before + tok + tail).decode(errors="replace")
        return parse_cpu(full_text.splitlines())

    def pmic(self) -> PmicStatus:
        self._send_cmd("pmic")
        return self._expect_matching_line(parse_pmic, timeout=10.0)

    def lcd(self, reset: bool = False) -> LcdStatus:
        self._send_cmd("lcd reset" if reset else "lcd")
        return self._expect_matching_line(parse_lcd, timeout=10.0)

    def snap(
        self,
        kind: str | None = None,
        path: str | Path | None = None,
    ) -> Image.Image:
        valid_kinds = {None, "fb", "cmpfb", "cmplv", "cap"}
        if kind not in valid_kinds:
            raise ValueError(f"Unsupported snap kind {kind!r}; expected one of {valid_kinds!r}")
        cmd = f"snap {kind}" if kind else "snap"
        self._send_cmd(cmd)
        _, tok = self._read_until_any((b"SNAP ", b"SNAP fail", b"ERR "), timeout=10.0)
        if tok != b"SNAP ":
            tail = self._read_line_tail(timeout=2.0)
            raise ConsoleError((tok + tail).decode(errors="replace"))

        header = self._read_line_tail(timeout=5.0).decode(errors="replace")
        parts = header.split()
        if len(parts) != 2:
            raise ConsoleError(f"Malformed SNAP header: {header!r}")
        w, h = int(parts[0]), int(parts[1])
        need = w * h * 2
        px = self._read_exact(need, timeout=30.0)

        # Strictly consume trailing "\nEND\n" left behind by noctis_display.cc:743
        deadline = time.monotonic() + 5.0
        while True:
            idx = self._rx_buf.find(b"\nEND\n")
            if idx >= 0:
                del self._rx_buf[: idx + 5]
                break
            idx_crlf = self._rx_buf.find(b"\r\nEND\r\n")
            if idx_crlf >= 0:
                del self._rx_buf[: idx_crlf + 7]
                break
            if time.monotonic() >= deadline:
                raise ConsoleError(
                    f"Missing trailing \\nEND\\n after SNAP payload (buffer={bytes(self._rx_buf[:32])!r})"
                )
            chunk = self.transport.read(256)
            if chunk:
                self._rx_buf.extend(chunk)
            else:
                time.sleep(0.005)

        img = rgb565_le_to_image(px, w, h)
        if path is not None:
            Path(path).parent.mkdir(parents=True, exist_ok=True)
            img.save(path)
        return img

    def collect_logs(self, duration_s: float = 0.25) -> list[LogLine]:
        """Collect asynchronous ESP-IDF log lines over a time window."""
        deadline = time.monotonic() + duration_s
        while time.monotonic() < deadline:
            chunk = self.transport.read(4096)
            if chunk:
                self._rx_buf.extend(chunk)
            else:
                time.sleep(0.01)
        logs: list[LogLine] = list(self._async_logs)
        self._async_logs.clear()
        # Parse complete lines; leave any trailing partial line in _rx_buf
        raw_bytes = bytes(self._rx_buf)
        last_nl = raw_bytes.rfind(b"\n")
        if last_nl >= 0:
            complete = raw_bytes[: last_nl + 1]
            del self._rx_buf[: last_nl + 1]
            text = strip_ansi(complete.decode(errors="replace"))
            for line in text.splitlines():
                parsed = parse_log_line(line)
                if parsed is not None:
                    logs.append(parsed)
        return logs


def _near(x: int, y: int, target: tuple[int, int], tol: int = 28) -> bool:
    return abs(x - target[0]) <= tol and abs(y - target[1]) <= tol


@dataclass
class MockAlarm:
    slot: int
    hour: int
    minute: int
    enabled: bool = True
    days: str = "Weekdays"
    label: str = "Morning"
    sound: str = "Chime"


class MockSerialTransport:
    """Stateful simulated Noctis ESP32-S3 device for offline --dry-run testing."""

    def __init__(self, scenario: str = "normal") -> None:
        self.scenario = scenario
        self._rx = bytearray()
        self._tx = bytearray()
        self.opened = False
        self.reset_boot(scenario)

    def reset_boot(self, scenario: str | None = None) -> None:
        if scenario is not None:
            self.scenario = scenario
        self._rx.clear()

        self.mode = "idle"
        self.card_page = 0  # 0=alarms, 1=options
        self.night_mode = 2 if self.scenario == "screen_off_default" else 0
        self.backlight = 85
        self.volume = 65
        self.theme = "warm" if self.scenario == "theme_warm" else "white"
        self.wifi_connected = self.scenario not in ("router_offline", "empty_nvs")
        self.rtc_valid = self.scenario != "rtc_unset"
        self.calendar_events = [] if self.scenario == "empty_calendar" else ["10:00 Design Review"]
        self.glance_step = 0
        self.ai_state = "idle"
        self.ai_caption = ""
        self.touchlog_enabled = False
        self.dbg_magenta = False
        self.cap_armed = False
        self.touch_dots = 0
        self.board_test_sub = "list"
        self.board_test_col_i = 0
        self.subscreen = "none"
        self.toast_msg = ""
        self.stay_awake = False

        # Memory & diagnostics
        self.internal_free_kb = 148
        self.internal_min_kb = 122
        self.internal_largest_kb = 76
        self.psram_free_kb = 5420
        self.cmp_diff_pixels = 0
        self.perf_fps = 60.0
        self.late_fills_650us = 0
        self.night_sync_seq = 0
        self.nvs_revision = 1
        self.boot_splash_ms = 1600

        # Alarms
        if self.scenario == "empty_alarms":
            self.alarms: list[MockAlarm] = []
        elif self.scenario == "full_alarms":
            self.alarms = [
                MockAlarm(slot=i, hour=6 + (i % 6), minute=15, enabled=(i % 2 == 0), label=f"Alarm {i+1}")
                for i in range(8)
            ]
        else:
            self.alarms = [
                MockAlarm(slot=0, hour=7, minute=0, enabled=True, days="Weekdays", label="Wake up"),
                MockAlarm(slot=1, hour=8, minute=30, enabled=False, days="Sat, Sun", label="Weekend"),
            ]
        self.editing_slot: int | None = None
        self.editing_dirty = False
        self.confirm_modal: str | None = None
        self.time_dirty = False
        self.last_error_banner = ""

        # Pomodoro state
        self.pomo_active = False
        self.pomo_focus_min = 25
        self.pomo_break_min = 5
        self.pomo_rem_sec = 0
        self.pomo_paused = False
        self.pomo_is_break = False
        self.pomo_round = 1
        self.pomo_celebrated = False
        self.pomo_chimes = 0

        # Queue realistic boot + Wi-Fi + initial PERF/MEM UART logs
        self._emit_boot_logs()

    def _emit_log(self, level: str, ts_ms: int, tag: str, msg: str) -> None:
        line = f"\x1b[0;32m{level} ({ts_ms}) {tag}: {msg}\x1b[0m\n"
        self._rx.extend(line.encode("utf-8"))

    def _emit_boot_logs(self) -> None:
        self._emit_log("I", 240, "NoctisBoard", EXPECTED_FLEET_MARKER)
        self._emit_log("I", 680, "NoctisDisplay", "internal RAM free 148 KB (largest block 76 KB)")
        if self.scenario == "empty_nvs":
            self._emit_log("I", 710, "WifiBoard", "Starting WiFi connection attempt")
            self._emit_log("I", 730, "WifiStation", "No saved SSID in NVS; skipping fast-connect")
            self._emit_log("I", 1290, "Application", "After board/audio init")
        elif self.scenario == "wrong_channel":
            self._emit_log("I", 705, "WifiBoard", "Starting WiFi connection attempt")
            self._emit_log("I", 720, "WifiStation", "WIFI_EVENT_STA_START: Fast-connecting saved SSID on ch 6")
            self._emit_log("I", 1290, "Application", "After board/audio init")
            self._emit_log("I", 1740, "WifiStation", "WiFi disconnected, reason: 201")
            self._emit_log("I", 1760, "WifiStation", "No AP on saved channels, starting full scan")
            self._emit_log("I", 2950, "WifiStation", "Got IP: 192.168.1.44")
            self._emit_log("I", 2970, "WifiBoard", "Connected to WiFi: NoctisLab")
            self._emit_log("I", 2980, "Application", "Network connected")
        elif self.scenario == "router_offline":
            self._emit_log("I", 705, "WifiBoard", "Starting WiFi connection attempt")
            self._emit_log("I", 720, "WifiStation", "WIFI_EVENT_STA_START: Fast-connecting saved SSID on ch 1")
            self._emit_log("I", 1290, "Application", "After board/audio init")
            self._emit_log("I", 1800, "WifiStation", "No AP on saved channels, starting full scan")
            self._emit_log("W", 5800, "WifiBoard", "WiFi connection timeout, entering config mode")
        else:
            self._emit_log("I", 700, "WifiBoard", "Starting WiFi connection attempt")
            self._emit_log("I", 715, "WifiStation", "WIFI_EVENT_STA_START: Fast-connecting saved SSID on ch 6")
            self._emit_log("I", 1290, "Application", "After board/audio init")
            self._emit_log("I", 2420, "WifiStation", "Got IP: 192.168.1.44")
            self._emit_log("I", 2440, "WifiBoard", "Connected to WiFi: NoctisLab")
            self._emit_log("I", 2450, "Application", "Network connected")
            self._emit_log("I", 2680, "Application", "Activation done")
        self._emit_log("I", 1600, "nx_os", f"boot splash done in {self.boot_splash_ms} ms")
        self._emit_log(
            "I",
            5200,
            "NoctisDisplay",
            "PERF 300 frames drawn in 5 s (60.0 fps), 300 cycles avg 3.2 ms max 5.8 ms, "
            "render avg 1.9 ms; UI step avg 0.42 ms (jobs 0.08 eyes 0.19 render 0.12 backlight 0.03)",
        )
        self._emit_log(
            "I",
            5201,
            "NoctisDisplay",
            "PERF render parts: eyes 0.19 edge+dawn 0.04 clock 0.05 cards 0.08 texts 0.03 sheets 0.02 ms",
        )
        self._emit_log(
            "I",
            5202,
            "NoctisDisplay",
            "MEM internal 148 KB free (min 122, largest 76 KB), DMA-capable 112 KB; "
            "scan-out fill max 412 us, 0 of 7200 fills over 600 us (0 in slides), fills use 9% of core 0",
        )

    def open(self) -> None:
        self.opened = True

    def close(self) -> None:
        self.opened = False

    def reset_input_buffer(self) -> None:
        self._rx.clear()

    def read(self, size: int = 4096) -> bytes:
        if not self._rx:
            return b""
        n = min(size, len(self._rx))
        out = bytes(self._rx[:n])
        del self._rx[:n]
        return out

    def write(self, data: bytes) -> int:
        self._tx.extend(data)
        while b"\n" in self._tx:
            idx = self._tx.index(b"\n")
            raw_line = bytes(self._tx[:idx]).decode("utf-8", errors="replace").strip()
            del self._tx[: idx + 1]
            if raw_line:
                self._handle_command(raw_line)
        return len(data)

    # ---- External hardware / cloud simulation stimuli (opaque-box test hooks) ----
    def sim_advance_time(self, seconds: int) -> None:
        if self.mode == "clock":
            steps = max(1, seconds // 3)
            for _ in range(steps):
                self._advance_glance()
        if self.pomo_active and not self.pomo_paused:
            self.pomo_rem_sec -= seconds
            if self.pomo_rem_sec <= 0:
                self.pomo_chimes += 1
                self.pomo_celebrated = True
                if not self.pomo_is_break:
                    self.pomo_is_break = True
                    self.pomo_rem_sec = self.pomo_break_min * 60
                    self.toast_msg = "Break time!"
                else:
                    self.pomo_is_break = False
                    self.pomo_round += 1
                    self.pomo_rem_sec = self.pomo_focus_min * 60
                    self.toast_msg = "Focus round!"

    def sim_hw_sleep_button(self) -> None:
        if self.night_mode == 2:
            self.mode = "sleep"
            self.backlight = 0
        else:
            self.mode = "sleep"
            self.backlight = 25

    def sim_night_sync(self, op: str, payload: dict[str, object]) -> dict[str, object]:
        seq = int(payload.get("seq", self.night_sync_seq + 1))
        if seq <= self.night_sync_seq:
            return {"ok": False, "reason": "stale_seq", "display": self.night_mode}
        self.night_sync_seq = seq
        if op == "control":
            if "display" in payload:
                val = int(payload["display"])
                if val not in (0, 1, 2):
                    return {"ok": False, "reason": "out_of_range", "display": self.night_mode}
                self.night_mode = val
            if "brightness" in payload:
                self.backlight = max(2, min(100, int(payload["brightness"])))
            if "volume" in payload:
                self.volume = max(0, min(100, int(payload["volume"])))
            return {"ok": True, "display": self.night_mode}
        if op == "start":
            if self.night_mode == 2:
                self.mode = "sleep"
                self.backlight = 0
            else:
                self.mode = "sleep"
                self.backlight = 25
            return {"ok": True, "mode": self.mode, "display": self.night_mode}
        if op == "snapshot":
            return {
                "display": self.night_mode,
                "alarms": [
                    {"slot": a.slot, "hour": a.hour, "min": a.minute, "on": a.enabled}
                    for a in self.alarms
                ],
            }
        return {"ok": False, "reason": "unknown_op"}

    def sim_alarm_fire(self, slot: int = 0) -> None:
        self.mode = "alarm_ring"
        self.backlight = max(self.backlight, 80)
        self.toast_msg = f"Alarm {slot}"

    # ---- Command handlers ----
    def _reply(self, text: str) -> None:
        self._rx.extend(text.encode("utf-8"))

    def _advance_glance(self) -> None:
        if not self.wifi_connected and self.glance_step == 1:
            # Skip weather when offline: Time (0) -> Calendar (1) -> Time (3) -> idle
            self.glance_step = 3
        elif self.glance_step < 3:
            self.glance_step += 1
        else:
            self.mode = "idle"
            self.glance_step = 0

    def _handle_command(self, raw: str) -> None:
        parts = raw.split()
        cmd = parts[0]
        a1 = parts[1] if len(parts) > 1 else None
        a2 = parts[2] if len(parts) > 2 else None

        if cmd == "show" and a1 is not None:
            shot = int(a1)
            if shot == SHOT_FACE:
                self.mode = "idle"
            elif shot == SHOT_CLOCK:
                self.mode = "clock"
                self.glance_step = 0
            elif shot == SHOT_MENU:
                self.mode = "cards"
                self.card_page = 0
            elif shot == SHOT_ALARM:
                self.mode = "cards"
                self.card_page = 0
            elif shot == SHOT_RING:
                self.mode = "alarm_ring"
                self.backlight = max(self.backlight, 80)
            elif shot == SHOT_MORNING:
                self.mode = "clock"
                self.glance_step = 1
            elif shot == SHOT_TIME:
                self.mode = "time_date"
            elif shot == SHOT_AI_LISTEN:
                self.mode = "voice"
                self.ai_state = "listening"
                self.ai_caption = "Listening..."
            elif shot == SHOT_AI_SPEAK:
                self.mode = "voice"
                self.ai_state = "speaking"
                if self.scenario == "long_ai_text":
                    self.ai_caption = "Here is a detailed weather and schedule summary " * 5
                elif self.scenario == "empty_ai_text":
                    self.ai_caption = ""
                else:
                    self.ai_caption = "Good morning. Your next meeting is at 10 AM."
            self._reply("OK\n")
            return

        if cmd == "time" and a1 is not None:
            shot = int(a1)
            if shot == SHOT_MENU:
                self.mode = "cards"
            self._reply(
                "PERF slide 14 frames in 233 ms = 60.1 fps (scan-out); page drawn in 11 ms, 248 ms from command to end\n"
            )
            return

        if cmd == "g" and a1 is not None:
            g = int(a1)
            slid = self._apply_gesture(g)
            if slid:
                self._reply(
                    "PERF slide 14 frames in 233 ms = 60.1 fps (scan-out); page drawn in 11 ms, 246 ms from command to end\n"
                )
            else:
                self._reply("PERF no slide (screen built in 3 ms)\n")
            return

        if cmd == "touchlog" and a1 is not None:
            self.touchlog_enabled = int(a1) != 0
            self._reply("OK\n")
            return

        if cmd == "tap" and a1 is not None and a2 is not None:
            x, y = int(a1), int(a2)
            self._apply_tap(x, y)
            self._reply("OK\n")
            return

        if cmd == "tap2" and a1 is not None:
            self._apply_tap(240, 300)
            self._reply("OK\n")
            return

        if cmd == "magenta" and a1 is not None:
            self.dbg_magenta = int(a1) != 0
            self._reply("OK\n")
            return

        if cmd == "cap" and a1 is not None:
            self.cap_armed = True
            self._reply("OK\n")
            return

        if cmd == "wake":
            self.mode = "voice"
            self.ai_state = "listening"
            self.ai_caption = "Listening..."
            self._reply("OK\n")
            return

        if cmd == "lcd":
            self._reply("LCD 0\n")
            return

        if cmd == "pmic":
            self._reply(
                "PMIC usb 5012 mV, system 4210 mV, battery socket 4165 mV; "
                "status 14/20: battery detected, charger done\n"
            )
            return

        if cmd == "mem":
            self._reply(
                f"MEM internal {self.internal_free_kb} KB free "
                f"(min {self.internal_min_kb} KB, largest {self.internal_largest_kb} KB), "
                f"PSRAM {self.psram_free_kb} KB free\n"
            )
            return

        if cmd == "cmp":
            self._reply(f"CMP {self.cmp_diff_pixels} pixels differ (480,480)-(-1,-1)\n")
            return

        if cmd == "tasks":
            self._reply(
                "TASK taskLVGL         prio  1 stack internal, least free 4096 bytes\n"
                "TASK devcon           prio  2 stack PSRAM   , least free 1840 bytes\n"
                "TASK audio_codec      prio  2 stack internal, least free 2400 bytes\n"
                "TASK main             prio  1 stack internal, least free 2048 bytes\n"
                "TASK end; internal free 151552, largest block 77824\n"
            )
            return

        if cmd == "cpu":
            self._reply(
                "CPU IDLE0            core  0 prio  0  84.2 %\n"
                "CPU IDLE1            core  1 prio  0  86.5 %\n"
                "CPU taskLVGL         core  1 prio  1   6.1 %\n"
                "CPU audio_codec      core  1 prio  2   3.2 %\n"
                "CPU end\n"
            )
            return

        if cmd == "snap":
            img = self._render_frame()
            payload = image_to_rgb565_le(img)
            self._rx.extend(f"SNAP {SCREEN_WIDTH} {SCREEN_HEIGHT}\n".encode("ascii"))
            self._rx.extend(payload)
            self._rx.extend(b"\nEND\n")
            return

        self._reply(
            "ERR commands: show N [anim] | time N | g N | tap X Y | tap2 GAP | "
            "touchlog 0|1 | cpu | snap | wake | mem | pmic | lcd\n"
        )

    def _apply_gesture(self, g: int) -> bool:
        if self.mode == "sleep":
            # In Screen-Off sleep (night_mode==2), swipes and holds are ignored; only tap wakes
            if self.night_mode == 2:
                if g == NX_G_TAP:
                    self.mode = "idle"
                    self.backlight = 85
                    self.stay_awake = True
                    return False
                return False
            if g == NX_G_TAP:
                self.mode = "idle"
                self.backlight = 85
                self.stay_awake = True
            return False

        if self.mode == "idle":
            if g == NX_G_TAP:
                self.mode = "clock"
                self.glance_step = 0
                return True
            if g == NX_G_HOLD:
                self.mode = "voice"
                self.ai_state = "listening"
                self.ai_caption = "Listening..."
                return False
            if g == NX_G_UP:
                self.mode = "cards"
                self.card_page = 0
                return True
            if g == NX_G_DOWN:
                # R2.1: Control Center removed -> swipe down on idle is a no-op
                return False
            return False

        if self.mode == "clock":
            if g == NX_G_TAP:
                self._advance_glance()
                return False
            if g == NX_G_DOWN:
                self.mode = "idle"
                self.glance_step = 0
                return False
            return False

        if self.mode == "voice":
            if g == NX_G_TAP:
                self.mode = "idle"
                self.ai_state = "idle"
                return False
            return False

        if self.mode == "cards":
            if g == NX_G_RIGHT:
                if self.card_page < 1:
                    self.card_page = 1
                    return True
                return False  # Clamped at Page 1 (Calm tab removed)
            if g == NX_G_LEFT:
                if self.card_page > 0:
                    self.card_page = 0
                    return True
                return False  # Clamped at Page 0
            if g == NX_G_DOWN:
                self.mode = "idle"
                return True
            return False

        if self.mode == "alarm_ring":
            if g == NX_G_TAP or g == NX_G_DOWN:
                self.mode = "idle"
                return False
        return False

    def _apply_tap(self, x: int, y: int) -> None:
        if self.touchlog_enabled:
            self._emit_log("I", 9000, "NoctisTouch", f"tap ({x},{y}) in mode={self.mode}")

        if self.mode == "sleep":
            self.mode = "idle"
            self.backlight = 85
            self.stay_awake = True
            return

        if self.mode == "idle":
            # Gaze shift / pet on Pure Eyes
            return

        if self.mode == "alarm_ring":
            self.mode = "idle"
            return

        if self.mode == "cards" and self.card_page == 0:
            c = UI_COORDS["alarms"]
            if _near(x, y, c["header_back"]):
                self.mode = "idle"
            elif _near(x, y, c["header_options"]):
                self.card_page = 1
            elif _near(x, y, c["add_alarm"]):
                if len(self.alarms) >= 8:
                    self.last_error_banner = "Alarm list full"
                else:
                    self.mode = "alarm_edit"
                    self.editing_slot = -1
                    self.editing_dirty = False
                    self.confirm_modal = None
            elif _near(x, y, c["row_0_toggle"]) and len(self.alarms) >= 1:
                self.alarms[0].enabled = not self.alarms[0].enabled
                self.nvs_revision += 1
            elif _near(x, y, c["row_1_toggle"]) and len(self.alarms) >= 2:
                self.alarms[1].enabled = not self.alarms[1].enabled
                self.nvs_revision += 1
            elif _near(x, y, c["row_2_toggle"]) and len(self.alarms) >= 3:
                self.alarms[2].enabled = not self.alarms[2].enabled
                self.nvs_revision += 1
            elif _near(x, y, c["row_0_body"]) and len(self.alarms) >= 1:
                self.mode = "alarm_edit"
                self.editing_slot = 0
                self.editing_dirty = False
                self.confirm_modal = None
            return

        if self.mode == "alarm_edit":
            c = UI_COORDS["alarm_edit"]
            if self.confirm_modal == "discard":
                if _near(x, y, c["discard_confirm"]):
                    self.confirm_modal = None
                    self.editing_dirty = False
                    self.mode = "cards"
                    self.card_page = 0
                elif _near(x, y, c["discard_cancel"]):
                    self.confirm_modal = None
                return
            if self.confirm_modal == "delete":
                if _near(x, y, c["delete_confirm"]) and self.editing_slot is not None and self.editing_slot >= 0:
                    self.alarms = [a for a in self.alarms if a.slot != self.editing_slot]
                    self.confirm_modal = None
                    self.mode = "cards"
                    self.card_page = 0
                    self.nvs_revision += 1
                return
            if _near(x, y, c["hour_up"]) or _near(x, y, c["hour_down"]):
                self.editing_dirty = True
            elif _near(x, y, c["back"]):
                if self.editing_dirty:
                    self.confirm_modal = "discard"
                else:
                    self.mode = "cards"
                    self.card_page = 0
            elif _near(x, y, c["save"]):
                if not self.rtc_valid:
                    self.last_error_banner = "Set time in Settings"
                    return
                if self.editing_slot == -1:
                    next_slot = max((a.slot for a in self.alarms), default=-1) + 1
                    self.alarms.append(MockAlarm(slot=next_slot, hour=7, minute=30, enabled=True))
                self.editing_dirty = False
                self.mode = "cards"
                self.card_page = 0
                self.nvs_revision += 1
            elif _near(x, y, c["delete_btn"]) and self.editing_slot is not None and self.editing_slot >= 0:
                self.confirm_modal = "delete"
            elif _near(x, y, c["sounds_btn"]):
                self.mode = "sounds_gallery"
            return

        if self.mode == "cards" and self.card_page == 1:
            c = UI_COORDS["options"]
            if _near(x, y, c["header_alarms"]):
                self.card_page = 0
            elif _near(x, y, c["header_done"]):
                self.mode = "idle"
            elif _near(x, y, c["pomo_25_5"]) and not self.pomo_active:
                self.pomo_active = True
                self.pomo_focus_min = 25
                self.pomo_break_min = 5
                self.pomo_rem_sec = 25 * 60
                self.pomo_paused = False
                self.pomo_is_break = False
                self.toast_msg = "Pomodoro 25/5 started"
            elif _near(x, y, c["pomo_50_10"]) and not self.pomo_active:
                self.pomo_active = True
                self.pomo_focus_min = 50
                self.pomo_break_min = 10
                self.pomo_rem_sec = 50 * 60
                self.pomo_paused = False
                self.pomo_is_break = False
                self.toast_msg = "Pomodoro 50/10 started"
            elif _near(x, y, c["pomo_pause"]) and self.pomo_active:
                self.pomo_paused = not self.pomo_paused
            elif _near(x, y, c["pomo_plus5"]) and self.pomo_active:
                self.pomo_rem_sec = min(180 * 60, self.pomo_rem_sec + 300)
            elif _near(x, y, c["pomo_stop"]) and self.pomo_active:
                self.pomo_active = False
                self.pomo_rem_sec = 0
                self.pomo_paused = False
                self.pomo_is_break = False
            elif _near(x, y, c["bri_slider_min"]):
                self.backlight = 5
            elif _near(x, y, c["bri_slider_mid"]):
                self.backlight = 50
            elif _near(x, y, c["bri_slider_max"]):
                self.backlight = 100
            elif _near(x, y, c["vol_slider_min"]):
                self.volume = 0
            elif _near(x, y, c["vol_slider_mid"]):
                self.volume = 50
            elif _near(x, y, c["vol_slider_max"]):
                self.volume = 100
            elif _near(x, y, c["screen_off_opt"]):
                self.night_mode = 2
            elif _near(x, y, c["sleep_now"]):
                self.mode = "sleep"
                self.backlight = 0 if self.night_mode == 2 else 25
            elif _near(x, y, c["wifi_row"]):
                self.mode = "wifi_settings"
            elif _near(x, y, c["calendar_row"]):
                self.mode = "calendar_link"
            elif _near(x, y, c["personality_row"]):
                self.mode = "personality"
            elif _near(x, y, c["alarm_defaults_row"]):
                self.mode = "alarm_defaults"
            elif _near(x, y, c["time_date_row"]):
                self.mode = "time_date"
                self.time_dirty = False
                self.confirm_modal = None
            elif _near(x, y, c["board_test_row"]):
                self.mode = "board_test"
                self.board_test_sub = "list"
            return

        if self.mode == "board_test":
            bt = UI_COORDS["board_test"]
            if self.board_test_sub == "list":
                if _near(x, y, bt["back"]):
                    self.mode = "cards"
                    self.card_page = 1
                elif _near(x, y, bt["colours"]):
                    self.board_test_sub = "colours"
                    self.board_test_col_i = 0
                elif _near(x, y, bt["touch"]):
                    self.board_test_sub = "touch"
                    self.touch_dots = 0
            elif self.board_test_sub == "colours":
                self.board_test_col_i += 1
                if self.board_test_col_i >= 8:
                    self.board_test_sub = "list"
            elif self.board_test_sub == "touch":
                if _near(x, y, bt["back"]):
                    self.board_test_sub = "list"
                else:
                    self.touch_dots += 1
                    if self.touch_dots >= 400:
                        self.touch_dots = 0
            return

        if self.mode in (
            "wifi_settings",
            "calendar_link",
            "personality",
            "alarm_defaults",
            "sounds_gallery",
            "time_date",
        ):
            sc = UI_COORDS["subscreen"]
            if self.mode == "time_date":
                if self.confirm_modal == "discard_time":
                    if _near(x, y, sc["discard_confirm"]):
                        self.confirm_modal = None
                        self.time_dirty = False
                        self.mode = "cards"
                        self.card_page = 1
                    return
                if _near(x, y, sc["time_hour_bump"]):
                    self.time_dirty = True
                    return
                if _near(x, y, sc["time_feb_30_preset"]):
                    self.last_error_banner = "Check the day and month"
                    return
                if _near(x, y, sc["time_set_btn"]):
                    self.time_dirty = False
                    self.mode = "cards"
                    self.card_page = 1
                    return
                if _near(x, y, sc["back"]):
                    if self.time_dirty:
                        self.confirm_modal = "discard_time"
                    else:
                        self.mode = "cards"
                        self.card_page = 1
                    return
            if self.mode == "personality" and _near(x, y, sc["theme_toggle"]):
                self.theme = "warm" if self.theme == "white" else "white"
                return
            if self.mode == "alarm_defaults" and _near(x, y, sc["sounds_row"]):
                self.mode = "sounds_gallery"
                return
            if _near(x, y, sc["back"]) or _near(x, y, sc["done"]):
                if self.mode == "sounds_gallery":
                    self.mode = "alarm_defaults"
                else:
                    self.mode = "cards"
                    self.card_page = 1
            return

    def _draw_pure_eyes(self, draw: ImageDraw.ImageDraw, dx: int = 0, dy: int = 0) -> None:
        eye_color = (255, 255, 255) if self.theme == "white" else (255, 243, 226)
        hw = EYE_W // 2
        hh = EYE_H // 2
        for cx in (LEFT_EYE_CX + dx, RIGHT_EYE_CX + dx):
            cy = EYE_CY + dy
            draw.rounded_rectangle(
                (cx - hw, cy - hh, cx + hw - 1, cy + hh - 1),
                radius=hw,
                fill=eye_color,
            )

    def _render_frame(self) -> Image.Image:
        img = Image.new("RGB", (SCREEN_WIDTH, SCREEN_HEIGHT), (0, 0, 0))
        draw = ImageDraw.Draw(img)

        if self.mode == "sleep":
            if self.night_mode == 2:
                return img  # 100% pure #000000
            # Dim eyes in mode 0/1
            draw.rounded_rectangle((147, 230, 216, 238), radius=4, fill=(140, 140, 140))
            draw.rounded_rectangle((263, 230, 332, 238), radius=4, fill=(140, 140, 140))
            return img

        if self.mode == "idle":
            self._draw_pure_eyes(draw)
            if self.pomo_active:
                fx0, fy0, fx1, fy1 = POMO_FOOTER_ROI
                draw.rounded_rectangle((fx0 + 30, fy0 + 18, fx1 - 30, fy1 - 12), radius=14, fill=(20, 20, 22))
                mins = max(0, self.pomo_rem_sec) // 60
                secs = max(0, self.pomo_rem_sec) % 60
                label = f"{'BRK' if self.pomo_is_break else 'FOC'} {mins:02d}:{secs:02d}"
                accent = (48, 209, 88) if self.pomo_is_break else (255, 159, 10)
                draw.text((fx0 + 68, fy0 + 28), label, fill=accent)
            return img

        if self.mode == "clock":
            titles = ["09:42", "Calendar", "Weather 21C", "09:42"]
            draw.rounded_rectangle((40, 60, 440, 420), radius=24, fill=(20, 20, 22), outline=(40, 40, 46))
            lbl = titles[min(self.glance_step, 3)]
            if self.glance_step == 1 and not self.calendar_events:
                lbl = "Clear today"
            draw.text((150, 200), lbl, fill=(245, 245, 247))
            return img

        if self.mode == "voice":
            self._draw_pure_eyes(draw, dx=4, dy=-12)
            gx0, gy0, gx1, gy1 = VOICE_GLOW_ROI
            for y in range(gy0, gy1):
                t = (y - gy0) / max(1, (gy1 - gy0 - 1))
                # Soft Bayer-dithered amber/cyan bottom glow (zero purple!)
                r = int(255 * 0.45 * t) if self.ai_state == "speaking" else int(90 * 0.4 * t)
                g = int(159 * 0.45 * t) if self.ai_state == "speaking" else int(200 * 0.4 * t)
                b = int(10 * 0.45 * t) if self.ai_state == "speaking" else int(250 * 0.4 * t)
                for x in range(gx0, gx1, 2):
                    if ((x + y) % 4) != 0 or t > 0.5:
                        draw.point((x, y), fill=(r, g, b))
                        draw.point((x + 1, y), fill=(r, g, b))
            if self.ai_caption:
                draw.text((48, 355), self.ai_caption[:44], fill=(245, 245, 247))
            return img

        # Dark-OLED UI Card / Sub-Screen Surface Template
        draw.rectangle((0, 0, 479, 479), fill=(0, 0, 0))
        draw.rounded_rectangle((24, 20, 456, 72), radius=14, fill=(20, 20, 22), outline=(40, 40, 46))

        if self.mode == "cards" and self.card_page == 0:
            draw.text((44, 38), "< Home", fill=(142, 142, 147))
            draw.text((206, 38), "Alarms", fill=(255, 255, 255))
            draw.text((366, 38), "Options >", fill=(255, 159, 10))
            if not self.alarms:
                draw.text((170, 210), "No alarms yet.", fill=(142, 142, 147))
            for idx, alm in enumerate(self.alarms[:4]):
                y0 = 96 + idx * 70
                draw.rounded_rectangle((32, y0, 448, y0 + 50), radius=14, fill=(20, 20, 22), outline=(40, 40, 46))
                draw.text((52, y0 + 14), f"{alm.hour:02d}:{alm.minute:02d}  {alm.days}", fill=(245, 245, 247))
                sw_fill = (255, 159, 10) if alm.enabled else (40, 40, 46)
                draw.rounded_rectangle((382, y0 + 12, 434, y0 + 38), radius=13, fill=sw_fill)
            draw.rounded_rectangle((32, 398, 448, 450), radius=16, fill=(30, 30, 34), outline=(40, 40, 46))
            draw.text((190, 416), "+ Add alarm", fill=(255, 159, 10))
            return img

        if self.mode == "cards" and self.card_page == 1:
            draw.text((44, 38), "< Alarms", fill=(255, 159, 10))
            draw.text((202, 38), "Options", fill=(255, 255, 255))
            draw.text((396, 38), "Done", fill=(245, 245, 247))
            # Pomodoro card
            draw.rounded_rectangle((24, 92, 456, 174), radius=16, fill=(20, 20, 22), outline=(40, 40, 46))
            if not self.pomo_active:
                draw.rounded_rectangle((40, 108, 226, 158), radius=12, fill=(30, 30, 34))
                draw.text((96, 126), "25 / 5", fill=(255, 159, 10))
                draw.rounded_rectangle((254, 108, 440, 158), radius=12, fill=(30, 30, 34))
                draw.text((310, 126), "50 / 10", fill=(255, 255, 255))
            else:
                draw.rounded_rectangle((40, 108, 170, 158), radius=12, fill=(30, 30, 34))
                draw.text((74, 126), "Resume" if self.pomo_paused else "Pause", fill=(255, 255, 255))
                draw.rounded_rectangle((184, 108, 296, 158), radius=12, fill=(30, 30, 34))
                draw.text((224, 126), "+5m", fill=(255, 159, 10))
                draw.rounded_rectangle((310, 108, 440, 158), radius=12, fill=(30, 30, 34))
                draw.text((356, 126), "Stop", fill=(255, 69, 58))
            # Brightness & Volume sliders (spaced on pure #000000 canvas)
            draw.rounded_rectangle((24, 198, 456, 246), radius=14, fill=(20, 20, 22))
            draw.text((40, 214), f"Brightness {self.backlight}%", fill=(245, 245, 247))
            draw.rounded_rectangle((24, 264, 456, 312), radius=14, fill=(20, 20, 22))
            draw.text((40, 280), f"Volume {self.volume}%", fill=(245, 245, 247))
            # Sleep & Settings grid
            draw.rounded_rectangle((24, 332, 234, 376), radius=12, fill=(30, 30, 34))
            draw.text((54, 346), "Screen Off" if self.night_mode == 2 else "Eyes Sleep", fill=(255, 255, 255))
            draw.rounded_rectangle((246, 332, 456, 376), radius=12, fill=(255, 159, 10))
            draw.text((314, 346), "Sleep Now", fill=(10, 10, 12))
            draw.rounded_rectangle((24, 396, 456, 460), radius=14, fill=(20, 20, 22), outline=(40, 40, 46))
            draw.text((44, 408), "Wi-Fi   |   Calendar   |   Personality", fill=(142, 142, 147))
            draw.text((44, 434), "Defaults   |   Time & Date   |   Board Test", fill=(142, 142, 147))
            return img

        # Sub-screens (alarm_edit, calendar_link, personality, alarm_defaults, time_date, board_test, etc.)
        title_map = {
            "alarm_edit": "Alarm Edit",
            "calendar_link": "Calendar Link",
            "personality": "Personality",
            "alarm_defaults": "Alarm Defaults",
            "sounds_gallery": "Alarm Sounds",
            "time_date": "Time & Date",
            "board_test": "Board Test",
            "wifi_settings": "Wi-Fi",
            "alarm_ring": "Alarm Ringing",
        }
        draw.text((44, 38), "< Back", fill=(142, 142, 147))
        draw.text((180, 38), title_map.get(self.mode, self.mode), fill=(255, 255, 255))
        if self.mode == "calendar_link":
            # Crisp black-on-white QR tile centered on pure #000000 canvas
            draw.rounded_rectangle((140, 118, 340, 318), radius=12, fill=(255, 255, 255))
            draw.rectangle((164, 142, 210, 188), fill=(17, 17, 20))
            draw.rectangle((270, 142, 316, 188), fill=(17, 17, 20))
            draw.rectangle((164, 248, 210, 294), fill=(17, 17, 20))
            draw.rounded_rectangle((36, 344, 444, 404), radius=14, fill=(20, 20, 22), outline=(40, 40, 46))
            msg = "Connect Wi-Fi to sync calendar" if not self.wifi_connected else "Scan QR to link calendar"
            draw.text((130, 366), msg, fill=(142, 142, 147))
        elif self.mode == "alarm_edit" and self.confirm_modal == "discard":
            draw.rounded_rectangle((60, 160, 420, 340), radius=16, fill=(30, 30, 34), outline=(40, 40, 46))
            draw.text((120, 200), "Discard alarm changes?", fill=(255, 255, 255))
            draw.text((310, 300), "Discard", fill=(255, 69, 58))
        elif self.mode == "board_test" and self.board_test_sub == "colours":
            cols = [
                (255, 0, 0),
                (0, 255, 0),
                (0, 0, 255),
                (255, 255, 255),
                (0, 0, 0),
                (128, 128, 128),
                (20, 20, 22),
                (255, 159, 10),
            ]
            c = cols[self.board_test_col_i % len(cols)]
            draw.rectangle((0, 0, 479, 479), fill=c)
        else:
            # Discrete dark-OLED rows separated by pure #000000 canvas
            for idx in range(3):
                y0 = 104 + idx * 78
                draw.rounded_rectangle((28, y0, 452, y0 + 58), radius=14, fill=(20, 20, 22), outline=(40, 40, 46))
                draw.text((48, y0 + 20), f"{title_map.get(self.mode, self.mode)} Item {idx + 1}", fill=(245, 245, 247))
            draw.rounded_rectangle((48, 376, 432, 428), radius=14, fill=(30, 30, 34), outline=(40, 40, 46))
            draw.text((190, 394), "Primary Action", fill=(255, 159, 10))
        return img
