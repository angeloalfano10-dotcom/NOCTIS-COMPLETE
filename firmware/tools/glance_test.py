"""NOCTIS merge. USB test for an idle bench clock with no alarm or night session due."""
import argparse
import math
import statistics
import time

import devcon


def command(port, request, token):
    # NOCTIS merge: ESP log output and the dev console share a UART.
    # A missed diagnostic response can be queried again. Never replay a tap.
    try:
        return query(port, request, token)
    except TimeoutError:
        if request not in ("panel", "health", "cmp"):
            raise
        print(f"USB timeout on {request}, retrying read once", flush=True)
        return query(port, request, token)


def query(port, request, token):
    port.write((request + "\n").encode("ascii"))
    until = time.monotonic() + 4
    partial = bytearray()
    while time.monotonic() < until:
        partial.extend(port.readline())
        if not partial.endswith(b"\n"):
            continue
        line = partial.decode(errors="replace").strip()
        partial.clear()
        if "PERF REGRESSION" in line or "SCREEN " in line or "MEM internal" in line:
            print(line)
        if token in line:
            return line.partition(token)[2]
    raise TimeoutError(request)


def health(port):
    for _ in range(3):
        fields = command(port, "health", "HEALTH ").split()
        state = dict(field.split("=", 1) for field in fields if "=" in field)
        if {"mode", "alarms", "enabled", "rev", "volume", "stalls", "taps", "page", "tapms"} <= state.keys():
            return state
    raise RuntimeError("Incomplete health response or unsupported firmware")


def report(port):
    print("PANEL", command(port, "panel", "PANEL "), flush=True)


def exercise(port, cycles, compare=True):
    initial = health(port)
    if initial["mode"] != "idle" or "taps" not in initial:
        raise RuntimeError("Requires the rapid navigation build on the idle face")
    report(port)
    print("START", initial, flush=True)
    count = int(initial["taps"])
    pages = ("time", "weather", "calendar", "face")
    delays = {name: [] for name in pages}
    for cycle in range(cycles):
        for page, index in zip(pages, (0, 1, 2, -1)):
            command(port, "tap 240 240", "OK")
            time.sleep(0.104)  # 80 ms contact plus two input samples
            count += 1
            deadline = time.monotonic() + 0.45
            while True:
                current = health(port)
                for key in ("alarms", "enabled", "rev", "volume", "stalls"):
                    if current[key] != initial[key]:
                        raise RuntimeError(f"Unexpected change to {key}")
                if current["mode"] not in ("clock", "idle"):
                    raise RuntimeError("Another activity started")
                if int(current["taps"]) == count:
                    break
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"Cycle {cycle + 1}, missing frame for {page}")
                time.sleep(0.01)
            if int(current["page"]) != index:
                raise RuntimeError(f"Cycle {cycle + 1}, expected {page}, got page {current['page']}")
            delay = int(current["tapms"])
            delays[page].append(delay)
            if delay > 100 or cycle == 0:
                print(f"cycle {cycle + 1} {page} {delay} ms", flush=True)
            # Rotate the comparison through the four pages to cover real
            # animation frames, leaving most of the burst uninterrupted.
            if compare and cycle % 5 == 4 and pages[cycle // 5 % 4] == page:
                diff = command(port, "cmp", "CMP ")
                if not diff.startswith("0 pixels"):
                    raise RuntimeError(diff)
        if (cycle + 1) % 25 == 0:
            print(f"{4 * (cycle + 1)} taps, LVGL free {current['LVGL']}, largest {current['largest']}", flush=True)
            report(port)
    print("END", current, flush=True)
    report(port)
    delays["all"] = [ms for row in delays.values() for ms in row]
    for name, values in delays.items():
        p95 = sorted(values)[math.ceil(0.95 * len(values)) - 1]
        print(f"{name:9} {len(values):4} releases, median {statistics.median(values):g} ms, "
              f"p95 {p95} ms, max {max(values)} ms")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    parser.add_argument("--cycles", type=int, default=25)
    parser.add_argument("--timing-only", action="store_true", help="skip extra snapshot draws during the run")
    args = parser.parse_args()
    if not 1 <= args.cycles <= 250:
        parser.error("Use 1 to 250 cycles")
    with devcon.open_port(args.port) as serial_port:
        serial_port.timeout = 0.025
        exercise(serial_port, args.cycles, compare=not args.timing_only)
