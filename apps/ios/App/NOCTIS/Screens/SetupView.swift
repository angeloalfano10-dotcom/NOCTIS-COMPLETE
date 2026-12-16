import SwiftUI
import NoctisCore

/// First run after signing in: link NOCTIS, choose how it talks and what it calls you, see how nights are read, connect calendar and email.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum NameTag: Hashable { case name }
    private var steps: Int { step == 0 || model.linked ? 5 : 3 }

    @State private var step = LaunchState.current.setupStep
    @State private var forward = true
    @State private var name = ""
    @State private var flow = LinkFlow()
    @State private var hop = 0
    @FocusState private var codeFocus: Bool
    @FocusState private var nameFocus: NameTag?

    var body: some View {
        ZStack {
            Ink.page.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) { content }
                            .padding(.horizontal, Metric.margin)
                            .padding(.top, 16)
                            .padding(.bottom, 28)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(step)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .clipped()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .onAppear {
            if name.isEmpty { name = model.name }
            if model.linked && step == 0 { step = 1 }
        }
        .onChange(of: model.linked) { _, now in
            if now { hop += 1 } else if step > 2 { go(2) }
        }
        .onChange(of: name) { _, now in
            if now.count > AiSettings.nicknameLimit { name = String(now.prefix(AiSettings.nicknameLimit)) }
        }
    }

    // MARK: Top

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Button { go(step - 1) } label: {
                    Glyph(name: .back, size: 22, color: Ink.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .opacity(step > 0 ? 1 : 0)
                .disabled(step == 0)
                .accessibilityLabel("Back")
                .accessibilityHidden(step == 0)
                Spacer()
                Text("Step \(step + 1) of \(steps)").noctis(.small, .secondary, tabular: true)
                    .contentTransition(.numericText())
                    .accessibilityHidden(true)
            }
            StepBar(count: steps, current: step)
        }
        .padding(.horizontal, Metric.margin - 8)
        .padding(.trailing, 8)
        .padding(.top, 4)
    }

    // MARK: Steps

    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            DeviceView(hopSignal: hop, bloom: 0.55)
                .frame(width: codeFocus ? 72 : 112)
                .frame(maxWidth: .infinity)
                .animation(reduceMotion ? nil : Pace.page, value: codeFocus)
            LinkPanel(flow: flow, focus: $codeFocus, headingSpec: .display) { go(1) }
        case 1:
            PageHeading("Make NOCTIS yours", spec: .display)
            Text("You can change this any time, or just ask NOCTIS to be calmer.")
                .noctis(.body, .secondary)
                .fixedSize(horizontal: false, vertical: true)
            NoctisField(title: "What should NOCTIS call you?", text: $name, tag: NameTag.name, focus: $nameFocus,
                        prompt: "Your first name", contentType: .givenName, capitalization: .words, submitLabel: .done) { nameFocus = nil }
            PersonalityPicker(selected: model.local.ai.personality, name: name) { p in
                var ai = model.local.ai
                ai.personality = p
                model.saveAi(ai, confirm: nil)
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(title: "Voice")
                VoicePicker(selected: model.local.ai.voice) { v in
                    var ai = model.local.ai
                    ai.voice = v
                    model.saveAi(ai, confirm: nil)
                }
            }
        case 2:
            PageHeading("While you sleep", spec: .display)
            Text("Leave your phone outside the bedroom. Swipe down on NOCTIS and tap Start sleep. Return here for your morning room-sound summary.")
                .noctis(.body, .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    RowItem(glyph: .moon, title: "Quiet stretches and bursts",
                            detail: "NOCTIS logs room loudness and short sound bursts. Missing periods stay marked missing.")
                    Hairline().padding(.leading, Metric.rowInset)
                    RowItem(glyph: .sun, title: "A gentler alarm",
                            detail: "Within your wake window, NOCTIS can ring early if it hears stirring.")
                    Hairline().padding(.leading, Metric.rowInset)
                    RowItem(glyph: .shield, title: "Nothing recorded",
                            detail: "NOCTIS counts changes in room sound. Your phone gets numbers only.")
                }
            }
            Footnote("Your phone never needs microphone access. Room sound cannot observe sleep stages.")
        case 3:
            PageHeading("Your morning briefing", spec: .display)
            Text("Connect your calendar and email so NOCTIS can tell you what’s first and send a quick note when you ask.")
                .noctis(.body, .secondary)
                .fixedSize(horizontal: false, vertical: true)
            AccountCard(toolkit: .calendar, why: "What’s first in the morning, and plans added by voice.", glyph: .calendar)
            AccountCard(toolkit: .gmail, why: "Short notes to people you choose, read back before sending.", glyph: .mail)
        default:
            PageHeading("When do you want to wake up?", spec: .display)
            AlarmsSection()
        }
    }

    // MARK: Bottom

    private var bottomBar: some View {
        SheetBar { stepButtons }
    }

    @ViewBuilder private var stepButtons: some View {
        switch step {
        case 0:
            if model.linked && !flow.celebrating {
                PillButton(title: "Continue") { go(1) }
            } else {
                LinkButton(flow: flow)
                PillButton(title: "Do this later", kind: .quiet) { go(1) }
            }
        case 1:
            PillButton(title: "Continue") {
                saveName()
                go(2)
            }
        case 2:
            PillButton(title: "Continue") {
                if model.linked { go(3) } else { finish() }
            }
        case 3:
            PillButton(title: "Continue") { go(4) }
            PillButton(title: "Skip for now", kind: .quiet) { go(4) }
        default:
            PillButton(title: "Finish") { finish() }
                .disabled(model.isSavingAlarms)
        }
    }

    // MARK: Moving

    private func go(_ target: Int) {
        let next = min(max(target, 0), steps - 1)
        guard next != step else { return }
        codeFocus = false
        nameFocus = nil
        forward = next > step
        // The screen leaving needs to know which way it goes before it is replaced.
        Task { @MainActor in
            withAnimation(reduceMotion ? Pace.state : Pace.page) { step = next }
        }
    }

    private func saveName() {
        var ai = model.local.ai
        ai.nickname = name.trimmingCharacters(in: .whitespacesAndNewlines)
        model.saveAi(ai, confirm: nil)
    }

    private func finish() {
        saveName()
        model.finishSetup()
    }
}
