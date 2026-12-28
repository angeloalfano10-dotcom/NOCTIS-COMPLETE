import SwiftUI
import NoctisCore

/// The night as one strip of colour, bed on the left and morning on the right, with the times under it.
struct NightBar: View {
    let night: ReadNight
    let mark: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: CGFloat = 0

    var body: some View {
        Canvas { g, size in
            let n = max(1, night.slots.count), bar = CGRect(x: 0, y: 6, width: size.width, height: 40)
            var strip = g
            strip.clip(to: Path(roundedRect: bar, cornerRadius: 12, style: .continuous))
            strip.fill(Path(bar), with: .color(.white.opacity(0.08)))
            for run in night.estimate.runs {
                guard night.estimate.isReadable, let stage = run.stage else { continue }
                let a = CGFloat(run.slots.lowerBound) / CGFloat(n), b = CGFloat(run.slots.upperBound) / CGFloat(n)
                strip.fill(Path(CGRect(x: a * size.width, y: bar.minY, width: max(1.5, (b - a) * size.width + 0.5), height: bar.height)),
                           with: .color(SleepInk.color(stage)))
            }
            if let mark {
                let x = min(size.width - 2, max(2, (CGFloat(mark) + 0.5) / CGFloat(n) * size.width))
                g.fill(Path(roundedRect: CGRect(x: x - 3.5, y: 0, width: 7, height: 52), cornerRadius: 3.5), with: .color(.black))
                g.fill(Path(roundedRect: CGRect(x: x - 1.5, y: 1, width: 3, height: 50), cornerRadius: 1.5), with: .color(.white))
            }
            for hour in hours {
                let x = CGFloat(hour.timeIntervalSince(night.night.start) / SleepEpoch.seconds) / CGFloat(n) * size.width
                let text = g.resolve(Text(hour.formatted(.dateTime.hour())).font(.caption).foregroundStyle(Ink.secondary))
                g.draw(text, at: CGPoint(x: x, y: 64))
            }
        }
        .mask(alignment: .leading) { Rectangle().scaleEffect(x: shown, anchor: .leading) }
        .onAppear { withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.1)) { shown = 1 } }
        .onChange(of: night.id) { _, _ in
            shown = 0
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8)) { shown = 1 }
        }
    }

    /// Every second full hour, away from the edges.
    private var hours: [Date] {
        let calendar = Calendar.current, start = night.night.start, end = night.night.end
        guard var hour = calendar.nextDate(after: start, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return [] }
        let step: TimeInterval = end.timeIntervalSince(start) > 5 * 3600 ? 7200 : 3600
        var out: [Date] = []
        while hour < end {
            if hour.timeIntervalSince(start) > 1500, end.timeIntervalSince(hour) > 1500 { out.append(hour) }
            hour += step
        }
        return out
    }
}

/// Which colour is which.
struct StageKeys: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { keys }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 8) { keys }
        }
        .accessibilityHidden(true)
    }

    private var keys: some View {
        ForEach(SleepInk.order, id: \.self) { stage in
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(SleepInk.color(stage)).frame(width: 10, height: 10)
                Text(stage == .awake ? "Awake" : stage == .rem ? "REM" : stage == .light ? "Light" : "Deep")
                    .font(.footnote.weight(.medium)).foregroundStyle(Ink.secondary)
            }
        }
    }
}

/// The four numbers that matter, each against this person's own usual.
struct Glance: View {
    let rows: [NightReading.Row]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if i > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.subheadline).foregroundStyle(Ink.secondary)
                        Text(row.value).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                    }
                    Spacer(minLength: 12)
                    if let verdict = row.verdict {
                        Text(verdict).font(.subheadline.weight(.medium)).foregroundStyle(tone(row.mark)).contentTransition(.opacity)
                    }
                }
                .padding(.horizontal, Metric.rowPadding)
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
            }
        }
        .foregroundStyle(.white)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
    }

    private func tone(_ mark: NightReading.Mark) -> Color {
        switch mark {
        case .good: return Color(hex: 0x5FD68B)
        case .low: return Color(hex: 0xFFB064)
        case .usual: return Ink.secondary
        }
    }
}

