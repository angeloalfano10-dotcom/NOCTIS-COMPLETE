import SwiftUI
import NoctisCore

// MARK: - offhours' own colours

/// The few colours that are offhours' own, the same as the website's: the amber of a bedside lamp, the cream of the paper
/// the device's eyes are drawn on, and the night everything sits in.
enum Brand {
    static let amber = Color(hex: 0xFFB36B)
    static let dawn = Color(hex: 0xFFD2A2)
    static let cream = Color(hex: 0xF5F2EC)
    static let night = Color(hex: 0x0B0A0C)
    /// Words on cream.
    static let ink = Color(hex: 0x151311)
    /// A card on the night, one step up from it.
    static let card = Color(hex: 0x17161B)
    static let cardRaised = Color(hex: 0x201E24)
    /// Second lines on the night and on the glass over the sky.
    static let soft = Color.white.opacity(0.66)
    static let hairline = Color.white.opacity(0.12)
}


// MARK: - Sora, for the big numbers

/// Sora sets the big numbers only: the wake time, the night's length, the clock. Thin at that size it reads like the
/// numerals on the device's own screen; everything else stays in the system font, so Dynamic Type works as usual.
enum SoraWeight: CaseIterable {
    case thin, extraLight, light, regular, semibold

    var fontName: String {
        switch self {
        case .thin: return "Sora-Thin"
        case .extraLight: return "Sora-ExtraLight"
        case .light: return "Sora-Light"
        case .regular: return "Sora-Regular"
        case .semibold: return "Sora-SemiBold"
        }
    }

    static let fileNames = allCases.map { $0.fontName + ".ttf" }
}

extension Font {
    /// Sora at a fixed size, growing with the reader's text size from `relativeTo`.
    static func sora(_ size: CGFloat, _ weight: SoraWeight = .thin, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(weight.fontName, size: size, relativeTo: style)
    }
}

/// The time of day as the big numbers write it: "6:45", "22:30". No AM or PM: the line above says which.
enum Numerals {
    static func time(_ date: Date) -> String { clock(date) }

    /// "6:45" or "22:30": the hour without a leading zero in either a 12- or a 24-hour region, as the mockup writes it.
    static func clock(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let h24 = parts.hour ?? 0, m = parts.minute ?? 0
        let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
        let h = twelve ? (h24 % 12 == 0 ? 12 : h24 % 12) : h24
        return String(format: "%d:%02d", h, m)
    }

    /// A length of time as a clock: 7 h 4 min is "7:04".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

/// The giant numbers behind NOCTIS, as the mockup sets them: Sora Thin, 196 points on a 402-point screen, tracked in by 7%,
/// in white. The page sets them in Difference over the sky, so they come out the sky's opposite colour.
struct StageNumerals: View {
    let text: String
    /// The size the numbers would like; they shrink to fit `width`.
    let size: CGFloat
    let width: CGFloat

    var body: some View {
        let fitted = Self.fitted(text, size: size, width: width)
        Text(text)
            .font(.custom(SoraWeight.thin.fontName, fixedSize: fitted))
            .kerning(-0.07 * fitted)
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.numericText())
            .animation(.smooth(duration: 0.6), value: text)
            .accessibilityHidden(true)
    }

    /// The largest size up to `size` at which the numbers fit `width`.
    static func fitted(_ text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        guard let font = UIFont(name: SoraWeight.thin.fontName, size: size) else { return size }
        let wide = (text as NSString).size(withAttributes: [.font: font, .kern: -0.07 * size]).width
        return wide > width && wide > 0 ? floor(size * width / wide) : size
    }

    /// From the top of the line to the baseline, at `size`.
    static func ascender(_ size: CGFloat) -> CGFloat {
        UIFont(name: SoraWeight.thin.fontName, size: size)?.ascender ?? size * 0.95
    }
}

// MARK: - The colours on the glass

/// The words, lines and button on the glass over the sky, as the mockup has them for the sky now: navy or warm brown on
/// white glass under a bright sky, pale on dark glass under rain, cloud, storm and night.
struct StageInk: Equatable {
    var light: Double
    var fg: Color
    var soft: Color
    var line: Color
    var button: Color
    var buttonText: Color
    var caption: Color
    /// A soft halo behind the line over the numbers, so it stays readable where it crosses a cloud: dark behind pale
    /// words, light behind dark ones.
    var captionHalo: Color

    init(_ t: StageTone) {
        light = t.light
        fg = t.ink.color
        soft = t.ink.color.opacity(t.softAlpha)
        line = t.ink.color.opacity(t.lineAlpha)
        button = t.button.color
        buttonText = t.buttonInk.color
        caption = t.caption.color.opacity(t.captionAlpha)
        captionHalo = t.caption.luminance > 0.5 ? Color(red: 0.06, green: 0.09, blue: 0.18).opacity(0.28) : Color.white.opacity(0.45)
    }

