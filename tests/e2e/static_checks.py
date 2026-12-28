"""Comment- and #ifdef-NOCTIS_NX-aware static source and overlay parity checks (ST-01..ST-18)."""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, field
from pathlib import Path

from .constants import (
    ALL_FORBIDDEN_HEX_SET,
    APPLICATION_CC_REL,
    BOARD_DIR_REL,
    BOOT_SPLASH_MAX_MS,
    DIAGNOSTIC_RGB_ALLOWLIST,
    EXPECTED_OVERLAY_FILES,
    NX_DIR_REL,
    OVERLAY_DIR_REL,
    REMOVED_CALM_SYMBOLS,
    REMOVED_CONTROLS_SYMBOLS,
    REMOVED_NIGHT_RED_SYMBOLS,
    REMOVED_SLIDE_SYMBOLS,
    SLEEPOS_DIR_REL,
    WIFI_STATION_CC_REL,
)

HEX_LITERAL_RE = re.compile(r"\b0[xX][0-9a-fA-F]+\b")
COLS_ARRAY_RE = re.compile(r"\bCOLS\s*\[\s*\]\s*=\s*\{[^}]*\}", re.DOTALL)


@dataclass(frozen=True)
class StaticViolation:
    file: str
    line: int
    message: str


@dataclass(frozen=True)
class StaticCheckResult:
    rule_id: str
    title: str
    passed: bool
    violations: tuple[StaticViolation, ...] = ()
    details: str = ""


def preprocess_c_source(
    text: str,
    *,
    noctis_nx_enabled: bool = True,
) -> list[tuple[int, str]]:
    """Strip C/C++ comments and inactive #ifdef/#ifndef NOCTIS_NX lines while preserving 1-based line numbers."""
    # First pass: character-level comment stripper preserving newlines and string literals
    chars: list[str] = []
    i = 0
    n = len(text)
    in_str = False
    in_char = False
    in_line_comment = False
    in_block_comment = False

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                chars.append("\n")
            else:
                chars.append(" ")
            i += 1
            continue

        if in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                chars.append("  ")
                i += 2
            elif ch == "\n":
                chars.append("\n")
                i += 1
            else:
                chars.append(" ")
                i += 1
            continue

        if in_str:
            chars.append(ch)
            if ch == "\\" and i + 1 < n:
                chars.append(nxt)
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue

        if in_char:
            chars.append(ch)
            if ch == "\\" and i + 1 < n:
                chars.append(nxt)
                i += 2
                continue
            if ch == "'":
                in_char = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            chars.append("  ")
            i += 2
            continue
        if ch == "/" and nxt == "*":
            in_block_comment = True
            chars.append("  ")
            i += 2
            continue
        if ch == '"':
            in_str = True
            chars.append(ch)
            i += 1
            continue
        if ch == "'":
            in_char = True
            chars.append(ch)
            i += 1
            continue

        chars.append(ch)
        i += 1

    stripped = "".join(chars)

    # Second pass: track #ifdef NOCTIS_NX / #ifndef NOCTIS_NX / #else / #endif nesting
    active_lines: list[tuple[int, str]] = []
    # Stack entries: (parent_active, is_nx_cond, cur_active, seen_else)
    stack: list[list[bool]] = []

    def _is_currently_active() -> bool:
        return all(entry[2] for entry in stack)

    for lineno, raw_line in enumerate(stripped.splitlines(), start=1):
        s = raw_line.strip()
        if s.startswith("#"):
            directive = s[1:].strip()
            if directive.startswith("ifdef "):
                sym = directive[6:].strip().split()[0]
                is_nx = sym == "NOCTIS_NX"
                parent = _is_currently_active()
                cur = (parent and noctis_nx_enabled) if is_nx else parent
                stack.append([parent, is_nx, cur, False])
                active_lines.append((lineno, ""))
                continue
            if directive.startswith("ifndef "):
                sym = directive[7:].strip().split()[0]
                is_nx = sym == "NOCTIS_NX"
                parent = _is_currently_active()
                cur = (parent and (not noctis_nx_enabled)) if is_nx else parent
                stack.append([parent, is_nx, cur, False])
                active_lines.append((lineno, ""))
                continue
            if directive.startswith("if "):
                expr = directive[3:].strip()
                is_nx = "NOCTIS_NX" in expr
                parent = _is_currently_active()
                if is_nx and ("!defined(NOCTIS_NX)" in expr or "NOCTIS_NX == 0" in expr):
                    cur = parent and (not noctis_nx_enabled)
                elif is_nx:
                    cur = parent and noctis_nx_enabled
                else:
                    cur = parent
                stack.append([parent, is_nx, cur, False])
                active_lines.append((lineno, ""))
                continue
            if directive.startswith("else") and stack:
                top = stack[-1]
                if top[1]:  # NOCTIS_NX conditional flips on #else
                    top[2] = top[0] and (not top[2])
                else:
                    top[2] = top[0]
                top[3] = True
                active_lines.append((lineno, ""))
                continue
            if directive.startswith("elif") and stack:
                top = stack[-1]
                top[2] = top[0]
                active_lines.append((lineno, ""))
                continue
            if directive.startswith("endif") and stack:
                stack.pop()
                active_lines.append((lineno, ""))
                continue

        if _is_currently_active():
            active_lines.append((lineno, raw_line))
        else:
            active_lines.append((lineno, ""))

    return active_lines


