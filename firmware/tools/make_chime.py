"""Make the NOCTIS alarm chime for the assistant firmware: a soft two-note bell (A5 then E6),
at three loudness levels so the alarm can get louder without touching the user's volume setting
(changing that writes to flash every time).

Writes ai/xiaozhi-esp32/main/assets/common/noctis_chime_{1,2,3}.ogg as mono 16 kHz Opus with
60 ms frames, the format Xiaozhi plays. Needs ffmpeg. Run:  python tools/make_chime.py
"""
import math
import os
import struct
import subprocess
import tempfile
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "ai", "xiaozhi-esp32", "main", "assets", "common")
SR = 16000
LEVELS_DB = {1: -18.0, 2: -9.0, 3: -1.0}


def bell(t, f):
    """One bell strike: fundamental plus soft overtones, quick attack, long decay."""
    if t < 0:
        return 0.0
    env = min(1.0, t / 0.005) * math.exp(-t / 0.55)
    return env * (math.sin(2 * math.pi * f * t)
                  + 0.30 * math.sin(2 * math.pi * 2.0 * f * t) * math.exp(-t / 0.25)
                  + 0.12 * math.sin(2 * math.pi * 3.01 * f * t) * math.exp(-t / 0.15))


def chime():
    n = int(SR * 1.7)
    s = [bell(i / SR, 880.0) + 0.9 * bell(i / SR - 0.35, 1318.5) for i in range(n)]
    tail = int(SR * 0.15)                      # fade the last bit to silence
    for i in range(tail):
        s[n - tail + i] *= 1 - i / tail
    peak = max(abs(v) for v in s)
    return [v / peak for v in s]


def main():
    os.makedirs(OUT, exist_ok=True)
    base = chime()
    with tempfile.TemporaryDirectory() as tmp:
        for level, db in LEVELS_DB.items():
            gain = 10 ** (db / 20)
            wav = os.path.join(tmp, f"chime{level}.wav")
            with wave.open(wav, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(SR)
                w.writeframes(b"".join(struct.pack("<h", int(v * gain * 32767)) for v in base))
            out = os.path.join(OUT, f"noctis_chime_{level}.ogg")
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "libopus", "-b:a", "24k",
                            "-ac", "1", "-ar", str(SR), "-frame_duration", "60", out], check=True)
            print("wrote", out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    main()
