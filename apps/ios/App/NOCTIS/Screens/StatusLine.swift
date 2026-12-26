import SwiftUI
import NoctisCore

/// How NOCTIS is right now, in a dot and a few words.
struct StatusLine: View {
    @Environment(AppModel.self) private var model
    var centered = false
    /// Set in white, for the night window.
    var onNight = false
    /// What the line shows. "Checking" appears only once a check has taken longer than a second, so a quick check-in
    /// doesn't flash a spinner; until then the line keeps what it said before.
    @State private var shown: Reach?

    /// NOCTIS's service can answer while the clock itself is unplugged: that is out of reach all the same.
    private var reach: Reach? {
        if model.reach == .online && model.remote?.boardOffline == true { return .offline }
        return model.reach == .checking ? shown : model.reach
    }

    private var condition: StatusDot.Condition {
        switch reach ?? .checking {
        case .online: return model.remote?.assistant == false ? .resting : .online
        case .checking: return .working
        case .offline, .unlinked: return .away
        }
    }

    private var text: String {
        switch reach ?? .checking {
        case .online: return model.remote?.assistant == true ? "Online" : "Online, voice is off for now"
        case .checking: return "Checking"
        case .offline: return "Not reachable"
        case .unlinked: return "Not linked"
        }
    }

    private var textRole: InkRole {
        let lit = reach == .online
        if onNight { return lit ? .night : .nightSecondary }
        return lit ? .primary : .secondary
    }

    var body: some View {
        HStack(spacing: 8) {
            // A dot starts to breathe when it appears, so each state gets a dot of its own.
            StatusDot(condition: condition, onNight: onNight).id(condition).transition(.opacity)
            Text(text).noctis(.small, textRole).contentTransition(.opacity)
        }
        .opacity(reach == nil ? 0 : 1)
        .animation(Pace.state, value: reach)
        .frame(maxWidth: centered ? .infinity : nil, alignment: centered ? .center : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("NOCTIS: \(text)")
        .task(id: model.reach) {
            guard model.reach == .checking else { shown = model.reach; return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, model.reach == .checking { shown = .checking }
        }
    }
}

/// Whether the eyes should be asleep: when NOCTIS can't be reached or isn't linked.
extension AppModel {
    var eyesAsleep: Bool { outOfReach || reach == .unlinked }
}

/// What is still on its way to NOCTIS. "Offline" only when it really can't be reached.
struct PendingNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.alarmsWaiting {
            WaitingAlarmNote()
        } else {
            HStack(spacing: 10) {
                StatusDot(condition: .working)
                Text(model.outOfReach ? "Saved on this phone. It reaches NOCTIS when it’s back online." : Say.sending)
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// An alarm change NOCTIS hasn't taken yet: said as waiting, never as set, with a way to call it off.
struct WaitingAlarmNote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let what = model.waitingAlarmSummary {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    StatusDot(condition: .working)
                    Text("Waiting for NOCTIS: \(what). "
                         + (model.isSendingWaitingAlarms ? "Sending it now." : "NOCTIS hasn’t confirmed it yet."))
                        .noctis(.small, .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if model.canCancelWaitingAlarms {
                    SmallPill(title: "Cancel change") {
                        Haptics.selection()
                        model.cancelWaitingAlarms()
                    }
                }
            }
        }
    }
}
