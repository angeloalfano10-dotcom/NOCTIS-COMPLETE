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
            return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: "NOCTIS isn’t linked",
                                strong: "NOCTIS isn’t linked.", soft: "Link it to set your alarms.", button: "Link NOCTIS",
                                action: .device, mood: .sad, countsDown: false)
        }
        if let at = snapshot.nextRingAt, at > date {
            return WidgetMoment(at: date, numerals: WidgetText.clock(at), caption: "Next alarm · \(StageWords.day(of: at, from: date))",
                                strong: "Your alarm is set.", soft: "NOCTIS has it.", button: "Open NOCTIS", action: .tonight,
                                mood: .open, countsDown: true)
        }
        return WidgetMoment(at: date, numerals: WidgetText.clock(date), caption: "No alarm set", strong: "No alarm set.",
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

    /// One entry each quarter hour for the next eight hours, so the sky, the words and NOCTIS's face follow the evening.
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
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: date)
            .replacingOccurrences(of: f.amSymbol, with: "")
            .replacingOccurrences(of: f.pmSymbol, with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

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

/// The sky of the moment (the app's own colours for the time and the weather), with stars, the sun or the moon on its arc,
/// clouds, rain, snow or fog, the way the app draws it.
struct SkyBackdrop: View {
    let look: SkyLook
    let date: Date

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let colors = look.gradient.map(\.widgetColor)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

            // Stars: the same field every time, fading with the dawn and the clouds.
            if look.stars > 0.02 {
                var seed: UInt64 = 0x9E3779B97F4A7C15
                func rnd() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                let count = Int(w * h / 900)
                for _ in 0..<count {
                    let x = rnd() * w, y = rnd() * h * 0.8, r = 0.35 + rnd() * 0.75, a = (0.25 + rnd() * 0.7) * look.stars
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(a)))
                }
            }

            // The sun or the moon on the arc, its feet low at the sides.
            let p = SkyArc.point(look.arcProgress)
            let span = SkyArc.footY - SkyArc.topY
            let bx = p.x * w, by = ((p.y - SkyArc.topY) / span * 0.78 + 0.1) * h
            let clarity = look.bodyClarity
            if clarity > 0.03 {
                let r = min(w, h) * 0.055
                if look.isDay {
                    ctx.fill(Path(ellipseIn: CGRect(x: bx - r * 6, y: by - r * 6, width: r * 12, height: r * 12)),
                             with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.8).opacity(0.55 * clarity), .clear]),
                                                   center: CGPoint(x: bx, y: by), startRadius: 0, endRadius: r * 6))
                    ctx.fill(Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: 2 * r, height: 2 * r)),
                             with: .color(Color(red: 1, green: 0.965, blue: 0.855).opacity(clarity)))
                } else {
                    let rm = r * 0.85
                    ctx.fill(Path(ellipseIn: CGRect(x: bx - rm * 5, y: by - rm * 5, width: rm * 10, height: rm * 10)),
                             with: .radialGradient(Gradient(colors: [Color(red: 0.7, green: 0.75, blue: 1).opacity(0.3 * clarity), .clear]),
                                                   center: CGPoint(x: bx, y: by), startRadius: 0, endRadius: rm * 5))
                    let disc = Path(ellipseIn: CGRect(x: bx - rm, y: by - rm, width: 2 * rm, height: 2 * rm))
                    ctx.fill(disc, with: .color(Color(red: 0.95, green: 0.94, blue: 0.9).opacity(clarity)))
                    // The dark part of the moon, from its real phase.
                    let lit = MoonPhase.illumination(at: date)
                    if lit < 0.97 {
                        var inner = ctx
                        inner.clip(to: disc)
                        let waxing = MoonPhase.age(at: date) < 14.77
                        let shift = rm * 2 * lit * (waxing ? -1 : 1)
                        inner.fill(Path(ellipseIn: CGRect(x: bx - rm + shift, y: by - rm, width: 2 * rm, height: 2 * rm)),
                                   with: .color(colors.first?.opacity(0.9 * clarity) ?? .black))
                    }
                }
            }

            // Clouds: soft puffs, darker in bad weather.
            if look.clouds > 0.05 {
                var layer = ctx
                layer.addFilter(.blur(radius: h * 0.06))
                let shade = 1 - look.cloudDarkness * 0.75
                let tone = Color(white: shade).opacity(0.25 + 0.55 * look.clouds)
                let puffs: [(Double, Double, Double)] = [(0.1, 0.12, 0.5), (0.62, 0.08, 0.55), (0.35, 0.3, 0.45), (0.85, 0.34, 0.4), (0.0, 0.45, 0.35)]
                for (i, (x, y, s)) in puffs.enumerated() where Double(i) < 1.5 + look.clouds * 4 {
                    layer.fill(Path(ellipseIn: CGRect(x: (x - s / 2) * w, y: y * h, width: s * w * 1.4, height: s * h * 0.45)), with: .color(tone))
                }
            }

            // Fog: pale bands low down.
            if look.fog > 0.05 {
                var layer = ctx
                layer.addFilter(.blur(radius: h * 0.05))
                for i in 0..<3 {
                    let y = h * (0.35 + Double(i) * 0.18)
                    layer.fill(Path(CGRect(x: -w * 0.1, y: y, width: w * 1.2, height: h * 0.12)), with: .color(.white.opacity(0.22 * look.fog)))
                }
            }

            // Rain and snow.
            if look.rain > 0.05 || look.snow > 0.05 {
                var seed: UInt64 = 0x2545F4914F6CDD1D
                func rnd() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                let drops = Int(w * h / 260 * max(look.rain, look.snow))
                for _ in 0..<drops {
                    let x = rnd() * w, y = rnd() * h
                    if look.snow > look.rain {
                        let r = 0.6 + rnd() * 1.1
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.55 + rnd() * 0.35)))
                    } else {
                        var line = Path()
                        let len = 6 + rnd() * 8
                        line.move(to: CGPoint(x: x, y: y))
                        line.addLine(to: CGPoint(x: x - len * 0.18, y: y + len))
                        ctx.stroke(line, with: .color(.white.opacity(0.18 + rnd() * 0.22)), lineWidth: 0.8)
                    }
                }
            }
        }
    }
}