def _iter_c_files(directory: Path) -> list[Path]:
    if not directory.exists():
        return []
    files: list[Path] = []
    for ext in ("*.c", "*.cc", "*.cpp", "*.h", "*.hpp", "*.inc"):
        files.extend(directory.glob(ext))
    include_dir = directory / "include"
    if include_dir.exists():
        for ext in ("*.h", "*.hpp"):
            files.extend(include_dir.glob(ext))
    return sorted(set(files))


def scan_forbidden_hexes_in_dir(
    root: Path,
    rel_dir: Path,
    *,
    allow_diag_cols_in_test: bool = False,
) -> list[StaticViolation]:
    target_dir = root / rel_dir
    violations: list[StaticViolation] = []
    for path in _iter_c_files(target_dir):
        text = path.read_text(encoding="utf-8", errors="replace")
        active = preprocess_c_source(text)
        joined = "\n".join(line for _, line in active)
        cols_spans: list[tuple[int, int]] = []
        if allow_diag_cols_in_test and path.name == "noctis_test.c":
            for m in COLS_ARRAY_RE.finditer(joined):
                cols_spans.append((m.start(), m.end()))

        offset = 0
        for lineno, line in active:
            line_len = len(line) + 1
            for m in HEX_LITERAL_RE.finditer(line):
                val = int(m.group(0), 16)
                if val not in ALL_FORBIDDEN_HEX_SET:
                    continue
                if val in DIAGNOSTIC_RGB_ALLOWLIST and cols_spans:
                    abs_pos = offset + m.start()
                    if any(s <= abs_pos <= e for s, e in cols_spans):
                        continue
                violations.append(
                    StaticViolation(
                        file=str(path.relative_to(root)),
                        line=lineno,
                        message=f"Forbidden legacy color {m.group(0)}",
                    )
                )
            offset += line_len
    return violations


def _scan_symbols_in_files(
    root: Path,
    paths: list[Path],
    symbols: tuple[str, ...],
) -> list[StaticViolation]:
    violations: list[StaticViolation] = []
    for path in paths:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for lineno, line in preprocess_c_source(text):
            if not line:
                continue
            for sym in symbols:
                if sym in line:
                    violations.append(
                        StaticViolation(
                            file=str(path.relative_to(root)),
                            line=lineno,
                            message=f"Removed symbol {sym!r} still active",
                        )
                    )
    return violations


