import SwiftUI
import NoctisCore

/// Setting NOCTIS up, as one scene: say "Link my phone" and type the code, pull the time to when you wake, watch NOCTIS set it.
/// NOCTIS stands on the stage behind all of it and answers each step. There is always a quiet way past.
struct SetupView: View {
    let scene: OnboardingScene
    @Environment(AppModel.self) private var model
    @State private var flow = LinkFlow()

    var body: some View {
        ZStack {
            switch scene.step {
            case .wake: WakeStep(scene: scene, leave: leave).transition(.opacity)
            case .done: DoneStep(scene: scene, leave: leave).transition(.opacity)
            default: LinkStep(scene: scene, flow: flow, leave: leave).transition(.opacity)
            }
        }
        .onAppear { if model.linked { scene.go(.wake) } }
        // Should NOCTIS forget this phone along the way, it starts again at the code.
        .onChange(of: model.linked) { _, linked in if !linked { scene.go(.link) } }
        .overlay(alignment: .topLeading) {
            if canGoBack {
                GlassButton(symbol: "chevron.left", label: "Back") { back() }
                    .padding(.leading, Metric.margin)
                    .padding(.top, 14)
                    .transition(.opacity)
            }
        }
    }

    /// From the wake time back to the code, and from the code back to the welcome. Someone signed in has no welcome to go back to,
    /// and nothing goes back while a code is being checked.
    private var canGoBack: Bool {
        switch scene.step {
        case .wake: return true
        case .link: return model.person == nil && flow.phase(model) != .working && !flow.celebrating
        default: return false
        }
    }

    private func back() {
        Haptics.tap()
        if scene.step == .wake {
            scene.back(to: .link)
        } else {
            Task { await model.signOut() }          // no account here: this only goes back to the welcome
        }
    }

    private func leave() {
        scene.leave { model.finishSetup() }
    }
}

// MARK: - The code

private struct LinkStep: View {
    let scene: OnboardingScene
    let flow: LinkFlow
    let leave: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.preview) private var preview
    @FocusState private var typing: Bool

    private var phase: CodeInput.Phase { flow.phase(model) }

    var body: some View {
        StepPage(start: 350, touch: 100...340) {
            VStack(alignment: .leading, spacing: 18) {
                StepWords(title: title, detail: detail)
                if !linkedAlready {
                    LinkCode(flow: flow, focus: $typing) { scene.go(.wake) }
                }
                if let note = model.reachNote, flow.problem(model) == nil, phase == .idle {
                    Notice(text: note)
                }
            }
        } bar: {
            bar
        }
        .overlay {
            HoldHint()
                .opacity(flow.code.isEmpty && !linkedAlready ? 1 : 0)
                .animation(Pace.state, value: flow.code.isEmpty)
        }
        .onChange(of: mood, initial: true) { _, now in scene.mood = now }
        .onChange(of: flow.code) { old, new in scene.typed(new.count, of: 6, more: new.count > old.count) }
        .onChange(of: phase) { _, now in if now == .success { scene.celebrate() } }
        .task {
            // The keyboard comes up by itself, once NOCTIS has moved to its place.
            try? await Task.sleep(for: .milliseconds(650))
            if !Task.isCancelled, phase == .idle, !flow.showsConsent, !linkedAlready { typing = true }
        }
    }

    /// Come back to from the wake time: there is no code to type any more.
    private var linkedAlready: Bool { model.linked && !flow.celebrating }

    private var title: String {
        if linkedAlready { return "Linked to \(model.boardName)." }
        switch phase {
        case .working: return "Asking NOCTIS."
        case .success: return "Linked to \(model.boardName)."
        default: return "Say “Link my phone.”"
        }
    }

    private var detail: String? {
        if linkedAlready { return "Your first alarm is next." }
        switch phase {
        case .working: return "Checking the code with your clock."
        case .success: return "Now, your first alarm."
        default:
            // What went wrong takes the place of what to do, so the domes stay above the keyboard on a small phone.
            return flow.problem(model) == nil ? "Hold its face while you talk, then type the six digits it reads out." : nil
        }
    }

    /// NOCTIS watches the digits go in, looks up while it checks, and shows how it went.
    private var mood: StageMood {
        switch phase {
        case .success: return .happy
        case .failed: return .sad
        case .working: return .look(x: 0.35, y: 0.9)
        case .idle: return .look(x: Double(min(flow.code.count, 5)) / 2.5 - 1, y: -0.9)
        }
    }

    private var bar: some View {
        VStack(spacing: 4) {
            if linkedAlready {
                StageButton(title: "Next") { scene.go(.wake) }
            }
            // The code sends itself. The button is for sending the same one again.
            if flow.canSendAgain(model) {
                LinkButton(flow: flow).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    if !preview.isOn && !linkedAlready {
                        lookAround
                        Spacer(minLength: 8)
                    }
                    notNow
                }
                VStack(spacing: 0) {
                    if !preview.isOn && !linkedAlready { lookAround }
                    notNow
                }
            }
        }
        .animation(Pace.state, value: flow.canSendAgain(model))
    }

    private var lookAround: some View {
        SmallPill(title: "Look around with sample data") { preview.start() }
            .accessibilityHint("Opens the app with invented people and plans. Nothing is sent or saved.")
    }

    private var notNow: some View {
        QuietButton(title: "Not now") {
            typing = false
            leave()
        }
        .disabled(phase == .working || phase == .success)
    }
}

