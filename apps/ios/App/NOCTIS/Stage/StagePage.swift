import SwiftUI
import NoctisCore

/// The sky every page shares: the weather it shows (fading slowly when it changes) and where the sun is worked out for.
@MainActor @Observable
final class StageState {
    private(set) var fade = SkyFade(nil)
    private(set) var lat: Double?
    private(set) var lon: Double?
    /// The colours on the glass of the page on screen: the tab bar wears them too.
    var ink = StageInk.night

    /// New weather or a new place from the model.
    func update(weather: CurrentWeather?, place: Place?) {
        #if DEBUG
        // The demo's pictures are taken at once: show its weather straight away instead of fading in from none.
        if Demo.scenario != nil { fade = SkyFade(weather) } else { fade.change(to: weather, at: Date()) }
        #else
        fade.change(to: weather, at: Date())
        #endif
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

    @State private var ink = StageInk.night
    @State private var dragging = false
    /// The top of the card, in the page's own space.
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
            let layout = StageLayout(page: geo.size, insets: geo.safeAreaInsets, pageTop: geo.frame(in: .global).minY,
                                     barTop: barTop)
            ScrollView {
                VStack(spacing: 0) {
                    hero(layout, height: layout.height - layout.safeTop)
                    VStack(alignment: .leading, spacing: 28) {
                        details
                        MadeByOffhours()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metric.margin)
                    .padding(.top, 56)
                    .padding(.bottom, 40 + layout.roomForBar)
                    .background(alignment: .top) { detailsBackdrop }
                    .environment(\.colorScheme, .dark)
                }
            }
            .scrollIndicators(.hidden)
            .background { backdrop(layout).ignoresSafeArea() }
            .refreshable {
                model.refresh(force: true)
                try? await Task.sleep(for: .milliseconds(400))
                while model.isRefreshing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
            }
        }
        .environment(\.stageInk, ink)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: InkKey(active: active, weather: stage.fade.weather?.condition, lat: stage.lat, lon: stage.lon)) {
            guard active else { return }
            // The glass and its words follow the sky, slowly, and the tab bar with them.
            ink = StageInk(stage.look(at: Date(), adjust: adjustNow, fixed: skyTime).tone)
            stage.ink = ink
            guard !Self.still else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                let next = StageInk(stage.look(at: Date(), adjust: adjustNow, fixed: skyTime).tone)
                guard next != ink else { continue }
                withAnimation(.linear(duration: 4)) {
                    ink = next
                    stage.ink = next
                }
            }
        }
    }

    /// What the glass's colours depend on: the page being on screen, the weather and the place. A change starts the work out
    /// again, so the card never keeps the colours of the sky it had before the forecast came in.
    private struct InkKey: Equatable {
        var active: Bool
        var weather: SkyCondition?
        var lat: Double?
        var lon: Double?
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

    /// What you touch on the first screen, placed where the mockup has it: the weather pill and the eyes at the top, the
    /// numbers (a tap changes what they're about), NOCTIS (drag to turn it, tap to make it hop) and the card.
    private func hero(_ l: StageLayout, height: CGFloat) -> some View {
        // This view starts at the top of the safe area; the layout counts from the top of the screen.
        let y0 = l.safeTop
        return ZStack(alignment: .topLeading) {
            WeatherPill(weather: model.current, isDay: stage.look(at: Date(), adjust: adjustNow).isDay, action: actions.place)
                .frame(maxWidth: l.width - 20 * l.u - 44 - 20 * l.u - 12, alignment: .leading)
                .offset(x: 20 * l.u, y: l.top(60) - y0)

            ProfileEyesButton(action: actions.profile)
                .offset(x: l.width - 20 * l.u - 44, y: l.top(60) - y0)

            TimelineView(.everyMinute) { context in
                let now = adjustNow(context.date)
                Button { numeralsAction?() } label: {
                    Color.clear.frame(width: l.width, height: 196 * l.u).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(numeralsAction == nil)
                .accessibilityElement()
                .accessibilityLabel(numeralsLabel(now))
                .accessibilityHint(numeralsHint ?? "")
                .accessibilityAddTraits(numeralsAction == nil ? .isStaticText : .isButton)
            }
            .offset(y: l.top(112) - y0)

            let modelTop = l.top(262) - y0
            Color.clear
                .frame(width: l.width, height: max(40, (panelTop > 0 ? panelTop : l.panelBottom - y0 - 188) - modelTop))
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
                .offset(y: modelTop)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                panel
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.heroSpace)).minY } action: { panelTop = $0 }
            }
            .padding(.horizontal, 16 * l.u)
            .frame(width: l.width, height: max(200, l.panelBottom - y0))
        }
        .frame(width: l.width, height: max(height, l.panelBottom - y0 + 20), alignment: .topLeading)
        .coordinateSpace(.named(Self.heroSpace))
    }

    private static var heroSpace: String { "stage.hero" }

    // MARK: Behind everything

    /// The sky, the big numbers set in Difference over it, the line above them, NOCTIS on its sill, the rain in front and
    /// a fine grain over it all, each where the mockup puts it. Counted from the top of the screen.
    private func backdrop(_ l: StageLayout) -> some View {
        let framing = l.framing
        let edges = NoctisScene.sillEdges(framing)
        let sill = (top: edges.top / Double(l.height), front: edges.front / Double(l.height))
        return ZStack(alignment: .topLeading) {
            // The sky and the numbers, blended together: Difference sets the white numbers in the sky's opposite colour,
            // pale gold on a rainy blue, deep blue on a bright morning.
            ZStack(alignment: .topLeading) {
                SkyView(fade: stage.fade, place: stage.place, layer: .back, fixedTime: skyTime, sill: sill)
                SkyView(fade: stage.fade, place: stage.place, layer: .fall, fixedTime: skyTime, sill: sill)
                TimelineView(.everyMinute) { context in
                    let text = numerals(adjustNow(context.date))
                    let size = StageNumerals.fitted(text, size: 196 * l.u, width: l.width - 24 * l.u)
                    // The mockup's box starts at 112 with a line as tall as the type; the digits' foot sits 0.852 of the
                    // size below it.
                    let baseline = l.top(112) + 0.852 * size
                    StageNumerals(text: text, size: 196 * l.u, width: l.width - 24 * l.u)
                        .frame(width: l.width)
                        .offset(y: baseline - StageNumerals.ascender(size))
                        .blendMode(.difference)
                }
            }
            .frame(width: l.width, height: l.height, alignment: .topLeading)
            .compositingGroup()

            TimelineView(.everyMinute) { context in
                Text(caption(adjustNow(context.date)))
                    .font(.system(size: 15, weight: .bold))
                    .kerning(-0.15)
                    .monospacedDigit()
                    .foregroundStyle(ink.caption)
                    .shadow(color: ink.captionHalo, radius: 7)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 24)
                    .frame(width: l.width)
                    .offset(y: l.top(106))
            }

            TimelineView(.periodic(from: .now, by: Self.still ? 3600 : 2)) { context in
                NoctisStageView(look: stage.look(at: context.date, adjust: adjustNow, fixed: skyTime), duration: 2, mood: mood, active: active,
                                framing: framing)
            }
            .frame(width: l.width, height: l.height)

            SkyView(fade: stage.fade, place: stage.place, layer: .front, fixedTime: skyTime, sill: sill)
                .frame(width: l.width, height: l.height)

            Grain()
                .frame(width: l.width, height: l.height)
        }
        .frame(width: l.width, height: l.height, alignment: .topLeading)
    }

    /// The page under the first screen: the night, with a soft edge where it meets the sky. It runs on past the end, so
    /// pulling the page up never shows the sill behind it.
    private var detailsBackdrop: some View {
        // The soft edge sits inside the page below the first screen: drawn above it, it made a dark band over the sill
        // at the foot of the first screen.
        VStack(spacing: 0) {
            LinearGradient(colors: [Brand.night.opacity(0), Brand.night], startPoint: .top, endPoint: .bottom)
                .frame(height: 44)
            Brand.night
        }
        .padding(.bottom, -1200)
    }
}

