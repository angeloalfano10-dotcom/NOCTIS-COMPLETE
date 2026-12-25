"""Offline tests: a pretend clock instead of esptool. No device, no cloud, throwaway keys only."""
import contextlib
import importlib.util
import io
import json
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import setup_clock as sc

ROOT = Path(__file__).resolve().parents[2]
HAS_GEN = importlib.util.find_spec("esp_idf_nvs_partition_gen") is not None
MAC = "02:00:00:00:00:22"


def image(marker=True, nvs_byte=b"\xff"):
    data = bytearray(b"\xff" * 0x30000)
    data[0] = 0xE9
    data[0x8000:0x8020] = struct.pack("<2sBBII16sI", b"\xaa\x50", 1, 2, 0x9000, 0x4000, b"nvs", 0)
    data[0x9000] = nvs_byte[0]
    if marker:
        data[0x20000:0x20000 + len(sc.FLEET_MARKER)] = sc.FLEET_MARKER
    return bytes(data)


class FakeClock:
    def __init__(self, flash=b"\xff" * 0x30000, mac=MAC):
        self.flash, self.mac, self.writes, self.fail_write = bytearray(flash), mac, 0, False

    def __call__(self, port, *args, stay=False):
        if args[0] == "read-mac":
            return f"MAC:                {self.mac}\n"
        if args[0] == "read-flash":
            start, size = int(args[1], 16), int(args[2], 16)
            Path(args[3]).write_bytes(self.flash[start:start + size])
        if args[0] == "write-flash":
            if self.fail_write:
                raise sc.Stop("cable pulled")
            self.flash, self.writes = bytearray(Path(args[2]).read_bytes()), self.writes + 1
        return ""


def nvs_items(blob):
    """(namespace index, type, key, first data bytes) of every written entry."""
    out = []
    for page in range(0, len(blob), 4096):
        states, i = int.from_bytes(blob[page + 32:page + 64], "little"), 0
        while i < 126:
            if (states >> (2 * i)) & 3 != 2:
                i += 1
                continue
            e = page + 64 + 32 * i
            ns, kind, span = blob[e], blob[e + 1], blob[e + 2]
            out.append((ns, kind, blob[e + 8:e + 24].rstrip(b"\0").decode(), blob[e + 32:e + 32 * span]))
            i += span
    return out


class ImageChecks(unittest.TestCase):
    def test_good_image(self):
        self.assertEqual(sc.check_image(image()), (0x9000, 0x4000))

    def test_refuses_wrong_images(self):
        for bad in (b"\xe9" * 100, image(marker=False), image(nvs_byte=b"\x00")):
            with self.assertRaises(sc.Stop):
                sc.check_image(bad)


