"""Unified CLI runner for Noctis ESP32-S3 OS Overhaul E2E & Hardware Verification."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from tests.e2e.constants import DEFAULT_PORT, WORKSPACE_ROOT
from tests.e2e.rubric import collect_rubric_pack
from tests.e2e.static_checks import run_all_static_checks
from tests.e2e.suites import RunConfig, cases_for_tier


LEGACY_NX_RULES = frozenset({
    "ST-01",
    "ST-02",
    "ST-04",
    "ST-06",
    "ST-07",
    "ST-08",
    "ST-09",
    "ST-12",
})
CI_STATIC_SKIP_CASES = frozenset({"T2-FA3-04", "T2-FA8-03"})


def _run_static_section(strict: bool, ci_static: bool = False) -> bool:
    results = run_all_static_checks(WORKSPACE_ROOT)
    failed = [r for r in results if not r.passed]
    active_failed = [r for r in failed if r.rule_id not in LEGACY_NX_RULES]
    if strict:
        header = "STRICT STATIC CHECKS"
    elif ci_static:
        header = "CI STATIC CHECKS (10 active enforced, 8 legacy informational)"
    else:
        header = "PRE-FLIGHT WORKSPACE STATIC SCAN (informational)"
    print(f"\n=== {header} ({len(results) - len(failed)}/{len(results)} passed) ===")
    for r in results:
        if r.passed:
            status = "PASS"
        elif strict:
            status = "FAIL"
        elif ci_static and r.rule_id not in LEGACY_NX_RULES:
            status = "FAIL"
        else:
            status = "INFO"
        detail = ""
        if r.violations:
            first = r.violations[0]
            detail = f" ({len(r.violations)} items; e.g. {first.file}:{first.line} {first.message})"
        print(f"  {status:4s} {r.rule_id} - {r.title}{detail}")
    if strict:
        return len(failed) == 0
    if ci_static:
        return len(active_failed) == 0
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Noctis ESP32-S3 E2E Verification Runner")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--dry-run", action="store_true", help="Run offline against MockSerialTransport")
    mode.add_argument("--port", default=None, help=f"Run live against serial port (e.g. {DEFAULT_PORT})")
    parser.add_argument("--tier", default="all", choices=("1", "2", "3", "4", "all"), help="Tier selection")
    parser.add_argument(
        "--strict-static",
        action="store_true",
        help="Enforce workspace static & overlay checks (ST-01..ST-18) as hard pass/fail",
    )
    parser.add_argument(
        "--ci-static",
        action="store_true",
        help="Enforce active regression static checks (ST-03, ST-05, ST-10, ST-11, ST-13..ST-18) while treating legacy NX overhaul rules as informational",
    )
    parser.add_argument(
        "--rubric-out",
        default=None,
        help="Directory to write 11-screen PNGs + rubric_report.json + RUBRIC_INSPECTION_PACK.md",
    )

    args = parser.parse_args(argv)
    rubric_path = Path(args.rubric_out) if args.rubric_out else None
    ci_static = bool(args.ci_static) and not bool(args.strict_static)

    cfg = RunConfig(
        dry_run=bool(args.dry_run),
        port=args.port,
        strict_static=bool(args.strict_static),
        rubric_out=rubric_path,
        workspace_root=WORKSPACE_ROOT,
    )

    selected = cases_for_tier(args.tier)
    failures = 0
    skipped = 0
    print(f"=== NOCTIS E2E SUITE (mode={'dry-run' if cfg.dry_run else cfg.port}, tier={args.tier}, cases={len(selected)}) ===")
    for case in selected:
        if ci_static and case.case_id in CI_STATIC_SKIP_CASES:
            skipped += 1
            print(f"SKIP {case.case_id} ({case.title}) [legacy NX rule under --ci-static]")
            continue
        try:
            case.runner(cfg)
            print(f"PASS {case.case_id} ({case.title})")
        except Exception as exc:  # noqa: BLE001
            failures += 1
            print(f"FAIL {case.case_id} ({case.title}) -> {exc}")

    # Ensure --rubric-out always produces the 11-screen pack even if tier != 4/all
    if rubric_path is not None and not any(c.case_id == "T4-07" for c in selected):
        try:
            with cfg.open_console("normal") as (con, _):
                rep = collect_rubric_pack(
                    con,
                    rubric_path,
                    source_root=cfg.workspace_root,
                    enforce_source_audit=cfg.strict_static,
                )
            if rep["auto_gate_failed"] > 0:
                failures += 1
                print(f"FAIL RUBRIC ({rep['auto_gate_failed']} screens failed auto-gate)")
            else:
                print(f"PASS RUBRIC (11/11 screens written to {rubric_path})")
        except Exception as exc:  # noqa: BLE001
            failures += 1
            print(f"FAIL RUBRIC -> {exc}")

    static_ok = _run_static_section(strict=cfg.strict_static, ci_static=ci_static)
    if not static_ok:
        failures += 1

    print("\n=== SUMMARY ===")
    if failures == 0:
        skip_note = f", {skipped} skipped" if skipped else ""
        print(f"ALL PASS ({len(selected) - skipped} cases{skip_note})")
        return 0
    print(f"{failures} FAILED")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
