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

/// A bounded viewport keeps the model independent of the height of translated or enlarged text.
/// What was tapped on a stage page, for the testing mode's secret knock.
enum StageKnock { case greeting, noctis }

struct StagePage<Panel: View, Details: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StageState.self) private var stage
    @Environment(\.noctisActions) private var actions
    @Environment(\.noctisNow) private var adjust
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @State private var dragging = false
    @State private var visible = true
    let title: String
    let mood: StageMood
    let active: Bool
    var startSleep: (() -> Void)? = nil
    var greeting: String? = nil
    var deadline: Date? = nil
    var caption: String? = nil
    /// The words over the big time: what that time is.
    var deadlineLabel = "Next alarm"
    var deadlineIcon = "alarm.fill"
    /// A tap on the big time, where it can be changed.
    var openDeadline: (() -> Void)? = nil
    /// Taps on the greeting and on NOCTIS, for the testing mode's secret knock.
    var knock: ((StageKnock) -> Void)? = nil
    @GestureState private var touching = false
    @State private var pulling = false
    @State private var armed = false
    @ViewBuilder let panel: () -> Panel
    @ViewBuilder let details: () -> Details

    var body: some View {
        GeometryReader { proxy in
            let height = greeting == nil ? min(340, max(168, proxy.size.height * 0.43))
                : min(252, max(154, proxy.size.height * 0.29))
            ScrollView {
                VStack(spacing: 0) {
                    SampleBanner()
                    if let greeting {
                        StageHeadline(greeting: greeting, deadline: deadline, caption: caption, label: deadlineLabel, icon: deadlineIcon,
                                      knock: knock, open: openDeadline)
                            // Over the scene, which reaches up behind the words so a hat on NOCTIS is never cut off.
                            .zIndex(1)
                            .arrives(0, rise: 10)
                            .modifier(DriftsAway(rate: 0.35, fades: true))
                    }
                    scene(height: height)
                        .frame(height: height)
                        .modifier(DriftsAway(rate: 0.22, fades: false))
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 0 } action: { visible = $0 }
                    panel().padding(.horizontal, 16).padding(.top, -16).arrives(2, rise: 34)
                    VStack(alignment: .leading, spacing: 26) {
                        details()
                        MadeByOffhours()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Metric.margin)
                    .arrives(4)
                }
            }
            .leavesRoomForBar()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.refreshAndWait(force: true) }
        }
        .background { WeatherCanvas() }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SettingsButton() }
    }

    private func scene(height: CGFloat) -> some View {
        GeometryReader { geo in
            let w = Double(geo.size.width), h = Double(height)
            let ppcm = min(w / 17, h / 15)
            // The view reaches `lift` above its slot, behind the words over it, for whatever NOCTIS has on its head.
            let lift = ppcm * 4.5
            let frame = NoctisScene.Framing(screenHeight: h + lift, centre: (w * 0.54, h * 0.46 + lift),
                                             pointsPerCentimetre: ppcm, width: w)
            let edges = NoctisScene.sillEdges(frame)
            let sill = (top: edges.top / (h + lift), front: edges.front / (h + lift))
            if active && visible && phase == .active {
                ZStack {
                    SkyView(fade: stage.fade, place: stage.place, layer: .fall, sill: sill)
                    TimelineView(.periodic(from: .now, by: 5)) { time in
                        NoctisStageView(look: stage.look(at: time.date, adjust: adjust), duration: 2,
                                        mood: mood, active: true, framing: frame)
                    }
                }
                .frame(width: w, height: h + lift)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.83), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .contentShape(Path(CGRect(x: 0, y: lift, width: w, height: h)))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
                    // Where NOCTIS stands on the screen, for the night screen to take over from the same spot.
                    guard startSleep != nil else { return }
                    NoctisScene.shared.homeSpot = NoctisScene.Spot(
                        centre: CGPoint(x: rect.minX + frame.centre.x, y: rect.minY + frame.centre.y - Double(NoctisScene.liftHeight) * ppcm),
                        pointsPerCentimetre: ppcm)
                }
                .onTapGesture {
                    knock?(.noctis)
                    if !reduce { Haptics.poke(NoctisScene.shared.poke()) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                    guard !pulling, !reduce, dragging || abs(value.translation.width) > abs(value.translation.height) else { return }
                    if !dragging { Haptics.selection() }
                    dragging = true
                    NoctisScene.shared.drag(by: value.translation.width)
                }.onEnded { _ in settle() })
                .overlay {
                    if startSleep != nil {
                        Color.clear
                            .frame(width: frame.pointsPerCentimetre * 8, height: frame.pointsPerCentimetre * 8)
                            .contentShape(Rectangle())
                            .highPriorityGesture(sleepPull)
                            .offset(x: -w * 0.045, y: -h * 0.04 + lift / 2)
                    }
                }
                .overlay(alignment: .bottom) {
                    if pulling {
                        Label(armed ? "Release to start sleep" : "Pull down to sleep",
                              systemImage: armed ? "moon.fill" : "arrow.down")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.black.opacity(0.7), in: Capsule())
                            .padding(.bottom, 24).allowsHitTesting(false)
                    }
                }
                .offset(y: -lift)
                .onChange(of: touching) { _, down in if !down { settle() } }
                .onDisappear { settle() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("NOCTIS bedside clock")
                .accessibilityAddTraits(.isImage)
            }
        }
    }

    // Limit the shortcut to the face so pulling down beside the clock still refreshes.
    private var sleepPull: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($touching) { _, down, _ in down = true }
            .onChanged { value in
                let x = value.translation.width, y = value.translation.height
                if !pulling && !reduce && (dragging || abs(x) > abs(y)) {
                    if !dragging { Haptics.selection() }
                    dragging = true
                    NoctisScene.shared.drag(by: x)
                    return
                }
                guard !dragging else { return }
                if !pulling {
                    guard y > abs(x) * 1.3 else { return }
                    pulling = true
                }
                let ready = y >= 76 && y > abs(x) * 1.3
                if ready && !armed { Haptics.land() }
                armed = ready
                if !reduce { NoctisScene.shared.followPull(max(0, min(y / 76, 1))) }
            }
            .onEnded { value in
                let delta = value.translation
                let commit = pulling && armed && delta.height >= 76 && delta.height > abs(delta.width) * 1.3
                settle()
                if commit && active && phase == .active { startSleep?() }
            }
    }

    private func settle() {
        if pulling {
            pulling = false
            armed = false
            NoctisScene.shared.followPull(0)
        }
        if dragging { dragging = false; NoctisScene.shared.endDrag() }
    }
}