/// NOCTIS on its sill: the 3D picture the app drew for this size and face, or a plain drawing of it until the app has.
struct NoctisPicture: View {
    let layout: WidgetArt.Layout
    let mood: WidgetMood
    let look: SkyLook

    var body: some View {
        if let image = WidgetStore.picture(layout, mood) {
            if #available(iOS 18.0, *) {
                // In a tinted Home Screen the picture keeps its light and shade, in the owner's colour.
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.desaturated).scaledToFill()
            } else {
                Image(uiImage: image).resizable().scaledToFill()
            }
        } else {
            GeometryReader { geo in drawn(in: geo.size) }
        }
    }

    /// The sill, and NOCTIS as a white box with its black screen and eyes.
    private func drawn(in size: CGSize) -> some View {
        let p = layout.placement
        let h = size.height * p.height, w = h * 0.93
        let cx = size.width * p.x, cy = size.height * p.y
        let floor = cy + h / 2
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [look.sillTop.widgetColor, look.sillFront.widgetColor], startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: max(size.height - floor + h * 0.12, 0))
                .offset(y: floor - h * 0.12)
            Ellipse().fill(.black.opacity(0.35)).blur(radius: h * 0.06)
                .frame(width: w * 1.25, height: h * 0.16)
                .offset(x: cx - w * 0.55, y: floor - h * 0.1)
            RoundedRectangle(cornerRadius: h * 0.12, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: w, height: h)
                .offset(x: cx - w / 2, y: cy - h / 2)
            RoundedRectangle(cornerRadius: h * 0.08, style: .continuous).fill(.black)
                .frame(width: w * 0.8, height: h * 0.78)
                .offset(x: cx - w * 0.4, y: cy - h * 0.39)
            HStack(spacing: w * 0.1) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(.white).frame(width: w * 0.1, height: mood == .closed ? h * 0.03 : (mood == .sleepy ? h * 0.1 : h * 0.2))
                }
            }
            .frame(width: w, height: h)
            .offset(x: cx - w / 2, y: cy - h / 2)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// The parts every full-colour widget shares: the sky, the big numbers in Sora Thin inverted against it, then NOCTIS.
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
        ZStack {
            if full {
                ZStack {
                    SkyBackdrop(look: look, date: entry.date)
                    numbers().foregroundStyle(.white).blendMode(.difference)
                }
                .compositingGroup()
            } else {
                numbers().foregroundStyle(.white).widgetAccentable()
            }
            NoctisPicture(layout: layout, mood: mood, look: look)
                .opacity(full ? 1 : 0.75)
                .allowsHitTesting(false)
            words()
        }
        .containerBackground(for: .widget) {
            if full { SkyBackdrop(look: look, date: entry.date) } else { Color.clear }
        }
    }
}

