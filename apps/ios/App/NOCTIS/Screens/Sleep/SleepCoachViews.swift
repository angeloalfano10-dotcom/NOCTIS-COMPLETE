import SwiftUI
import NoctisCore

// The pieces the Sleep tab and the morning share: last night at a glance, its numbers against your usual, how you felt,
// what to try tonight, and what the nights show. Every sentence comes from SleepCoach, which only says what the numbers say.

/// How each morning felt, kept on this phone by night.
@MainActor @Observable
final class Feelings {
    static let shared = Feelings()
    private static let key = "noctis.feelings"
    private(set) var byNight: [UUID: MorningFeeling] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: Int].self, from: data) {
            byNight = Dictionary(uniqueKeysWithValues: saved.compactMap { k, v in
                guard let id = UUID(uuidString: k), let f = MorningFeeling(rawValue: v) else { return nil }
                return (id, f)
            })
        }
    }

    func set(_ feeling: MorningFeeling, for night: UUID) {
        byNight[night] = feeling
        let raw = Dictionary(uniqueKeysWithValues: byNight.map { ($0.key.uuidString, $0.value.rawValue) })
        UserDefaults.standard.set(try? JSONEncoder().encode(raw), forKey: Self.key)
    }
}

/// Text on the dark cards: never the grey that gets lost.
enum CoachInk {
    static let soft = Color.white.opacity(0.8)
    static let better = Color(hex: 0x8FE3B0)
    static let worse = Brand.amber
    static let iconWell = Color.white.opacity(0.08)
}

// MARK: - Last night

/// Last night at a glance: a verdict with some personality, the big number, the night as a landscape to touch, the goal.
/// `boxed` puts it on a card, for a page whose sky may be bright.
struct LastNightHero: View {
    let night: SleepNight
    let nights: [SleepNight]
    var eyebrow: String?
    var boxed = true

