import SwiftUI
import NoctisCore

/// The sky every page shares: the weather it shows (fading slowly when it changes) and where the sun is worked out for.
@MainActor @Observable
final class StageState {
    private(set) var fade = SkyFade(nil)
    private(set) var lat: Double?
    private(set) var lon: Double?

    /// New weather or a new place from the model.
    func update(weather: CurrentWeather?, place: Place?) {
        fade.change(to: weather, at: Date())
        guard let place else { lat = nil; lon = nil; return }
        lat = place.lat
        #if DEBUG
        let demo = Demo.scenario != nil
        #else
        let demo = false
        #endif
        if demo {
            // The demo's clock is the simulator's own time zone: move Limassol's sun there, so 21:14 on the clock is
            // evening on the sky wherever the pictures are taken.
            lon = place.lon - 30 + Double(TimeZone.current.secondsFromGMT()) / 240
        } else {
            lon = place.lon
        }
    }

    var place: (lat: Double, lon: Double)? {
        guard let lat, let lon else { return nil }
        return (lat, lon)
    }

    func look(at date: Date, adjust: (Date) -> Date, fixed: Date? = nil) -> SkyLook {
        fade.look(at: fixed ?? adjust(date), clock: date, lat: lat, lon: lon)
    }
}

/// Where the top of the tab bar is on the screen, so a page can keep its card clear of it. The bar's inset does not reach
/// inside the pages' navigation stacks, so pages make room for it themselves.
private struct TabBarTopKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    var tabBarTop: CGFloat {
        get { self[TabBarTopKey.self] }
        set { self[TabBarTopKey.self] = newValue }
    }
}

extension View {
    /// Room under a page's last line for the tab bar that floats over it.
    func clearsTabBar() -> some View { modifier(ClearsTabBar()) }
}

private struct ClearsTabBar: ViewModifier {
    @Environment(\.tabBarTop) private var barTop

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let room = barTop > 0 ? max(0, geo.frame(in: .global).maxY - barTop) : 0
            content
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: room) }
        }
    }
}