    /// The night's own colours, before a page has looked at the sky.
    static let night = StageInk(StageTone.at(elevation: -30, evening: 0, condition: .clear))

    var isLight: Bool { light > 0.5 }
}

private struct StageInkKey: EnvironmentKey { static let defaultValue = StageInk.night }

extension EnvironmentValues {
    var stageInk: StageInk {
        get { self[StageInkKey.self] }
        set { self[StageInkKey.self] = newValue }
    }
}

// MARK: - Glass over the sky

/// The mockup's glass, drawn rather than left to the system: the sky blurred behind, then a deep navy wash (or, under a
/// bright sky, a milky white one), a fine bright edge, a highlight along the top and a soft shadow under it. The system's
/// Liquid Glass came out as solid black over the sky on a phone, so it isn't used here.
struct StageGlass<S: InsettableShape>: ViewModifier {
    enum Kind {
        /// The card, the weather pill and the tab bar.
        case tinted
        /// The round profile button: clearer glass.
        case clear
    }

    let shape: S
    var kind: Kind = .tinted
    @Environment(\.stageInk) private var ink

    func body(content: Content) -> some View {
        let l = ink.light
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, l > 0.5 ? .light : .dark)
                    switch kind {
                    case .tinted:
                        shape.fill(LinearGradient(colors: [Color(red: 10 / 255, green: 12 / 255, blue: 30 / 255).opacity(0.62),
                                                           Color(red: 10 / 255, green: 12 / 255, blue: 30 / 255).opacity(0.48)],
                                                  startPoint: .top, endPoint: .bottom))
                            .opacity(1 - l)
                        shape.fill(LinearGradient(colors: [.white.opacity(0.82), .white.opacity(0.62)], startPoint: .top, endPoint: .bottom))
                            .opacity(l)
                    case .clear:
                        shape.fill(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom))
                            .opacity(1 - l)
                        shape.fill(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.42)], startPoint: .top, endPoint: .bottom))
                            .opacity(l)
                    }
                }
                .shadow(color: l > 0.5 ? Color(red: 20 / 255, green: 60 / 255, blue: 120 / 255).opacity(0.18 * l)
                                       : Color(red: 0, green: 0, blue: 10 / 255).opacity(0.28),
                        radius: kind == .tinted ? 20 : 15, y: kind == .tinted ? 14 : 10)
            }
            .overlay {
                ZStack {
                    // The fine edge all round.
                    shape.strokeBorder(Color.white.opacity((kind == .tinted ? 0.24 : 0.22) + ((kind == .tinted ? 0.85 : 0.8) - 0.24) * l),
                                       lineWidth: 1)
                    // The highlight along the top, where the light catches the glass.
                    shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.45 + 0.55 * l), location: 0),
                                                              .init(color: .white.opacity(0), location: 0.12)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .padding(0.5)
                }
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func stageGlass<S: InsettableShape>(_ shape: S, _ kind: StageGlass<S>.Kind = .tinted) -> some View {
        modifier(StageGlass(shape: shape, kind: kind))
    }
}

// MARK: - The card at the bottom of every page

/// The one card each page puts over its sky, laid out as the mockup: an 18-point headline in two tones (what matters, then
/// a quieter second half in the same colour, softer), rows 38 points tall with a hairline above, and one wide button.
struct StagePanel<Content: View>: View {
    @Environment(\.stageInk) private var ink
    let strong: String
    var soft: String?
    private let content: Content

    init(_ strong: String, soft: String? = nil, @ViewBuilder content: () -> Content) {
        self.strong = strong
        self.soft = soft
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 12)
            content
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stageGlass(RoundedRectangle(cornerRadius: StagePanel.radius, style: .continuous))
        .environment(\.colorScheme, ink.isLight ? .light : .dark)
    }

    static var radius: CGFloat { 32 }

    private var headline: some View {
        (Text(strong).font(.system(size: 18, weight: .heavy)).foregroundStyle(ink.fg)
            + Text(soft.map { " " + $0 } ?? "").font(.system(size: 18, weight: .bold)).foregroundStyle(ink.soft))
            .kerning(-0.54)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One fact on the card: the label in the softer colour, the value in semibold, a hairline above.
struct PanelRow: View {
    @Environment(\.stageInk) private var ink
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(ink.line).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(ink.soft)
                    Spacer(minLength: 12)
                    Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(ink.fg)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).foregroundStyle(ink.soft)
                    Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(ink.fg)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 15))
            .frame(minHeight: 37)
        }
        .padding(.horizontal, 22)
        .accessibilityElement(children: .combine)
    }
}

