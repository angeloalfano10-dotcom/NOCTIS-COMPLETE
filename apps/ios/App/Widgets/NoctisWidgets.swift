import SwiftUI
import UIKit
import WidgetKit
import NoctisCore

@main
struct NoctisWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NoctisTonightWidget()
        NoctisWeatherWidget()
        NoctisLastNightWidget()
        if #available(iOS 18.0, *) {
            StartSleepControl()
        }
    }
}

// MARK: - What the widgets read

/// The app writes the widgets' words and pictures into the shared App Group; the widgets only read them.
enum WidgetStore {
    static var defaults: UserDefaults? { UserDefaults(suiteName: NextAlarmSnapshot.appGroup) }

    static func board() -> WidgetBoard? { WidgetBoard.decode(defaults?.data(forKey: WidgetBoard.storageKey)) }

    static func snapshot() -> NextAlarmSnapshot { NextAlarmSnapshot.decode(defaults?.data(forKey: NextAlarmSnapshot.storageKey)) }

    static func picture(_ layout: WidgetArt.Layout, _ mood: WidgetMood) -> UIImage? {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NextAlarmSnapshot.appGroup)?
            .appendingPathComponent(WidgetArt.folder, isDirectory: true) else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(WidgetArt.fileName(layout, mood)).path)
    }
}

struct StageEntry: TimelineEntry {
    let date: Date
    let board: WidgetBoard?
    let snapshot: NextAlarmSnapshot
    var sample = false

    /// The words for this moment: the app's own, or plain ones from the last confirmed alarm when the app has not written
    /// any for this time.
    var moment: WidgetMoment {
        if let found = board?.moment(at: date) { return found }
        return Self.fallback(snapshot: snapshot, at: date)
    }

    var alarmAt: Date? {
        if let at = board?.alarmAt, at > date { return at }
        if let at = snapshot.nextRingAt, at > date { return at }
        return nil
    }

    var weather: WidgetWeather? { board?.weather }

    var look: SkyLook {
        Sky.look(at: date, weather: board?.weather?.current, lat: board?.latitude, lon: board?.longitude)
    }

