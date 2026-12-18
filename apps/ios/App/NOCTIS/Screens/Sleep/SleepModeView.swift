import StoreKit
import SwiftUI
import NoctisCore

/// The screen while a night is tracked, and the morning summary after it. It covers the whole app: a dark room shouldn't have
/// a bright tab bar in it.
struct SleepModeView: View {
    @Environment(SleepSession.self) private var sleep

    var body: some View {
        ZStack {
            switch sleep.state {
            case .morning: MorningView().transition(.opacity)
            default: NightView().transition(.opacity)
            }
        }
        .animation(Pace.page, value: sleep.state)
        .background(Color.black.ignoresSafeArea())
    }
}

// MARK: - The night

private struct NightView: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(StageState.self) private var stage
    /// The screen fades to almost nothing after a little while, so it doesn't light the room. A touch brings it back.
    @State private var awake = true
    @State private var fade: Task<Void, Never>?
    /// NOCTIS asleep in space, made when the screen first shows.
    @State private var space: SpaceNight?
    /// The home page's sky, over space at first, thinning away as NOCTIS rises out of it.
    @State private var cover = 0.0
    /// The clock and buttons wait until NOCTIS has arrived.
    @State private var words = true
    /// The top and height of the space view, and the middle of the gap left for NOCTIS, on the screen.
    @State private var screen: CGRect = .zero
    @State private var gap: CGFloat = 0

    /// Still pictures in the demo and with Reduce Motion: the screenshot tests wait for the app to settle.
    private var still: Bool {
        #if DEBUG
        if Demo.scenario != nil { return true }
        #endif
        return reduceMotion
    }

    var body: some View {
        ZStack {
            // Space reaches every edge, under the clock and the home bar too.
            Color.black.ignoresSafeArea()
            if let space {
                SpaceNightView(space: space, lively: awake)
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screen = $0; aim() }
                    .opacity(awake ? 1 : 0.5)
                    .animation(awake ? Pace.page : Pace.sunrise, value: awake)
                    .accessibilityHidden(true)
            }
            SkyView(fade: stage.fade, place: stage.place)
                .ignoresSafeArea()
                .opacity(cover)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        SampleBanner()
                        listeningPill.padding(.top, 12)
                        Spacer(minLength: 12)
                        clock
                        // NOCTIS floats here, drawn by the space view behind.
                        Color.clear
                            .frame(height: 210)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { gap = $0; aim() }
                            .accessibilityElement()
                            .accessibilityLabel("NOCTIS, asleep")
                        if let error = sleep.syncError {
                            Text(error).noctis(.small, .night).multilineTextAlignment(.center).padding()
                            Button("Leave without report") { sleep.leaveReport() }
                                .foregroundStyle(Ink.lamp)
                            Text("NOCTIS stops automatically after 16 hours.").noctis(.footnote, .nightSecondary)
                        }
                        Spacer(minLength: 12)
                        wakeLine
                            .padding(.horizontal, 32)
                            .padding(.bottom, 20)
                        Group {
                            if sleep.syncing {
                                ProgressView("Bringing your night home").tint(Ink.lamp)
                            } else {
                                HoldButton(title: sleep.syncError == nil ? "I’m up" : "Retry report",
                                           done: sleep.syncError == nil ? "I’m up" : "Retry report",
                                           retry: sleep.syncError != nil) { sleep.wakeUp() }
                            }
                        }
                            .padding(.horizontal, 32)
                            .padding(.bottom, 12)
                        Text("Lock your phone whenever you like. NOCTIS keeps the night for up to 16 hours.")
                            .noctis(.footnote, .nightSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                            .padding(.bottom, 8)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }.scrollBounceBehavior(.basedOnSize)
            }
            .opacity(words ? (awake ? 1 : 0.18) : 0)
            .animation(awake ? Pace.page : Pace.sunrise, value: awake)
        }
        .ignoresSafeArea(edges: .horizontal)
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { wake() })
        .onAppear {
            wake()
            lift()
        }
        .onDisappear { fade?.cancel() }
        .statusBarHidden(!awake)
        .persistentSystemOverlays(.hidden)
    }

    /// Into space. A night that has just begun gets the trip up from the sill; one opened again later is simply there.
    private func lift() {
        guard space == nil else { return }
        let night = SpaceNight(still: still, season: NoctisStageView.season)
        space = night
        aim()
        let fresh = !still && sleep.state == .tracking && Date().timeIntervalSince(sleep.started ?? .distantPast) < 20
        guard fresh else {
            night.arrived()
            return
        }
        words = false
        cover = 1
        night.arrive()
        withAnimation(.easeIn(duration: 2.6).delay(0.25)) { cover = 0 }
        withAnimation(.easeOut(duration: 0.8).delay(3.4)) { words = true }
    }

    private func aim() {
        guard let space, screen.height > 0, gap > 0 else { return }
        space.aim(at: Float((gap - screen.minY) / screen.height))
    }

    private func wake() {
        awake = true
        fade?.cancel()
        fade = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            awake = false
        }
    }

    private var listeningPill: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            HStack(spacing: 8) {
                PulseDot()
                Text(sleep.elapsed(at: timeline.date) >= SleepSession.longest
                     ? "16 hours reached · Collect report"
                     : "In bed for \(sleepDuration(sleep.elapsed(at: timeline.date)))")
                    .noctis(.small, .night, tabular: true)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .accessibilityElement(children: .combine)
        }
    }

    private var clock: some View {
        TimelineView(.everyMinute) { timeline in
            let now = adjustNow(timeline.date)
            let text = now.formatted(date: .omitted, time: .shortened)
            let bits = text.split(separator: " ", maxSplits: 1).map(String.init)
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(bits.first ?? text)
                        .font(.sora(104, .thin, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if bits.count == 2 {
                        Text(bits[1]).font(.sora(26, .light, relativeTo: .title))
                    }
                }
                .foregroundStyle(Color.white.opacity(0.94))
                .lineLimit(1).minimumScaleFactor(0.35)
                .accessibilityLabel(text)
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline.weight(.semibold)).tracking(0.6)
                    .foregroundStyle(Brand.dawn)
                Text(goodnight(now))
                    .noctis(.body, .night)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 32)
                    .padding(.top, 4)
                    .contentTransition(.opacity)
            }
            .animation(reduceMotion ? nil : .smooth, value: now)
        }
    }

    /// A line from NOCTIS that changes as the night goes on.
    private func goodnight(_ now: Date) -> String {
        let name = model.name.isEmpty ? "" : ", \(model.name)"
        if let next = sleep.nextAlarm {
            let left = next.at.timeIntervalSince(now)
            if left <= 45 * 60 && left > 0 { return "Almost time\(name). NOCTIS will ease you in." }
            if left > 0 && left < 5 * 3600 { return "Still up? Phone down, eyes shut. You’ve got \(sleepDuration(left))." }
        }
        let hour = Calendar.current.component(.hour, from: now)
        if hour >= 0 && hour < 5 { return "Deep in the night\(name). Nothing to do but rest." }
        return "Sleep tight\(name). NOCTIS has the alarm."
    }

    @ViewBuilder private var wakeLine: some View {
        if let next = sleep.nextAlarm {
            let at = next.at.formatted(date: .omitted, time: .shortened)
            let schedule = next.alarm.window > 0
                ? "Room sound may trigger the alarm between \(next.at.addingTimeInterval(-Double(next.alarm.window) * 60).formatted(date: .omitted, time: .shortened)) and \(at)."
                : "NOCTIS rings at \(at)."
            let stale = model.reach != .online || model.remote?.boardOffline == true
            let line = stale ? "Last known alarm · \(at). Check the clock." : schedule
            Label {
                Text(line).noctis(.small, .night).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "alarm.fill").foregroundStyle(Brand.dawn)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .frame(maxWidth: .infinity)
        } else {
            Text("Check NOCTIS for your next alarm.")
                .noctis(.small, .nightSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A soft dot for the active bedside session.
private struct PulseDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        Circle()
            .fill(Ink.lamp)
            .frame(width: 8, height: 8)
            .background(Circle().fill(Ink.lamp.opacity(0.35)).scaleEffect(on ? 2.4 : 1).opacity(on ? 0 : 1))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Pace.ambient(1.8, reverses: false)) { on = true }
            }
            .accessibilityHidden(true)
    }
}

