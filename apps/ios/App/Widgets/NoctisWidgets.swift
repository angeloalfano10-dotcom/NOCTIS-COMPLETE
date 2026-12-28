import SwiftUI
import UIKit
import WidgetKit
import NoctisCore

// MARK: - What the widgets read

/// The app writes the widgets' words and pictures into the shared App Group; the widgets only read them.
enum WidgetStore {
    static var defaults: UserDefaults? { UserDefaults(suiteName: NextAlarmSnapshot.appGroup) }

    static func board() -> WidgetBoard? { WidgetBoard.decode(defaults?.data(forKey: WidgetBoard.storageKey)) }

    static func forecast() -> WidgetForecast? {
        defaults?.data(forKey: WidgetForecast.storageKey).flatMap { try? JSONDecoder().decode(WidgetForecast.self, from: $0) }
    }

    /// The saved place's weather, asked for by the widget itself once the app's own is getting old. Only the place's
    /// coordinates leave the phone, to the same forecast service the app uses.
    static func freshenForecast(for board: WidgetBoard?, at now: Date) async -> WidgetForecast? {
        let kept = forecast()
        guard let board, let lat = board.latitude, let lon = board.longitude, let name = board.weather?.place else { return kept }
        if now.timeIntervalSince(board.savedAt) < 3600 { return kept }
        if let kept, kept.latitude == lat, kept.longitude == lon, now.timeIntervalSince(kept.fetchedAt) < 3600 { return kept }
        guard let weather = try? await OpenMeteo().now(at: Place(name: name, detail: "", lat: lat, lon: lon)) else { return kept }
        let fresh = WidgetForecast(fetchedAt: now, latitude: lat, longitude: lon, weather: WidgetWeather(weather))
        if let data = try? JSONEncoder().encode(fresh) { defaults?.set(data, forKey: WidgetForecast.storageKey) }
        return fresh
    }

    static func snapshot() -> NextAlarmSnapshot { NextAlarmSnapshot.decode(defaults?.data(forKey: NextAlarmSnapshot.storageKey)) }

    /// A picture of the world, drawn by the app.
    static func picture(_ name: String) -> UIImage? {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NextAlarmSnapshot.appGroup)?
            .appendingPathComponent(WidgetScene.folder, isDirectory: true) else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(name).path)
    }
}

struct StageEntry: TimelineEntry {
    let date: Date
    let board: WidgetBoard?
    let snapshot: NextAlarmSnapshot
    var sample = false
    var forecast: WidgetForecast? = nil

    /// The words for this moment: the app's own for as long as NOCTIS's last word holds, or plain ones from the last confirmed
    /// alarm when the app has not written any for this time.
    var moment: WidgetMoment {
        let known = sample || (WidgetAlarm.holds(snapshot, at: date) && alarm != .unknown)
        if known, let found = board?.moment(at: date) { return found }
        return Self.fallback(alarm, linked: sample || snapshot.linked, at: date)
    }

    var alarm: WidgetAlarm {
        if sample { return board?.alarmAt.map { .at($0, trusted: true) } ?? .off }
        return WidgetAlarm.next(after: date, snapshot: snapshot, board: board)
    }

    /// The weather while it still stands for now.
    var weather: WidgetWeather? { board?.freshWeather(at: date, fetched: forecast) }

    /// Last night, while it is the last one: a day later the widgets name its day.
    var isLastNight: Bool { board?.lastNight.map { date.timeIntervalSince($0.end) <= 24 * 3600 } ?? false }

    /// "as of yesterday": said beside an alarm NOCTIS hasn't just confirmed.
    var asOf: String {
        guard let checked = snapshot.confirmedAt else { return "not checked lately" }
        let calendar = Calendar.current
        if calendar.isDate(checked, inSameDayAs: date) { return "as of today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: date), calendar.isDate(checked, inSameDayAs: yesterday) {
            return "as of yesterday"
        }
        return "as of " + checked.formatted(.dateTime.day().month(.abbreviated))
    }

    var linked: Bool { sample || snapshot.linked || board?.linked == true }

    var look: SkyLook {
        Sky.look(at: date, weather: weather?.current, lat: board?.latitude, lon: board?.longitude)
    }

    static let unlinkedLine = "Link your NOCTIS to see your alarm."