/// Shows, twice and no more, what "hold its face" means: a fingertip rests on NOCTIS and a ring fills round it. Gone as soon as typing starts.
private struct HoldHint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var held: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            ZStack {
                Circle().fill(.white.opacity(0.28))
                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1)
                Circle()
                    .trim(from: 0, to: held)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(-7)
            }
            .frame(width: 30, height: 30)
            .scaleEffect(shown ? 1 : 1.5)
            .opacity(shown ? 1 : 0)
            .position(x: Design.screen.width / 2 - origin.x, y: Design.y(236) - origin.y + 34 * Design.scale)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { await play() }
    }

    private func play() async {
        guard !reduceMotion, !OnboardingScene.still else { return }
        for _ in 0..<2 {
            guard await pause(900) else { return }
            held = 0
            withAnimation(Pace.touch) { shown = true }
            withAnimation(.linear(duration: 1.1).delay(0.25)) { held = 1 }
            guard await pause(1500) else { return }
            withAnimation(Pace.page) { shown = false }
        }
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }
}

// MARK: - The wake time

private struct WakeStep: View {
    let scene: OnboardingScene
    let leave: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    /// One alarm however often it is sent: a second try replaces the first instead of adding another.
    @State private var alarm = DeviceAlarm(hour: 7, minute: 0, days: [1, 2, 3, 4, 5], window: 30, tone: 0)
    @State private var saving = false
    /// It has been sent at least once: should it turn up on NOCTIS after all, that counts.
    @State private var sent = false
    @State private var problem: String?
    @State private var grab = TimeGrab()
    @State private var showsWheel = false

    /// The days offered here; any mix can be chosen later.
    private static let dayChoices: [(name: String, days: [Int])] = [
        ("Every day", [1, 2, 3, 4, 5, 6, 7]), ("Weekdays", [1, 2, 3, 4, 5]), ("Once", []),
    ]

    private var dayChoice: Binding<Int> {
        Binding(get: { Self.dayChoices.firstIndex { $0.days == alarm.days } ?? 1 },
                set: { alarm.days = Self.dayChoices[$0].days; problem = nil })
    }

    private enum Readiness: Equatable { case ready, looking, full, away(String) }

