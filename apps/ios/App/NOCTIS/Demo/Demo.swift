#if DEBUG
import Foundation
import NoctisCore

/// Demo mode, for development and for the screenshots CI takes. It is compiled into debug builds only and is started with
/// the launch argument `-NOCTIS_DEMO <scenario>`. It never talks to NOCTIS, Firebase or the weather service, and every
/// screen it fills shows a "Demo" banner so it can’t be mistaken for the real thing.
enum DemoScenario: String, CaseIterable {
    case welcome, email
    case setup0, setup1, setup2, setup3
    case tonight, tonightFresh, unlinked, offline, checking
    case tonightMorning, tonightEvening, tonightTracking, tonightNoAlarm, tonightStale, tonightDisconnected
    case alarmEditor, alarmConflict
    case sleep, sleepEmpty, sleepFullWeek, sleepPartialWeek, sleepEmptyWeek, night, morning
    case assistant, connections, device, profile, people, place
    case consent, preview
    case design
}

enum Demo {
    static let scenario: DemoScenario? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_DEMO"), i + 1 < args.count else { return nil }
        return DemoScenario(rawValue: args[i + 1])
    }()

    /// Store pictures are taken without the banner; everything else about them is the same sample data.
    static let hidesBanner = ProcessInfo.processInfo.arguments.contains("-NOCTIS_NO_BANNER")

    /// `-NOCTIS_APPEARANCE dark` (or `light`) opens the demo in that appearance. A test can’t change the simulator’s Settings and
    /// the simulator ignores `-AppleInterfaceStyle`, so the screenshots ask the app itself.
    static let appearance: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_APPEARANCE"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    /// `-NOCTIS_LIVE`: everything moves as it does on a phone, for filming. Without it the demo holds still for the pictures.
    static let live = ProcessInfo.processInfo.arguments.contains("-NOCTIS_LIVE")

    /// `-NOCTIS_PLAY dial` and the like: the screen plays its own gesture, for films of it.
    static let play: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_PLAY"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    /// `-NOCTIS_SKY rain` (or clear, partlyCloudy, cloudy, fog, storm, snow): the weather the sample sky shows.
    static let sky: SkyCondition? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_SKY"), i + 1 < args.count else { return nil }
        return SkyCondition(rawValue: args[i + 1])
    }()

    /// `-NOCTIS_ANGER 1`: NOCTIS as cross as the number says (0 to 4: giggle, hey, annoyed, angry, furious), for pictures.
    static let anger: Int? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_ANGER"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }()

    /// `-NOCTIS_TIME 07:05`: the time of day the demo's clock stands at, for pictures of the sky at other hours.
    static let time: (hour: Int, minute: Int)? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-NOCTIS_TIME"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }()

    /// The clock the demo keeps: 8:15 AM for morning scenario, 21:14 everywhere else, or the time asked for.
    static let clock: Date = {
        // `-NOCTIS_DATE 2026-12-15`: the day, for pictures that depend on it. A weekday alarm is days away on a Friday night.
        var base = Date()
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-NOCTIS_DATE"), i + 1 < args.count {
            let parts = args[i + 1].split(separator: "-").compactMap { Int($0) }
            if parts.count == 3,
               let day = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) {
                base = day
            }
        }
        if let time {
            return Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: base) ?? base
        }
        if scenario == .tonightMorning {
            return Calendar.current.date(bySettingHour: 8, minute: 15, second: 0, of: base) ?? base
        }
        return Calendar.current.date(bySettingHour: 21, minute: 14, second: 0, of: base) ?? base
    }()

    /// What a screen should open with, for a scenario.
    static var launchState: LaunchState {
        var s = LaunchState()
        guard let scenario else { return s }
        switch scenario {
        case .email: s.showsEmail = true
        case .setup1: s.setupStep = 1
        case .setup2: s.setupStep = 2
        case .setup3: s.setupStep = 3
        case .assistant: s.tab = .assistant
        case .connections: s.tab = .connections
        case .device, .unlinked, .offline: s.tab = .device
        case .sleep, .sleepEmpty, .sleepFullWeek, .sleepPartialWeek, .sleepEmptyWeek: s.tab = .sleep
        case .consent: s.tab = .device; s.showsConsent = true
        case .profile: s.showsProfile = true
        case .people: s.tab = .connections; s.showsPeople = true
        case .place: s.tab = .connections; s.showsPlace = true
        case .design: s.showsDesign = true
        case .alarmEditor: s.showsAlarmEditor = true
        case .alarmConflict: s.showsAlarmConflict = true
        default: break
        }
        return s
    }

    @MainActor
    static func makeModel(_ scenario: DemoScenario) -> AppModel {
        var local = LocalData()
        local.ai = Sample.settings
        local.contacts = Sample.people
        local.place = Sample.place

        let signedIn: Bool
        let linked: Bool
        var mode = SampleBridges.Mode.online(connected: true)
        var alarmsOverride: [DeviceAlarm]? = nil
        var tracking = false
        switch scenario {
        case .welcome, .email, .design, .preview:
            signedIn = false; linked = false
        case .setup0:
            signedIn = true; linked = false; local.ai = AiSettings()
        case .setup1, .setup2, .setup3:
            signedIn = true; linked = true; local.ai = AiSettings(); local.contacts = []
            mode = .online(connected: false)
        case .tonightFresh, .sleepEmpty, .sleepEmptyWeek:
            signedIn = true; linked = true; local.onboarded = true; local.ai.about = ""; local.contacts = []
            mode = .online(connected: false)
        case .unlinked, .consent:
            signedIn = true; linked = false; local.onboarded = true
        case .offline, .tonightDisconnected:
            signedIn = true; linked = true; local.onboarded = true; mode = .offline
        case .checking:
            signedIn = true; linked = true; local.onboarded = true; mode = .slow
        case .tonightNoAlarm:
            signedIn = true; linked = true; local.onboarded = true; alarmsOverride = []
        case .tonightStale:
            signedIn = true; linked = true; local.onboarded = true; local.aiRevision = local.aiSentRevision + 1
        case .tonightTracking:
            signedIn = true; linked = true; local.onboarded = true; tracking = true
        default:
            signedIn = true; linked = true; local.onboarded = true
        }
        if linked { local.sharingAllowedAt = clock }

        let fixedClock = clock
        return AppModel(
            account: SampleAccount(person: signedIn ? Sample.person : nil),
            store: SampleStore(local),
            secrets: SampleSecrets(link: linked ? Sample.link(now: fixedClock) : nil),
            weather: SampleWeather(),
            bridges: SampleBridges(mode: mode, now: fixedClock, alarmsOverride: alarmsOverride, tracking: tracking),
            deviceCalendar: SampleDeviceCalendar(now: fixedClock),
            appleSignInEnabled: false,
            now: { fixedClock },
            timeZoneIdentifier: { "Europe/Nicosia" },
            toastSeconds: 2.6,
            refreshInterval: 15)
    }

    @MainActor
    static func makeSleep(_ scenario: DemoScenario, model: AppModel) -> SleepSession {
        let fresh: Set<DemoScenario> = [.welcome, .email, .setup0, .setup1, .setup2, .setup3, .tonightFresh, .sleepEmpty, .sleepEmptyWeek, .unlinked, .consent]
        let samples: [SleepNight]
        if fresh.contains(scenario) {
            samples = []
        } else if scenario == .sleepPartialWeek {
            samples = SampleSleep.partialWeek(endingOn: clock)
        } else {
            samples = SampleSleep.fullWeek(endingOn: clock)
        }
        let book = SleepBook(store: MemorySleepStore(), samples: samples)
        let time = DemoTime(clock.addingTimeInterval(-2 * 3600 - 5 * 60))
        let session = SleepSession(book: book, listener: PretendListener(), noctis: model, now: { time.now })
        switch scenario {
        case .night:
            Task { @MainActor in
                await session.start()
                time.now = clock
            }
        case .morning:
            if let last = book.latest { session.showMorning(for: last) }
        default:
            time.now = clock
        }
        return session
    }
}

/// The demo’s clock, which the night screen moves on once its night has started.
@MainActor
final class DemoTime {
    var now: Date
    init(_ now: Date) { self.now = now }
}
#endif
