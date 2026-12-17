import SwiftUI
import NoctisCore

/// The first screen: NOCTIS waking up, and the ways in.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private enum Provider { case google, apple }

    @State private var showEmail = LaunchState.current.showsEmail
    @State private var busy: Provider?
    @State private var notice: (text: String, kind: Notice.Kind)?
    @State private var arrived = false

    var body: some View {
        ZStack {
            NightSky(strength: 2.2).ignoresSafeArea()
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        OffhoursMark()
                            .padding(.top, 12)
                            .opacity(arrived ? 1 : 0)
                        Spacer(minLength: 12)
                        DeviceView(wakeUp: true, bloom: 0.6)
                            .frame(width: deviceWidth(in: geo.size))
                            .background { LampGlow().scaleEffect(1.6) }
                            .frame(maxWidth: .infinity)
                            .scaleEffect(arrived || reduceMotion ? 1 : 0.9)
                            .offset(y: arrived || reduceMotion ? 0 : 24)
                            .opacity(arrived ? 1 : 0)
                        Spacer(minLength: 20)
                        words
                            .opacity(arrived ? 1 : 0)
                            .offset(y: arrived || reduceMotion ? 0 : 10)
                    }
                    .padding(.horizontal, Metric.margin)
                    .padding(.bottom, 16)
                    .frame(minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showEmail) { EmailSheet().toasts() }
        .onAppear {
            guard !arrived else { return }
            if reduceMotion { arrived = true } else { withAnimation(Pace.page.delay(0.12)) { arrived = true } }
        }
    }

    private func deviceWidth(in size: CGSize) -> CGFloat {
        min(max(min(size.width - 72, size.height * 0.36), 190), 340)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                EyeDots(color: .white, dot: 7)
                TimelineView(.everyMinute) { timeline in
                    Text(Words.nowLine(at: adjustNow(timeline.date))).noctis(.small, .nightSecondary, tabular: true)
                }
            }
            Text("Own your off hours.")
                .noctis(.display, .night)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .secretDemoUnlock()
            Text("Set up NOCTIS, choose how it talks to you, connect your calendar, and see how you really sleep.")
                .noctis(.body, .nightSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let notice { Notice(text: notice.text, kind: notice.kind).padding(.bottom, 2) }
            // Apple's own button and Google's button as its branding guidelines draw it: not redrawn by us.
            if model.appleSignInEnabled {
                AppleSignInButton(busy: busy == .apple) { start(.apple) }
                    .disabled(busy != nil)
            }
            GoogleSignInButton(busy: busy == .google) { start(.google) }
                .disabled(busy != nil)
            PillButton(title: "Continue with email", kind: .secondary, icon: .glyph(.mail)) {
                notice = nil
                showEmail = true
            }
            .disabled(busy != nil)
            HStack(spacing: 4) {
                PillButton(title: "Use without an account", kind: .quiet, fills: false) { model.continueAsGuest() }
                    .disabled(busy != nil)
                Text("·").noctis(.small, .secondary).accessibilityHidden(true)
                PillButton(title: "Privacy", kind: .quiet, fills: false) { openURL(Legal.privacy) }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background {
            LinearGradient(colors: [Ink.night.opacity(0), Ink.night.opacity(0.9)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    private func start(_ provider: Provider) {
        guard busy == nil else { return }
        busy = provider
        notice = nil
        Task {
            defer { busy = nil }
            do {
                if provider == .google { try await model.signInWithGoogle() } else { try await model.signInWithApple() }
            } catch let error as AccountError {
                guard error != .cancelled else { return }
                notice = (error.message, error == .notConfigured ? .info : .error)
            } catch {
                notice = (AccountError.failed("").message, .error)
            }
        }
    }
}

/// The warm light a bedside lamp throws behind NOCTIS, breathing slowly, the way a room's light does at night.
private struct LampGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        RadialGradient(colors: [Ink.lamp.opacity(breathe ? 0.22 : 0.13), Ink.lamp.opacity(0)], center: .center,
                       startRadius: 0, endRadius: 200)
            .blur(radius: 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Pace.ambient(4.5)) { breathe = true }
            }
    }
}

/// Places the app sends the owner to read.
enum Legal {
    static let privacy = URL(string: "https://offhours.tech/privacy")!
    static let contact = URL(string: "mailto:hello@offhours.tech")!
    static let site = URL(string: "https://offhours.tech")!
}
