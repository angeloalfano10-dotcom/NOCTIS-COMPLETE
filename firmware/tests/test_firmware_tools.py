"""Unit tests for NOCTIS firmware Python tooling (bridge security, OTA semver, signed manifest).
Run with: python -m unittest firmware/tests/test_firmware_tools.py
"""
import datetime
import hashlib
import hmac
import json
import os
import sys
import time
import unittest
from pathlib import Path

FW = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FW / "tools" / "ota"))
sys.path.insert(0, str(FW / "server"))

import update_all

try:
    from cryptography.hazmat.primitives.asymmetric import ec
    import noctis_ota as ota
    HAS_CRYPTO = True
except ModuleNotFoundError as _exc:
    HAS_CRYPTO = False
    CRYPTO_SKIP = f"cryptography package not installed: {_exc}"


class TestUpdateAllSemver(unittest.TestCase):
    def test_ver_pads_and_orders(self):
        self.assertEqual(update_all.ver("1.2"), (1, 2, 0, 0))
        self.assertEqual(update_all.ver("1.2"), update_all.ver("1.2.0"))
        self.assertLess(update_all.ver("1.2.0"), update_all.ver("1.10.0"))
        self.assertGreater(update_all.ver("2.0"), update_all.ver("1.9.9.9"))

    def test_ver_rejects_malformed(self):
        for bad in ("", "1.x", "1.2.3.4.5", "1.-2", "abc"):
            with self.assertRaises(ValueError):
                update_all.ver(bad)


@unittest.skipUnless(HAS_CRYPTO, CRYPTO_SKIP if not HAS_CRYPTO else "")
class TestOtaSignedManifestFields(unittest.TestCase):
    def test_signature_covers_url_rollout_and_pause(self):
        key = ec.generate_private_key(ec.SECP256R1())
        pub = ota.public_bytes(key)
        m = {
            "format": 1,
            "board": ota.BOARD,
            "channel": "stable",
            "version": "1.2.0",
            "min_version": "1.0.0",
            "notes": "Security update.",
            "url": "https://www.offhours.tech/ota/noctis-1.2.0.bin",
            "size": 123456,
            "sha256": "a" * 64,
            "rollout": 25,
            "pause": False,
        }
        m["signature"] = ota.sign(key, m)
        self.assertTrue(ota.verify_signature(pub, m))
        for field, val in [
            ("url", "https://evil.example/noctis-1.2.0.bin"),
            ("rollout", 100),
            ("pause", True),
            ("notes", "Tampered"),
        ]:
            tampered = {**m, field: val}
            self.assertFalse(ota.verify_signature(pub, tampered), f"tampering {field} was not caught")


class TestBridgeSecurityAndParsing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            import noctis_bridge as nb
            cls.nb = nb
        except ModuleNotFoundError as exc:
            cls.nb = None
            cls.skip_reason = f"Optional bridge dep missing: {exc}"

    def setUp(self):
        if self.nb is None:
            self.skipTest(self.skip_reason)

    def test_wall_time_iso8601(self):
        self.assertEqual(self.nb.wall_time("2026-10-25 18:30"), datetime.datetime(2026, 10, 25, 18, 30))
        self.assertEqual(self.nb.wall_time("2026-10-25T18:30:00Z"), datetime.datetime(2026, 10, 25, 18, 30))
        self.assertEqual(self.nb.wall_time("2026-10-25T18:30:00+03:00"), datetime.datetime(2026, 10, 25, 18, 30))
        self.assertEqual(self.nb.wall_time("2026-10-25T18:30:00-05:00"), datetime.datetime(2026, 10, 25, 18, 30))

    def test_feed_topic_hmac_and_reject_zero_secret(self):
        secret = bytes(range(1, 33))
        t1 = self.nb.feed_topic("AA:BB:CC:DD:EE:FF", secret)
        t2 = self.nb.feed_topic("aa-bb-cc-dd-ee-ff", secret)
        self.assertEqual(t1, t2)
        self.assertTrue(t1.startswith("noctis-"))
        self.assertNotEqual(t1, self.nb.feed_topic("AA:BB:CC:DD:EE:FF", bytes(range(2, 34))))
        with self.assertRaises(ValueError):
            self.nb.feed_topic("AA:BB:CC:DD:EE:FF", bytes(32))

    def test_feed_aes_gcm_roundtrip_and_aad_binding(self):
        secret = os.urandom(32)
        topic = self.nb.feed_topic("11:22:33:44:55:66", secret)
        plain = json.dumps({"linked": True, "events": []}).encode("utf-8")
        ct = self.nb.encrypt_feed_payload(secret, topic, plain)
        self.assertEqual(self.nb.decrypt_feed_payload(secret, topic, ct), plain)
        with self.assertRaises(Exception):
            self.nb.decrypt_feed_payload(secret, topic + "-wrong", ct)

    def test_verify_signed_cmd(self):
        secret = os.urandom(32)
        ts = int(time.time())
        sig = hmac.new(secret, f"calendar_disconnect:{ts}".encode("utf-8"), hashlib.sha256).hexdigest()
        envelope = json.dumps({"cmd": "calendar_disconnect", "ts": ts, "sig": sig})
        self.assertEqual(self.nb.verify_signed_cmd(secret, envelope), "calendar_disconnect")
        self.assertIsNone(self.nb.verify_signed_cmd(secret, "calendar_disconnect"))
        stale = json.dumps({"cmd": "calendar_disconnect", "ts": ts - 300, "sig": sig})
        self.assertIsNone(self.nb.verify_signed_cmd(secret, stale))


if __name__ == "__main__":
    unittest.main()
