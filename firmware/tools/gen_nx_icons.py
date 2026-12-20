#!/usr/bin/env python3
"""Generate ultra-clean, Lucide/SF-Symbols-grade anti-aliased LVGL A8 icons for NOCTIS OS.
Outputs nx/nx_icons.inc (included by nx/nx_theme.c; zero CMake changes required).
Renders at 4x supersampling (112x112 -> 28x28 LANCZOS) for razor-sharp RGB565 edges.
"""
import math
from pathlib import Path
from PIL import Image, ImageDraw

SZ = 28          # canonical crisp icon bitmap size (scaled cleanly via lv_image_set_scale)
SS = 4           # 4x supersampling
W = SZ * SS      # 112
SCALE = W / 24.0 # 24x24 design grid
SW = 1.9         # uniform refined stroke width (in 24-grid units)


def p(x, y):
    return (x * SCALE, y * SCALE)


def sw_px(mult=1.0):
    return max(2, int(round(SW * mult * SCALE)))


def stroke_line(d, pts, mult=1.0, closed=False):
    width = sw_px(mult)
    r = width / 2.0
    ppts = [p(x, y) for x, y in pts]
    if closed and len(ppts) > 2:
        ppts.append(ppts[0])
    for i in range(len(ppts) - 1):
        d.line([ppts[i], ppts[i + 1]], fill=255, width=width)
    for x, y in ppts:
        d.ellipse([x - r, y - r, x + r, y + r], fill=255)


def stroke_arc(d, cx, cy, rad, a0_deg, a1_deg, mult=1.0, steps=48):
    pts = []
    for i in range(steps + 1):
        a = math.radians(a0_deg + (a1_deg - a0_deg) * i / steps)
        pts.append((cx + rad * math.cos(a), cy + rad * math.sin(a)))
    stroke_line(d, pts, mult=mult)


def stroke_circle(d, cx, cy, rad, mult=1.0):
    width = sw_px(mult)
    x0, y0 = p(cx - rad - SW * mult * 0.5, cy - rad - SW * mult * 0.5)
    x1, y1 = p(cx + rad + SW * mult * 0.5, cy + rad + SW * mult * 0.5)
    d.ellipse([x0, y0, x1, y1], outline=255, width=width)


def fill_circle(d, cx, cy, rad, val=255):
    x0, y0 = p(cx - rad, cy - rad)
    x1, y1 = p(cx + rad, cy + rad)
    d.ellipse([x0, y0, x1, y1], fill=val)


def fill_rrect(d, x0, y0, x1, y1, r, val=255):
    a0, b0 = p(x0, y0)
    a1, b1 = p(x1, y1)
    d.rounded_rectangle([a0, b0, a1, b1], radius=r * SCALE, fill=val)


def stroke_rrect(d, x0, y0, x1, y1, r, mult=1.0):
    width = sw_px(mult)
    a0, b0 = p(x0, y0)
    a1, b1 = p(x1, y1)
    d.rounded_rectangle([a0, b0, a1, b1], radius=r * SCALE, outline=255, width=width)


def new_canvas():
    img = Image.new("L", (W, W), 0)
    return img, ImageDraw.Draw(img)


def ic_alarm():
    img, d = new_canvas()
    # Clean Lucide alarm-clock: crisp circle, arched ears, delicate legs, hands
    stroke_circle(d, 12, 13, 7.2, 0.95)
    stroke_line(d, [(12, 9.2), (12, 13.0), (14.4, 14.5)], 0.9)
    stroke_line(d, [(5.2, 3.2), (2.6, 5.8)], 0.95)
    stroke_line(d, [(18.8, 3.2), (21.4, 5.8)], 0.95)
    stroke_line(d, [(6.4, 18.8), (4.6, 20.8)], 0.95)
    stroke_line(d, [(17.6, 18.8), (19.4, 20.8)], 0.95)
    return img


def ic_bed():
    img, d = new_canvas()
    stroke_line(d, [(3, 7), (3, 19)], 0.95)
    stroke_line(d, [(21, 11), (21, 19)], 0.95)
    stroke_line(d, [(3, 15.5), (21, 15.5)], 0.95)
    stroke_line(d, [(3, 11), (19.2, 11)], 0.9)
    stroke_rrect(d, 5.2, 8.2, 9.6, 11.0, 1.1, 0.85)
    return img