    var body: some View {
        if boxed {
            Tile { story }
        } else {
            story.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var story: some View {
        VStack(alignment: .leading, spacing: 18) {
            words
            if night.totalSlotCount > 0 { scape }
            if night.inBed > 0 { GoalBar(inBed: night.inBed, goal: SleepGoal.shared.seconds) }
        }
    }

    private var words: some View {
        let verdict = SleepCoach.verdict(for: night, among: nights)
        return VStack(alignment: .leading, spacing: 6) {
            if let eyebrow {
                Text(eyebrow).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.dawn)
            }
            Text(verdict.title).noctis(.hero, .night).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if night.inBed > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    RollingNumber(value: night.inBed) { sleepDuration($0) }
                        .font(.sora(56, .light, relativeTo: .largeTitle))
                        .foregroundStyle(.white)
                    Text("in bed").noctis(.headline, .custom(Brand.dawn))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            }
            Text(verdict.line).noctis(.body, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var scape: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightScape(night: night)
            HStack {
                TimeMark(symbol: "bed.double.fill", title: "In bed", time: night.start)
                Spacer()
                if let settled = night.fellAsleep {
                    TimeMark(symbol: "moon.fill", title: "Settled", time: settled)
                    Spacer()
                }
                TimeMark(symbol: "alarm.fill", title: "Up", time: night.end)
            }
            Text(night.missingSlotCount > 0
                 ? "Higher and amber means a louder room. Low and blue means calm. Hatched means no reading."
                 : "Higher and amber means a louder room. Low and blue means calm.")
                .font(.footnote).foregroundStyle(CoachInk.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Time in bed against the goal: a bar that fills, and a plain sentence under it.
struct GoalBar: View {
    let inBed: TimeInterval
    let goal: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private var met: Bool { SleepStreak.meets(inBed, goal: goal) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(LinearGradient(colors: met ? [Brand.dawn, Brand.amber] : [Brand.amber.opacity(0.7), Brand.amber],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * (shown ? min(1, inBed / max(goal, 1)) : 0))
                }
            }
            .frame(height: 8)
            .whenFirstSeen { withAnimation(reduceMotion ? nil : .easeOut(duration: 1.1).delay(0.3)) { shown = true } }
            Label(met ? "Goal reached: \(sleepDuration(goal)) or more"
                  : "\(sleepDuration(goal - inBed)) short of your \(sleepDuration(goal)) goal",
                  systemImage: met ? "checkmark.circle.fill" : "target")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(met ? CoachInk.better : Brand.dawn)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TimeMark: View {
    let symbol: String
    let title: String
    let time: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(CoachInk.soft)
                .labelStyle(.titleAndIcon)
            Text(time.formatted(date: .omitted, time: .shortened)).noctis(.label, .night, tabular: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Last night's numbers as plain sentences, each with a bar against your usual, so nobody has to read a table.
struct FigureGrid: View {
    /// Time in bed is the big number above. The list keeps only what the person can do something about: how long they
    /// took to fall asleep (screens, caffeine, a calmer last hour) and how loud the room got (windows, earplugs, a fan).
    /// How still they lay is nobody's fault, so it isn't scored.
    private let figures: [SleepFigure]
    init(figures: [SleepFigure]) { self.figures = figures.filter { $0.kind == .settle || $0.kind == .restless } }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(figures.enumerated()), id: \.element.id) { index, figure in
                    if index > 0 { Hairline().padding(.leading, 62) }
                    PlainFigure(figure: figure, shown: shown)
                        .opacity(shown ? 1 : 0)
                        .offset(y: shown ? 0 : 6)
                        .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.25).delay(0.12 * Double(index)), value: shown)
                }
            }
        }
        .whenFirstSeen { shown = true }
    }
}

/// One figure: what it means in words, the number in bold, how it compares, and a bar for last night against the usual.
private struct PlainFigure: View {
    let figure: SleepFigure
    let shown: Bool

    private var symbol: String {
        switch figure.kind {
        case .quiet: return "moon.zzz.fill"
        case .settle: return "wind"
        case .stretch: return "waveform.path.ecg"
        case .restless: return "speaker.wave.2.fill"
        case .inBed: return "bed.double.fill"
        }
    }

    /// The sentence, with the number in it, bold and white.
    private var sentence: Text {
        func bold(_ text: String) -> Text { Text(text).bold().foregroundStyle(.white) }
        switch figure.kind {
        case .quiet: return Text("The room was calm for \(bold(figure.value))")
        case .settle: return Text("You settled down in about \(bold(figure.value))")
        case .stretch: return Text("Your longest calm stretch was \(bold(figure.value))")
        case .restless:
            let n = Int(figure.amount.rounded())
            return n == 0 ? Text("The room \(bold("never got noisy"))")
                : Text("The room got noisy \(bold(n == 1 ? "once" : "\(n) times"))")
        case .inBed: return Text("You were in bed for \(bold(figure.value))")
        }
    }

    /// What the person can do about it, when there is something to do.
    private var advice: String? {
        switch figure.kind {
        case .settle where figure.amount > 20 * 60:
            return "Ten to twenty minutes is normal. Screens away half an hour before bed brings it down."
        case .restless where figure.amount >= 6:
            return "Noise from outside or the hallway? A closed window, earplugs or a fan for steady sound help."
        default: return nil
        }
    }

    /// A figure of this kind as the end of its bar says it.
    private func written(_ amount: Double) -> String {
        guard figure.kind == .restless else { return sleepDuration(amount) }
        let n = Int(amount.rounded())
        return n == 1 ? "once" : "\(n) times"
    }

    /// Good or not, said plainly.
    private var meaning: String? {
        switch figure.trend {
        case .better: return "Better than usual"
        case .worse: return "Not as good as usual"
        case .same: return "About your usual"
        case .none: return nil
        }
    }

    private var trendColor: Color {
        switch figure.trend {
        case .better: return CoachInk.better
        case .worse: return CoachInk.worse
        case .same, .none: return CoachInk.soft
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Brand.dawn)
                .frame(width: 32, height: 32)
                .background(CoachInk.iconWell, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                sentence
                    .font(.body)
                    .foregroundStyle(CoachInk.soft)
                    .fixedSize(horizontal: false, vertical: true)
                if let usual = figure.usual, usual > 0 || figure.amount > 0 {
                    CompareBars(tonight: figure.amount, usual: usual, color: trendColor, shown: shown) { written($0) }
                    HStack(spacing: 4) {
                        Text(meaning ?? "").fontWeight(.semibold).foregroundStyle(trendColor)
                        if let comparison = figure.comparison, figure.trend != .same {
                            Text("· " + comparison.lowercased()).foregroundStyle(CoachInk.soft)
                        }
                    }
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("After 3 nights NOCTIS compares this with your usual.")
                        .font(.footnote).foregroundStyle(CoachInk.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let advice {
                    Label(advice, systemImage: "lightbulb.fill")
                        .font(.footnote)
                        .foregroundStyle(Brand.dawn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metric.rowPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Two short bars: last night (coloured by whether it was better or worse) and your usual (white), same scale, each with its
/// number at the end.
private struct CompareBars: View {
    let tonight: Double
    let usual: Double
    let color: Color
    let shown: Bool
    let text: (Double) -> String

    var body: some View {
        let top = max(tonight, usual, 0.0001)
        VStack(alignment: .leading, spacing: 5) {
            bar("This night", tonight, tonight / top, color)
            bar("Usual", usual, usual / top, Color.white.opacity(0.55))
        }
    }

    private func bar(_ label: String, _ amount: Double, _ fraction: Double, _ fill: Color) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(CoachInk.soft).frame(minWidth: 58, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(fill).frame(width: max(6, geo.size.width * CGFloat(shown ? fraction : 0)))
                }
            }
            .frame(height: 6)
            Text(text(amount)).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(CoachInk.soft)
                .frame(minWidth: 48, alignment: .trailing)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(text(amount))")
    }
}

// MARK: - How did you sleep?

/// NOCTIS's own eyes, in the mood of each answer: the same shapes its screen makes.
struct FeelingFace: View {
    let feeling: MorningFeeling
    var size: CGFloat = 44
    var color: Color = .white

    var body: some View {
        Canvas { ctx, box in
            let w = box.width, h = box.height
            let ew = w * 0.26, eh = ew * 1.25, gap = w * 0.16
            for side in [-1.0, 1.0] {
                let cx = w / 2 + side * (gap / 2 + ew / 2)
                let cy = h / 2
                var path = Path()
                switch feeling {
                case .awful:
                    // Low, drooping ovals.
                    path.addEllipse(in: CGRect(x: cx - ew / 2, y: cy - eh * 0.1, width: ew, height: eh * 0.5))
                case .meh:
                    path.addRoundedRect(in: CGRect(x: cx - ew * 0.55, y: cy - ew * 0.09, width: ew * 1.1, height: ew * 0.18),
                                        cornerSize: CGSize(width: ew * 0.09, height: ew * 0.09))
                case .okay:
                    path.addRoundedRect(in: CGRect(x: cx - ew / 2, y: cy - eh / 2, width: ew, height: eh),
                                        cornerSize: CGSize(width: ew / 2, height: ew / 2))
                case .good:
                    path.addArc(center: CGPoint(x: cx, y: cy + ew * 0.25), radius: ew * 0.5,
                                startAngle: .degrees(198), endAngle: .degrees(342), clockwise: false)
                    path = path.strokedPath(StrokeStyle(lineWidth: ew * 0.28, lineCap: .round))
                case .great:
                    path.addArc(center: CGPoint(x: cx, y: cy + ew * 0.3), radius: ew * 0.56,
                                startAngle: .degrees(190), endAngle: .degrees(350), clockwise: false)
                    path = path.strokedPath(StrokeStyle(lineWidth: ew * 0.32, lineCap: .round))
                }
                ctx.fill(path, with: .color(color))
            }
        }
        .frame(width: size, height: size * 0.6)
        .accessibilityHidden(true)
    }
}

/// One of the five: the face, its name, and the lamp behind it when it is the one.
private struct FeelingSpot: View {
    let feeling: MorningFeeling
    let active: MorningFeeling?
    let rings: Int
    let lamp: Namespace.ID
    let still: Bool

    private var on: Bool { active == feeling }

    /// The other faces look toward the one that is lit.
    private var glance: CGFloat {
        guard let active, !on, !still else { return 0 }
        return active.rawValue > feeling.rawValue ? 4 : -4
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if on {
                    Circle()
                        .fill(LinearGradient(colors: [Color(hex: 0xFFE2C2), Brand.dawn], startPoint: .top, endPoint: .bottom))
                        .shadow(color: Brand.amber.opacity(0.45), radius: 14)
                        .matchedGeometryEffect(id: "lamp", in: lamp)
                } else {
                    Circle().fill(Color.white.opacity(0.07))
                }
                FeelingFace(feeling: feeling, size: 38, color: on ? Brand.ink : .white)
                    .offset(x: glance)
                if on && feeling == .great { LampRings(trigger: rings).frame(width: 110, height: 110) }
            }
            .frame(width: 54, height: 54)
            .scaleEffect(active == nil || still ? 1 : on ? 1.14 : 0.88)
            .offset(y: on && !still ? -5 : 0)
            Text(feeling.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(on ? Brand.dawn : CoachInk.soft)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: 88)
        .contentShape(Rectangle())
    }
}

/// Five faces to tap after waking, or to slide along: they watch the finger, the one under it rises into the lamplight and
/// the rest settle. The answer is kept with the night and NOCTIS says something back.
struct FeelingPicker: View {
    let night: SleepNight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feelings = Feelings.shared
    /// The face under the finger, before it is let go.
    @State private var leaning: MorningFeeling?
    @State private var rings = 0
    @Namespace private var lamp

    private static let all = MorningFeeling.allCases

    var body: some View {
        let chosen = feelings.byNight[night.id]
        VStack(alignment: .leading, spacing: 14) {
            Text(chosen == nil ? "How did you sleep?" : "You said").noctis(.headline, .night)
                .contentTransition(.opacity)
            faces(chosen)
            if let chosen { reply(chosen) }
        }
    }

    private func faces(_ chosen: MorningFeeling?) -> some View {
        HStack(spacing: 0) {
            ForEach(Self.all, id: \.self) { feeling in
                FeelingSpot(feeling: feeling, active: leaning ?? chosen, rings: rings, lamp: lamp, still: reduceMotion)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(feeling.title)
                    .accessibilityAddTraits(chosen == feeling ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { choose(feeling) }
            }
        }
        .overlay {
            ScrubPad(onMove: { lean(to: $0, felt: true) },
                     onEnd: { choose(Self.all[$0.column(of: Self.all.count)]) },
                     onTap: { choose(Self.all[$0.column(of: Self.all.count)]) },
                     onDown: { lean(to: $0, felt: false) },
                     onLift: { withAnimation(settle) { leaning = nil } })
                .accessibilityHidden(true)
        }
    }

    private func reply(_ chosen: MorningFeeling) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chosen.reply).noctis(.body, .night).fixedSize(horizontal: false, vertical: true)
            if let aside = Self.aside(chosen, night) {
                Text(aside).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .transition(reduceMotion ? AnyTransition.opacity
                    : AnyTransition.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
        .id(chosen)
    }

    private var settle: Animation { reduceMotion ? Pace.state : Pace.settle }

    private func lean(to spot: ScrubPad.Spot, felt: Bool) {
        let next = Self.all[spot.column(of: Self.all.count)]
        guard next != leaning else { return }
        if felt { Haptics.selection() }
        withAnimation(settle) { leaning = next }
    }

    private func choose(_ feeling: MorningFeeling) {
        withAnimation(settle) {
            feelings.set(feeling, for: night.id)
            leaning = nil
        }
        // Each answer has its own touch, from a slow heavy one to a lift.
        switch feeling {
        case .awful: Haptics.heartbeat()
        case .meh: Haptics.land()
        case .okay: Haptics.tap()
        case .good: Haptics.bloom()
        case .great:
            Haptics.success()
            rings += 1
        }
    }

    /// When the feeling and the room disagree, say so: it's a clue.
    static func aside(_ feeling: MorningFeeling, _ night: SleepNight) -> String? {
        guard night.hasObservedData else { return nil }
        if feeling <= .meh && night.observedQuietTime >= SleepCoach.enough {
            return "The room was calm for \(sleepDuration(night.observedQuietTime)), so it may be something else: late coffee, a warm room, a busy head."
        }
        if feeling >= .good && night.observedQuietTime < 6 * 3600 {
            return "Only \(sleepDuration(night.observedQuietTime)) of quiet though. Don’t make a habit of it."
        }
        return nil
    }
}

// MARK: - Tonight

struct TipCard: View {
    let tip: SleepTip
    var featured = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: tip.symbol)
                .font(.system(size: featured ? 20 : 17, weight: .semibold))
                .foregroundStyle(featured ? Brand.ink : Brand.dawn)
                .frame(width: featured ? 44 : 38, height: featured ? 44 : 38)
                .background(featured ? Brand.dawn : CoachInk.iconWell, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(tip.title).noctis(featured ? .section : .headline, .night).fixedSize(horizontal: false, vertical: true)
                Text(tip.because).noctis(.small, .custom(Brand.dawn)).fixedSize(horizontal: false, vertical: true)
                Text(tip.howTo).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(featured ? 18 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card.opacity(featured ? 0.8 : 0.54), in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous)
            .strokeBorder(featured ? AnyShapeStyle(Brand.dawn.opacity(0.45)) : AnyShapeStyle(CardRim.gradient),
                          lineWidth: featured ? 1 : 0.75))
        .accessibilityElement(children: .combine)
    }
}

/// What the nights show, one row each.
struct PatternList: View {
    let patterns: [SleepPattern]

    var body: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(patterns.enumerated()), id: \.element.id) { index, p in
                    if index > 0 { Hairline().padding(.leading, 62) }
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: p.symbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Brand.dawn)
                            .frame(width: 32, height: 32)
                            .background(CoachInk.iconWell, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.title).noctis(.headline, .night).fixedSize(horizontal: false, vertical: true)
                            Text(p.detail).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, Metric.rowPadding)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
