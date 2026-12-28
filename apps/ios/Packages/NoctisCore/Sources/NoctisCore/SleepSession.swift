import Foundation
import Observation

/// Whether the app may use the microphone.
public enum MicrophoneAccess: Sendable, Equatable {
    case notAsked, allowed, refused
}

/// Synthetic input used by demo, preview and tests only.
@MainActor
public protocol SleepListening: AnyObject {
    var access: MicrophoneAccess { get }
    func requestAccess() async -> Bool
    /// Starts hearing. `level` is called about ten times a second with the loudness of that moment in dBFS, `sound` when a
    /// sound is recognised. Both are called on the main actor.
    func start(level: @escaping @MainActor (Double) -> Void, sound: @escaping @MainActor (SleepSound) -> Void) throws
    func stop()
}

/// NOCTIS, which keeps the alarms and rings them. The phone never rings: it only tells NOCTIS when a light moment comes.
@MainActor
public protocol NoctisWaking: AnyObject {
    /// The alarms set on NOCTIS, nil when it can't take them from the phone.
    var alarms: [DeviceAlarm]? { get }
    /// Tells NOCTIS that now is a light moment inside the alarm's window. True when NOCTIS took it.
    func wakeNow(alarm: DeviceAlarm) async -> Bool
}

extension AppModel: NoctisWaking {}

/// One night, from "Start sleep" to "End the night": listens, turns what it hears into slices, and when NOCTIS has an alarm with a
/// window, tells NOCTIS the moment you are sleeping lightly inside it. NOCTIS rings at the alarm's time either way.
@MainActor
@Observable
public final class SleepSession {
    public enum State: Equatable, Sendable {
        /// Nothing running.
        case idle
        /// Listening through the night.
        case tracking
        /// The night is over and its summary is showing.
        case morning
    }

    public enum Problem: Equatable, Sendable {
        /// The microphone is turned off for the app in Settings.
        case microphoneOff
        /// The microphone couldn't be started (another app is using it, or a call).
        case couldNotListen
    }

    public private(set) var state: State = .idle
    public private(set) var problem: Problem?
    /// When the night began.
    public private(set) var started: Date?
    /// The slices heard so far tonight.
    public private(set) var slices: [SleepEpoch] = []
    /// How loud the room is right now, in decibels above its own quiet, smoothed for the meter.
    public private(set) var loudness: Double = 0
    /// When NOCTIS was told it was a light moment to wake you, tonight.
    public private(set) var lightWake: Date?
    /// The night that just ended, for the morning screen.
    public private(set) var finished: SleepNight?
    /// Whether the night that just ended was too short to keep.
    public private(set) var finishedTooShort = false
    /// The night screen was closed while the night goes on.
    public private(set) var minimized = false
    /// Set by the app's root once it can put the night screen away: without that, no Close button is offered.
    public var closable = false
    /// A night that was started by mistake is being ended on NOCTIS.
    public private(set) var cancelling = false
    /// The report of a night left behind is being fetched, without opening the night screen.
    public private(set) var fetchingReport = false
    /// Why that report didn't come.
    public private(set) var reportError: String?

    /// Whether the night (or the morning after it) has the whole screen.
    public var showsScreen: Bool { state == .morning || (state == .tracking && !minimized) }

    public let book: SleepBook

    /// A night shorter than this isn't kept: it was a try, or a mistake.
    public static let shortest: TimeInterval = 10 * 60
    /// A night still running after this long was forgotten: it ends by itself.
    public static let longest: TimeInterval = 16 * 3600

    @ObservationIgnored private let listener: (any SleepListening)?
    @ObservationIgnored private weak var noctis: (any NoctisWaking)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var builder = EpochBuilder()
    @ObservationIgnored private var nightID = UUID()
    @ObservationIgnored private var slicesSaved = 0
    /// The alarm moment NOCTIS has been told about (or is being told about), so it is told once.
    @ObservationIgnored private var signalled: String?
    @ObservationIgnored private var lastTry: Date?
    /// Which attempt at ending a night is the current one, so an answer to one that was given up on changes nothing.
    @ObservationIgnored private var round = 0

    public init(book: SleepBook, listener: (any SleepListening)? = nil, noctis: (any NoctisWaking)?,
                now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.book = book
        self.listener = listener
        self.noctis = noctis
        self.now = now
        self.calendar = calendar
        recover()
    }

    /// A night that was being tracked when the app was closed is kept as it was.
    private func recover() {
        guard let night = book.takeInProgress() else { return }
        if listener == nil && night.epochs.isEmpty {
            nightID = night.id
            started = night.start
            state = .tracking
            book.keepInProgress(night)
            return
        }
        guard let last = night.epochs.last else { return }
        let end = last.start.addingTimeInterval(SleepEpoch.seconds)
        guard end.timeIntervalSince(night.start) >= Self.shortest else { return }
        book.add(SleepNight(id: night.id, start: night.start, end: end, epochs: night.epochs, lightWake: night.lightWake,
                            sample: night.sample))
    }

