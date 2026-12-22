import AuthenticationServices
import SwiftUI

/// Apple's own Sign in with Apple button (`ASAuthorizationAppleIDButton`): Apple draws the logo, the words and the shape, and
/// translates them, as its Human Interface Guidelines ask. A tap runs the app's own sign-in (the nonce and Firebase steps in
/// `FirebaseAccountService`). White on the dark Welcome screen, as Apple's guidelines advise for a dark background.
struct AppleSignInButton: View {
    var busy = false
    let action: () -> Void

    var body: some View {
        ZStack {
            AppleButtonView(action: {
                Haptics.tap()
                action()
            })
                .opacity(busy ? 0.5 : 1)
                .allowsHitTesting(!busy)
            if busy {
                EyesLoader(width: 46, color: Color(hex: 0x1F1F1F))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(Pace.state, value: busy)
        .frame(maxWidth: .infinity, minHeight: Metric.controlHeight, maxHeight: Metric.controlHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(busy ? "Continue with Apple, working" : "Continue with Apple")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if !busy { action() } }
    }
}

private struct AppleButtonView: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(authorizationButtonType: .continue, authorizationButtonStyle: .white)
        button.cornerRadius = Metric.controlHeight / 2
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ view: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}

/// The Google sign-in button as Google's branding guidelines draw it (developers.google.com/identity/branding-guidelines,
/// read 13 Dec 2026): the dark theme (fill #131314, a 1 pt #8E918F stroke inside, text #E3E3E3), the pill shape, the
/// standard full-colour "G" unchanged, and on iOS 16 pt before the logo, 12 pt after it and 16 pt after the words.
/// "Continue with Google" is one of Google's own texts. Google Sans isn't licensed for apps, so the words use the system font
/// at medium weight, which Google's own iOS button does as well.
struct GoogleSignInButton: View {
    var busy = false
    let action: () -> Void

    private static let fill = Color(hex: 0x131314)
    private static let stroke = Color(hex: 0x8E918F)
    private static let text = Color(hex: 0xE3E3E3)

    var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 12) {
                    GoogleG(size: 20)
                    Text("Continue with Google")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Self.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 16)
                .padding(.trailing, 16)
                .opacity(busy ? 0 : 1)
                if busy {
                    EyesLoader(width: 46, color: Self.text).transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, minHeight: Metric.controlHeight)
            .background(Capsule().fill(Self.fill))
            .overlay(Capsule().strokeBorder(Self.stroke, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(haptic: true))
        .disabled(busy)
        .animation(Pace.state, value: busy)
        .accessibilityLabel(busy ? "Continue with Google, working" : "Continue with Google")
    }
}
