"""Stage and verify a signed NOCTIS release. This command never pushes or deploys.

  python tools/ota/publish.py --rehearse
  python tools/ota/publish.py --rehearse --bin ai/xiaozhi-esp32/build/xiaozhi.bin
  python tools/ota/publish.py --bin ai/xiaozhi-esp32/build/xiaozhi.bin --site ../offhours-website \
      --notes "Smoother sunrise." --rollout 10
  python tools/ota/publish.py --verify ../offhours-website/public/ota
"""
import argparse
import json
import re
import struct
import sys
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit

from cryptography.hazmat.primitives.asymmetric import ec

import noctis_ota as o

KEEP = 3
BASE_URL = "https://www.offhours.tech/ota"
REHEARSAL_URL = "https://noctis-rehearsal.invalid/ota"
PROJECT = "xiaozhi"  # esp_app_desc project_name


def version_tuple(version: str) -> tuple:
    # Same limits as the board verifier, including the 16-byte NUL-terminated manifest field.
    if not isinstance(version, str) or len(version) > 15 or not re.fullmatch(r"[0-9]{1,5}(\.[0-9]{1,5}){0,3}", version):
        raise ValueError(f"Invalid firmware version: {version!r}. Use numbers and dots, e.g. 1.2.0.")
    parts = tuple(map(int, version.split(".")))
    if any(part > 65535 for part in parts):
        raise ValueError(f"Firmware version {version!r} contains a number above 65535.")
    return parts + (0,) * (4 - len(parts))


def image_name(version: str) -> str:
    version_tuple(version)
    return f"noctis-{version}.bin"


def validate_fields(m: dict):
    # Catch manifest errors before offering an update a board cannot even parse.
    if m.get("format") != o.FORMAT or m.get("board") != o.BOARD:
        raise ValueError("Not a NOCTIS OTA manifest.")
    if version_tuple(m["min_version"]) >= version_tuple(m["version"]):
        raise ValueError("The minimum eligible version must be older than the release.")
    if not re.fullmatch(r"[a-zA-Z0-9]{1,11}", m["channel"]):
        raise ValueError("Channel must be 1–11 ASCII letters or digits (boards use stable).")
    notes = m["notes"]
    if len(notes) > 120 or not all(0x20 <= ord(c) < 0x7f for c in notes):
        raise ValueError("Use at most 120 printable ASCII characters in the release notes.")
    url = m["url"]
    parsed = urlsplit(url)
    if (len(url) > 191 or not all(0x21 <= ord(c) < 0x7f for c in url)
            or not url.startswith("https://") or not parsed.hostname or parsed.username is not None
            or "?" in url or "#" in url or parsed.path.rsplit("/", 1)[-1] != image_name(m["version"])):
        raise ValueError("Release URL must be HTTPS and end with the versioned image name, without a query or fragment.")
    if type(m["rollout"]) is not int or not 0 <= m["rollout"] <= 100 or type(m["pause"]) is not bool:
        raise ValueError("Rollout must be a percentage from 0 to 100, and pause must be a boolean.")


def manifest(data: bytes, key, args, base_url: str) -> dict:
    img = o.inspect_image(data)
    if img["project"] != PROJECT:
        raise ValueError(f"Image says it is project '{img['project']}', expected '{PROJECT}'. Wrong build?")
    m = {
        "format": o.FORMAT, "board": o.BOARD, "channel": args.channel, "version": img["version"],
        "min_version": args.min_version, "notes": " ".join(args.notes.split()),
        "url": f"{base_url.rstrip('/')}/{image_name(img['version'])}", "size": img["size"], "sha256": img["sha256"],
        "rollout": args.rollout, "pause": args.pause,
    }
    validate_fields(m)
    m["signature"] = o.sign(key, m)
    return m


def verify(folder: Path, pub: bytes) -> dict:
    raw = (folder / "noctis.json").read_bytes()
    if len(raw) > 4096:
        raise ValueError("Manifest exceeds the board's 4096-byte limit.")
    m = json.loads(raw)
    if not isinstance(m, dict):
        raise ValueError("Manifest is not a JSON object.")
    validate_fields(m)
    if not o.verify_signature(pub, m):
        raise ValueError("Manifest signature does not match the NOCTIS public key.")
    img = o.read_image(folder / image_name(m["version"]))
    if (img["project"], img["version"], img["size"], img["sha256"]) != (PROJECT, m["version"], m["size"], m["sha256"]):
        raise ValueError("Image does not match the signed announcement (project, version, size or SHA-256).")
    return m


@contextmanager
def publish_lock(folder: Path):
    lock = folder / ".noctis-publish.lock"
    try:
        lock.mkdir()
    except FileExistsError:
        raise ValueError("Another publish is running. If it stopped, check the folder before removing the empty publish lock.") from None
    try:
        yield
    finally:
        lock.rmdir()