    static func fallback(_ alarm: WidgetAlarm, linked: Bool, at date: Date) -> WidgetMoment {
        guard linked else {
            return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: WidgetText.date(date),
                                strong: unlinkedLine, button: "Link NOCTIS",
                                action: .device, mood: .sad, countsDown: false)
        }
        switch alarm {
        case .at(let at, trusted: true):
            return WidgetMoment(at: date, numerals: WidgetText.clock(at), caption: "Next alarm · \(StageWords.day(of: at, from: date))",
                                strong: "Your alarm is set.", soft: "NOCTIS has it.", button: "Open NOCTIS", action: .tonight,
                                mood: .open, countsDown: true)
        case .at(let at, trusted: false):
            return WidgetMoment(at: date, numerals: WidgetText.clock(at), caption: "Last known", strong: "Check NOCTIS",
                                button: "Refresh", action: .refresh, mood: .open, countsDown: true)
        case .off:
            return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: WidgetText.date(date), strong: "No alarm set.",
                                soft: "NOCTIS stays quiet in the morning.", button: "Set an alarm", action: .wakeTime,
                                mood: .open, countsDown: false)
        case .unknown:
            return WidgetMoment(at: date, numerals: "–", caption: WidgetText.date(date), strong: "Check NOCTIS",
                                soft: "The app has not heard from it for a while.", button: "Refresh", action: .refresh,
                                mood: .open, countsDown: false)
        }
    }

    /// What the gallery shows before the app has written anything: an evening with the alarm at 6:45.
    static func sample(at now: Date) -> StageEntry {
        // Always 10 in the evening with the alarm at 6:45 tomorrow, so the gallery's times agree with each other.
        let calendar = Calendar.current
        let date = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: now) ?? now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        let alarm = calendar.date(bySettingHour: 6, minute: 45, second: 0, of: tomorrow) ?? tomorrow
        let moment = WidgetMoment(
            at: date, numerals: WidgetText.clock(alarm), caption: "Next alarm · Tomorrow", strong: "Time to wind down.",
            rows: [.init(label: "Tomorrow", value: "Lecture 8:30 AM"),
                   .init(label: "Bed by", value: alarm.addingTimeInterval(-8 * 3600).formatted(date: .omitted, time: .shortened))],
            button: "Start sleep", action: .startSleep, mood: .sleepy, countsDown: true)
        let levels: [Double] = [0, 0.1, 0.4, 0.66, 0.9, 1, 1, 0.9, 0.66, 0.4, 0.33, 0.5, 0.7, 0.95, 1, 0.8, 0.6, 0.35, 0.3, 0.4,
                                0.6, 0.66, 0.75, 0.66, 0.4, 0.1, 0.3, 0.4, 0.33, 0.5, 0.66, 0.6, 0.66, 0.4, 0.33, 0.33, 0.35, 0.4,
                                0.6, 0.66, 0.5, 0.35, 0.33, 0.33, 0.3, 0.15, 0, 0]
        let board = WidgetBoard(
            savedAt: date, linked: true, alarmAt: alarm, bedtime: alarm.addingTimeInterval(-8 * 3600), firstEvent: "Lecture 8:30 AM",
            weather: WidgetWeather(place: "Limassol", condition: .clear, temperature: 14),
            latitude: 34.68, longitude: 33.04,
            lastNight: WidgetNight(start: date.addingTimeInterval(-23 * 3600), end: date.addingTimeInterval(-15.9 * 3600),
                                   rest: 7 * 3600 + 12 * 60, weekAverage: 6 * 3600 + 40 * 60, levels: levels,
                                   headline: "A good night", deep: 82 * 60),
            moments: [moment])
        return StageEntry(date: date, board: board, snapshot: NextAlarmSnapshot(), sample: true)
    }
}