def ic_moon():
    img, d = new_canvas()
    # Refined SF/Lucide crescent via smooth high-res mask subtraction (no chunky circles!)
    outer = Image.new("L", (W, W), 0)
    do = ImageDraw.Draw(outer)
    fill_circle(do, 12.2, 12.0, 8.0)
    cut = Image.new("L", (W, W), 0)
    dc = ImageDraw.Draw(cut)
    fill_circle(dc, 16.4, 8.2, 6.7)
    # Build crisp outlined-or-solid sleek crescent (stroke-matched optical weight!)
    opx = outer.load()
    cpx = cut.load()
    npx = img.load()
    for y in range(W):
        for x in range(W):
            v = opx[x, y] - cpx[x, y]
            npx[x, y] = v if v > 0 else 0
    return img


def ic_bell():
    img, d = new_canvas()
    # Classic Lucide bell outline
    stroke_arc(d, 12, 9.2, 5.2, 180, 360, 0.95)
    stroke_line(d, [(6.8, 9.2), (6.8, 12.6), (4.6, 16.6), (19.4, 16.6), (17.2, 12.6), (17.2, 9.2)], 0.95)
    stroke_arc(d, 12, 18.0, 2.1, 18, 162, 0.95)
    return img


def ic_off():
    img = ic_bell()
    d = ImageDraw.Draw(img)
    # Clean diagonal slash with halo gap
    stroke_line(d, [(3.5, 3.5), (20.5, 20.5)], 1.65)
    d2 = ImageDraw.Draw(img)
    w0 = sw_px(1.9)
    p0, p1 = p(3.5, 3.5), p(20.5, 20.5)
    # erase slightly under slash for clean Lucide cross-over gap
    img_gap = Image.new("L", (W, W), 0)
    dg = ImageDraw.Draw(img_gap)
    stroke_line(dg, [(3.5, 3.5), (20.5, 20.5)], 2.15)
    bell = ic_bell()
    bpx, gpx = bell.load(), img_gap.load()
    out = Image.new("L", (W, W), 0)
    opx = out.load()
    for y in range(W):
        for x in range(W):
            opx[x, y] = 0 if gpx[x, y] > 90 else bpx[x, y]
    do = ImageDraw.Draw(out)
    stroke_line(do, [(3.6, 3.6), (20.4, 20.4)], 0.95)
    return out


def ic_check():
    img, d = new_canvas()
    stroke_line(d, [(4.8, 12.6), (9.6, 17.4), (19.4, 7.2)], 1.2)
    return img


def ic_sun():
    img, d = new_canvas()
    # Sleek SF/Lucide sun: crisp refined ring + balanced thin rays
    stroke_circle(d, 12, 12, 4.0, 0.92)
    for i in range(8):
        a = math.radians(i * 45.0)
        x0, y0 = 12 + 6.9 * math.cos(a), 12 + 6.9 * math.sin(a)
        x1, y1 = 12 + 9.4 * math.cos(a), 12 + 9.4 * math.sin(a)
        stroke_line(d, [(x0, y0), (x1, y1)], 0.9)
    return img


def ic_cal():
    img, d = new_canvas()
    stroke_rrect(d, 3.6, 5.2, 20.4, 20.0, 2.6, 0.95)
    stroke_line(d, [(3.6, 10.0), (20.4, 10.0)], 0.9)
    stroke_line(d, [(8.2, 3.0), (8.2, 6.4)], 0.95)
    stroke_line(d, [(15.8, 3.0), (15.8, 6.4)], 0.95)
    return img


def ic_home():
    img, d = new_canvas()
    stroke_line(d, [(3.5, 10.8), (12.0, 3.8), (20.5, 10.8)], 0.95)
    stroke_line(d, [(5.8, 9.6), (5.8, 19.6), (18.2, 19.6), (18.2, 9.6)], 0.95)
    stroke_line(d, [(10.0, 19.6), (10.0, 14.2), (14.0, 14.2), (14.0, 19.6)], 0.85)
    return img


def ic_dots():
    img, d = new_canvas()
    for cx in (5.5, 12.0, 18.5):
        fill_circle(d, cx, 12.0, 1.8)
    return img


