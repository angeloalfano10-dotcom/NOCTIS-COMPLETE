"""Simulator only: the NOCTIS UI's fonts as C arrays (nx_ttf_0..3), as nx_theme.c expects off the board."""
import sys
src, out = sys.argv[1], sys.argv[2]
names = ["font_light", "font_regular", "font_medium", "font_semibold"]
with open(out, "w") as f:
    for i, n in enumerate(names):
        data = open(f"{src}/{n}.ttf", "rb").read()
        f.write(f"const unsigned char nx_ttf_{i}[] = {{\n")
        for k in range(0, len(data), 24):
            f.write(",".join(str(b) for b in data[k:k + 24]) + ",\n")
        f.write(f"}};\nconst unsigned nx_ttf_{i}_len = {len(data)};\n")
