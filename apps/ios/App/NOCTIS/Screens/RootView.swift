import SwiftUI
import NoctisCore

/// Decides which part of the app to show: welcome, first-time setup, or the app itself.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    @State private var firstAlarm = false

    var body: some View {
        ZStack {
            Ink.page.ignoresSafeArea()
            if model.loaded { content }
        }
        .animation(Pace.page, value: model.gate)
        .animation(Pace.page, value: model.loaded)
        .safeAreaInset(edge: .top, spacing: 0) { if model.gate != .main { SampleBanner() } }
        .onChange(of: model.gate) { _, gate in if gate == .main { firstAlarm = false } }
        .toasts()
        .task { model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.appBecameActive() }
        }
        .environment(\.noctisNow, clock)
        #if DEBUG
        .modifier(ForcedAppearance())
        #endif
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if LaunchState.current.showsDesign {
            DesignGallery()
        } else {
            gate
        }
        #else
        gate
        #endif
    }

    @ViewBuilder private var gate: some View {
        switch model.gate {
        case .welcome: WelcomeView().transition(.opacity)
        case .setup: SetupView(firstAlarm: $firstAlarm).transition(.opacity)
        case .main: MainView(firstAlarm: firstAlarm).transition(.opacity)
        }
    }

    /// The demo keeps the clock still, so the screens read the same on every run; testing mode can move it.
    private var clock: @Sendable (Date) -> Date {
        #if DEBUG
        if Demo.scenario != nil {
            let fixed = Demo.clock
            return { _ in fixed }
        }
        #endif
        return TestLab.shared.clock
    }
}

#if DEBUG
/// A screenshot can ask for an appearance with `-NOCTIS_APPEARANCE dark`. When it asks for none, nothing at all is applied:
/// even `.preferredColorScheme(nil)` out here cancels the dark that the Welcome screen asks for itself, and that left
/// the Welcome text black on the night sky in the second screenshot run.
private struct ForcedAppearance: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        switch Demo.appearance {
        case "dark": content.preferredColorScheme(.dark)
        // The app is set in the night only (Info.plist), so a request for Light changes nothing.
        default: content
        }
    }
}
#endif
