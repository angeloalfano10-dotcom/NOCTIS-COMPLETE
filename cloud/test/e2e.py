"""End-to-end check of the cloud bridge, as the phone and as NOCTIS would use it (no real board, no real phone).
   python cloud/test/e2e.py http://127.0.0.1:8787     (the bridge from `npx wrangler dev`)
Pairs a pretend phone, makes it the alarm owner, then: hello, settings, events, alarms read and save through a pretend
NOCTIS that answers like night_transport.inc, a replayed save refused, and the "Up next" feed and link-code tool."""
import base64, json, os, sys, threading, time, urllib.request, hashlib
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import hmac as _hmac

BASE = sys.argv[1].rstrip("/") + "/"
_op = urllib.request.build_opener(); _op.addheaders = [("User-Agent", "noctis-e2e")]; urllib.request.install_opener(_op)
root = Path(__file__).resolve().parents[1]
SECRETS = json.loads((root / ".secrets" / "secrets.json").read_text())
ADMIN = SECRETS["ADMIN_TOKEN"]
BED = json.loads(SECRETS["SEED_BEDSIDE"])
fails = 0


def check(name, ok, extra=""):
    global fails
    print(("PASS " if ok else "FAIL ") + name + (f"  ({extra})" if extra and not ok else ""), flush=True)
    fails += 0 if ok else 1


def hkdf(ikm, salt, info):
    prk = _hmac.new(salt, ikm, hashlib.sha256).digest()
    return _hmac.new(prk, info + b"\x01", hashlib.sha256).digest()


def seal(key, text, aad):
    iv = os.urandom(12)
    return base64.b64encode(iv + AESGCM(key).encrypt(iv, text.encode(), aad.encode())).decode()


def unseal(key, box, aad):
    try:
        raw = base64.b64decode(box)
        return AESGCM(key).decrypt(raw[:12], raw[12:], aad.encode()).decode()
    except Exception:
        return None


