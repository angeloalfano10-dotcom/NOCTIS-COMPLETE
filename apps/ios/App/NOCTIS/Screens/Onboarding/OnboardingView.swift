import SwiftUI
import NoctisCore

/// Everything before the app itself: the welcome, then linking and the first alarm. One stage stays behind all of it.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noctisNow) private var adjustNow
    @State private var scene = OnboardingScene()

    var body: some View {
        ZStack {
            WorldBackdrop().ignoresSafeArea()
            Group {
                switch model.gate {
                case .welcome: WelcomePage(scene: scene).transition(.opacity)
                case .setup: SetupView(scene: scene).transition(.opacity)
                case .main: Color.clear
                }
            }
            .opacity(scene.leaving ? 0 : 1)
        }
        .preferredColorScheme(.dark)
        .onChange(of: reduceMotion) { _, now in
            scene.reduceMotion = now
            World.shared.still = now || OnboardingScene.still
        }
        .onAppear {
            scene.reduceMotion = reduceMotion
            World.shared.still = reduceMotion || OnboardingScene.still
            let c = Calendar.current.dateComponents([.hour, .minute], from: adjustNow(Date()))
            World.shared.set(now: Double((c.hour ?? 0) * 60 + (c.minute ?? 0)))
            scene.begin(at: model.gate == .setup ? .link : .welcome)
        }
        .onChange(of: model.gate) { _, gate in
            switch gate {
            case .welcome: scene.go(.welcome)
            case .setup: if scene.step == .welcome { scene.go(.link) }
            case .main: break
            }
        }
    }
}

// MARK: - The welcome

/// NOCTIS wakes up, and one button to begin. The button is there from the first moment; a tap anywhere else skips to the end.
struct WelcomePage: View {
    let scene: OnboardingScene
    @Environment(AppModel.self) private var model
    @Environment(\.preview) private var preview
    @State private var showEmail = LaunchState.current.showsEmail

    var body: some View {
        StepPage(start: 566, touch: 200...556, tapped: { scene.skip() }) {
            OffhoursMark()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metric.margin)
                .padding(.top, Design.y(70))
                .opacity(scene.words ? 1 : 0)
        } content: {
            words
        } bar: {
            actions
        }
        .sheet(isPresented: $showEmail) { EmailSheet().toasts() }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Own your off hours.")
                .noctis(.display, .night)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .secretDemoUnlock()
            Text("Set your alarm on the clock and put your phone away.")
                .noctis(.body, .nightSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(scene.words ? 1 : 0)
        .offset(y: scene.words ? 0 : 16)
    }

    private var actions: some View {
        VStack(spacing: 6) {
            StageButton(title: model.local.onboarded ? "Continue" : "Link my NOCTIS") { start() }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    explore
                    Spacer(minLength: 12)
                    privacy
                }
                VStack(spacing: 0) {
                    explore
                    privacy
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var explore: some View {
        QuietButton(title: "Explore without a device") { preview.start() }
            .accessibilityHint("Uses sample data only")
    }

    private var privacy: some View {
        SwiftUI.Link(destination: Legal.privacy) {
            Text("Privacy").noctis(.small, .nightSecondary).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func start() {
        if model.local.onboarded {
            scene.leave { model.continueAsGuest() }
        } else {
            model.continueAsGuest()
        }
    }
}

// MARK: - The parts every step shares

/// The frame of a step: the world at the top, where a finger finds NOCTIS, the step's words and controls under it, and its actions
/// at the thumb. At the accessibility text sizes the actions join the page, so nothing is ever covered or cut off.
struct StepPage<Top: View, Content: View, Bar: View>: View {
    /// How far down the design the words begin, and between which heights a finger finds NOCTIS and the lake.
    let start: Double
    let touch: ClosedRange<Double>
    var tapped: () -> Void = {}
    @ViewBuilder let top: () -> Top
    @ViewBuilder let content: () -> Content
    @ViewBuilder let bar: () -> Bar
    @Environment(\.dynamicTypeSize) private var typeSize

    private var pinned: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                NoctisTouch(tapped: { _ in tapped() })
                    .frame(height: Design.y(touch.upperBound - touch.lowerBound))
                    .padding(.top, Design.y(touch.lowerBound))
                top()
                VStack(spacing: 0) {
                    content()
                    if !pinned { bar().padding(.top, 24) }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Metric.margin)
                .padding(.top, Design.y(start))
                .padding(.bottom, 14)
            }
            .movesWorld(true)
        }
        .ignoresSafeArea(edges: .top)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinned {
                bar()
                    .padding(.horizontal, Metric.margin)
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                    .background {
                        LinearGradient(colors: [Brand.night.opacity(0), Brand.night], startPoint: .top, endPoint: .init(x: 0.5, y: 0.25))
                            .ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false)
                    }
            }
        }
    }
}

extension StepPage where Top == EmptyView {
    init(start: Double, touch: ClosedRange<Double>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder bar: @escaping () -> Bar) {
        self.init(start: start, touch: touch, top: { EmptyView() }, content: content, bar: bar)
    }
}

/// The heading of a step and the line under it.
struct StepWords: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .noctis(.hero, .night)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .noctis(.body, .nightSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Pace.state, value: title)
    }
}

/// A way out or a side door: plain words, a full-size target, and the same give as every other button.
struct QuietButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .noctis(.small, .nightSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .opacity(enabled ? 1 : 0.4)
    }
}