/// A tab's page: the sky, the big numbers, NOCTIS on its sill and one card over them, then the rest of the page, which
/// scrolls up over the sky. Drag sideways across NOCTIS to turn it; tap it and it hops.
struct StagePage<Panel: View, Details: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StageState.self) private var stage
    @Environment(\.noctisActions) private var actions
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabBarTop) private var barTop

    /// The big numbers and the line above them, for the time now.
    let numerals: (Date) -> String
    let caption: (Date) -> String
    /// What VoiceOver reads for the numbers.
    let numeralsLabel: (Date) -> String
    var numeralsAction: (() -> Void)?
    var numeralsHint: String?
    let mood: StageMood
    let active: Bool
    var path: Binding<[MainTab]>?
    /// Inside a navigation stack of the page's own.
    var embedded = false
    /// The moment the sky shows, when not now.
    var skyTime: Date?
    private let panel: Panel
    private let details: Details

    @State private var tint: Double = 0.2
    @State private var dragging = false
    /// The top of the card, in the first screen's own space.
    @State private var panelTop: CGFloat = 0

    init(numerals: @escaping (Date) -> String, caption: @escaping (Date) -> String, numeralsLabel: @escaping (Date) -> String,
         numeralsAction: (() -> Void)? = nil, numeralsHint: String? = nil, mood: StageMood, active: Bool,
         path: Binding<[MainTab]>? = nil, embedded: Bool = false, skyTime: Date? = nil,
         @ViewBuilder panel: () -> Panel, @ViewBuilder details: () -> Details) {
        self.numerals = numerals
        self.caption = caption
        self.numeralsLabel = numeralsLabel
        self.numeralsAction = numeralsAction
        self.numeralsHint = numeralsHint
        self.mood = mood
        self.active = active
        self.path = path
        self.embedded = embedded
        self.skyTime = skyTime
        self.panel = panel()
        self.details = details()
    }

    var body: some View {
        if embedded {
            page
        } else if let path {
            NavigationStack(path: path) { page }
        } else {
            NavigationStack { page }
        }
    }

    private var page: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            // How far the bar floats into the page; the card and the page's end stay clear of it.
            let room = barTop > 0 ? max(0, frame.maxY - barTop) : 0
            ScrollView {
                VStack(spacing: 0) {
                    hero(height: geo.size.height, room: room)
                    VStack(alignment: .leading, spacing: 28) {
                        details
                        MadeByOffhours()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metric.margin)
                    .padding(.top, 30)
                    .padding(.bottom, 40 + room)
                    .background(alignment: .top) { detailsBackdrop }
                }
            }
            .scrollIndicators(.hidden)
            .background { backdrop(floor: frame.minY + (panelTop > 0 ? panelTop : geo.size.height * 0.6) - 16).ignoresSafeArea() }
            .refreshable {
                model.refresh(force: true)
                try? await Task.sleep(for: .milliseconds(400))
                while model.isRefreshing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
            }
        }
        .environment(\.glassTint, tint)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: active) {
            guard active else { return }
            // The glass follows the sky, slowly.
            tint = stage.look(at: Date(), adjust: adjustNow, fixed: skyTime).glassTint
            guard !Self.still else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                let next = stage.look(at: Date(), adjust: adjustNow, fixed: skyTime).glassTint
                withAnimation(.linear(duration: 4)) { tint = next }
            }
        }
    }

    /// The demo holds everything still, so the screenshot tests find the app idle between steps.
    private static var still: Bool {
        #if DEBUG
        return Demo.scenario != nil
        #else
        return false
        #endif
    }

    // MARK: The first screen

    private func hero(height: CGFloat, room: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                WeatherPill(weather: model.current, isDay: stage.look(at: Date(), adjust: adjustNow).isDay, action: actions.place)
                Spacer(minLength: 12)
                ProfileEyesButton(action: actions.profile)
            }
            .padding(.horizontal, Metric.margin - 4)
            .padding(.top, 6)

            // The numbers: a tap does what they're about (on Tonight, change the wake time).
            TimelineView(.everyMinute) { context in
                let now = adjustNow(context.date)
                Button { numeralsAction?() } label: {
                    Color.clear.frame(maxWidth: .infinity).frame(height: height * 0.24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(numeralsAction == nil)
                .accessibilityElement()
                .accessibilityLabel(numeralsLabel(now))
                .accessibilityHint(numeralsHint ?? "")
                .accessibilityAddTraits(numeralsAction == nil ? .isStaticText : .isButton)
            }

            // NOCTIS itself: drag to turn it, tap to make it hop.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    NoctisScene.shared.hop()
                    Haptics.selection()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) || dragging else { return }
                            dragging = true
                            NoctisScene.shared.drag(by: value.translation.width)
                        }
                        .onEnded { _ in
                            guard dragging else { return }
                            dragging = false
                            NoctisScene.shared.endDrag()
                        })
                .accessibilityElement()
                .accessibilityLabel("NOCTIS")
                .accessibilityAddTraits(.isImage)

            panel
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.heroSpace)).minY } action: { panelTop = $0 }
                .padding(.horizontal, Metric.margin - 4)
                .padding(.bottom, room + 12)
        }
        .frame(height: max(height, 560))
        .coordinateSpace(.named(Self.heroSpace))
    }

    private static var heroSpace: String { "stage.hero" }

    // MARK: Behind everything

    /// `floor` is where NOCTIS stands, in screen points: just above the card.
    private func backdrop(floor: CGFloat) -> some View {
        GeometryReader { geo in
            let h = geo.size.height
            let floorHere = Double(floor - geo.frame(in: .global).minY)
            // NOCTIS's top reaches the middle of the numbers, so it stands in front of their lower half.
            let numbersMiddle = Double(h) * (0.118 + 0.1) + 20
            let tall = min(max(floorHere - numbersMiddle, Double(h) * 0.15), Double(h) * 0.25)
            ZStack {
                // The sky and the big numbers, blended together: Difference turns the white numbers dark on a bright sky.
                ZStack(alignment: .top) {
                    SkyView(fade: stage.fade, place: stage.place, fixedTime: skyTime)
                    TimelineView(.everyMinute) { context in
                        let now = adjustNow(context.date)
                        VStack(spacing: geo.size.height * 0.004) {
                            Text(caption(now))
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .padding(.horizontal, 24)
                            // On a bright sky the white numbers are set in Difference and turn dark; on a grey or dark one
                            // they stay plain white, with a faint shadow, so they never sink into the clouds.
                            let inverse = Self.inverse(stage.look(at: context.date, adjust: adjustNow, fixed: skyTime))
                            ZStack {
                                StageNumerals(text: numerals(now))
                                    .shadow(color: .black.opacity(0.16), radius: 14, y: 2)
                                    .opacity(1 - inverse)
                                StageNumerals(text: numerals(now))
                                    .opacity(inverse)
                                    .blendMode(.difference)
                            }
                            .frame(height: geo.size.height * 0.2)
                        }
                        .padding(.top, geo.size.height * 0.118)
                    }
                }
                .compositingGroup()

                TimelineView(.periodic(from: .now, by: Self.still ? 3600 : 2)) { context in
                    NoctisStageView(look: stage.look(at: context.date, adjust: adjustNow, fixed: skyTime), duration: 2, mood: mood, active: active,
                                    framing: .init(screenHeight: Double(h), floor: floorHere, modelHeight: tall))
                }

                SkyView(fade: stage.fade, place: stage.place, layer: .front, fixedTime: skyTime)
            }
        }
    }

    /// How far the numbers lean to Difference: only on a bright sky, where white would vanish.
    private static func inverse(_ look: SkyLook) -> Double {
        let bright = look.gradient.prefix(3).map(\.luminance).max() ?? 0
        return Sky.smooth((bright - 0.5) / 0.22)
    }

    /// The page under the first screen: the night, with a soft edge where it meets the sky. It runs on past the end, so
    /// pulling the page up never shows the sill behind it.
    private var detailsBackdrop: some View {
        Brand.night
            .padding(.bottom, -1200)
            .overlay(alignment: .top) {
                LinearGradient(colors: [Brand.night.opacity(0), Brand.night], startPoint: .top, endPoint: .bottom)
                    .frame(height: 70)
                    .offset(y: -70)
            }
    }
}
