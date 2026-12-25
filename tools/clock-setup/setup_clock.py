#!/usr/bin/env python3
"""Set up one new NOCTIS clock from the computer: software, its own sync key, and the cloud entries.

See README.md next to this file. Keys live in ~/.noctis-fleet (never in the repo) and are never printed.
"""
import argparse
import getpass
import json
import os
import re
import secrets
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

FLEET_MARKER = b"NOCTIS-FLEET-S3-4B-NVS-V1"
SECRET_LIMIT = 5120                       # one Cloudflare secret
BOARD_SECRETS = ("BOARDS_JSON", "BOARDS_JSON_2", "BOARDS_JSON_3")
NAME_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,30}")


class Stop(Exception):
    pass


# ---------------------------------------------------------------- the private list of clocks
def data_dir(arg):
    path = Path(arg or os.environ.get("NOCTIS_FLEET_DIR") or Path.home() / ".noctis-fleet").resolve()
    for parent in (path, *path.parents):
        if (parent / ".git").exists():
            raise Stop(f"{path} is inside a git folder. The clock keys must stay outside any repository.")
    return path


def write_private(path, text):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_name(path.name + ".tmp")
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)


def load(folder):
    path = folder / "registry.json"
    if not path.exists():
        raise Stop("No clock list yet. Run `init` first (README.md, step 0).")
    return json.loads(path.read_text(encoding="utf-8"))


def save(folder, reg):
    write_private(folder / "registry.json", json.dumps(reg, indent=2))


def read_list(path, what):
    rows = json.loads(Path(path).read_text(encoding="utf-8-sig"))
    if not isinstance(rows, list) or not all(isinstance(r, dict) and r.get("name") for r in rows):
        raise Stop(f"{what} must be a JSON list of entries that each have a name.")
    return rows


def plain_mac(mac):
    return re.sub(r"[^0-9a-f]", "", str(mac).lower())


def cmd_init(folder, a):
    if (folder / "registry.json").exists():
        raise Stop(f"There is already a clock list in {folder}. It holds the keys, so it is not overwritten.")
    boards = [r for path in a.boards for r in read_list(path, path)]
    fleet = read_list(a.fleet, a.fleet) if a.fleet else []
    names = [b["name"] for b in boards]
    if not boards or len(names) != len(set(names)):
        raise Stop("The existing board list is empty or has the same name twice.")
    if len(boards) > 1 and not a.fleet and not a.no_fleet_yet:
        raise Stop("There is more than one clock already. Give --fleet with the current NOCTIS_FLEET list, "
                   "or --no-fleet-yet if the cloud has never had that secret.")
    unknown = [f["name"] for f in fleet if f["name"] not in names]
    if unknown:
        raise Stop(f"In the fleet list but not in the board list: {', '.join(unknown)}")
    save(folder, {"boards": boards, "fleet": fleet, "clocks": {}})
    print(f"Clock list made in {folder} with {len(boards)} existing clock(s). Back this folder up privately.")


# ---------------------------------------------------------------- the software image and the key
def nvs_area(image):
    """(offset, size) of the settings area, read from the partition table inside the image itself."""
    if len(image) < 0x9000 or image[0] != 0xE9 or image[0x8000:0x8002] != b"\xaa\x50":
        raise Stop("That is not a full NOCTIS image. Use build/merged-binary.bin (`idf.py merge-bin`), "
                   "not the app-only xiaozhi.bin.")
    for pos in range(0x8000, 0x9000, 32):
        magic, kind, sub, offset, size = struct.unpack_from("<2sBBII", image, pos)
        if magic != b"\xaa\x50":
            break
        if kind == 1 and sub == 2 and image[pos + 12:pos + 28].rstrip(b"\0") == b"nvs":
            return offset, size
    raise Stop("The image has no 'nvs' area in its partition table.")


def check_image(image):
    offset, size = nvs_area(image)
    if FLEET_MARKER not in image:
        raise Stop("This image is not the NOCTIS fleet build (the fleet marker is missing).")
    if len(image) < offset + size or image[offset:offset + size].strip(b"\xff"):
        raise Stop("The settings area in this image is not blank, so it may carry another clock's data. Build a clean one.")
    return offset, size