    /// Whether NOCTIS can take an alarm at this moment.
    private var readiness: Readiness {
        if let alarms = model.alarms, model.reach == .online, model.remote?.boardOffline != true {
            let full = alarms.count >= DeviceAlarm.limit && !alarms.contains { $0.id == alarm.id }
            return full ? .full : .ready
        }
        if model.isRefreshing || model.reach == .checking { return .looking }
        if model.reach == .online && model.remote?.boardOffline != true { return .away(Say.alarmsNotYet) }
        return .away(model.reachNote ?? Say.noAnswer)
    }

    var body: some View {
        StepPage(start: 482, touch: 236...474) {
            if readiness != .full { time }
        } content: {
            if readiness == .full { full } else { how }
        } bar: {
            bar
        }
        .onChange(of: mood, initial: true) { _, now in scene.mood = now }
        .onChange(of: model.alarms) { _, now in
            if sent, !saving, let now, isSet(in: now) { confirmed() }
        }
        .onChange(of: minutes, initial: true) { _, _ in
            problem = nil
            World.shared.show(time: Double(minutes))
            World.shared.visit(minutes)
        }
        .onChange(of: readiness == .full, initial: true) { _, full in World.shared.faint.target = full ? 0 : 1 }
        .onDisappear { grab.cancel() }
        .sheet(isPresented: $showsWheel) { WakeWheel(hour: $alarm.hour, minute: $alarm.minute) }
    }

    // MARK: The page

    private var full: some View {
        StepWords(title: "NOCTIS already has its alarms.",
                  detail: "All \(DeviceAlarm.limit) alarm slots are in use. Open the app to change one of them.")
    }

    /// The big time in the sky: pull it to when you wake.
    private var time: some View {
        ZStack(alignment: .top) {
            ClockWords(label: "Wake me at", caption: caption)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
            TimeHandle(grab: grab, minutes: minutes, tapHint: "Swipe up or down to change it. Double tap for the exact time.",
                       choose: { alarm.hour = $0 / 60; alarm.minute = $0 % 60 }, tap: { showsWheel = true })
                .padding(.top, Design.y(165) - TimeHandle.height / 2 * Design.scale)
                .disabled(saving)
        }
    }

    private var how: some View {
        VStack(spacing: 8) {
            Text("Pull the time to when you wake, or tap it.")
                .font(.title3.weight(.semibold)).foregroundStyle(.white)
            Segmented(items: Self.dayChoices.map(\.name), selection: dayChoice, title: "Which days")
                .disabled(saving)
            Text("With Chimes. On nights it tracks, NOCTIS may ring up to \(alarm.window) minutes early, if the room sounds like you’re stirring.")
                .noctis(.body, .night)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .arrives(1)
    }

    @ViewBuilder private var bar: some View {
        VStack(spacing: 4) {
            if let message { Notice(text: message.text, kind: message.kind).padding(.bottom, 6).transition(.opacity) }
            button
            QuietButton(title: "Not now", action: leave).disabled(saving)
        }
        .animation(Pace.state, value: message?.text)
    }

    @ViewBuilder private var button: some View {
        switch readiness {
        case .ready:
            StageButton(title: problem == nil ? "Set on NOCTIS" : "Try again", busy: saving) { save() }
        case .looking:
            StageButton(title: saving ? "Set on NOCTIS" : "Check connection", busy: true) {}
        case .full:
            StageButton(title: "Open the app", action: leave)
        case .away:
            StageButton(title: "Check connection", busy: saving) {
                problem = nil
                model.refresh(force: true)
            }
        }
    }

    private var message: (text: String, kind: Notice.Kind)? {
        if let problem { return (problem, .error) }
        if !saving, case .away(let why) = readiness { return (why, .info) }
        return nil
    }

    // MARK: The time

    private var minutes: Int { alarm.hour * 60 + alarm.minute }

    /// "in 8 h 20 min" when it rings within a day, else the day it first rings.
    private var caption: String {
        let now = adjustNow(Date())
        var shown = alarm
        if let held = grab.minutes { shown.hour = held / 60; shown.minute = held % 60 }
        guard let next = shown.next(after: now) else { return alarm.daysText }
        let left = next.timeIntervalSince(now)
        return left < 24 * 3600 ? "Rings " + StageWords.until(left) : StageWords.day(of: next, from: now)
    }

    /// NOCTIS looks up while it is asked, and is sorry when it didn't work.
    private var mood: StageMood {
        if saving { return .look(x: 0.35, y: 0.9) }
        if problem != nil { return .sad }
        return .open
    }

    // MARK: Setting it

    private func save() {
        guard !saving else { return }
        saving = true
        sent = true
        problem = nil
        Task {
            let outcome = await AlarmCoordinator.commit(.save(alarm), on: model)
            saving = false
            switch outcome {
            case .saved:
                // NOCTIS has sent it back: only now is it set.
                scene.set(alarm)
            case .conflict(let latest, _, let text):
                // The list on NOCTIS had moved on. If this very alarm is in it, it is set after all.
                if isSet(in: latest) { confirmed() } else { problem = text }
            case .failed(let text, _):
                problem = text
            }
        }
    }

    /// NOCTIS itself lists this alarm, at this time and switched on.
    private func isSet(in list: [DeviceAlarm]) -> Bool {
        list.contains {
            $0.id == alarm.id && $0.on && $0.hour == alarm.hour && $0.minute == alarm.minute
                && $0.days == alarm.days && $0.window == alarm.window
        }
    }

    /// Confirmed later than asked: the same moment, with the haptic the celebration brings.
    private func confirmed() {
        AlarmCelebration.shared.show(alarm)
        scene.set(alarm)
    }
}

// MARK: - Set

/// NOCTIS shows the time on its own screen with a tick (`AlarmCelebration`), and the light goes down for the night.
private struct DoneStep: View {
    let scene: OnboardingScene
    let leave: () -> Void