/// "in 8 hr, 15 min", counting down by itself.
struct Countdown: View {
    let to: Date
    var body: some View {
        (Text("in ") + Text(to, style: .relative))
            .monospacedDigit()
    }
}

struct Caption: View {
    let text: String
    var closed = false
    var body: some View {
        HStack(spacing: 5) {
            EyesMark(closed: closed)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(.white.opacity(0.9))
        .widgetAccentable()
    }
}

struct LinkButton: View {
    let title: String
    let link: WidgetLink
    var cream = true
    var icon: String?
    var body: some View {
        Link(destination: link.url) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(cream ? WidgetInk.ink : .white)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Capsule().fill(cream ? WidgetInk.cream : Color.white.opacity(0.16)))
            .overlay(Capsule().strokeBorder(.white.opacity(cream ? 0 : 0.22), lineWidth: 0.5))
        }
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

    private var small: some View {
        StageCanvas(entry: entry, layout: .small, mood: m.mood) {
            Text(m.numerals).font(.sora(58)).minimumScaleFactor(0.6).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 26).padding(.leading, 11)
        } words: {
            VStack(alignment: .leading, spacing: 0) {
                Caption(text: dayWord, closed: m.mood == .closed)
                Spacer().frame(height: 66)
                Group {
                    if m.countsDown, let at = entry.alarmAt { Countdown(to: at) } else { Text(m.strong) }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 70, alignment: .leading)
                .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.top, 13).padding(.leading, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .widgetURL(m.countsDown ? WidgetLink.wakeTime.url : m.action.url)
    }

    /// The caption's last part ("Tomorrow"), or all of it when it has no parts.
    private var dayWord: String {
        m.caption.components(separatedBy: " · ").last ?? m.caption
    }

    private var medium: some View {
        StageCanvas(entry: entry, layout: .medium, mood: m.mood) {
            Text(m.numerals).font(.sora(60)).minimumScaleFactor(0.6).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 26).padding(.leading, 182)
        } words: {
            HStack(spacing: 0) {
                Spacer(minLength: 0).frame(width: 186)
                VStack(alignment: .leading, spacing: 3) {
                    Caption(text: m.caption, closed: m.mood == .closed)
                    Spacer().frame(height: 62)
                    ForEach(Array(m.rows.prefix(2).enumerated()), id: \.offset) { _, row in
                        (Text(row.label + " ").foregroundStyle(WidgetInk.soft) + Text(row.value).fontWeight(.semibold))
                            .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    if m.rows.isEmpty { Text(m.strong).font(.system(size: 12, weight: .semibold)).lineLimit(2) }
                    Spacer(minLength: 4)
                    LinkButton(title: m.button, link: m.action, icon: m.action == .startSleep ? "moon.fill" : nil)
                }
                .foregroundStyle(.white)
                .padding(.vertical, 14).padding(.trailing, 14)
            }
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    private var large: some View {
        StageCanvas(entry: entry, layout: .large, mood: m.mood) {
            Text(m.numerals).font(.sora(128)).minimumScaleFactor(0.5).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 50)
        } words: {
            VStack(spacing: 0) {
                HStack {
                    if let w = entry.weather {
                        Label("\(w.place) · \(w.short)", systemImage: WidgetText.symbol(w.condition, day: entry.look.isDay))
                            .labelStyle(TightLabel())
                    }
                    Spacer()
                    HStack(spacing: 5) { Text("NOCTIS"); EyesMark(closed: m.mood == .closed) }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                Group {
                    if m.countsDown, let at = entry.alarmAt {
                        Text(m.caption + " · ") + Text("in ") + Text(at, style: .relative)
                    } else {
                        Text(m.caption)
                    }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.top, 10)
                Spacer(minLength: 0)
                panel
            }
            .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 10)
        }
        .widgetURL(WidgetLink.tonight.url)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(m.strong) + Text(m.soft.map { " " + $0 } ?? "").foregroundStyle(.white.opacity(0.62)))
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.85)
                .padding(.bottom, 6)
            ForEach(Array(m.rows.prefix(2).enumerated()), id: \.offset) { _, row in
                Divider().overlay(.white.opacity(0.18))
                HStack {
                    Text(row.label).foregroundStyle(WidgetInk.soft)
                    Spacer()
                    Text(row.value).fontWeight(.semibold).monospacedDigit()
                }
                .font(.system(size: 12.5))
                .lineLimit(1)
                .padding(.vertical, 7)
            }
            HStack(spacing: 8) {
                LinkButton(title: m.button, link: m.action)
                if m.countsDown { LinkButton(title: "Change", link: .wakeTime, cream: false).frame(width: 110) }
            }
            .padding(.top, 4)
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 0.05, green: 0.05, blue: 0.12).opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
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
            Text(w.map { "\($0.temperature)°" } ?? "–").font(.sora(66)).minimumScaleFactor(0.6).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 22).padding(.leading, 10)
        } words: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: WidgetText.symbol(w?.condition, day: day))
                    Text(w?.place ?? "Add your place").lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .widgetAccentable()
                Spacer().frame(height: 72)
                Text(w?.advice ?? "Open NOCTIS to add where you live.")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2).frame(width: 74, alignment: .leading)
                Spacer(minLength: 0)
                if let line = w?.sunLine(at: entry.date, time: WidgetText.time) {
                    Text(line).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                        .frame(width: 80, alignment: .leading).minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(.white)
            .padding(.top, 13).padding(.leading, 14).padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        if family == .systemMedium {
            StageCanvas(entry: entry, layout: .medium, mood: mood) {
                Text(night.map { WidgetText.duration($0.rest) } ?? "–").font(.sora(60)).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 26).padding(.leading, 182)
            } words: {
                HStack(spacing: 0) {
                    Spacer(minLength: 0).frame(width: 186)
                    VStack(alignment: .leading, spacing: 4) {
                        Caption(text: title)
                        Spacer().frame(height: 60)
                        if let night {
                            Text(night.comparison ?? "Estimated from room sound.").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            bars(night.levels)
                            Spacer(minLength: 0)
                            HStack {
                                Text(span(night))
                                Spacer()
                                if let avg = night.weekAverage { Text("Week \(WidgetText.hoursAndMinutes(avg))") }
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1).minimumScaleFactor(0.75)
                        } else {
                            Text("No nights yet. Start sleep tonight and the morning’s report is here.")
                                .font(.system(size: 12, weight: .semibold)).lineLimit(3)
                            Spacer(minLength: 0)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.vertical, 14).padding(.trailing, 14)
                }
            }
            .widgetURL(WidgetLink.sleep.url)
        } else {
            StageCanvas(entry: entry, layout: .small, mood: mood) {
                Text(night.map { WidgetText.duration($0.rest) } ?? "–").font(.sora(58)).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 26).padding(.leading, 11)
            } words: {
                VStack(alignment: .leading, spacing: 0) {
                    Caption(text: title)
                    Spacer().frame(height: 66)
                    Text(night.map(span) ?? "No nights yet")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 72, alignment: .leading)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                }
                .padding(.top, 13).padding(.leading, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
