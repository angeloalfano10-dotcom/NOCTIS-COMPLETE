import StoreKit
import SwiftUI
import NoctisCore

/// What stands over the world while a night is tracked, and in the morning after it.
struct SleepModeView: View {
    @Environment(SleepSession.self) private var sleep

    var body: some View {
        ZStack {
            if sleep.state == .morning { MorningView().transition(.opacity) } else { NightView().transition(.opacity) }
        }
        .animation(Pace.page, value: sleep.state)
    }
}

// MARK: - The night

/// The lamp is down and NOCTIS is asleep. The time, when it wakes you, and the way out: nothing else. After ten seconds it all
/// dims so it doesn't light the room; a touch brings it back.
private struct NightView: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @State private var awake = true
    @State private var fade: Task<Void, Never>?
    @State private var confirmCancel = false
    /// The report has taken long enough to offer a way out.
    @State private var slow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(awake ? 0 : 0.72)
                .ignoresSafeArea()
                .animation(reduceMotion ? nil : awake ? Pace.page : Pace.sunrise, value: awake)
                .accessibilityHidden(true)
            TimelineView(.everyMinute) { tick in
                let now = adjustNow(tick.date)
                alarmLine
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(spoken(now))
                    .padding(.top, Design.y(430) + 50 * Design.scale)
                    .onChange(of: now, initial: true) { _, now in tell(now) }
            }
            .frame(maxWidth: .infinity)
            .ignoresSafeArea()
            VStack(spacing: 16) {
                SampleBanner()
                if sleep.closable {
                    HStack {
                        Spacer()
                        QuietButton(title: "Close") { sleep.closeNight() }
                            .accessibilityHint("The night goes on being tracked")
                    }
                    .padding(.horizontal, Metric.margin)
                }
                Spacer()
                if sleep.syncError == nil && !sleep.syncing {
                    if stale {
                        Text("Wi-Fi is offline — NOCTIS is still recording locally")
                            .noctis(.small, .night)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 32)
                            .transition(.opacity)
                    } else {
                        Text("NOCTIS is tracking your night. You can lock your phone.")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 32)
                    }
                    // Too short to be kept yet: a start by mistake can simply be taken back.
                    TimelineView(.periodic(from: .now, by: 15)) { _ in
                        if sleep.elapsed() < SleepSession.shortest {
                            QuietButton(title: "Cancel night") { confirmCancel = true }
                        }
                    }
                    .frame(height: 44)
                }
                if let error = sleep.syncError {
                    VStack(spacing: 6) {
                        Text(error).noctis(.small, .night).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Text("Leaving keeps the night on NOCTIS. You can get its report from the Sleep tab until your next night.")
                            .noctis(.small, .night).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        QuietButton(title: "Leave without report") { sleep.leaveReport() }
                    }
                    .padding(.horizontal, 32)
                    .transition(.opacity)
                }
                Group {
                    if sleep.syncing {
                        VStack(spacing: 12) {
                            VStack(spacing: 12) {
                                EyesLoader(width: 52, color: .white)
                                Text(sleep.cancelling ? "Cancelling the night" : "Bringing your night home").noctis(.small, .night)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(sleep.cancelling ? "Cancelling the night" : "Bringing your night home")
                            if slow && !sleep.cancelling {
                                QuietButton(title: "Get it later") { sleep.getLater() }
                                    .accessibilityHint("Closes the night. Its report is on the Sleep tab until your next night.")
                            }
                        }
                        .transition(.opacity)
                        .task {
                            slow = false
                            try? await Task.sleep(for: .seconds(8))
                            if !Task.isCancelled { slow = true }
                        }
                    } else {
                        HoldButton(title: sleep.syncError == nil ? "Hold to end the night" : "Hold to try again",
                                   done: sleep.syncError == nil ? "End the night" : "Retry report",
                                   retry: sleep.syncError != nil) { sleep.wakeUp() }
                    }
                }
                .frame(minHeight: 60)
                .padding(.horizontal, 64)
                .padding(.bottom, 22)
            }
            .opacity(awake ? 1 : 0.3)
            .animation(reduceMotion ? nil : awake ? Pace.page : Pace.sunrise, value: awake)
            .animation(Pace.state, value: sleep.syncing)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { wake() })
        .onAppear { wake() }
        .onDisappear { fade?.cancel() }
        .confirmationDialog("Cancel this night?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Cancel night", role: .destructive) { sleep.cancelNight() }
            Button("Keep tracking", role: .cancel) {}
        } message: {
            Text("Nothing is saved.")
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    private func tell(_ now: Date) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        World.shared.faint.target = 1
        World.shared.show(time: Double((c.hour ?? 0) * 60 + (c.minute ?? 0)))
    }

    private func wake() {
        if !awake { Haptics.bloom() }
        awake = true
        fade?.cancel()
        fade = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, !OnboardingScene.still else { return }
            awake = false
        }
    }

    private var stale: Bool { model.reach != .online || model.remote?.boardOffline == true }

    @ViewBuilder private var alarmLine: some View {
        if let next = sleep.nextAlarm {
            let at = next.at.formatted(date: .omitted, time: .shortened)
            Label(stale ? "Last known alarm \(at)" : at, systemImage: "alarm")
                .font(.body.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
        } else {
            Text("No alarm").font(.body).foregroundStyle(.white.opacity(0.75))
        }
    }

    private func spoken(_ now: Date) -> String {
        let time = now.formatted(date: .omitted, time: .shortened)
        guard let next = sleep.nextAlarm else { return "\(time). No alarm set" }
        let at = next.at.formatted(date: .omitted, time: .shortened)
        return stale ? "\(time). Last known alarm \(at). Check the clock." : "\(time). NOCTIS wakes you at \(at)"
    }
}

