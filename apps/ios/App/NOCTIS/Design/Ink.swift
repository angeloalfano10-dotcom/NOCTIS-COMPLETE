import SwiftUI
import UIKit
import NoctisCore

extension Color {
    /// 0xRRGGBB, in sRGB.
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// NOCTIS's own colours as UIColors, which are what the phone resolves for Light, Dark and Increase Contrast. `Ink` wraps them for
/// SwiftUI; the tests measure them.
enum InkUI {
    /// One colour for Light and one for Dark, each with a stronger version for Increase Contrast. The system's own colours
    /// (labels, backgrounds, separators) already do this; this is for the few colours that are NOCTIS's own.
    static func dynamic(light: UInt32, dark: UInt32, lightContrast: UInt32? = nil, darkContrast: UInt32? = nil) -> UIColor {
        UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let strong = traits.accessibilityContrast == .high
            let hex: UInt32
            if isDark {
                hex = strong ? (darkContrast ?? dark) : dark
            } else {
                hex = strong ? (lightContrast ?? light) : light
            }
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    /// The grey of second lines and small print. The system's own secondary label is only 3.4 to 1 on a white card in Light, which
    /// is too faint for words people have to read; this is 5.7 to 1, and stronger again with Increase Contrast on.
    static let secondary = dynamic(light: 0x66666C, dark: 0x9D9DA5, lightContrast: 0x48484E, darkContrast: 0xC4C4CC)
    /// For what is only a hint: the arrow at the end of a row, the words in an empty field.
    static let tertiary = dynamic(light: 0x7C7C84, dark: 0x7F7F87, lightContrast: 0x626268, darkContrast: 0xA6A6AE)

    /// The one colour that says "this does something": amber in the dark, a deeper amber on a light page. Each is at least
    /// 4.5 to 1 against its card, so it can carry words as well as fills.
    static let accent = dynamic(light: 0xB34A00, dark: 0xFFB36B, lightContrast: 0x8F3A00, darkContrast: 0xFFC58F)
    /// Text and icons on an accent fill.
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1B1005)
    /// The night the pages sit on, and the cards on it. In Light (which the app doesn't use) the system's own.
    static let page = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.043, green: 0.039, blue: 0.047, alpha: 1)
        : UIColor.systemGroupedBackground.resolvedColor(with: $0) }
    static let card = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.090, green: 0.086, blue: 0.106, alpha: 1)
        : UIColor.secondarySystemGroupedBackground.resolvedColor(with: $0) }
    /// Errors and the ways to delete: the system's red is under 4.5 to 1 as text on white, so this is a touch deeper in Light.
    static let red = dynamic(light: 0xC4261D, dark: 0xFF7A6E, lightContrast: 0x9E1B14, darkContrast: 0xFF9A90)
}

/// The colours of the app. Almost all of them are the system's own, so Light, Dark, Increase Contrast and the grouped
/// look of Settings come for free. What belongs to NOCTIS is one accent, a warm amber like a bedside lamp, and the night
/// that its window and its first screen are always set in.
enum Ink {
    // MARK: The page and what sits on it

    /// The page behind everything: offhours' night (the app is set in the night only); the grouped background of Settings
    /// should anything ever show in Light.
    static let page = Color(uiColor: InkUI.page)
    /// A group of rows or a card, one step above the page, warm like the night it sits on.
    static let card = Color(uiColor: InkUI.card)
    /// A soft chip, a segment, the background of a quiet button.
    static let fill = Color(uiColor: .tertiarySystemFill)
    static let separator = Color(uiColor: .separator)

    // MARK: Text

    static let primary = Color(uiColor: .label)
    static let secondary = Color(uiColor: InkUI.secondary)
    static let tertiary = Color(uiColor: InkUI.tertiary)

    // MARK: The accent

    /// The one colour that says "this does something".
    static let accent = Color(uiColor: InkUI.accent)
    /// Text and icons on an accent fill.
    static let onAccent = Color(uiColor: InkUI.onAccent)

    // MARK: Status

    static let red = Color(uiColor: InkUI.red)
    static let green = Color(uiColor: .systemGreen)

    // MARK: The night, which stays the night in Light too

    static let night = Color(hex: VisualIdentity.Colors.nightCanvas)
    static let sky = Color(hex: VisualIdentity.Colors.blueHour)
    static let lamp = Color(hex: VisualIdentity.Colors.lampAmber)
    static let moonlight = Color(hex: VisualIdentity.Colors.moonlight)
    static let sunriseColors: [Color] = VisualIdentity.Colors.sunriseGradientStops.map { Color(hex: $0) }
    static let dawnSkyColors: [Color] = VisualIdentity.Colors.dawnSkyStops.map { Color(hex: $0) }
    static let sunriseGradient = LinearGradient(colors: sunriseColors, startPoint: .leading, endPoint: .trailing)
}

/// Which colour a piece of text is set in.
enum InkRole {
    case primary, secondary, tertiary, accent, error, onAccent
    /// On the night: white, and white a little dimmer.
    case night, nightSecondary
    case custom(Color)

    var color: Color {
        switch self {
        case .primary: return Ink.primary
        case .secondary: return Ink.secondary
        case .tertiary: return Ink.tertiary
        case .accent: return Ink.accent
        case .error: return Ink.red
        case .onAccent: return Ink.onAccent
        case .night: return .white
        case .nightSecondary: return Color.white.opacity(0.72)
        case .custom(let c): return c
        }
    }
}

/// Distances used everywhere.
enum Metric {
    /// The page's side margins.
    static let margin: CGFloat = 20
    static let cardRadius: CGFloat = 22
    static let cardPadding: CGFloat = 18
    /// Inside a card that holds rows.
    static let rowPadding: CGFloat = 16
    /// Where a row's words start when it has an icon: the divider between rows starts here.
    static let rowInset: CGFloat = 60
    static let fieldRadius: CGFloat = 14
    static let controlHeight: CGFloat = 52
}
