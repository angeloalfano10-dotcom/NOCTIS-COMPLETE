import SwiftUI
import NoctisCore

/// How NOCTIS talks: personality, voice, answer length, what it calls the owner, and what it should know about them.
struct AssistantTab: View {
    @Environment(AppModel.self) private var model
    /// Opened from the NOCTIS tab.
    var pushed = false

    private enum Tag: Hashable { case nickname }

    @State private var nickname = ""
    @State private var about = ""
    /// Set once a change has been kept, until the words change again: shows "Saved" where the button was.
    @State private var nicknameSaved = false
    @State private var aboutSaved = false
    @FocusState private var focus: Tag?

    private var ai: AiSettings { model.local.ai }
    private var trimmedNickname: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedAbout: String { about.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        TabPage(title: "How it talks", pushed: pushed) {
            VStack(alignment: .leading, spacing: 12) {
                PageIntro(model.linked ? "Changes reach NOCTIS right away and start from your next conversation."
                                       : "Saved on this phone. They reach NOCTIS once it’s linked.")
                if model.hasPendingChanges { PendingNote().transition(.opacity) }
            }
            .animation(Pace.state, value: model.hasPendingChanges)
            .arrives(0)
            LabeledSection("Personality") { personality }.arrives(1)
            LabeledSection("Voice") { voice }.arrives(2)
            LabeledSection("Answers") { answers }.arrives(3)
            LabeledSection("What it calls you") { callsYou }.arrives(4)
            LabeledSection("About you") { aboutYou }.arrives(5)
            LabeledSection("Try saying") { trySaying }.arrives(6)
        }
        .onAppear {
            nickname = ai.nickname
            about = ai.about
        }
        .onChange(of: ai.nickname) { old, new in
            if focus != .nickname || trimmedNickname == old { nickname = new }
        }
        .onChange(of: ai.about) { old, new in
            if trimmedAbout == old { about = new }
        }
    }

    // MARK: Character and voice

    private var personality: some View {
        PersonalityPicker(selected: ai.personality, name: model.name) { p in
            var next = ai
            next.personality = p
            model.saveAi(next)
        }
    }

    private var voice: some View {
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

    // MARK: What it calls you

    private var callsYou: some View {
        let changed = trimmedNickname != ai.nickname
        return VStack(alignment: .trailing, spacing: 6) {
            NoctisField(title: "Name", text: $nickname, tag: Tag.nickname, focus: $focus, prompt: "Your first name",
                        contentType: .givenName, capitalization: .words, submitLabel: .done) { saveNickname() }
            if changed {
                saveButton { saveNickname() }
            } else if nicknameSaved {
                SavedMark()
            }
        }
        .animation(Pace.state, value: changed)
        .onChange(of: changed) { _, now in if now { nicknameSaved = false } }
    }

    private func saveButton(_ action: @escaping () -> Void) -> some View {
        SmallPill(title: "Save", prominent: true, action: action)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    // MARK: Try saying

    private var trySaying: some View {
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
                saveButton { saveAbout() }
                    .disabled(!fits)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if aboutSaved {
                SavedMark().frame(maxWidth: .infinity, alignment: .trailing)
            }
            Footnote("NOCTIS keeps this in mind when it helps, and never reads it out unprompted. It’s shared with NOCTIS’s assistant service to answer you.")
        }
        .animation(Pace.state, value: changed)
        .onChange(of: changed) { _, now in if now { aboutSaved = false } }
    }

    private func saveNickname() {
        focus = nil
        guard trimmedNickname != ai.nickname else { return }
        var next = ai
        next.nickname = trimmedNickname
        if model.saveAi(next) { nicknameSaved = true }
    }

    private func saveAbout() {
        guard trimmedAbout != ai.about else { return }
        if model.saveAi(candidate) {
            about = trimmedAbout
            aboutSaved = true
        }
    }

    // MARK: Answers

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Segmented(items: AnswerLength.allCases.map(\.title), selection: lengthSelection, title: "Answer length")
            Footnote(lengthHint)
                .contentTransition(.opacity)
                .animation(Pace.state, value: ai.length)
        }
    }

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