class Flow(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.data = self.tmp / "fleet"
        self.boards = [{"name": "first", "user_id": "noctis-first", "agent_id": 1, "mac": "02:00:00:00:00:01",
                        "mcp_endpoint": "wss://example.invalid/a"}]
        (self.tmp / "boards.json").write_text(json.dumps(self.boards))
        (self.tmp / "image.bin").write_bytes(image())
        (self.tmp / "endpoint.txt").write_text("wss://example.invalid/b\n")
        self.clock = FakeClock()
        patcher = mock.patch.object(sc, "esptool", self.clock)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.assertEqual(self.run_tool("init", "--boards", self.tmp / "boards.json")[0], 0)

    def run_tool(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = sc.main(["--data", str(self.data), *map(str, args)])
        return code, out.getvalue()

    def flash(self, *extra, name="noctis-02"):
        return self.run_tool("flash", "--port", "X", "--image", self.tmp / "image.bin", "--name", name, *extra)

    def registry(self):
        return json.loads((self.data / "registry.json").read_text())

    def test_init_never_overwrites(self):
        self.assertEqual(self.run_tool("init", "--boards", self.tmp / "boards.json")[0], 1)

    def test_data_folder_may_not_be_in_git(self):
        with self.assertRaises(sc.Stop):
            sc.data_dir(ROOT / "keys")

    def test_existing_name_refused(self):
        self.assertEqual(self.flash(name="first")[0], 1)
        self.assertEqual(self.clock.writes, 0)

    @unittest.skipUnless(HAS_GEN, "needs esp-idf-nvs-partition-gen")
    def test_whole_setup(self):
        code, said = self.flash()
        self.assertEqual(code, 0, said)
        c = self.registry()["clocks"]["noctis-02"]
        self.assertNotIn(c["key"], said)
        items = nvs_items(bytes(self.clock.flash[0x9000:0xD000]))
        by_key = {k: (ns, kind, data) for ns, kind, k, data in items if kind != 0x48}
        ns = next(data for n, _, k, data in items if n == 0 and k == "sleepos")
        self.assertIsNotNone(ns)
        self.assertEqual(by_key["sync_route"][1], 0x21)                      # NVS string
        self.assertTrue(by_key["sync_route"][2].startswith(c["route"].encode() + b"\0"))
        self.assertEqual(by_key["sync_secret"][1], 0x42)                     # NVS blob, as the firmware reads it
        self.assertEqual(by_key["sync_secret"][2][:32].hex(), c["key"])
        self.assertIn(sc.FLEET_MARKER, self.clock.flash)

        code, said = self.run_tool("assistant", "--name", "noctis-02", "--agent-id", 2,
                                   "--endpoint-file", self.tmp / "endpoint.txt")
        self.assertEqual(code, 0, said)
        code, said = self.run_tool("cloud")
        self.assertEqual(code, 0, said)
        self.assertNotIn(c["key"], said)
        boards = json.loads((self.data / "cloud" / "BOARDS_JSON.json").read_text())
        self.assertEqual([b["name"] for b in boards], ["first", "noctis-02"])
        self.assertEqual((self.data / "cloud" / "BOARDS_JSON_3.json").read_text(), "[]")
        if shutil.which("node"):                      # the real cloud code must accept what was written
            js = ("import {extraBeds} from %s; import fs from 'node:fs'; const d=%s;"
                  "const r=(n)=>fs.readFileSync(d+'/'+n+'.json','utf8');"
                  "const b=extraBeds({NOCTIS_FLEET:r('NOCTIS_FLEET')},null,JSON.parse(r('BOARDS_JSON')),{});"
                  "console.log([...b.keys()].join())") % (
                      json.dumps((ROOT / "cloud" / "src" / "beds.js").as_uri()), json.dumps(str(self.data / "cloud")))
            done = subprocess.run(["node", "--input-type=module", "-e", js], capture_output=True, text=True)
            self.assertEqual(done.stdout.strip(), "noctis-02", done.stderr)

    @unittest.skipUnless(HAS_GEN, "needs esp-idf-nvs-partition-gen")
    def test_used_clock_is_left_alone(self):
        self.assertEqual(self.flash()[0], 0)
        key = self.registry()["clocks"]["noctis-02"]["key"]
        code, said = self.flash()
        self.assertEqual((code, self.clock.writes), (1, 1), said)
        self.assertEqual(self.flash("--wipe")[0], 0)
        self.assertEqual(self.registry()["clocks"]["noctis-02"]["key"], key)     # same clock, same key
        self.assertEqual(self.flash("--wipe", name="noctis-03")[0], 1)

    @unittest.skipUnless(HAS_GEN, "needs esp-idf-nvs-partition-gen")
    def test_failed_write_keeps_the_key_and_stays_out_of_the_cloud(self):
        self.clock.fail_write = True
        self.assertEqual(self.flash()[0], 1)
        self.assertFalse(self.registry()["clocks"]["noctis-02"]["written"])
        self.assertIn("noctis-02", self.run_tool("cloud")[1])
        self.assertEqual(json.loads((self.data / "cloud" / "NOCTIS_FLEET.json").read_text()), [])

    @unittest.skipUnless(HAS_GEN, "needs esp-idf-nvs-partition-gen")
    def test_dry_run_changes_nothing(self):
        self.assertEqual(self.flash("--dry-run")[0], 0)
        self.assertEqual((self.clock.writes, self.registry()["clocks"]), (0, {}))


class Secrets(unittest.TestCase):
    def test_long_lists_are_split_and_capped(self):
        row = lambda i: {"name": f"c{i}", "mcp_endpoint": "wss://" + "x" * 400}
        lists, _ = sc.cloud_lists({"boards": [row(i) for i in range(20)], "fleet": [], "clocks": {}})
        self.assertTrue(all(len(sc.compact(v).encode()) <= sc.SECRET_LIMIT for v in lists.values()))
        self.assertEqual(sum(len(lists[n]) for n in sc.BOARD_SECRETS), 20)
        with self.assertRaises(sc.Stop):
            sc.cloud_lists({"boards": [row(i) for i in range(60)], "fleet": [], "clocks": {}})


if __name__ == "__main__":
    unittest.main()
