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

    private var reach: Reach? { model.reach == .checking ? shown : model.reach }

    private var condition: StatusDot.Condition {
        switch reach ?? .checking {
        case .online: return model.remote?.assistant == false ? .resting : .online
        case .checking: return .working
        case .offline, .unlinked: return .away
        }
    }

    private var text: String {
        switch reach ?? .checking {
        case .online: return model.remote?.assistant == true ? "Online" : "Online, assistant resting"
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
            StatusDot(condition: condition, onNight: onNight)
            Text(text).noctis(.small, textRole)
        }
        .opacity(reach == nil ? 0 : 1)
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
    var eyesAsleep: Bool { reach == .offline || reach == .unlinked }
}

/// "Saved on this phone" while changes wait for NOCTIS.
struct PendingNote: View {
    var body: some View {
        HStack(spacing: 10) {
            StatusDot(condition: .working)
            Text("Saved on this phone. It reaches NOCTIS when it’s back online.")
                .noctis(.small, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
