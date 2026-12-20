#!/usr/bin/env python3
"""Generate ultra-detailed 4x-supersampled face FX art for NOCTIS OS idle weather & 1/40 rare Easter eggs.
Outputs nx/nx_fx_art.inc (RGB565A8 + A8 const flash arrays, included by nx/nx_face_fx.inc).
Zero CMake changes and 0 bytes of internal RAM / PSRAM.
"""
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter


BAYER4 = (
    (0, 8, 2, 10),
    (12, 4, 14, 6),
    (3, 11, 1, 9),
    (15, 7, 13, 5),
)


def rgb565a8_c(name: str, img: Image.Image) -> str:
    w, h = img.size
    px = img.convert("RGBA").tobytes()
    rgb_bytes = bytearray()
    a_bytes = bytearray()
    for y in range(h):
        for x in range(w):
            i = (y * w + x) * 4
            r, g, b, a = px[i], px[i + 1], px[i + 2], px[i + 3]
            # Tiny ordered dither removes RGB565 banding in smooth gradients!
            d = (BAYER4[y & 3][x & 3] - 7.5) * 0.45
            r = max(0, min(255, int(r + d)))
            g = max(0, min(255, int(g + d * 0.6)))
            b = max(0, min(255, int(b + d)))
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            rgb_bytes.append(v & 0xFF)
            rgb_bytes.append((v >> 8) & 0xFF)
            a_bytes.append(a)
    data = bytes(rgb_bytes) + bytes(a_bytes)
    lines = [f"static const uint8_t nx_fx_map_{name}[{len(data)}] = {{"]
    for i in range(0, len(data), 16):
        lines.append("  " + ",".join(f"{b:3d}" for b in data[i : i + 16]) + ",")
    lines.append("};")
    lines.append(
        f"static const lv_image_dsc_t nx_fx_dsc_{name} = {{\n"
        f"  .header = {{ .magic = LV_IMAGE_HEADER_MAGIC, .cf = LV_COLOR_FORMAT_RGB565A8, .w = {w}, .h = {h}, .stride = {w * 2} }},\n"
        f"  .data_size = {len(data)}, .data = nx_fx_map_{name},\n"
        f"}};"
    )
    return "\n".join(lines)


def a8_c(name: str, img: Image.Image) -> str:
    w, h = img.size
    data = img.convert("L").tobytes()
    lines = [f"static const uint8_t nx_fx_map_{name}[{len(data)}] = {{"]
    for i in range(0, len(data), 16):
        lines.append("  " + ",".join(f"{b:3d}" for b in data[i : i + 16]) + ",")
    lines.append("};")
    lines.append(
        f"static const lv_image_dsc_t nx_fx_dsc_{name} = {{\n"
        f"  .header = {{ .magic = LV_IMAGE_HEADER_MAGIC, .cf = LV_COLOR_FORMAT_A8, .w = {w}, .h = {h}, .stride = {w} }},\n"
        f"  .data_size = {len(data)}, .data = nx_fx_map_{name},\n"
        f"}};"
    )
    return "\n".join(lines)


def smooth_poly(pts, steps=5):
    out = []
    n = len(pts)
    for i in range(n):
        p0, p1, p2 = pts[(i - 1) % n], pts[i], pts[(i + 1) % n]
        q0x, q0y = (p0[0] + p1[0]) * 0.5, (p0[1] + p1[1]) * 0.5
        q2x, q2y = (p1[0] + p2[0]) * 0.5, (p1[1] + p2[1]) * 0.5
        for k in range(steps):
            t = k / steps
            a, b, c = (1 - t) ** 2, 2 * (1 - t) * t, t ** 2
            out.append((a * q0x + b * p1[0] + c * q2x, a * q0y + b * p1[1] + c * q2y))
    return out


