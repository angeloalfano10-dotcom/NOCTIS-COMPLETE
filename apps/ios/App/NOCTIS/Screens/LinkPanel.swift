import SwiftUI
import NoctisCore

/// What is typed while linking, shared by the panel and by the button that sends it.
@MainActor
@Observable
final class LinkFlow {
    var code = ""
    var localError: String?
    /// True for a moment after linking succeeds, while the screen says so.
    var celebrating = false
    /// True while the sheet that asks the owner to agree to sharing is open.
    var showsConsent = false

    func submit(_ model: AppModel) {
        guard model.pairing != .working, !model.linked else { return }
        guard let normalized = Pairing.parseCodeOrLink(code) else {
            localError = "Enter the six-digit code or paste a pairing link."
            Haptics.warning()
            return
        }
        guard model.sharingAllowed else {
            localError = nil
            showsConsent = true                  // sending anything to NOCTIS starts with the owner's yes
            return
        }
        localError = nil
        model.pair(code: normalized)
    }
}

/// Link this phone to NOCTIS with the code it reads out. Used in setup and on the NOCTIS tab.
struct LinkPanel: View {
    @Environment(AppModel.self) private var model
    @Bindable var flow: LinkFlow
    var focus: FocusState<Bool>.Binding
    /// How big the heading is: `.display` on the first-run screen, where it is the heading of the page.
    var headingSpec: TypeSpec = .title
    /// False where the page's own title already says "Link NOCTIS", so the words aren't there twice. (Saying it is done always shows.)
    var showsHeading = true
    let onLinked: () -> Void

    private var phase: CodeInput.Phase {
        if flow.celebrating { return .success }
        switch model.pairing {
        case .working: return .working
        case .failed: return .failed
        case .idle: return .idle
        }
    }

    private var errorText: String? {
        if let local = flow.localError { return local }
        if case .failed(let message) = model.pairing { return message }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if model.linked && !flow.celebrating {
                PageHeading("Linked to \(model.boardName).", spec: headingSpec)
                Text("This phone can change NOCTIS’s settings. You can unlink it any time in Settings.")
                    .noctis(.body, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if showsHeading || flow.celebrating {
                    PageHeading(flow.celebrating ? "Linked to \(model.boardName)." : "Link your NOCTIS.", spec: headingSpec)
                }
                Tile {
                    VStack(alignment: .leading, spacing: 16) {
                        Instruction(number: 1, title: "Hold NOCTIS’s face and say “Link my phone.”", detail: "No wake word. It only listens while you hold it.")
                        Instruction(number: 2, title: "NOCTIS reads out a six-digit code.", detail: "Type it here. It works for 10 minutes.")
                    }
                }
                CodeInput(code: $flow.code, phase: phase, focus: focus) { _ in flow.submit(model) }
                if let errorText { Notice(text: errorText, kind: .error) }
                LookAround()
            }
        }
        .sheet(isPresented: $flow.showsConsent) {
            ShareConsentSheet(mode: .ask) { flow.submit(model) }
        }
        .onOpenURL { url in
            if let extracted = Pairing.parseCodeOrLink(url.absoluteString) {
                flow.code = extracted
                flow.submit(model)
            }
        }
        .onChange(of: flow.showsConsent) { _, shows in
            if shows { focus.wrappedValue = false }       // the keyboard goes down before the agreement comes up
        }
        .onChange(of: model.pairing) { old, new in
            guard old == .working, new == .idle, model.linked else { return }
            flow.celebrating = true
            Task {
                try? await Task.sleep(for: .milliseconds(1100))
                flow.celebrating = false
                onLinked()
            }
        }
        .onChange(of: flow.code) { _, _ in
            flow.localError = nil
            model.dismissPairingError()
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