    var body: some View {
        StepPage(start: 560, touch: 250...550, tapped: { scene.skip() }) {
            VStack(alignment: .leading, spacing: 16) {
                StepWords(title: title,
                          detail: "NOCTIS has it. When you get into bed, tap Start sleep in this app. Your night shows as mountains in the morning.")
                SwipePicture()
                Text("Or say “Hey Siri, start sleep on NOCTIS.”")
                    .noctis(.small, .night)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .arrives(0)
            .contentShape(Rectangle())
            .onTapGesture { scene.skip() }
        } bar: {
            StageButton(title: "Done", action: leave).arrives(2)
        }
    }

    private var title: String {
        guard let alarm = scene.alarm else { return "Your alarm is set." }
        return "\(AlarmSheet.time(alarm)), \(alarm.daysText.lowercased())."
    }
}


/// The other way to start a night: a swipe down on the clock's face, drawn small. The finger moves unless motion is reduced.
private struct SwipePicture: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var down = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white, lineWidth: 2)
                Image(systemName: "hand.point.up.left.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
                    .offset(y: down ? 30 : 6)
            }
            .frame(width: 56, height: 56)
            .accessibilityHidden(true)
            Text("On the clock itself: swipe down, then tap Start sleep.")
                .noctis(.small, .night)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !reduceMotion, !OnboardingScene.still else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { down = true }
        }
    }
}

/// The system's own time wheel, for whoever would rather not pull the time.
private struct WakeWheel: View {
    @Binding var hour: Int
    @Binding var minute: Int
    @Environment(\.dismiss) private var dismiss

    /// A plain winter day, so no change of the clocks ever hides an hour.
    private var time: Binding<Date> {
        let calendar = Calendar.current
        return Binding(
            get: { calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: hour, minute: minute)) ?? Date() },
            set: { picked in
                let parts = calendar.dateComponents([.hour, .minute], from: picked)
                hour = parts.hour ?? hour
                minute = parts.minute ?? minute
            })
    }

    var body: some View {
        VStack(spacing: 8) {
            DatePicker("Wake time", selection: time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            StageButton(title: "Done") { dismiss() }
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 22)
        .padding(.bottom, 8)
        .presentationDetents([.height(340)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Ink.card)
    }
}
