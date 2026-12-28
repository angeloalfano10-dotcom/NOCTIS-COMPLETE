import SwiftUI
import NoctisCore

/// What is typed while linking, shared by the panel and by the button that sends it.
@MainActor
@Observable
final class LinkFlow {
    var code = ""
    var localError: String?
    /// True while the sheet that asks the owner to agree to sharing is open.
    var showsConsent = false
    /// A wrong code has shaken and been cleared away: the domes are ready again while the words still say what was wrong.
    private(set) var cleared = false
    /// The last code didn't get through, but it may well be right: it stays in the domes.
    private(set) var kept = false
    /// The owner closed the sharing sheet without agreeing, so the code is still waiting.
    var declined = false
    /// From the moment a code is sent until its answer has been shown.
    private var sent = false
    @ObservationIgnored private weak var model: AppModel?

    /// True for a moment after linking succeeds, while the screen says so. Worked out from the link itself, so no screen sees
    /// "linked" for an instant without the celebration.
    var celebrating: Bool {
        guard sent, let model else { return false }
        return model.linked && model.pairing == .idle
    }

    func submit(_ model: AppModel) {
        guard model.pairing != .working, !model.linked else { return }
        guard let normalized = Pairing.parseCodeOrLink(code) else {
            localError = "Enter the six-digit code NOCTIS reads out."
            Haptics.warning()
            return
        }
        guard model.sharingAllowed else {
            localError = nil
            showsConsent = true                  // sending anything to NOCTIS starts with the owner's yes
            return
        }
        localError = nil
        declined = false
        cleared = false
        kept = false
        self.model = model
        sent = true
        model.pair(code: normalized)
    }

    /// What went wrong, in words, or nil.
    func problem(_ model: AppModel) -> String? {
        if let localError { return localError }
        if case .failed(let message) = model.pairing { return message }
        return nil
    }

    func phase(_ model: AppModel) -> CodeInput.Phase {
        if celebrating { return .success }
        switch model.pairing {
        case .working: return .working
        case .failed: return cleared ? .idle : .failed
        case .idle: return .idle
        }
    }

    /// The celebration has been seen: the screen may move on. The used code goes once the domes are out of sight.
    fileprivate func finish() {
        sent = false
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !sent { code = "" }
        }
    }

    /// The answer was no. A code that may be wrong is cleared away once the shake is over; when the phone was offline the code
    /// stays, ready to send again. Gives back whether it was cleared.
    fileprivate func failed(_ message: String, on model: AppModel) async -> Bool {
        sent = false
        let unsure = [BridgeError.noAnswerToCode, .invalidCode, .linkNotChecked].map(\.message)
        guard unsure.contains(message) else {
            kept = true
            return false
        }
        let wrong = code
        try? await Task.sleep(for: .milliseconds(750))
        guard case .failed = model.pairing, code == wrong else { return false }
        cleared = true
        code = ""
        return true
    }

    /// Something was typed: the last error is over.
    fileprivate func typed(_ model: AppModel) {
        guard !code.isEmpty else { return }
        declined = false
        localError = nil
        model.dismissPairingError()
        cleared = false
        kept = false
    }

    /// A whole code is waiting and nothing is sending it: after saying "Not now" to sharing, or when there was no connection.
    func canSendAgain(_ model: AppModel) -> Bool {
        guard code.count == 6 else { return false }
        switch phase(model) {
        case .idle: return true
        case .failed: return kept
        case .working, .success: return false
        }
    }
}

/// The six domes, what went wrong, and everything linking needs around them: the agreement before the first code is sent,
/// links opened from elsewhere, and the moment it works.
struct LinkCode: View {
    @Environment(AppModel.self) private var model
    @Bindable var flow: LinkFlow
    var focus: FocusState<Bool>.Binding
    let onLinked: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.sharingAllowed {
                InlineShareConsent {
                    flow.showsConsent = true
                }
                .transition(.opacity)
            }
            CodeInput(code: $flow.code, phase: flow.phase(model), focus: focus) { _ in flow.submit(model) }
            if let problem = flow.problem(model) {
                Notice(text: problem, kind: .error)
                    .id(problem)
                    .transition(.opacity)
            }
            if flow.declined && !model.sharingAllowed {
                VStack(alignment: .leading, spacing: 6) {
                    Notice(text: "NOCTIS can’t be linked until you agree to sharing.")
                    SmallPill(title: "See what’s shared") { flow.showsConsent = true }
                }
                .transition(.opacity)
            }
            if !model.linked { CodeHelp() }
        }
        .animation(Pace.state, value: flow.problem(model))
        .animation(Pace.state, value: model.sharingAllowed)
        .animation(Pace.state, value: flow.declined)
        .sheet(isPresented: $flow.showsConsent, onDismiss: { flow.declined = !model.sharingAllowed }) {
            ShareConsentSheet(mode: .ask) { flow.submit(model) }
        }
        .onOpenURL { url in
            if let extracted = Pairing.parseCodeOrLink(url.absoluteString) {
                // A new code in the domes sends itself; the same one again needs asking.
                if flow.code == extracted { flow.submit(model) } else { flow.code = extracted }
            }
        }
        .onChange(of: flow.showsConsent) { _, shows in
            // The keyboard goes down before the agreement comes up.
            if shows { focus.wrappedValue = false; Haptics.bloom() }
        }
        .onChange(of: model.pairing) { old, new in answered(old, new) }
        .onChange(of: flow.code) { _, _ in flow.typed(model) }
    }

    private func answered(_ old: PairingState, _ new: PairingState) {
        guard old == .working else { return }
        if case .failed(let message) = new {
            Task { if await flow.failed(message, on: model) { focus.wrappedValue = true } }
        } else if new == .idle, model.linked {
            focus.wrappedValue = false
            Task {
                try? await Task.sleep(for: .milliseconds(1300))
                flow.finish()
                onLinked()
            }
        }
    }
}