    static func fallback(snapshot: NextAlarmSnapshot, at date: Date) -> WidgetMoment {
        guard snapshot.linked else {
            return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: WidgetText.date(date),
                                strong: "NOCTIS isn’t linked.", soft: "Link it to set your alarms.", button: "Link NOCTIS",
                                action: .device, mood: .sad, countsDown: false)
        }
        if let at = snapshot.nextRingAt, at > date {
            return WidgetMoment(at: date, numerals: WidgetText.clock(at), caption: "Next alarm · \(StageWords.day(of: at, from: date))",
                                strong: "Your alarm is set.", soft: "NOCTIS has it.", button: "Open NOCTIS", action: .tonight,
                                mood: .open, countsDown: true)
        }
        return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: WidgetText.date(date), strong: "No alarm set.",
                            soft: "NOCTIS stays quiet in the morning.", button: "Set an alarm", action: .wakeTime,
                            mood: .open, countsDown: false)
    }

    /// What the gallery shows before the app has written anything: an evening with the alarm at 6:45.
    static func sample(at date: Date) -> StageEntry {
        let alarm = date.addingTimeInterval(8 * 3600 + 15 * 60)
        let moment = WidgetMoment(
            at: date, numerals: WidgetText.clock(alarm), caption: "Next alarm · Tomorrow", strong: "Time to wind down.",
            rows: [.init(label: "Tomorrow", value: "Lecture 8:30 AM"),
                   .init(label: "Bed by", value: alarm.addingTimeInterval(-8 * 3600).formatted(date: .omitted, time: .shortened))],
            button: "Start sleep", action: .startSleep, mood: .sleepy, countsDown: true)
        let levels: [Double] = [0, 0.33, 0.66, 1, 1, 0.66, 0.66, 0.33, 0.66, 1, 1, 0.66, 0.33, 0.66, 0.66, 1, 0.66, 0.33, 0.33,
                                0.66, 0.66, 1, 0.66, 0.33, 0.66, 0.66, 0.33, 0.33, 0.66, 0.33, 0, 0.33]
        let board = WidgetBoard(
            savedAt: date, linked: true, alarmAt: alarm, bedtime: alarm.addingTimeInterval(-8 * 3600), firstEvent: "Lecture 8:30 AM",
            weather: WidgetWeather(place: "Limassol", condition: .clear, temperature: 14),
            latitude: 34.68, longitude: 33.04,
            lastNight: WidgetNight(start: date.addingTimeInterval(-23 * 3600), end: date.addingTimeInterval(-15.9 * 3600),
                                   rest: 7 * 3600 + 4 * 60, weekAverage: 6 * 3600 + 40 * 60, levels: levels),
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
            completion(StageEntry(date: Date(), board: board, snapshot: WidgetStore.snapshot()))
        }
    }

    /// Entries for the next eight hours, so the sky, the words and NOCTIS's face follow the evening.
    func getTimeline(in context: Context, completion: @escaping (Timeline<StageEntry>) -> Void) {
        let now = Date()
        let board = WidgetStore.board()
        let snapshot = WidgetStore.snapshot()
        let end = now.addingTimeInterval(8 * 3600)
        var dates = board?.timelineDates(from: now, until: end) ?? [now]
        if dates.count < 2 {
            // Nothing written ahead: redraw each quarter hour anyway, so at least the sky keeps time.
            dates = stride(from: 0.0, through: 4 * 3600, by: WidgetBoard.step).map { now.addingTimeInterval($0) }
        }
        // Each minute for the first hour and a half, so "in 8 h 15 min" and the clock (when there is no alarm) are
        // always right to the minute; quarter hours after that. The app writes a new timeline long before it runs out.
        let minute = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        let minutes = (1...90).map { minute.addingTimeInterval(Double($0) * 60) }
        dates = Array(Set(dates + minutes)).sorted()
        let entries = dates.map { StageEntry(date: $0, board: board, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(dates.last ?? end)))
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
        .description("Your next alarm, bedtime and tonight’s sky, with NOCTIS.")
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
        .description("The weather where you are, and what it means for tomorrow morning.")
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
        .description("How long you slept, estimated from room sound, against your week.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}

@available(iOS 18.0, *)
struct StartSleepControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "tech.offhours.noctis.start-sleep") {
            ControlWidgetButton(action: StartSleepIntent()) {
                Label("Start sleep", systemImage: "moon.zzz.fill")
            }
        }
        .displayName("Start sleep")
        .description("Opens NOCTIS and starts tonight’s sleep.")
    }
}

// MARK: - Look and words

enum WidgetInk {
    static let night = Color(red: 0x0B / 255, green: 0x0A / 255, blue: 0x0C / 255)
    static let ink = Color(red: 0x15 / 255, green: 0x13 / 255, blue: 0x11 / 255)
    static let cream = Color(red: 0xF5 / 255, green: 0xF2 / 255, blue: 0xEC / 255)
    static let amber = Color(red: 0xFF / 255, green: 0xB3 / 255, blue: 0x6B / 255)
    static let soft = Color.white.opacity(0.7)
}

enum WidgetText {
    /// A time without AM or PM, the way the big numbers show it.
    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let h24 = parts.hour ?? 0, m = parts.minute ?? 0
        let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        let h = twelve ? (h24 % 12 == 0 ? 12 : h24 % 12) : h24
        return String(format: "%d:%02d", h, m)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Thursday, December 17": the line over the numbers when they are the clock.
    static func date(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide).month(.wide).day()) }

    /// "7:04" for seven hours and four minutes.
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func hoursAndMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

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

extension SkyColor {
    var widgetColor: Color { Color(red: r, green: g, blue: b) }
}

