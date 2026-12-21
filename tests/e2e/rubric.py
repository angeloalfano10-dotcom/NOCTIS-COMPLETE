"""11-screen Agent-as-Judge Aesthetic Rubric collector (JSON + Markdown pack)."""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from PIL import Image

from .constants import (
    NX_G_DOWN,
    NX_G_LEFT,
    NX_G_RIGHT,
    NX_G_TAP,
    NX_G_UP,
    RUBRIC_SCREENS,
    SHOT_AI_SPEAK,
    SHOT_FACE,
    UI_COORDS,
    WORKSPACE_ROOT,
)
from .image_checks import analyze_screen, pure_eyes_chrome_check
from .static_checks import ALL_FORBIDDEN_HEX_SET, HEX_LITERAL_RE, preprocess_c_source
from .transport import NoctisConsole

JUDGE_CRITERIA_TEMPLATE: tuple[dict[str, str], ...] = (
    {
        "id": "C1_pure_dark_oled",
        "name": "Pure Dark-OLED Canvas",
        "description": "#000000 background, #141416-#1E1E22 crisp surfaces, zero sky/gradient backdrop.",
    },
    {
        "id": "C2_zero_purple_slop",
        "name": "Zero Purple Legacy Sky / AI Slop",
        "description": "Zero legacy purple/indigo/peach/mint/NIGHT_RED in both pixels and active source.",
    },
    {
        "id": "C3_dieter_rams_hierarchy",
        "name": "Dieter-Rams / Apple Hierarchy & Spacing",
        "description": "Clear typographic scale, consistent padding/alignment, <=1-2 focal accents (#FF9F0A/#FFFFFF), no clipping.",
    },
    {
        "id": "C4_functional_clarity",
        "name": "Functional Clarity",
        "description": "Core controls (toggles, + Add alarm, 25/5 & 50/10, sliders, sleep trigger) immediately legible and operable.",
    },
)


@dataclass
class RubricScreenRecord:
    screen_id: str
    display_name: str
    png_path: str
    source_files: list[str]
    pixel_telemetry: dict[str, Any]
    source_hex_audit: dict[str, Any]
    auto_gate: str
    auto_gate_reasons: list[str]
    judge_rubric_template: list[dict[str, Any]]


def _audit_source_hexes(
    source_files: list[str],
    *,
    source_root: Path = WORKSPACE_ROOT,
    enforce_source_audit: bool = True,
) -> dict[str, Any]:
    violations: list[dict[str, Any]] = []
    checked: list[str] = []
    for rel in source_files:
        p = source_root / rel
        if not p.exists():
            continue
        checked.append(rel)
        text = p.read_text(encoding="utf-8", errors="replace")
        for lineno, line in preprocess_c_source(text):
            for m in HEX_LITERAL_RE.finditer(line):
                val = int(m.group(0), 16)
                if val in ALL_FORBIDDEN_HEX_SET:
                    # Allow COLS[] pure RGB/BW in noctis_test.c (already outside ALL_FORBIDDEN_HEX_SET)
                    violations.append({"file": rel, "line": lineno, "hex": m.group(0)})
    return {
        "checked_files": checked,
        "enforced": enforce_source_audit,
        "violations": violations,
    }


