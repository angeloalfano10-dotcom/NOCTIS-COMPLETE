"""Turns a built NOCTIS app image into a signed update that boards can find.

  python tools/ota/publish.py --bin ai/xiaozhi-esp32/build/xiaozhi.bin --site ../offhours-website \
      --notes "Smoother sunrise. Fixes the Wi-Fi list."

What it does: checks the file really is a NOCTIS app image, reads its version from inside the image, signs the
release with ~/.noctis-ota/signing-key.pem, and writes
    <site>/public/ota/noctis-<version>.bin     the image
    <site>/public/ota/noctis.json              the signed announcement ("manifest") boards look at
It keeps the last 3 images and deletes older ones. It does NOT push: look at `git status` in the site folder, commit and
push (Vercel then serves it at https://www.offhours.tech/ota/).

Other options
  --rollout 10        only 10 % of boards take it for now (raise it later by running the script again)
  --pause             boards stop taking updates (the signed announcement stays, only the flag changes)
  --min-version 1.2.0 boards older than this must be updated by cable first
  --channel stable    (the default; boards only follow "stable")
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

import noctis_ota as o

KEEP = 3
PROJECT = "xiaozhi"   # esp_app_desc project_name of the NOCTIS build (Xiaozhi's CMake project name)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bin", required=True, type=Path, help="the app image: build/xiaozhi.bin (not the merged flash file)")
    ap.add_argument("--site", required=True, type=Path, help="checkout of the website repo (offhours-website)")
    ap.add_argument("--notes", default="", help="one line for the owner, up to 120 characters")
    ap.add_argument("--channel", default="stable")
    ap.add_argument("--min-version", default="0")
    ap.add_argument("--rollout", type=int, default=100)
    ap.add_argument("--pause", action="store_true")
    ap.add_argument("--base-url", default="https://www.offhours.tech/ota")
    ap.add_argument("--key", type=Path, default=o.PRIVATE_KEY)
    a = ap.parse_args()

    if not a.key.exists():
        print(f"No signing key at {a.key}. Run  python tools/ota/make_keys.py  first (once).")
        return 1
    if o.header_public_key()[1:] == bytes(64):
        print("noctis_ota_key.h still holds the empty placeholder key. Run make_keys.py and rebuild the firmware first.")
        return 1
    key = o.load_private_key(a.key)
    if o.public_bytes(key) != o.header_public_key():
        print("The signing key doesn't match noctis_ota_key.h: boards built from this repo would reject this update.")
        return 1
    try:
        img = o.read_image(a.bin)
    except ValueError as e:
        print("Can't use that file:", e)
        return 1
    if img["project"] != PROJECT:
        print(f"Image says it is project '{img['project']}', expected '{PROJECT}'. Wrong build?")
        return 1
    if not re.fullmatch(r"\d+(\.\d+){0,3}", img["version"]):
        print(f"Image version '{img['version']}' isn't numbers and dots (like 1.2.0). Fix PROJECT_VER / VERSION and rebuild.")
        return 1
    notes = " ".join(a.notes.split())
    if len(notes) > 120 or not notes.isascii():
        print("Notes: plain English letters only, up to 120 characters, one line.")
        return 1

    name = f"noctis-{img['version']}.bin"
    m = {"format": o.FORMAT, "board": o.BOARD, "channel": a.channel, "version": img["version"],
         "min_version": a.min_version, "notes": notes, "url": f"{a.base_url.rstrip('/')}/{name}",
         "size": img["size"], "sha256": img["sha256"]}
    m["signature"] = o.sign(key, m)
    m["rollout"] = max(0, min(100, a.rollout))
    m["pause"] = bool(a.pause)

    out = a.site / "public" / "ota"
    out.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(a.bin, out / name)
    (out / "noctis.json").write_text(o.manifest_json(m))

    def key_of(p: Path):
        return tuple(int(x) for x in re.findall(r"\d+", p.stem))
    old = sorted(out.glob("noctis-*.bin"), key=key_of)
    for p in old[:-KEEP]:
        p.unlink()
    print(f"Signed NOCTIS {img['version']} ({img['size']} bytes) -> {out}")
    print("Next: cd", a.site, "&& git add public/ota && git commit -m 'NOCTIS", img["version"] + "' && git push")
    return 0


if __name__ == "__main__":
    sys.exit(main())