/// An ordinary tap asks once; holding for a second or using VoiceOver is the deliberate shortcut. While it is held the light comes
/// up on NOCTIS, and the buzz climbs with it.
struct HoldButton: View {
    let title: String
    let done: String
    var retry = false
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @State private var confirmEnd = false
    @State private var held = false
    @State private var climb: Task<Void, Never>?
    @State private var released = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func rise() {
        climb?.cancel()
        World.shared.house.target = 0.75
        climb = Task {
            for i in 0..<7 {
                Haptics.room(0.15 + 0.11 * Double(i))
                try? await Task.sleep(for: .seconds(Pace.holdSeconds / 7))
                if Task.isCancelled { return }
            }
        }
    }

    var body: some View {
        Text(progress > 0 ? "Keep holding" : title)
            .font(.headline)
            .foregroundStyle(.white)
            .contentTransition(.opacity)
            .frame(maxWidth: .infinity, minHeight: 60)
            .stageGlass(Capsule())
            .overlay {
                Capsule().inset(by: 1.5)
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(180))
            }
            .background { LampRings(trigger: released, color: .white).frame(width: 300, height: 300) }
            .scaleEffect(progress > 0 && !reduceMotion ? 1.05 : 1)
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: Pace.holdSeconds, maximumDistance: 40) {
                held = true
                confirmEnd = false
                climb?.cancel()
                released += 1
                Haptics.bloom()
                action()
            } onPressingChanged: { pressing in
                if pressing {
                    held = false
                    rise()
                } else {
                    climb?.cancel()
                    if !held { World.shared.house.target = 0 }
                }
                withAnimation(pressing ? .linear(duration: Pace.holdSeconds) : Pace.state) { progress = pressing ? 1 : 0 }
            }
            .simultaneousGesture(TapGesture().onEnded {
                guard !held else { return }
                confirmEnd = true
            })
            .confirmationDialog(retry ? "Try to finish and collect the report again?" : "End the night?",
                                isPresented: $confirmEnd, titleVisibility: .visible) {
                Button(retry ? "Retry" : "Yes, end the night") { action() }
                Button("Cancel", role: .cancel) {}
            }
            .accessibilityElement()
            .accessibilityIdentifier("night.end")
            .accessibilityLabel(done)
            .accessibilityHint(retry ? "Tries again to get the report" : "Ends the night and shows how it went")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

// MARK: - The morning

