import SwiftUI
import NoctisCore

/// The Sleep page. Last night stands over the lake as mountains; slide along them to see any moment. Under them, first what
/// kind of night it was in one sentence, then what to try tonight, then every detail.
struct SleepTab: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.activePage) private var active
    @State private var desk = SleepDesk.shared
    /// The slot of the night under a finger.
    @State private var mark: Int?
    /// Where VoiceOver was along the night, so it goes on from there after the moment has let go.
    @State private var spot = 0
    /// The night just deleted, while it can still be brought back.
    @State private var deleted: SleepNight?
    @State private var forgetting: Task<Void, Never>?
    @State private var showing: Task<Void, Never>?
    /// Someone has slid along the mountains once: the hint has done its work.
    @AppStorage("noctis.slidNight") private var slid = false
    @AppStorage("noctis.healthOfferPutAway") private var healthPutAway = false

    private struct Shown: Equatable {
        var night: UUID?
        var active: Bool
        var ready: Bool
    }

    var body: some View {
        ScrollViewReader { reader in
            WorldPage(refresh: true) { _ in
                Group {
                    if let night = desk.night { page(night, reader) } else { empty }
                }
                .underVeil()
            }
        }
        .onChange(of: Shown(night: desk.night?.id, active: active, ready: desk.ready), initial: true) { _, now in
            if now.active { arrive() }
        }
        .onChange(of: desk.night?.id) { _, _ in
            // The moment under a finger belonged to the night before this one.
            showing?.cancel()
            mark = nil
            spot = 0
            World.shared.touch.target = 0
        }
        .overlay(alignment: .bottom) { undoCard }
        // Leaving the page forgets the old night picked on it, so the next visit opens the newest.
        .onDisappear { desk.chosen = nil }
    }

    private func delete(_ night: SleepNight) {
        Haptics.land()
        sleep.book.delete(night.id)
        desk.chosen = nil
        forgetting?.cancel()
        withAnimation(Pace.state) { deleted = night }
        forgetting = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { withAnimation(Pace.state) { deleted = nil } }
        }
    }

    @ViewBuilder private var undoCard: some View {
        if let night = deleted {
            HStack(spacing: 12) {
                Text("Removed from this phone").font(.subheadline.weight(.medium)).foregroundStyle(.white)
                Spacer(minLength: 8)
                SmallPill(title: "Undo", prominent: true) {
                    Haptics.success()
                    forgetting?.cancel()
                    sleep.book.add(night)
                    desk.chosen = night.id
                    withAnimation(Pace.state) { deleted = nil }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .transition(.opacity)
        }
    }

    private func arrive() {
        let world = World.shared
        world.faint.target = desk.night == nil ? 0 : 1
        guard let night = desk.night else { return }
        showLength(night)
        world.ranges.grow(night, still: world.still)
    }

    private func showLength(_ night: ReadNight) {
        World.shared.show(length: length(night))
    }

    /// The big number, in minutes: the estimated sleep, or the time in bed when that is all there is.
    private func length(_ night: ReadNight) -> Double {
        (night.estimate.isReadable ? night.estimate.asleep : night.night.inBed / 60).rounded()
    }

    // MARK: One night

    private func page(_ night: ReadNight, _ reader: ScrollViewProxy) -> some View {
        let insights = desk.insights, reading = insights.reading(of: night)
        return ZStack(alignment: .top) {
            ClockWords(label: over(night), caption: under(night)).id("top").allowsHitTesting(false)
            scrubber(night)
                .frame(height: Design.y(516) - Design.y(240))
                .overlay(alignment: .bottom) {
                    if !slid && mark == nil && night.estimate.isReadable {
                        Label("Slide to explore", systemImage: "hand.draw")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 6)
                            .padding(.bottom, 6)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.top, Design.y(240))
            if !sleep.book.showsSamples { more(night) }
            VStack(alignment: .leading, spacing: 34) {
                status
                if night.id != insights.last?.id, let newest = insights.last { backToNewest(newest) }
                VStack(alignment: .leading, spacing: 14) {
                    NightBar(night: night, mark: mark)
                        .frame(height: 78)
                        .overlay { pan(night) }
                        .accessibilityHidden(true)
                    StageKeys()
                    SampleBanner(inline: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(reading.headline).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(reading.summary).font(.title3).foregroundStyle(.white.opacity(0.86))
                    if night.estimate.isReadable && night.estimate.confidence == .low {
                        Label("Weak reading. \(night.estimate.reason)", systemImage: "exclamationmark.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                    if let more = Self.usualWords(insights.nightsUntilUsual(night)) {
                        Text(more).font(.subheadline).foregroundStyle(.white)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !reading.rows.isEmpty { Glance(rows: reading.rows) }
                // Advice from a night long ago says nothing about tonight.
                if night.id == insights.last?.id && adjustNow(Date()).timeIntervalSince(night.night.end) < 3 * 86_400 {
                    tips(insights, reader)
                }
                if night.estimate.isReadable { details(night, insights) }
                week(insights, reader)
                nightsCard(insights)
                health(night.night)
                if !sleep.book.showsSamples {
                    QuietButton(title: "Delete this night") { delete(night.night) }
                        .frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.top, Design.y(520))
            .padding(.bottom, 32)
            .animation(Pace.page, value: night.id)
        }
    }

    private func over(_ night: ReadNight) -> String {
        if let mark { return words(night, mark) }
        let title = night.night.title(now: adjustNow(Date()))
        // "Monday 7 December you slept" isn't English: a date takes "On".
        let lead = title.hasSuffix("night") ? title : "On \(title)"
        return night.estimate.isReadable ? "\(lead) you slept about" : "\(lead) you were in bed for"
    }

    private func under(_ night: ReadNight) -> String {
        if let mark { return room(night, mark) }
        func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        let times = "\(time(night.night.start)) to \(time(night.night.end))"
        guard night.estimate.isReadable else { return times }
        return times + (night.estimate.isWhole ? "\nEstimated from room sound" : "\nEstimated from part of the night")
    }

    private func words(_ night: ReadNight, _ slot: Int) -> String {
        guard night.estimate.isReadable, night.estimate.stages.indices.contains(slot), let stage = night.estimate.stages[slot] else { return "No reading here" }
        switch stage {
        case .awake: return Double(slot) < (night.estimate.latency ?? 0) * 2 ? "Falling asleep" : "Awake"
        case .rem: return "REM sleep"
        case .light: return "Light sleep"
        case .deep: return "Deep sleep"
        }
    }

    private func room(_ night: ReadNight, _ slot: Int) -> String {
        guard night.slots.indices.contains(slot), let s = night.slots[slot] else { return "NOCTIS missed this part" }
        let loud = s.level + Double(s.bursts) * 3
        return loud > 16 ? "The room was loud" : loud > 9 ? "Some noise in the room" : "The room was quiet"
    }

    // MARK: Sliding along it

    private func pan(_ night: ReadNight) -> some View {
        GeometryReader { geo in
            SidewaysPan(onMove: { slid = true; move(night, to: $0 / max(1, geo.size.width)) },
                        onTap: { glimpse(night, at: $0 / max(1, geo.size.width)) },
                        onEnd: { letGo(night) })
        }
    }

    private func scrubber(_ night: ReadNight) -> some View {
        pan(night)
            .padding(.horizontal, 24 * Design.scale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Move through the night")
            .accessibilityValue(mark.map { "\(night.time(of: $0).formatted(date: .omitted, time: .shortened)), \(words(night, $0))" } ?? "\(over(night)) \(sleepDuration(length(night) * 60))")
            .accessibilityAdjustableAction { way in
                let step = 30, last = max(1, night.slots.count - 1)
                let next = clamp(Double((mark ?? spot) + (way == .increment ? step : -step)) / Double(last), 0, 1)
                glimpse(night, at: CGFloat(next))
            }
    }

    private func move(_ night: ReadNight, to x: CGFloat) {
        guard !night.slots.isEmpty else { return }
        showing?.cancel()
        let v = clamp(Double(x), 0, 1), slot = min(night.slots.count - 1, Int(v * Double(night.slots.count)))
        let world = World.shared, before = mark
        if before == nil {
            world.mark.jump(v)
            Haptics.bloom()
        }
        world.mark.target = v
        world.touch.target = 1
        mark = slot
        spot = slot
        let c = Calendar.current.dateComponents([.hour, .minute], from: night.time(of: slot))
        world.show(time: Double((c.hour ?? 0) * 60 + (c.minute ?? 0)))
        guard let before, before != slot, night.slots.indices.contains(before) else { return }
        // A new kind of sleep is a knock; between them the room itself is felt.
        if night.estimate.stages[before] != night.estimate.stages[slot] { Haptics.land() }
        else if before / 6 != slot / 6 { Haptics.room(night.slots[slot].map { ($0.level + Double($0.bursts) * 3) / 34 } ?? 0) }
    }

    private func letGo(_ night: ReadNight) {
        mark = nil
        World.shared.touch.target = 0
        showLength(night)
        Haptics.land()
    }

    /// Shows one moment long enough to read it, then lets go by itself. The next touch takes over at once.
    private func glimpse(_ night: ReadNight, at x: CGFloat, for seconds: Double = 6) {
        move(night, to: x)
        showing = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { letGo(night) }
        }
    }

    // MARK: What to try

    @ViewBuilder private func tips(_ insights: SleepInsights, _ reader: ScrollViewProxy) -> some View {
        let next = model.nextDisplayedAlarm(at: adjustNow(Date())).map { $0.alarm.hour * 60 + $0.alarm.minute }
        let tips = insights.tips(alarm: next, clock: { AlarmFace.clock(minutes: $0) })
        if !tips.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Try this tonight").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                ForEach(tips) { tip in
                    TipRow(tip: tip) { slot in
                        withAnimation(Pace.page) { reader.scrollTo("top", anchor: .top) }
                        guard let last = insights.last else { return }
                        // Six seconds to read it, counted from when the page has scrolled up.
                        glimpse(last, at: CGFloat(slot) / CGFloat(max(1, last.slots.count)), for: 6.8)
                    }
                }
            }
        }
    }

    // MARK: The details

    private func details(_ night: ReadNight, _ insights: SleepInsights) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("The details").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("In the mountains at the top, the higher the peak, the deeper the sleep. Slide along them to see any moment.")
                    .font(.subheadline).foregroundStyle(Ink.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            ForEach(SleepInk.order.reversed(), id: \.self) { stage in
                StageAmount(stage: stage, night: night, usual: insights.usual(stage))
            }
            HowSure(estimate: night.estimate)
        }
    }

    /// The last seven days, with a gap where no night was tracked. Nothing when there was none all week.
    @ViewBuilder private func week(_ insights: SleepInsights, _ reader: ScrollViewProxy) -> some View {
        let today = adjustNow(Date()), days = insights.week(endingOn: today)
        if days.contains(where: { $0.night != nil }) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Your week").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                WeekBars(days: days, chosen: desk.night?.id) { id in
                    Haptics.selection()
                    desk.chosen = id
                    // The night changes at the top: go there, so it is seen to.
                    withAnimation(Pace.page) { reader.scrollTo("top", anchor: .top) }
                }
                if let words = insights.weekWords(endingOn: today) {
                    Text(words).font(.subheadline).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Where a night stands that hasn't come home: being fetched, still running, or left on NOCTIS to be collected.
    @ViewBuilder private var status: some View {
        if sleep.isTracking && sleep.minimized {
            VStack(alignment: .leading, spacing: 10) {
                Text("NOCTIS is tracking your night.").font(.headline)
                if let error = sleep.syncError { Text(error).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                PillButton(title: "Return to sleep mode") { sleep.showNight() }
            }
        } else if sleep.fetchingReport {
            HStack(spacing: 12) {
                EyesLoader(width: 44, color: .white)
                Text("Getting your report from NOCTIS").font(.subheadline.weight(.medium))
            }
            .accessibilityElement(children: .combine)
        } else if sleep.leftNightStillRunning(model.remote) {
            VStack(alignment: .leading, spacing: 10) {
                Text("NOCTIS is still tracking the night you left.").font(.headline).fixedSize(horizontal: false, vertical: true)
                PillButton(title: "Return to sleep mode") { sleep.receiveBoardNight(model.remote, asked: true) }
            }
        } else if sleep.canGetLeftReport(model.remote) || sleep.reportError != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let error = sleep.reportError {
                    Text(error).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                // NOCTIS keeps the readings until the next night begins.
                if sleep.canGetLeftReport(model.remote) {
                    PillButton(title: "Get last night’s report") {
                        Haptics.selection()
                        sleep.getLeftReport(model.remote)
                    }
                }
            }
        }
    }

    private func backToNewest(_ newest: ReadNight) -> some View {
        SmallPill(title: newest.night.title(now: adjustNow(Date())) == "Last night" ? "Back to last night" : "Back to newest night", prominent: true) {
            Haptics.selection()
            desk.chosen = nil
        }
    }

    /// Delete and the like, up by the date.
    private func more(_ night: ReadNight) -> some View {
        HStack {
            Spacer()
            Menu {
                Button("Delete this night", role: .destructive) { delete(night.night) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More for this night")
        }
        .padding(.trailing, 12)
        .padding(.top, Design.y(220))
    }

    /// Apple Health beside the night once connected; before that, offered until it is put away.
    @ViewBuilder private func health(_ night: SleepNight) -> some View {
        switch model.externalSleepAccess {
        case .allowed, .requestedNoData:
            ExternalHealthCard(referenceNight: night)
        case .notAsked:
            if !healthPutAway { ExternalHealthCard(referenceNight: night, notNow: { healthPutAway = true }) }
        case .denied, .unavailable:
            EmptyView()
        }
    }

    private static func usualWords(_ left: Int) -> String? {
        left == 0 ? nil : "\(left) more \(left == 1 ? "night" : "nights") and NOCTIS can compare with your usual."
    }

    @ViewBuilder private func nightsCard(_ insights: SleepInsights) -> some View {
        if insights.nights.count > 1 {
            Button { desk.showsNights = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("All your nights").font(.headline)
                        Text("\(insights.nights.count) nights on this phone").font(.subheadline).foregroundStyle(Ink.secondary)
                    }
                    Spacer()
                    Image(systemName: "mountain.2.fill").font(.title2).foregroundStyle(.white)
                    Chevron()
                }
                .padding(20)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
            }
            .buttonStyle(PressStyle(scale: 0.98))
        }
    }

    // MARK: Before the first night

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            SampleBanner(inline: true)
            if desk.ready {
                ExampleRange().frame(height: 130)
            }
            Text(desk.ready ? "Your first mountains" : "Reading your nights").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            if desk.ready {
                status
                Text("Every night you track becomes a mountain range here. The deeper you sleep, the higher it stands, with a plain summary and one or two things to try.")
                    .font(.title3).foregroundStyle(.white.opacity(0.86))
                EmptyStart()
                HowSure(estimate: nil)
            } else {
                EyesLoader(width: 52, color: .white)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        // High enough that the button stands clear of the tab bar.
        .padding(.top, Design.y(160))
        .padding(.bottom, 32)
    }
}

/// What a tracked night will look like, faint and named as an example so it isn't taken for one.
private struct ExampleRange: View {
    var body: some View {
        Canvas { g, size in
            let peaks: [CGFloat] = [0.1, 0.45, 0.9, 0.7, 0.3, 0.75, 0.55, 0.25, 0.5, 0.35, 0.3, 0.1]
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for (i, p) in peaks.enumerated() {
                path.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(peaks.count - 1), y: size.height * (1 - p)))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            g.fill(path, with: .color(SleepInk.deep.opacity(0.35)))
            g.stroke(path, with: .color(.white.opacity(0.4)), lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) { Text("Example").font(.footnote.weight(.semibold)).foregroundStyle(.white) }
        .accessibilityHidden(true)
    }
}

private struct EmptyStart: View {
    @Environment(\.noctisActions) private var actions
    var body: some View { StageButton(title: "Go to Tonight") { actions.tab(.tonight) }.padding(.top, 6) }
}
