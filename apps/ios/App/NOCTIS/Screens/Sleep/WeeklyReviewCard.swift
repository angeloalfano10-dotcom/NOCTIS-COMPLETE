import SwiftUI
import NoctisCore

/// Seven-day room-sound review grouped by local wake date, keeping missing nights out of averages
/// and flagging comparison limits when either week has fewer than three valid nights.
struct WeeklyReviewCard: View {
    let review: WeeklySleepReview

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 16) {
                header
                WeekChart(days: review.days)
                DisclosureGroup("Weekly details") {
                    VStack(alignment: .leading, spacing: 14) {
                        facts
                        Hairline()
                        comparisonRow
                        Hairline()
                        suggestionRow
                        Text("By local end date. A session needs 30 minutes of readings and 80% coverage to count. If several qualify, the one with the most measured time counts.")
                            .noctis(.footnote, .tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 12)
                }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let average = review.averageEstimatedDuration {
                Text(Self.padded(average) + " quiet average")
                    .noctis(.big, .primary, tabular: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Average observed quiet time \(spokenDuration(average))")
            } else {
                Text("No qualifying nights this week")
                    .noctis(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(review.validNightsCount) valid \(review.validNightsCount == 1 ? "night" : "nights") of 7, \(review.missingNightsCount) not counted")
                .noctis(.small, .secondary, tabular: true)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var facts: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Start consistency")
                    .noctis(.footnote, .secondary)
                Text(review.bedtimeConsistencyMinutes.map { "\($0) min spread" } ?? "Need 2+ nights")
                    .noctis(.label, .primary, tabular: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text("Louder periods")
                    .noctis(.footnote, .secondary)
                Text(review.validNightsCount == 0 ? "No data" : "\(review.totalSoundPeriods) total")
                    .noctis(.label, .primary, tabular: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var comparisonRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Compared with last week")
                .noctis(.footnote, .secondary)
            switch review.comparison {
            case .compared(let deltaSeconds, let previousAverage, let previousNights):
                Text(Self.deltaHeadline(deltaSeconds))
                    .noctis(.label, .primary, tabular: true)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Preceding week averaged \(Self.padded(previousAverage)) across \(previousNights) valid nights.")
                    .noctis(.small, .secondary, tabular: true)
                    .fixedSize(horizontal: false, vertical: true)
            case .limitedData(let reason):
                Text("Limited data for comparison")
                    .noctis(.label, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reason)
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var suggestionRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Glyph(name: .info, size: 17, color: Ink.secondary)
                .frame(width: 20)
            Text(review.neutralSuggestion)
                .noctis(.small, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func padded(_ seconds: TimeInterval) -> String {
        let total = Int((max(0, seconds) / 60).rounded())
        let h = total / 60, m = total % 60
        return h == 0 ? "\(m) min" : String(format: "%d h %02d min", h, m)
    }

    static func deltaHeadline(_ deltaSeconds: TimeInterval) -> String {
        let mins = Int((deltaSeconds / 60).rounded())
        if abs(mins) < 5 {
            return "Within 5 min of last week’s average"
        }
        let mag = sleepDuration(abs(deltaSeconds))
        return mins > 0 ? "\(mag) more quiet time than last week" : "\(mag) less quiet time than last week"
    }
}
