import Foundation
import NoctisCore

// Stand-ins for everything the app talks to, answering with invented people and plans. They keep what they are told in memory
// only: no network, no disk, no keychain. Preview mode uses them in the real app, and the debug demo (the screenshots CI takes)
// uses them too, so what a reviewer or a screenshot shows is exactly this.

enum Sample {
    /// The invented owner of the sample data.
    static let person = Person(uid: "sample", name: "Sam Rivera", email: "sam@example.com", verified: true, provider: .google)

    static let people = [Contact(name: "Maya", email: "maya@example.com"), Contact(name: "Dad", email: "dad@example.com")]
    static let about = "I work early shifts and like a quiet evening. Remind me to stretch."
    static let place = Place(name: "Limassol", detail: "Cyprus", lat: 34.68, lon: 33.04)

    /// The owner's settings, as they look when the sample starts.
    static var settings: AiSettings {
        AiSettings(nickname: "Sam", personality: .calm, voice: .emily, length: .short, about: about)
    }

    /// A phone linked a few days before `now`.
    static func link(now: Date) -> Link {
        Link(channel: "sample", key: Data(repeating: 7, count: 32), board: "NOCTIS",
             linkedAt: Calendar.current.date(byAdding: .day, value: -6, to: now) ?? now)
    }
}

// MARK: - The owner

@MainActor
final class SampleAccount: AccountService {
    var isConfigured: Bool { true }
    private(set) var current: Person?
    init(person: Person?) { current = person }

    func signInWithGoogle() async throws -> Person { try await signedIn() }
    func signInWithApple() async throws -> Person { try await signedIn() }
    func signIn(email: String, password: String) async throws -> Person { try await signedIn() }
    func createAccount(name: String, email: String, password: String) async throws -> Person { try await signedIn() }
    func sendPasswordReset(email: String) async throws {}
    func sendVerification() async throws {}
    func reload() async -> Person? { current }
    func rename(_ name: String) async throws { current?.name = name }
    func signOut() async { current = nil }
    func reauthenticate(_ method: ReauthMethod) async throws {}
    func deleteAccount() async throws { current = nil }

    private func signedIn() async throws -> Person {
        try? await Task.sleep(for: .milliseconds(600))
        current = Sample.person
        return Sample.person
    }
}

// MARK: - What the phone keeps

final class SampleStore: LocalStoring, @unchecked Sendable {
    private var data: LocalData
    private let lock = NSLock()
    init(_ data: LocalData) { self.data = data }
    func load() -> LocalData { lock.withLock { data } }
    func save(_ data: LocalData) throws { lock.withLock { self.data = data } }
    func clear() { lock.withLock { data = LocalData() } }
}

final class SampleSecrets: SecretStoring, @unchecked Sendable {
    private var link: Link?
    private let lock = NSLock()
    init(link: Link?) { self.link = link }
    func loadLink() -> Link? { lock.withLock { link } }
    func saveLink(_ link: Link) throws { lock.withLock { self.link = link } }
    func clearLink() { lock.withLock { link = nil } }
}

// MARK: - The forecast

struct SampleWeather: WeatherServing {
    private static let places = [
        Sample.place,
        Place(name: "Lisbon", detail: "Portugal", lat: 38.72, lon: -9.14),
        Place(name: "Limburg an der Lahn", detail: "Hesse, Germany", lat: 50.38, lon: 8.06),
    ]

    func search(_ query: String) async throws -> [Place] {
        try? await Task.sleep(for: .milliseconds(250))
        let q = query.lowercased()
        return Self.places.filter { $0.name.lowercased().hasPrefix(q) || $0.detail.lowercased().contains(q) }
    }

    func guess(timeZoneIdentifier: String) async -> Place? { Self.places[0] }

    func tomorrow(at place: Place) async throws -> Morning {
        Morning(place: place.name, tempAt7: 14, words: "Mostly clear", high: 19, low: 11, rainChance: 10)
    }

    /// A clear evening, or the sky a screenshot asks for with `-NOCTIS_SKY rain`.
    func now(at place: Place) async throws -> CurrentWeather {
        #if DEBUG
        let condition = Demo.sky ?? .clear
        #else
        let condition = SkyCondition.clear
        #endif
        let temperature: Int
        switch condition {
        case .snow: temperature = -2
        case .fog: temperature = 9
        case .rain, .storm: temperature = 12
        default: temperature = 14
        }
        return CurrentWeather(place: place.name, condition: condition, temperature: temperature)
    }
}

// MARK: - NOCTIS

/// One sample NOCTIS, shared by every call so what the owner changes stays changed, the way it does on the real one.
final class SampleBridges: BridgeProviding, @unchecked Sendable {
    enum Mode: Equatable, Sendable {
        case online(connected: Bool)
        case offline
        case slow
    }

    private let shared: SampleBridge
    private let now: Date
    private let anyCode: Bool

