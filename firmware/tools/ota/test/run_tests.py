"""Runs the board's update-verification code (noctis_ota_verify.c) on this PC against what publish.py produces.

  MBEDTLS=/path/to/mbedtls  python tools/ota/test/run_tests.py

MBEDTLS is an Mbed TLS source tree that has been built (build dir `b/`, headers in `include/`): it needs PSA crypto
(Mbed TLS 3.6 or newer, the same API as the board's ESP-IDF). Needs the C library cJSON (libcjson-dev) and `cryptography`.
Nothing here touches a real board.
"""
import base64, copy, hashlib, json, os, struct, subprocess, sys, tempfile
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import noctis_ota as o

HERE = Path(__file__).resolve().parent
BOARD = HERE.parents[2] / "ai" / "noctis-overlay" / "board"
MBED = Path(os.environ.get("MBEDTLS", "/tmp/mbed36/mbedtls-3.6.5"))
fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    fails += not ok
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"   got {got!r}, wanted {want!r}"))


def fake_image(version="1.2.0", project="xiaozhi", size=5000, chip=9):
    d = bytearray(os.urandom(size))
    d[0] = 0xE9
    struct.pack_into("<H", d, 12, chip)
    struct.pack_into("<I", d, 32, 0xABCD5432)
    d[48:80] = version.encode().ljust(32, b"\0")
    d[80:112] = project.encode().ljust(32, b"\0")
    return bytes(d)


def main():
    tmp = Path(tempfile.mkdtemp())
    exe = tmp / "verify_cli"
    cc = ["gcc", "-O1", "-Wall", "-Werror", f"-I{BOARD}", f"-I{MBED}/include", f"-I{MBED}/tf-psa-crypto/include" if (MBED / "tf-psa-crypto").exists() else "-DNONE",
          str(HERE / "verify_cli.c"), str(BOARD / "noctis_ota_verify.c"), f"-L{MBED}/b/library", "-lmbedcrypto", "-lcjson"]
    subprocess.run(cc + ["-o", str(exe)], check=True)
    run = lambda *a: subprocess.run([str(exe), *map(str, a)], capture_output=True, text=True).stdout.strip()

    key = ec.generate_private_key(ec.SECP256R1())
    other = ec.generate_private_key(ec.SECP256R1())
    pub = tmp / "pub.bin"; pub.write_bytes(o.public_bytes(key))
    zero = tmp / "zero.bin"; zero.write_bytes(b"\x04" + bytes(64))
    wrong = tmp / "wrong.bin"; wrong.write_bytes(o.public_bytes(other))

    img = fake_image()
    info_path = tmp / "a.bin"; info_path.write_bytes(img)
    info = o.read_image(info_path)
    check("read_image reads version", info["version"], "1.2.0")
    m = {"format": 1, "board": o.BOARD, "channel": "stable", "version": "1.2.0", "min_version": "1.0.0",
         "notes": "Smoother sunrise.", "url": "https://www.offhours.tech/ota/noctis-1.2.0.bin", "size": info["size"],
         "sha256": info["sha256"]}
    m["signature"] = o.sign(key, m); m["rollout"] = 100; m["pause"] = False

    def manifest(mm, pk=pub):
        p = tmp / "m.json"; p.write_text(json.dumps(mm)); return run("manifest", p, pk)

    check("good manifest verifies", manifest(m), "OK")
    check("unsigned fields (url, rollout, pause) don't break it", manifest({**m, "url": "https://example.com/x.bin", "rollout": 5, "pause": True}), "OK")
    for field, value in [("version", "9.9.9"), ("sha256", "0" * 64), ("size", m["size"] + 1), ("notes", "Free money"),
                         ("channel", "beta"), ("board", "other-board"), ("min_version", "0")]:
        check(f"changing {field} is caught", manifest({**m, field: value}), "SIGNATURE")
    check("signature from another key is refused", manifest(m, wrong), "SIGNATURE")
    check("placeholder key refuses everything", manifest(m, zero), "NO_KEY")
    flipped = bytearray(base64.b64decode(m["signature"])); flipped[10] ^= 1
    check("one flipped signature bit is caught", manifest({**m, "signature": base64.b64encode(flipped).decode()}), "SIGNATURE")
    check("http url refused", manifest({**m, "url": "http://offhours.tech/ota/x.bin"}), "FIELD")
    check("huge size refused", manifest({**m, "size": 0x400000}), "FIELD")
    check("bad hash refused", manifest({**m, "sha256": "ZZ" * 32}), "FIELD")
    check("newline in notes refused", manifest({**m, "notes": "a\nb"}), "FIELD")
    check("wrong format refused", manifest({**m, "format": 2}), "FIELD")
    check("missing signature refused", manifest({k: v for k, v in m.items() if k != "signature"}), "PARSE")
    (tmp / "m.json").write_text("{not json"); check("garbage refused", run("manifest", tmp / "m.json", pub), "PARSE")

    for a, b, want in [("1.2.0", "1.10.0", "-1"), ("2.0", "1.9.9", "1"), ("1.2", "1.2.0", "0"), ("1.2.0", "1.2.1", "-1"),
                       ("1.x", "1.0", "BAD"), ("", "1.0", "BAD"), ("1.2.3.4.5", "1", "BAD"), ("1.-2", "1", "BAD")]:
        check(f"version {a!r} vs {b!r}", run("cmp", a, b), want)

    b1, b2 = run("bucket", "aa:bb:cc:dd:ee:01"), run("bucket", "aa:bb:cc:dd:ee:01")
    check("bucket is stable and 0..99", (b1 == b2, 0 <= int(b1) <= 99), (True, True))
    spread = {int(run("bucket", f"aa:bb:cc:dd:ee:{i:02x}")) // 25 for i in range(40)}
    check("buckets spread over the range", len(spread) >= 3, True)

    check("streamed hash matches", run("hash", info_path, info["sha256"]), "MATCH")
    check("streamed hash catches a changed byte", run("hash", info_path, hashlib.sha256(img[:-1] + b"x").hexdigest()), "DIFFERENT")

    for name, kw, fragment in [("wrong chip", {"chip": 5}, "chip id"), ("too big", {"size": o.MAX_IMAGE + 1}, "update slot")]:
        p = tmp / "b.bin"; p.write_bytes(fake_image(**kw))
        try: o.read_image(p); got = ""
        except ValueError as e: got = str(e)
        check(f"publish refuses {name} image", fragment in got, True)
    p = tmp / "c.bin"; p.write_bytes(b"MZ" + bytes(500))
    try: o.read_image(p); got = False
    except ValueError: got = True
    check("publish refuses a non-image", got, True)

    print(f"\n{'ALL PASSED' if not fails else str(fails) + ' FAILED'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