def _find_lv_obj_clean_in_callbacks(root: Path, dirs: list[Path]) -> list[StaticViolation]:
    """Flag lv_obj_clean( inside any function whose signature takes lv_event_t *."""
    violations: list[StaticViolation] = []
    sig_re = re.compile(r"\blv_event_t\s*\*")
    for directory in dirs:
        for path in _iter_c_files(directory):
            text = path.read_text(encoding="utf-8", errors="replace")
            active = preprocess_c_source(text)
            brace_depth = 0
            in_event_cb = False
            cb_start_depth = 0
            header_buf = ""

            for lineno, line in active:
                stripped = line.strip()
                if brace_depth == 0 and stripped:
                    header_buf = (header_buf + " " + stripped)[-300:]
                was_in_cb_on_line = in_event_cb
                for ch in line:
                    if ch == "{":
                        if brace_depth == 0 and sig_re.search(header_buf):
                            in_event_cb = True
                            was_in_cb_on_line = True
                            cb_start_depth = 1
                        brace_depth += 1
                    elif ch == "}":
                        brace_depth = max(0, brace_depth - 1)
                        if in_event_cb and brace_depth < cb_start_depth:
                            in_event_cb = False
                            header_buf = ""
                if (in_event_cb or was_in_cb_on_line) and "lv_obj_clean(" in line:
                    violations.append(
                        StaticViolation(
                            file=str(path.relative_to(root)),
                            line=lineno,
                            message="Synchronous lv_obj_clean() inside lv_event_cb_t callback",
                        )
                    )
                if brace_depth == 0 and ";" in stripped and "{" not in stripped:
                    header_buf = ""
    return violations


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run_all_static_checks(root: Path) -> list[StaticCheckResult]:
    """Execute ST-01 through ST-18 against the provided firmware tree root."""
    results: list[StaticCheckResult] = []
    nx_dir = root / NX_DIR_REL
    sleepos_dir = root / SLEEPOS_DIR_REL
    board_dir = root / BOARD_DIR_REL
    overlay_dir = root / OVERLAY_DIR_REL

    # ST-01: Forbidden hexes in firmware/nx/
    v1 = scan_forbidden_hexes_in_dir(root, NX_DIR_REL)
    results.append(StaticCheckResult("ST-01", "Zero forbidden hexes in firmware/nx/", not v1, tuple(v1)))

    # ST-02: Forbidden hexes in firmware/src/noctis/
    v2 = scan_forbidden_hexes_in_dir(root, SLEEPOS_DIR_REL)
    results.append(StaticCheckResult("ST-02", "Zero forbidden hexes in firmware/src/noctis/", not v2, tuple(v2)))

    # ST-03: Forbidden hexes in main/boards/noctis/ (allowing COLS[] pure RGB/BW in noctis_test.c)
    v3 = scan_forbidden_hexes_in_dir(root, BOARD_DIR_REL, allow_diag_cols_in_test=True)
    results.append(
        StaticCheckResult("ST-03", "Zero forbidden hexes in main/boards/noctis/", not v3, tuple(v3))
    )

    # ST-04: nx_theme.c WHITE palette dark-OLED validation
    v4: list[StaticViolation] = []
    theme_c = nx_dir / "nx_theme.c"
    if not theme_c.exists():
        v4.append(StaticViolation(str(NX_DIR_REL / "nx_theme.c"), 1, "Missing nx_theme.c"))
    else:
        t_active = "\n".join(line for _, line in preprocess_c_source(theme_c.read_text(encoding="utf-8", errors="replace")))
        required_groups = (
            ("0x000000",),
            ("0x141416", "0x151519"),
            ("0x1E1E22", "0x1E1E24"),
            ("0xFF9F0A",),
            ("0xFFFFFF", "0xF5F5F7"),
            ("0x8E8E93", "0xA1A1AA"),
        )
        upper_t = t_active.upper()
        for grp in required_groups:
            if not any(code.upper() in upper_t for code in grp):
                v4.append(
                    StaticViolation(
                        str(theme_c.relative_to(root)),
                        1,
                        f"Missing dark-OLED palette color ({'/'.join(grp)})",
                    )
                )
    results.append(StaticCheckResult("ST-04", "nx_theme.c dark-OLED WHITE palette", not v4, tuple(v4)))

    # ST-05: nx_eyes.c 70x86 geometry and zero glimmer
    v5: list[StaticViolation] = []
    eyes_c = nx_dir / "nx_eyes.c"
    if not eyes_c.exists():
        v5.append(StaticViolation(str(NX_DIR_REL / "nx_eyes.c"), 1, "Missing nx_eyes.c"))
    else:
        e_active = "\n".join(line for _, line in preprocess_c_source(eyes_c.read_text(encoding="utf-8", errors="replace")))
        if "70" not in e_active or "86" not in e_active:
            v5.append(StaticViolation(str(eyes_c.relative_to(root)), 1, "Missing 70x86 NX_PRE_IDLE eye geometry"))
        if not re.search(r"glint_r\s*=\s*0", e_active) or not re.search(r"glint_a\s*=\s*0", e_active):
            v5.append(StaticViolation(str(eyes_c.relative_to(root)), 1, "glint_r=0 / glint_a=0 not enforced"))
    results.append(StaticCheckResult("ST-05", "nx_eyes.c 70x86 capsule eyes & no glimmer", not v5, tuple(v5)))

    # ST-06: Control Center symbols removed from firmware/nx/
    nx_files = _iter_c_files(nx_dir)
    v6 = _scan_symbols_in_files(root, nx_files, REMOVED_CONTROLS_SYMBOLS)
    results.append(StaticCheckResult("ST-06", "Removed Control Center symbols in firmware/nx/", not v6, tuple(v6)))

    # ST-07: SL_TOP_IN removed from noctis_display.cc (board & overlay)
    v7 = _scan_symbols_in_files(
        root,
        [board_dir / "noctis_display.cc", overlay_dir / "noctis_display.cc"],
        REMOVED_SLIDE_SYMBOLS,
    )
    results.append(StaticCheckResult("ST-07", "Removed SL_TOP_IN in noctis_display.cc", not v7, tuple(v7)))

    # ST-08: NIGHT_RED symbols removed from firmware/nx/
    v8 = _scan_symbols_in_files(root, nx_files, REMOVED_NIGHT_RED_SYMBOLS)
    results.append(StaticCheckResult("ST-08", "Removed NIGHT_RED symbols in firmware/nx/", not v8, tuple(v8)))

    # ST-09: Calm tab & stale copy removed from firmware/nx/
    v9 = _scan_symbols_in_files(root, nx_files, REMOVED_CALM_SYMBOLS)
    results.append(StaticCheckResult("ST-09", "Removed Calm tab & stale onboarding copy", not v9, tuple(v9)))

    # ST-10: Overlay 1:1 filename set parity
    v10: list[StaticViolation] = []
    if not board_dir.exists() or not overlay_dir.exists():
        v10.append(StaticViolation(str(OVERLAY_DIR_REL), 1, "Board or overlay directory missing"))
    else:
        board_names = {p.name for p in board_dir.iterdir() if p.is_file()}
        overlay_names = {p.name for p in overlay_dir.iterdir() if p.is_file()}
        missing_in_overlay = sorted(board_names - overlay_names)
        extra_in_overlay = sorted(overlay_names - board_names)
        for name in missing_in_overlay:
            v10.append(StaticViolation(str(OVERLAY_DIR_REL / name), 1, "File missing from overlay"))
        for name in extra_in_overlay:
            v10.append(StaticViolation(str(OVERLAY_DIR_REL / name), 1, "Extra file in overlay not in board dir"))
        if not board_names and not overlay_names:
            v10.append(StaticViolation(str(OVERLAY_DIR_REL), 1, "Empty board/overlay directories"))
    results.append(StaticCheckResult("ST-10", "Overlay 1:1 filename set parity", not v10, tuple(v10)))

    # ST-11: Overlay byte-for-byte SHA-256 parity
    v11: list[StaticViolation] = []
    if board_dir.exists() and overlay_dir.exists():
        board_files = {p.name: p for p in board_dir.iterdir() if p.is_file()}
        overlay_files = {p.name: p for p in overlay_dir.iterdir() if p.is_file()}
        for name in sorted(set(board_files) & set(overlay_files)):
            if _sha256(board_files[name]) != _sha256(overlay_files[name]):
                v11.append(
                    StaticViolation(
                        str(OVERLAY_DIR_REL / name),
                        1,
                        f"SHA-256 mismatch vs {BOARD_DIR_REL / name}",
                    )
                )
    else:
        v11.append(StaticViolation(str(OVERLAY_DIR_REL), 1, "Board or overlay directory missing"))
    results.append(StaticCheckResult("ST-11", "Overlay byte-for-byte SHA-256 parity", not v11, tuple(v11)))

    # ST-12: noctis_display.cc refr_timer == 1ms
    v12: list[StaticViolation] = []
    disp_cc = board_dir / "noctis_display.cc"
    if not disp_cc.exists():
        v12.append(StaticViolation(str(BOARD_DIR_REL / "noctis_display.cc"), 1, "Missing noctis_display.cc"))
    else:
        d_active = "\n".join(line for _, line in preprocess_c_source(disp_cc.read_text(encoding="utf-8", errors="replace")))
        if not re.search(r"lv_timer_set_period\s*\(\s*disp_->refr_timer\s*,\s*1\s*\)", d_active):
            v12.append(
                StaticViolation(
                    str(disp_cc.relative_to(root)),
                    1,
                    "disp_->refr_timer is not configured to 1 ms",
                )
            )
    results.append(StaticCheckResult("ST-12", "noctis_display.cc refr_timer=1ms", not v12, tuple(v12)))

    # ST-13: taskLVGL stack remains in internal RAM
    v13: list[StaticViolation] = []
    if not disp_cc.exists():
        v13.append(StaticViolation(str(BOARD_DIR_REL / "noctis_display.cc"), 1, "Missing noctis_display.cc"))
    else:
        d_active = "\n".join(line for _, line in preprocess_c_source(disp_cc.read_text(encoding="utf-8", errors="replace")))
        if "lvgl_port_init(&port_cfg)" not in d_active or re.search(r"task_stack_caps\s*=\s*MALLOC_CAP_SPIRAM", d_active):
            v13.append(
                StaticViolation(
                    str(disp_cc.relative_to(root)),
                    1,
                    "taskLVGL stack must remain in internal RAM",
                )
            )
    results.append(StaticCheckResult("ST-13", "taskLVGL stack in internal RAM", not v13, tuple(v13)))

    # ST-14: Zero lv_obj_clean() inside lv_event_cb_t callbacks
    v14 = _find_lv_obj_clean_in_callbacks(root, [nx_dir, sleepos_dir, board_dir])
    results.append(StaticCheckResult("ST-14", "Zero lv_obj_clean() inside lv_event_cb_t", not v14, tuple(v14)))

    # ST-15: Zero container opa < 255 on multi-child containers
    v15: list[StaticViolation] = []
    container_opa_re = re.compile(
        r"\b(?:lv_obj_set_style_opa|apply_opa)\s*\(\s*(scr|cards_root|glance_root|cd_page(?:\[\d+\])?|alarm_root)\s*,\s*(\d+|LV_OPA_[A-Z0-9_]+)"
    )
    for directory in (nx_dir, sleepos_dir):
        for path in _iter_c_files(directory):
            text = path.read_text(encoding="utf-8", errors="replace")
            for lineno, line in preprocess_c_source(text):
                for m in container_opa_re.finditer(line):
                    val = m.group(2)
                    is_low = (val.isdigit() and int(val) < 255) or (
                        val.startswith("LV_OPA_") and val not in ("LV_OPA_COVER", "LV_OPA_100")
                    )
                    if is_low:
                        v15.append(
                            StaticViolation(
                                str(path.relative_to(root)),
                                lineno,
                                f"Container opacity < 255 ({val}) on {m.group(1)}",
                            )
                        )
    results.append(StaticCheckResult("ST-15", "Zero container opa < 255", not v15, tuple(v15)))

    # ST-16: Zero clip_corner=true on lv_slider objects
    v16: list[StaticViolation] = []
    slider_clip_re = re.compile(
        r"lv_obj_set_style_clip_corner\s*\(\s*([^,]+),\s*true\b"
    )
    for directory in (nx_dir, sleepos_dir):
        for path in _iter_c_files(directory):
            text = path.read_text(encoding="utf-8", errors="replace")
            active = preprocess_c_source(text)
            joined = "\n".join(line for _, line in active)
            slider_vars = set(re.findall(r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*lv_slider_create\s*\(", joined))
            for lineno, line in active:
                for m in slider_clip_re.finditer(line):
                    obj = m.group(1).strip()
                    if obj in slider_vars or "sl" in obj.lower() or "slider" in obj.lower():
                        v16.append(
                            StaticViolation(
                                str(path.relative_to(root)),
                                lineno,
                                f"clip_corner=true on slider {obj}",
                            )
                        )
    results.append(StaticCheckResult("ST-16", "Zero clip_corner=true on sliders", not v16, tuple(v16)))

    # ST-17: application.cc StartNetwork() right after SetupUI(), and nx_os.c EV_BOOT_END <= 1900ms
    v17: list[StaticViolation] = []
    app_cc = root / APPLICATION_CC_REL
    if not app_cc.exists():
        v17.append(StaticViolation(str(APPLICATION_CC_REL), 1, "Missing application.cc"))
    else:
        app_active = "\n".join(line for _, line in preprocess_c_source(app_cc.read_text(encoding="utf-8", errors="replace")))
        idx_setup = app_active.find("display->SetupUI()")
        idx_start_net = app_active.find("board.StartNetwork()")
        idx_audio = app_active.find("After board/audio init")
        if idx_setup < 0 or idx_start_net < 0:
            v17.append(StaticViolation(str(APPLICATION_CC_REL), 1, "Missing SetupUI() or StartNetwork()"))
        elif idx_start_net < idx_setup or (idx_audio >= 0 and idx_start_net > idx_audio):
            v17.append(
                StaticViolation(
                    str(APPLICATION_CC_REL),
                    1,
                    "board.StartNetwork() is not placed immediately after display->SetupUI() before audio init",
                )
            )
    nx_os_c = nx_dir / "nx_os.c"
    if not nx_os_c.exists():
        v17.append(StaticViolation(str(NX_DIR_REL / "nx_os.c"), 1, "Missing nx_os.c"))
    else:
        os_active = preprocess_c_source(nx_os_c.read_text(encoding="utf-8", errors="replace"))
        found_boot_end = False
        for lineno, line in os_active:
            # The splash ends either on an EV_BOOT_END timer or when BOOT_MS has passed.
            m = re.search(r"after\s*\(\s*(\d+)\s*,\s*EV_BOOT_END\b", line) or re.search(r"#define\s+BOOT_MS\s+(\d+)", line)
            if m:
                found_boot_end = True
                ms = int(m.group(1))
                if ms > BOOT_SPLASH_MAX_MS:
                    v17.append(
                        StaticViolation(
                            str(nx_os_c.relative_to(root)),
                            lineno,
                            f"EV_BOOT_END splash {ms} ms exceeds {BOOT_SPLASH_MAX_MS} ms",
                        )
                    )
        if not found_boot_end:
            v17.append(StaticViolation(str(nx_os_c.relative_to(root)), 1, "Missing boot splash length (EV_BOOT_END timer or BOOT_MS)"))
    results.append(StaticCheckResult("ST-17", "Parallel StartNetwork() & boot splash <=1900ms", not v17, tuple(v17)))

    # ST-18: wifi_station.cc direct-connect on WIFI_EVENT_STA_START & HandleScanResult() hook preserved
    v18: list[StaticViolation] = []
    wifi_cc = root / WIFI_STATION_CC_REL
    if not wifi_cc.exists():
        v18.append(StaticViolation(str(WIFI_STATION_CC_REL), 1, "Missing wifi_station.cc"))
    else:
        raw_wifi = wifi_cc.read_text(encoding="utf-8", errors="replace")
        if "this_->HandleScanResult();" not in raw_wifi:
            v18.append(
                StaticViolation(
                    str(WIFI_STATION_CC_REL),
                    1,
                    'Missing required "this_->HandleScanResult();" string for CMakeLists.txt',
                )
            )
        w_active = "\n".join(line for _, line in preprocess_c_source(raw_wifi))
        sta_idx = w_active.find("WIFI_EVENT_STA_START")
        if sta_idx < 0:
            v18.append(StaticViolation(str(WIFI_STATION_CC_REL), 1, "Missing WIFI_EVENT_STA_START handler"))
        else:
            snippet = w_active[sta_idx : sta_idx + 1200]
            if "esp_wifi_connect" not in snippet and "FastConnect" not in snippet and "direct" not in snippet.lower():
                v18.append(
                    StaticViolation(
                        str(WIFI_STATION_CC_REL),
                        1,
                        "WIFI_EVENT_STA_START does not attempt direct fast-connect before scan",
                    )
                )
    results.append(
        StaticCheckResult("ST-18", "wifi_station.cc direct-connect & HandleScanResult() preserved", not v18, tuple(v18))
    )

    return results
