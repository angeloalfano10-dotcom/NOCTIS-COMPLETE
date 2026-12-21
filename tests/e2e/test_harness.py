"""Unit and integration tests for parsers, transport, image checks, rubric, and Tiers 1..4."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from PIL import Image, ImageDraw

from tests.e2e.constants import NX_G_UP, SCREEN_HEIGHT, SCREEN_WIDTH, SHOT_FACE
from tests.e2e.image_checks import (
    analyze_screen,
    bayer_glow_check,
    image_to_rgb565_le,
    pomodoro_footer_check,
    pure_eyes_chrome_check,
    rgb565_le_to_image,
)
from tests.e2e.parsers import (
    parse_cmp,
    parse_cpu,
    parse_lcd,
    parse_log_line,
    parse_mem_command,
    parse_perf_mem,
    parse_perf_render_parts,
    parse_perf_sample,
    parse_pmic,
    parse_slide_perf,
    parse_tasks,
    parse_wifi_boot_trace,
    strip_ansi,
)
from tests.e2e.rubric import collect_rubric_pack
from tests.e2e.suites import ALL_CASES, RunConfig, cases_for_tier
from tests.e2e.transport import ConsoleError, MockSerialTransport, NoctisConsole


class TestParsers(unittest.TestCase):
    def test_ansi_and_esp_idf_envelope(self) -> None:
        raw = "\x1b[0;32mI (2450) Application: Network connected\x1b[0m"
        cleaned = strip_ansi(raw)
        self.assertEqual(cleaned, "I (2450) Application: Network connected")
        env = parse_log_line(raw)
        assert env is not None
        self.assertEqual(env.level, "I")
        self.assertEqual(env.timestamp_ms, 2450)
        self.assertEqual(env.tag, "Application")
        self.assertEqual(env.message, "Network connected")

    def test_perf_and_mem_variants(self) -> None:
        perf_line = (
            "I (5200) NoctisDisplay: PERF 300 frames drawn in 5 s (60.0 fps), "
            "300 cycles avg 3.2 ms max 5.8 ms, render avg 1.9 ms; "
            "UI step avg 0.42 ms (jobs 0.08 eyes 0.19 render 0.12 backlight 0.03)"
        )
        p = parse_perf_sample(perf_line)
        assert p is not None
        self.assertEqual(p.frames_5s, 300)
        self.assertEqual(p.fps, 60.0)
        self.assertEqual(p.timestamp_ms, 5200)

        parts_line = "I (5201) NoctisDisplay: PERF render parts: eyes 0.19 edge+dawn 0.04 clock 0.05 cards 0.08 texts 0.03 sheets 0.02 ms"
        rp = parse_perf_render_parts(parts_line)
        assert rp is not None
        self.assertAlmostEqual(rp.eyes_ms, 0.19)

        sp = parse_slide_perf("PERF slide 14 frames in 233 ms = 60.1 fps (scan-out); page drawn in 11 ms, 246 ms from command to end")
        assert sp is not None
        self.assertTrue(sp.slid)
        self.assertEqual(sp.frames, 14)
        self.assertAlmostEqual(sp.fps, 60.1)

        nsp = parse_slide_perf("PERF no slide (screen built in 4 ms)")
        assert nsp is not None
        self.assertFalse(nsp.slid)
        self.assertEqual(nsp.total_ms, 4)

        m_cmd = parse_mem_command("MEM internal 148 KB free (min 122 KB, largest 76 KB), PSRAM 5420 KB free")
        assert m_cmd is not None
        self.assertEqual(m_cmd.psram_free_kb, 5420)

        m_perf = parse_perf_mem(
            "I (5202) NoctisDisplay: MEM internal 148 KB free (min 122, largest 76 KB), DMA-capable 112 KB; "
            "scan-out fill max 412 us, 0 of 7200 fills over 600 us (0 in slides), fills use 9% of core 0"
        )
        assert m_perf is not None
        self.assertEqual(m_perf.dma_capable_kb, 112)
        self.assertEqual(m_perf.fills_over_600us, 0)

    def test_cmp_tasks_cpu_pmic_lcd_and_wifi_trace(self) -> None:
        c0 = parse_cmp("CMP 0 pixels differ (480,480)-(-1,-1)")
        assert c0 is not None and c0.is_clean
        cb = parse_cmp("CMP busy (slide)")
        assert cb is not None and not cb.is_clean

        ts = parse_tasks(
            [
                "TASK taskLVGL         prio  1 stack internal, least free 4096 bytes",
                "TASK devcon           prio  2 stack PSRAM   , least free 1840 bytes",
                "TASK end; internal free 151552, largest block 77824",
            ]
        )
        lvgl = ts.find_task("lvgl")
        assert lvgl is not None
        self.assertEqual(lvgl.stack, "internal")

        cpus = parse_cpu(
            [
                "CPU IDLE0            core  0 prio  0  84.2 %",
                "CPU taskLVGL         core  1 prio  1   6.1 %",
                "CPU end",
            ]
        )
        self.assertEqual(len(cpus), 2)

        pmic = parse_pmic(
            "PMIC usb 5012 mV, system 4210 mV, battery socket 4165 mV; status 14/20: battery detected, charger done"
        )
        assert pmic is not None
        self.assertEqual(pmic.usb_mv, 5012)
        self.assertEqual(pmic.battery_state, "detected")

        lcd = parse_lcd("LCD 0")
        assert lcd is not None and lcd.code == 0

        trace = parse_wifi_boot_trace(
            [
                "I (240) NoctisBoard: NOCTIS-FLEET-S3-4B-NVS-V1",
                "I (680) NoctisDisplay: internal RAM free 148 KB (largest block 76 KB)",
                "I (700) WifiBoard: Starting WiFi connection attempt",
                "I (715) WifiStation: WIFI_EVENT_STA_START: Fast-connecting ch 6",
                "I (1290) Application: After board/audio init",
                "I (2420) WifiStation: Got IP: 192.168.1.44",
                "I (2450) Application: Network connected",
            ]
        )
        self.assertEqual(trace.wifi_start_after_setup_ui_ms, 20)
        self.assertTrue(trace.started_before_audio_done)
        self.assertEqual(trace.wifi_connect_latency_ms, 1705)
        self.assertTrue(trace.direct_connect_attempted)


class TestTransportAndImageChecks(unittest.TestCase):
    def test_console_63b_limit_and_snap_end_consumption(self) -> None:
        mock = MockSerialTransport()
        with NoctisConsole(mock) as con:
            with self.assertRaises(ValueError):
                con._send_cmd("a" * 64)

            # snap must strictly consume trailing \nEND\n so immediate next command works cleanly
            img = con.snap()
            self.assertEqual(img.size, (SCREEN_WIDTH, SCREEN_HEIGHT))
            self.assertEqual(len(con._rx_buf), 0)
            mem = con.mem()
            self.assertGreater(mem.internal_free_kb, 0)
            self.assertEqual(con.lcd().code, 0)
            self.assertEqual(con.pmic().battery_state, "detected")

            # Unknown command triggers ERR early abort instead of hanging
            con._send_cmd("invalid_cmd_xyz")
            with self.assertRaises(ConsoleError):
                con._expect_ok(timeout=1.0)

    def test_rgb565_roundtrip_and_pixel_checks(self) -> None:
        img = Image.new("RGB", (SCREEN_WIDTH, SCREEN_HEIGHT), (0, 0, 0))
        draw = ImageDraw.Draw(img)
        draw.rounded_rectangle((147, 191, 216, 276), radius=35, fill=(255, 255, 255))
        draw.rounded_rectangle((263, 191, 332, 276), radius=35, fill=(255, 255, 255))

        raw = image_to_rgb565_le(img)
        decoded = rgb565_le_to_image(raw)
        self.assertTrue(pure_eyes_chrome_check(decoded)["passed"])

        # Add a forbidden purple pixel -> must fail purple check
        bad = decoded.copy()
        bad.putpixel((20, 20), (0x5A, 0x3C, 0xC8))
        telem = analyze_screen(bad)
        self.assertEqual(telem.purple_pixel_count, 1)
        self.assertFalse(pure_eyes_chrome_check(bad)["passed"])

        # Pure blue diagnostic bar allowed only when flagged
        blue_bar = Image.new("RGB", (SCREEN_WIDTH, SCREEN_HEIGHT), (0, 0, 255))
        self.assertGreater(analyze_screen(blue_bar, allow_pure_blue_diagnostic=False).purple_pixel_count, 0)
        self.assertEqual(analyze_screen(blue_bar, allow_pure_blue_diagnostic=True).purple_pixel_count, 0)

    def test_rubric_pack_generation(self) -> None:
        with tempfile.TemporaryDirectory(prefix="noctis_rubric_ut_") as td:
            out_dir = Path(td)
            with NoctisConsole(MockSerialTransport()) as con:
                report = collect_rubric_pack(con, out_dir, enforce_source_audit=False)
            self.assertEqual(report["total_screens"], 11)
            self.assertEqual(report["auto_gate_passed"], 11)
            self.assertTrue((out_dir / "rubric_report.json").exists())
            self.assertTrue((out_dir / "RUBRIC_INSPECTION_PACK.md").exists())
            loaded = json.loads((out_dir / "rubric_report.json").read_text(encoding="utf-8"))
            self.assertEqual(len(loaded["screens"]), 11)


class TestSuitesCoverageAndExecution(unittest.TestCase):
    def test_suite_counts_and_feature_1_to_19_coverage(self) -> None:
        t1 = cases_for_tier(1)
        t2 = cases_for_tier(2)
        t3 = cases_for_tier(3)
        t4 = cases_for_tier(4)
        self.assertEqual(len(t1), 54)
        self.assertEqual(len(t2), 54)
        self.assertEqual(len(t3), 14)
        self.assertEqual(len(t4), 8)
        self.assertEqual(len(ALL_CASES), 130)

        for tier_cases in (t1, t2, t3, t4):
            covered = {f for c in tier_cases for f in c.features}
            self.assertEqual(covered, set(range(1, 20)), f"Missing features in tier: {set(range(1, 20)) - covered}")

    def test_all_130_cases_pass_in_dry_run(self) -> None:
        with tempfile.TemporaryDirectory(prefix="noctis_all_rubric_") as td:
            cfg = RunConfig(dry_run=True, strict_static=False, rubric_out=Path(td))
            for case in ALL_CASES:
                with self.subTest(case=case.case_id):
                    case.runner(cfg)


if __name__ == "__main__":
    unittest.main()
