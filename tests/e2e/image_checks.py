"""RGB565 LE decoding and Pillow dark-OLED / Pure Eyes / AI glow image checks."""

from __future__ import annotations

from array import array
import colorsys
import sys
from dataclasses import dataclass
from typing import Iterable

from PIL import Image, ImageDraw

from .constants import (
    EYE_BOXES,
    EYE_CORE_BOXES,
    POMO_FOOTER_ROI,
    PURPLE_REFERENCE_RGBS,
    SCREEN_HEIGHT,
    SCREEN_WIDTH,
    VOICE_GLOW_ROI,
)

_RGB565_TO_RGB888_LUT: tuple[bytes, ...] = tuple(
    bytes(
        (
            (c >> 11) * 255 // 31,
            ((c >> 5) & 0x3F) * 255 // 63,
            (c & 0x1F) * 255 // 31,
        )
    )
    for c in range(65536)
)


def rgb565_le_to_image(
    raw: bytes,
    width: int = SCREEN_WIDTH,
    height: int = SCREEN_HEIGHT,
) -> Image.Image:
    """Decode little-endian RGB565 buffer matching firmware/tools/devcon.py."""
    expected = width * height * 2
    if len(raw) != expected:
        raise ValueError(f"Expected {expected} RGB565 bytes for {width}x{height}, got {len(raw)}")
    arr = array("H")
    arr.frombytes(raw)
    if sys.byteorder != "little":
        arr.byteswap()
    lut = _RGB565_TO_RGB888_LUT
    rgb_bytes = b"".join(lut[c] for c in arr)
    img = Image.new("RGB", (width, height))
    img.frombytes(rgb_bytes)
    return img


def image_to_rgb565_le(img: Image.Image) -> bytes:
    """Encode an RGB PIL Image into little-endian RGB565 bytes."""
    rgb = img.convert("RGB")
    data = rgb.tobytes()
    arr = array(
        "H",
        (
            ((data[i] >> 3) << 11) | ((data[i + 1] >> 2) << 5) | (data[i + 2] >> 3)
            for i in range(0, len(data), 3)
        ),
    )
    if sys.byteorder != "little":
        arr.byteswap()
    return arr.tobytes()


def validate_dimensions(img: Image.Image, width: int = SCREEN_WIDTH, height: int = SCREEN_HEIGHT) -> None:
    if img.size != (width, height):
        raise ValueError(f"Expected {width}x{height} image, got {img.size[0]}x{img.size[1]}")


def _relative_luminance(r: int, g: int, b: int) -> float:
    def _lin(ch: int) -> float:
        s = ch / 255.0
        return s / 12.92 if s <= 0.03928 else ((s + 0.055) / 1.055) ** 2.4

    return 0.2126 * _lin(r) + 0.7152 * _lin(g) + 0.0722 * _lin(b)


def _perceived_luma(r: int, g: int, b: int) -> float:
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def is_forbidden_purple_pixel(
    r: int,
    g: int,
    b: int,
    *,
    allow_pure_blue_diagnostic: bool = False,
) -> bool:
    """Detect legacy purple/indigo/lavender pixels via HSV band + RGB proximity."""
    if allow_pure_blue_diagnostic and r <= 12 and g <= 12 and b >= 235:
        return False

    h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    h_deg = h * 360.0
    if 230.0 <= h_deg <= 300.0 and s >= 0.22 and v >= 0.14:
        return True

    for pr, pg, pb in PURPLE_REFERENCE_RGBS:
        if abs(r - pr) <= 18 and abs(g - pg) <= 18 and abs(b - pb) <= 18:
            return True
    return False