/// The words over NOCTIS: a greeting, what the big time is, the time itself and how long until then. Where the time can be
/// changed, the time is the button.
private struct StageHeadline: View {
    let greeting: String
    let deadline: Date?
    let caption: String?
    let label: String
    let icon: String
    let knock: ((StageKnock) -> Void)?
    let open: (() -> Void)?

    var body: some View {
        VStack(spacing: 4) {
            Text(greeting)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .contentShape(Rectangle())
                .onTapGesture { knock?(.greeting) }
            if let deadline {
                Label(label, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.dawn)
                    .padding(.top, 8)
                if let open {
                    Button(action: open) { BigTime(date: deadline).contentShape(Rectangle()) }
                        .buttonStyle(PressStyle(scale: 0.96))
                        .accessibilityHint("Changes the alarm")
                } else {
                    BigTime(date: deadline)
                }
            }
            if let caption {
                Text(caption).font(.headline.weight(.medium)).contentTransition(.numericText())
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.48), radius: 8, y: 2)
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .animation(Pace.settle, value: deadline)
        .animation(Pace.state, value: caption)
    }
}

/// A time of day as large as the page allows: Sora, thin as the numbers on NOCTIS's own screen, AM or PM small beside it.
struct BigTime: View {
    let date: Date
    var size: CGFloat = 86

    private var half: String? {
        let bits = date.formatted(date: .omitted, time: .shortened).split(whereSeparator: { $0.isWhitespace })
        return bits.count == 2 ? String(bits[1]) : nil
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Numerals.clock(date))
                .font(.sora(size, .extraLight))
                .monospacedDigit()
                .contentTransition(.numericText())
            if let half { Text(half).font(.sora(size * 0.24, .regular, relativeTo: .title3)) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(date: .omitted, time: .shortened))
    }
}

/// As the page scrolls up, the scene lags behind it, so the window feels deep.
private struct DriftsAway: ViewModifier {
    let rate: CGFloat
    let fades: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let rate = reduceMotion ? 0 : self.rate, fades = self.fades
        content.visualEffect { view, proxy in
            let up = max(0, -proxy.frame(in: .scrollView).minY)
            return view
                .offset(y: up * rate)
                .opacity(fades ? max(0, 1 - up / 190) : 1)
        }
    }
}

/// One stationary sky behind the whole scroll view, including both safe areas.
struct WeatherCanvas: View {
    @Environment(StageState.self) private var stage
    @Environment(\.noctisNow) private var adjust
    @Environment(\.activePage) private var active
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var quiet = false

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let look = stage.look(at: tick.date, adjust: adjust)
            let horizon = look.gradient.last?.color ?? Brand.dawn
            let zenith = look.gradient.first?.color ?? Brand.night
            ZStack {
                if active && !quiet && phase == .active {
                    SkyView(fade: stage.fade, place: stage.place)
                } else {
                    LinearGradient(colors: look.gradient.map { $0.color }, startPoint: .top, endPoint: .bottom)
                }
                LinearGradient(stops: [
                    .init(color: .black.opacity(quiet ? 0.54 : 0.34), location: 0),
                    .init(color: .clear, location: 0.24),
                    .init(color: zenith.opacity(0.44), location: 0.55),
                    .init(color: Color(hex: 0x18233F).opacity(0.82), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [horizon.opacity(0.46), .clear],
                               center: UnitPoint(x: 1.12, y: 0.72), startRadius: 0, endRadius: 355)
                RadialGradient(colors: [Brand.dawn.opacity(look.isDay ? 0.19 : 0.10), .clear],
                               center: UnitPoint(x: -0.08, y: 0.98), startRadius: 0, endRadius: 300)
                LinearGradient(colors: [.clear, .black.opacity(opaque ? 0.65 : 0.38)],
                               startPoint: UnitPoint(x: 0.5, y: quiet ? 0 : 0.32), endPoint: .center)
                if quiet { Color(hex: 0x151C37).opacity(0.35) }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SettingsButton: ToolbarContent {
    @Environment(\.noctisActions) private var actions
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: actions.profile) {
                Label("Settings", systemImage: "gearshape").frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}