def make_shades() -> Image.Image:
    """Iconic sculpted Wayfarer sunglasses (252x104) — full coverage over eyes with zero poke-out!"""
    W, H = 252, 104
    S = 4
    w, h = W * S, H * S
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def frame_poly(cx: float, sign: float):
        inner = cx - sign * 51 * S
        outer = cx + sign * 58 * S
        pts = [
            (inner, 13 * S),
            ((inner + outer) * 0.5, 8 * S),
            (outer, 6 * S),
            (outer + sign * 2 * S, 28 * S),
            (outer - sign * 4 * S, 64 * S),
            (outer - sign * 18 * S, 96 * S),
            (inner + sign * 14 * S, 94 * S),
            (inner - sign * 1 * S, 56 * S),
        ]
        return smooth_poly(pts)

    def lens_poly(cx: float, sign: float):
        inner = cx - sign * 42 * S
        outer = cx + sign * 47 * S
        pts = [
            (inner, 22 * S),
            ((inner + outer) * 0.5, 19 * S),
            (outer, 17 * S),
            (outer - sign * 3 * S, 56 * S),
            (outer - sign * 14 * S, 85 * S),
            (inner + sign * 11 * S, 83 * S),
            (inner + sign * 1 * S, 54 * S),
        ]
        return smooth_poly(pts)

    # Outer sleek temples
    d.rounded_rectangle([0, 12 * S, 24 * S, 28 * S], radius=4 * S, fill=(26, 28, 40, 255))
    d.rounded_rectangle([w - 24 * S, 12 * S, w, 28 * S], radius=4 * S, fill=(26, 28, 40, 255))
    # Sculpted curved nose bridge
    d.polygon(
        [(104 * S, 14 * S), (148 * S, 14 * S), (148 * S, 30 * S), (134 * S, 26 * S), (118 * S, 26 * S), (104 * S, 30 * S)],
        fill=(30, 32, 46, 255),
    )
    d.line([(108 * S, 16 * S), (144 * S, 16 * S)], fill=(134, 142, 176, 235), width=3 * S)

    # Glossy obsidian outer frames with crisp upper bevel highlight
    for cx, sign in ((67 * S, -1.0), (185 * S, 1.0)):
        fp = frame_poly(cx, sign)
        d.polygon(fp, fill=(24, 26, 38, 255))
        rim = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        ImageDraw.Draw(rim).polygon(fp, outline=(138, 146, 182, 230), width=3 * S)
        rm = rim.load()
        for yy in range(h):
            fade = max(0.0, 1.0 - yy / (h * 0.65))
            for xx in range(w):
                r, g, b, a = rm[xx, yy]
                if a:
                    rm[xx, yy] = (r, g, b, int(a * fade * 0.85))
        img = Image.alpha_composite(img, rim)
        d = ImageDraw.Draw(img)

    # Signature silver Wayfarer hinge rivets
    for rx in (15 * S, 237 * S):
        d.rounded_rectangle([rx - 4 * S, 18 * S, rx + 4 * S, 22 * S], radius=2 * S, fill=(228, 234, 246, 255))

    # Rich smoked gradient lenses with soft internal eye glow & crisp diagonal sheen
    for cx, sign in ((67 * S, -1.0), (185 * S, 1.0)):
        lp = lens_poly(cx, sign)
        mask = Image.new("L", (w, h), 0)
        ImageDraw.Draw(mask).polygon(lp, fill=255)
        lens = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        dl = ImageDraw.Draw(lens)
        for yy in range(14 * S, 89 * S):
            t = (yy - 14 * S) / (75 * S)
            r = int(12 + 28 * t)
            g = int(18 + 30 * t)
            b = int(34 + 44 * t)
            a = int(206 + 38 * (1.0 - t))
            dl.line([(0, yy), (w, yy)], fill=(r, g, b, a))
        # Diagonal glossy reflection stripes
        glint = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        dg = ImageDraw.Draw(glint)
        bx = cx - 18 * S
        dg.polygon(
            [(bx, 8 * S), (bx + 15 * S, 8 * S), (bx - 24 * S, 92 * S), (bx - 39 * S, 92 * S)],
            fill=(255, 255, 255, 118),
        )
        dg.polygon(
            [(bx + 23 * S, 8 * S), (bx + 29 * S, 8 * S), (bx - 10 * S, 92 * S), (bx - 16 * S, 92 * S)],
            fill=(210, 234, 255, 76),
        )
        lens = Image.alpha_composite(lens, glint)
        # Subtle warm amber horizon kiss at lower rim
        warm = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        ImageDraw.Draw(warm).ellipse([cx - 38 * S, 56 * S, cx + 48 * S, 102 * S], fill=(255, 186, 92, 48))
        warm = warm.filter(ImageFilter.GaussianBlur(radius=6 * S))
        lens = Image.alpha_composite(lens, warm)

        ipx, lpx, mpx = img.load(), lens.load(), mask.load()
        for yy in range(14 * S, 90 * S):
            for xx in range(w):
                m = mpx[xx, yy]
                if m > 0:
                    lr, lg, lb, la = lpx[xx, yy]
                    if m >= 250:
                        ipx[xx, yy] = (lr, lg, lb, la)
                    else:
                        fr = m / 255.0
                        or_, og, ob, oa = ipx[xx, yy]
                        ipx[xx, yy] = (
                            int(or_ * (1 - fr) + lr * fr),
                            int(og * (1 - fr) + lg * fr),
                            int(ob * (1 - fr) + lb * fr),
                            int(oa * (1 - fr) + la * fr),
                        )
    return img.resize((W, H), Image.Resampling.LANCZOS)


