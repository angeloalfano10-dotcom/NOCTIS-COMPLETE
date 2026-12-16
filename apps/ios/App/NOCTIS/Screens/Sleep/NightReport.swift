import Charts
import SwiftUI
import NoctisCore

/// One night, framed honestly from room-level samples: observed quiet time, disturbances, and any missing periods.
struct NightReport: View {
    let night: SleepNight

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            LabeledSection("Room activity") { NightSummary(night: night) }
            if night.totalSlotCount > 0 {
                LabeledSection("Room sound through the night") {
                    Tile {
                        VStack(alignment: .leading, spacing: 14) {
                            RoomSoundChart(night: night)
                            Text(Self.breakdown(night))
                                .noctis(.small, .secondary, tabular: true)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            LabeledSection("What did NOCTIS hear?") { sounds }
        }
    }

    /// Plain one-line summary beneath the room timeline. Missing intervals are never grouped into quiet time.
    static func breakdown(_ night: SleepNight) -> String {
        guard night.observedSlotCount > 0 else { return "No room readings for this session." }
        var parts = ["\(night.coveragePercent)% coverage", "\(roomTime(night.observedDuration)) with readings"]
        if night.missingDuration > 0 { parts.append("\(roomTime(night.missingDuration)) missing") }
        return parts.joined(separator: " · ")
    }

    static func soundPeriods(_ count: Int) -> String {
        switch count {
        case 0: return "No louder periods detected"
        case 1: return "1 louder period"
        default: return "\(count) louder periods"
        }
    }

    private var sounds: some View {
        let heard = SleepSound.allCases.map { ($0, night.minutes(of: $0)) }.filter { $0.1 > 0 }
        return Tile(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                RoomActivity(night: night).padding(18)
                if !heard.isEmpty {
                    Hairline().padding(.leading, Metric.rowPadding)
                    Text("Legacy sound labels")
                        .noctis(.footnote, .secondary)
                        .padding(.horizontal, Metric.rowPadding)
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                    ForEach(Array(heard.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                        Text(Self.sentence(item.0, minutes: item.1))
                            .noctis(.label)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, Metric.rowPadding)
                    }
                }
            }
        }
    }

    /// Legacy formatted tag description so older imported reports remain readable.
    static func sentence(_ sound: SleepSound, minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 || h == 0 { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
        return "\(sound.title) for " + parts.joined(separator: " ")
    }
}

/// Do not round a half-minute to a full minute when displaying gaps or brief readings.
func roomTime(_ seconds: TimeInterval) -> String {
    let whole = Int(max(0, seconds).rounded())
    let remainder = whole % 60
    if remainder == 0 { return sleepDuration(Double(whole)) }
    if whole < 60 { return "\(whole) s" }
    return "\(sleepDuration(Double(whole - remainder))) \(remainder) s"
}

struct NightSummary: View {
    let night: SleepNight
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoomActivityStrip(night: night)
                .frame(height: 44)
                .mask(alignment: .leading) {
                    Rectangle().scaleEffect(x: appeared || reduced ? 1 : 0, anchor: .leading)
                }
                .animation(reduced ? nil : .smooth(duration: 0.8), value: appeared)
                .onAppear { appeared = true }
                .accessibilityHidden(true)
            Group {
                if night.hasObservedData {
                    Text("\(roomTime(night.observedQuietTime)) quiet")
                        .noctis(.big, .primary, tabular: true)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Room quiet for \(spokenDuration(night.observedQuietTime))")
                    Text("Longest quiet stretch: \(roomTime(night.longestQuietStretch))")
                        .noctis(.label, .primary, tabular: true)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Quiet means the room stayed near its background level. It doesn’t mean you were asleep.")
                        .noctis(.footnote, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !night.isValidForReview {
                        Text("Not included in weekly averages: fewer than 30 minutes of readings or under 80% coverage.")
                            .noctis(.small, .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(night.observedSlotCount == 0 ? "No room readings" : "Limited readings")
                        .noctis(.headline)
                    Text(night.observedSlotCount == 0
                         ? "No usable intervals came through. Gaps never count as quiet."
                         : "Only \(roomTime(night.observedDuration)) of readings. At least 10 minutes are needed for a summary.")
                        .noctis(.footnote, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(inBedLine).noctis(.small, .secondary, tabular: true).fixedSize(horizontal: false, vertical: true)
                if let wake = night.lightWake, wake >= night.start, wake <= night.end {
                    Label {
                        Text("Alarm triggered at \(wake.formatted(date: .omitted, time: .shortened)).")
                            .noctis(.small, .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "alarm.fill").foregroundStyle(Ink.accent)
                    }
                }
            }
        }
    }

    private var inBedLine: String {
        let from = night.start.formatted(date: .omitted, time: .shortened)
        let to = night.end.formatted(date: .omitted, time: .shortened)
        return "Session \(from) to \(to), \(roomTime(night.inBed))"
    }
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

/// Room-level amplitude and disturbance bursts, leaving explicit gaps for missing (`0xFF`) readings.
private struct RoomActivity: View {
    let night: SleepNight

    var body: some View {
        let readings = night.roomReadings
        let missing = night.missingPeriods
        VStack(alignment: .leading, spacing: 12) {
            if !readings.isEmpty {
                Text(NightReport.soundPeriods(night.soundPeriodCount)).noctis(.headline)
                Chart(readings, id: \.start) { slice in
                    RectangleMark(
                        xStart: .value("Start", slice.start),
                        xEnd: .value("End", min(night.end, slice.start.addingTimeInterval(SleepEpoch.seconds))),
                        yStart: .value("Floor", 0.0),
                        yEnd: .value("Room level", max(0.7, slice.level))
                    )
                    .foregroundStyle(slice.isQuietRoomSample ? SleepInk.room(.quiet) : SleepInk.room(.disturbed))
                }
                .chartXScale(domain: night.start...max(night.end, night.start.addingTimeInterval(SleepEpoch.seconds)))
                .chartYAxis(.hidden)
                .frame(height: 90)
                .accessibilityHidden(true)
                Text("Amber marks a louder reading or a burst. Adjacent amber intervals count as one period, not a wake-up. Gaps break a period.")
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No sound data to compare.").noctis(.small, .secondary)
            }
            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(roomTime(night.missingDuration)) without readings:")
                        .noctis(.small, .secondary, tabular: true)
                    ForEach(Array(missing.prefix(4).enumerated()), id: \.offset) { _, span in
                        let from = span.start.formatted(date: .omitted, time: .shortened)
                        let to = span.end.formatted(date: .omitted, time: .shortened)
                        Text("Missing \(from) to \(to) (\(roomTime(span.end.timeIntervalSince(span.start))))")
                            .noctis(.footnote, .tertiary, tabular: true)
                    }
                    if missing.count > 4 {
                        Text("\(missing.count - 4) more missing intervals")
                            .noctis(.footnote, .tertiary)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