    public var isTracking: Bool { state == .tracking }

    /// How long tonight has been tracked.
    public func elapsed(at moment: Date? = nil) -> TimeInterval {
        guard let started else { return 0 }
        return max(0, (moment ?? now()).timeIntervalSince(started))
    }

    /// The alarm on NOCTIS that rings next, and when: what tonight's light moment is for.
    public var nextAlarm: (alarm: DeviceAlarm, at: Date)? {
        guard let alarms = noctis?.alarms else { return nil }
        return DeviceAlarm.nextRing(alarms, after: now(), calendar: calendar)
    }

    // MARK: Going to bed

    public var canStart: Bool { listener != nil || (noctis as? AppModel)?.remote?.bedside == true }
    public private(set) var syncing = false
    public private(set) var syncError: String?

    /// Production uses only the board. The injectable listener is for samples and tests.
    public func start() async {
        guard state == .idle else { return }
        problem = nil
        reportError = nil
        minimized = false
        guard let listener else {
            guard let device = noctis as? AppModel, !syncing else { return }
            guard device.link != nil else {
                syncError = "Link NOCTIS first."
                return
            }
            syncing = true
            syncError = nil
            defer { syncing = false }
            do {
                let reply = try await device.nightCommand("start")
                guard let stamp = reply["start"].int, stamp > 0 else { throw BridgeError.unreadable }
                let begin = Date(timeIntervalSince1970: Double(stamp))
                nightID = UUID()
                started = begin
                lightWake = nil
                book.keepInProgress(SleepNight(id: nightID, start: begin, end: begin, epochs: []))
                state = .tracking
                device.refresh(force: true)
            } catch {
                if case .refused(let why) = error as? BridgeError { syncError = why }
                else { syncError = "NOCTIS didn’t start. Try again." }
            }
            return
        }
        switch listener.access {
        case .refused:
            problem = .microphoneOff
            return
        case .notAsked:
            guard await listener.requestAccess() else {
                problem = .microphoneOff
                return
            }
        case .allowed:
            break
        }
        builder = EpochBuilder()
        slices = []
        slicesSaved = 0
        signalled = nil
        lastTry = nil
        lightWake = nil
        loudness = 0
        nightID = UUID()
        do {
            try listener.start(level: { [weak self] db in self?.hear(db) },
                               sound: { [weak self] sound in self?.heard(sound) })
        } catch {
            problem = .couldNotListen
            return
        }
        started = now()
        state = .tracking
    }

    private func hear(_ db: Double) {
        guard state == .tracking else { return }
        let moment = now()
        let done = builder.add(level: db, at: moment)
        let above = max(0, (db.isFinite ? db : -120) - builder.floor)
        loudness = loudness * 0.85 + above * 0.15
        if !done.isEmpty {
            slices.append(contentsOf: done)
            if slices.count - slicesSaved >= 10 { saveProgress() }
            check(at: moment)
        }
    }

    private func heard(_ sound: SleepSound) {
        guard state == .tracking else { return }
        builder.heard(sound)
    }

    /// Looks at the clock. The app calls this now and then, so a forgotten night ends by itself.
    public func tick() {
        guard state == .tracking else { return }
        guard listener != nil else { return }
        if elapsed() >= Self.longest {
            wakeUp()
            return
        }
        check(at: now())
    }

    private func check(at moment: Date) {
        guard state == .tracking, let noctis, let next = nextAlarm else { return }
        let key = next.alarm.id + "@" + String(Int(next.at.timeIntervalSince1970))
        guard signalled != key, lastTry.map({ moment.timeIntervalSince($0) >= 60 }) ?? true,
              SmartWake.shouldWake(now: moment, alarm: next.at, window: next.alarm.window, recent: slices) else { return }
        signalled = key
        lastTry = moment
        Task { [weak self] in
            let took = await noctis.wakeNow(alarm: next.alarm)
            guard let self else { return }
            if took {
                self.lightWake = moment
                self.saveProgress()
            } else if self.signalled == key {
                self.signalled = nil      // try again at the next light moment
            }
        }
    }

    // MARK: The morning

    /// Puts the night screen away. The night goes on.
    public func closeNight() {
        guard state == .tracking else { return }
        minimized = true
    }

    /// Back to the night screen.
    public func showNight() { minimized = false }