def make_sun_glow() -> Image.Image:
    """Silky smooth radial golden sun glow (176x176, quarter-circle corner anchor) — zero banding!"""
    W = 176
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    px = img.load()
    for y in range(W):
        for x in range(W):
            dx = (W - 1 - x) / float(W)
            dy = y / float(W)
            d = math.sqrt(dx * dx + dy * dy)
            if d >= 1.0:
                continue
            f = (1.0 - d)
            f3 = f * f * f
            # Warm white-gold core fading gracefully into soft amber-orange
            r = int(255)
            g = int(170 + 75 * (f * f))
            b = int(72 + 130 * (f * f * f))
            a = int(min(255.0, 215.0 * f3 + 35.0 * (f ** 6)))
            px[x, y] = (r, g, b, a)
    return img


def make_cloud(dark: bool) -> Image.Image:
    """Lush volumetric layered puffy cloud (184x76)."""
    W, H = 184, 76
    S = 4
    w, h = W * S, H * S
    base = Image.new("L", (w, h), 0)
    db = ImageDraw.Draw(base)
    for cx, cy, r in ((46, 48, 22), (76, 36, 26), (110, 32, 28), (140, 46, 22), (92, 52, 20)):
        db.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], fill=255)
    db.rounded_rectangle([38 * S, 42 * S, 148 * S, 68 * S], radius=12 * S, fill=255)
    mask = base.filter(ImageFilter.GaussianBlur(radius=1.2 * S))

    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    opx, mpx = out.load(), mask.load()
    for yy in range(h):
        t = max(0.0, min(1.0, (yy - 8 * S) / (60 * S)))
        if dark:
            r, g, b, max_a = int(96 * (1 - t) + 26 * t), int(112 * (1 - t) + 32 * t), int(146 * (1 - t) + 52 * t), 240
        else:
            r, g, b, max_a = int(206 * (1 - t) + 86 * t), int(218 * (1 - t) + 98 * t), int(238 * (1 - t) + 124 * t), 228
        for xx in range(w):
            mv = mpx[xx, yy]
            if mv > 0:
                opx[xx, yy] = (r, g, b, (mv * max_a) // 255)

    hi = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dh = ImageDraw.Draw(hi)
    hc = (164, 186, 224, 92) if dark else (255, 255, 255, 118)
    for cx, cy, r in ((74, 24, 18), (108, 19, 21), (138, 36, 14)):
        dh.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], fill=hc)
    hi = hi.filter(ImageFilter.GaussianBlur(radius=4 * S))
    hpx = hi.load()
    for yy in range(h):
        for xx in range(w):
            mv = mpx[xx, yy]
            if mv > 20:
                hr, hg, hb, ha = hpx[xx, yy]
                if ha:
                    fa = (ha * mv) / (255.0 * 255.0)
                    or_, og, ob, oa = opx[xx, yy]
                    opx[xx, yy] = (
                        min(255, int(or_ * (1 - fa) + hr * fa)),
                        min(255, int(og * (1 - fa) + hg * fa)),
                        min(255, int(ob * (1 - fa) + hb * fa)),
                        oa,
                    )
    return out.resize((W, H), Image.Resampling.LANCZOS)


