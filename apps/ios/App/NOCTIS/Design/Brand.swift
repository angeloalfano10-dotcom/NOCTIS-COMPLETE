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

extension SkyColor {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    var uiColor: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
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
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// A length of time as a clock: 7 h 4 min is "7:04".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

/// The giant numbers behind NOCTIS: Sora Thin in white, set in Difference over the sky, so they turn dark on a bright
/// morning and glow pale on the night without ever choosing a colour. NOCTIS stands in front of them.
struct StageNumerals: View {
    let text: String

    var body: some View {
        GeometryReader { geo in
            Text(text)
                .font(.custom(SoraWeight.thin.fontName, fixedSize: geo.size.width * 0.5))
                .monospacedDigit()
                .kerning(-geo.size.width * 0.012)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: geo.size.width - 20)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.6), value: text)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Glass over the sky

/// The card and the bar that float over the sky: Liquid Glass where the system has it, a dark blurred material before. The
/// tint follows the sky, so white words stay readable on a bright noon and the glass stays clear on the night.
struct SkyGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Double

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.tint(Color.black.opacity(tint)), in: shape)
        } else {
            content
                .background(Color.black.opacity(tint * 0.9), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        }
    }
}

extension View {
    func skyGlass<S: InsettableShape>(_ shape: S, tint: Double) -> some View {
        modifier(SkyGlass(shape: shape, tint: tint))
    }
}

/// How tinted the glass is right now. Pages set it from the sky; everything on the glass reads it.
private struct GlassTintKey: EnvironmentKey { static let defaultValue: Double = 0.35 }

extension EnvironmentValues {
    var glassTint: Double {
        get { self[GlassTintKey.self] }
        set { self[GlassTintKey.self] = newValue }
    }
}

// MARK: - The card at the bottom of every page

/// The one card each page puts over its sky: a two-part headline (the website's two-tone heading: what matters in white,
/// then a quieter second half), a few rows, and one button.
struct StagePanel<Content: View>: View {
    @Environment(\.glassTint) private var tint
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
                .padding(.bottom, 10)
            content
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyGlass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: tint + 0.1)
        .environment(\.colorScheme, .dark)
    }

    private var headline: some View {
        (Text(strong).foregroundStyle(.white) + Text(soft.map { " " + $0 } ?? "").foregroundStyle(Brand.soft))
            .font(.system(.title3, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One fact on the card: a quiet label and its value, with a hairline above.
struct PanelRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Brand.hairline).frame(height: 0.5)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).font(.subheadline).foregroundStyle(Brand.soft)
                    Spacer(minLength: 12)
                    Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline).foregroundStyle(Brand.soft)
                    Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 11)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The card's one button: cream, like the paper NOCTIS's morning notes are on, with ink words.
struct StageButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(busy ? 0 : 1)
                if busy { EyesLoader(width: 46, color: Brand.ink) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Brand.cream, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .padding(.top, 6)
        .accessibilityLabel(title)
    }
}

// MARK: - Across the top of the sky

/// "Limassol · Rain 14°" in a small glass capsule, with the weather's symbol. Tapping it chooses the place.
struct WeatherPill: View {
    @Environment(\.glassTint) private var tint
    let weather: CurrentWeather?
    let isDay: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(weather?.pill ?? "Choose a place")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .skyGlass(Capsule(), tint: tint)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.96))
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(weather.map { "Weather: \($0.place), \($0.condition.words), \($0.temperature) degrees" } ?? "Choose a place for the weather")
    }

    private var symbol: String {
        switch weather?.condition ?? .clear {
        case .clear: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .rain: return "cloud.rain.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .snow: return "cloud.snow.fill"
        }
    }
}

/// The way to the profile: NOCTIS's two eyes, small, in a round glass button. They blink now and then.
struct ProfileEyesButton: View {
    @Environment(\.glassTint) private var tint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let action: () -> Void
    @State private var blink = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(Brand.cream).frame(width: 6.5, height: blink ? 1.5 : 12)
                }
            }
            .frame(width: 40, height: 40)
            .skyGlass(Circle(), tint: tint)
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("Profile")
        .accessibilityHint("Your account and the app’s settings")
        .task {
            #if DEBUG
            if Demo.scenario != nil { return }
            #endif
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 4...9)))
                withAnimation(.easeIn(duration: 0.07)) { blink = true }
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(.easeOut(duration: 0.12)) { blink = false }
            }
        }
    }
}

// MARK: - The tab bar

/// Tonight, Sleep, NOCTIS: three words in one glass capsule. The page you're on sits in a lighter pill that slides between
/// them; two small amber eyes in it are the one bit of NOCTIS on the bar.
struct BrandTabBar: View {
    @Binding var selection: MainTab
    @Environment(\.glassTint) private var tint
    @Namespace private var pill

    private let tabs: [(MainTab, String, String)] = [
        (.tonight, "Tonight", "tab.tonight"), (.sleep, "Sleep", "tab.sleep"), (.device, "NOCTIS", "tab.device"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.0) { item in
                let (tab, title, id) = item
                let on = selection == tab
                Button {
                    guard selection != tab else { return }
                    Haptics.selection()
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { selection = tab }
                } label: {
                    HStack(spacing: 6) {
                        if on {
                            HStack(spacing: 2) {
                                Capsule().fill(Brand.amber).frame(width: 3, height: 7)
                                Capsule().fill(Brand.amber).frame(width: 3, height: 7)
                            }
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                            .accessibilityHidden(true)
                        }
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Color.white : Brand.soft)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background {
                        if on {
                            Capsule().fill(Color.white.opacity(0.16))
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(id)
                .accessibilityLabel(title)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(5)
        .skyGlass(Capsule(), tint: tint + 0.05)
        .environment(\.colorScheme, .dark)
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