/// One thing to try, why, and the button that does it.
struct TipRow: View {
    let tip: SleepTip
    let show: (Int) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.preview) private var preview
    @State private var reminder = BedtimeReminder.shared
    @State private var ticks = 0
    @State private var asking = false
    @State private var changing = false
    @State private var failed: String?

    private var symbol: String {
        switch tip.id {
        case "bed": return "bed.double.fill"
        case "wake": return "alarm.fill"
        case "quiet": return "speaker.slash.fill"
        default: return "moon.zzz.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Ink.accent)
                .symbolEffect(.bounce, value: ticks)
                .frame(width: 28, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(tip.title).font(.headline)
                Text(tip.why).font(.subheadline).foregroundStyle(Ink.secondary)
                action
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
    }

    @ViewBuilder private var action: some View {
        switch tip.action {
        case .remind(let bedtime):
            // The tip moves with the nights: a reminder for another bedtime can be brought along.
            let same = reminder.minute == bedtime
            let at = AlarmFace.clock(minutes: bedtime - BedtimeReminder.lead)
            if let minute = reminder.minute {
                Text("Reminder on, every evening at \(AlarmFace.clock(minutes: minute - BedtimeReminder.lead)).")
                    .font(.subheadline).foregroundStyle(.white)
            }
            HStack(spacing: 10) {
                if !same {
                    SmallPill(title: reminder.on ? "Move to \(at)" : "Remind me at \(at)", prominent: true) { remind(true, bedtime) }
                }
                if reminder.on {
                    SmallPill(title: "Turn off") { remind(false, bedtime) }
                }
            }
            .padding(.top, 6)
            .task(id: preview.isOn) { if !preview.isOn { await reminder.refresh() } }
            // What the preview pretended ends with it.
            .onDisappear { if preview.isOn { Task { await reminder.refresh() } } }
            if !reminder.allowed {
                Button("Allow notifications in Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
        case .alarm(let minutes):
            alarmAction(minutes)
        case .show(let slot):
            SmallPill(title: "Show me", prominent: true) { ticks += 1; show(slot) }.padding(.top, 6)
        case nil:
            EmptyView()
        }
    }

    private func remind(_ wanted: Bool, _ bedtime: Int) {
        Task {
            await reminder.set(wanted, bedtime: bedtime, pretend: preview.isOn)
            ticks += 1
            if reminder.on || reminder.allowed { Haptics.success() } else { Haptics.warning() }
        }
    }

    /// Moves the alarm that rings next, after saying which one and on which days. Never a second alarm beside it.
    @ViewBuilder private func alarmAction(_ minutes: Int) -> some View {
        let now = adjustNow(Date())
        if let alarm = model.nextDisplayedAlarm(at: now)?.alarm {
            let from = AlarmFace.clock(minutes: alarm.hour * 60 + alarm.minute), to = AlarmFace.clock(minutes: minutes)
            let days = AlarmFace.days(alarm, now: now)
            let reachable = model.alarms != nil && model.reach == .online && model.remote?.boardOffline != true
            Text("This changes your \(from) alarm (\(days)).").font(.subheadline).foregroundStyle(.white)
            SmallPill(title: "Change my alarm", prominent: true, busy: changing) { asking = true }
                .disabled(!reachable || changing)
                .padding(.top, 6)
                .confirmationDialog("Change your alarm from \(from) to \(to)?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Change alarm") { change(alarm, to: minutes) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("It rings: \(days). The new time is for all of those.")
                }
            if !reachable {
                Text("NOCTIS isn’t answering, so the alarm can’t be changed yet.").font(.subheadline).foregroundStyle(.white)
            } else if let failed {
                Text(failed).font(.subheadline).foregroundStyle(.white)
            }
        } else {
            SmallPill(title: "Set an alarm", prominent: true) { ticks += 1; actions.newAlarm(minutes / 60, minutes % 60) }.padding(.top, 6)
        }
    }

    private func change(_ old: DeviceAlarm, to minutes: Int) {
        guard !changing else { return }
        changing = true
        failed = nil
        let now = adjustNow(Date())
        var alarm = old
        alarm.hour = minutes / 60
        alarm.minute = minutes % 60
        alarm = alarm.movedOn(after: now)
        // A skip that NOCTIS couldn't keep at the new time is left out.
        if alarm.omit != nil, !(alarm.isSkipped(after: now) && alarm.canSkip(among: model.alarms ?? [], after: now)) {
            alarm.omit = nil
        }
        Task {
            switch await AlarmCoordinator.commit(.save(alarm), on: model) {
            case .saved: ticks += 1
            case .conflict(_, _, let message), .failed(let message, _): failed = message
            }
            changing = false
        }
    }
}

/// How long one kind of sleep lasted, what it does, and what is usual.
struct StageAmount: View {
    let stage: SleepStage
    let night: ReadNight
    let usual: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        let minutes = night.estimate.minutes(stage), all = max(1, night.estimate.minutes.values.reduce(0, +))
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(stage.chartName).font(.headline)
                Spacer()
                Text(sleepDuration(minutes * 60)).font(.headline).monospacedDigit().contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(SleepInk.color(stage))
                        .frame(width: max(8, geo.size.width * (grown ? minutes / all : 0)))
                    if let usual {
                        Capsule().fill(.white).frame(width: 2.5, height: 14)
                            .offset(x: geo.size.width * min(0.99, usual / all))
                    }
                }
            }
            .frame(height: 8)
            .animation(reduceMotion ? nil : .spring(duration: 0.9, bounce: 0.16), value: grown)
            .animation(reduceMotion ? nil : Pace.settle, value: minutes)
            Text(stage.about + (usual.map { " Your usual (white mark): \(Self.unbroken(sleepDuration($0.rounded() * 60)))." } ?? ""))
                .font(.subheadline).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .onScrollVisibilityCompat { if $0 { grown = true } }
        .accessibilityElement(children: .combine)
    }

    /// "3 h 15 min" never splits across two lines.
    private static func unbroken(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{00a0}") }
}

/// What the estimate stands on, said plainly.
struct HowSure: View {
    let estimate: SleepStages.Estimate?
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.selection()
                withAnimation(reduceMotion ? Pace.state : Pace.settle) { open.toggle() }
            } label: {
                HStack {
                    Text(estimate == nil ? "How it works" : "About this estimate").font(.headline)
                    Spacer()
                    if let estimate { Text(estimate.confidence.title).font(.subheadline).foregroundStyle(Ink.secondary) }
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Ink.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98, haptic: false))
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                Text(words).font(.subheadline).foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
    }

    private var words: String {
        let lead = estimate.map { $0.confidence == .low ? $0.reason + " " : "" } ?? ""
        return lead + "NOCTIS estimates your sleep from how quiet and still the room was. It doesn’t measure breathing, and it isn’t a medical device. For this it keeps numbers, not audio."
    }
}

