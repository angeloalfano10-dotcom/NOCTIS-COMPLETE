"""NOCTIS merge. USB reset test on an idle bench unit with no imminent alarms.
Requires the development console. This tests firmware handoff, not cold power rails.
"""
import argparse
import re
import time

import devcon
from glance_test import command, health


def restart(port, checked_revision=None):
    before = health(port)
    if before["mode"] != "idle" or before["page"] != "-1":
        raise RuntimeError("Requires an idle bench clock")
    if int(before["enabled"]) and int(before["rev"]) != checked_revision:
        raise RuntimeError("Check the next wake time and current alarm revision first")
    port.rts = True
    time.sleep(.12)
    port.rts = False
    events = []
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        line = port.readline().decode(errors="replace")
        if any(msg in line for msg in ("Guru Meditation", "Backtrace:", "assert failed", "SCREEN ")):
            raise RuntimeError("Display fault or reset during startup")
        if "NoctisBoot: " in line:
            message = line.split("NoctisBoot: ", 1)[1].strip()
            print(message, flush=True)
            events.append(message)
            if message.startswith("ready "):
                break
    if len(events) != 4 or not events[0].startswith("backlight held off") or not events[1].startswith("first UI frame"):
        raise RuntimeError("Unconfirmed dark startup, missing light or incomplete handoff")
    first = re.fullmatch(r"first light (\d+)%", events[2])
    ready = re.fullmatch(r"ready mode=idle frames=(\d+) max interval=(\d+) ms", events[3])
    if not first or not ready:
        raise RuntimeError("Unexpected startup sequence or not on daytime face")
    if int(first[1]) > 5 or int(ready[1]) < 24 or int(ready[2]) > 100:
        raise RuntimeError("Check initial brightness or slow startup frames")
    time.sleep(6)
    after = health(port)
    for key in ("mode", "page", "alarms", "enabled", "rev", "volume"):
        if before[key] != after[key]:
            raise RuntimeError("Changed " + key)
    panel = command(port, "panel", "PANEL ")
    print(panel, flush=True)
    if not all(f"{key}=0" in panel.split() for key in ("overruns", "gaps", "corrections", "dropped", "stalls")):
        raise RuntimeError("Check panel counters")
    if not command(port, "cmp", "CMP ").startswith("0 pixels"):
        raise RuntimeError("Refresh differs from front buffer")
    print("PASS boot, settings and framebuffer", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    parser.add_argument("--cycles", type=int, choices=range(1, 11), default=1)
    parser.add_argument("--checked-revision", type=int,
                        help="Alarm revision manually verified to have no wakes due during testing")
    args = parser.parse_args()
    with devcon.open_port(args.port) as device:
        device.timeout = .1
        for i in range(args.cycles):
            restart(device, args.checked_revision)
