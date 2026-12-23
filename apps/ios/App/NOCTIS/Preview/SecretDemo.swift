import SwiftUI

/// A quick run of taps: `needed` taps, each no more than `gap` seconds after the one before, are a "combo".
/// Pure, so the unit tests can check it without a screen.
struct TapCombo {
    var needed = 7
    var gap: TimeInterval = 1.2
    private var last: Date?
    private var count = 0

    init(needed: Int = 7, gap: TimeInterval = 1.2) {
        self.needed = needed
        self.gap = gap
    }

    /// Records a tap. Returns true on the tap that completes the combo (and starts counting again).
    mutating func tap(at now: Date = Date()) -> Bool {
        if let last, now.timeIntervalSince(last) > gap { count = 0 }
        last = now
        count += 1
        if count >= needed {
            count = 0
            last = nil
            return true
        }
        return false
    }
}

/// Where the secret demo and the testing mode are allowed: Xcode builds only. Never in a build that goes to Apple. App Review
/// runs with the same sandbox receipt as TestFlight, so a receipt check would leave them open on the reviewer's phone.
enum TestBuild {
    static var allowsSecretDemo: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}

/// Seven quick taps open the app on sample data (the same preview as "Look around with sample data": nothing is sent or
/// saved, a banner says so, Leave goes back). It sits on the big greeting of the first screen, and on the version line in Profile.
struct SecretDemoUnlock: ViewModifier {
    @Environment(\.preview) private var preview
    @State private var combo = TapCombo()

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                guard TestBuild.allowsSecretDemo, !preview.isOn else { return }
                if combo.tap() {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    preview.start()
                }
            }
    }
}

extension View {
    /// See `SecretDemoUnlock`.
    func secretDemoUnlock() -> some View { modifier(SecretDemoUnlock()) }
}
