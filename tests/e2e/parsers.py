"""Parsers for ESP-IDF UART logs and Noctis devcon command responses."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Iterable

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
LOG_ENVELOPE_RE = re.compile(r"^([EWIDV]) \((\d+)\) ([^:]+): (.*)$")

PERF_LOG_RE = re.compile(
    r"PERF (\d+) frames drawn in 5 s \(([0-9.]+) fps\), (\d+) cycles avg ([0-9.]+) ms "
    r"max ([0-9.]+) ms, render avg ([0-9.]+) ms; UI step avg ([0-9.]+) ms "
    r"\(jobs ([0-9.]+) eyes ([0-9.]+) render ([0-9.]+) backlight ([0-9.]+)\)"
)

PERF_PARTS_RE = re.compile(
    r"PERF render parts: eyes ([0-9.]+) edge\+dawn ([0-9.]+) clock ([0-9.]+) "
    r"cards ([0-9.]+) texts ([0-9.]+) sheets ([0-9.]+) ms"
)

SLIDE_PERF_RE = re.compile(
    r"^PERF slide (\d+) frames in (\d+) ms = ([0-9.]+) fps \(scan-out\); "
    r"page drawn in (\d+) ms, (\d+) ms from command to end$"
)

NO_SLIDE_PERF_RE = re.compile(r"^PERF no slide \(screen built in (\d+) ms\)$")

MEM_CMD_RE = re.compile(
    r"^MEM internal (\d+) KB free \(min (\d+) KB, largest (\d+) KB\), PSRAM (\d+) KB free$"
)

PERF_MEM_RE = re.compile(
    r"MEM internal (\d+) KB free \(min (\d+), largest (\d+) KB\), DMA-capable (\d+) KB; "
    r"scan-out fill max (\d+) us, (\d+) of (\d+) fills over 600 us \((\d+) in slides\), "
    r"fills use (\d+)% of core (-?\d+)"
)

CMP_RE = re.compile(
    r"^CMP (?:(?P<status>busy \(slide\)|no memory)|"
    r"(?P<diff>\d+) pixels differ \((?P<x0>-?\d+),(?P<y0>-?\d+)\)-\((?P<x1>-?\d+),(?P<y1>-?\d+)\))$"
)

TASK_ROW_RE = re.compile(
    r"^TASK (\S+)\s+prio\s+(\d+) stack (PSRAM|internal)\s*, least free (\d+) bytes$"
)

TASK_END_RE = re.compile(
    r"^TASK end; internal free (\d+), largest block (\d+)$"
)

CPU_ROW_RE = re.compile(
    r"^CPU (\S+)\s+core\s+(-?\d+) prio\s+(\d+)\s+([0-9.]+) %$"
)
CPU_END_RE = re.compile(r"^CPU end$")

PMIC_RE = re.compile(
    r"^PMIC usb (\d+) mV, system (\d+) mV, battery socket (\d+) mV; "
    r"status ([0-9A-Fa-f]{2})/([0-9A-Fa-f]{2}): battery (detected|none), charger (.+)$"
)

LCD_RE = re.compile(r"^LCD (-?\d+)$")

# Wi-Fi / Boot event matchers inside log message bodies
SETUP_UI_MEM_RE = re.compile(
    r"internal RAM free (\d+) KB \(largest block (\d+) KB\)"
)
GOT_IP_RE = re.compile(r"Got IP:\s*(\d+\.\d+\.\d+\.\d+)")
CONNECTED_WIFI_RE = re.compile(r"Connected to WiFi:\s*(.+)$")
WIFI_DISCONN_RE = re.compile(r"WiFi disconnected, reason:\s*(\d+)")
BOOT_SPLASH_RE = re.compile(r"boot splash(?: done)? in (\d+)\s*ms", re.IGNORECASE)
DIRECT_CONNECT_RE = re.compile(
    r"direct[- ]?connect|WIFI_EVENT_STA_START.*connect|Fast-connecting",
    re.IGNORECASE,
)
SCAN_FALLBACK_RE = re.compile(
    r"Scanning saved channel \d+|Scanning \d+ saved channels|Scanning all channels|"
    r"No AP on saved channels, starting full scan|StartScan|HandleScanResult",
    re.IGNORECASE,
)


def strip_ansi(text: str) -> str:
    """Remove ANSI CSI escape sequences and normalize line endings."""
    return ANSI_RE.sub("", text).replace("\r\n", "\n").replace("\r", "\n")


@dataclass(frozen=True)
class LogLine:
    level: str
    timestamp_ms: int
    tag: str
    message: str
    raw: str


@dataclass(frozen=True)
class PerfSample:
    frames_5s: int
    fps: float
    cycles: int
    cycle_avg_ms: float
    cycle_max_ms: float
    render_avg_ms: float
    ui_step_avg_ms: float
    jobs_ms: float
    eyes_ms: float
    render_part_ms: float
    backlight_ms: float
    timestamp_ms: int | None = None


@dataclass(frozen=True)
class PerfRenderParts:
    eyes_ms: float
    edge_dawn_ms: float
    clock_ms: float
    cards_ms: float
    texts_ms: float
    sheets_ms: float
    timestamp_ms: int | None = None


@dataclass(frozen=True)
class SlidePerf:
    slid: bool
    frames: int
    slide_ms: int
    fps: float
    page_drawn_ms: int
    total_ms: int
    raw: str


@dataclass(frozen=True)
class MemSample:
    internal_free_kb: int
    internal_min_kb: int
    internal_largest_kb: int
    psram_free_kb: int


@dataclass(frozen=True)
class PerfMemSample:
    internal_free_kb: int
    internal_min_kb: int
    internal_largest_kb: int
    dma_capable_kb: int
    scan_fill_max_us: int
    fills_over_600us: int
    total_fills: int
    fills_over_600us_slides: int
    fill_core_pct: int
    fill_core: int
    timestamp_ms: int | None = None


@dataclass(frozen=True)
class CmpResult:
    diff_pixels: int | None
    x0: int | None = None
    y0: int | None = None
    x1: int | None = None
    y1: int | None = None
    status: str = "ok"

    @property
    def is_clean(self) -> bool:
        return self.status == "ok" and self.diff_pixels == 0


@dataclass(frozen=True)
class TaskInfo:
    name: str
    prio: int
    stack: str  # "PSRAM" or "internal"
    least_free_bytes: int


@dataclass(frozen=True)
class TasksSummary:
    tasks: tuple[TaskInfo, ...]
    internal_free_bytes: int
    largest_block_bytes: int

    def find_task(self, name_substr: str) -> TaskInfo | None:
        needle = name_substr.lower()
        for task in self.tasks:
            if needle in task.name.lower():
                return task
        return None


@dataclass(frozen=True)
class CpuSample:
    name: str
    core: int
    prio: int
    cpu_pct: float


@dataclass(frozen=True)
class PmicStatus:
    usb_mv: int
    system_mv: int
    battery_mv: int
    status0: int
    status1: int
    battery_state: str
    charger_state: str


@dataclass(frozen=True)
class LcdStatus:
    code: int


@dataclass
class WifiBootTrace:
    t_board_boot_ms: int | None = None
    fleet_marker: str | None = None
    t_setup_ui_ms: int | None = None
    t_audio_init_ms: int | None = None
    t_wifi_start_ms: int | None = None
    t_sta_start_ms: int | None = None
    t_got_ip_ms: int | None = None
    t_network_connected_ms: int | None = None
    t_activation_done_ms: int | None = None
    boot_splash_ms: int | None = None
    ip_address: str | None = None
    connected_ssid: str | None = None
    direct_connect_attempted: bool = False
    scan_fallback_triggered: bool = False
    wifi_timeout: bool = False
    disconnect_reasons: list[int] = field(default_factory=list)
    scan_events: list[str] = field(default_factory=list)

    @property
    def wifi_start_after_setup_ui_ms(self) -> int | None:
        if self.t_setup_ui_ms is None or self.t_wifi_start_ms is None:
            return None
        return self.t_wifi_start_ms - self.t_setup_ui_ms

    @property
    def wifi_connect_latency_ms(self) -> int | None:
        start = self.t_sta_start_ms if self.t_sta_start_ms is not None else self.t_wifi_start_ms
        if start is None or self.t_got_ip_ms is None:
            return None
        return self.t_got_ip_ms - start

    @property
    def started_before_audio_done(self) -> bool:
        if self.t_wifi_start_ms is None or self.t_audio_init_ms is None:
            return False
        return self.t_wifi_start_ms < self.t_audio_init_ms


def parse_log_line(line: str) -> LogLine | None:
    cleaned = strip_ansi(line).strip()
    m = LOG_ENVELOPE_RE.match(cleaned)
    if not m:
        return None
    return LogLine(
        level=m.group(1),
        timestamp_ms=int(m.group(2)),
        tag=m.group(3).strip(),
        message=m.group(4),
        raw=cleaned,
    )


def parse_perf_sample(line: str) -> PerfSample | None:
    cleaned = strip_ansi(line).strip()
    env = parse_log_line(cleaned)
    ts = env.timestamp_ms if env else None
    msg = env.message if env else cleaned
    m = PERF_LOG_RE.search(msg)
    if not m:
        return None
    return PerfSample(
        frames_5s=int(m.group(1)),
        fps=float(m.group(2)),
        cycles=int(m.group(3)),
        cycle_avg_ms=float(m.group(4)),
        cycle_max_ms=float(m.group(5)),
        render_avg_ms=float(m.group(6)),
        ui_step_avg_ms=float(m.group(7)),
        jobs_ms=float(m.group(8)),
        eyes_ms=float(m.group(9)),
        render_part_ms=float(m.group(10)),
        backlight_ms=float(m.group(11)),
        timestamp_ms=ts,
    )


def parse_perf_render_parts(line: str) -> PerfRenderParts | None:
    cleaned = strip_ansi(line).strip()
    env = parse_log_line(cleaned)
    ts = env.timestamp_ms if env else None
    msg = env.message if env else cleaned
    m = PERF_PARTS_RE.search(msg)
    if not m:
        return None
    return PerfRenderParts(
        eyes_ms=float(m.group(1)),
        edge_dawn_ms=float(m.group(2)),
        clock_ms=float(m.group(3)),
        cards_ms=float(m.group(4)),
        texts_ms=float(m.group(5)),
        sheets_ms=float(m.group(6)),
        timestamp_ms=ts,
    )


def parse_slide_perf(line: str) -> SlidePerf | None:
    cleaned = strip_ansi(line).strip()
    m = SLIDE_PERF_RE.match(cleaned)
    if m:
        return SlidePerf(
            slid=True,
            frames=int(m.group(1)),
            slide_ms=int(m.group(2)),
            fps=float(m.group(3)),
            page_drawn_ms=int(m.group(4)),
            total_ms=int(m.group(5)),
            raw=cleaned,
        )
    m2 = NO_SLIDE_PERF_RE.match(cleaned)
    if m2:
        total = int(m2.group(1))
        return SlidePerf(
            slid=False,
            frames=0,
            slide_ms=0,
            fps=0.0,
            page_drawn_ms=total,
            total_ms=total,
            raw=cleaned,
        )
    return None


def parse_mem_command(line: str) -> MemSample | None:
    cleaned = strip_ansi(line).strip()
    m = MEM_CMD_RE.match(cleaned)
    if not m:
        return None
    return MemSample(
        internal_free_kb=int(m.group(1)),
        internal_min_kb=int(m.group(2)),
        internal_largest_kb=int(m.group(3)),
        psram_free_kb=int(m.group(4)),
    )


def parse_perf_mem(line: str) -> PerfMemSample | None:
    cleaned = strip_ansi(line).strip()
    env = parse_log_line(cleaned)
    ts = env.timestamp_ms if env else None
    msg = env.message if env else cleaned
    m = PERF_MEM_RE.search(msg)
    if not m:
        return None
    return PerfMemSample(
        internal_free_kb=int(m.group(1)),
        internal_min_kb=int(m.group(2)),
        internal_largest_kb=int(m.group(3)),
        dma_capable_kb=int(m.group(4)),
        scan_fill_max_us=int(m.group(5)),
        fills_over_600us=int(m.group(6)),
        total_fills=int(m.group(7)),
        fills_over_600us_slides=int(m.group(8)),
        fill_core_pct=int(m.group(9)),
        fill_core=int(m.group(10)),
        timestamp_ms=ts,
    )


def parse_cmp(line: str) -> CmpResult | None:
    cleaned = strip_ansi(line).strip()
    m = CMP_RE.match(cleaned)
    if not m:
        return None
    if m.group("status"):
        return CmpResult(diff_pixels=None, status=m.group("status"))
    return CmpResult(
        diff_pixels=int(m.group("diff")),
        x0=int(m.group("x0")),
        y0=int(m.group("y0")),
        x1=int(m.group("x1")),
        y1=int(m.group("y1")),
        status="ok",
    )


def parse_tasks(lines: Iterable[str]) -> TasksSummary:
    tasks: list[TaskInfo] = []
    internal_free = 0
    largest_block = 0
    found_end = False
    for raw in lines:
        cleaned = strip_ansi(raw).strip()
        m_row = TASK_ROW_RE.match(cleaned)
        if m_row:
            tasks.append(
                TaskInfo(
                    name=m_row.group(1),
                    prio=int(m_row.group(2)),
                    stack=m_row.group(3),
                    least_free_bytes=int(m_row.group(4)),
                )
            )
            continue
        m_end = TASK_END_RE.match(cleaned)
        if m_end:
            internal_free = int(m_end.group(1))
            largest_block = int(m_end.group(2))
            found_end = True
    if not found_end:
        raise ValueError("Missing 'TASK end' summary line in tasks output")
    return TasksSummary(
        tasks=tuple(tasks),
        internal_free_bytes=internal_free,
        largest_block_bytes=largest_block,
    )


def parse_cpu(lines: Iterable[str]) -> list[CpuSample]:
    samples: list[CpuSample] = []
    found_end = False
    for raw in lines:
        cleaned = strip_ansi(raw).strip()
        if cleaned == "CPU no memory":
            raise RuntimeError("Board reported 'CPU no memory'")
        m_row = CPU_ROW_RE.match(cleaned)
        if m_row:
            samples.append(
                CpuSample(
                    name=m_row.group(1),
                    core=int(m_row.group(2)),
                    prio=int(m_row.group(3)),
                    cpu_pct=float(m_row.group(4)),
                )
            )
            continue
        if CPU_END_RE.match(cleaned):
            found_end = True
    if not found_end:
        raise ValueError("Missing 'CPU end' terminator in cpu output")
    return samples


def parse_pmic(line: str) -> PmicStatus | None:
    cleaned = strip_ansi(line).strip()
    m = PMIC_RE.match(cleaned)
    if not m:
        return None
    return PmicStatus(
        usb_mv=int(m.group(1)),
        system_mv=int(m.group(2)),
        battery_mv=int(m.group(3)),
        status0=int(m.group(4), 16),
        status1=int(m.group(5), 16),
        battery_state=m.group(6),
        charger_state=m.group(7).strip(),
    )


def parse_lcd(line: str) -> LcdStatus | None:
    cleaned = strip_ansi(line).strip()
    m = LCD_RE.match(cleaned)
    if not m:
        return None
    return LcdStatus(code=int(m.group(1)))


def parse_wifi_boot_trace(lines: Iterable[str]) -> WifiBootTrace:
    """Parse ESP-IDF boot and Wi-Fi logs into a structured timing trace."""
    trace = WifiBootTrace()
    for raw in lines:
        env = parse_log_line(raw)
        if env is None:
            continue
        ts = env.timestamp_ms
        tag = env.tag
        msg = env.message

        if tag == "NoctisBoard":
            if trace.t_board_boot_ms is None:
                trace.t_board_boot_ms = ts
            if "NOCTIS-FLEET" in msg:
                trace.fleet_marker = msg.strip()
        elif tag == "NoctisDisplay":
            if SETUP_UI_MEM_RE.search(msg) and trace.t_setup_ui_ms is None:
                trace.t_setup_ui_ms = ts
        elif tag == "Application":
            if "After board/audio init" in msg:
                trace.t_audio_init_ms = ts
            elif "Network connected" in msg:
                trace.t_network_connected_ms = ts
            elif "Activation done" in msg:
                trace.t_activation_done_ms = ts
        elif tag == "WifiBoard":
            if "Starting WiFi connection attempt" in msg and trace.t_wifi_start_ms is None:
                trace.t_wifi_start_ms = ts
            elif "WiFi connection timeout" in msg:
                trace.wifi_timeout = True
            m_conn = CONNECTED_WIFI_RE.search(msg)
            if m_conn:
                trace.connected_ssid = m_conn.group(1).strip()
        elif tag == "WifiStation":
            if "WIFI_EVENT_STA_START" in msg or DIRECT_CONNECT_RE.search(msg):
                if trace.t_sta_start_ms is None:
                    trace.t_sta_start_ms = ts
                if DIRECT_CONNECT_RE.search(msg):
                    trace.direct_connect_attempted = True
            if SCAN_FALLBACK_RE.search(msg):
                trace.scan_fallback_triggered = True
                trace.scan_events.append(msg)
            m_ip = GOT_IP_RE.search(msg)
            if m_ip and trace.t_got_ip_ms is None:
                trace.t_got_ip_ms = ts
                trace.ip_address = m_ip.group(1)
            m_disc = WIFI_DISCONN_RE.search(msg)
            if m_disc:
                trace.disconnect_reasons.append(int(m_disc.group(1)))

        m_splash = BOOT_SPLASH_RE.search(msg)
        if m_splash and trace.boot_splash_ms is None:
            trace.boot_splash_ms = int(m_splash.group(1))

    return trace
