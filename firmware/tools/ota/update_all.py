"""Update every NOCTIS on this Wi-Fi from this computer.

  python tools/ota/update_all.py              finds every NOCTIS and updates the ones that are behind
  python tools/ota/update_all.py --list       only shows what it finds, changes nothing

Where the update comes from (the SAME signed release that publish.py makes):
  default                     https://www.offhours.tech/ota   (what the website serves)
  --from C:\\path\\to\\public\\ota   a folder on this computer (noctis.json + noctis-<version>.bin)

How it works, in plain words
  1. It shouts "NOCTIS?" on the Wi-Fi (UDP port 47821). Every NOCTIS answers with its version and what it is doing.
  2. It downloads the release once, checks it is whole, and starts a tiny web server for it on this computer.
  3. It sends each NOCTIS that is behind the signed announcement. The NOCTIS checks NOCTIS's signature itself, then
     fetches the image from this computer and checks it again against the signed SHA-256. This tool is only a courier:
     it holds no secret and cannot make a NOCTIS accept anything NOCTIS did not sign.
  4. It shows progress until each NOCTIS is back on the new version, and says plainly about any that were not updated.

A NOCTIS says "not now" while it is in use, tracking sleep, or an alarm is close: run the tool again later.
Only standard Python 3 is needed (no extra packages). Windows may ask once to allow Python on the network: allow it
on a private network, or the NOCTIS cannot fetch the image from this computer.
"""
import argparse
import hashlib
import http.server
import json
import socket
import sys
import threading
import time
import urllib.request
from pathlib import Path

PORT = 47821                 # the board listens here (noctis_update.cc: kLanPort)
DEFAULT_SOURCE = "https://www.offhours.tech/ota"


def ver(v: str):
    if not isinstance(v, str):
        raise ValueError(f"Invalid version: {v!r}")
    parts = v.strip().split(".")
    if not (1 <= len(parts) <= 4) or not all(p.isdigit() for p in parts):
        raise ValueError(f"Invalid version: {v!r}")
    nums = tuple(int(p) for p in parts)
    if any(n > 65535 for n in nums):
        raise ValueError(f"Version component out of range: {v!r}")
    return nums + (0,) * (4 - len(nums))


# ---------------------------------------------------------------- the release
def load_release(source: str, cache: Path):
    """Returns (manifest dict, compact manifest bytes, image path). Raises SystemExit with a plain message."""
    def get(name):
        if source.startswith("http"):
            req = urllib.request.Request(source.rstrip("/") + "/" + name, headers={"User-Agent": "noctis-update-all", "Cache-Control": "no-cache"})
            with urllib.request.urlopen(req, timeout=30) as r:
                return r.read()
        return (Path(source) / name).read_bytes()

    try:
        raw = get("noctis.json")
        m = json.loads(raw)
    except Exception as e:
        sys.exit(f"Could not read the announcement (noctis.json) from {source}: {e}\n"
                 "Has a release been published yet (tools/ota/publish.py)?")
    name = m["url"].rsplit("/", 1)[-1]
    if not name or "/" in name or ".." in name:
        sys.exit("The announcement names an odd image file.")
    try:
        data = get(name)
    except Exception as e:
        sys.exit(f"Could not read the image {name} from {source}: {e}")
    if len(data) != m["size"] or hashlib.sha256(data).hexdigest() != m["sha256"]:
        sys.exit(f"The image {name} does not match its announcement (size or checksum). Not sending anything.")
    cache.mkdir(parents=True, exist_ok=True)
    path = cache / name
    path.write_bytes(data)
    compact = json.dumps(m, separators=(",", ":"), ensure_ascii=True).encode()
    if len(compact) > 1100:
        sys.exit("The announcement is too long for one network packet.")
    return m, compact, path


# ---------------------------------------------------------------- finding NOCTIS
def broadcast_addresses(extra):
    addrs = {"255.255.255.255"}
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith("127."):
                addrs.add(".".join(ip.split(".")[:3] + ["255"]))      # the usual /24 home network
    except OSError:
        pass
    addrs.update(extra)
    return sorted(addrs)


def make_socket():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    s.bind(("", 0))
    return s


def ask(s, targets, port, seconds):
    """Shouts NOCTIS? and collects answers: {ip: status dict}."""
    found = {}
    end = time.time() + seconds
    next_shout = 0.0
    while time.time() < end:
        if time.time() >= next_shout:
            for t in targets:
                try:
                    s.sendto(b"NOCTIS?", (t, port))
                except OSError:
                    pass
            next_shout = time.time() + 1.0
        s.settimeout(0.2)
        try:
            data, (ip, _) = s.recvfrom(2048)
            d = json.loads(data)
            if d.get("noctis") == 1 and "v" in d:
                found[ip] = d
        except (socket.timeout, ValueError, OSError):
            pass
    return found


