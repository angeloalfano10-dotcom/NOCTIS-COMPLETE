import Foundation
import SwiftUI
import UIKit
import NoctisCore
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Keeps the widgets in step with the app: writes what they show for the next day into the shared App Group, draws the
/// pictures of the lake and of last night they stand on, and asks the system to redraw them.
@MainActor
enum WidgetPublisher {
    /// Goes up with every erase, so words worked out before it are not written after it.
    private static var erased = 0

    static func publish(model: AppModel, sleep: SleepSession, now: Date = Date(), pictures: Bool) async {
        let events = model.events, start = erased
        let inputs = WidgetPlanner.Inputs(
            linked: model.linked,
            reach: model.reach,
            boardOffline: model.remote?.boardOffline == true,
            bedside: model.remote?.bedside == true,
            isTracking: sleep.isTracking || model.remote?.tracking == true,
            trackingStarted: sleep.started ?? model.remote?.night,
            alarms: model.displayedAlarms,
            latestNight: sleep.book.latest,
            weather: model.current,
            firstEvent: { t in
                guard let events, let first = Words.firstEvent(on: Words.comingMorningKey(from: t), in: events) else { return nil }
                return first.allDay ? first.title : "\(first.title) \(clock(first.time))"
            },
            time: { $0.formatted(date: .omitted, time: .shortened) },
            clock: { Numerals.time($0) })
        let moments = WidgetPlanner.moments(from: now, inputs: inputs)
        let alarmAt = model.displayedAlarms.flatMap { DeviceAlarm.nextRing($0, after: now)?.at }
        let place = model.local.place

        var night: WidgetNight?, shown: ReadNight?
        if let last = sleep.book.latest, last.hasObservedData {
            let desk = SleepDesk.shared, read = await desk.read(last), known = read.estimate.isReadable
            let others = desk.insights.nights.suffix(8).filter { $0.id != last.id && $0.estimate.isReadable && $0.estimate.isWhole }.map { $0.estimate.asleep * 60 }
            night = WidgetNight(start: last.start, end: last.end, rest: known ? read.estimate.asleep * 60 : last.inBed,
                                weekAverage: known && read.estimate.isWhole && others.count >= 3 ? others.reduce(0, +) / Double(others.count) : nil,
                                levels: known ? WidgetNight.ridge(read.estimate.stages) : [],
                                headline: known ? Self.headline(desk.insights.reading(of: read).headline) : nil,
                                deep: known ? read.estimate.minutes(.deep) * 60 : nil)
            shown = read
        }

        guard start == erased else { return }
        let board = WidgetBoard(
            savedAt: now, linked: model.linked, alarmAt: alarmAt,
            bedtime: alarmAt.map { $0.addingTimeInterval(-TonightPanel.sleepGoal) },
            firstEvent: inputs.firstEvent(now), weather: model.current.map(WidgetWeather.init),
            latitude: place?.lat, longitude: place?.lon, lastNight: night, moments: moments, alarms: model.displayedAlarms)
        if let data = board.encoded() {
            UserDefaults(suiteName: NextAlarmSnapshot.appGroup)?.set(data, forKey: WidgetBoard.storageKey)
        }

        reload()
        if pictures, await WidgetPictures.shared.draw(night: shown, latitude: place?.lat, longitude: place?.lon, now: now) { reload() }
    }

    /// "Your night" is the Sleep page's title for a night it can't compare yet; on a widget it says nothing.
    private static func headline(_ words: String) -> String? { words == "Your night" ? nil : words }

    /// Takes the nights off the widgets at once: the pictures drawn from them, and everything the app wrote for the widgets to say.
    static func erase() {
        erased += 1
        UserDefaults(suiteName: NextAlarmSnapshot.appGroup)?.removeObject(forKey: WidgetBoard.storageKey)
        UserDefaults(suiteName: NextAlarmSnapshot.appGroup)?.removeObject(forKey: WidgetForecast.storageKey)
        WidgetPictures.shared.erase()
        reload()
    }

    private static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Writes the widgets once more as the app goes to the background, asking for the few seconds that takes. Pictures are drawn
    /// while the app is in front: iOS doesn't let an app draw from the background.
    static func publishBeforeSuspending(model: AppModel, sleep: SleepSession) {
        let ask = BackgroundAsk()
        ask.id = UIApplication.shared.beginBackgroundTask(withName: "Widgets") { ask.end() }
        Task { @MainActor in
            await publish(model: model, sleep: sleep, pictures: false)
            ask.end()
        }
    }