@dataclass(frozen=True)
class ScreenTelemetry:
    width: int
    height: int
    total_pixels: int
    oled_pure_black_ratio: float
    dark_oled_surface_ratio: float
    purple_pixel_count: int
    purple_pixel_ratio: float
    crimson_flood_ratio: float
    mean_luma: float
    p95_luma: float
    fg_bg_contrast: float

    def to_dict(self) -> dict[str, float | int]:
        return {
            "width": self.width,
            "height": self.height,
            "total_pixels": self.total_pixels,
            "oled_pure_black_ratio": round(self.oled_pure_black_ratio, 6),
            "dark_oled_surface_ratio": round(self.dark_oled_surface_ratio, 6),
            "purple_pixel_count": self.purple_pixel_count,
            "purple_pixel_ratio": round(self.purple_pixel_ratio, 6),
            "crimson_flood_ratio": round(self.crimson_flood_ratio, 6),
            "mean_luma": round(self.mean_luma, 3),
            "p95_luma": round(self.p95_luma, 3),
            "fg_bg_contrast": round(self.fg_bg_contrast, 3),
        }


def analyze_screen(
    img: Image.Image,
    *,
    allow_pure_blue_diagnostic: bool = False,
) -> ScreenTelemetry:
    """Compute dark-OLED, purple-sky, crimson-flood, and contrast telemetry."""
    rgb = img.convert("RGB")
    validate_dimensions(rgb)
    w, h = rgb.size
    total = w * h
    colors = rgb.getcolors(maxcolors=total)
    assert colors is not None

    pure_black = 0
    dark_surface = 0
    purple_count = 0
    crimson_count = 0
    luma_sum = 0.0
    luma_hist = [0] * 256
    rel_luma_hist = [0] * 256

    for cnt, (r, g, b) in colors:
        if r <= 4 and g <= 4 and b <= 4:
            pure_black += cnt

        luma = _perceived_luma(r, g, b)
        luma_sum += luma * cnt
        li = min(255, max(0, int(round(luma))))
        luma_hist[li] += cnt
        if luma <= 42.0:
            dark_surface += cnt

        if r >= 140 and g <= 45 and b <= 45:
            crimson_count += cnt

        if is_forbidden_purple_pixel(
            r, g, b, allow_pure_blue_diagnostic=allow_pure_blue_diagnostic
        ):
            purple_count += cnt

        rl = _relative_luminance(r, g, b)
        rel_luma_hist[min(255, max(0, int(round(rl * 255.0))))] += cnt

    # p95 perceived luma and p10/p95 relative luminance for WCAG fg/bg contrast
    p95_target = int(total * 0.95)
    p10_target = int(total * 0.10)
    cum = 0
    p95_luma = 0.0
    for val, cnt in enumerate(luma_hist):
        cum += cnt
        if cum >= p95_target:
            p95_luma = float(val)
            break

    cum = 0
    bg_rel = 0.0
    fg_rel = 0.0
    got_bg = False
    for val, cnt in enumerate(rel_luma_hist):
        cum += cnt
        if not got_bg and cum >= p10_target:
            bg_rel = val / 255.0
            got_bg = True
        if cum >= p95_target:
            fg_rel = val / 255.0
            break

    contrast = (max(fg_rel, bg_rel) + 0.05) / (min(fg_rel, bg_rel) + 0.05)

    return ScreenTelemetry(
        width=w,
        height=h,
        total_pixels=total,
        oled_pure_black_ratio=pure_black / total,
        dark_oled_surface_ratio=dark_surface / total,
        purple_pixel_count=purple_count,
        purple_pixel_ratio=purple_count / total,
        crimson_flood_ratio=crimson_count / total,
        mean_luma=luma_sum / total,
        p95_luma=p95_luma,
        fg_bg_contrast=contrast,
    )


