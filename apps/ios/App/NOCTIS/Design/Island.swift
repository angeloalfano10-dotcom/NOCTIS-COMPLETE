import SwiftUI
import NoctisCore

/// A short line that drops in under the top of the screen and leaves by itself: "Saved", "NOCTIS linked".
struct Island: View {
    let text: String

    var body: some View {
        Text(text)
            .noctis(.label)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .floatingSurface(Capsule())
            .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
            .padding(.horizontal, Metric.margin)
            .accessibilityElement(children: .combine)
    }
}

/// Which toast VoiceOver has been told about, so a sheet over the app (which applies the layer too) doesn't say it twice.
@MainActor
private enum Announced {
    static var count = 0
}

/// Shows what the model wants said, above everything else on the screen it is applied to. Sheets cover the root of the app,
/// so each sheet applies it too.
private struct ToastLayer: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                ZStack {
                    if let text = model.toast {
                        Island(text: text)
                            .id(model.toastCount)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.top, 6)
                .animation(Pace.page, value: model.toastCount)
                .animation(Pace.state, value: model.toast == nil)
                .allowsHitTesting(false)
            }
            .onChange(of: model.toastCount) { _, count in
                guard Announced.count != count, let text = model.toast else { return }
                Announced.count = count
                AccessibilityNotification.Announcement(text).post()
            }
    }
}

extension View {
    func toasts() -> some View { modifier(ToastLayer()) }
}