    /// "08:30" from the calendar, the way the phone writes times ("8:30 AM").
    private static func clock(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
        else { return hhmm }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// The few seconds asked of iOS to finish the widgets, given back once, whichever comes first: done or out of time.
@MainActor
private final class BackgroundAsk {
    var id = UIBackgroundTaskIdentifier.invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Draws the pictures the widgets stand on, in the app's own world: the Alps, the lake and NOCTIS in the light of every hour of
/// today, and last night's mountains. Nothing on the screen moves for it.
@MainActor
final class WidgetPictures {
    static let shared = WidgetPictures()
    private static let hoursKey = "noctis.widgets.hours", nightKey = "noctis.widgets.night", version = 3
    private var busy = false
    /// Goes up with every erase, so a picture that was being drawn then is not kept.
    private var erased = 0
    /// Whether the pictures being drawn have a night in them.
    private var drawsNight = false

    private struct Shot {
        /// The page in half points. The subject stands in its middle, and the widget shows its left or its right part.
        var page: Double, k: Double, horizon: Double, y: Double
        var fromRight = false
    }

    private static func lake(_ size: WidgetScene.Size) -> Shot {
        switch size {
        case .small: return Shot(page: 460, k: 13, horizon: 226, y: 234)
        case .medium: return Shot(page: 1060, k: 21, horizon: 196, y: 210, fromRight: true)
        case .large: return Shot(page: 728, k: 22, horizon: 428, y: 446)
        }
    }

    private static func night(_ size: WidgetScene.Size) -> Shot {
        switch size {
        case .small: return shot(page: 340, k: 18, horizon: 300, height: 340)
        case .medium: return shot(page: 1040, k: 27, horizon: 292, height: 340)
        case .large: return shot(page: 728, k: 40, horizon: 560, height: 764)
        }
    }

    /// Close to the water, as the Sleep page has it: where NOCTIS would stand follows from how high the eye is.
    private static func shot(page: Double, k: Double, horizon: Double, height: Double) -> Shot {
        let pitch = atan((height / 2 - horizon) / (WorldFrame.distance * k)), eye = 0.8
        return Shot(page: page, k: k, horizon: horizon, y: height / 2 - k * (4.6 + WorldFrame.distance * sin(pitch) - eye) / cos(pitch))
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NextAlarmSnapshot.appGroup)?
            .appendingPathComponent(WidgetScene.folder, isDirectory: true)
    }

    /// Deletes every picture. The night's mountains stand behind the lake as well, so those go too; the lake is drawn again when the
    /// app next publishes.
    func erase() {
        erased += 1
        UserDefaults.standard.removeObject(forKey: Self.nightKey)
        UserDefaults.standard.removeObject(forKey: Self.hoursKey)
        if let folder = Self.folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// Deletes the pictures of a night that is no longer there. True when there was one.
    private func dropNight() -> Bool {
        guard let folder = Self.folder else { return false }
        if drawsNight { erased += 1 }
        UserDefaults.standard.removeObject(forKey: Self.nightKey)
        var dropped = false
        for size in WidgetScene.Size.allCases {
            dropped = (try? FileManager.default.removeItem(at: folder.appendingPathComponent(WidgetScene.night(size)))) != nil || dropped
        }
        return dropped
    }

    /// Draws only what is out of date. True when something changed.
    func draw(night: ReadNight?, latitude: Double?, longitude: Double?, now: Date) async -> Bool {
        var wrote = night == nil && dropNight()
        guard !busy, let folder = Self.folder, let renderer = WorldRenderer.shared else { return wrote }
        let start = erased
        // The Alps are read from disk after launch; pictures wait for them.
        var tries = 0
        while World.shared.ranges.alps == nil, tries < 40 {
            tries += 1
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard World.shared.ranges.alps != nil, !busy, start == erased else { return wrote }
        busy = true
        drawsNight = night != nil
        defer {
            busy = false
            drawsNight = false
            renderer.picturesDone()
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // What older versions drew.
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().appendingPathComponent("WidgetArt-BlackFace"))
        let defaults = UserDefaults.standard, calendar = Calendar.current
        // The light of a day changes slowly: a week at the same place looks the same.
        let week = (calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: now).day ?? 0) / 7
        let nightFor = night.map { "\(Self.version) \($0.id) \(Int($0.estimate.asleep))" } ?? ""
        let hoursFor = "\(nightFor) \(Self.version) \(week) \(latitude.map { Int($0) } ?? 99) \(longitude.map { Int($0) } ?? 999) \(TimeZone.current.secondsFromGMT(for: now))"
        let midnight = calendar.startOfDay(for: now)
        // The night's own range stands behind NOCTIS as well.
        var range: RangeMesh?
        if let night { range = await World.shared.ranges.mesh(night) }

        if night != nil, defaults.string(forKey: Self.nightKey) != nightFor {
            let world = Self.world(.sleep, latitude, longitude, midnight)
            world.ranges.stand(range)
            world.day.jump(world.dawnNow)
            world.tail.jump(world.dawnNow)
            var all = true
            for size in WidgetScene.Size.allCases {
                all = await take(world, Self.night(size), size, to: folder.appendingPathComponent(WidgetScene.night(size)), renderer, since: start) && all
            }
            if all { defaults.set(nightFor, forKey: Self.nightKey); wrote = true }
        }

        if defaults.string(forKey: Self.hoursKey) != hoursFor {
            let world = Self.world(.tonight, latitude, longitude, midnight)
            world.ranges.stand(range)
            let first = calendar.component(.hour, from: now)
            var all = true
            // This hour first, so what is on the Home Screen now is right soonest.
            for step in 0..<24 {
                let hour = (first + step) % 24, minute = Double(hour * 60 + 30)
                world.day.jump(minute)
                world.tail.jump(minute)
                world.star.jump(hour >= 21 || hour < 5 ? 0.7 : 0)
                world.face.feeling = hour < 6 ? .asleep : hour >= 22 ? .sleepy : hour < 10 ? .happy : .open
                world.house.jump(hour < 6 ? 0.25 : 1)
                world.face.step(1 / 60, still: true)
                for size in WidgetScene.Size.allCases {
                    all = await take(world, Self.lake(size), size, to: folder.appendingPathComponent(WidgetScene.hour(size, hour)), renderer, since: start) && all
                }
                guard all else { break }
            }
            if all { defaults.set(hoursFor, forKey: Self.hoursKey); wrote = true }
        }
        return wrote
    }

    private static func world(_ place: World.Place, _ latitude: Double?, _ longitude: Double?, _ midnight: Date) -> World {
        let world = World(ranges: Ranges(like: World.shared.ranges))
        world.still = true
        world.whole = true
        world.follow(latitude: latitude, longitude: longitude, midnight: midnight)
        world.set(now: 1274)
        world.arrive(place)
        world.clockSeen.jump(0)
        return world
    }

    private func take(_ world: World, _ shot: Shot, _ size: WidgetScene.Size, to url: URL, _ renderer: WorldRenderer, since start: Int) async -> Bool {
        guard UIApplication.shared.applicationState == .active, start == erased else { return false }
        let points = size.points, height = points.height * 2
        world.pageHeight = height
        world.k.jump(shot.k)
        world.hor.jump(shot.horizon)
        world.y.jump(shot.y)
        world.pole.jump(size == .large ? 150 : 60)
        world.dusk.jump(height + 60)
        let pixels = 1.25, wide = Int((points.width * 2 * pixels).rounded()), high = Int((height * pixels).rounded())
        guard let full = await renderer.picture(world.frame(pageWidth: shot.page), width: Int((shot.page * pixels).rounded()), height: high) else { return false }
        let saved = await Task.detached(priority: .utility) {
            // The subject stands in the middle of a wider page: cut so it stands where the widget wants it.
            let from = shot.fromRight ? max(0, full.width - wide) : 0
            guard let cut = full.cropping(to: CGRect(x: from, y: 0, width: min(wide, full.width), height: high)),
                  let data = UIImage(cgImage: cut).jpegData(compressionQuality: 0.88) else { return false }
            return (try? data.write(to: url, options: .atomic)) != nil
        }.value
        // Erased while this one was drawn: it goes as well.
        guard start == erased else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        // Room for the screen between two pictures.
        try? await Task.sleep(for: .milliseconds(50))
        return saved
    }
}

/// Where a tap on a widget, or the Start sleep control, asked to go. The app looks here when it opens.
@MainActor @Observable
final class WidgetInbox {
    static let shared = WidgetInbox()
    var pending: WidgetLink?

    /// The Start sleep control leaves its ask in the App Group: picked up here when the app comes to the front.
    func collectFromControl() {
        let defaults = UserDefaults(suiteName: NextAlarmSnapshot.appGroup)
        guard let raw = defaults?.string(forKey: StartSleepIntent.pendingKey) else { return }
        defaults?.removeObject(forKey: StartSleepIntent.pendingKey)
        // An ask older than a minute was not meant for now.
        let at = defaults?.double(forKey: StartSleepIntent.pendingAtKey) ?? 0
        guard Date().timeIntervalSince1970 - at < 60, let link = WidgetLink(rawValue: raw) else { return }
        pending = link
    }
}
