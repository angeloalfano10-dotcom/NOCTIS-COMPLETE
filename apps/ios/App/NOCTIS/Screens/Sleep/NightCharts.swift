import Charts
import SwiftUI
import NoctisCore

/// Room-sound observations across the night: disturbed bursts at the top, quiet room stretches in the middle,
/// and missing (`0xFF`) periods explicitly separated so missing samples never look like quiet sleep.
struct RoomSoundChart: View {
    let night: SleepNight
    var onNight = false
    var height: CGFloat = 176

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0

    private struct Run: Identifiable {
        let id: Int
        let state: RoomSampleState
        let start: Date
        let end: Date
    }

    private var runs: [Run] {
        night.roomRuns.enumerated().map {
            Run(id: $0.offset, state: $0.element.state, start: $0.element.start, end: $0.element.end)
        }
    }

    private static func rowName(_ state: RoomSampleState) -> String {
        switch state {
        case .disturbed: return "Louder"
        case .quiet: return "Quiet"
        case .missing: return "Missing"
        }
    }

    var body: some View {
        Chart(runs) { run in
            RectangleMark(
                xStart: .value("From", run.start),
                xEnd: .value("To", run.end),
                y: .value("Room", Self.rowName(run.state)),
                height: .ratio(run.state == .missing ? 0.36 : 0.72)
            )
            .foregroundStyle(SleepInk.room(run.state, onNight: onNight))
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
        .chartYScale(domain: ["Louder", "Quiet", "Missing"])
        .chartXScale(domain: night.start...max(night.end, night.start.addingTimeInterval(60)))
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(onNight ? Color.white.opacity(0.18) : Ink.separator)
            }
            AxisMarks(values: [night.start, night.end]) { value in
                AxisTick(length: 4).foregroundStyle(onNight ? Color.white.opacity(0.4) : Ink.tertiary)
                AxisValueLabel(anchor: value.index == 0 ? .topLeading : .topTrailing) {
                    if let at = value.as(Date.self) {
                        Text((value.index == 0 ? "Start " : "End ") + at.formatted(date: .omitted, time: .shortened))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(onNight ? Color.white.opacity(0.7) : Ink.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisValueLabel {
                    if let name = value.as(String.self) {
                        Text(name)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(onNight ? Color.white.opacity(0.7) : Ink.secondary)
                    }
                }
            }
        }
        .frame(height: height)
        .mask(alignment: .leading) {
            GeometryReader { geo in
                Rectangle().frame(width: geo.size.width * drawn)
            }
        }
        .onAppear {
            if reduceMotion { drawn = 1 } else { withAnimation(Pace.page.delay(0.12)) { drawn = 1 } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Room sound timeline")
        .accessibilityValue(Self.spoken(night))
    }

    static func spoken(_ night: SleepNight) -> String {
        let span = "Session \(night.start.formatted(date: .omitted, time: .shortened)) to \(night.end.formatted(date: .omitted, time: .shortened)). "
        guard night.observedSlotCount > 0 else { return span + "No room readings." }
        var parts = [
            "\(night.coveragePercent) percent coverage",
            "Room quiet for \(spokenDuration(night.observedQuietTime))",
            NightReport.soundPeriods(night.soundPeriodCount),
        ]
        if night.missingDuration > 0 {
            parts.append("missing readings \(spokenDuration(night.missingDuration))")
        }
        return span + parts.joined(separator: ", ") + "."
    }
}

/// Compact horizontal strip of `.quiet`, `.disturbed`, and `.missing` intervals across a night.
struct RoomActivityStrip: View {
    let night: SleepNight
    var onNight = false

    var body: some View {
        Canvas { context, size in
            let total = max(1, night.inBed)
            for run in night.roomRuns {
                let x = CGFloat(run.start.timeIntervalSince(night.start) / total) * size.width
                let w = max(1, CGFloat(run.end.timeIntervalSince(run.start) / total) * size.width)
                let heightRatio: CGFloat
                switch run.state {
                case .disturbed: heightRatio = 0.92
                case .quiet: heightRatio = 0.54
                case .missing: heightRatio = 0.16
                }
                let h = size.height * heightRatio
                let rect = CGRect(x: x, y: size.height - h, width: w, height: h)
                let color = SleepInk.room(run.state, onNight: onNight)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// "1 hour 40 minutes": a duration in words, for VoiceOver, which reads "h" and "min" as letters.
func spokenDuration(_ seconds: TimeInterval) -> String {
    let whole = Int(max(0, seconds).rounded())
    let total = whole / 60, remainder = whole % 60
    let h = total / 60, m = total % 60
    var parts: [String] = []
    if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
    if m > 0 || (h == 0 && remainder == 0) { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
    if remainder > 0 { parts.append(remainder == 1 ? "1 second" : "\(remainder) seconds") }
    return parts.joined(separator: " ")
}

/// Seven nights side by side: one bar per valid day, keeping missing nights empty so they never inflate averages.
struct WeekChart: View {
    let days: [WeeklyDayEntry]

    private struct Bar: Identifiable {
        let id: Date
        let hours: Double
        let label: String
    }

    private var bars: [Bar] {
        days.map { entry in
            if let night = entry.night, night.isValidForReview {
                let hours = night.observedQuietTime / 3600
                return Bar(id: entry.date, hours: hours, label: Self.short(hours))
            }
            return Bar(id: entry.date, hours: 0, label: "")
        }
    }

    /// "7.2 h": short enough to sit over a narrow bar.
    static func short(_ hours: Double) -> String {
        String(format: "%.1f h", (hours * 10).rounded() / 10)
    }

    var body: some View {
        let firstDay = days.first?.date ?? Date()
        let lastDay = days.last?.date ?? Date()
        let endDomain = Calendar.current.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        Chart(bars) { bar in
            BarMark(x: .value("Night", bar.id, unit: .day), y: .value("Observed quiet hours", bar.hours), width: .ratio(0.6))
                .foregroundStyle(SleepInk.light.gradient)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .annotation(position: .top, spacing: 4) {
                    Text(bar.label)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Ink.secondary)
                }
        }
        .chartXScale(domain: firstDay...endDomain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                    .foregroundStyle(Ink.secondary)
            }
        }
        .chartYAxis(.hidden)
        .chartYScale(domain: 0.0...max(11.0, (bars.map(\.hours).max() ?? 0) + 1))
        .chartLegend(.hidden)
        .frame(height: 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Observed quiet time, the last seven nights")
        .accessibilityValue(spokenWeek)
    }

    private var spokenWeek: String {
        let items = days.compactMap { entry -> String? in
            guard let night = entry.night, night.isValidForReview else { return nil }
            return entry.date.formatted(.dateTime.weekday(.wide)) + ", " + spokenDuration(night.observedQuietTime)
        }
        return items.isEmpty ? "No valid tracked nights this week." : items.joined(separator: ". ")
    }
}