/// An ordinary tap asks once; holding for a second or using VoiceOver is the deliberate shortcut.
struct HoldButton: View {
    let title: String
    let done: String
    var retry = false
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @State private var confirmEnd = false
    @State private var held = false

    var body: some View {
        Text(title)
            .noctis(.button, .night)
            .frame(maxWidth: .infinity, minHeight: Metric.controlHeight)
            .background {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Ink.lamp.opacity(0.85)).frame(width: max(0, geo.size.width * progress))
                    }
                }
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: Pace.holdSeconds, maximumDistance: 40) {
                held = true
                confirmEnd = false
                Haptics.tap()
                action()
            } onPressingChanged: { pressing in
                if pressing { held = false; Haptics.tap() }
                withAnimation(pressing ? .linear(duration: Pace.holdSeconds) : Pace.state) { progress = pressing ? 1 : 0 }
            }
            .simultaneousGesture(TapGesture().onEnded {
                guard !held else { return }
                confirmEnd = true
            })
            .confirmationDialog(retry ? "Try to finish and collect the report again?" : "End the night on NOCTIS?",
                                isPresented: $confirmEnd, titleVisibility: .visible) {
                Button(retry ? "Retry" : "End the night") { action() }
                Button("Cancel", role: .cancel) {}
            }
            .accessibilityElement()
            .accessibilityIdentifier("night.end")
            .accessibilityLabel(done)
            .accessibilityHint("Ends the night and shows how it went")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

