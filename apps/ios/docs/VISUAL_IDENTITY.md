# NOCTIS Visual Identity Reference (#11)

Shared visual identity tokens, proportions, and constraints across iOS (`NoctisCore/VisualIdentity.swift`, `App/NOCTIS/Design/`), bedtime device display (`480 × 480` RGB565), and web (`offhours-website/public/css/site.css`).

> **Repository access note:** `Nickx777/noctis-os` was inaccessible (`HTTP 404` / unavailable to `thtsben2`), so firmware files (e.g. `nx/nx_eyes.c`) could not be inspected or changed. All firmware tables and RGB565 constants below are supplied as documented reference values only and require verification against firmware builds by Nick.

---

## 1. Colours & Night Palette (#17 Handoff)

| Token | Role | iOS Ink / UI | RGB24 Hex | RGB565 (`16-bit`) | Notes / Limitations |
| --- | --- | --- | --- | --- | --- |
| `night.background` | 3 AM canvas / night sky | `Ink.night` | `#0B0A0C` | `0x0841` | True black `#000000` (`0x0000`) may be used on hardware to eliminate backlight glow |
| `night.skyTop` | Night window zenith | `Night.skyColors[0]` | `#080A18` | `0x0843` | Cool slate-indigo upper sky |
| `night.skyBottom` | Night window horizon | `Night.skyColors[1]` | `#11163A` | `0x10A7` | Note RGB565 5-6-5 step size; smooth gradients need ordered dithering |
| `night.numeral` | 3 AM bedside clock digits | `VisualIdentity.Colors.night3AMNumeral` | `#E2D9C8` | `0xE6D9` | Warm dim parchment (>= 12:1 contrast on `#0B0A0C` and `#000000`) |
| `night.numeralDim` | Ambient/standby clock digits | `VisualIdentity.Colors.night3AMNumeralDim` | `#8F887D` | `0x8C4F` | Passes >= 5.5:1 AA on `#0B0A0C` while avoiding bedroom glare |
| `night.secondary` | Secondary labels on dark sky | `InkRole.nightSecondary` | `#B8B7BC` | `0xB5B7` | Matches 72% white opacity on `#0B0A0C` (`>= 7:1` WCAG AAA) |
| `accent.periwinkle` | Interactive accent & CTAs | `Ink.accent` (dark) | `#6F8CFF` | `0x6C7F` | Light mode uses deepened `#2D4EF5` for >= 4.5:1 on white/grouped surfaces |
| `lamp.amber` | Dawn lamp & active warmth | `Ink.lamp` / `SleepInk.awake` | `#FFB36B` | `0xFD8D` | High visibility in dark rooms without harsh blue spikes |
| `sunrise.stop1` | Early wake window start | `Ink.sunriseColors[0]` | `#6F8CFF` | `0x6C7F` | Cool night sky |
| `sunrise.stop2` | Pre-dawn transition | `Ink.sunriseColors[1]` | `#9FB1FF` | `0x9D9F` | Soft periwinkle |
| `sunrise.stop3` | Sunrise glow mid-stop | `Ink.sunriseColors[2]` | `#FFD2A2` | `0xFE94` | Warm peach |
| `sunrise.stop4` | Latest alarm lamp | `Ink.sunriseColors[3]` | `#FF9D48` | `0xFCE9` | Dawn amber |
| `wake.dawnPeak` | Morning sunrise halo peak | `DawnSky` radial overlay | `#FFE2B0` | `0xFF16` | Quantized RGB565 equivalent `#FFF8E480` -> `0xFF16`; dither radial edges on MCU |

### RGB565 Hardware Limitations
1. 16-bit RGB565 encodes 5 red bits, 6 green bits, and 5 blue bits (`32 x 64 x 32` steps).
2. Dark slate gradients (`#080A18` -> `#11163A`) and smooth radial dawn blooms can show visible contour banding without ordered dithering (`Bayer 4x4`) or LUT step smoothing on firmware.
3. All `RGB24.contrast(against:)` values are checked in `VisualIdentity.swift` and verified in unit tests (`BenTasksTests` + `DesignTests`).

---

## 2. Dimensioned Eye Reference (`480 × 480` Mockup) & Annotated Comparison (#5 Handoff)

Reference values computed directly from `VisualIdentity.Eyes.panel480Reference()` and `VisualIdentity.Eyes.webScaledTo480Comparison()`:

