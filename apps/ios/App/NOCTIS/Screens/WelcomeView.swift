import SwiftUI
import NoctisCore

/// The way in. On a new phone it is the opening scene (`OnboardingView`); opened from the account page it asks for a sign-in.
struct WelcomeView: View {
    var signingIn = false

    var body: some View {
        if signingIn { SignInPage() } else { OnboardingView() }
    }
}

/// Signing in, over the app. NOCTIS is the drawn one here: the page underneath is still showing the other.
private struct SignInPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Provider { case google, apple }

    @State private var showEmail = LaunchState.current.showsEmail
    @State private var busy: Provider?
    @State private var notice: (text: String, kind: Notice.Kind)?
    /// Each sign-in that worked makes the eyes hop.
    @State private var hops = 0

    private var pinned: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        ZStack {
            NightSky(strength: 2.2).ignoresSafeArea()
            GeometryReader { geo in
                ScrollView {
                    page(geo.size)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinned { actions.padding(.horizontal, Metric.margin).padding(.bottom, 6).background { shade } }
        }
        .onChange(of: model.person != nil) { _, signed in if signed { welcomeBack() } }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showEmail) { EmailSheet().toasts() }
    }

    private func page(_ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            OffhoursMark().padding(.top, 24).arrives(0)
            Spacer(minLength: 12)
            DeviceView(wakeUp: true, hopSignal: hops)
                .frame(width: min(max(min(size.width - 72, size.height * 0.4), 160), 340))
                .frame(maxWidth: .infinity)
                .arrives(1)
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 10) {
                Text("Sign in")
                    .noctis(.display, .night)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .secretDemoUnlock()
                Text("Optional. An account tells NOCTIS your name. Your settings stay on this phone and your clock.")
                    .noctis(.body, .night)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .arrives(2)
            if !pinned { actions.padding(.top, 24) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metric.margin)
        .padding(.bottom, 16)
        .frame(minHeight: size.height)
    }

    private var shade: some View {
        LinearGradient(colors: [Ink.night.opacity(0), Ink.night.opacity(0.9)], startPoint: .top, endPoint: .center)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let notice {
                Notice(text: notice.text, kind: notice.kind).padding(.bottom, 2).transition(.opacity)
            }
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
                Haptics.bloom()
            }
            .disabled(busy != nil)
            HStack {
                QuietButton(title: "Cancel") { dismiss() }
                Spacer(minLength: 12)
                SwiftUI.Link(destination: Legal.privacy) {
                    Text("Privacy").underline().noctis(.small, .night).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 14)
        .animation(Pace.state, value: notice?.text)
    }

    /// The eyes hop, then the page closes by itself.
    private func welcomeBack() {
        Haptics.success()
        hops += 1
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            dismiss()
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
                show(error.message, error == .notConfigured ? .info : .error)
            } catch {
                show(AccountError.failed("").message, .error)
            }
        }
    }

    private func show(_ text: String, _ kind: Notice.Kind) {
        notice = (text, kind)
        if kind == .error { Haptics.error() } else { Haptics.warning() }
    }
}

/// Places the app sends the owner to read.
enum Legal {
    static let privacy = URL(string: "https://offhours.tech/privacy")!
    static let contact = URL(string: "mailto:hello@offhours.tech")!
    static let site = URL(string: "https://offhours.tech")!
}