/// Where everything on a page's first screen goes: the mockup's positions on its 402 by 874 screen, scaled to this phone's
/// width, counted from the top of the safe area for what is near the top and from the tab bar for the card. NOCTIS sits
/// between, moved down by half of any room a taller phone has.
struct StageLayout {
    let width: CGFloat
    let height: CGFloat
    let safeTop: CGFloat
    /// Points on this phone for one of the mockup's.
    let u: CGFloat
    /// The top of the tab bar, from the top of the screen.
    let barTop: CGFloat

    init(page: CGSize, insets: EdgeInsets, pageTop: CGFloat, barTop measured: CGFloat) {
        width = page.width
        height = page.height + insets.top + insets.bottom
        safeTop = insets.top
        u = max(page.width, 300) / 402
        // Where MainView puts the bar: its foot 26 points above the bottom of the screen, 62 tall. (Measuring it from here
        // came out 8 points low, which dropped the card and NOCTIS under the mockup's places.)
        _ = measured
        _ = pageTop
        barTop = height - 26 - 62
    }

    func top(_ y: CGFloat) -> CGFloat { safeTop + (y - 62) * u }

    /// The card's bottom: 30 points over the bar, as the mockup.
    var panelBottom: CGFloat { barTop - 30 * u }

    /// How much more (or less) height this phone has than the mockup between its top and the card.
    var slack: CGFloat { panelBottom - top(756) }

    /// NOCTIS's middle and size: 24.85 points to the centimetre on the mockup's screen. The middle is 4.7 points right of
    /// the screen's: measured against the mockup on the Mac's pictures, where 25.7 put NOCTIS 21 points too far right.
    var framing: NoctisScene.Framing {
        let shrink = slack < 0 ? max(0.72, 1 + slack / 420) : 1
        let y = top(377.4) + (slack < 0 ? slack * 0.7 : slack * 0.5)
        return .init(screenHeight: Double(height), centre: (Double(width / 2 + 4.7 * u * shrink), Double(y)),
                     pointsPerCentimetre: Double(24.85 * u * shrink), width: Double(width))
    }

    /// Room under the page's last line for the bar.
    var roomForBar: CGFloat { max(0, height - barTop) + 20 }
}

/// The mockup's fine grain over the sky and NOCTIS: grey noise at 12% in Overlay, so the gradients never band.
private struct Grain: View {
    var body: some View {
        Image(uiImage: Self.tile)
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(0.12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static let tile: UIImage = {
        let side = 160
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            let v = UInt8.random(in: 70...186, using: &rng)
            let a = UInt8.random(in: 60...230, using: &rng)
            // Premultiplied grey.
            let p = UInt8(Int(v) * Int(a) / 255)
            bytes[i * 4] = p
            bytes[i * 4 + 1] = p
            bytes[i * 4 + 2] = p
            bytes[i * 4 + 3] = a
        }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }()
}