    /// A night started by mistake: ends it and keeps nothing. Only offered while it is too short to be kept anyway.
    public func cancelNight() {
        guard state == .tracking, !syncing else { return }
        if let listener {
            listener.stop()
            dropNight()
            return
        }
        guard let started, let device = noctis as? AppModel, let channel = device.link?.channel else {
            syncError = "This phone isn’t linked. End the night on NOCTIS."
            return
        }
        syncing = true
        cancelling = true
        syncError = nil
        round += 1
        let mine = round
        Task {
            defer {
                if mine == round {
                    syncing = false
                    cancelling = false
                }
            }
            do {
                _ = try await device.nightCommand("finish", start: started)
                guard mine == round, self.started == started, state == .tracking, device.link?.channel == channel else { return }
                // NOCTIS still holds it: it must not come back as a report.
                Self.markReceived(started, channel)
                dropNight()
                device.refresh(force: true)
            } catch {
                guard mine == round, self.started == started, state == .tracking else { return }
                if case .refused(let why) = error as? BridgeError { syncError = why }
                else { syncError = "NOCTIS didn’t confirm, so the night may still be running. Try again." }
            }
        }
    }

    private func dropNight() {
        started = nil
        slices = []
        loudness = 0
        syncError = nil
        minimized = false
        state = .idle
        book.keepInProgress(nil)
    }

    /// Stops waiting for a report that is taking long, and closes the night without it. It can be fetched later.
    public func getLater() {
        round += 1
        syncing = false
        cancelling = false
        leaveReport()
    }

    /// "End the night": ends it and keeps it.
    public func wakeUp() {
        guard state == .tracking else { return }
        guard let listener else {
            guard !syncing else { return }
            guard let started, let device = noctis as? AppModel, let channel = device.link?.channel else {
                syncError = "This phone isn’t linked. End the night on NOCTIS, then reconnect to collect the report."
                return
            }
            syncing = true
            syncError = nil
            round += 1
            let mine = round
            Task {
                defer { if mine == round { syncing = false } }
                do {
                    let reply = try await device.nightCommand("finish", start: started)
                    guard mine == round, self.started == started, state == .tracking else { return }
                    guard device.link?.channel == channel else { throw BridgeError.notLinked }
                    let night = try Self.decodeNight(reply, id: nightID, start: started)
                    Self.markReceived(started, channel)
                    lightWake = night.lightWake
                    finishedTooShort = night.observedDuration < Self.shortest
                    if !finishedTooShort { book.add(night) }
                    book.keepInProgress(nil)
                    finished = night
                    self.started = nil
                    state = .morning
                    device.refresh(force: true)
                } catch {
                    guard mine == round, self.started == started, state == .tracking else { return }
                    if case .refused(let why) = error as? BridgeError { syncError = why }
                    else { syncError = "No report yet. Check the clock and connection, then retry." }
                }
            }
            return
        }
        listener.stop()
        if let last = builder.finish() { slices.append(last) }
        let begin = started ?? now()
        let end = now()
        let night = SleepNight(id: nightID, start: begin, end: end, epochs: slices, lightWake: lightWake)
        finishedTooShort = end.timeIntervalSince(begin) < Self.shortest
        if !finishedTooShort { book.add(night) }
        book.keepInProgress(nil)
        finished = night
        state = .morning
        started = nil
        loudness = 0
    }

    /// Leaves the morning summary.
    public func closeMorning() {
        guard state == .morning else { return }
        finished = nil
        finishedTooShort = false
        slices = []
        state = .idle
        minimized = false
    }

    /// Opens the morning summary for a night that is already kept: the preview and the screenshots use it.
    public func showMorning(for night: SleepNight) {
        guard state == .idle else { return }
        finished = night
        finishedTooShort = false
        state = .morning
    }

    /// Forgets every night and stops listening (account deletion, or the owner asked).
    public func eraseAll() {
        listener?.stop()
        round += 1
        syncing = false
        cancelling = false
        minimized = false
        reportError = nil
        state = .idle
        started = nil
        slices = []
        finished = nil
        book.keepInProgress(nil)
        book.eraseAll()
    }

    /// Discover a night started on the device. Never end an active night by opening the phone.
    /// - Parameter asked: someone tapped to go back to the night or to get its report. A night they left without a report stays
    ///   left until then.
    public func receiveBoardNight(_ remote: RemoteState?, asked: Bool = false) {
        guard listener == nil, !syncing, state != .morning, let remote, !remote.boardOffline, let begin = remote.night,
              let model = noctis as? AppModel, let link = model.link else { return }
        if state == .idle {
            guard !isKept(begin, link.channel) else { return }
            let left = Self.leftKey(link.channel)
            if asked { UserDefaults.standard.removeObject(forKey: left) }
            guard UserDefaults.standard.double(forKey: left) != begin.timeIntervalSince1970 else { return }
            nightID = UUID()
            started = begin
            minimized = false
            state = .tracking
            // The night is running after all, so a lost reply to Start sleep is no longer an error.
            syncError = nil
            book.keepInProgress(SleepNight(id: nightID, start: begin, end: begin, epochs: []))
        }
        if state == .tracking && remote.tracking && started == begin {
            // Board reconnected while still tracking locally: clear any transient offline error.
            syncError = nil
        }
        if !remote.tracking && started == begin {
            syncError = nil
            wakeUp()
        }
    }