def make_drop() -> Image.Image:
    """Sleek slanted diagonal raindrop streak (12x28) — faded tail, bright crisp head!"""
    W, H = 12, 28
    S = 4
    w, h = W * S, H * S
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = img.load()
    # Line from top-right (10, 2) down-left to (2, 25)
    x0, y0 = 9.5 * S, 1.5 * S
    x1, y1 = 2.5 * S, 25.5 * S
    dx, dy = x1 - x0, y1 - y0
    l2 = dx * dx + dy * dy
    for y in range(h):
        for x in range(w):
            t = max(0.0, min(1.0, ((x - x0) * dx + (y - y0) * dy) / l2))
            cx, cy = x0 + t * dx, y0 + t * dy
            dist = math.hypot(x - cx, y - cy)
            rad = (0.7 + 1.05 * t) * S
            if dist <= rad:
                edge = max(0.0, min(1.0, (rad - dist) / (0.65 * S)))
                a = int(edge * (0.12 + 0.88 * (t ** 1.4)) * 245)
                px[x, y] = (152, 218, 255, a)
    return img.resize((W, H), Image.Resampling.LANCZOS)


def make_tear() -> Image.Image:
    """Crisp tapered glossy teardrop (20x30) with specular shine highlight!"""
    W, H = 20, 30
    S = 4
    w, h = W * S, H * S
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    mask = Image.new("L", (w, h), 0)
    dm = ImageDraw.Draw(mask)
    pts = []
    for i in range(120):
        t = 2.0 * math.pi * i / 120.0
        # Classic teardrop parametric curve
        x = w * 0.5 + math.sin(t) * (0.5 - 0.5 * math.cos(t)) * w * 0.62
        y = h * 0.14 - math.cos(t) * h * 0.38 + h * 0.38
        pts.append((x, y))
    dm.polygon(pts, fill=255)
    mpx, opx = mask.load(), img.load()
    for y in range(h):
        t = y / float(h)
        r = int(120 * (1 - t) + 60 * t)
        g = int(214 * (1 - t) + 172 * t)
        b = int(255)
        for x in range(w):
            mv = mpx[x, y]
            if mv > 0:
                opx[x, y] = (r, g, b, (mv * 242) // 255)
    # Glossy white highlight dot on lower-left belly
    hi = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(hi).ellipse([5.2 * S, 16.5 * S, 9.2 * S, 22.0 * S], fill=(255, 255, 255, 210))
    hi = hi.filter(ImageFilter.GaussianBlur(radius=0.8 * S))
    img = Image.alpha_composite(img, hi)
    return img.resize((W, H), Image.Resampling.LANCZOS)


def make_sigh() -> Image.Image:
    """Delicate soft cartoon sigh puff (42x28)."""
    W, H = 42, 28
    S = 4
    w, h = W * S, H * S
    img = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(img)
    for cx, cy, r in ((12, 17, 7), (22, 12, 9), (31, 16, 7), (21, 19, 6)):
        d.ellipse([(cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S], fill=255)
    img = img.filter(ImageFilter.GaussianBlur(radius=1.8 * S))
    return img.resize((W, H), Image.Resampling.LANCZOS)


def make_heart() -> Image.Image:
    W, H = 68, 62
    S = 4
    w, h = W * S, H * S
    img = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(img)
    pts = []
    for i in range(180):
        t = 2.0 * math.pi * i / 180.0
        x = 16.0 * (math.sin(t) ** 3)
        y = -(13.0 * math.cos(t) - 5.0 * math.cos(2 * t) - 2.0 * math.cos(3 * t) - math.cos(4 * t))
        pts.append((w * 0.5 + x * (w / 36.0), h * 0.46 + y * (h / 34.0)))
    d.polygon(pts, fill=255)
    return img.resize((W, H), Image.Resampling.LANCZOS)


def make_star() -> Image.Image:
    """Razor-sharp concave 4-point Apple/AI sparkle star (64x64) — NEVER a chunky '+' sign!"""
    W = 64
    S = 4
    w = W * S
    img = Image.new("L", (w, w), 0)
    d = ImageDraw.Draw(img)
    cx = cy = w * 0.5
    R = w * 0.48
    k = w * 0.085  # sharp concave waist -> unmistakably sleek sparkle!
    pts = []
    anchors = [(0, -R), (k, -k), (R, 0), (k, k), (0, R), (-k, k), (-R, 0), (-k, -k)]
    # Quadratic Bezier curve connecting each tip smoothly through concave control waist
    tips = [(cx, cy - R), (cx + R, cy), (cx, cy + R), (cx - R, cy)]
    waists = [(cx + k, cy - k), (cx + k, cy + k), (cx - k, cy + k), (cx - k, cy - k)]
    for i in range(4):
        p0 = tips[i]
        pc = waists[i]
        p2 = tips[(i + 1) % 4]
        for s in range(28):
            t = s / 28.0
            a, b, c = (1 - t) ** 2, 2 * (1 - t) * t, t ** 2
            pts.append((a * p0[0] + b * pc[0] + c * p2[0], a * p0[1] + b * pc[1] + c * p2[1]))
    d.polygon(pts, fill=255)
    return img.resize((W, W), Image.Resampling.LANCZOS)


def make_spiral() -> Image.Image:
    W = 68
    S = 4
    w = W * S
    img = Image.new("L", (w, w), 0)
    d = ImageDraw.Draw(img)
    cx = cy = w * 0.5
    pts = []
    turns, steps = 3.1, 220
    for i in range(steps + 1):
        t = i / steps
        ang = t * turns * 2.0 * math.pi
        rad = t * w * 0.42
        pts.append((cx + rad * math.cos(ang), cy + rad * math.sin(ang)))
    sw = int(5.4 * S)
    for i in range(len(pts) - 1):
        d.line([pts[i], pts[i + 1]], fill=255, width=sw)
    for x, y in (pts[0], pts[-1]):
        r = sw * 0.5
        d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    return img.resize((W, W), Image.Resampling.LANCZOS)


def make_meteor() -> Image.Image:
    """Continuous silky glowing shooting-star comet streak (176x52) — zero breadcrumb dots!"""
    W, H = 176, 52
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    hx, hy = W - 24.0, 14.0
    tx, ty = 6.0, H - 10.0
    dx, dy = hx - tx, hy - ty
    l2 = dx * dx + dy * dy
    for y in range(H):
        for x in range(W):
            t = ((x - tx) * dx + (y - ty) * dy) / l2
            if t < 0.0 or t > 1.15:
                continue
            tc = min(1.0, t)
            cx, cy = tx + tc * dx, ty + tc * dy
            dist = math.hypot(x - cx, y - cy)
            # Soft glowing tapered tail widening toward bright comet head
            w_rad = 1.0 + 7.5 * (tc ** 1.7)
            tail = max(0.0, 1.0 - dist / w_rad)
            tail_a = (tail ** 1.8) * (tc ** 1.55) * 235.0
            # Head bloom
            hd = math.hypot(x - hx, y - hy)
            head_glow = max(0.0, 1.0 - hd / 20.0) ** 2.4 * 240.0
            a = min(255.0, max(tail_a, head_glow))
            if a < 1.5:
                continue
            # Color gradient: cyan wispy tail -> warm amber mid -> pure white-gold hot core
            if tc < 0.55:
                u = tc / 0.55
                r = int(96 * (1 - u) + 255 * u)
                g = int(218 * (1 - u) + 230 * u)
                b = int(255 * (1 - u) + 168 * u)
            else:
                u = (tc - 0.55) / 0.45
                r = 255
                g = int(230 * (1 - u) + 255 * u)
                b = int(168 * (1 - u) + 245 * u)
            if head_glow > tail_a:
                hf = min(1.0, head_glow / 180.0)
                r = int(r * (1 - hf) + 255 * hf)
                g = int(g * (1 - hf) + 250 * hf)
                b = int(b * (1 - hf) + 235 * hf)
            px[x, y] = (r, g, b, int(a))
    # Crisp 4-point mini sparkle right on comet head
    sp = make_star().resize((26, 26), Image.Resampling.LANCZOS)
    sp_rgba = Image.new("RGBA", (26, 26), (255, 255, 245, 0))
    sp_rgba.putalpha(sp)
    img.alpha_composite(sp_rgba, (int(hx - 13), int(hy - 13)))
    return img


def make_blush() -> Image.Image:
    """Soft feathered warm rosy-coral cheek blush glow (64x36)."""
    W, H = 64, 36
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    for y in range(H):
        for x in range(W):
            dx = (x - W * 0.5) / (W * 0.48)
            dy = (y - H * 0.5) / (H * 0.48)
            d = math.sqrt(dx * dx + dy * dy)
            if d >= 1.0:
                continue
            f = (1.0 - d)
            a = int((f ** 1.9) * 205.0)
            px[x, y] = (255, 118, 138, a)
    return img


def make_bolt() -> Image.Image:
    W, H = 40, 68
    S = 4
    w, h = W * S, H * S
    img = Image.new("L", (w, h), 0)
    ImageDraw.Draw(img).polygon(
        [(24 * S, 2 * S), (6 * S, 36 * S), (19 * S, 36 * S), (13 * S, 66 * S), (35 * S, 28 * S), (21 * S, 28 * S)],
        fill=255,
    )
    return img.resize((W, H), Image.Resampling.LANCZOS)


def main():
    chunks = ["/* Auto-generated by tools/gen_nx_fx.py — 4x-supersampled face FX sprites (flash only). */", ""]
    for fn, args, name, is_rgb in [
        (make_shades, (), "shades", True),
        (make_sun_glow, (), "sun_glow", True),
        (make_cloud, (False,), "cloud", True),
        (make_cloud, (True,), "cloud_dark", True),
        (make_drop, (), "drop", True),
        (make_tear, (), "tear", True),
        (make_sigh, (), "sigh", False),
        (make_heart, (), "heart", False),
        (make_star, (), "star", False),
        (make_spiral, (), "spiral", False),
        (make_meteor, (), "meteor", True),
        (make_blush, (), "blush", True),
        (make_bolt, (), "bolt", False),
    ]:
        im = fn(*args)
        chunks.append(rgb565a8_c(name, im) if is_rgb else a8_c(name, im))
        chunks.append("")
    dest = Path(__file__).resolve().parent.parent / "nx" / "nx_fx_art.inc"
    dest.write_text("\n".join(chunks), encoding="utf-8")
    print(f"Wrote {dest} ({dest.stat().st_size // 1024} KB text)")


if __name__ == "__main__":
    main()
