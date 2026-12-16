#!/usr/bin/env python3
"""Draws the NOCTIS app icon: the two eyes of the device on a night sky, the same domes as the Android and iOS eyes.

    python3 Tools/icon/make_icon.py

Needs Pillow. Writes the three 1024 px images the asset catalog uses (any, dark, tinted) next to the catalog's Contents.json.
Drawn at 4x and shrunk, so the edges are smooth.
"""
import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "App", "NOCTIS", "Resources", "Assets.xcassets", "AppIcon.appiconset")
SIZE = 1024
S = 4  # supersampling


def lerp(a, b, t):
    return a + (b - a) * t


def hex_rgb(h):
    return ((h >> 16) & 255, (h >> 8) & 255, h & 255)


def vertical_gradient(size, top, bottom):
    w, h = size
    strip = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / (h - 1)
        strip.putpixel((0, y), tuple(round(lerp(top[i], bottom[i], t)) for i in range(3)))
    return strip.resize(size)


def radial(size, center, radius, color, alpha):
    """A soft round glow: `color` fading to nothing, as an RGBA layer."""
    w, h = size
    layer = Image.new("RGBA", size, color + (0,))
    mask = Image.new("L", size, 0)
    px = mask.load()
    cx, cy = center
    for y in range(h):
        for x in range(w):
            d = math.hypot(x - cx, y - cy) / radius
            if d < 1:
                v = (1 - d) ** 2
                px[x, y] = round(255 * alpha * v)
    layer.putalpha(mask)
    return layer


def dome_mask(size, x, y, w, h):
    """One eye: a round top and a tighter rounded base (the geometry of ui/Eyes.kt)."""
    top = min(w / 2, h * 0.62)
    bottom = min(w * 0.14, h * 0.3)
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    # round top: an ellipse of the top radii
    d.ellipse([x, y, x + w, y + 2 * top], fill=255)
    # body below it, with the lower corners rounded
    d.rounded_rectangle([x, y + top, x + w, y + h], radius=bottom, fill=255, corners=(False, False, True, True))
    d.rectangle([x, y + top, x + w, y + h - bottom], fill=255)
    return m


def eyes_mask(size, cx, cy, w):
    gap = w * 0.95
    h = w * 1.16
    m = Image.new("L", size, 0)
    for side in (-1, 1):
        ex = cx + side * (gap / 2 + w / 2) - w / 2
        m = ImageChops.lighter(m, dome_mask(size, ex, cy - h / 2, w, h))
    return m


def make(kind):
    n = SIZE * S
    size = (n, n)
    if kind == "any":
        img = vertical_gradient(size, hex_rgb(0x15111A), hex_rgb(0x0B0A0C)).convert("RGBA")
        img.alpha_composite(radial(size, (n * 0.5, n * 1.02), n * 0.78, hex_rgb(0xFFB36B), 0.20))
        img.alpha_composite(radial(size, (n * 0.12, n * -0.02), n * 0.62, hex_rgb(0x6F8CFF), 0.16))
    elif kind == "dark":
        img = vertical_gradient(size, hex_rgb(0x0E0C10), hex_rgb(0x050506)).convert("RGBA")
        img.alpha_composite(radial(size, (n * 0.5, n * 1.02), n * 0.72, hex_rgb(0xFFB36B), 0.10))
    else:  # tinted: the system colours it, so only light and dark matter
        img = Image.new("RGBA", size, (0, 0, 0, 255))

    cx, cy, w = n * 0.5, n * 0.505, n * 0.185
    mask = eyes_mask(size, cx, cy, w)

    if kind != "tinted":
        glow = mask.filter(ImageFilter.GaussianBlur(n * 0.035))
        glow_layer = Image.new("RGBA", size, hex_rgb(0xFFF1E0) + (0,))
        glow_layer.putalpha(glow.point(lambda v: int(v * 0.42)))
        img.alpha_composite(glow_layer)

    # the eyes: white, a touch warmer toward the base
    fill = vertical_gradient(size, (255, 255, 255), (238, 232, 224) if kind != "tinted" else (255, 255, 255)).convert("RGBA")
    fill.putalpha(mask)
    img.alpha_composite(fill)

    img = img.resize((SIZE, SIZE), Image.LANCZOS).convert("RGB")
    if kind == "tinted":
        img = img.convert("L").convert("RGB")
    return img


def main():
    os.makedirs(OUT, exist_ok=True)
    for kind, name in (("any", "icon-1024.png"), ("dark", "icon-1024-dark.png"), ("tinted", "icon-1024-tinted.png")):
        make(kind).save(os.path.join(OUT, name), optimize=True)
        print("wrote", name)
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        f.write("""{
  "images" : [
    { "filename" : "icon-1024.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "icon-1024-dark.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "tinted" } ], "filename" : "icon-1024-tinted.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
""")


if __name__ == "__main__":
    sys.exit(main())
