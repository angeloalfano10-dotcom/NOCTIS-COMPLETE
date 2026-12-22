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
    /// The clock and the button wait until NOCTIS has arrived.
    @State private var words = true
    /// The space view's frame and the gap left for NOCTIS, on the screen.
    @State private var screen: CGRect = .zero
    @State private var gap: CGRect = .zero

    /// Still pictures in the demo and with Reduce Motion: the screenshot tests wait for the app to settle.
    private var still: Bool {
        #if DEBUG
        if Demo.scenario != nil && !Demo.live { return true }
        #endif
        return reduceMotion
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let space {
                SpaceNightView(space: space, lively: awake)
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screen = $0; layout() }
                    .opacity(awake ? 1 : 0.5)
                    .animation(awake ? Pace.page : Pace.sunrise, value: awake)
                    .accessibilityHidden(true)
            }
            // Only what the night needs: the time, when NOCTIS will wake you, and the way out. Everything else is space.
            VStack(spacing: 0) {
                SampleBanner()
                clock.padding(.top, 36)
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { gap = $0; layout() }
                    .accessibilityElement()
                    .accessibilityLabel("NOCTIS, asleep")
                if let error = sleep.syncError {
                    VStack(spacing: 8) {
                        Text(error).noctis(.small, .night).multilineTextAlignment(.center)
                        Button("Leave without report") { sleep.leaveReport() }.foregroundStyle(Ink.lamp)
                    }
                    .padding(.horizontal, 32).padding(.bottom, 12)
                }
                Group {
                    if sleep.syncing {
                        VStack(spacing: 12) {
                            EyesLoader(width: 52, color: Brand.dawn)
                            Text("Bringing your night home").noctis(.small, .night)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Bringing your night home")
                        .transition(.opacity)
                    } else {
                        HoldButton(title: sleep.syncError == nil ? "I’m up" : "Retry report",
                                   done: sleep.syncError == nil ? "I’m up" : "Retry report",
                                   retry: sleep.syncError != nil) { sleep.wakeUp() }
                    }
                }
                .animation(Pace.state, value: sleep.syncing)
                .padding(.horizontal, 48)
                .padding(.bottom, 28)
            }
            .opacity(words ? (awake ? 1 : 0.16) : 0)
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
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    /// Into space. A night that has just begun gets the trip up from the sill; one opened again later is simply there.
    private func lift() {
        guard space == nil else { return }
        let night = SpaceNight.take(still: still, season: NoctisStageView.season)
        space = night
        layout()
        let fresh = !still && sleep.state == .tracking && Date().timeIntervalSince(sleep.started ?? .distantPast) < 20
        guard fresh else {
            night.arrived()
            return
        }
        words = false
        night.arrive(from: NoctisScene.shared.homeSpot, sky: skyPicture())
        withAnimation(.easeOut(duration: 1.0).delay(4.4)) { words = true }
    }

    private func layout() {
        guard let space, screen.height > 0, gap.height > 0 else { return }
        // Smaller than the gap: NOCTIS is a little thing asleep in a big sky, not a poster.
        let tall = min(gap.height, screen.height * 0.24)
        let box = CGRect(x: gap.midX - tall / 2 - screen.minX, y: gap.midY - tall / 2 - screen.minY, width: tall, height: tall)
        space.layout(screen: screen.size, gap: box)
    }

    /// The home page's sky as it is right now, for NOCTIS to rise out of.
    private func skyPicture() -> UIImage? {
        let size = screen.size == .zero ? CGSize(width: 402, height: 874) : screen.size
        let clock = Date(), date = adjustNow(clock)
        let parts = stage.fade.parts(at: date, clock: clock, lat: stage.place?.lat, lon: stage.place?.lon)
        let look = stage.fade.look(at: date, clock: clock, lat: stage.place?.lat, lon: stage.place?.lon)
        let canvas = Canvas { g, box in
            SkyPainter(g: g, size: box, look: look, parts: parts, sunDate: date, t: 0, still: true,
                       sill: (470.0 / 874, 540.0 / 874)).paintBack()
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        return renderer.uiImage
    }

    private func wake() {
        if !awake { Haptics.bloom() }
        awake = true
        fade?.cancel()
        fade = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            awake = false
        }
    }

    private var clock: some View {
        TimelineView(.everyMinute) { timeline in
            let now = adjustNow(timeline.date)
            let text = now.formatted(date: .omitted, time: .shortened)
            let bits = text.split(separator: " ", maxSplits: 1).map(String.init)
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(bits.first ?? text)
                        .font(.sora(88, .thin, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if bits.count == 2 {
                        Text(bits[1]).font(.sora(22, .light, relativeTo: .title))
                    }
                }
                .foregroundStyle(Color.white.opacity(0.94))
                .lineLimit(1).minimumScaleFactor(0.35)
                .accessibilityLabel(text)
                alarmLine
            }
            .animation(reduceMotion ? nil : .smooth, value: now)
        }
    }

    @ViewBuilder private var alarmLine: some View {
        if let next = sleep.nextAlarm {
            let at = next.at.formatted(date: .omitted, time: .shortened)
            let stale = model.reach != .online || model.remote?.boardOffline == true
            Label(stale ? "Last known alarm \(at)" : "Alarm \(at)", systemImage: "alarm.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.dawn)
                .accessibilityLabel(stale ? "Last known alarm \(at). Check the clock." : "NOCTIS wakes you at \(at)")
        }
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
    @State private var climb: Task<Void, Never>?
    @State private var released = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// While it is held, the buzz climbs with the light: seven beats, closer and stronger, then the release.
    private func rise() {
        climb?.cancel()
        climb = Task {
            for i in 0..<7 {
                Haptics.room(0.15 + 0.11 * Double(i))
                try? await Task.sleep(for: .seconds(Pace.holdSeconds / 7))
                if Task.isCancelled { return }
            }
        }
    }

    var body: some View {
        Text(title)
            .noctis(.button, progress > 0.5 ? .custom(Brand.ink) : .night)
            .frame(maxWidth: .infinity, minHeight: Metric.controlHeight)
            .background {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(LinearGradient(colors: [Brand.amber, Brand.dawn], startPoint: .leading, endPoint: .trailing)).frame(width: max(0, geo.size.width * progress))
                    }
                }
            }
            .clipShape(Capsule())
            .overlay { LampRings(trigger: released).frame(width: 260, height: 260) }
            .scaleEffect(progress > 0 && !reduceMotion ? 1.03 : 1)
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: Pace.holdSeconds, maximumDistance: 40) {
                held = true
                confirmEnd = false
                climb?.cancel()
                released += 1
                Haptics.bloom()
                action()
            } onPressingChanged: { pressing in
                if pressing { held = false; rise() } else { climb?.cancel() }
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

/// The morning: the trip back. NOCTIS comes down out of space onto its sill, under the real morning sky, happy to see you,
/// and the page under it says how the night went, as the home page would.
private struct MorningView: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.requestReview) private var requestReview
    @Environment(\.preview) private var preview
    /// The rating prompt comes once, after the first night that could be read, and never at launch.
    @AppStorage("noctis.askedForRating") private var askedForRating = false

    var body: some View {
        let night = sleep.finished
        StagePage(title: "Good morning", mood: .happy, active: true, greeting: greeting,
                  deadline: night?.end, caption: caption, deadlineLabel: "You got up at", deadlineIcon: "sun.horizon.fill") {
            panel
        } details: {
            if let night, !sleep.finishedTooShort {
                if night.hasObservedData { Tile { FeelingPicker(night: night) } }
                TrialMorning(night: night, nights: sleep.book.nights)
                LastNightHero(night: night, nights: sleep.book.nights, eyebrow: "Last night")
                if night.hasObservedData {
                    FigureGrid(figures: SleepCoach.figures(for: night, among: sleep.book.nights))
                }
                if let tip = SleepCoach.tips(nights: sleep.book.nights, feelings: Feelings.shared.byNight,
                                             nextAlarm: sleep.nextAlarm?.at, now: adjustNow(Date()),
                                             goal: SleepGoal.shared.seconds).first {
                    LabeledSection("One for tonight") { TipCard(tip: tip, featured: true) }
                }
            }
        }
        .environment(\.activePage, true)
        .environment(\.colorScheme, .dark)
        // NOCTIS drops back onto its sill as the page shows.
        .onAppear {
            NoctisScene.shared.land(animated: true)
            Haptics.heartbeat()
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let night = sleep.finished, !sleep.finishedTooShort {
                let verdict = SleepCoach.verdict(for: night, among: sleep.book.nights)
                Text(verdict.title).font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verdict.line).font(.body).foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                StreakMorning(streak: sleep.streak(now: adjustNow(Date())))
                    .padding(.horizontal, -4)
            } else {
                Text("No report this time").font(.title2.weight(.semibold)).foregroundStyle(.white)
                Text("NOCTIS only caught a few minutes of the room. Leave it plugged in by the bed tonight and it’ll have plenty to say.")
                    .font(.body).foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
            }
            StageButton(title: "Start my day", icon: "sun.max.fill") { finish() }
                .padding(.horizontal, -12)
        }
        .padding(18)
        .stageGlass(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private var caption: String? {
        guard let night = sleep.finished, !sleep.finishedTooShort else { return nil }
        return "In bed for \(sleepDuration(night.inBed))"
    }

    private func finish() {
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

    private var greeting: String {
        let name = model.name
        let hour = Calendar.current.component(.hour, from: adjustNow(Date()))
        let hello = hour < 5 ? "Up already" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return name.isEmpty ? hello : "\(hello), \(name)"
    }
}