/// The card's one button: 50 points tall, the full width of the card less 12 a side. Dark on white glass, pale on dark.
struct StageButton: View {
    @Environment(\.stageInk) private var ink
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(.system(size: 17, weight: .heavy))
                    .kerning(-0.34)
                    .foregroundStyle(ink.buttonText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(busy ? 0 : 1)
                if busy { EyesLoader(width: 46, color: ink.buttonText) }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(ink.button, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .accessibilityLabel(title)
    }
}

// MARK: - Across the top of the sky

/// "Limassol · Rain 14°" in a glass capsule 42 points tall, with the weather drawn as a line icon. Tapping it chooses the
/// place.
struct WeatherPill: View {
    @Environment(\.stageInk) private var ink
    let weather: CurrentWeather?
    let isDay: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 22, height: 22)
                    .contentTransition(.symbolEffect(.replace))
                Text(weather?.pill ?? "Choose a place")
                    .font(.system(size: 15, weight: .bold))
                    .kerning(-0.15)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(ink.fg)
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .frame(height: 42)
            .stageGlass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.96))
        .accessibilityLabel(weather.map { "Weather: \($0.place), \($0.condition.words), \($0.temperature) degrees" } ?? "Choose a place for the weather")
    }

    private var symbol: String {
        switch weather?.condition ?? .clear {
        // The mockup's icons: a filled sun or moon on a clear sky, line drawings for the weather, three lines for fog.
        case .clear: return isDay ? "sun.max.fill" : "moon.fill"
        case .partlyCloudy: return isDay ? "cloud.sun" : "cloud.moon"
        case .cloudy: return "cloud"
        case .fog: return "line.3.horizontal"
        case .rain: return "cloud.rain"
        case .storm: return "cloud.bolt"
        case .snow: return "cloud.snow"
        }
    }
}

/// The way to the profile: NOCTIS's two eyes in a round clear-glass button, 44 points across.
struct ProfileEyesButton: View {
    @Environment(\.stageInk) private var ink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let eye = ink.isLight ? ink.fg : Color(hex: 0xF6EEE6)
            HStack(spacing: 6) {
                Capsule().fill(eye).frame(width: 6, height: 13)
                Capsule().fill(eye).frame(width: 6, height: 13)
            }
            .frame(width: 44, height: 44)
            .stageGlass(Circle(), .clear)
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .accessibilityLabel("Profile")
        .accessibilityHint("Your account and the app’s settings")
    }
}

// MARK: - The tab bar

/// Tonight, Sleep, NOCTIS: three words in one glass capsule, 300 by 62 points. The page you're on sits in a lighter pill,
/// 92 by 50, that slides between them.
struct BrandTabBar: View {
    @Binding var selection: MainTab
    @Environment(\.stageInk) private var ink
    @Namespace private var pill

    private let tabs: [(MainTab, String, String)] = [
        (.tonight, "Tonight", "tab.tonight"), (.sleep, "Sleep", "tab.sleep"), (.device, "NOCTIS", "tab.device"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.0) { item in
                let (tab, title, id) = item
                let on = selection == tab
                Button {
                    guard selection != tab else { return }
                    Haptics.selection()
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { selection = tab }
                } label: {
                    Text(title)
                        .font(.system(size: 15, weight: on ? .semibold : .bold))
                        .kerning(-0.15)
                        .foregroundStyle(on ? (ink.isLight ? ink.fg : .white) : (ink.isLight ? ink.soft : Color(red: 242 / 255, green: 239 / 255, blue: 233 / 255).opacity(0.58)))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: 100, height: 62)
                        .background {
                            if on {
                                Capsule()
                                    .fill(Color.white.opacity(ink.isLight ? 0.9 : 0.16))
                                    .overlay {
                                        Capsule().strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(ink.isLight ? 0 : 0.35), location: 0),
                                                                                      .init(color: .white.opacity(0), location: 0.15)],
                                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
                                    }
                                    .shadow(color: .black.opacity(ink.isLight ? 0.08 : 0), radius: 4, y: 2)
                                    .frame(width: 92, height: 50)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(id)
                .accessibilityLabel(title)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
        .frame(width: 300, height: 62)
        .stageGlass(Capsule())
    }
}

/// The small print at the very end of a page: the company that makes NOCTIS, in its own wordmark.
struct MadeByOffhours: View {
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2.5) {
                Capsule().fill(Brand.amber).frame(width: 3.5, height: 8)
                Capsule().fill(Brand.amber).frame(width: 3.5, height: 8)
            }
            Text("NOCTIS by ").font(.footnote).foregroundStyle(Brand.soft)
                + Text("offhours").font(.custom(ManropeWeight.extrabold.fontName, size: 14, relativeTo: .footnote))
                .foregroundStyle(Brand.cream)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("NOCTIS by offhours")
    }
}
