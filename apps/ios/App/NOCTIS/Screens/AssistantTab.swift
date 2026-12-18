import SwiftUI
import NoctisCore

/// How NOCTIS talks: personality, voice, answer length, what it calls the owner, and what it should know about them.
struct AssistantTab: View {
    @Environment(AppModel.self) private var model
    /// Opened from the NOCTIS tab.
    var pushed = false

    private enum Tag: Hashable { case nickname }

    @State private var initialized = false
    @State private var nickname = ""
    @State private var about = ""
    @FocusState private var focus: Tag?

    private var ai: AiSettings { model.local.ai }
    private var trimmedNickname: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedAbout: String { about.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        TabPage(title: "How it talks", pushed: pushed) {
            VStack(alignment: .leading, spacing: 12) {
                PageIntro(model.linked ? "Changes reach NOCTIS right away and start from your next conversation."
                                       : "Saved on this phone. They reach NOCTIS once it’s linked.")
                if model.hasPendingChanges { PendingNote() }
            }

            LabeledSection("Personality") {
                PersonalityPicker(selected: ai.personality, name: model.name) { p in
                    var next = ai
                    next.personality = p
                    model.saveAi(next)
                }
            }

            LabeledSection("Voice") {
                VStack(alignment: .leading, spacing: 10) {
                    VoicePicker(selected: ai.voice) { v in
                        var next = ai
                        next.voice = v
                        model.saveAi(next, confirm: "\(VoicePicker.gender(v)) voice. It starts next conversation")
                    }
                    if let remote = model.remote, !remote.voiceConsole {
                        Footnote("NOCTIS can’t switch voices at the moment, so it keeps its current one. Your choice is saved.")
                    }
                }
            }

            LabeledSection("Answers") {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(items: AnswerLength.allCases.map(\.title), selection: lengthSelection, title: "Answer length")
                    Footnote(lengthHint)
                }
            }

            LabeledSection("What it calls you") {
                VStack(alignment: .trailing, spacing: 10) {
                    NoctisField(title: "Name", text: $nickname, tag: Tag.nickname, focus: $focus, prompt: "Your first name",
                                contentType: .givenName, capitalization: .words, submitLabel: .done) { saveNickname() }
                    if trimmedNickname != ai.nickname {
                        SmallPill(title: "Save", prominent: true) { saveNickname() }
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(Pace.state, value: trimmedNickname != ai.nickname)
            }

            LabeledSection("About you") { aboutYou }

            LabeledSection("Try saying") {
                VStack(alignment: .leading, spacing: 10) {
                    Tile(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(TrySaying.all.enumerated()), id: \.offset) { index, phrase in
                                if index > 0 { Hairline().padding(.leading, Metric.rowPadding + 28) }
                                HStack(alignment: .top, spacing: 12) {
                                    Glyph(name: .quote, size: 16, color: Ink.accent).frame(width: 16).padding(.top, 4)
                                    Text(phrase).noctis(.body).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 13)
                                .padding(.horizontal, Metric.rowPadding)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    Footnote("Hold NOCTIS’s face, then ask.")
                }
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            nickname = ai.nickname
            about = ai.about
        }
        .onChange(of: ai.nickname) { old, new in
            if trimmedNickname == old { nickname = new }
        }
        .onChange(of: ai.about) { old, new in
            if trimmedAbout == old { about = new }
        }
    }

    // MARK: About you

    private var candidate: AiSettings {
        var next = ai
        next.about = trimmedAbout
        return next
    }

    @ViewBuilder private var aboutYou: some View {
        let changed = trimmedAbout != ai.about
        let fits = model.fits(ai: candidate)
        VStack(alignment: .leading, spacing: 10) {
            NoctisTextBox(title: "About you", text: $about, limit: AiSettings.aboutLimit,
                          prompt: "For example: I start work at 8 on weekdays. I’m vegetarian. My partner is Sam.", minHeight: 120)
            if changed && !fits { Notice(text: WireBudget.tooMuch, kind: .error) }
            if changed {
                SmallPill(title: "Save", prominent: true) { saveAbout() }
                    .disabled(!fits)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            Footnote("NOCTIS keeps this in mind when it helps, and never reads it out unprompted. It’s shared with NOCTIS’s assistant service to answer you.")
        }
        .animation(Pace.state, value: changed)
    }

    private func saveNickname() {
        focus = nil
        guard trimmedNickname != ai.nickname else { return }
        var next = ai
        next.nickname = trimmedNickname
        model.saveAi(next)
    }

    private func saveAbout() {
        guard trimmedAbout != ai.about else { return }
        if model.saveAi(candidate) { about = trimmedAbout }
    }

    // MARK: Answers

    private var lengthSelection: Binding<Int> {
        Binding(
            get: { AnswerLength.allCases.firstIndex(of: ai.length) ?? 0 },
            set: { index in
                var next = ai
                next.length = AnswerLength.allCases[index]
                model.saveAi(next)
            })
    }

    private var lengthHint: String {
        switch ai.length {
        case .brief: return "One sentence, unless you ask for more. Best at bedtime."
        case .short: return "Two or three sentences."
        case .detail: return "Fuller answers when the question needs it."
        }
    }
}