def _capture_11_screens(console: NoctisConsole, out_dir: Path) -> dict[str, tuple[Image.Image, Path]]:
    out_dir.mkdir(parents=True, exist_ok=True)
    captured: dict[str, tuple[Image.Image, Path]] = {}

    def _save(screen_id: str) -> None:
        png_path = out_dir / f"{screen_id}.png"
        img = console.snap(path=png_path)
        captured[screen_id] = (img, png_path)

    # 1. Pure Eyes
    console.show(SHOT_FACE)
    _save("pure_eyes")

    # 2. Pure Eyes + Pomodoro
    opt = UI_COORDS["options"]
    alm = UI_COORDS["alarms"]
    sub = UI_COORDS["subscreen"]
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["pomo_25_5"])
    console.gesture(NX_G_DOWN)
    _save("pure_eyes_pomodoro")
    # Clean up Pomodoro
    console.gesture(NX_G_UP)
    console.gesture(NX_G_RIGHT)
    console.tap(*opt["pomo_stop"])
    console.gesture(NX_G_DOWN)

    # 3. Talking to AI
    console.show(SHOT_AI_SPEAK)
    _save("talking_to_ai")
    console.gesture(NX_G_TAP)

    # 4. Alarms
    console.gesture(NX_G_UP)
    _save("alarms")

    # 5. Alarm add/edit
    console.tap(*alm["add_alarm"])
    _save("alarm_edit")
    console.tap(*UI_COORDS["alarm_edit"]["back"])

    # 6. Options
    console.gesture(NX_G_RIGHT)
    _save("options")

    # 7. Calendar link
    console.tap(*opt["calendar_row"])
    _save("calendar_link")
    console.tap(*sub["back"])

    # 8. Personality
    console.tap(*opt["personality_row"])
    _save("personality")
    console.tap(*sub["back"])

    # 9. Alarm sounds/defaults
    console.tap(*opt["alarm_defaults_row"])
    _save("alarm_defaults")
    console.tap(*sub["back"])

    # 10. Time & Date
    console.tap(*opt["time_date_row"])
    _save("time_date")
    console.tap(*sub["back"])

    # 11. Board Test
    console.tap(*opt["board_test_row"])
    _save("board_test")
    console.tap(*UI_COORDS["board_test"]["back"])

    # Return cleanly to Pure Eyes
    console.gesture(NX_G_DOWN)
    return captured