extension Font {
    /// Sora, the app's numbers face, bundled with the widgets.
    static func sora(_ size: CGFloat, _ name: String = "Sora-Thin") -> Font { .custom(name, fixedSize: size) }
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

// MARK: - The scene every widget stands in

/// Each widget is a window onto the app's first screen, as the widget mockups have it: the same sky, the same NOCTIS on
/// the same sill, shrunk and moved (`WidgetArt.Layout.window`).
struct PageWindow {
    let layout: WidgetArt.Layout
    var k: Double { layout.window.scale }
    var size: CGSize { CGSize(width: layout.size.width, height: layout.size.height) }
    /// Where the page's top left corner is in the widget.
    var origin: CGPoint {
        let w = layout.window
        return CGPoint(x: w.anchorX - 201 * w.scale, y: w.anchorY - 514 * w.scale)
    }
}

/// The app's own sky (SkyPainter), drawn still, through the widget's window. The page is repeated to either side, as the
/// widget is wider than the page it looks onto.
struct WidgetSky: View {
    let look: SkyLook
    let date: Date
    let window: PageWindow

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(look.gradient.first?.color ?? .black))
            let k = window.k, o = window.origin
            let shift = window.layout.window.skyShift * k
            let pageW = 402 * k
            let first = Int(floor((o.x + shift) / pageW)) + 1
            for tile in -first...(-first + Int(ceil(size.width / pageW)) + 1) {
                var g = ctx
                g.translateBy(x: o.x + shift + Double(tile) * pageW, y: o.y)
                g.scaleBy(x: k, y: k)
                let painter = SkyPainter(g: g, size: CGSize(width: 402, height: 874), look: look, parts: [(look, 1)], sunDate: date,
                                         t: 0, still: true, sill: (452.6 / 874, 528.6 / 874))
                painter.paintBack()
                painter.paintFall()
            }
        }
    }
}

/// The rain, snow and mist in front of NOCTIS, through the same window.
struct WidgetSkyFront: View {
    let look: SkyLook
    let date: Date
    let window: PageWindow

    var body: some View {
        Canvas { ctx, size in
            let k = window.k, o = window.origin, pageW = 402 * k
            for tile in -1...1 {
                var g = ctx
                g.translateBy(x: o.x + Double(tile) * pageW, y: o.y)
                g.scaleBy(x: k, y: k)
                SkyPainter(g: g, size: CGSize(width: 402, height: 874), look: look, parts: [(look, 1)], sunDate: date,
                           t: 0, still: true, sill: (452.6 / 874, 528.6 / 874)).paintFront()
            }
        }
        .allowsHitTesting(false)
    }
}

/// The big numbers in Sora Thin, placed as the mockup places them: `top` is the top of a line as tall as the type.
struct WidgetNumerals: View {
    enum Anchor { case left(CGFloat), centre }
    let text: String
    let size: CGFloat
    let top: CGFloat
    var anchor: Anchor = .centre
    var tracking: CGFloat = -0.07
    let width: CGFloat

    var body: some View {
        let ascender = UIFont(name: "Sora-Thin", size: size)?.ascender ?? size * 0.95
        let line = Text(text)
            .font(.custom("Sora-Thin", fixedSize: size))
            .kerning(tracking * size)
            .lineLimit(1)
            .fixedSize()
        switch anchor {
        case .centre:
            line.frame(width: width).offset(y: top + 0.852 * size - ascender)
        case .left(let x):
            line.offset(x: x, y: top + 0.852 * size - ascender)
        }
    }
}

/// NOCTIS on its sill: the 3D picture the app drew for this window and face, or until it has, the mockup's own picture
/// (night or day) set in the same place.
struct NoctisPicture: View {
    let window: PageWindow
    let mood: WidgetMood
    let look: SkyLook

    var body: some View {
        if let image = WidgetStore.picture(window.layout, mood) {
            accented(Image(uiImage: image).resizable())
                .frame(width: window.size.width, height: window.size.height)
        } else {
            bundled
        }
    }

