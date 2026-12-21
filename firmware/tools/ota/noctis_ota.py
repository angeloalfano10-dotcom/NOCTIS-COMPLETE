"""Shared bits of the NOCTIS update tools: the signed text, key files and the app image header.

The text that gets signed must match noctis_ota_message() in ai/noctis-overlay/board/noctis_ota_verify.c exactly.
"""
import base64
import hashlib
import json
import os
import re
import struct
from pathlib import Path

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature, encode_dss_signature

FORMAT = 1
BOARD = "noctis-esp32s3"
MAX_IMAGE = 0x3F0000          # app slot size in partitions/v2/16m.csv
KEY_DIR = Path(os.environ.get("NOCTIS_OTA_HOME", Path.home() / ".noctis-ota"))
PRIVATE_KEY = KEY_DIR / "signing-key.pem"
REPO = Path(__file__).resolve().parents[2]
KEY_HEADER = REPO / "ai" / "noctis-overlay" / "board" / "noctis_ota_key.h"
ESP32S3_CHIP_ID = 9


def message(m: dict) -> bytes:
    """The exact bytes that are signed (includes url, rollout, and pause)."""
    pause_int = 1 if m.get("pause") else 0
    rollout = int(m.get("rollout", 100))
    url = m.get("url", "")
    return (f"NOCTIS-OTA-{FORMAT}\n{m['board']}\n{m['channel']}\n{m['version']}\n{m['min_version']}\n"
            f"{m['size']}\n{m['sha256']}\n{m['notes']}\n{url}\n{rollout}\n{pause_int}\n").encode()


def sign(private_key, m: dict) -> str:
    der = private_key.sign(message(m), ec.ECDSA(hashes.SHA256()))
    r, s = decode_dss_signature(der)
    return base64.b64encode(r.to_bytes(32, "big") + s.to_bytes(32, "big")).decode()


def verify_signature(public: bytes, m: dict) -> bool:
    """Check the P-256 manifest signature independently using only the board's public key."""
    try:
        raw = base64.b64decode(m["signature"], validate=True)
        if len(raw) != 64:
            return False
        sig = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
        key = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), public)
        key.verify(sig, message(m), ec.ECDSA(hashes.SHA256()))
        return True
    except (InvalidSignature, KeyError, TypeError, ValueError):
        return False


def load_private_key(path: Path = PRIVATE_KEY, password: bytes | None = None):
    raw = path.read_bytes()
    pw = password
    if pw is None and os.environ.get("NOCTIS_OTA_KEY_PASSPHRASE"):
        pw = os.environ["NOCTIS_OTA_KEY_PASSPHRASE"].encode("utf-8")
    try:
        return serialization.load_pem_private_key(raw, password=pw)
    except TypeError:
        import getpass
        entered = getpass.getpass(f"Passphrase for {path}: ").encode("utf-8")
        return serialization.load_pem_private_key(raw, password=entered)


def public_bytes(private_key) -> bytes:
    return private_key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)


def key_header_text(pub: bytes) -> str:
    rows = [", ".join(f"0x{b:02x}" for b in pub[i:i + 13]) for i in range(0, len(pub), 13)]
    body = ",\n    ".join(rows)
    return ("// The public half of the NOCTIS update signing key (65 bytes: 0x04, X, Y).\n"
            "// All zeros = no key yet: the board then refuses every update. Made by tools/ota/make_keys.py.\n"
            "// The PRIVATE half never goes in the repo (it stays in ~/.noctis-ota/).\n"
            "#pragma once\n"
            f"static const unsigned char NOCTIS_OTA_PUBLIC_KEY[65] = {{\n    {body}\n}};\n")


def header_public_key(path: Path = KEY_HEADER) -> bytes:
    body = re.search(r"NOCTIS_OTA_PUBLIC_KEY\[65\]\s*=\s*\{(.*?)\}", path.read_text(), re.S).group(1)
    return bytes(int(n, 16) for n in re.findall(r"0x([0-9a-fA-F]{2})", body)).ljust(65, b"\0")


def read_image(path: Path) -> dict:
    """Checks that a file is a NOCTIS app image and reads its version and name. Raises ValueError otherwise."""
    return inspect_image(path.read_bytes())


def inspect_image(data: bytes) -> dict:
    """Inspect the exact bytes that will be staged, without rereading a mutable build file."""
    if len(data) < 288 or data[0] != 0xE9:
        raise ValueError("not an ESP32 app image (this must be the app file, e.g. build/xiaozhi.bin, not the merged flash file)")
    chip = struct.unpack_from("<H", data, 12)[0]
    if chip != ESP32S3_CHIP_ID:
        raise ValueError(f"image is for chip id {chip}, not the ESP32-S3")
    magic, = struct.unpack_from("<I", data, 32)
    if magic != 0xABCD5432:
        raise ValueError("image has no app description (wrong file?)")
    version = data[48:80].split(b"\0")[0].decode("ascii", "replace")
    name = data[80:112].split(b"\0")[0].decode("ascii", "replace")
    if len(data) > MAX_IMAGE:
        raise ValueError(f"image is {len(data)} bytes, the update slot holds {MAX_IMAGE}")
    return {"version": version, "project": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def manifest_json(m: dict) -> str:
    return json.dumps(m, indent=2, ensure_ascii=True) + "\n"
