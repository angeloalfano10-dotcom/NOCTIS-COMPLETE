"""Bake the three supplied NOCTIS print STLs into interleaved SceneKit vertices."""
import math
from pathlib import Path
import struct
import sys

folder = Path(sys.argv[1])
target = Path(__file__).resolve().parents[1] / "App/NOCTIS/Resources/Enclosure.bin"
s, c = math.sin(math.radians(10)), math.cos(math.radians(10))

def place(part, x, y, z):
    # Local millimetres. The slanted seam ends at 33 mm behind the face.
    if part == "Back_Shell":
        return x, y + 45.72, z - 42.8
    if part == "Middle_Part":
        y += 1.32
        z += 15.4
    return x, 48.89 - c*y - s*z, 33.7 + s*y - c*z

def bake(part):
    raw = next(folder.glob(f"*{part}*.stl")).read_bytes()
    assert len(raw) == 84 + 50 * struct.unpack_from("<I", raw, 80)[0]
    points = []
    for tri in struct.iter_unpack("<12fH", raw[84:]):
        verts = [place(part, *tri[i:i+3]) for i in (3, 6, 9)]
        a,b,d = verts
        x,y,z = (v-u for u,v in zip(a,b))
        i,j,k = (v-u for u,v in zip(a,d))
        n = (y*k-z*j, z*i-x*k, x*j-y*i)
        length = math.hypot(*n)
        if length < 1e-8:
            continue
        axis = max(range(3), key=lambda h: abs(n[h]))
        for p in verts:
            points.append(struct.pack("<8f", *(v/10 for v in p), *(v/length for v in n),
                                      p[(axis+1)%3]/90, p[(axis+2)%3]/90))
    print(part, len(points)//3)
    return b"".join(points)

target.write_bytes(b"".join(bake(name) for name in ("Front_Shell","Middle_Part","Back_Shell")))