    @ViewBuilder private func accented(_ image: Image) -> some View {
        if #available(iOS 18.0, *) {
            // In a tinted Home Screen the picture keeps its light and shade, in the owner's colour.
            image.widgetAccentedRenderingMode(.desaturated)
        } else {
            image
        }
    }

    /// The mockup's renders of NOCTIS, as they were placed on the page (top 199.95, 402.48 by 382.64), with the sill's
    /// own stone repeated out to the widget's edges.
    private var bundled: some View {
        let name = mood == .closed ? "night-closed" : (look.isDay ? "day-open" : "night-open")
        let k = window.k, o = window.origin
        return ZStack(alignment: .topLeading) {
            if let sill = UIImage(named: "noctis-\(name)-sill.png") {
                Image(uiImage: sill).resizable(resizingMode: .tile)
                    .frame(width: window.size.width, height: 130 * k)
                    .offset(y: o.y + 452.6 * k)
                    .scaleEffect(x: 1, y: 1)
            }
            if let picture = UIImage(named: "noctis-\(name).png") {
                accented(Image(uiImage: picture).resizable())
                    .frame(width: 402.48 * k, height: 382.64 * k)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.02), .init(color: .black, location: 0.16),
                                                 .init(color: .black, location: 0.84), .init(color: .clear, location: 0.98)],
                                         startPoint: .leading, endPoint: .trailing))
                    .offset(x: o.x - 0.24 * k, y: o.y + 199.95 * k)
            }
        }
        .frame(width: window.size.width, height: window.size.height, alignment: .topLeading)
    }
}

/// What every full-colour widget shares: the sky with the big numbers set in Difference over it, NOCTIS, the rain in
/// front, then the words.
struct StageCanvas<Numbers: View, Words: View>: View {
    let entry: StageEntry
    let layout: WidgetArt.Layout
    let mood: WidgetMood
    @ViewBuilder var numbers: () -> Numbers
    @ViewBuilder var words: () -> Words
    @Environment(\.widgetRenderingMode) var renderingMode

    var body: some View {
        let look = entry.look
        let full = renderingMode == .fullColor
        let window = PageWindow(layout: layout)
        ZStack(alignment: .topLeading) {
            if full {
                ZStack(alignment: .topLeading) {
                    WidgetSky(look: look, date: entry.date, window: window)
                    numbers().foregroundStyle(.white).blendMode(.difference)
                }
                .compositingGroup()
            } else {
                numbers().foregroundStyle(.white).widgetAccentable()
            }
            NoctisPicture(window: window, mood: mood, look: look)
                .opacity(full ? 1 : 0.75)
                .allowsHitTesting(false)
            if full { WidgetSkyFront(look: look, date: entry.date, window: window) }
            words()
        }
        .frame(width: window.size.width, height: window.size.height, alignment: .topLeading)
        .containerBackground(for: .widget) {
            if full { WidgetSky(look: look, date: entry.date, window: window) } else { Color.clear }
        }
    }
}

/// The line at the top of a widget: NOCTIS's eyes, or the weather's icon, then a few words.
struct Caption: View {
    let text: String
    var closed = false
    var icon: String?
    var dark = false
    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 13, height: 13)
            } else {
                EyesMark(closed: closed)
            }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .kerning(-0.05)
        .foregroundStyle(dark ? Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.78) : .white.opacity(0.88))
        .widgetAccentable()
    }
}

/// The widgets' buttons: cream with dark words, or clear glass.
struct LinkButton: View {
    let title: String
    let link: WidgetLink
    var cream = true
    var icon: String?
    var size: CGFloat = 14
    var body: some View {
        Link(destination: link.url) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: size - 2, weight: .semibold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: size, weight: cream ? .semibold : .medium))
            .foregroundStyle(cream ? WidgetInk.ink : .white)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
            .background(Capsule().fill(cream ? WidgetInk.cream : Color.white.opacity(0.16)))
            .overlay(Capsule().strokeBorder(.white.opacity(cream ? 0 : 0.22), lineWidth: 0.5))
        }
    }
}