    /// - Parameter anyCode: whether any six digits link the phone (preview), or only 123456 (the debug demo's tests).
    init(
        mode: Mode,
        now: Date,
        anyCode: Bool = false,
        alarmsOverride: [DeviceAlarm]? = nil,
        tracking: Bool = false,
        bedside: Bool = true,
        boardOffline: Bool = false,
        capabilities: AlarmCapabilities = AlarmCapabilities(supportsVolume: true, supportsLivePreview: true)
    ) {
        shared = SampleBridge(
            mode: mode,
            now: now,
            alarmsOverride: alarmsOverride,
            tracking: tracking,
            bedside: bedside,
            boardOffline: boardOffline,
            capabilities: capabilities
        )
        self.now = now
        self.anyCode = anyCode
    }

    func pair(code: String) async throws -> Link {
        try? await Task.sleep(for: .milliseconds(1100))
        let fits = code.count == 6 && code.allSatisfy(\.isNumber)
        guard anyCode ? fits : code == "123456" else { throw BridgeError.noAnswerToCode }
        shared.reset()
        return Link(channel: "sample", key: Data(repeating: 7, count: 32), board: "NOCTIS", linkedAt: now)
    }

    func bridge(for link: Link) -> any BridgeAPI { shared }
}

final class SampleBridge: BridgeAPI, FirmwareControl, DeviceControlling, @unchecked Sendable {
    private let mode: SampleBridges.Mode
    private let now: Date
    private let alarmsOverride: [DeviceAlarm]?
    private let tracking: Bool
    private let bedside: Bool
    private let boardOffline: Bool
    private let capabilities: AlarmCapabilities
    private var state: RemoteState
    private let lock = NSLock()

    init(
        mode: SampleBridges.Mode,
        now: Date,
        alarmsOverride: [DeviceAlarm]? = nil,
        tracking: Bool = false,
        bedside: Bool = true,
        boardOffline: Bool = false,
        capabilities: AlarmCapabilities = AlarmCapabilities(supportsVolume: true, supportsLivePreview: true)
    ) {
        self.mode = mode
        self.now = now
        self.alarmsOverride = alarmsOverride
        self.tracking = tracking
        self.bedside = bedside
        self.boardOffline = boardOffline
        self.capabilities = capabilities
        state = Self.fresh(
            mode: mode,
            now: now,
            alarmsOverride: alarmsOverride,
            tracking: tracking,
            bedside: bedside,
            boardOffline: boardOffline,
            capabilities: capabilities
        )
    }

    /// NOCTIS as it is the first time a phone links to it.
    func reset() {
        lock.withLock {
            state = Self.fresh(
                mode: mode,
                now: now,
                alarmsOverride: alarmsOverride,
                tracking: tracking,
                bedside: bedside,
                boardOffline: boardOffline,
                capabilities: capabilities
            )
        }
    }

    private static func fresh(
        mode: SampleBridges.Mode,
        now: Date,
        alarmsOverride: [DeviceAlarm]?,
        tracking: Bool,
        bedside: Bool,
        boardOffline: Bool,
        capabilities: AlarmCapabilities
    ) -> RemoteState {
        let connected: Bool
        if case .online(let c) = mode { connected = c } else { connected = true }
        let google = Conn(available: true, linked: connected, account: connected ? Sample.person.email : "")
        let alarms = alarmsOverride ?? [
            DeviceAlarm(id: "weekdays", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30, tone: 0, sunrise: 10, volume: 70),
            DeviceAlarm(id: "weekend", hour: 9, minute: 0, days: [6, 7], window: 20, on: false, tone: 1, sunrise: 10, volume: 65),
        ]
        var remote = RemoteState(
            board: "NOCTIS", assistant: true, calendar: google, gmail: google,
            settings: Sample.settings,
            contacts: connected ? Sample.people : [],
            notes: connected ? [Note(to: "Maya", subject: "Running ten minutes late", at: stamp(now, daysAgo: 1, hour: 18, minute: 40)),
                                Note(to: "Dad", subject: "Dinner on Sunday", at: stamp(now, daysAgo: 3, hour: 20, minute: 5))] : [],
            now: format(now, "yyyy-MM-dd HH:mm"), voiceConsole: false,
            alarms: alarms,
            capabilities: capabilities,
            firmware: Firmware(version: "1.0.0", phase: .available, checked: now.addingTimeInterval(-3600), latest: "1.1.0",
                               notes: "Smoother wake-up and a calmer Wi-Fi list.", blockedBecause: "an alarm is coming up.", canQueue: true)
        )
        remote.revision = 4
        remote.bedside = bedside
        remote.tracking = tracking
        remote.night = tracking ? now.addingTimeInterval(-95 * 60) : nil
        remote.boardOffline = boardOffline
        return remote
    }