/// First light. The night comes up out of the lake as mountains, and when they stand there the words say how it was.
private struct MorningView: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.requestReview) private var requestReview
    @Environment(\.preview) private var preview
    /// The rating prompt comes once, after the first night that could be read, and never at launch.
    @AppStorage("noctis.askedForRating") private var askedForRating = false
    @State private var read: ReadNight?
    @State private var risen = false
    @State private var desk = SleepDesk.shared

    private var readable: Bool { sleep.finished != nil && !sleep.finishedTooShort }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
            NoctisTouch()
                .frame(height: Design.y(620) - Design.y(420))
                .padding(.top, Design.y(420))
            ClockWords(label: greeting, caption: "", at: 338)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(greeting + (read.map { " " + sleepDuration($0.estimate.isReadable ? $0.estimate.asleep * 60 : $0.night.inBed) } ?? ""))
            ViewThatFits(in: .vertical) {
                VStack(spacing: 0) {
                    Spacer(minLength: Design.y(626))
                    words
                }
                ScrollView { words.padding(.top, Design.y(560)) }
            }
        }
        .ignoresSafeArea(edges: .top)
        .task { await begin() }
    }

    private var words: some View {
        VStack(spacing: 10) {
            Group {
                if readable {
                    let reading = read.map { desk.insights.reading(of: $0) }
                    Text(reading?.headline ?? " ")
                        .font(.title.weight(.bold)).foregroundStyle(.white)
                        .rises(risen)
                        .accessibilityAddTraits(.isHeader)
                    Text(reading?.summary ?? " ").font(.body).foregroundStyle(.white.opacity(0.82))
                        .rises(risen, after: 0.18)
                    if let read {
                        let left = desk.insights.nightsUntilUsual(read)
                        if left > 0 {
                            Text("\(left) more \(left == 1 ? "night" : "nights") and NOCTIS can compare with your usual.")
                                .font(.subheadline).foregroundStyle(.white)
                                .rises(risen, after: 0.3)
                        }
                    }
                } else {
                    Text("No report this time").font(.title.weight(.bold)).foregroundStyle(.white)
                    Text("NOCTIS only caught a few minutes of the room. Leave it plugged in by the bed tonight.")
                        .font(.body).foregroundStyle(.white.opacity(0.82))
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                if readable {
                    StageButton(title: "See your night") {
                        // Not now: the rating question would cover what was just asked for.
                        finish(mayAsk: false)
                        actions.tab(.sleep)
                    }
                    PillButton(title: "Start my day", kind: .quiet) { finish() }.tint(.white)
                } else {
                    StageButton(title: "Start my day") { finish() }
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, Metric.margin)
        .padding(.bottom, 12)
    }

    private func begin() async {
        let world = World.shared
        world.faint.target = 1
        guard let night = sleep.finished, readable else {
            let c = Calendar.current.dateComponents([.hour, .minute], from: adjustNow(Date()))
            world.show(time: Double((c.hour ?? 0) * 60 + (c.minute ?? 0)))
            Haptics.heartbeat()
            return
        }
        world.show(length: 0, jump: true)
        let made = await desk.read(night)
        guard !Task.isCancelled else { return }
        read = made
        if !world.still { try? await Task.sleep(for: .milliseconds(700)) }
        Haptics.heartbeat()
        // The hours roll up with the mountains.
        world.show(length: made.estimate.isReadable ? made.estimate.asleep.rounded() : (night.inBed / 60).rounded())
        world.ranges.grow(made, slowly: true, still: world.still) { risen = true }
        try? await Task.sleep(for: .seconds(4))
        risen = true
    }

    private func finish(mayAsk: Bool = true) {
        Haptics.success()
        let ask = mayAsk && readable && !askedForRating && !preview.isOn && !sleep.book.showsSamples
        desk.chosen = nil
        sleep.closeMorning()
        if ask {
            askedForRating = true
            Task {
                try? await Task.sleep(for: .seconds(1))
                requestReview()
            }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: adjustNow(Date()))
        let hello = hour < 5 ? "Up already" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        let name = model.name.isEmpty ? hello : "\(hello), \(model.name)"
        guard readable else { return name }
        let ending = read?.estimate.isReadable == false ? ". You were in bed for" : ". You slept about"
        // One line over the clock: without the name when it is a long one.
        return (name + ending).count <= 42 ? name + ending : hello + ending
    }
}
