"""CLI integration with synthetic images and disposable test keys; no network or device."""
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import noctis_ota as ota


class PublishTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="noctis-release-test-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.repo = self.root / "repo"
        self.tools = self.repo / "tools/ota"
        self.tools.mkdir(parents=True)
        for name in ["publish.py", "noctis_ota.py"]:
            shutil.copyfile(TOOLS / name, self.tools / name)
        self.ota_home = self.root / "key"
        self.site = self.root / "site"
        self.site.mkdir()
        self.out = self.site / "public/ota"

    def use_test_key(self):
        key = ec.generate_private_key(ec.SECP256R1())
        self.ota_home.mkdir(exist_ok=True)
        (self.ota_home / "signing-key.pem").write_bytes(key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
        header = self.repo / "ai/noctis-overlay/board/noctis_ota_key.h"
        header.parent.mkdir(parents=True, exist_ok=True)
        header.write_text(ota.key_header_text(ota.public_bytes(key)), encoding="utf-8")

    def image(self, version, *, chip=9, fill=0, size=300_000):
        p = self.root / ("app-" + version + ".bin")
        data = bytearray([fill] * size)
        data[0] = 0xE9
        struct.pack_into("<H", data, 12, chip)
        struct.pack_into("<I", data, 32, 0xABCD5432)
        data[48:80] = version.encode().ljust(32, b"\0")
        data[80:112] = b"xiaozhi".ljust(32, b"\0")
        p.write_bytes(data)
        return p

    def cli(self, *args, status=0):
        env = {**os.environ, "NOCTIS_OTA_HOME": str(self.ota_home), "PYTHONDONTWRITEBYTECODE": "1"}
        proc = subprocess.run([sys.executable, self.tools / "publish.py", *map(str, args)], cwd=self.repo,
                              env=env, capture_output=True, text=True, timeout=10)
        output = proc.stdout + proc.stderr
        self.assertEqual(proc.returncode, status, output)
        self.assertNotIn("Traceback", output)
        return output

    def release(self, image, *args, status=0):
        return self.cli("--bin", image, "--site", self.site, *args, status=status)

    def announcement(self):
        return json.loads((self.out / "noctis.json").read_text(encoding="utf-8"))

    def test_rehearsal_uses_neither_board_header_nor_test_key(self):
        msg = self.cli("--rehearse")
        self.assertIn("Rehearsal passed: NOCTIS 1.2.3", msg)
        self.assertIn("10% rollout", msg)
        build = self.image("3.0")
        self.assertIn("Rehearsal passed: NOCTIS 3.0", self.cli("--rehearse", "--bin", build))
        self.assertFalse(self.ota_home.exists())
        self.assertFalse(self.out.exists())
        self.assertIn("only for staging", self.cli("--rehearse", "--key", self.root / "absent", status=2))

    def test_rehearsal_rejects_invalid_board_images_and_manifest_fields(self):
        self.assertIn("not the ESP32-S3", self.cli("--rehearse", "--bin", self.image("3.0", chip=1), status=1))
        self.assertIn("update slot", self.cli("--rehearse", "--bin", self.image("3.0", size=ota.MAX_IMAGE + 1), status=1))
        self.assertIn("above 65535", self.cli("--rehearse", "--bin", self.image("1.65536"), status=1))
        self.assertIn("Invalid firmware version", self.cli("--rehearse", "--bin", self.image("10000.10000.10000"), status=1))
        self.assertIn("Channel", self.cli("--rehearse", "--channel", "stable-pre", status=1))
        self.assertIn("rollout", self.cli("--rehearse", "--rollout", "-1", status=1).lower())
        self.assertIn("older", self.cli("--rehearse", "--min-version", "2", status=1))
        self.assertIn("printable ASCII", self.cli("--rehearse", "--notes", "notes\x7f", status=1))
        self.assertFalse(self.out.exists())

    def test_stage_verify_pause_and_resume_without_replacing_the_image(self):
        self.use_test_key()
        image = self.image("1.5.0")
        self.assertIn("Staged and verified", self.release(image))
        announced = self.announcement()
        self.assertEqual(announced["rollout"], 10)
        self.assertFalse(announced["pause"])
        self.assertIn("Verified NOCTIS 1.5.0", self.cli("--verify", self.out))
        served = self.out / "noctis-1.5.0.bin"
        original = served.read_bytes()
        original_time = served.stat().st_mtime_ns
        self.release(image, "--pause")
        self.assertTrue(self.announcement()["pause"])
        self.release(image, "--rollout", "100")
        self.assertEqual(self.announcement()["rollout"], 100)
        self.assertFalse(self.announcement()["pause"])
        self.assertEqual(served.read_bytes(), original)
        self.assertEqual(served.stat().st_mtime_ns, original_time)

    def test_refusals_do_not_touch_the_announced_release(self):
        self.use_test_key()
        self.release(self.image("2.1.0"))
        old = (self.out / "noctis.json").read_bytes()
        self.assertIn("Cannot announce an older release", self.release(self.image("2.0.9"), status=1))
        self.assertIn("already identifies", self.release(self.image("2.1.0", fill=1), status=1))
        self.assertIn("already identifies", self.release(self.image("2.1"), status=1))
        self.assertIn("must be HTTPS", self.release(self.image("3.0"), "--base-url", "http://noctis.invalid", status=1))
        self.assertEqual((self.out / "noctis.json").read_bytes(), old)
        self.assertEqual(sorted(p.name for p in self.out.iterdir()), ["noctis-2.1.0.bin", "noctis.json"])

    def test_release_hash_and_signature_are_verified_on_readback(self):
        self.use_test_key()
        self.release(self.image("1.0.0"))
        manifest = self.out / "noctis.json"
        old = manifest.read_bytes()
        manifest.write_text(ota.manifest_json({**self.announcement(), "notes": "tampered"}), encoding="utf-8")
        self.assertIn("signature does not match", self.cli("--verify", self.out, status=1))
        manifest.write_bytes(old)
        img = self.out / "noctis-1.0.0.bin"
        img.write_bytes(img.read_bytes()[:-1] + b"x")
        self.assertIn("does not match the signed announcement", self.cli("--verify", self.out, status=1))
        self.assertIn("does not match the signed announcement", self.release(self.image("2.0.0"), status=1))
        self.assertEqual(manifest.read_bytes(), old)

    def test_old_images_are_pruned_without_touching_unrelated_files(self):
        self.use_test_key()
        for minor in [1, 2, 10, 11]:
            self.release(self.image(f"1.{minor}.0"))
            (self.out / "noctis-not-an-image.bin").touch()
        self.assertEqual({p.name for p in self.out.iterdir()}, {
            "noctis-1.2.0.bin", "noctis-1.10.0.bin", "noctis-1.11.0.bin", "noctis-not-an-image.bin", "noctis.json",
        })

    def test_publish_lock_leaves_another_publish_alone(self):
        self.use_test_key()
        self.out.mkdir(parents=True)
        lock = self.out / ".noctis-publish.lock"
        lock.mkdir()
        self.assertIn("Another publish is running", self.release(self.image("1.0.0"), status=1))
        self.assertEqual(list(self.out.iterdir()), [lock])


if __name__ == "__main__":
    unittest.main()
