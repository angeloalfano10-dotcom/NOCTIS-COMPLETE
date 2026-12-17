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

/// A bounded viewport keeps the model independent of the height of translated or enlarged text.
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
    @ViewBuilder let panel: () -> Panel
    @ViewBuilder let details: () -> Details

    var body: some View {
        GeometryReader { proxy in
            let height = min(340, max(168, proxy.size.height * 0.43))
            ScrollView {
                VStack(spacing: 0) {
                    scene(height: height)
                        .frame(height: height)
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 0 } action: { visible = $0 }
                    panel().padding(.horizontal, 16).padding(.top, -16)
                    VStack(alignment: .leading, spacing: 26) {
                        details()
                        MadeByOffhours()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Metric.margin)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.refreshAndWait(force: true) }
        }
        .background(Brand.night.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SettingsButton() }
    }

    private func scene(height: CGFloat) -> some View {
        GeometryReader { geo in
            let w = Double(geo.size.width), h = Double(height)
            let frame = NoctisScene.Framing(screenHeight: h, centre: (w * 0.54, h * 0.46),
                                             pointsPerCentimetre: min(w / 17, h / 15), width: w)
            let edges = NoctisScene.sillEdges(frame)
            let sill = (top: edges.top / h, front: edges.front / h)
            if active && visible && phase == .active {
                ZStack {
                    SkyView(fade: stage.fade, place: stage.place, sill: sill)
                    SkyView(fade: stage.fade, place: stage.place, layer: .fall, sill: sill)
                    TimelineView(.periodic(from: .now, by: 5)) { time in
                        NoctisStageView(look: stage.look(at: time.date, adjust: adjust), duration: 2,
                                        mood: mood, active: true, framing: frame)
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.89), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .contentShape(Rectangle())
                .onTapGesture { if !reduce { NoctisScene.shared.hop() } }
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                    guard !reduce, dragging || abs(value.translation.width) > abs(value.translation.height) else { return }
                    dragging = true
                    NoctisScene.shared.drag(by: value.translation.width)
                }.onEnded { _ in settle() })
                .onDisappear { settle() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("NOCTIS bedside clock")
                .accessibilityAddTraits(.isImage)
            }
        }
    }

    private func settle() {
        if dragging { dragging = false; NoctisScene.shared.endDrag() }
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
