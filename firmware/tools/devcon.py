"""Talk to the SleepOS dev console on the board over USB serial (921600 baud).

  python tools/devcon.py COM5 "show 2"                 switch to screen 2 (the menu), no transition
  python tools/devcon.py COM5 "show 2 anim" "perf 600" play the transition and time its frames
  python tools/devcon.py COM5 "snap menu.png"          save what is on screen as a PNG
  python tools/devcon.py COM5 "test 4" "snap spk.png"  board test page 4, then a screenshot
  python tools/devcon.py COM5 "g 0" "wait 1" "snapfb fb.png"   tap the face, then save the frame buffer on screen
  (g N: 0 tap 1 left 2 right 3 up 4 down; "pmic": power chip voltages and charger state;
   "cmp": screen buffer vs a fresh drawing, must be 0; "cap 500" then a slide then "snapcap f.png": the slide frame
   at half way, exactly as sent to the panel; "cpu": each task's share of its core over 3 s; "tasks": every task's
   stack (internal RAM or PSRAM) and internal RAM left; "tap2 120": a double tap 120 ms apart through the touch
   task; "tap 360 380": one tap at that point, through the touch task; "touchlog 1": print every tap decision)

Screens: 0 face, 1 clock, 2 menu, 3 alarm, 4 sunrise, 5 ringing, 6 good morning, 7 time.
Needs pyserial and Pillow.
"""
import sys
import time

import serial
from PIL import Image


def open_port(name):
    s = serial.Serial()
    s.port = name
    s.baudrate = 921600
    s.timeout = 0.2
    s.dtr = False          # don't pull the reset / boot lines
    s.rts = False
    s.open()
    time.sleep(0.1)
    s.reset_input_buffer()
    return s


def read_until(s, token, timeout):
    buf = b""
    end = time.time() + timeout
    while time.time() < end:
        buf += s.read(4096)
        i = buf.find(token)
        if i >= 0:
            return buf[:i], buf[i + len(token):]
    raise TimeoutError(f"no {token!r} from the board")


def snap(s, path, fb=False):
    # fb: the frame buffer on screen, not a fresh drawing; or "cmpfb" / "cmplv": the pictures of the last failed "cmp"
    s.write(b"snap " + fb.encode() + b"\n" if isinstance(fb, str) else b"snap fb\n" if fb else b"snap\n")
    _, rest = read_until(s, b"SNAP ", 5)
    while b"\n" not in rest:
        rest += s.read(64)
    head, rest = rest.split(b"\n", 1)
    w, h = (int(v) for v in head.split())
    need = w * h * 2
    end = time.time() + 30
    while len(rest) < need and time.time() < end:
        rest += s.read(65536)
    if len(rest) < need:
        raise TimeoutError(f"screenshot cut short ({len(rest)} of {need} bytes)")
    px = rest[:need]
    img = Image.new("RGB", (w, h))
    out = bytearray(w * h * 3)
    for i in range(w * h):
        c = px[2 * i] | px[2 * i + 1] << 8
        out[3 * i] = (c >> 11) * 255 // 31
        out[3 * i + 1] = (c >> 5 & 0x3F) * 255 // 63
        out[3 * i + 2] = (c & 0x1F) * 255 // 31
    img.frombytes(bytes(out))
    img.save(path)
    print("saved", path)


def command(s, cmd):
    parts = cmd.split()
    if parts[0] in ("snap", "snapfb", "snapcmpfb", "snapcmplv", "snapcap"):
        kind = {"snap": False, "snapfb": True, "snapcmpfb": "cmpfb", "snapcmplv": "cmplv", "snapcap": "cap"}[parts[0]]
        snap(s, parts[1] if len(parts) > 1 else "snap.png", kind)
        return
    # NOCTIS merge: include lifetime panel and input counters in bench checks.
    if parts[0] in ("health", "panel"):
        tag = parts[0].upper() + " "
        s.write((parts[0] + "\n").encode())
        _, rest = read_until(s, tag.encode(), 5)
        while b"\n" not in rest:
            rest += s.read(64)
        print(tag + rest.split(b"\n", 1)[0].decode(errors="replace"))
        return
    if parts[0] == "cmp":
        s.write(b"cmp\n")
        _, rest = read_until(s, b"CMP", 10)
        while b"\n" not in rest:
            rest += s.read(64)
        print("CMP" + rest.split(b"\n", 1)[0].decode(errors="replace"))
        return
    if parts[0] in ("cpu", "tasks"):
        s.write((parts[0] + "\n").encode())
        end = b"CPU end" if parts[0] == "cpu" else b"TASK end"
        out, rest = read_until(s, end, 10)
        while b"\n" not in rest:
            rest += s.read(64)
        text = (out + end + rest.split(b"\n", 1)[0]).decode(errors="replace")
        print("\n".join(l for l in text.splitlines() if l.startswith(("CPU", "TASK"))))
        return
    if parts[0] == "wait":
        time.sleep(float(parts[1]))
        return
    s.write((cmd + "\n").encode())
    wait = int(parts[1]) / 1000 + 3 if parts[0] == "perf" and len(parts) > 1 else 10
    token = b"PERF" if parts[0] in ("perf", "bench", "time") else b"MEM" if parts[0] == "mem" else b"OK"
    try:
        _, rest = read_until(s, token, wait)
        if token in (b"PERF", b"MEM"):
            while b"\n" not in rest:
                rest += s.read(64)
            print(token.decode() + rest.split(b"\n", 1)[0].decode(errors="replace"))
        else:
            print(cmd, "ok")
    except TimeoutError as e:
        print(cmd, "->", e)


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return
    s = open_port(sys.argv[1])
    for cmd in sys.argv[2:]:
        command(s, cmd)
    s.close()


if __name__ == "__main__":
    main()
