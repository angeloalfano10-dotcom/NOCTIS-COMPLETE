import SwiftUI
import NoctisCore

/// Who receives what, kept in one place so every screen says the same thing and the words stay true when a service
/// changes. Anything that names another company is here.
enum Disclosure {
    /// The online voice and chat service NOCTIS's answers come from.
    static let assistantService = "xiaozhi.me"
    /// The same service where it heads a row, so the name says what it is.
    static let assistantHeading = "Voice service (xiaozhi.me)"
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
                if mode == .ask {
                    ShareJourney()
                    Text("You can turn sharing off at any time. Every detail is below.")
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
                    Haptics.land()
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

/// The short of it, at the moment of agreeing: where what you share goes, stop by stop, with a line of light running through
/// them once. The same facts as the parts below it (`PrivacyPart`): change them together.
private struct ShareJourney: View {
    private struct Stop: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    private let stops = [
        Stop(symbol: "iphone", title: "This iPhone", detail: "Locks what you share before it leaves."),
        Stop(symbol: "cloud", title: "NOCTIS’s own online service", detail: "Run by offhours. Opens it to keep your clock in step."),
        Stop(symbol: "waveform", title: Disclosure.assistantHeading,
             detail: "Another company’s voice and chat service. It gets the parts NOCTIS needs to answer you."),
        Stop(symbol: "calendar", title: "Google", detail: "Only if you connect Calendar or Gmail."),
    ]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var disc: CGFloat = 36
    @State private var reached = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                row(stop, index: index)
            }
        }
        .task { await run() }
    }

    private func row(_ stop: Stop, index: Int) -> some View {
        let lit = index < reached, last = index == stops.count - 1
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: stop.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(lit ? Ink.onAccent : Ink.secondary)
                .frame(width: disc, height: disc)
                .background(Circle().fill(lit ? Ink.accent : Ink.card))
                .scaleEffect(lit || reduceMotion ? 1 : 0.86)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.title).noctis(.headline).fixedSize(horizontal: false, vertical: true)
                Text(stop.detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, last ? 0 : 20)
        .background(alignment: .topLeading) {
            if !last { thread(drawn: index + 1 < reached) }
        }
        .accessibilityElement(children: .combine)
    }

    private func thread(drawn: Bool) -> some View {
        ZStack {
            Rectangle().fill(Ink.separator)
            Rectangle().fill(Ink.accent).scaleEffect(y: drawn ? 1 : 0, anchor: .top)
        }
        .frame(width: 2)
        .padding(.top, disc + 4)
        .padding(.bottom, 4)
        .offset(x: disc / 2 - 1)
    }

    private func run() async {
        guard reached == 0 else { return }
        guard !reduceMotion, !OnboardingScene.still else {
            reached = stops.count
            return
        }
        try? await Task.sleep(for: .milliseconds(420))
        while reached < stops.count, !Task.isCancelled {
            withAnimation(Pace.settle) { reached += 1 }
            Haptics.tick()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}
