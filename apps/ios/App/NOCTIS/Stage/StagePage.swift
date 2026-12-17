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

/// A tab's page: the sky, the big numbers, NOCTIS on its sill and one card over them, then the rest of the page, which
/// scrolls up over the sky. Drag sideways across NOCTIS to turn it; tap it and it hops.
struct StagePage<Panel: View, Details: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StageState.self) private var stage
    @Environment(\.noctisActions) private var actions
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    @State private var tint: Double = 0.35
    @State private var dragging = false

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
            ScrollView {
                VStack(spacing: 0) {
                    hero(height: geo.size.height)
                    VStack(alignment: .leading, spacing: 28) {
                        details
                        MadeByOffhours()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metric.margin)
                    .padding(.top, 30)
                    .padding(.bottom, 40)
                    .background(alignment: .top) { detailsBackdrop }
                }
            }
            .scrollIndicators(.hidden)
            .background { backdrop.ignoresSafeArea() }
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

    private func hero(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                WeatherPill(weather: model.current, isDay: stage.look(at: Date(), adjust: adjustNow).isDay, action: actions.place)
                Spacer(minLength: 12)
                ProfileEyesButton(action: actions.profile)
            }
            .padding(.horizontal, 16)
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
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .frame(height: max(height, 560))
    }

    // MARK: Behind everything

    private var backdrop: some View {
        GeometryReader { geo in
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
                            StageNumerals(text: numerals(now))
                                .frame(height: geo.size.height * 0.2)
                                .blendMode(.difference)
                        }
                        .padding(.top, geo.size.height * 0.118)
                    }
                }
                .compositingGroup()

                TimelineView(.periodic(from: .now, by: Self.still ? 3600 : 2)) { context in
                    NoctisStageView(look: stage.look(at: context.date, adjust: adjustNow, fixed: skyTime), duration: 2, mood: mood, active: active)
                }

                SkyView(fade: stage.fade, place: stage.place, layer: .front, fixedTime: skyTime)
            }
        }
    }

    /// The page under the first screen: the night, with a soft edge where it meets the sky.
    private var detailsBackdrop: some View {
        Brand.night
            .overlay(alignment: .top) {
                LinearGradient(colors: [Brand.night.opacity(0), Brand.night], startPoint: .top, endPoint: .bottom)
                    .frame(height: 70)
                    .offset(y: -70)
            }
    }
}