/// The large widget's card: the app's dark glass, smaller.
struct WidgetGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content
            .background(shape.fill(LinearGradient(colors: [Color(red: 14 / 255, green: 14 / 255, blue: 30 / 255).opacity(0.55),
                                                           Color(red: 14 / 255, green: 14 / 255, blue: 30 / 255).opacity(0.42)],
                                                  startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .overlay(shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .clear, location: 0.1)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1).padding(0.5))
    }
}

/// "in 8 hr, 15 min", counting down by itself (Lock Screen).
struct Countdown: View {
    let to: Date
    var body: some View {
        (Text("in ") + Text(to, style: .relative))
            .monospacedDigit()
    }
}

/// "Lecture 8:30 AM" style facts in one line: the label quieter, the value bold.
struct FactLine: View {
    let label: String
    let value: String
    var body: some View {
        (Text(label + " ").foregroundStyle(.white.opacity(0.7)) + Text(value).fontWeight(.semibold).foregroundStyle(.white))
            .font(.system(size: 12))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - Tonight

struct TonightWidgetView: View {
    let entry: StageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        case .accessoryCircular: circular
        case .systemMedium: medium
        case .systemLarge: large
        default: small
        }
    }

    private var m: WidgetMoment { entry.moment }

    /// The big numbers: the next alarm, or with none the clock at this entry (the widget redraws each minute then).
    private var numerals: String { m.countsDown ? m.numerals : (m.mood == .closed ? m.numerals : WidgetText.clock(entry.date)) }

    /// "in 8 h 15 min", for this entry's minute.
    private var countdown: String? {
        guard m.countsDown, let at = entry.alarmAt else { return nil }
        return StageWords.until(at.timeIntervalSince(entry.date))
    }

    /// The caption's day ("Tomorrow"), or all of it when it has no parts.
    private var dayWord: String { m.caption.components(separatedBy: " · ").last ?? m.caption }

    /// Dark words on a bright sky, white words on every other.
    private var dark: Bool { (entry.look.gradient.first?.luminance ?? 0) > 0.55 && entry.look.tone.light > 0.5 }

