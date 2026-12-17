import SwiftUI
import NoctisCore

/// The first screen: NOCTIS waking up, and the ways in.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @Environment(\.preview) private var preview
    @Environment(\.dismiss) private var dismiss
    var signingIn = false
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
                        DeviceView(wakeUp: true)
                            .frame(width: deviceWidth(in: geo.size))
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
        .onChange(of: model.person != nil) { _, signed in if signed && signingIn { dismiss() } }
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
            Text(signingIn ? "Sign in" : "Own your off hours.")
                .noctis(.display, .night)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .secretDemoUnlock()
            Text(signingIn ? "Your clock stays linked to this phone." : "Set your alarm on the clock and put your phone away.")
                .noctis(.body, .nightSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let notice { Notice(text: notice.text, kind: notice.kind).padding(.bottom, 2) }
            if !signingIn {
                StageButton(title: model.local.onboarded ? "Continue" : "Link my NOCTIS") { model.continueAsGuest() }
                Button("Explore without a device") { preview.start() }
                    .frame(minHeight: 44).accessibilityHint("Uses sample data only")
            } else {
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
                Button("Cancel") { dismiss() }.frame(minHeight: 44)
            }
            SwiftUI.Link("Privacy", destination: Legal.privacy).font(.footnote).frame(minHeight: 44)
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

/// Places the app sends the owner to read.
enum Legal {
    static let privacy = URL(string: "https://offhours.tech/privacy")!
    static let contact = URL(string: "mailto:hello@offhours.tech")!
    static let site = URL(string: "https://offhours.tech")!
}