def pure_eyes_chrome_check(
    img: Image.Image,
    *,
    allowed_extra_rois: tuple[tuple[int, int, int, int], ...] = (),
) -> dict[str, object]:
    """Verify Pure Eyes (#FFFFFF 70x86 capsule eyes on #000000, zero glimmer, zero chrome)."""
    rgb = img.convert("RGB")
    validate_dimensions(rgb)
    allowed_boxes = (*EYE_BOXES, *allowed_extra_rois)

    masked = rgb.copy()
    draw = ImageDraw.Draw(masked)
    for x0, y0, x1, y1 in allowed_boxes:
        draw.rectangle((x0, y0, x1, y1), fill=(0, 0, 0))
    outside_colors = masked.getcolors(maxcolors=SCREEN_WIDTH * SCREEN_HEIGHT) or []
    chrome_outside = sum(cnt for cnt, (r, g, b) in outside_colors if max(r, g, b) > 12)

    eye_white_px = [0, 0]
    for idx, (bx0, by0, bx1, by1) in enumerate(EYE_BOXES):
        crop_colors = rgb.crop((bx0, by0, bx1 + 1, by1 + 1)).getcolors(maxcolors=10000) or []
        eye_white_px[idx] = sum(
            cnt for cnt, (r, g, b) in crop_colors if r >= 230 and g >= 230 and b >= 230
        )

    glimmer_hole_px = [0, 0]
    for idx, (cx0, cy0, cx1, cy1) in enumerate(EYE_CORE_BOXES):
        core_colors = rgb.crop((cx0, cy0, cx1 + 1, cy1 + 1)).getcolors(maxcolors=10000) or []
        glimmer_hole_px[idx] = sum(
            cnt for cnt, (r, g, b) in core_colors if min(r, g, b) < 235
        )

    passed = (
        chrome_outside == 0
        and eye_white_px[0] >= 3500
        and eye_white_px[1] >= 3500
        and glimmer_hole_px[0] == 0
        and glimmer_hole_px[1] == 0
    )
    return {
        "passed": passed,
        "chrome_outside_eyes_px": chrome_outside,
        "left_eye_white_px": eye_white_px[0],
        "right_eye_white_px": eye_white_px[1],
        "left_eye_glimmer_holes_px": glimmer_hole_px[0],
        "right_eye_glimmer_holes_px": glimmer_hole_px[1],
    }


def pomodoro_footer_check(img: Image.Image) -> dict[str, object]:
    """Verify bottom Pomodoro timer is active on Pure Eyes while rest of screen stays clean."""
    rgb = img.convert("RGB")
    validate_dimensions(rgb)
    eyes_res = pure_eyes_chrome_check(rgb, allowed_extra_rois=(POMO_FOOTER_ROI,))
    px = rgb.load()
    fx0, fy0, fx1, fy1 = POMO_FOOTER_ROI
    footer_lit = 0
    purple_in_footer = 0
    for y in range(fy0, fy1 + 1):
        for x in range(fx0, fx1 + 1):
            r, g, b = px[x, y]
            if max(r, g, b) > 30:
                footer_lit += 1
            if is_forbidden_purple_pixel(r, g, b):
                purple_in_footer += 1

    passed = bool(eyes_res["passed"]) and footer_lit >= 25 and purple_in_footer == 0
    return {
        **eyes_res,
        "footer_lit_px": footer_lit,
        "footer_purple_px": purple_in_footer,
        "passed": passed,
    }


def bayer_glow_check(img: Image.Image) -> dict[str, object]:
    """Verify Talking to AI has soft Bayer-dithered bottom glow, eyes, and zero purple."""
    rgb = img.convert("RGB")
    validate_dimensions(rgb)
    telem = analyze_screen(rgb)
    px = rgb.load()
    gx0, gy0, gx1, gy1 = VOICE_GLOW_ROI
    glow_lit = 0
    unique_lumas: set[int] = set()
    for y in range(gy0, gy1):
        for x in range(gx0, gx1):
            r, g, b = px[x, y]
            mx = max(r, g, b)
            if mx > 10:
                glow_lit += 1
                unique_lumas.add(int(_perceived_luma(r, g, b)))

    passed = (
        glow_lit >= 200
        and len(unique_lumas) >= 3
        and telem.purple_pixel_count == 0
        and telem.crimson_flood_ratio <= 0.03
    )
    return {
        "passed": passed,
        "glow_lit_px": glow_lit,
        "glow_luma_levels": len(unique_lumas),
        "purple_pixel_count": telem.purple_pixel_count,
        "crimson_flood_ratio": telem.crimson_flood_ratio,
    }
