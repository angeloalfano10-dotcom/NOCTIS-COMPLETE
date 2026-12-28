import SwiftUI
import NoctisCore

/// Where on Earth the sun is worked out for.
@MainActor @Observable
final class StageState {
    private(set) var place: (lat: Double, lon: Double)?

    func update(place new: Place?) {
        guard let new else { place = nil; return }
        #if DEBUG
        if Demo.scenario != nil {
            // The demo's clock is the simulator's own time zone: move Limassol's sun there, so 21:14 on the clock is
            // evening on the sky wherever the pictures are taken.
            place = (new.lat, new.lon - 30 + Double(TimeZone.current.secondsFromGMT()) / 240)
            return
        }
        #endif
        place = (new.lat, new.lon)
    }
}

/// What was tapped on Tonight, for the testing mode's secret knock.
enum StageKnock { case greeting, noctis }

/// The night that every page of words sits on.
struct WeatherCanvas: View {
    var quiet = true
    var body: some View { Brand.night.ignoresSafeArea().accessibilityHidden(true) }
}

/// The full-size page the world shows through.
struct WorldPage<Content: View>: View {
    /// Pulling down asks NOCTIS again.
    var refresh = false
    @ViewBuilder let content: (CGFloat) -> Content
    @Environment(AppModel.self) private var model
    @Environment(\.activePage) private var active
    @Environment(\.worldPage) private var behind
    @State private var scrolled = false

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in
                if refresh {
                    scroll(geo.size.height).refreshable { await model.refreshAndWait(force: true) }
                } else {
                    scroll(geo.size.height)
                }
            }
            .ignoresSafeArea(edges: .top)
            StatusBarShade().opacity(scrolled ? 1 : 0)
                .animation(Pace.state, value: scrolled)
        }
        .background { WorldBackdrop(active: behind).ignoresSafeArea() }
    }

    private func scroll(_ height: CGFloat) -> some View {
        ScrollView {
            content(height)
                .frame(maxWidth: .infinity, alignment: .top)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -8 } action: { scrolled = $0 }
                .movesWorld(active)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Keeps the phone's clock and battery readable over words that scroll up under them.
struct StatusBarShade: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 1).background(Brand.night, ignoresSafeAreaEdges: .top)
            LinearGradient(colors: [Brand.night, Brand.night.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Words that come up from a little below when their moment is there.
struct Rises: ViewModifier {
    let shown: Bool
    var after = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 18)
            .blur(radius: shown || reduceMotion ? 0 : 6)
            .animation(reduceMotion ? Pace.state : .spring(duration: 0.8, bounce: 0.12).delay(shown ? after : 0), value: shown)
    }
}

extension View {
    func rises(_ shown: Bool, after: Double = 0) -> some View { modifier(Rises(shown: shown, after: after)) }
}