    private var small: some View {
        StageCanvas(entry: entry, layout: .small, mood: m.mood) {
            WidgetNumerals(text: numerals, size: 60, top: 26, anchor: .left(11), width: 170)
        } words: {
            ZStack(alignment: .topLeading) {
                Caption(text: dayWord, closed: m.mood == .closed, dark: dark)
                    .offset(x: 14, y: 13)
                Text(countdown.map { $0.replacingOccurrences(of: " h ", with: " h\n") } ?? m.strong)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineSpacing(0)
                    .foregroundStyle(dark ? Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.78) : .white.opacity(0.92))
                    .frame(width: 66, alignment: .leading)
                    .lineLimit(3)
                    .offset(x: 14, y: 88)
            }
        }
        .widgetURL(m.countsDown ? WidgetLink.wakeTime.url : m.action.url)
    }

    private var medium: some View {
        StageCanvas(entry: entry, layout: .medium, mood: m.mood) {
            WidgetNumerals(text: numerals, size: 62, top: 22, anchor: .left(186), tracking: -0.06, width: 364)
        } words: {
            ZStack(alignment: .topLeading) {
                Caption(text: m.caption, closed: m.mood == .closed)
                    .frame(width: 160, alignment: .leading)
                    .offset(x: 190, y: 14)
                VStack(alignment: .leading, spacing: 4) {
                    if m.rows.isEmpty {
                        Text(m.strong).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    }
                    ForEach(Array(m.rows.prefix(2).enumerated()), id: \.offset) { _, row in
                        FactLine(label: row.label, value: row.value)
                    }
                }
                .frame(width: 160, alignment: .leading)
                .offset(x: 190, y: 82)
                LinkButton(title: m.button, link: m.action, icon: m.action == .startSleep ? "moon.fill" : nil, size: 13.5)
                    .frame(width: 160)
                    .offset(x: 190, y: 170 - 14 - 34)
            }
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    private var large: some View {
        StageCanvas(entry: entry, layout: .large, mood: m.mood) {
            WidgetNumerals(text: numerals, size: 132, top: 54, width: 364)
        } words: {
            ZStack(alignment: .topLeading) {
                HStack {
                    if let w = entry.weather {
                        Caption(text: "\(w.place) · \(w.condition.words) \(w.temperature)°",
                                icon: WidgetText.symbol(w.condition, day: entry.look.isDay))
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 5) { Text("NOCTIS"); EyesMark(closed: m.mood == .closed) }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9 * 0.88))
                }
                .frame(width: 364 - 32)
                .offset(x: 16, y: 15)
                Text(countdown.map { m.caption + " · " + $0 } ?? m.caption)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85 * 0.88))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 364)
                    .offset(y: 40)
                panel
                    .frame(width: 364 - 20, height: 150)
                    .offset(x: 10, y: 382 - 10 - 150)
            }
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(m.strong) + Text(m.soft.map { " " + $0 } ?? "").foregroundStyle(.white.opacity(0.62)))
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(height: 28, alignment: .top)
                .padding(.top, 12)
            ForEach(Array(m.rows.prefix(2).enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5)
                    HStack {
                        Text(row.label).foregroundStyle(.white.opacity(0.66))
                        Spacer(minLength: 8)
                        Text(row.value).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.system(size: 12.5))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(height: 29.5)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                LinkButton(title: m.button, link: m.action)
                if m.countsDown {
                    Spacer(minLength: 12)
                    LinkButton(title: "Change", link: .wakeTime, cream: false).frame(width: 112)
                }
            }
            .padding(.bottom, -2)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .foregroundStyle(.white)
        .modifier(WidgetGlass())
    }

    // Lock Screen: one colour, drawn by the system.

    @ViewBuilder private var inline: some View {
        if let at = entry.alarmAt, m.countsDown {
            Label("Alarm \(WidgetText.time(at))", systemImage: "alarm")
        } else {
            Text(m.caption)
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                EyesMark(closed: m.mood == .closed)
                Text("NOCTIS").font(.system(size: 13, weight: .semibold))
            }
            .widgetAccentable()
            if let at = entry.alarmAt, m.countsDown {
                Text(WidgetText.time(at)).font(.sora(26, "Sora-Light")).lineLimit(1).minimumScaleFactor(0.7)
                Countdown(to: at).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            } else {
                Text(m.strong).font(.system(size: 14, weight: .semibold)).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetLink.tonight.url)
    }

    @ViewBuilder private var circular: some View {
        Group {
            if let at = entry.alarmAt, m.countsDown, let bed = entry.board?.bedtime, bed < at {
                ProgressView(timerInterval: bed...at, countsDown: false) {
                    Text("Night")
                } currentValueLabel: {
                    VStack(spacing: 1) {
                        EyesMark(closed: m.mood == .closed)
                        Text(m.numerals).font(.system(size: 12, weight: .bold)).monospacedDigit().minimumScaleFactor(0.7)
                    }
                }
                .progressViewStyle(.circular)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 2) {
                        EyesMark(closed: m.mood == .closed)
                        Text(m.numerals).font(.system(size: 12, weight: .bold)).monospacedDigit().minimumScaleFactor(0.7)
                    }
                }
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetLink.tonight.url)
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}

// MARK: - Weather

struct WeatherWidgetView: View {
    let entry: StageEntry

