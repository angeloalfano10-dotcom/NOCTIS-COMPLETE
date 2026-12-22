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
    static let soft = Color.white.opacity(0.78)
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

    init(_ t: StageTone) {
        light = t.light
        fg = t.ink.color
        soft = t.ink.color.opacity(t.softAlpha)
        line = t.ink.color.opacity(t.lineAlpha)
        button = t.button.color
        buttonText = t.buttonInk.color
        caption = t.caption.color.opacity(t.captionAlpha)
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

struct StageGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(CardRim.gradient, lineWidth: 0.75))
        }
    }
}

extension View {
    func stageGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(StageGlass(shape: shape))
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
        (Text(strong).font(.headline).foregroundStyle(ink.fg)
            + Text(soft.map { " " + $0 } ?? "").font(.subheadline).foregroundStyle(ink.soft))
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
            .font(.subheadline)
            .frame(minHeight: 37)
        }
        .padding(.horizontal, 22)
        .accessibilityElement(children: .combine)
    }
}

/// The one big button of a page: a bar of lamplight. It glows a little on the night, sinks under the finger and springs back.
struct StageButton: View {
    let title: String
    var icon: String?
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 8) {
                    if let icon { Image(systemName: icon).font(.headline).accessibilityHidden(true) }
                    Text(title)
                        .font(.headline)
                        .kerning(-0.34)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                .foregroundStyle(Brand.ink)
                .opacity(busy ? 0 : 1)
                if busy { EyesLoader(width: 46, color: Brand.ink).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Capsule())
        }
        .buttonStyle(LampButtonStyle())
        .disabled(busy)
        .animation(Pace.state, value: busy)
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .accessibilityLabel(busy ? "\(title), working" : title)
    }
}

private struct LampButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule()
                    .fill(LinearGradient(colors: [Color(hex: 0xFFE2C2), Brand.dawn, Color(hex: 0xFFBE80)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0)],
                                                                   startPoint: .top, endPoint: .center), lineWidth: 1))
                    .shadow(color: Brand.amber.opacity(configuration.isPressed ? 0.5 : 0.24), radius: configuration.isPressed ? 26 : 18, y: 5)
            }
            .opacity(enabled ? 1 : 0.5)
            .modifier(Give(pressed: configuration.isPressed, scale: 0.965))
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.tap() } }
    }
}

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