def http(method, path, body=None, headers=None, timeout=30):
    req = urllib.request.Request(BASE + path, method=method, data=None if body is None else (body if isinstance(body, bytes) else body.encode()),
                                 headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode()


def admin(path, body=None):
    return json.loads(http("POST" if body is not None else "GET", "admin/" + path, json.dumps(body) if body is not None else None,
                           {"Authorization": "Bearer " + ADMIN, "Content-Type": "application/json"}))


def post(topic, body):
    return json.loads(http("POST", topic, body))


def wait(topic, since, match, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        try:
            req = urllib.request.Request(BASE + topic + f"/json?since={since}")
            with urllib.request.urlopen(req, timeout=max(1, end - time.time())) as r:
                for raw in r:
                    j = json.loads(raw)
                    if j.get("event") != "message":
                        continue
                    hit = match(j)
                    if hit is not None:
                        return hit
                    if time.time() > end:
                        return None
        except Exception:
            time.sleep(0.5)
    return None


# --- a pretend NOCTIS answering on the private route (like night_transport.inc)
board_rows = [{"id": "a1", "h": 6, "m": 45, "d": 0b0111110, "w": 30, "on": 1}]
board_rev = [7]
stop = threading.Event()
bkey = bytes.fromhex(BED["key"])


def board():
    up, dn = BED["topic"] + "-in", BED["topic"] + "-out"
    seen = None
    while not stop.is_set():
        try:
            body = http("GET", up + "/json?poll=1&since=latest", timeout=5).strip()
            if body:
                msg = json.loads(body.splitlines()[-1])
                if msg["id"] != seen:
                    seen = msg["id"]
                    req = json.loads(unseal(bkey, msg["message"], up) or "null")
                    if req:
                        if req["op"] == "alarms":
                            if req["rev"] != board_rev[0]:
                                out = {"seq": req["seq"], "error": "Refresh alarms before saving."}
                            else:
                                board_rows[:] = req["rows"]; board_rev[0] += 1
                                out = {"seq": req["seq"], "rows": board_rows, "rev": board_rev[0]}
                        else:
                            out = {"seq": req["seq"], "rows": board_rows, "rev": board_rev[0]}
                        http("POST", dn, seal(bkey, json.dumps(out), dn))
        except Exception as e:
            print("board:", e)
        time.sleep(1.0)


threading.Thread(target=board, daemon=True).start()

# --- pair a pretend phone
code = admin("code", {})["code"]
topic = "noctis-pair-" + hashlib.sha256(("noctis-pair-v1:" + code).encode()).hexdigest()[:24]
mine = ec.generate_private_key(ec.SECP256R1())
pub = base64.b64encode(mine.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)).decode()
nonce = os.urandom(12).hex()
t0 = post(topic, json.dumps({"op": "pair", "nonce": nonce, "pub": pub}))["time"]
reply = wait(topic, t0 - 1, lambda j: (lambda m: m if m.get("re") == "pair" and m.get("nonce") == nonce else None)(json.loads(j["message"])), 15)
check("pairing answered", reply is not None and reply.get("ok"))
theirs = serialization.load_der_public_key(base64.b64decode(reply["pub"]))
key = hkdf(mine.exchange(ec.ECDH(), theirs), ("noctis-app-v1:" + nonce).encode(), b"noctis channel key")
inner = json.loads(unseal(key, reply["box"], "pair:" + nonce))
ch = inner["channel"]
check("pair box opens", len(ch) == 32)
st = admin("status")
real_owner = next((l["linked"] for l in st["links"][:-1] if l["owner"]), None)
mylink = st["links"][-1]["linked"]          # the newest; on a fresh bridge it is the owner already
admin("owner", {"linked": mylink})
up, dn = f"noctis-app-{ch}-up", f"noctis-app-{ch}-dn"


def call(op, args=None, timeout=40):
    rid = os.urandom(6).hex()
    t = post(up, json.dumps({"v": 1, "box": seal(key, json.dumps({"id": rid, "op": op, "args": args or {}}), up)}))["time"]
    t1 = time.time()
    rep = wait(dn, t - 1, lambda j: (lambda b: json.loads(b) if b and json.loads(b).get("re") == rid else None)(
        unseal(key, json.loads(j["message"]).get("box", ""), dn)), timeout)
    return rep, time.time() - t1


r, s = call("hello")
check("hello answers", r and r["ok"] and "state" in r, str(r)[:200])
print(f"     hello took {s:.1f}s, assistant={r['state'].get('assistant')}, calendar={r['state'].get('calendar')}, alarms={len(r['state'].get('alarms', []))}")
check("hello carries NOCTIS's alarms", r["state"].get("alarms") and r["state"]["alarms"][0]["time"] == "06:45", str(r["state"].get("alarms")))
r2, s2 = call("hello")
check("second hello fast (cached)", r2["ok"] and s2 < 3, f"{s2:.1f}s")
if "--live" not in sys.argv:          # live: never change the owner's real settings
    r, s = call("settings", {"nickname": "Tester", "length": "short"})
    check("settings saved", r["ok"] and r["state"]["settings"]["nickname"] == "Tester")
r, s = call("events", {"days": 3})
check("events answers (ok or a clear error)", r is not None and ("events" in r or "error" in r), str(r)[:200])
rev = board_rev[0]
lst = [{"id": "a1", "time": "07:15", "days": [1, 2, 3, 4, 5], "window": 20, "on": True}]
r, s = call("alarms", {"list": lst, "revision": rev})
check("alarm saved on NOCTIS", r and r["ok"] and r["state"]["alarms"][0]["time"] == "07:15", str(r)[:300])
print(f"     alarm save took {s:.1f}s")
r, s = call("alarms", {"list": lst, "revision": rev})
check("stale save refused", r and not r["ok"], str(r)[:200])
stop.set()
r, s = call("unlink")
check("test phone unlinked", r and r["ok"])
if real_owner:
    admin("owner", {"linked": real_owner})
    check("real alarm owner restored", any(l["owner"] and l["linked"] == real_owner for l in admin("status")["links"]))
print("ALL PASS" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