/// Link this phone to NOCTIS with the code it reads out, as the NOCTIS tab shows it.
struct LinkPanel: View {
    @Environment(AppModel.self) private var model
    @Bindable var flow: LinkFlow
    var focus: FocusState<Bool>.Binding
    /// How big the heading is: `.display` where it is the heading of the page.
    var headingSpec: TypeSpec = .title
    /// False where the page's own title already says "Link NOCTIS", so the words aren't there twice. (Saying it is done always shows.)
    var showsHeading = true
    let onLinked: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.linked && !flow.celebrating {
                PageHeading("Linked to \(model.boardName).", spec: headingSpec)
                Text(model.clockSilent
                     ? "This phone is linked, but NOCTIS isn’t answering yet. Check that it’s switched on and on Wi-Fi."
                     : "This phone can change NOCTIS’s settings. You can unlink it any time on the NOCTIS tab.")
                    .noctis(.body, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if showsHeading || flow.celebrating {
                    PageHeading(flow.celebrating ? "Linked to \(model.boardName)." : "Link your NOCTIS.", spec: headingSpec)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Instruction(number: 1, title: "Hold NOCTIS’s face and say “Link my phone.”", detail: "Keep holding while you talk.")
                    Instruction(number: 2, title: "Type the six digits it reads out.", detail: "A code works for 10 minutes.")
                }
                LinkCode(flow: flow, focus: focus, onLinked: onLinked)
                LookAround()
            }
        }
    }
}

/// For a clock that reads out no code: it isn't plugged in, or isn't on Wi-Fi yet. Opens in place.
struct CodeHelp: View {
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps = [
        "Plug NOCTIS in with a USB-C cable and wait for its eyes.",
        "Swipe down on the clock, tap Wi-Fi and choose your network. It needs a 2.4 GHz one.",
        "Hold its face again and say “Link my phone.”",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.selection()
                withAnimation(reduceMotion ? nil : Pace.page) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("It doesn’t read out a code?").underline().multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .noctis(.small, .primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    Text("\(i + 1). \(step)")
                        .noctis(.small, .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            }
        }
    }
}

/// The button that sends the code: kept apart so a screen can pin it above the keyboard.
struct LinkButton: View {
    @Environment(AppModel.self) private var model
    let flow: LinkFlow

    var body: some View {
        PillButton(title: model.linked ? "Linked" : "Link", icon: model.linked ? .glyph(.check) : nil,
                   busy: model.pairing == .working) { flow.submit(model) }
    }
}

private struct Instruction: View {
    let number: Int
    let title: String
    let detail: String
    @ScaledMetric(relativeTo: .subheadline) private var badge: CGFloat = 26      // the circle grows with its number

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .noctis(.eyebrow, .onAccent, tabular: true)
                .frame(width: badge, height: badge)
                .background(Circle().fill(Ink.accent))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.label).fixedSize(horizontal: false, vertical: true)
                Text(detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Inline sharing consent shown before the 6-digit code input so typing a valid code isn't interrupted mid-flow.
private struct InlineShareConsent: View {
    @Environment(AppModel.self) private var model
    let onDetails: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share settings with NOCTIS’s services")
                    .noctis(.small)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.tap()
                    onDetails()
                } label: {
                    Text("What’s shared")
                        .noctis(.footnote, .accent)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens full sharing details.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Share settings with NOCTIS’s services", isOn: Binding(
                get: { model.sharingAllowed },
                set: { on in
                    guard on else { return }
                    model.allowSharing()
                    Haptics.selection()
                }
            ))
            .labelsHidden()
            .tint(Ink.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