| Metric | iOS (`EyesLayout.domes` scaled to `480 × 480`) | Web (`.eyes` in `site.css` scaled to `480`) | Notes for Nick & Angelo |
| --- | --- | --- | --- |
| Eye Width (`w`) | `129.6 px` (`0.27 * 480`) | `129.6 px` | Normalized to equal width for comparison |
| Eye Height (`h`) | `150.3 px` (`1.16 * w`) | `160.0 px` (`w / 0.81 = 1.2346 * w`) | Web eyes are `~6.5%` taller |
| Center Gap | `123.1 px` (`0.95 * w`) | `84.8 px` (`0.53 / 0.81 = 0.6543 * w`) | iOS eyes are wider-spaced horizontally (`+38.3 px`) |
| Top Corner Radius | `64.8 px` (`0.50 * w`) | `64.8 px` (`border-radius: 50%`) | Shared rounded semicircular dome crown |
| Bottom Corner Radius | `18.1 px` (`0.14 * w`) | `64.8 px` (full ellipse) | iOS uses subtle flat-bottom dome; Web uses symmetric capsule/ellipse |
| Outer Left Margin | `48.9 px` | `68.0 px` | `leftEyeX` inside `480 px` viewport |
| Top Margin (`y`) | `164.8 px` | `160.0 px` | Vertically centered at `y = 240` |

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="480" height="480" viewBox="0 0 480 480">
  <rect width="480" height="480" rx="28" fill="#0B0A0C"/>
  <!-- iOS domes (48.9, 164.8, 129.6x150.3) and (301.5, 164.8, 129.6x150.3) -->
  <path d="M48.9,229.6 A64.8,64.8 0 0,1 178.5,229.6 L178.5,297.0 A18.1,18.1 0 0,1 160.4,315.1 L67.0,315.1 A18.1,18.1 0 0,1 48.9,297.0 Z" fill="#6F8CFF"/>
  <path d="M301.5,229.6 A64.8,64.8 0 0,1 431.1,229.6 L431.1,297.0 A18.1,18.1 0 0,1 413.0,315.1 L319.6,315.1 A18.1,18.1 0 0,1 301.5,297.0 Z" fill="#6F8CFF"/>
  <!-- Dimension callouts -->
  <line x1="178.5" y1="240" x2="301.5" y2="240" stroke="#FFB36B" stroke-width="2" stroke-dasharray="4 3"/>
  <text x="240" y="232" fill="#E2D9C8" font-family="monospace" font-size="13" text-anchor="middle">gap 123.1 px (0.95w)</text>
  <text x="113.7" y="340" fill="#E2D9C8" font-family="monospace" font-size="13" text-anchor="middle">129.6 x 150.3 px</text>
</svg>
```

---

## 3. Type Hierarchy, Spacing & Motion

| Layer | iOS (`TypeSpec`) | Dynamic Type / Web Equivalent | Motion Timing |
| --- | --- | --- | --- |
| Display / Hero | `.display` (`largeTitle` Rounded Bold), `.hero` (`title` Rounded Bold) | `Manrope 800` / `SF Pro Rounded` `clamp(2rem, 5vw, 3.5rem)` | `Pace.sunrise` (`0.9s`), Reduced Motion -> cross-fade |
| Section / Headline | `.section` (`title3` Semibold), `.headline` (`headline` Semibold) | `SF Pro` Semibold / `1.25rem` (`600`) | `Pace.page` (`0.42s` spring, `0` bounce) |
| Body / Label | `.body` (`17pt`), `.label` (`16pt`), `.small` (`15pt`) | `Manrope 400-500` / System body `17px`, line height `1.45` | `Pace.state` (`0.22s` easeOut) |
| Footnote | `.footnote` (`13pt`) | `0.8125rem` (`13px`) | Instant when `reduceMotion` enabled |
| Radii / Margins | `cardRadius = 24 pt`, `margin = 20 pt`, `controlHeight = 52 pt` | `1.5rem` card, `1.25rem` gutter, min target `44 × 44 pt` | Preserves native iOS tab bar & sheets |

## 4. Verification Exports
- Automated Light & Dark screenshots of `DesignGallery` (`testDesign`, `testDesignDark`), `NightView` (`testNight`, `testNightDark`), and `MorningView` (`testMorning`, `testMorningDark`) plus `TonightTab` (`testTonightMorningState`, `testTonightEveningState`, `testTonightDark`, `testTonightLargestDynamicType`) capture **Day**, **Night**, and **Wake** states.
- `DesignTests.testTextStaysReadableInLightAndDark` and `BenTasksTests.testVisualIdentityContrastsAndRGB565Mapping` verify WCAG contrast ratios and RGB565 quantization.