struct StageProvider: TimelineProvider {
    func placeholder(in context: Context) -> StageEntry { .sample(at: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (StageEntry) -> Void) {
        let board = WidgetStore.board()
        if context.isPreview && board == nil {
            completion(.sample(at: Date()))
        } else {
            completion(StageEntry(date: Date(), board: board, snapshot: WidgetStore.snapshot(), forecast: WidgetStore.forecast()))
        }
    }

    /// The next eight hours: the light changes on the hour, and the words when they have something else to say. Countdowns run by
    /// themselves.
    func getTimeline(in context: Context, completion: @escaping (Timeline<StageEntry>) -> Void) {
        Task {
            let now = Date(), board = WidgetStore.board()
            completion(Self.timeline(now: now, board: board, snapshot: WidgetStore.snapshot(),
                                     forecast: await WidgetStore.freshenForecast(for: board, at: now)))
        }
    }

    static func timeline(now: Date, board: WidgetBoard?, snapshot: NextAlarmSnapshot,
                         forecast: WidgetForecast?) -> Timeline<StageEntry> {
        let end = now.addingTimeInterval(8 * 3600)
        var dates: Set<Date> = [now]
        var hour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? end
        while hour <= end {
            dates.insert(hour)
            hour += 3600
        }
        var before = board?.moment(at: now)
        for moment in board?.moments ?? [] where moment.at > now && moment.at <= end {
            if moment.strong != before?.strong || moment.action != before?.action || moment.countsDown != before?.countsDown { dates.insert(moment.at) }
            before = moment
        }
        // Each ring, and the moments something the widgets say runs out: NOCTIS's last word, the weather, last night.
        let runsOut = [snapshot.confirmedAt?.addingTimeInterval(WidgetBoard.horizon + 1),
                       board?.savedAt.addingTimeInterval(WidgetBoard.weatherLasts + 1),
                       forecast?.fetchedAt.addingTimeInterval(WidgetBoard.weatherLasts + 1),
                       board?.lastNight?.end.addingTimeInterval(24 * 3600 + 1)]
        let rings = Set((board?.moments ?? []).compactMap(\.alarmAt))
        for date in rings.union(([snapshot.nextRingAt, board?.bedtime] + runsOut).compactMap { $0 }) where date > now && date <= end {
            dates.insert(date)
        }
        // The Lock Screen ring fills from bedtime to the alarm, so it is drawn again every quarter of an hour of that.
        if let ring = WidgetAlarm.next(after: now, snapshot: snapshot, board: board).date {
            var quarter = max(now, ring.addingTimeInterval(-TonightPanel.sleepGoal))
            while quarter < min(ring, end) {
                dates.insert(quarter)
                quarter += 15 * 60
            }
            if ring <= end { dates.insert(ring) }
        }
        let entries = dates.sorted().map { StageEntry(date: $0, board: board, snapshot: snapshot, forecast: forecast) }
        // With a place to ask about, come back while the last forecast still stands.
        let again = board?.latitude == nil ? end : now.addingTimeInterval(2 * 3600)
        return Timeline(entries: entries, policy: .after(again))
    }
}

// MARK: - The widgets

struct NoctisTonightWidget: Widget {
    // The name the first widget had, so a widget already on someone's Home Screen becomes this one.
    let kind = "NoctisNextAlarmWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StageProvider()) { entry in
            TonightWidgetView(entry: entry)
        }
        .configurationDisplayName("Tonight")
        .description("When you wake up, over the lake in the light of this hour.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}

struct NoctisWeatherWidget: Widget {
    let kind = "NoctisWeatherWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StageProvider()) { entry in
            WeatherWidgetView(entry: entry)
        }
        .configurationDisplayName("Weather")
        .description("The weather at your chosen place, over the lake.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}

struct NoctisLastNightWidget: Widget {
    let kind = "NoctisLastNightWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StageProvider()) { entry in
            LastNightWidgetView(entry: entry)
        }
        .configurationDisplayName("Last night")
        .description("Your night as mountains, and about how long you slept. An estimate from room sound.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}

// MARK: - Words

enum WidgetText {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// A time without AM or PM.
    static func clock(_ date: Date) -> String { split(date).0 }

    /// "6:45" and "AM"; a 24-hour phone gets just the time.
    static func split(_ date: Date) -> (String, String?) {
        let bits = time(date).split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).map(String.init)
        guard bits.count == 2, bits[0].contains(where: { $0.isNumber }) else { return (time(date), nil) }
        return (bits[0], bits[1])
    }

    /// "Thursday, December 17": the line over the numbers when they are the clock.
    static func date(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide).month(.wide).day()) }

    static func length(_ seconds: TimeInterval) -> String { sleepDuration((seconds / 60).rounded() * 60) }

    static func symbol(_ condition: SkyCondition?, day: Bool) -> String {
        switch condition {
        case .partlyCloudy: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .rain: return "cloud.rain.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .snow: return "cloud.snow.fill"
        default: return day ? "sun.max.fill" : "moon.stars.fill"
        }
    }
}

// MARK: - The world behind the words

/// Finds the bundle these widgets were built into.
private final class BundleToken {}

/// The system alone says which size a widget is. The picture test (WidgetShotTests) draws them outside a widget, so it says it here.
private struct ShotFamilyKey: EnvironmentKey { static let defaultValue: WidgetFamily? = nil }

extension EnvironmentValues {
    var shotFamily: WidgetFamily? {
        get { self[ShotFamilyKey.self] }
        set { self[ShotFamilyKey.self] = newValue }
    }
}

extension WidgetFamily {
    var scene: WidgetScene.Size { self == .systemMedium ? .medium : self == .systemLarge ? .large : .small }