def ic_speaker():
    img, d = new_canvas()
    # Sleek Lucide Volume2: crisp tapered speaker polygon + balanced circular sound waves
    stroke_line(
        d,
        [(3.2, 9.4), (7.2, 9.4), (11.6, 5.4), (11.6, 18.6), (7.2, 14.6), (3.2, 14.6)],
        0.92,
        closed=True,
    )
    stroke_arc(d, 11.4, 12.0, 4.1, -46, 46, 0.92)
    stroke_arc(d, 11.4, 12.0, 7.6, -48, 48, 0.92)
    return img


def ic_wifi():
    img, d = new_canvas()
    # Balanced SF-style Wi-Fi concentric arcs centered at base dot
    stroke_arc(d, 12, 18.4, 11.8, 224, 316, 0.98)
    stroke_arc(d, 12, 18.4, 7.9, 224, 316, 0.98)
    stroke_arc(d, 12, 18.4, 4.1, 222, 318, 0.98)
    fill_circle(d, 12, 18.4, 1.45)
    return img


def ic_arrow_r():
    img, d = new_canvas()
    stroke_line(d, [(9.2, 5.4), (15.8, 12.0), (9.2, 18.6)], 1.1)
    return img


def ic_arrow_l():
    img, d = new_canvas()
    stroke_line(d, [(14.8, 5.4), (8.2, 12.0), (14.8, 18.6)], 1.1)
    return img


def ic_timer():
    img, d = new_canvas()
    # Crisp Lucide Timer: refined circle, crown stem + cap, angled hand
    stroke_circle(d, 12, 13.6, 7.1, 0.95)
    stroke_line(d, [(9.4, 3.0), (14.6, 3.0)], 0.95)
    stroke_line(d, [(12.0, 3.0), (12.0, 6.2)], 0.9)
    stroke_line(d, [(12.0, 13.6), (15.4, 10.2)], 0.95)
    stroke_line(d, [(18.2, 6.8), (19.6, 8.2)], 0.9)
    return img


def ic_cloud():
    img, d = new_canvas()
    # Sleek Lucide CloudSun: delicate sun arc tucked behind a crisp smooth cloud outline
    stroke_arc(d, 15.8, 8.2, 3.0, -145, 72, 0.85)
    stroke_line(d, [(15.8, 2.8), (15.8, 3.7)], 0.85)
    stroke_line(d, [(20.0, 4.4), (19.3, 5.1)], 0.85)
    stroke_line(d, [(21.2, 8.2), (20.3, 8.2)], 0.85)
    # Build cloud mask with clean knockout so sun never bleeds inside the cloud
    cloud_fill = Image.new("L", (W, W), 0)
    dcf = ImageDraw.Draw(cloud_fill)
    fill_circle(dcf, 10.6, 11.4, 4.8)
    fill_circle(dcf, 7.0, 15.1, 3.6)
    fill_circle(dcf, 15.0, 15.1, 3.6)
    fill_rrect(dcf, 7.0, 11.5, 15.0, 18.7, 0.4)
    ipx, fpx = img.load(), cloud_fill.load()
    for y in range(W):
        for x in range(W):
            if fpx[x, y] > 90:
                ipx[x, y] = 0
    # Crisp uniform cloud stroke
    stroke_arc(d, 10.6, 11.4, 4.4, 178, 338, 0.92)
    stroke_arc(d, 7.0, 15.1, 3.3, 90, 265, 0.92)
    stroke_arc(d, 15.0, 15.1, 3.3, -95, 90, 0.92)
    stroke_line(d, [(7.0, 18.4), (15.0, 18.4)], 0.92)
    return img


def ic_stopwatch():
    img, d = new_canvas()
    # Sleek Lucide Stopwatch: crisp ring, top crown button, side lap pusher, precise dial hand + center dot
    stroke_circle(d, 12.0, 13.4, 7.0, 0.92)
    stroke_line(d, [(9.5, 3.2), (14.5, 3.2)], 0.92)
    stroke_line(d, [(12.0, 3.2), (12.0, 6.2)], 0.9)
    stroke_line(d, [(17.6, 7.2), (19.6, 5.2)], 0.9)
    stroke_line(d, [(12.0, 13.4), (12.0, 9.2)], 0.9)
    stroke_line(d, [(12.0, 13.4), (15.4, 13.4)], 0.9)
    fill_circle(d, 12.0, 13.4, 1.35)
    return img


def ic_plus():
    img, d = new_canvas()
    stroke_line(d, [(5.0, 12.0), (19.0, 12.0)], 1.1)
    stroke_line(d, [(12.0, 5.0), (12.0, 19.0)], 1.1)
    return img