def stage(folder: Path, data: bytes, m: dict, pub: bytes):
    folder.mkdir(parents=True, exist_ok=True)
    with publish_lock(folder):
        name = image_name(m["version"])
        image = folder / name
        announced = folder / "noctis.json"
        if announced.exists():
            previous = verify(folder, pub)
            new_ver, old_ver = version_tuple(m["version"]), version_tuple(previous["version"])
            if new_ver < old_ver:
                raise ValueError("Cannot announce an older release. For a rollback, rebuild the known-good code with a higher version.")
            if new_ver == old_ver and (m["version"], m["sha256"]) != (previous["version"], previous["sha256"]):
                raise ValueError("This release version already identifies a different image. Bump VERSION and rebuild.")
        if image.exists() and image.read_bytes() != data:
            raise ValueError(f"{name} already exists with different contents. Bump VERSION and rebuild.")

        # Verify the exact files before changing the announcement. The old image stays readable until
        # the manifest points to the new one, and a failed copy/write cannot expose a half-written file.
        with TemporaryDirectory(dir=folder, prefix=".noctis-stage-") as tmp:
            pending = Path(tmp)
            (pending / name).write_bytes(data)
            (pending / "noctis.json").write_text(o.manifest_json(m), encoding="utf-8")
            verify(pending, pub)
            if not image.exists():
                (pending / name).replace(image)
            (pending / "noctis.json").replace(announced)

        # Preserve the announced image and the two most recent older releases. Leave unrelated files alone.
        old = []
        for candidate in folder.glob("noctis-*.bin"):
            try:
                v = version_tuple(candidate.stem.removeprefix("noctis-"))
            except ValueError:
                continue
            if v < version_tuple(m["version"]):
                old.append((v, candidate))
        for _, candidate in sorted(old, reverse=True)[KEEP - 1:]:
            try:
                candidate.unlink()
            except OSError as exc:
                print(f"Warning: release is staged, but couldn't remove old image {candidate.name}: {exc}", file=sys.stderr)


def synthetic_image() -> bytes:
    # Valid app metadata for the publisher, not real executable firmware; never staged outside rehearsal.
    data = bytearray(4096)
    data[0] = 0xE9
    struct.pack_into("<H", data, 12, o.ESP32S3_CHIP_ID)
    struct.pack_into("<I", data, 32, 0xABCD5432)
    data[48:53] = b"1.2.3"
    data[80:80 + len(PROJECT)] = PROJECT.encode()
    return bytes(data)


def describe(m: dict) -> str:
    rollout = f"paused (canary at {m['rollout']}% when resumed)" if m["pause"] else f"{m['rollout']}% rollout"
    return f"NOCTIS {m['version']} ({m['size']:,} bytes), {m['channel']}, {rollout}."


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--site", type=Path, help="stage into offhours-website/public/ota; does not push")
    mode.add_argument("--rehearse", action="store_true", help="exercise publish and verify locally, without any real key")
    mode.add_argument("--verify", type=Path, help="read-only: verify a packaged release against the board key")
    ap.add_argument("--bin", type=Path, help="app image: build/xiaozhi.bin (not the merged flash file)")
    ap.add_argument("--notes", default="", help="one line for the owner, up to 120 ASCII characters")
    ap.add_argument("--channel", default="stable")
    ap.add_argument("--min-version", default="0")
    ap.add_argument("--rollout", type=int, default=10, help="percentage of devices eligible now (default: 10)")
    ap.add_argument("--pause", action="store_true")
    ap.add_argument("--base-url", default=None)
    ap.add_argument("--key", type=Path, default=None)
    a = ap.parse_args()

    if (a.rehearse or a.verify is not None) and (a.key is not None or a.base_url is not None):
        ap.error("--key and --base-url are only for staging a real release with --site.")
    if a.site is not None and a.bin is None:
        ap.error("--site requires --bin.")
    if a.verify is not None and a.bin is not None:
        ap.error("--verify reads the image already in that release folder.")
    try:
        if a.rehearse:
            data = a.bin.read_bytes() if a.bin else synthetic_image()
            key = ec.generate_private_key(ec.SECP256R1())
            public = o.public_bytes(key)
            m = manifest(data, key, a, REHEARSAL_URL)
            with TemporaryDirectory(prefix="noctis-ota-rehearsal-") as tmp:
                out = Path(tmp)
                stage(out, data, m, public)
                verified = verify(out, public)
            print("Rehearsal passed: " + describe(verified))
            print("Used an ephemeral key and temporary files. No site, production key or device was touched.")
            return 0

        public = o.header_public_key()
        if len(public) != 65 or public[0] != 4 or not any(public[1:]):
            raise ValueError("There is no update public key in this checkout. Use an enrolled build or run --rehearse.")
        if a.verify is not None:
            print("Verified " + describe(verify(a.verify, public)))
            return 0

        key_path = a.key or o.PRIVATE_KEY
        if not key_path.is_file():
            raise ValueError("No NOCTIS signing key found. Use the existing signing PC or run --rehearse.")
        key = o.load_private_key(key_path)
        if not isinstance(key, ec.EllipticCurvePrivateKey) or not isinstance(key.curve, ec.SECP256R1) or o.public_bytes(key) != public:
            raise ValueError("The signing key does not match the NOCTIS public key. Do not replace an enrolled key.")
        if not a.site.is_dir():
            raise ValueError("--site must be the existing offhours-website checkout.")
        data = a.bin.read_bytes()
        m = manifest(data, key, a, a.base_url or BASE_URL)
        out = a.site / "public" / "ota"
        stage(out, data, m, public)
        print("Staged and verified " + describe(m))
        print(f"Review the files under {out} before committing. Nothing was pushed.")
        return 0
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        print(f"Cannot prepare OTA release: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
