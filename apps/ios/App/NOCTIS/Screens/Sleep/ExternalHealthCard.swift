import SwiftUI
import UIKit
import NoctisCore

/// Optional read-only Apple Health summary displayed separately from NOCTIS room-sound results.
/// Refusing Health access leaves alarms, Tonight, and room-sound reviews unaffected.
struct ExternalHealthCard: View {
    let referenceNight: SleepNight?
    /// Offered once: with this, the card can also be put away before connecting.
    var notNow: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var busy = false

    private var subtitle: String {
        switch model.externalSleepAccess {
        case .allowed: return "Read only, kept apart from NOCTIS’s estimate"
        case .requestedNoData: return referenceNight == nil ? "Read only" : "No sleep data found yet"
        case .denied: return "Not connected. Apple Health didn’t finish."
        case .notAsked: return "Optional, off by default"
        case .unavailable: return "Not available on this device"
        }
    }

    private var glyphBox: some View {
        Image(systemName: "heart.text.square")
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(Ink.accent)
            .frame(width: 44, height: 44)
            .background(Ink.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Apple Health")
                .noctis(.label)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .noctis(.small, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var action: some View {
        switch model.externalSleepAccess {
        case .unavailable:
            EmptyView()
        case .denied:
            SmallPill(title: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .notAsked:
            // Before the first tracked night too: the permission can be given then, and the figures follow with the night.
            SmallPill(title: "Connect", prominent: true, busy: busy) { ask() }
        case .allowed, .requestedNoData:
            if referenceNight != nil {
                SmallPill(title: "Refresh", busy: busy) { ask() }
            }
        }
    }

    private func ask() {
        guard !busy else { return }
        busy = true
        Task {
            if let night = referenceNight {
                await model.loadExternalSleep(for: night)
            } else {
                await model.requestExternalSleepAccess()
            }
            busy = false
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .noctis(.small, .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Asked, and no night to compare yet. Apple never tells an app whether reading was allowed, so the words don't claim it was.
    private static let waiting = "Sleep from Apple Health appears here after your first tracked night, if you allowed it."

    /// NOCTIS's own figure for the same night, to stand beside Apple Health's.
    private var ours: Double? {
        SleepDesk.shared.insights.nights
            .first { $0.id == referenceNight?.id && $0.estimate.isReadable }?.estimate.asleep
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        glyphBox
                        words
                        Spacer(minLength: 8)
                        action
                    }
                    HStack(alignment: .top, spacing: 14) {
                        glyphBox
                        VStack(alignment: .leading, spacing: 12) {
                            words
                            action
                        }
                        Spacer(minLength: 0)
                    }
                }

                switch model.externalSleepAccess {
                case .allowed:
                    if let summary = model.externalSleepSummary, let night = referenceNight,
                       summary.start == night.start, summary.end == night.end {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Source: Apple Health")
                                .noctis(.footnote, .secondary)
                            if let ours {
                                Text("NOCTIS’s estimate: \(sleepDuration(ours * 60))")
                                    .noctis(.small, .primary, tabular: true)
                            }
                            if summary.asleepDuration > 0 {
                                Text("Asleep in Health: \(sleepDuration(summary.asleepDuration))")
                                    .noctis(.small, .primary, tabular: true)
                            }
                            if summary.inBedDuration > 0 {
                                Text("In bed in Health: \(sleepDuration(summary.inBedDuration))")
                                    .noctis(.small, .primary, tabular: true)
                            }
                            Text("Only this night. Records that overlap count once.")
                                .noctis(.footnote, .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if referenceNight == nil {
                        line(Self.waiting)
                    } else {
                        line(busy ? "Checking Apple Health for this night." : "Apple Health has no sleep for this night, or reading is turned off in the Health app.")
                    }
                case .requestedNoData:
                    line(referenceNight == nil ? Self.waiting
                         : "Apple Health has no sleep for this night, or reading is turned off in the Health app.")
                case .denied:
                    line("Check Health access in Settings. Your nights and alarms work without it.")
                case .notAsked:
                    line("See the sleep Apple Health has for a night next to what NOCTIS estimates. The app only reads it, keeps it on this phone and never mixes the two.")
                    if let notNow {
                        SmallPill(title: "Not now") { notNow() }
                    }
                case .unavailable:
                    line("This device has no Apple Health. Your nights and alarms work without it.")
                }
            }
        }
        // A night that changes is looked up by itself once Health has been connected: no tap per night.
        .task(id: referenceNight?.id) {
            guard let night = referenceNight,
                  model.externalSleepAccess == .allowed || model.externalSleepAccess == .requestedNoData else { return }
            busy = true
            await model.loadExternalSleep(for: night)
            busy = false
        }
    }
}