    /// The words follow the phone's text size for as far as this widget has room for them.
    var largestType: DynamicTypeSize {
        switch self {
        case .systemLarge: return .accessibility1
        case .systemSmall, .systemMedium: return .xxLarge
        default: return .xLarge
        }
    }
}

/// The app's own picture of this hour or of last night. Until the app has drawn it, a painted lake stands in.
struct WorldPicture: View {
    enum What: Equatable { case lake, night }
    let what: What
    let size: WidgetScene.Size
    let entry: StageEntry

    private var name: String {
        what == .night ? WidgetScene.night(size) : WidgetScene.hour(size, Calendar.current.component(.hour, from: entry.date))
    }

    /// The app's picture of this hour or of last night, once it has drawn one.
    private var own: UIImage? {
        entry.sample || (what == .night && entry.board?.lastNight == nil) ? nil : WidgetStore.picture(name)
    }

    /// An evening by the lake that ships with the widgets, for the gallery and a phone that has not drawn its own yet.
    static func standIn(_ size: WidgetScene.Size) -> UIImage? {
        Bundle(for: BundleToken.self).url(forResource: "stand-in-\(size.rawValue)", withExtension: "jpg")
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }

    var body: some View {
        ZStack {
            // A picture of a night is only for a night that is still there.
            if let image = own ?? Self.standIn(size) {
                accented(Image(uiImage: image).resizable()).scaledToFill()
            } else {
                Color.black
            }
            // The words always stand on something a little darker.
            LinearGradient(stops: [.init(color: .black.opacity(0.36), location: 0), .init(color: .clear, location: 0.45),
                                   .init(color: .clear, location: 0.6),
                                   .init(color: .black.opacity(size == .large ? 0.78 : 0.42), location: size == .large ? 0.8 : 1),
                                   .init(color: .black.opacity(size == .large ? 0.86 : 0.42), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            // In the wide widget the words stand on the right, over bright snow and the sun.
            if size == .medium && (what == .lake || entry.board?.lastNight == nil) {
                LinearGradient(stops: [.init(color: .clear, location: 0.36), .init(color: .black.opacity(0.55), location: 0.66),
                                       .init(color: .black.opacity(0.55), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .id(name)
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func accented(_ image: Image) -> some View {
        if #available(iOS 18.0, *) {
            // On a tinted Home Screen the picture keeps its light and shade, in the owner's colour.
            image.widgetAccentedRenderingMode(.accentedDesaturated)
        } else {
            image
        }
    }
}

/// Peaks from bed to morning.
struct Ridge: Shape {
    let levels: [Double]

    func path(in r: CGRect) -> Path {
        guard levels.count > 1 else { return Path() }
        func point(_ i: Int) -> CGPoint {
            let along: CGFloat = CGFloat(i) / CGFloat(levels.count - 1), up: CGFloat = 0.05 + 0.95 * CGFloat(levels[i])
            return CGPoint(x: r.minX + along * r.width, y: r.maxY - up * r.height)
        }
        return Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: point(0))
            for i in 1..<levels.count {
                let a = point(i - 1), b = point(i), middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                p.addQuadCurve(to: middle, control: a)
                if i == levels.count - 1 { p.addLine(to: b) }
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// A full-colour widget: the world edge to edge, and the words over it.
struct OnTheWorld<Content: View>: View {
    let entry: StageEntry
    let what: WorldPicture.What
    @ViewBuilder let words: () -> Content
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.shotFamily) private var shotFamily
    private var family: WidgetFamily { shotFamily ?? systemFamily }
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        ZStack {
            // A tinted Home Screen takes the background away, so the picture comes to the front there.
            if mode != .fullColor || shotFamily != nil { WorldPicture(what: what, size: family.scene, entry: entry) }
            words()
                .padding(family == .systemLarge ? 20 : 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { WorldPicture(what: what, size: family.scene, entry: entry) }
    }
}

/// The two upright capsules of NOCTIS's eyes, as a little mark.
struct EyesMark: View {
    var closed = false
    var body: some View {
        HStack(spacing: closed ? 3 : 2.5) {
            Capsule().frame(width: closed ? 5.5 : 4, height: closed ? 2 : 9)
            Capsule().frame(width: closed ? 5.5 : 4, height: closed ? 2 : 9)
        }
        .frame(width: 13, height: 10)
        .accessibilityHidden(true)
    }
}

/// A big number with its small unit, in the app's clock face.
struct BigNumber: View {
    let text: String
    var unit: String?
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(text).font(.system(size: size, weight: .light)).tracking(-size * 0.03).monospacedDigit()
            if let unit { Text(unit).font(.system(size: max(12, size * 0.32), weight: .medium)) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .contentTransition(.numericText())
        .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
        .widgetAccentable()
    }
}

/// "7 h 12 min", the numbers large.
struct BigLength: View {
    let seconds: TimeInterval
    let size: CGFloat

    private var words: Text {
        let minutes = Int((seconds / 60).rounded())
        let small = Font.system(size: max(12, size * 0.42), weight: .regular)
        let h: Text = Text(verbatim: " h ").font(small), m: Text = Text(verbatim: " m").font(small)
        let hours: Text = Text(verbatim: String(minutes / 60)), rest: Text = Text(verbatim: String(minutes % 60))
        let first: Text = hours + h
        let second: Text = rest + m
        return minutes % 60 == 0 ? hours + Text(verbatim: " h").font(small) : first + second
    }

    var body: some View {
        words
            .font(.system(size: size, weight: .light))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
            .widgetAccentable()
            .accessibilityLabel(WidgetText.length(seconds))
    }
}

struct Lead: View {
    let text: String
    var icon: String?
    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).symbolRenderingMode(.hierarchical) }
            Text(text)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
    }
}

struct Words: View {
    let text: String
    var strong = false
    var lines = 2
    var body: some View {
        Text(text)
            .font(.footnote.weight(strong ? .semibold : .regular))
            .foregroundStyle(.white)
            .lineLimit(lines)
            .minimumScaleFactor(0.8)
            .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
    }
}

/// White, with black words, as in the app.
struct LinkButton: View {
    let title: String
    let link: WidgetLink
    var body: some View {
        Link(destination: link.url) {
            HStack(spacing: 6) {
                if link == .startSleep { Image(systemName: "moon.fill").font(.caption.weight(.semibold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(Capsule().fill(.white))
        }
    }
}

// MARK: - Tonight

struct TonightWidgetView: View {
    let entry: StageEntry
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.shotFamily) private var shotFamily
    private var family: WidgetFamily { shotFamily ?? systemFamily }

    private var m: WidgetMoment { entry.moment }
    private var alarm: Date? { m.action == .device ? nil : entry.alarm.date }
    private var unlinked: Bool { m.action == .device }
    private var lastKnown: Bool { m.action == .refresh }
    /// Only while the moment it was worked out for still holds.
    private var gap: String? { alarm == nil || lastKnown ? nil : m.gap }
    private var asleep: Bool { m.mood == .closed }

    /// What it says without an alarm to show.
    private var noAlarm: String { entry.alarm == .off ? "No alarm set" : "Check NOCTIS" }

    /// What the big number is.
    private var label: String {
        if m.action == .device { return "NOCTIS" }
        guard let alarm else { return noAlarm }
        if m.action == .refresh { return "Last known alarm" }
        return Calendar.current.isDate(alarm, inSameDayAs: entry.date) ? "Wake up at" : "Wake up \(StageWords.day(of: alarm, from: entry.date).lowercasedFirstWord)"
    }

    var body: some View { page.dynamicTypeSize(...family.largestType) }

    @ViewBuilder private var page: some View {
        switch family {
        case .accessoryInline: inline.widgetURL(m.action == .device ? WidgetLink.device.url : WidgetLink.tonight.url)
        case .accessoryRectangular: rectangular
        case .accessoryCircular: circular
        case .systemMedium: medium
        case .systemLarge: large
        default: small
        }
    }

    /// The alarm, or what to do about there being none.
    @ViewBuilder private func number(_ size: CGFloat) -> some View {
        if let alarm {
            let parts = WidgetText.split(alarm)
            BigNumber(text: parts.0, unit: parts.1, size: size)
        } else {
            Text(entry.alarm == .off ? "Set one" : "–")
                .font(.system(size: size * 0.7, weight: .light)).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    /// "in 8 hr, 15 min", counting down by itself. For an old alarm it says how old, and in the gallery it stands still.
    @ViewBuilder private var countdown: some View {
        if let alarm {
            if lastKnown { Text(entry.asOf) }
            else if entry.sample { Text("in 8 hr, 45 min") }
            else { Text("in \(Text(alarm, style: .relative))").monospacedDigit() }
        }
    }

    private var small: some View {
        OnTheWorld(entry: entry, what: .lake) {
            VStack(alignment: .leading, spacing: 0) {
                Lead(text: label)
                if unlinked {
                    Words(text: WidgetEntryWords.unlinked, strong: true, lines: 5)
                } else {
                    number(40)
                }
                Spacer(minLength: 0)
                Group { if let gap { Text(gap) } else { countdown } }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .frame(width: 58, alignment: .leading)
                    .shadow(color: .black.opacity(0.5), radius: 4)
            }
            .accessibilityElement(children: .combine)
        }
        .widgetURL(alarm != nil && m.action != .refresh ? WidgetLink.wakeTime.url : m.action.url)
    }

    private var medium: some View {
        OnTheWorld(entry: entry, what: .lake) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 0) {
                    Lead(text: label)
                    if unlinked {
                        Words(text: WidgetEntryWords.unlinked, strong: true, lines: 4)
                    } else {
                        number(46)
                        if let gap {
                            Words(text: gap, strong: true, lines: 1)
                        } else {
                            if m.rows.isEmpty { Words(text: lastKnown ? entry.asOf.prefix(1).uppercased() + entry.asOf.dropFirst() : m.strong) }
                            ForEach(Array(m.rows.prefix(1).enumerated()), id: \.offset) { _, row in Words(text: "\(row.label) · \(row.value)") }
                        }
                    }
                    Spacer(minLength: 4)
                    LinkButton(title: m.button, link: m.action)
                }
                .frame(width: 164, alignment: .leading)
            }
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    private var large: some View {
        OnTheWorld(entry: entry, what: .lake) {
            VStack(spacing: 0) {
                Lead(text: label)
                if unlinked {
                    Text(WidgetEntryWords.unlinked).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        .padding(.top, 8).shadow(color: .black.opacity(0.5), radius: 5)
                } else {
                    number(68)
                }
                countdown.font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.4), radius: 4)
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    if entry.isLastNight, let night = entry.board?.lastNight, !night.levels.isEmpty {
                        Link(destination: WidgetLink.sleep.url) {
                            HStack(spacing: 14) {
                                Ridge(levels: night.levels).fill(LinearGradient(colors: [.white, .white.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                                    .frame(width: 96, height: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("You slept about \(WidgetText.length(night.rest))").font(.subheadline.weight(.semibold))
                                    if let headline = night.headline { Text(headline).font(.footnote).foregroundStyle(.white) }
                                }
                                .lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                            }
                        }
                    } else if let row = m.rows.first, !unlinked, gap == nil {
                        Words(text: "\(row.label) · \(row.value)", strong: true)
                    }
                    if let gap { Words(text: [gap, m.rows.first.map { "\($0.label) · \($0.value)" }].compactMap { $0 }.joined(separator: ". "), strong: true) }
                    LinkButton(title: m.button, link: m.action)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    // Lock Screen: one colour, drawn by the system.

    @ViewBuilder private var inline: some View {
        if let alarm {
            Label((lastKnown ? "Last known " : "Wake up ") + WidgetText.time(alarm), systemImage: "alarm")
        } else {
            Text(unlinked ? "Link your NOCTIS" : noAlarm)
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: -1) {
            HStack(spacing: 5) {
                EyesMark(closed: asleep)
                Text(alarm == nil ? "NOCTIS" : m.action == .refresh ? "Last known alarm" : "Wake up").font(.footnote.weight(.semibold))
            }
            .widgetAccentable()
            if let alarm {
                let parts = WidgetText.split(alarm)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(parts.0).font(.system(size: 32, weight: .medium)).monospacedDigit()
                    if let unit = parts.1 { Text(unit).font(.subheadline.weight(.semibold)) }
                }
                .contentTransition(.numericText())
                Group { if let gap { Text(gap) } else { countdown } }
                    .font(.caption.weight(.medium)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text(unlinked ? WidgetEntryWords.unlinked : m.strong).font(.subheadline.weight(.semibold)).lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetLink.tonight.url)
    }

    /// The night as a ring, filling from bedtime to the alarm.
    private var circular: some View {
        Group {
            if let alarm {
                // A Gauge rather than a running timer: it draws the same everywhere, the picture test included.
                Gauge(value: min(max(1 - alarm.timeIntervalSince(entry.date) / TonightPanel.sleepGoal, 0), 1)) {
                    Text("Night")
                } currentValueLabel: { middle }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    middle
                }
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetLink.tonight.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alarm.map { (lastKnown ? "Last known alarm " : "Wake up at ") + WidgetText.time($0) } ?? (unlinked ? "Link your NOCTIS" : noAlarm))
    }

    private var middle: some View {
        VStack(spacing: 2) {
            EyesMark(closed: asleep).widgetAccentable()
            Text(alarm.map(WidgetText.clock) ?? (m.action == .device ? "Link" : entry.alarm == .off ? "None" : "Check"))
                .font(.footnote.weight(.bold)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        }
    }
}

private enum WidgetEntryWords {
    static var unlinked: String { StageEntry.unlinkedLine }
}

private extension String {
    /// "Tomorrow" becomes "tomorrow" inside a sentence; a weekday becomes "on Friday".
    var lowercasedFirstWord: String {
        ["Today", "Tonight", "Tomorrow"].contains(where: { hasPrefix($0) }) ? prefix(1).lowercased() + dropFirst() : "on " + self
    }
}

// MARK: - Weather

struct WeatherWidgetView: View {
    let entry: StageEntry

    var body: some View {
        // Older than a few hours it is not the weather now: the place stays, the number goes.
        let w = entry.weather, place = entry.board?.weather?.place
        OnTheWorld(entry: entry, what: .lake) {
            VStack(alignment: .leading, spacing: 0) {
                Lead(text: place ?? "Add your place", icon: w == nil && place != nil ? nil : WidgetText.symbol(w?.condition, day: entry.look.isDay))
                if let w {
                    BigNumber(text: "\(w.temperature)°", size: 44)
                }
                Spacer(minLength: 0)
                // The sun's times hold all day, so they outlast the temperature.
                Words(text: (w ?? entry.board?.weather)?.sunLine(at: entry.date, time: WidgetText.time) ?? w?.advice
                      ?? (place == nil ? "Open to add" : "Open to update"), strong: true, lines: 3)
                    .frame(width: 66, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .widgetURL(WidgetLink.tonight.url)
    }
}

// MARK: - Last night

struct LastNightWidgetView: View {
    let entry: StageEntry
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.shotFamily) private var shotFamily
    private var family: WidgetFamily { shotFamily ?? systemFamily }

    private var night: WidgetNight? { entry.board?.lastNight }
    private var known: Bool { night.map { !$0.levels.isEmpty } ?? false }
    private var title: String {
        guard let night else { return "Last night" }
        if entry.isLastNight { return known ? "You slept about" : "You were in bed for" }
        return night.end.formatted(.dateTime.weekday(.wide)) + (known ? ", slept about" : ", in bed for")
    }

    /// "Mon" once the night is not last night any more.
    private var day: String? {
        guard let night, !entry.isLastNight else { return nil }
        return night.end.formatted(.dateTime.weekday(.abbreviated))
    }

    /// Where a tap goes: with no night yet, to Tonight, where one is started.
    private var destination: WidgetLink { night != nil ? .sleep : entry.linked ? .tonight : .device }

    /// A night can be started from here in the evening.
    private var evening: Bool {
        let hour = Calendar.current.component(.hour, from: entry.date)
        return hour >= 19 || hour < 3
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Text(night.map { "\(day.map { $0 + ": " } ?? "")\(known ? "Slept about" : "In bed") \(WidgetText.length($0.rest))" } ?? "No nights yet")
            case .accessoryRectangular: rectangular
            case .accessoryCircular: circular
            case .systemLarge: large
            default: home
            }
        }
        .dynamicTypeSize(...family.largestType)
        .widgetURL(destination.url)
    }

    @ViewBuilder private var startButton: some View {
        if night == nil && evening && entry.linked {
            LinkButton(title: "Start sleep", link: .startSleep).padding(.top, 6)
        }
    }

    private var home: some View {
        OnTheWorld(entry: entry, what: .night) {
            VStack(alignment: .leading, spacing: 0) {
                Lead(text: title)
                length(family == .systemMedium ? 44 : 34)
                Spacer(minLength: 0)
                if let words { Words(text: words, strong: true) }
                if family == .systemMedium { startButton }
                if family == .systemMedium, let deep = night?.deep {
                    Words(text: "Deep sleep about \(WidgetText.length(deep))")
                }
                if family == .systemMedium, let usual = night?.weekAverage { Words(text: "Usually \(WidgetText.length(usual))") }
            }
            .frame(width: family == .systemMedium ? (night == nil ? 160 : 210) : nil, alignment: .leading)
            // With no night yet the picture is the lake with NOCTIS on the left, so the words stand on the right.
            .frame(maxWidth: .infinity, alignment: family == .systemMedium && night == nil ? .trailing : .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var large: some View {
        OnTheWorld(entry: entry, what: .night) {
            VStack(alignment: .leading, spacing: 0) {
                Lead(text: title)
                length(60)
                Spacer(minLength: 0)
                if let words { Text(words).font(.title3.weight(.bold)).shadow(color: .black.opacity(0.5), radius: 5) }
                startButton
                if known { Text("Estimate from room sound").font(.footnote).padding(.top, 2) }
                HStack(alignment: .top, spacing: 0) {
                    fact("Deep sleep (estimate)", night?.deep.map(WidgetText.length))
                    fact("Usually asleep", night?.weekAverage.map(WidgetText.length))
                }
                .padding(.top, 10)
            }
        }
    }

    @ViewBuilder private func fact(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.footnote).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func length(_ size: CGFloat) -> some View {
        if let night { BigLength(seconds: night.rest, size: size) } else {
            Text("No nights yet").font(.system(size: size * 0.6, weight: .light)).minimumScaleFactor(0.6)
        }
    }

    /// The night's own headline; nothing rather than a note on how it was measured.
    private var words: String? {
        guard let night else { return entry.linked ? "Start sleep at bedtime" : "Link your NOCTIS to track a night" }
        return night.headline ?? (known ? nil : "Not enough to read")
    }

    /// "7h 12", which can't be read as a time of day.
    private static func short(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%dh %02d", minutes / 60, minutes % 60)
    }

    // Lock Screen: the night's ridge, bed to morning.

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(night.map { (day.map { $0 + " · " } ?? "") + (known ? "About " : "") + WidgetText.length($0.rest) } ?? "No nights yet")
                    .font(.headline).monospacedDigit()
                Text(night == nil ? "" : known ? "asleep" : "in bed").font(.footnote.weight(.medium)).foregroundStyle(.primary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if let night, known {
                ZStack(alignment: .bottom) {
                    Ridge(levels: night.levels).fill(LinearGradient(colors: [.white, .white.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                    Capsule().frame(height: 1.5).opacity(0.7)
                }
                .widgetAccentable()
                .accessibilityHidden(true)
            } else {
                Text(night == nil ? "Start sleep at bedtime" : "Not enough to read").font(.footnote).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let night, known {
                VStack(spacing: 2) {
                    // The moon says sleep; once the night is old, its weekday does.
                    if let day { Text(day).font(.caption2.weight(.semibold)) } else { Image(systemName: "moon.fill").font(.system(size: 9)) }
                    Text(verbatim: Self.short(night.rest))
                        .font(.footnote.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Ridge(levels: night.levels).fill(.white).frame(width: 36, height: 12).widgetAccentable()
                }
                .padding(.horizontal, 4)
            } else {
                Image(systemName: "mountain.2.fill").font(.system(size: 20))
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(night.map { "\(title) \(WidgetText.length($0.rest))" } ?? "No nights yet")
    }
}