def collect_rubric_pack(
    console: NoctisConsole,
    out_dir: str | Path,
    *,
    source_root: Path = WORKSPACE_ROOT,
    enforce_source_audit: bool = False,
) -> dict[str, Any]:
    """Capture all 11 screens, compute pixel & source telemetry, and write JSON + Markdown pack."""
    out_path = Path(out_dir)
    captured = _capture_11_screens(console, out_path)
    records: list[RubricScreenRecord] = []

    for spec in RUBRIC_SCREENS:
        sid = str(spec["screen_id"])
        dname = str(spec["display_name"])
        src_files = list(spec["source_files"])  # type: ignore[arg-type]
        img, png_path = captured[sid]

        telem = analyze_screen(img)
        telem_dict = telem.to_dict()
        reasons: list[str] = []

        if sid == "pure_eyes":
            chrome = pure_eyes_chrome_check(img)
            telem_dict["chrome_outside_eyes_px"] = chrome["chrome_outside_eyes_px"]
            if not chrome["passed"]:
                reasons.append(f"Pure Eyes chrome/geometry violation: {chrome}")
        else:
            telem_dict["chrome_outside_eyes_px"] = None

        if telem.purple_pixel_count > 0:
            reasons.append(f"purple_pixel_count={telem.purple_pixel_count} (>0)")
        if telem.crimson_flood_ratio > 0.03:
            reasons.append(f"crimson_flood_ratio={telem.crimson_flood_ratio:.4f} (>0.03)")
        min_black = float(spec["min_oled_black_ratio"])  # type: ignore[arg-type]
        min_dark = float(spec["min_dark_surface_ratio"])  # type: ignore[arg-type]
        if telem.oled_pure_black_ratio < min_black:
            reasons.append(
                f"oled_pure_black_ratio={telem.oled_pure_black_ratio:.3f} (<{min_black})"
            )
        if telem.dark_oled_surface_ratio < min_dark:
            reasons.append(
                f"dark_oled_surface_ratio={telem.dark_oled_surface_ratio:.3f} (<{min_dark})"
            )

        src_audit = _audit_source_hexes(
            src_files,
            source_root=source_root,
            enforce_source_audit=enforce_source_audit,
        )
        if enforce_source_audit and src_audit["violations"]:
            reasons.append(f"source_hex_violations={len(src_audit['violations'])}")

        auto_gate = "PASS" if not reasons else "FAIL"
        template = [
            {
                "criterion_id": c["id"],
                "name": c["name"],
                "description": c["description"],
                "status": "PENDING_JUDGE" if auto_gate == "PASS" else "AUTO_FAIL",
                "score_1_to_5": None,
                "notes": "",
            }
            for c in JUDGE_CRITERIA_TEMPLATE
        ]

        records.append(
            RubricScreenRecord(
                screen_id=sid,
                display_name=dname,
                png_path=str(png_path),
                source_files=src_files,
                pixel_telemetry=telem_dict,
                source_hex_audit=src_audit,
                auto_gate=auto_gate,
                auto_gate_reasons=reasons,
                judge_rubric_template=template,
            )
        )

    passed_count = sum(1 for r in records if r.auto_gate == "PASS")
    report = {
        "total_screens": len(records),
        "auto_gate_passed": passed_count,
        "auto_gate_failed": len(records) - passed_count,
        "enforce_source_audit": enforce_source_audit,
        "screens": [
            {
                "screen_id": r.screen_id,
                "display_name": r.display_name,
                "png_path": r.png_path,
                "source_files": r.source_files,
                "pixel_telemetry": r.pixel_telemetry,
                "source_hex_audit": r.source_hex_audit,
                "auto_gate": r.auto_gate,
                "auto_gate_reasons": r.auto_gate_reasons,
                "judge_rubric_template": r.judge_rubric_template,
            }
            for r in records
        ],
    }

    json_path = out_path / "rubric_report.json"
    json_path.write_text(json.dumps(report, indent=2), encoding="utf-8")

    md_lines = [
        "# Noctis Agent-as-Judge Dark-OLED Aesthetic Rubric Pack",
        "",
        f"- **Total Screens**: {report['total_screens']}",
        f"- **Auto-Gate Passed**: {report['auto_gate_passed']} / {report['total_screens']}",
        f"- **Source Hex Audit Enforced**: `{enforce_source_audit}`",
        "",
        "## Summary Table",
        "",
        "| # | Screen | Auto-Gate | Pure Black | Dark Surface | Purple Px | Contrast | Source Hex Violations |",
        "|---|---|---|---:|---:|---:|---:|---:|",
    ]
    for idx, r in enumerate(records, start=1):
        pt = r.pixel_telemetry
        v_cnt = len(r.source_hex_audit["violations"])
        md_lines.append(
            f"| {idx} | `{r.display_name}` | **{r.auto_gate}** | "
            f"{pt['oled_pure_black_ratio']:.1%} | {pt['dark_oled_surface_ratio']:.1%} | "
            f"{pt['purple_pixel_count']} | {pt['fg_bg_contrast']:.1f}:1 | {v_cnt} |"
        )

    md_lines.extend(["", "## Per-Screen Judge Evaluation Template", ""])
    for r in records:
        md_lines.extend(
            [
                f"### {r.display_name} (`{r.screen_id}`)",
                f"- **PNG**: `{r.png_path}`",
                f"- **Auto-Gate**: `{r.auto_gate}`"
                + (f" ({'; '.join(r.auto_gate_reasons)})" if r.auto_gate_reasons else ""),
                f"- **Source Files**: {', '.join(f'`{s}`' for s in r.source_files)}",
                "",
                "| Criterion | Description | Judge Verdict (`PASS`/`FAIL`) | Score (`1..5`) |",
                "|---|---|---|---|",
            ]
        )
        for c in r.judge_rubric_template:
            md_lines.append(f"| {c['name']} | {c['description']} | [ ] PASS / [ ] FAIL | _/5 |")
        md_lines.append("")

    md_path = out_path / "RUBRIC_INSPECTION_PACK.md"
    md_path.write_text("\n".join(md_lines), encoding="utf-8")
    return report
