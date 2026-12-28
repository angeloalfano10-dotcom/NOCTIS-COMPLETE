import SwiftUI
import NoctisCore

/// Just linked: NOCTIS opens its eyes, a ring of lamplight spreads from it, and it offers the first alarm.
struct LinkedMoment: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Closes this and opens a new alarm.
    let onAlarm: () -> Void
    @State private var hops = 0
    @State private var rings = 0

    private var canSetAlarm: Bool { model.clockAnswers && model.alarms != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ZStack {
                    LampRings(trigger: rings).frame(width: 250, height: 170)
                    DeviceView(wakeUp: true, hopSignal: hops).frame(width: 132)
                }
                .padding(.top, 30)
                Text("NOCTIS is linked")
                    .noctis(.display)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .arrives(2)
                StatusLine(centered: true).arrives(3)
                Text(canSetAlarm ? "Set your first alarm now." : "You can set alarms as soon as NOCTIS answers.")
                    .noctis(.body, .secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .arrives(4)
                VStack(spacing: 4) {
                    if canSetAlarm {
                        StageButton(title: "Set my first alarm", action: onAlarm)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    PillButton(title: canSetAlarm ? "Not now" : "Done", kind: .quiet) { dismiss() }
                }
                .padding(.top, 8)
                .animation(Pace.settle, value: canSetAlarm)
                .arrives(5)
            }
            .padding(.horizontal, Metric.margin)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { SheetBackdrop() }
        .presentationDetents([.fraction(0.68), .large])
        .presentationDragIndicator(.visible)
        .task {
            Haptics.heartbeat()
            try? await Task.sleep(for: .milliseconds(1100))         // its eyes are open by then
            guard !Task.isCancelled else { return }
            rings += 1
            hops += 1
        }
    }
}
