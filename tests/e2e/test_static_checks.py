"""Unit tests for ST-01..ST-18 static checks using synthetic pass/fail fixtures."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from tests.e2e.constants import (
    APPLICATION_CC_REL,
    BOARD_DIR_REL,
    NX_DIR_REL,
    OVERLAY_DIR_REL,
    SLEEPOS_DIR_REL,
    WIFI_STATION_CC_REL,
)
from tests.e2e.static_checks import run_all_static_checks
from tests.e2e.suites import build_compliant_firmware_fixture


class TestStaticChecks(unittest.TestCase):
    def _make_root(self) -> tempfile.TemporaryDirectory[str]:
        td = tempfile.TemporaryDirectory(prefix="noctis_st_test_")
        self.addCleanup(td.cleanup)
        build_compliant_firmware_fixture(Path(td.name))
        return td

    def _by_id(self, root: Path) -> dict[str, object]:
        return {r.rule_id: r for r in run_all_static_checks(root)}

    def test_compliant_fixture_passes_all_18_rules(self) -> None:
        td = self._make_root()
        results = run_all_static_checks(Path(td.name))
        self.assertEqual(len(results), 18)
        for res in results:
            self.assertTrue(res.passed, f"{res.rule_id} failed unexpectedly: {res.violations}")

    def test_st01_st03_forbidden_hex_and_comment_or_ifdef_exclusions(self) -> None:
        td = self._make_root()
        root = Path(td.name)

        # Comments and inactive #ifndef NOCTIS_NX branches must NOT fail
        os_c = root / NX_DIR_REL / "nx_os.c"
        os_c.write_text(
            os_c.read_text(encoding="utf-8")
            + "\n// 0x5A3CC8\n/* 0x8E7BFF\n   0xA194FF */\n"
            + "#ifndef NOCTIS_NX\nint legacy = 0x5A3CC8;\n#endif\n",
            encoding="utf-8",
        )
        self.assertTrue(self._by_id(root)["ST-01"].passed)

        # Active forbidden purple hex MUST fail ST-01 with exact file & line
        os_c.write_text(os_c.read_text(encoding="utf-8") + "\nint bad = 0x5A3CC8;\n", encoding="utf-8")
        st01 = self._by_id(root)["ST-01"]
        self.assertFalse(st01.passed)
        self.assertTrue(any("0x5A3CC8" in v.message for v in st01.violations))

        # Active forbidden hex in SleepOS MUST fail ST-02
        alarms_c = root / SLEEPOS_DIR_REL / "alarms.c"
        alarms_c.write_text("int p = 0xFFD2A2;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-02"].passed)

        # COLS[] pure RGB/BW in noctis_test.c allowed; 0x27397E outside COLS[] fails ST-03
        self.assertTrue(self._by_id(root)["ST-03"].passed)
        test_c = root / BOARD_DIR_REL / "noctis_test.c"
        test_c.write_text(test_c.read_text(encoding="utf-8") + "\nint grad = 0x27397E;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-03"].passed)

    def test_st04_st05_theme_and_eyes(self) -> None:
        td = self._make_root()
        root = Path(td.name)

        theme_c = root / NX_DIR_REL / "nx_theme.c"
        theme_c.write_text("static int x = 0;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-04"].passed)

        eyes_c = root / NX_DIR_REL / "nx_eyes.c"
        eyes_c.write_text("void step_eyes(void) { int glint_r = 4; int glint_a = 128; }\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-05"].passed)

    def test_st06_to_st09_removed_symbols(self) -> None:
        td = self._make_root()
        root = Path(td.name)

        os_c = root / NX_DIR_REL / "nx_os.c"
        base = os_c.read_text(encoding="utf-8")
        os_c.write_text(base + "\nint m = M_CONTROLS;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-06"].passed)

        disp_cc = root / BOARD_DIR_REL / "noctis_display.cc"
        disp_cc.write_text(disp_cc.read_text(encoding="utf-8") + "\nint k = SL_TOP_IN;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-07"].passed)

        os_c.write_text(base + "\nint r = NIGHT_RED;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-08"].passed)

        os_c.write_text(base + "\nvoid open_ambient_page(void) {}\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-09"].passed)

    def test_st10_st11_overlay_parity(self) -> None:
        td = self._make_root()
        root = Path(td.name)

        ov_disp = root / OVERLAY_DIR_REL / "noctis_display.cc"
        orig = ov_disp.read_text(encoding="utf-8")
        # 1-byte drift fails ST-11 while passing ST-10
        ov_disp.write_text(orig + " ", encoding="utf-8")
        res = self._by_id(root)
        self.assertTrue(res["ST-10"].passed)
        self.assertFalse(res["ST-11"].passed)

        # Missing file fails ST-10
        ov_disp.unlink()
        self.assertFalse(self._by_id(root)["ST-10"].passed)

    def test_st12_to_st18_lvgl_and_wifi_rules(self) -> None:
        td = self._make_root()
        root = Path(td.name)

        # ST-12: refr_timer != 1
        disp_cc = root / BOARD_DIR_REL / "noctis_display.cc"
        disp_base = disp_cc.read_text(encoding="utf-8")
        disp_cc.write_text(disp_base.replace("1", "16"), encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-12"].passed)

        # ST-13: SPIRAM stack cap
        disp_cc.write_text(disp_base + "\nport_cfg.task_stack_caps = MALLOC_CAP_SPIRAM;\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-13"].passed)
        disp_cc.write_text(disp_base, encoding="utf-8")

        # ST-14: lv_obj_clean inside lv_event_cb_t
        test_c = root / BOARD_DIR_REL / "noctis_test.c"
        test_c.write_text(
            test_c.read_text(encoding="utf-8")
            + "\nstatic void bad_cb(lv_event_t *e) { lv_obj_clean(layer); }\n",
            encoding="utf-8",
        )
        self.assertFalse(self._by_id(root)["ST-14"].passed)

        # ST-15: container opa < 255
        os_c = root / NX_DIR_REL / "nx_os.c"
        os_base = os_c.read_text(encoding="utf-8")
        os_c.write_text(os_base + "\nvoid fade(void) { lv_obj_set_style_opa(cards_root, 128, 0); }\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-15"].passed)

        # ST-16: clip_corner on slider
        os_c.write_text(os_base + "\nvoid s(void) { lv_obj_t *sl = lv_slider_create(p); lv_obj_set_style_clip_corner(sl, true, 0); }\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-16"].passed)

        # ST-17: StartNetwork after audio init or splash > 1900ms
        app_cc = root / APPLICATION_CC_REL
        app_cc.write_text(
            "void Application::Initialize() {\n"
            "  display->SetupUI();\n"
            "  ESP_LOGI(TAG, \"After board/audio init\");\n"
            "  board.StartNetwork();\n"
            "}\n",
            encoding="utf-8",
        )
        self.assertFalse(self._by_id(root)["ST-17"].passed)

        # ST-18: HandleScanResult removed
        wifi_cc = root / WIFI_STATION_CC_REL
        wifi_cc.write_text("void OnStart() { case WIFI_EVENT_STA_START: esp_wifi_connect(); }\n", encoding="utf-8")
        self.assertFalse(self._by_id(root)["ST-18"].passed)


if __name__ == "__main__":
    unittest.main()