# ---------------------------------------------------------------- the little web server
def serve_image(path: Path):
    body = path.read_bytes()
    name = path.name

    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/" + name:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except OSError:
                pass

        def log_message(self, *a):
            pass

    srv = http.server.ThreadingHTTPServer(("", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


# ---------------------------------------------------------------- main
def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="source", default=DEFAULT_SOURCE, help="where the release is (a web address or a folder)")
    ap.add_argument("--list", action="store_true", help="only list the NOCTIS found")
    ap.add_argument("--wait", type=int, default=4, help="seconds to look for NOCTIS (default 4)")
    ap.add_argument("--timeout", type=int, default=420, help="seconds to wait for each update to finish (default 420)")
    ap.add_argument("--port", type=int, default=PORT, help=argparse.SUPPRESS)
    ap.add_argument("--also", action="append", default=[], help="extra address to ask, e.g. a NOCTIS on another network part")
    ap.add_argument("--cache", type=Path, default=Path.home() / ".noctis-ota" / "cache", help=argparse.SUPPRESS)
    a = ap.parse_args()

    s = make_socket()
    targets = broadcast_addresses(a.also)
    print(f"Looking for NOCTIS on the Wi-Fi ({a.wait} s) ...")
    found = ask(s, targets, a.port, a.wait)
    if not found:
        print("No NOCTIS answered.\n"
              "  - Is this computer on the same Wi-Fi as the NOCTIS (not a guest network)?\n"
              "  - Is the NOCTIS powered and showing its face? NOCTIS with an old software version can't be found this way:\n"
              "    they need one cable update first.\n"
              "  - Some routers block this ('client isolation'). Then ask a NOCTIS directly: --also <its address>")
        return 1
    for ip, d in sorted(found.items()):
        print(f"  {d['id']}  {ip:<15}  version {d['v']:<8}  {d['state']}")
    if a.list:
        return 0

    m, compact, image = load_release(a.source, a.cache)
    new = m["version"]
    print(f"\nLatest release: {new}" + (f"  \"{m['notes']}\"" if m.get("notes") else ""))
    behind = {ip: d for ip, d in found.items() if ver(d["v"]) < ver(new)}
    for ip, d in found.items():
        if ip not in behind:
            print(f"  {d['id']}  already on {d['v']}: nothing to do")
    if not behind:
        print("Every NOCTIS found is up to date.")
        return 0

    srv = serve_image(image)
    http_port = srv.server_address[1]
    print(f"Sending {new} to {len(behind)} NOCTIS (the image is served from this computer, port {http_port}) ...\n")
    started, refused = {}, {}
    for ip, d in behind.items():
        packet = b"NOCTIS-UPDATE %d %s\n" % (http_port, image.name.encode()) + compact
        answer = None
        for _ in range(3):                                    # UDP can drop a packet: ask up to 3 times
            s.sendto(packet, (ip, a.port))
            s.settimeout(1.5)
            try:
                while True:
                    data, (rip, _) = s.recvfrom(2048)
                    if rip == ip:
                        r = json.loads(data)
                        if "accepted" in r:
                            answer = r
                            break
            except (socket.timeout, ValueError, OSError):
                pass
            if answer:
                break
        if answer and answer["accepted"]:
            started[ip] = d
            print(f"  {d['id']}  {ip}: accepted, downloading")
        else:
            why = answer["why"] if answer else "no answer"
            refused[ip] = why
            print(f"  {d['id']}  {ip}: NOT updated ({why})")

    done, failed = {}, {}
    deadline = time.time() + a.timeout
    last_line = {}
    while started and time.time() < deadline:
        time.sleep(2)
        now = ask(s, targets, a.port, 1.5)
        for ip, d in list(started.items()):
            st = now.get(ip)
            if not st:
                continue                                       # probably rebooting
            if ver(st["v"]) >= ver(new):
                done[ip] = started.pop(ip)
                print(f"  {d['id']}  {ip}: now on {st['v']}")
            elif st["state"] == "installing":
                line = f"{st.get('pct', 0)} %"
                if last_line.get(ip) != line:
                    print(f"  {d['id']}  {ip}: downloading {line}")
                    last_line[ip] = line
            elif st["state"] in ("idle", "available") and "failed" in st.get("last", ""):
                failed[ip] = started.pop(ip)
                print(f"  {d['id']}  {ip}: FAILED ({st['last']})")
    srv.shutdown()
    for ip, d in started.items():
        failed[ip] = d
        print(f"  {d['id']}  {ip}: no result after {a.timeout} s")

    print(f"\nUpdated: {len(done)}   Not updated: {len(refused) + len(failed)}")
    if refused or failed:
        print("Run this again later for the ones that were not updated (a NOCTIS in use, tracking sleep or close to an alarm says 'not now').")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