    /// Whether NOCTIS still holds a finished night that was left without its report, so the app can offer to get it after all.
    public func canGetLeftReport(_ remote: RemoteState?) -> Bool {
        guard listener == nil, state == .idle, !syncing, let remote, !remote.tracking, let begin = remote.night,
              let link = (noctis as? AppModel)?.link, !isKept(begin, link.channel) else { return false }
        return UserDefaults.standard.double(forKey: Self.leftKey(link.channel)) == begin.timeIntervalSince1970
    }

    /// Fetches the report of a night that was left behind and keeps it, without opening the night screen.
    public func getLeftReport(_ remote: RemoteState?) {
        guard !fetchingReport, canGetLeftReport(remote), let begin = remote?.night,
              let device = noctis as? AppModel, let channel = device.link?.channel else { return }
        fetchingReport = true
        reportError = nil
        Task {
            defer { fetchingReport = false }
            do {
                let reply = try await device.nightCommand("finish", start: begin)
                guard device.link?.channel == channel else { return }
                let night = try Self.decodeNight(reply, id: UUID(), start: begin)
                Self.markReceived(begin, channel)
                UserDefaults.standard.removeObject(forKey: Self.leftKey(channel))
                if night.observedDuration < Self.shortest { reportError = "That night was too short to make a report." }
                else { book.add(night) }
                device.refresh(force: true)
            } catch {
                if case .refused(let why) = error as? BridgeError { reportError = why }
                else { reportError = "No report yet. Check the clock and connection, then try again." }
            }
        }
    }

    /// A night that was left without its report and that NOCTIS is still tracking.
    public func leftNightStillRunning(_ remote: RemoteState?) -> Bool {
        guard listener == nil, state == .idle, let remote, remote.tracking, let begin = remote.night,
              let link = (noctis as? AppModel)?.link else { return false }
        return UserDefaults.standard.double(forKey: Self.leftKey(link.channel)) == begin.timeIntervalSince1970
    }

    private static func markReceived(_ begin: Date, _ channel: String) {
        UserDefaults.standard.set(begin.timeIntervalSince1970, forKey: "night.received." + String(channel.suffix(12)))
    }

    private static func leftKey(_ channel: String) -> String { "night.left." + String(channel.suffix(12)) }

    /// Whether the report of the night that began then has already come home.
    private func isKept(_ begin: Date, _ channel: String) -> Bool {
        UserDefaults.standard.double(forKey: "night.received." + String(channel.suffix(12))) == begin.timeIntervalSince1970
            || book.nights.contains { $0.start == begin }
    }

    /// Closes the night without its report. It doesn't open again by itself: only when someone asks for it.
    public func leaveReport() {
        guard !syncing else { return }
        if let started, let link = (noctis as? AppModel)?.link {
            UserDefaults.standard.set(started.timeIntervalSince1970, forKey: Self.leftKey(link.channel))
        }
        started = nil
        state = .idle
        syncError = nil
        minimized = false
        book.keepInProgress(nil)
    }

    nonisolated static func decodeNight(_ reply: JSON, id: UUID, start: Date) throws -> SleepNight {
        guard reply["start"].double == start.timeIntervalSince1970,
              let text = reply["data"].string, let bytes = Data(base64Encoded: text),
              bytes.count <= 1920 else { throw BridgeError.unreadable }
        let epochs = bytes.enumerated().compactMap { index, value -> SleepEpoch? in
            guard value != 255 else { return nil }
            return SleepEpoch(start: start.addingTimeInterval(Double(index) * 30),
                              level: Double(value >> 4) * 2, movements: Int(value & 15))
        }
        let end = start.addingTimeInterval(Double(bytes.count) * 30)
        let wake = reply["wake"].double.map { Date(timeIntervalSince1970: $0) }
        return SleepNight(id: id, start: start, end: end, epochs: epochs,
                          lightWake: wake.flatMap { $0 >= start && $0 <= end ? $0 : nil })
    }

    private func saveProgress() {
        guard let started else { return }
        slicesSaved = slices.count
        let end = slices.last.map { $0.start.addingTimeInterval(SleepEpoch.seconds) } ?? now()
        book.keepInProgress(SleepNight(id: nightID, start: started, end: end, epochs: slices, lightWake: lightWake))
    }
}
