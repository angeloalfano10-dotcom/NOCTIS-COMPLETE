import SwiftUI
import NoctisCore

/// Before the first night: NOCTIS asleep, breathing, and one thing to do. Poke it and it opens its eyes for a moment, then
/// thinks better of it.
struct EmptyNights: View {
    let start: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mood = EyeMood.sleep
    @State private var woken = 0
    @State private var nap: Task<Void, Never>?

    private static let mutters = ["Shh. Five more minutes.", "Still asleep. Mostly.", "You could try this too."]

    private var line: String {
        mood == .sleep ? "No nights yet" : Self.mutters[max(0, woken - 1) % Self.mutters.count]
    }

    var body: some View {
        VStack(spacing: 18) {
            Button(action: poke) {
                DeviceView(mood: mood, interactive: false)
                    .frame(width: 168)
                    .background { Halo() }
                    .overlay(alignment: .topTrailing) {
                        SleepyLetters(asleep: mood == .sleep).offset(x: 30, y: -26)
                    }
            }
            .buttonStyle(PressStyle(scale: 0.95, haptic: false))
            .accessibilityLabel("NOCTIS, asleep")
            .accessibilityHint("Wakes it for a moment")
            .padding(.top, 34)
            VStack(spacing: 8) {
                Text(line).noctis(.hero, .night)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                Text("Tap Start sleep tonight and leave NOCTIS by the bed. In the morning this page fills up with how the night went and what to try next.")
                    .noctis(.body, .custom(CoachInk.soft))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StageButton(title: "Go to Tonight", icon: "moon.stars.fill", action: start)
                .padding(.horizontal, -12)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .onDisappear {
            nap?.cancel()
            mood = .sleep
        }
    }

    private func poke() {
        nap?.cancel()
        Haptics.heartbeat()
        withAnimation(Pace.page) {
            woken += 1
            mood = .rest
        }
        AccessibilityNotification.Announcement(line).post()
        nap = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(Pace.page) { mood = .sleep }
        }
    }
}

/// The lamp's light on the wall behind it.
private struct Halo: View {
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Brand.amber.opacity(0.26), .clear], center: .center, startRadius: 10, endRadius: 170))
            .frame(width: 340, height: 340)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Three letters drifting up from someone asleep. They stand still with Reduce Motion and stop when nobody can see them.
private struct SleepyLetters: View {
    let asleep: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.activePage) private var active
    @Environment(\.scenePhase) private var phase
    @State private var seen = false

    private var drifting: Bool {
        #if DEBUG
        if Demo.scenario != nil && !Demo.live { return false }
        #endif
        return asleep && seen && active && phase == .active && !reduceMotion
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !drifting)) { time in
            Canvas { g, size in
                let t = drifting ? time.date.timeIntervalSinceReferenceDate / 4.2 : 0.2
                for i in 0..<3 {
                    let p = (t + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let x = size.width * CGFloat(0.2 + 0.5 * p + 0.06 * sin(p * 9))
                    let y = size.height * CGFloat(0.95 - 0.85 * p)
                    let seen = sin(p * .pi)
                    g.draw(Text("z").font(.system(size: CGFloat(12 + 14 * p), weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.dawn.opacity(0.9 * seen)),
                           at: CGPoint(x: x, y: y), anchor: .center)
                }
            }
        }
        .frame(width: 70, height: 92)
        .opacity(asleep ? 1 : 0)
        .onSeen { seen = $0 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