def make_nvs(route, key_hex, size, workdir):
    csv, out = workdir / "nvs.csv", workdir / "nvs.bin"
    write_private(csv, "key,type,encoding,value\n"
                       "sleepos,namespace,,\n"
                       f"sync_route,data,string,{route}\n"
                       f"sync_secret,data,hex2bin,{key_hex}\n")
    done = subprocess.run([sys.executable, "-m", "esp_idf_nvs_partition_gen", "generate", str(csv), str(out), hex(size)],
                          capture_output=True, text=True, cwd=workdir)
    if done.returncode or not out.exists():
        raise Stop("Could not build the settings area. Run: pip install -r tools/clock-setup/requirements.txt\n"
                   + done.stderr.strip()[-600:])
    return out.read_bytes()


def esptool(port, *args, stay=False):
    cmd = [sys.executable, "-m", "esptool", "--chip", "esp32s3", "-p", port, "-b", "460800"]
    if stay:
        cmd += ["--after", "no-reset"]        # keep the clock from starting (and writing) between steps
    done = subprocess.run(cmd + list(args), capture_output=True, text=True)
    if done.returncode:
        raise Stop("esptool failed. Is the cable in and the port right?\n" + (done.stdout + done.stderr).strip()[-800:])
    return done.stdout


def read_mac(port):
    found = re.search(r"MAC:\s*((?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2})\b", esptool(port, "read-mac", stay=True))
    if not found:
        raise Stop("Could not read the clock's MAC address.")
    return found.group(1).lower()


def check_name(reg, name, mac):
    if not NAME_RE.fullmatch(name):
        raise Stop("Use a short name of small letters, digits and dashes, like noctis-02.")
    clock = reg["clocks"].get(name)
    if clock and clock["mac"] != mac:
        raise Stop(f"{name} is already a different clock. Pick another name.")
    if not clock and any(name == b["name"] or f"noctis-{name}" == b.get("user_id") for b in reg["boards"]):
        raise Stop(f"{name} is already used by an existing clock. Pick another name.")
    for other, c in reg["clocks"].items():
        if other != name and c["mac"] == mac:
            raise Stop(f"This clock is already set up as {other}. Use that name.")
    if any(plain_mac(b.get("mac", "")) == plain_mac(mac) and b["name"] != name for b in reg["boards"]):
        raise Stop("This clock is already in the cloud list under another name.")


def cmd_flash(folder, a):
    reg = load(folder)
    image = Path(a.image).read_bytes()
    offset, size = check_image(image)
    mac = read_mac(a.port)
    check_name(reg, a.name, mac)
    with tempfile.TemporaryDirectory() as tmp:      # holds the key for a moment; removed even if something fails
        tmp = Path(tmp)
        seen = tmp / "seen.bin"
        esptool(a.port, "read-flash", hex(offset), hex(size), str(seen), stay=True)
        if b"sleepos\0" in seen.read_bytes() and not a.wipe:
            raise Stop("This clock already has NOCTIS settings on it. Nothing was changed.\n"
                       "--wipe erases its alarms, Wi-Fi and voice activation. Use it only if that is what you want.")
        clock = reg["clocks"].get(a.name) or {"mac": mac, "route": "nx-" + secrets.token_hex(16),
                                              "key": secrets.token_hex(32)}
        nvs = make_nvs(clock["route"], clock["key"], size, tmp)
        if a.dry_run:
            print(f"Dry run: {a.name} ({mac}) is ready to be written. Nothing was changed.")
            return
        clock["written"] = False
        reg["clocks"][a.name] = clock
        save(folder, reg)                          # keep the key before it goes onto the clock
        combined = tmp / "clock.bin"
        with os.fdopen(os.open(combined, os.O_WRONLY | os.O_CREAT, 0o600), "wb") as f:
            f.write(image[:offset] + nvs + image[offset + size:])
        print(f"Writing {a.name} ({mac}). Keep the cable in ...")
        esptool(a.port, "write-flash", "0x0", str(combined))
    clock["written"] = True
    save(folder, reg)
    print(f"Done: {a.name} has its software and its own key.\n"
          "Next (README.md): join Wi-Fi, read the code under Board test > About, make its assistant, then `assistant`.")


# ---------------------------------------------------------------- the cloud entries
def cmd_assistant(folder, a):
    reg = load(folder)
    clock = reg["clocks"].get(a.name)
    if not clock or not clock.get("written"):
        raise Stop(f"{a.name} has not been written yet. Run `flash` first.")
    if a.endpoint_file:
        endpoint = Path(a.endpoint_file).read_text(encoding="utf-8-sig").strip()
    else:
        endpoint = getpass.getpass("Paste the MCP endpoint (hidden): ").strip()
    if not re.fullmatch(r"wss://\S+", endpoint) or "PASTE_" in endpoint:
        raise Stop("The MCP endpoint must start with wss:// (Extensions tab of the clock's agent).")
    others = [c for n, c in reg["clocks"].items() if n != a.name] + reg["boards"]
    if any(c.get("agent_id") == a.agent_id or c.get("mcp_endpoint") == endpoint for c in others):
        raise Stop("Another clock already uses that assistant. Each clock needs its own.")
    clock.update(agent_id=a.agent_id, mcp_endpoint=endpoint, timezone=a.timezone)
    save(folder, reg)
    print(f"Saved the assistant for {a.name}. Next: `cloud`.")


