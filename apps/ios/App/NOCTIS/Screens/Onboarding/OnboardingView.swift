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
            if scene.step != .welcome {
                StepsLine(step: scene.step)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .opacity(scene.leaving ? 0 : 1)
                    .transition(.opacity)
            }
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
    /// Only the screenshot demo opens the email page straight from here.
    @State private var showEmail = LaunchState.current.showsEmail
    @State private var showSignIn = false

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
        .sheet(isPresented: $showSignIn) { WelcomeView(signingIn: true).toasts() }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            WordByWord(text: "Own your off hours.", shown: scene.words)
                .accessibilityAddTraits(.isHeader)
                .secretDemoUnlock()
            Text("Set your alarm on the clock and put your phone away.")
                .noctis(.body, .night)
                .fixedSize(horizontal: false, vertical: true)
                .rises(scene.words, after: 0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        VStack(spacing: 8) {
            StageButton(title: model.local.onboarded ? "Continue without an account" : "Link NOCTIS") { start() }
            PillButton(title: model.local.onboarded ? "Sign in" : "I have an account · Sign in", kind: .secondary) {
                Haptics.bloom()
                showSignIn = true
            }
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
        QuietButton(title: "Look around with sample data") { preview.start() }
            .accessibilityHint("Opens the app with invented people and plans. Nothing is sent or saved.")
    }

    private var privacy: some View {
        SwiftUI.Link(destination: Legal.privacy) {
            Text("Privacy").underline().noctis(.small, .night).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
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
    init(start: Double, touch: ClosedRange<Double>, tapped: @escaping () -> Void = {}, @ViewBuilder content: @escaping () -> Content, @ViewBuilder bar: @escaping () -> Bar) {
        self.init(start: start, touch: touch, tapped: tapped, top: { EmptyView() }, content: content, bar: bar)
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
                    .noctis(.body, .night)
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
                .underline()
                .noctis(.small, .night)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .opacity(enabled ? 1 : 0.4)
    }
}

/// How far along: three short lines under the clock of the phone, the ones behind you lit.
private struct StepsLine: View {
    let step: OnboardingScene.Step
    private var at: Int { step == .link ? 0 : step == .wake ? 1 : 2 }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(i <= at ? 0.95 : 0.28))
                    .frame(width: i == at ? 26 : 12, height: 4)
            }
        }
        .animation(Pace.settle, value: at)
        .padding(.top, 8)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(at + 1) of 3")
    }
}

/// A headline that comes out of the dark one word after another.
struct WordByWord: View {
    let text: String
    let shown: Bool

    var body: some View {
        WordFlow(gap: 9, line: 2) {
            ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { i, word in
                Text(String(word))
                    .noctis(.display, .night)
                    .fixedSize()
                    .rises(shown, after: Double(i) * 0.13)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// Words side by side, on to the next line where one doesn't fit.
private struct WordFlow: Layout {
    let gap: CGFloat
    let line: CGFloat

    private func places(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, wide: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += tall + line; tall = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + gap
            wide = max(wide, x - gap)
            tall = max(tall, size.height)
        }
        return (points, CGSize(width: wide, height: y + tall))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}
