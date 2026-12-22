# Design

> The current look is described in [DESIGN_LANGUAGE.md](DESIGN_LANGUAGE.md) (one 3D world, black and white, system parts). Where the two
> disagree, that one is right; the accessibility rules here still hold.

How NOCTIS for iPhone looks, and why. The rules are Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/).
This file says where the app follows them and how to keep it that way. A copy that reads better in a browser is the Claude Doc
"NOCTIS app design: Apple's rules and how the app follows them"; change both when the text changes.

## The idea

The app uses Apple's own parts (type, colours, icons, navigation, sheets) so it feels at home on the phone, in Light and in Dark.
It spends its one piece of decoration on NOCTIS itself: the **night window**, a dark sky that follows the real time of day, with
the device's two eyes in it. They follow your finger and the tilt of the phone. Everything around it stays quiet.

The 2026 Apple Design Award winners that point the same way ([awards page](https://developer.apple.com/design/awards/)):
Moonlitt (Interaction: Liquid Glass used as the system intends, easy onboarding), Tide Guide (Visuals and Graphics: a palette
that matches the sky) and Guitar Wiz (Inclusivity: VoiceOver, Dynamic Type, Increased Contrast, Differentiate Without Color).

## The rules and what the app does

| Rule | Where Apple says it | What the app does |
| --- | --- | --- |
| Use the system font in Apple's text styles, so text grows with the person's size setting | [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | All text is San Francisco in those styles (`TypeSpec` in `Design/Typography.swift`). It follows Settings > Display & Text Size and Bold Text. |
| Body text is 17 pt, nothing is under 11 pt, and the lightest weights are avoided | Typography | Only Regular to Bold weights. The smallest text is the footnote style, 13 pt at the default size. |
| Use few typefaces | Typography | San Francisco, and its rounded version for the greeting, the code digits and the welcome headline. Manrope stays only in the offhours wordmark. |
| Use the system's adaptive colours. A custom colour needs light, dark and higher-contrast versions | [Color](https://developer.apple.com/design/human-interface-guidelines/color) | Backgrounds, cards, text and dividers are the system's (`Ink` in `Design/Ink.swift`). The one custom colour, the amber accent, has all four versions. |
| Text contrast of at least 4.5:1, and 7:1 where possible for small custom text | [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) | `DesignTests` measures the app's text colours in Light, Dark and Increase Contrast. The system's own secondary grey is only 3.4:1 on white, so `InkUI.secondary` is stronger. |
| Follow the phone's Light or Dark setting, with no switch inside the app | Dark Mode | No switch. The Welcome screen is the one exception and stays dark. |
| Never rely on colour alone | Color, Accessibility | Status is a word plus a dot, a chosen option has a checkmark, an error says what is wrong in words. |
| Use SF Symbols for icons | [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) | Every icon is an SF Symbol (`Glyph`). The only drawn icon is NOCTIS itself. |
| A tab bar for the main sections, always visible, one-word labels, no tab hidden or disabled | [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) | The system tab bar: Tonight, Sleep, NOCTIS. How NOCTIS talks and what it connects to are pages inside the NOCTIS tab, because they are set once and rarely visited. |
| Large titles, and the standard Close button on a sheet | [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars), [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) | Each page is a `TabPage` with a large title; Profile is a toolbar button. Each sheet is a `SheetPage` with the standard x. |
| Liquid Glass is for bars and controls above the content, never the content itself | [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | Cards are plain surfaces. Glass comes only from the system bars and two small floating items (`floatingSurface`): the preview label and the confirmation line. |
| Controls are at least 44 x 44 pt, with space between them | Accessibility | Buttons are 52 pt tall (`Metric.controlHeight`). `SmallPill` looks 34 pt tall and is 44 pt to tap. |
| Layouts work at large text sizes, with little cut-off text | Typography | System styles that wrap. The screenshot tests include large-text pictures. |
| Respect Reduce Motion | Accessibility | The eyes following the finger, the shake on a wrong code and the page slides become still or plain fades. |
| Onboarding is quick, and a permission is asked for only where it is needed | [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding) | The first screen has three ways in and no tour. The phone uses no microphone, camera or location permission. |

## Keeping it that way

- Text goes through `.noctis(_ spec:, _ role:)` or `PageHeading`, never a hard-coded font size. Add a style to `TypeSpec` only
  when no system text style fits.
- Colours come from `Ink` (or `InkRole`). A new custom colour needs light, dark and Increase Contrast values and a line in
  `DesignTests.testTextStaysReadableInLightAndDark`.
- Icons are SF Symbols through `Glyph`. Draw a new one only for something that has no symbol.
- A new page is a `TabPage`, a new sheet is a `SheetPage`. Do not hide the tab bar or add a custom bar.
- Glass (`floatingSurface`) is for something that floats above content. A card is `Tile` or a plain grouped surface.
- Keep the accessibility labels the UI tests look for (`Profile`, `Close`, `NOCTIS: Online`, `Preview, sample data`).
- Words follow the brief: short, plain, no exclamation marks, no emoji (`Tools/lint/copy_lint.py` checks).
- The Welcome screen asks for dark itself (`.preferredColorScheme(.dark)`). Nothing outside it may set a colour scheme, not even
  `nil`: an outer one cancels it and the Welcome text turns black on the night sky. The debug-only screenshot flag
  `-NOCTIS_APPEARANCE dark` is applied only when it is given (`ForcedAppearance` in `RootView.swift`).