def compact(rows):
    return json.dumps(rows, separators=(",", ":"))


def cloud_lists(reg):
    boards, fleet, waiting = list(reg["boards"]), list(reg["fleet"]), []
    for name, c in reg["clocks"].items():
        if not c.get("written") or not c.get("agent_id"):
            waiting.append(name)
            continue
        boards.append({"name": name, "user_id": f"noctis-{name}", "agent_id": c["agent_id"],
                       "mcp_endpoint": c["mcp_endpoint"], "mac": c["mac"], "timezone": c["timezone"]})
        fleet.append({"name": name, "topic": c["route"], "key": c["key"]})
    chunks = [[]]
    for b in boards:                               # order is kept: the first board is the cloud's default
        if len(compact(chunks[-1] + [b]).encode()) > SECRET_LIMIT:
            chunks.append([])
        chunks[-1].append(b)
    if len(chunks) > len(BOARD_SECRETS) or len(compact(fleet).encode()) > SECRET_LIMIT:
        raise Stop("Too many clocks for the cloud's secrets (5 KB each). The cloud code needs another slot first.")
    chunks += [[]] * (len(BOARD_SECRETS) - len(chunks))      # empty ones too, so no old entry stays behind
    return dict(zip(BOARD_SECRETS, chunks)) | {"NOCTIS_FLEET": fleet}, waiting


def cmd_cloud(folder, a):
    lists, waiting = cloud_lists(load(folder))
    out = folder / "cloud"
    for name, rows in lists.items():
        write_private(out / f"{name}.json", compact(rows))
    print(f"Wrote {len(lists)} secret files to {out} (they hold keys: never send or commit them).")
    if waiting:
        print("Left out until they are written and have an assistant: " + ", ".join(waiting))
    print("Board names that will be live: " + ", ".join(b["name"] for n in BOARD_SECRETS for b in lists[n]))
    print("Uploading REPLACES what the cloud has. Read README.md step 4 first. Then, from the cloud folder:")
    for name in lists:
        print(f'  PowerShell: Get-Content -Raw "{out / (name + ".json")}" | npx wrangler secret put {name}')


def cmd_list(folder, a):
    reg = load(folder)
    for b in reg["boards"]:
        print(f"{b['name']:<20} existing")
    for name, c in reg["clocks"].items():
        state = "ready for cloud" if c.get("agent_id") and c.get("written") else \
                "needs assistant" if c.get("written") else "write did not finish: run flash again with --wipe"
        print(f"{name:<20} {c['mac']}  {state}")


def main(argv=None):
    p = argparse.ArgumentParser(description="Set up a NOCTIS clock (see README.md).")
    p.add_argument("--data", help="private folder for the clock list (default ~/.noctis-fleet)")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("init", help="once: take over the clocks that already exist")
    s.add_argument("--boards", action="append", required=True, help="current boards.json (repeat for BOARDS_JSON_2, _3)")
    s.add_argument("--fleet", help="current NOCTIS_FLEET list")
    s.add_argument("--no-fleet-yet", action="store_true")
    s = sub.add_parser("flash", help="write software and a new key onto one clock")
    s.add_argument("--port", required=True)
    s.add_argument("--image", required=True, help="merged-binary.bin of the fleet build")
    s.add_argument("--name", required=True)
    s.add_argument("--wipe", action="store_true", help="allow erasing a clock that already has NOCTIS settings")
    s.add_argument("--dry-run", action="store_true")
    s = sub.add_parser("assistant", help="record the clock's xiaozhi agent")
    s.add_argument("--name", required=True)
    s.add_argument("--agent-id", type=int, required=True)
    s.add_argument("--endpoint-file", help="file holding the MCP endpoint (otherwise you are asked)")
    s.add_argument("--timezone", default="Asia/Nicosia")
    sub.add_parser("cloud", help="write the cloud secret files")
    sub.add_parser("list", help="show every clock and what it still needs")
    a = p.parse_args(argv)
    try:
        globals()["cmd_" + a.cmd](data_dir(a.data), a)
    except (Stop, OSError, json.JSONDecodeError) as e:
        print(f"STOPPED: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
