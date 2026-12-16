import SwiftUI
import NoctisCore

/// Who receives what, kept in one place so every screen says the same thing and the words stay true when a service
/// changes. Anything that names another company is here.
enum Disclosure {
    /// The online voice and chat service NOCTIS's answers come from.
    static let assistantService = "xiaozhi.me"
    /// Who holds NOCTIS's connection to Google: NOCTIS's own service on Cloudflare, talking to Google directly.
    static let googleService = "Google, through NOCTIS’s own online service"
    /// What turning sharing off does, said the same way wherever it is offered.
    static let turnOffMessage = "NOCTIS’s service deletes your name, what you told it, the people you added and your Google connection. This phone is unlinked, and you’ll need a new code to link it again. If NOCTIS can’t be reached, it keeps them until you contact us."
}

/// What is shared, with whom, and how to stop it. Shown the first time the owner links NOCTIS, because linking is the
/// moment this phone starts sending. Opened again from the profile to read it, and to turn sharing off.
struct ShareConsentSheet: View {
    enum Mode { case ask, review }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    /// Called once the owner has agreed, after this sheet closes.
    var onAgree: () -> Void = {}

    @State private var confirmOff = false

    private var allowed: Bool { model.sharingAllowed }

    private var detail: String {
        switch mode {
        case .ask: return "Nothing is sent to NOCTIS until you agree. This is what goes where."
        case .review:
            guard allowed else { return "Sharing is off. This phone sends NOCTIS nothing." }
            if let when = model.local.sharingAllowedAt {
                return "You agreed on \(when.formatted(date: .abbreviated, time: .omitted)). This is what goes where."
            }
            return "This is what goes where."
        }
    }

    var body: some View {
        SheetPage(title: mode == .ask ? "Before you link" : "Sharing", detail: detail, onClose: { dismiss() }) {
            // At the moment of agreeing every part is open and readable without a tap (guideline 5.1.2(i)): who receives
            // it, the voice and chat service included, and what happens with Calendar and email.
            VStack(alignment: .leading, spacing: 26) {
                ForEach(PrivacyPart.allCases) { part in
                    LabeledSection(part.title) { PrivacyPartList(part: part) }
                }
                Tile(padding: 0) { PrivacyNoticeRow() }
            }
        } bar: {
            bar
        }
        .confirmationDialog("Turn off sharing?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off and unlink", role: .destructive) {
                Task {
                    await model.withdrawSharing()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Disclosure.turnOffMessage)
        }
    }

    @ViewBuilder private var bar: some View {
        switch mode {
        case .ask:
            SheetBar {
                // Two plain buttons of the same size: nothing is ticked for the owner, and saying no is as easy as yes.
                PillButton(title: "Agree and continue") {
                    model.allowSharing()
                    dismiss()
                    onAgree()
                }
                PillButton(title: "Not now", kind: .secondary) { dismiss() }
            }
        case .review:
            if allowed {
                SheetBar {
                    PillButton(title: "Turn off sharing", kind: .destructive, busy: model.isUnlinking) { confirmOff = true }
                }
            }
        }
    }

}