    var body: some View {
        let w = entry.weather
        let day = entry.look.isDay
        StageCanvas(entry: entry, layout: .small, mood: mood) {
            WidgetNumerals(text: w.map { "\($0.temperature)°" } ?? "–", size: 70, top: 22, anchor: .left(10), tracking: -0.06, width: 170)
        } words: {
            ZStack(alignment: .topLeading) {
                Caption(text: w?.place ?? "Add your place", icon: WidgetText.symbol(w?.condition, day: day))
                    .offset(x: 14, y: 12)
                Text(w?.advice ?? "Open NOCTIS to add where you live.")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineSpacing(0)
                    .foregroundStyle(.white)
                    .lineLimit(2).frame(width: 74, alignment: .leading)
                    .offset(x: 14, y: 98)
                if let line = w?.sunLine(at: entry.date, time: WidgetText.time) {
                    Text(line).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.8 * 0.88)).lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 84, alignment: .leading)
                        .offset(x: 14, y: 170 - 12 - 14)
                }
            }
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    /// NOCTIS's face follows the weather, the way the Tonight page has it.
    private var mood: WidgetMood {
        switch entry.weather?.condition {
        case .snow: return .happy
        case .fog: return .sleepy
        default: return entry.moment.mood == .closed ? .closed : .open
        }
    }
}

// MARK: - Last night

struct LastNightWidgetView: View {
    let entry: StageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let night = entry.board?.lastNight
        let mood = night?.mood ?? .closed
        let rest = night.map { WidgetText.duration($0.rest) } ?? "–"
        if family == .systemMedium {
            StageCanvas(entry: entry, layout: .medium, mood: mood) {
                WidgetNumerals(text: rest, size: 62, top: 22, anchor: .left(186), tracking: -0.06, width: 364)
            } words: {
                ZStack(alignment: .topLeading) {
                    Caption(text: title).offset(x: 190, y: 14)
                    if let night {
                        Text(night.comparison ?? "Estimated from room sound.")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            .frame(width: 160, alignment: .leading)
                            .offset(x: 190, y: 84)
                        bars(night.levels).frame(width: 104, alignment: .leading).offset(x: 190, y: 106)
                        Text(span(night))
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.75 * 0.88))
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: 110, alignment: .leading)
                            .offset(x: 190, y: 170 - 13 - 14)
                        Text(night.weekAverage.map { "Week " + WidgetText.hoursAndMinutes($0) } ?? "").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.75 * 0.88))
                            .frame(width: 160, alignment: .trailing)
                            .offset(x: 190, y: 170 - 13 - 14)
                    } else {
                        Text("No nights yet. Start sleep tonight and the morning’s report is here.")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(3)
                            .frame(width: 160, alignment: .leading)
                            .offset(x: 190, y: 84)
                    }
                }
            }
            .widgetURL(WidgetLink.sleep.url)
        } else {
            StageCanvas(entry: entry, layout: .small, mood: mood) {
                WidgetNumerals(text: rest, size: 60, top: 26, anchor: .left(11), width: 170)
            } words: {
                ZStack(alignment: .topLeading) {
                    Caption(text: title).offset(x: 14, y: 13)
                    Text(night.map { "Slept " + span($0).replacingOccurrences(of: " to ", with: "\nto ") } ?? "No nights yet")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 72, alignment: .leading)
                        .lineLimit(3)
                        .offset(x: 14, y: 88)
                }
            }
            .widgetURL(WidgetLink.sleep.url)
        }
    }

    private var title: String {
        let hour = Calendar.current.component(.hour, from: entry.date)
        return hour >= 4 && hour < 11 && entry.board?.lastNight != nil ? "Good morning" : "Last night"
    }

    private func span(_ night: WidgetNight) -> String {
        "\(WidgetText.time(night.start)) to \(WidgetText.time(night.end))"
    }

    /// The night as thin bars, estimated from room sound: deep sleep low and amber, awake high and bright.
    @ViewBuilder private func bars(_ levels: [Double]) -> some View {
        if levels.isEmpty {
            Text("Estimated from room sound").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.7))
        } else {
            HStack(alignment: .bottom, spacing: 1.2) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, depth in
                    Capsule()
                        .fill(depth > 0.9 ? WidgetInk.amber : Color.white.opacity(depth < 0.1 ? 0.95 : 0.5))
                        .frame(height: 6 + (1 - depth) * 18)
                }
            }
            .frame(height: 26, alignment: .bottom)
            .accessibilityLabel("The night, estimated from room sound")
        }
    }
}
