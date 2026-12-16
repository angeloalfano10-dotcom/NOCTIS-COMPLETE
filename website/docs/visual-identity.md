# Visual Identity Reference — Web Alignment (#11)

Shared visual identity tokens aligned across `offhours.tech` (`public/css/site.css`), NOCTIS iOS (`NoctisCore/VisualIdentity.swift`), and the `480 × 480` bedtime panel reference.

> Note: Firmware repo `Nickx777/noctis-os` was inaccessible (`HTTP 404` / no repo access for `thtsben2`), so C firmware files were not read or modified; device RGB565 constants below are documented reference values.

## Palette Alignment

| Token | Web (`public/css/site.css`) | iOS Dark / Night (`Ink.swift`) | RGB565 (`16-bit`) | Notes |
| --- | --- | --- | --- | --- |
| Night Canvas | `--bg: #0b0a0c` | `Ink.night` `#0B0A0C` | `0x0841` | Hardware may use `#000000` (`0x0000`) |
| 3 AM Clock Numeral | `--fg: #f5f2ec` / warm dim | `#E2D9C8` / `#8F887D` | `0xE6D9` / `0x8C4F` | >= 5.5:1 dim, >= 12:1 full |
| Lamp Amber | `--amber: #ffb36b` | `Ink.lamp` `#FFB36B` | `0xFD8D` | Shared accent warmth |
| Periwinkle Accent | `#6f8cff` | `Ink.accent` dark `#6F8CFF` | `0x6C7F` | Light mode deepens to `#2D4EF5` |
| Sunrise Ramp | `--sun-g: #6f8cff -> #9fb1ff -> #ffd2a2 -> #ffb36b -> #ff9d48` | `Ink.sunriseColors` | `0x6C7F -> 0xFCE9` | Dither on RGB565 panels |

## Eye Proportions (`site.css` `.eyes` vs `480 × 480` Device Reference)

- **Web (`site.css`)**: width `0.81s`, height `1.00s` (`aspect h/w = 1.2346`), gap `0.53s` (`0.6543w`), full capsule `border-radius: 50%`.
- **iOS (`EyesLayout.domes`) / `480 × 480` Device Mockup**: width `129.6 px` (`0.27 * 480`), height `150.3 px` (`1.16w`), gap `123.1 px` (`0.95w`), semicircular dome crown `64.8 px`, rounded bottom corners `18.1 px` (`0.14w`).
- Normalized to identical `129.6 px` eye width inside `480 × 480`: Web eyes are `9.7 px` taller (`160.0 px` vs `150.3 px`), `38.3 px` closer together (`84.8 px` vs `123.1 px`), and symmetrically rounded at the bottom (`64.8 px` vs `18.1 px`).
