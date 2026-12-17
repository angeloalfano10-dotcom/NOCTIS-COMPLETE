import Foundation
import Metal
import SceneKit
import SwiftUI
import UIKit
import NoctisCore
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Keeps the widgets in step with the app: writes what they show for the next day into the shared App Group, draws the
/// pictures of NOCTIS they stand on, and asks the system to redraw them.
@MainActor
enum WidgetPublisher {
    /// What the last pictures were drawn for, so they are only drawn again when the light or the faces change.
    private static var drawnFor: String?
    private static var drawnAt: Date?

    static func publish(model: AppModel, sleep: SleepSession, now: Date = Date(), pictures: Bool) async {
        let events = model.events
        let inputs = WidgetPlanner.Inputs(
            linked: model.linked,
            reach: model.reach,
            boardOffline: model.remote?.boardOffline == true,
            bedside: model.remote?.bedside == true,
            isTracking: sleep.isTracking || model.remote?.tracking == true,
            trackingStarted: sleep.started ?? model.remote?.night,
            alarms: model.alarms,
            latestNight: sleep.book.latest,
            weather: model.current,
            firstEvent: { t in
                guard let events, let first = Words.firstEvent(on: Words.tomorrowKey(from: t), in: events) else { return nil }
                return first.allDay ? first.title : "\(first.title) \(clock(first.time))"
            },
            time: { $0.formatted(date: .omitted, time: .shortened) },
            clock: { Numerals.time($0) })
        let moments = WidgetPlanner.moments(from: now, inputs: inputs)
        let alarmAt = model.alarms.flatMap { DeviceAlarm.nextRing($0, after: now)?.at }
        let place = model.local.place

        var night: WidgetNight?
        if let last = sleep.book.latest {
            let review = WeeklySleepReview.build(from: sleep.book.nights, endingOn: now)
            night = WidgetNight(start: last.fellAsleep ?? last.start, end: last.wokeUp ?? last.end, rest: SleepTab.rest(last),
                                weekAverage: review.averageEstimatedDuration,
                                levels: WidgetNight.bars(last.stages.map { Double($0.depth) / 3 }, count: 48))
        }

        let board = WidgetBoard(
            savedAt: now, linked: model.linked, alarmAt: alarmAt,
            bedtime: alarmAt.map { $0.addingTimeInterval(-TonightPanel.sleepGoal) },
            firstEvent: inputs.firstEvent(now), weather: model.current.map(WidgetWeather.init),
            latitude: place?.lat, longitude: place?.lon, lastNight: night, moments: moments)
        if let data = board.encoded() {
            UserDefaults(suiteName: NextAlarmSnapshot.appGroup)?.set(data, forKey: WidgetBoard.storageKey)
        }

        if pictures { await drawPictures(board: board, now: now) }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Writes the widgets once more as the app goes to the background, asking for the few seconds that takes.
    static func publishBeforeSuspending(model: AppModel, sleep: SleepSession) {
        let ask = BackgroundAsk()
        ask.id = UIApplication.shared.beginBackgroundTask(withName: "Widgets") { ask.end() }
        Task { @MainActor in
            await publish(model: model, sleep: sleep, pictures: true)
            ask.end()
        }
    }

    /// Each face is lit by the sky at the time a widget will first show it: the sleepy face at bedtime, the closed eyes in
    /// the night, the happy face in the morning.
    private static func drawPictures(board: WidgetBoard, now: Date) async {
        let weather = board.weather?.current
        var looks: [WidgetMood: SkyLook] = [:]
        var key = ""
        for mood in WidgetMood.allCases {
            var at = board.moments.first(where: { $0.mood == mood })?.at ?? now
            if mood == .happy || mood == .sad, !board.moments.contains(where: { $0.mood == mood }), let alarm = board.alarmAt {
                at = alarm.addingTimeInterval(30 * 60)   // last night's face is seen in the morning
            }
            let look = Sky.look(at: at, weather: weather, lat: board.latitude, lon: board.longitude)
            looks[mood] = look
            key += "\(mood.rawValue):\(look.phase.rawValue):\(look.condition.rawValue):\(Int(look.sunElevation / 4));"
        }
        if key == drawnFor, let drawnAt, now.timeIntervalSince(drawnAt) < 3 * 3600 { return }
        if await NoctisPictures.draw(looks: looks) {
            drawnFor = key
            drawnAt = now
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

/// Draws NOCTIS on its sill, in 3D, into the small pictures the widgets stand on: one for each widget size and face.
@MainActor
enum NoctisPictures {
    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NextAlarmSnapshot.appGroup)?
            .appendingPathComponent(WidgetArt.folder, isDirectory: true)
    }

    private static var stage: NoctisScene?

    /// Returns false when nothing could be drawn (no shared folder, no graphics).
    static func draw(looks: [WidgetMood: SkyLook]) async -> Bool {
        guard let folder, let device = MTLCreateSystemDefaultDevice() else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = Self.stage ?? NoctisScene(still: true)
        Self.stage = stage
        stage.scene.background.contents = UIColor.clear
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.autoenablesDefaultLighting = false
        let scale = min(UIScreen.main.scale, 3)
        var wrote = 0
        for mood in WidgetMood.allCases {
            guard let look = looks[mood] else { continue }
            stage.apply(look, duration: 0)
            stage.setMood(mood.stageMood)
            for layout in WidgetArt.Layout.allCases {
                let size = layout.size, place = layout.placement
                renderer.pointOfView = stage.pictureCamera(aspect: size.width / size.height, centre: (place.x, place.y),
                                                           height: place.height)
                let image = renderer.snapshot(atTime: 0, with: CGSize(width: size.width * scale, height: size.height * scale),
                                              antialiasingMode: .multisampling4X)
                if let data = image.pngData() {
                    do {
                        try data.write(to: folder.appendingPathComponent(WidgetArt.fileName(layout, mood)), options: .atomic)
                        wrote += 1
                    } catch {}
                }
                await Task.yield()
            }
        }
        return wrote > 0
    }
}

extension WidgetMood {
    var stageMood: StageMood {
        switch self {
        case .open: return .open
        case .sleepy: return .sleepy
        case .closed: return .closed
        case .happy: return .happy
        case .sad: return .sad
        }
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
