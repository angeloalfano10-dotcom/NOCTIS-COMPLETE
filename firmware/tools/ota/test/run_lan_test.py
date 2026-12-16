"""Tests tools/ota/update_all.py against a FAKE board that speaks the same UDP messages as noctis_update.cc.

  python tools/ota/test/run_lan_test.py

The fake board checks the signature, the version rule and the image hash the way the real one does (the real C code
for those is covered by run_tests.py). It proves the PC tool's side of the conversation: finding boards, sending the
announcement, serving the image, following progress, and reporting refusals. It does NOT prove the real firmware
listens correctly: that needs a real board (docs/OTA.md, test plan).
"""
import base64, hashlib, json, os, socket, struct, subprocess, sys, tempfile, threading, time, urllib.request
from pathlib import Path

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import noctis_ota as o

TOOL = Path(__file__).resolve().parents[1] / "update_all.py"
PORT = 47931
fails = 0


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else "   " + str(extra)))


def vt(v):
    return tuple(int(x) for x in v.split("."))


class FakeBoard(threading.Thread):
    def __init__(self, pub, version, refuse=None, tamper_download=False):
        super().__init__(daemon=True)
        self.pub, self.version, self.refuse, self.tamper = pub, version, refuse, tamper_download
        self.state, self.pct, self.last, self.seen = "idle", 0, "", []
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", PORT))
        self.stop = False

    def status(self):
        return json.dumps({"noctis": 1, "v": self.version, "state": self.state, "pct": self.pct, "id": "ab12", "why": "", "last": self.last}).encode()

    def verify(self, m):
        msg = o.message(m).decode()
        raw = base64.b64decode(m["signature"])
        sig = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
        try:
            self.pub.verify(sig, msg.encode(), ec.ECDSA(hashes.SHA256()))
            return True
        except Exception:
            return False

    def run(self):
        self.sock.settimeout(0.2)
        while not self.stop:
            try:
                data, addr = self.sock.recvfrom(2000)
            except socket.timeout:
                continue
            if data.startswith(b"NOCTIS?"):
                self.sock.sendto(self.status(), addr)
            elif data.startswith(b"NOCTIS-UPDATE "):
                head, _, body = data.partition(b"\n")
                _, port, fname = head.decode().split(" ")
                m = json.loads(body)
                why = self.refuse or (None if self.verify(m) else "not signed by NOCTIS")
                if not why and vt(m["version"]) <= vt(self.version):
                    why = "up to date"
                if why:
                    self.sock.sendto(json.dumps({"noctis": 1, "accepted": False, "why": why}).encode(), addr)
                    continue
                self.sock.sendto(b'{"noctis":1,"accepted":true}', addr)
                threading.Thread(target=self.install, args=(addr[0], port, fname, m), daemon=True).start()

    def install(self, ip, port, fname, m):
        self.state = "installing"
        try:
            data = urllib.request.urlopen(f"http://{ip}:{port}/{fname}", timeout=10).read()
            self.pct = 50
            time.sleep(2.5)
            if self.tamper:
                data = data[:-1] + b"X"
            if len(data) != m["size"] or hashlib.sha256(data).hexdigest() != m["sha256"]:
                self.last, self.state = f"Update {m['version']} failed (checksum differs from the announcement)", "idle"
                return
            self.pct = 100
            self.state = "rebooting"      # no answers while rebooting
            time.sleep(2)
            self.version, self.state, self.pct = m["version"], "trial", 0
        except Exception as e:
            self.last, self.state = f"Update failed ({e})", "idle"


def fake_image(version, size=40000):
    d = bytearray(os.urandom(size))
    d[0] = 0xE9
    struct.pack_into("<H", d, 12, 9)
    struct.pack_into("<I", d, 32, 0xABCD5432)
    d[48:80] = version.encode().ljust(32, b"\0")
    d[80:112] = b"xiaozhi".ljust(32, b"\0")
    return bytes(d)


def release(folder, key, version, notes="Smoother sunrise."):
    img = fake_image(version)
    (folder / f"noctis-{version}.bin").write_bytes(img)
    m = {"format": 1, "board": o.BOARD, "channel": "stable", "version": version, "min_version": "0", "notes": notes,
         "url": f"https://www.offhours.tech/ota/noctis-{version}.bin", "size": len(img), "sha256": hashlib.sha256(img).hexdigest()}
    m["signature"] = o.sign(key, m)
    m["rollout"], m["pause"] = 100, False
    (folder / "noctis.json").write_text(o.manifest_json(m))


def run_tool(folder, tmp, *extra):
    p = subprocess.run([sys.executable, str(TOOL), "--from", str(folder), "--also", "127.0.0.1", "--port", str(PORT), "--wait", "2",
                        "--cache", str(tmp / "cache"), *extra], capture_output=True, text=True, timeout=120)
    return p.returncode, p.stdout + p.stderr


def scenario(name, board, folder, tmp, want_code, want_text, want_version):
    board.start()
    code, out = run_tool(folder, tmp, "--timeout", "30")
    board.stop = True
    time.sleep(0.4)
    board.sock.close()
    check(f"{name}: exit code", code == want_code, f"{code}\n{out}")
    for t in want_text:
        check(f"{name}: says '{t}'", t in out, out)
    check(f"{name}: board ends on {want_version}", board.version == want_version, board.version)
    return out


def main():
    tmp = Path(tempfile.mkdtemp())
    key = ec.generate_private_key(ec.SECP256R1())
    other = ec.generate_private_key(ec.SECP256R1())
    folder = tmp / "ota"; folder.mkdir()
    release(folder, key, "1.1.0")

    code, out = run_tool(folder, tmp, "--list")
    check("--list with no board: says none answered", code == 1 and "No NOCTIS answered" in out, out)

    b = FakeBoard(key.public_key(), "1.0.0"); b.start()
    code, out = run_tool(folder, tmp, "--list")
    b.stop = True; time.sleep(0.4); b.sock.close()
    check("--list finds the board and changes nothing", code == 0 and "1.0.0" in out and "ab12" in out and b.version == "1.0.0", out)

    scenario("behind board is updated", FakeBoard(key.public_key(), "1.0.0"), folder, tmp, 0, ["accepted", "now on 1.1.0", "Updated: 1"], "1.1.0")
    scenario("up-to-date board left alone", FakeBoard(key.public_key(), "1.1.0"), folder, tmp, 0, ["nothing to do"], "1.1.0")
    scenario("board that says not now", FakeBoard(key.public_key(), "1.0.0", refuse="not now: an alarm rings within 90 minutes"), folder, tmp, 2,
             ["NOT updated", "an alarm rings", "Run this again later"], "1.0.0")
    scenario("board with another key refuses", FakeBoard(other.public_key(), "1.0.0"), folder, tmp, 2, ["not signed by NOCTIS"], "1.0.0")
    scenario("damaged download is reported", FakeBoard(key.public_key(), "1.0.0", tamper_download=True), folder, tmp, 2, ["FAILED", "checksum"], "1.0.0")

    bad = tmp / "bad"; bad.mkdir()
    release(bad, key, "1.1.0")
    (bad / "noctis-1.1.0.bin").write_bytes(b"\xe9" + os.urandom(100))
    b = FakeBoard(key.public_key(), "1.0.0"); b.start()
    code, out = run_tool(bad, tmp)
    b.stop = True; time.sleep(0.4); b.sock.close()
    check("release whose image doesn't match is never sent", code != 0 and "does not match" in out and b.version == "1.0.0", out)

    print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