/// The last seven days as columns of colour, with a gap for a day without a night. Tap one to open it.
struct WeekBars: View {
    let days: [SleepDay]
    let chosen: UUID?
    let choose: (UUID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    /// The longest a column stands, in points, and the minutes that fill it.
    private static let tall: CGFloat = 142
    private var full: Double {
        max(510, days.compactMap { day in day.night.map { minutes($0) } }.max() ?? 0)
    }

    private func minutes(_ night: ReadNight) -> Double {
        night.estimate.isReadable ? night.estimate.asleep : night.night.inBed / 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                    if let night = day.night {
                        Button { choose(night.id) } label: { column(day, i) }
                            .buttonStyle(PressStyle(scale: 0.94, haptic: false))
                            .accessibilityLabel("\(day.day.formatted(.dateTime.weekday(.wide))), \(spoken(night))")
                            .accessibilityAddTraits(night.id == chosen ? .isSelected : [])
                    } else {
                        column(day, i)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(day.day.formatted(.dateTime.weekday(.wide))), no night tracked")
                    }
                }
            }
            .frame(maxWidth: .infinity)
            Text("The line marks 8 hours. Tap a night to see it.").font(.footnote).foregroundStyle(Ink.secondary)
        }
        .onScrollVisibilityCompat { if $0 { grown = true } }
    }

    /// "7h 20m": short enough to stand over a column.
    private func short(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    private func spoken(_ night: ReadNight) -> String {
        night.estimate.isReadable ? "about \(sleepDuration(night.estimate.asleep * 60)) asleep"
            : "\(sleepDuration(night.night.inBed)) in bed, not enough to read"
    }

    private func column(_ day: SleepDay, _ i: Int) -> some View {
        let on = day.night != nil && day.night?.id == chosen
        let scale = Self.tall / CGFloat(full)
        return VStack(spacing: 8) {
            Text(day.night.map { short(minutes($0)) } ?? " ")
                .font(.caption2.weight(on ? .bold : .medium)).monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            ZStack(alignment: .bottom) {
                // The 8 hour line, joined up across the gaps between columns.
                Rectangle().fill(.white.opacity(0.3)).frame(height: 1)
                    .padding(.horizontal, -5)
                    .offset(y: -480 * scale)
                VStack(spacing: 1.5) {
                    if let night = day.night, night.estimate.isReadable {
                        // Only sleep, so the column is as tall as the number over it says.
                        ForEach(SleepInk.order.filter { $0 != .awake }, id: \.self) { stage in
                            Rectangle().fill(SleepInk.color(stage))
                                .frame(height: grown ? CGFloat(night.estimate.minutes(stage)) * scale : 0)
                        }
                    } else if let night = day.night {
                        // Only the time in bed is known.
                        Rectangle().fill(.white.opacity(0.28))
                            .frame(height: grown ? CGFloat(night.night.inBed / 60) * scale : 0)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(on ? 1 : 0.55)
                .animation(reduceMotion ? nil : .spring(duration: 0.8, bounce: 0.2).delay(Double(i) * 0.06), value: grown)
                if day.night == nil {
                    // A day that wasn't tracked: a dashed stub, so it doesn't read as no sleep.
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: 16)
                }
            }
            .frame(height: Self.tall + 8, alignment: .bottom)
            Text(day.day.formatted(.dateTime.weekday(.narrow)))
                .font(.footnote.weight(on ? .bold : .regular))
                .foregroundStyle(on ? .white : Ink.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .bottom)
        .contentShape(Rectangle())
        .animation(Pace.state, value: on)
    }
}

private struct SeenOnScreen: ViewModifier {
    let changed: (Bool) -> Void
    @State private var seen = false

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < Design.screen.height - 90 } action: { now in
            guard now != seen else { return }
            seen = now
            changed(now)
        }
    }
}

extension View {
    /// Told when it comes up into view, so things grow in front of you rather than before you get there.
    func onScrollVisibilityCompat(_ changed: @escaping (Bool) -> Void) -> some View { modifier(SeenOnScreen(changed: changed)) }
}

extension SleepNight {
    /// "Last night", "Friday night", "Monday 7 December".
    func title(now: Date, calendar: Calendar = .current) -> String {
        let morning = wakeDay(calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: morning, to: today).day ?? 0
        let evening = calendar.date(byAdding: .day, value: -1, to: morning) ?? morning
        if days <= 0 { return "Last night" }
        if days < 7 { return evening.formatted(.dateTime.weekday(.wide)) + " night" }
        return evening.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