// MARK: - The morning

private struct MorningView: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.requestReview) private var requestReview
    @Environment(\.preview) private var preview
    @State private var hop = 0
    /// The rating prompt comes once, after the first night that could be read, and never at launch.
    @AppStorage("noctis.askedForRating") private var askedForRating = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SampleBanner()
                header
                if let night = sleep.finished {
                    if sleep.finishedTooShort {
                        Tile {
                            Text("NOCTIS only caught a few minutes of the room, so there’s no report this time. Leave it plugged in by the bed tonight and it’ll have plenty to say.")
                                .noctis(.body, .night)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        LastNightHero(night: night, nights: sleep.book.nights, eyebrow: "Last night")
                        StreakMorning(streak: sleep.streak(now: adjustNow(Date())))
                        TrialMorning(night: night, nights: sleep.book.nights)
                        if night.hasObservedData {
                            FigureGrid(figures: SleepCoach.figures(for: night, among: sleep.book.nights))
                            Tile { FeelingPicker(night: night) }
                        }
                        if let tip = SleepCoach.tips(nights: sleep.book.nights, feelings: Feelings.shared.byNight,
                                                     nextAlarm: sleep.nextAlarm?.at, now: adjustNow(Date()),
                                                     goal: SleepGoal.shared.seconds).first {
                            LabeledSection("One for tonight") { TipCard(tip: tip, featured: true) }
                        }
                    }
                }
                PillButton(title: "Start my day") {
                    Haptics.success()
                    let readable = sleep.finished != nil && !sleep.finishedTooShort
                    sleep.closeMorning()
                    if readable && !askedForRating && !preview.isOn && !sleep.book.showsSamples {
                        askedForRating = true
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            requestReview()
                        }
                    }
                }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(Ink.page)
        .overlay(alignment: .top) {
            // The report scrolls under a bar, not under the clock: a zero-height strip that grows over the status bar.
            Rectangle().fill(.bar).frame(height: 0).ignoresSafeArea(edges: .top)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            hop += 1
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            DawnSky()
            VStack(alignment: .leading, spacing: 12) {
                DeviceView(mood: .rest, hopSignal: hop)
                    .frame(width: 120)
                    .frame(maxWidth: .infinity)
                Text(greeting).noctis(.hero, .night).accessibilityAddTraits(.isHeader)
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var greeting: String {
        let name = model.name
        let hour = Calendar.current.component(.hour, from: adjustNow(Date()))
        let hello = hour < 5 ? "Up already" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return name.isEmpty ? "\(hello)." : "\(hello), \(name)."
    }
}

/// Dawn: night at the top giving way to the lamp-amber of sunrise, the light rising slowly.
private struct DawnSky: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var risen = false

    var body: some View {
        LinearGradient(colors: Ink.dawnSkyColors,
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [Color(hex: 0xFFE2B0).opacity(0.75), .clear], center: .bottom, startRadius: 0,
                               endRadius: risen ? 260 : 90)
            }
            .onAppear {
                if reduceMotion { risen = true } else { withAnimation(Pace.sunrise) { risen = true } }
            }
            .accessibilityHidden(true)
    }
}