def ic_sliders():
    img, d = new_canvas()
    # Clean Lucide SlidersHorizontal: crisp rails with gap around hollow circle knobs
    rows = [(7.0, 9.0), (12.0, 15.2), (17.0, 10.4)]
    r = 2.0
    for y, kx in rows:
        if kx - r - 0.6 > 3.6:
            stroke_line(d, [(3.6, y), (kx - r - 0.4, y)], 0.9)
        if kx + r + 0.6 < 20.4:
            stroke_line(d, [(kx + r + 0.4, y), (20.4, y)], 0.9)
        stroke_circle(d, kx, y, r, 0.9)
    return img


ICONS = [
    ("NX_IC_ALARM", ic_alarm),
    ("NX_IC_BED", ic_bed),
    ("NX_IC_MOON", ic_moon),
    ("NX_IC_BELL", ic_bell),
    ("NX_IC_OFF", ic_off),
    ("NX_IC_CHECK", ic_check),
    ("NX_IC_SUN", ic_sun),
    ("NX_IC_CAL", ic_cal),
    ("NX_IC_HOME", ic_home),
    ("NX_IC_DOTS", ic_dots),
    ("NX_IC_SPEAKER", ic_speaker),
    ("NX_IC_WIFI", ic_wifi),
    ("NX_IC_ARROW_R", ic_arrow_r),
    ("NX_IC_ARROW_L", ic_arrow_l),
    ("NX_IC_TIMER", ic_timer),
    ("NX_IC_CLOUD", ic_cloud),
    ("NX_IC_STOPWATCH", ic_stopwatch),
    ("NX_IC_PLUS", ic_plus),
    ("NX_IC_SLIDERS", ic_sliders),
]


def main():
    out = [
        "/* Auto-generated by tools/gen_nx_icons.py — crisp 4x-supersampled LVGL A8 monochrome icons. */",
        f"#define NX_ICON_BM_SZ {SZ}",
        "",
    ]
    descs = []
    for name, fn in ICONS:
        hi = fn()
        lo = hi.resize((SZ, SZ), Image.Resampling.LANCZOS)
        data = lo.tobytes()
        sym = "nx_ic_map_" + name.lower()
        out.append(f"static const uint8_t {sym}[{len(data)}] = {{")
        for i in range(0, len(data), 16):
            chunk = ",".join(f"{b:3d}" for b in data[i : i + 16])
            out.append(f"  {chunk},")
        out.append("};")
        out.append(
            f"static const lv_image_dsc_t nx_ic_dsc_{name.lower()} = {{\n"
            f"  .header = {{ .magic = LV_IMAGE_HEADER_MAGIC, .cf = LV_COLOR_FORMAT_A8, .w = {SZ}, .h = {SZ}, .stride = {SZ} }},\n"
            f"  .data_size = {len(data)}, .data = {sym},\n"
            f"}};"
        )
        descs.append(f"  [{name}] = &nx_ic_dsc_{name.lower()},")
    out.append("")
    out.append("static const lv_image_dsc_t *const NX_ICON_DSC[] = {")
    out.extend(descs)
    out.append("};")
    dest = Path(__file__).resolve().parent.parent / "nx" / "nx_icons.inc"
    # Also emit a native 56x56 A8 hero cloud-sun icon so Weather never upscales a 28x28 bitmap!
    hi_cloud = ic_cloud().resize((56, 56), Image.Resampling.LANCZOS)
    cdata = hi_cloud.tobytes()
    out.append(f"\nstatic const uint8_t nx_ic_map_wx_hero[{len(cdata)}] = {{")
    for i in range(0, len(cdata), 16):
        out.append("  " + ",".join(f"{b:3d}" for b in cdata[i : i + 16]) + ",")
    out.append("};")
    out.append(
        "static const lv_image_dsc_t nx_ic_dsc_wx_hero = {\n"
        "  .header = { .magic = LV_IMAGE_HEADER_MAGIC, .cf = LV_COLOR_FORMAT_A8, .w = 56, .h = 56, .stride = 56 },\n"
        f"  .data_size = {len(cdata)}, .data = nx_ic_map_wx_hero,\n"
        "};"
    )
    dest.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"Wrote {dest} ({len(ICONS)} icons, {SZ}x{SZ} A8 + 56x56 wx_hero)")


if __name__ == "__main__":
    main()