    /// "11 Dec 18:40", the way NOCTIS writes the time of a note.
    private static func stamp(_ now: Date, daysAgo: Int, hour: Int, minute: Int) -> String {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        let at = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        return format(at, "dd MMM HH:mm")
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }

    private func gate() async throws {
        switch mode {
        case .online: try? await Task.sleep(for: .milliseconds(200))
        case .offline: throw BridgeError.offline
        case .slow: try await Task.sleep(for: .seconds(3600))
        }
    }

    private func current() -> RemoteState { lock.withLock { state } }
    private func update(_ change: (inout RemoteState) -> Void) -> RemoteState {
        lock.withLock { change(&state); return state }
    }

    func hello(who: Person?) async throws -> RemoteState { try await gate(); return current() }
    func settings(_ settings: AiSettings) async throws -> RemoteState { try await gate(); return update { $0.settings = settings } }
    func contacts(_ list: [Contact]) async throws -> RemoteState { try await gate(); return update { $0.contacts = list } }

    func connect(_ toolkit: Toolkit) async throws -> ConnectResult {
        try await gate()
        let google = Conn(available: true, linked: true, account: Sample.person.email)
        return .connected(update { s in
            if toolkit == .calendar { s.calendar = google } else { s.gmail = google }
        })
    }

    func disconnect(_ toolkit: Toolkit) async throws -> RemoteState {
        try await gate()
        return update { s in
            if toolkit == .calendar { s.calendar.linked = false; s.calendar.account = "" } else { s.gmail.linked = false; s.gmail.account = "" }
        }
    }

    func events(days: Int) async throws -> [CalendarEvent] {
        try await gate()
        let tomorrow = Words.tomorrowKey(from: now)
        let later = Words.tomorrowKey(from: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)
        return [CalendarEvent(title: "Standup with the team", start: tomorrow + " 08:30", allDay: false),
                CalendarEvent(title: "Lunch with Maya", start: tomorrow + " 13:00", allDay: false),
                CalendarEvent(title: "Dentist", start: later + " 10:00", allDay: false)]
    }

    func alarms(_ list: [DeviceAlarm]) async throws -> RemoteState { try await gate(); return update { $0.alarms = list } }

    // The sample clock is near an alarm. The preview exercises queueing and cancellation, not a fake instant install.
    func firmwareCheck() async throws -> RemoteState {
        try await gate()
        return update { $0.firmware?.checked = Date() }
    }
    func firmwareInstall(version: String) async throws -> RemoteState {
        try await gate()
        guard current().firmware?.latest == version else { throw BridgeError.refused("That version is no longer available.") }
        return update {
            $0.firmware?.phase = .queued
            $0.firmware?.queuedVersion = version
        }
    }
    func firmwareCancel(version: String?) async throws -> RemoteState {
        try await gate()
        guard let queued = current().firmware?.cancellableVersion, version == nil || version == queued else {
            throw BridgeError.refused("This update is no longer waiting.")
        }
        return update {
            $0.firmware?.phase = .available
            $0.firmware?.queuedVersion = nil
        }
    }
    func firmwareAutomatic(_ on: Bool) async throws -> RemoteState {
        try await gate()
        return update { $0.firmware?.automatic = on }
    }
    func wake(alarm id: String) async throws { try await gate() }

    func unlink() async throws { try await gate() }
    func forget() async throws { try await gate() }
    func agenda(_ events: [DeviceEvent], on: Bool, timeZone: TimeZone) async throws -> RemoteState {
        try await gate()
        return current()
    }

    func control(_ args: JSON) async throws -> RemoteState {
        try await gate()
        return update { s in
            if args["key"].stringValue == "exception" {
                if args["value"].int == 0 {
                    for i in (s.alarms ?? []).indices { s.alarms?[i].omit = nil }
                } else if let id = args["id"].string, let at = args["at"].double,
                          let i = s.alarms?.firstIndex(where: { $0.id == id }) {
                    let date = Date(timeIntervalSince1970: at)
                    s.alarms?[i].omit = DeviceAlarm.dateKey(for: date, calendar: .current)
                }
            }
        }
    }
}

/// Apple Calendar in the preview: it says yes when asked, and has two invented events. The phone's real calendar is never read.
@MainActor
final class SampleDeviceCalendar: DeviceCalendar {
    private let now: Date
    private(set) var access: CalendarAccess = .notAsked

    init(now: Date) { self.now = now }

    func requestAccess() async -> Bool {
        access = .allowed
        return true
    }

    func events(days: Int) async -> [DeviceEvent] {
        guard access == .allowed else { return [] }
        let day = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        let swim = Calendar.current.date(bySettingHour: 7, minute: 15, second: 0, of: day) ?? day
        return [DeviceEvent(title: "Maya’s birthday", start: day, allDay: true),
                DeviceEvent(title: "Swim before work", start: swim, allDay: false)]
    }
}
