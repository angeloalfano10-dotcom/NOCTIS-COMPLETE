#!/usr/bin/env python3
"""Walks the installed NOCTIS app on an emulator or phone with adb, taking a picture of every screen.

Usage: screen_walk.py OUT_DIR   (the APK must already be installed; one device attached)
Uses only the welcome screen, "without an account" and the sample data, so nothing is sent anywhere.
Exits 1 if the app crashed, stopped answering, or a screen could not be reached. See OUT_DIR/walk.log."""
import os, re, subprocess, sys, time
import xml.etree.ElementTree as ET

PKG = "tech.offhours.noctis"
OUT = sys.argv[1] if len(sys.argv) > 1 else "walk"
problems = []
log = None


def adb(*args, binary=False, check=False):
    r = subprocess.run(["adb", *args], capture_output=True, check=check, timeout=120)
    return r.stdout if binary else r.stdout.decode("utf-8", "replace")


def say(text):
    print(text, flush=True)
    log.write(text + "\n")


def nodes():
    for _ in range(4):
        adb("shell", "rm", "-f", "/sdcard/ui.xml")
        adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
        xml = adb("exec-out", "cat", "/sdcard/ui.xml")
        try:
            root = ET.fromstring(xml)
        except ET.ParseError:
            time.sleep(1.5)
            continue
        found = []
        for n in root.iter("node"):
            box = re.findall(r"\d+", n.get("bounds", ""))
            if len(box) == 4:
                x1, y1, x2, y2 = map(int, box)
                found.append((n.get("text", ""), n.get("content-desc", ""), (x1 + x2) // 2, (y1 + y2) // 2, n.get("package", "")))
        return found
    return []


def size():
    w, h = re.findall(r"(\d+)x(\d+)", adb("shell", "wm", "size"))[-1]
    return int(w), int(h)


def swipe(up=True):
    w, h = size()
    a, b = (0.72, 0.32) if up else (0.32, 0.72)
    adb("shell", "input", "swipe", str(w // 2), str(int(h * a)), str(w // 2), str(int(h * b)), "300")
    time.sleep(0.8)


def find(pattern, lowest=False):
    rx = re.compile(pattern)
    hits = [n for n in nodes() if rx.fullmatch(n[0]) or rx.fullmatch(n[1])]
    if not hits:
        return None
    return max(hits, key=lambda n: n[3]) if lowest else hits[0]


def tap(pattern, lowest=False, scrolls=6, required=True):
    for i in range(scrolls + 1):
        hit = find(pattern, lowest)
        if hit and not lowest and i < scrolls and hit[3] > size()[1] * 0.8:  # behind the floating tab bar: a tap would miss
            swipe()
            continue
        if hit:
            adb("shell", "input", "tap", str(hit[2]), str(hit[3]))
            time.sleep(1.6)
            return True
        if i < scrolls:
            swipe()
    if required:
        problems.append(f"not found: {pattern}")
        say(f"  MISSING {pattern}")
    return False


def shot(name):
    with open(os.path.join(OUT, name + ".png"), "wb") as f:
        f.write(adb("exec-out", "screencap", "-p", binary=True))
    seen = [t or d for t, d, *_ in nodes() if t or d]
    say(f"[{name}] " + " | ".join(seen)[:900])
    if any("isn't responding" in s or "keeps stopping" in s or "has stopped" in s for s in seen):
        problems.append(f"crash or freeze dialog at {name}")


def page(name, more=2, sheet=False):
    """The top of a page, then up to `more` pictures further down, while there is more to see."""
    shot(name)
    last = [n[:4] for n in nodes()]
    for i in range(more):
        swipe()
        now = [n[:4] for n in nodes()]
        if now == last:
            break
        shot(f"{name}-{i + 2}")
        last = now
    if not sheet:  # swiping down at the top of a sheet would close it
        for _ in range(more):
            swipe(up=False)


def close_sheet():
    if find("Close"):
        tap("Close", scrolls=0, required=False)


def back():
    adb("shell", "input", "keyevent", "4")
    time.sleep(1.4)


def in_app():
    return any(n[4] == PKG for n in nodes())


def walk(tag):
    say(f"== {tag}")
    adb("shell", "pm", "clear", PKG)
    adb("shell", "am", "start", "-W", "-n", f"{PKG}/.MainActivity")
    time.sleep(6)
    shot(f"{tag}-01-welcome")
    tap("Continue with email")
    shot(f"{tag}-02-email-sheet")
    tap("you@example.com", required=False, scrolls=0)
    time.sleep(1)
    shot(f"{tag}-03-email-keyboard")
    back()
    close_sheet()
    tap("Use without an account")
    shot(f"{tag}-04-setup")
    for step in range(5):
        if find("Look around with sample data"):
            break
        if not tap("Continue|Next|Get started|Not now|Skip.*", required=False, scrolls=3):
            break
        shot(f"{tag}-05-setup-{step + 2}")
    tap("Look around with sample data")
    time.sleep(3)
    tap("Tonight", lowest=True, scrolls=0)
    page(f"{tag}-10-tonight")

    tap("Sleep", lowest=True, scrolls=0)
    page(f"{tag}-20-sleep", more=4)
    tap("How it works", required=False)
    shot(f"{tag}-21-sleep-how")

    tap("NOCTIS", lowest=True, scrolls=0)
    page(f"{tag}-30-noctis", more=3)
    tap("Add another|Add an alarm")
    page(f"{tag}-11-alarm-new", sheet=True)
    close_sheet()
    tap("NOCTIS", lowest=True, scrolls=0)
    for _ in range(4):
        swipe(up=False)
    tap("How it talks")
    page(f"{tag}-31-talk", more=3)
    back()
    tap("NOCTIS", lowest=True, scrolls=0)
    tap("Calendar, email and weather|Connect")
    page(f"{tag}-32-connections", more=3)
    tap("Limassol", required=False)
    shot(f"{tag}-33-weather")
    close_sheet()
    back()

    tap("NOCTIS", lowest=True, scrolls=0)
    tap("Sharing")
    page(f"{tag}-34-sharing", sheet=True)
    back()
    if not in_app():
        problems.append(f"{tag}: back on the Sharing sheet left the app")

    tap("Tonight", lowest=True, scrolls=0)
    for _ in range(4):
        swipe(up=False)
    tap("Profile", scrolls=0)
    page(f"{tag}-40-profile", more=4, sheet=True)
    if tap("Licences", required=False, scrolls=0):
        page(f"{tag}-41-licences", sheet=True)
    close_sheet()

    tap("Tonight", lowest=True, scrolls=0)
    for _ in range(4):
        swipe(up=False)
    tap("Start sleep on NOCTIS")
    time.sleep(3)
    shot(f"{tag}-50-night")
    if tap("I.m up.*", required=False, scrolls=0):
        time.sleep(1)
        shot(f"{tag}-51-ending")
        tap("End|End.*night|Yes.*|Finish.*|I.m up", required=False, scrolls=0, lowest=True)
        time.sleep(4)
        shot(f"{tag}-52-morning")

    # back from another tab goes to Tonight, not out of the app
    adb("shell", "am", "force-stop", PKG)


def main():
    global log
    os.makedirs(OUT, exist_ok=True)
    log = open(os.path.join(OUT, "walk.log"), "w", encoding="utf-8")
    adb("logcat", "-c")
    for tag, night, scale in (("light", "no", "1.0"), ("dark", "yes", "1.0"), ("bigtext", "no", "1.3")):
        adb("shell", "settings", "put", "secure", "ui_night_mode", "2" if night == "yes" else "1")  # for Android 10
        adb("shell", "cmd", "uimode", "night", night)
        adb("shell", "settings", "put", "system", "font_scale", scale)
        try:
            walk(tag)
        except Exception as e:  # keep the pictures taken so far and go on with the next pass
            problems.append(f"{tag}: {type(e).__name__}: {e}")
    crash = adb("logcat", "-d", "-b", "crash")
    if PKG in crash:
        problems.append("the app crashed, see crash.txt")
        with open(os.path.join(OUT, "crash.txt"), "w", encoding="utf-8") as f:
            f.write(crash)
    say("== problems: " + (str(len(problems)) if problems else "none"))
    for p in problems:
        say("  " + p)
    sys.exit(1 if problems else 0)


main()
