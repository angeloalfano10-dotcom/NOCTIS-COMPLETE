import Foundation
import Observation

public enum Reach: Equatable, Sendable { case unlinked, checking, online, offline }
public enum Gate: Equatable, Sendable { case welcome, setup, main }
public enum PairingState: Equatable, Sendable { case idle, working, failed(String) }
public enum WeatherState: Equatable, Sendable { case loading, ready, noPlace, unavailable }
public enum DeleteOutcome: Equatable, Sendable {
    case done
    /// The account and this phone are clear, but NOCTIS's online service couldn't be asked to forget what it holds.
    case doneButNotForgotten
    case needsRecentSignIn
    case failed(String)
}
public enum AlarmSaveOutcome: Equatable, Sendable {
    case saved([DeviceAlarm])
    case conflict(latest: [DeviceAlarm], revision: Int?, message: String)
    case failed(message: String, staleConnection: Bool)
}

/// What the owner is told after a change.
public enum Say {
    public static let settingsSaved = "Saved. NOCTIS picks it up from your next chat"
    public static let savedOnPhone = "Saved on this phone"
    public static let savedForLater = "Saved. NOCTIS gets it the moment it’s back online"
    public static let peopleUpdated = "Your people are up to date"
    public static let unlinked = "NOCTIS unlinked. It’ll miss you"
    public static let unlinkedHere = "Unlinked on this phone"
    public static let linked = "You two are linked. Say hi to NOCTIS"
    public static let forgotten = "NOCTIS forgot this phone. Link it again to pick up where you left off."
    public static let sharingOff = "Sharing is off and NOCTIS is unlinked. Your call."
    public static let sharingOffKept = "Sharing turned off. NOCTIS couldn’t be reached, so it still has what you told it"
    public static let agreeFirst = "Agree to sharing first, then enter the code."
    public static let alarmsMoved = "The alarms on NOCTIS changed since this phone last saw them. Check them, then try again."
    public static let queuedAlarmsDropped = "The alarms on NOCTIS changed in the meantime, so your waiting change wasn’t sent. Check your alarms."
    public static let notTaken = "NOCTIS didn’t take your settings or people from this phone. They stay here, and alarms still work."
    public static let alarmsKept = "Not on NOCTIS yet. The app sends it when NOCTIS is back."
    public static let alarmsLanded = "Your waiting alarm change is now on NOCTIS"
    public static let alarmsSaved = "Alarm changes saved on NOCTIS"
    public static let waitingCancelled = "Cancelled. The app won’t send that change again"
    public static let waitingCancelledCheck = "Cancelled. The app won’t send it again. Check your alarms when NOCTIS is back"
    public static let gettingAlarms = "Getting your alarms from NOCTIS"
    public static let linkFirstAlarms = "Link your NOCTIS first, then set alarms from here"
    public static let linkFirstSleep = "Link your NOCTIS first, then start sleep from your phone"
    public static let sending = "Sending to NOCTIS…"
    /// The one place the app says NOCTIS went quiet, and where to look.
    public static let noAnswer = "NOCTIS isn’t answering. Is it plugged in and on Wi-Fi? Saved alarms still ring either way."
    public static let appleCalendarOn = "Apple Calendar connected. NOCTIS can see your day now"
    public static let appleCalendarOff = "Apple Calendar disconnected"
    public static let appleCalendarDenied = "Calendar access is off. Turn it on in Settings > Privacy & Security > Calendars."
    public static let updatesNotYet = "This NOCTIS hasn’t reported Wi-Fi update support. Older clocks may need a one-time cable update."
    public static let alarmsNotYet = "This NOCTIS can’t take alarms from the phone yet. Set them on its face or by voice."
}

/// What one change did to the list of alarms, for the words about it.
enum AlarmChange: Equatable {
    case none, several
    case set(DeviceAlarm), savedOff(DeviceAlarm), off(DeviceAlarm), deleted(DeviceAlarm)
    case skipped(DeviceAlarm), unskipped(DeviceAlarm)

    static func between(_ old: [DeviceAlarm], _ new: [DeviceAlarm]) -> AlarmChange {
        let deleted = old.filter { a in !new.contains { $0.id == a.id } }
        let changed = new.filter { !old.contains($0) }
        if deleted.count + changed.count > 1 {
            // One morning moved: the usual alarm is skipped and a new one rings in its place. The new one is the news.
            if let added = changed.first(where: { a in a.on && !old.contains { $0.id == a.id } }), deleted.isEmpty { return .set(added) }
            return .several
        }
        if let gone = deleted.first { return .deleted(gone) }
        guard let now = changed.first else { return .none }
        guard let was = old.first(where: { $0.id == now.id }) else { return now.on ? .set(now) : .savedOff(now) }
        if !now.on { return was.on ? .off(now) : .savedOff(now) }
        var same = was
        same.omit = now.omit
        if was.on && same == now { return now.omit == nil ? .unskipped(now) : .skipped(now) }
        return .set(now)
    }

    /// Said once NOCTIS has confirmed. Nil when there is nothing to add: the screen shows a set alarm itself.
    var said: String? {
        switch self {
        case .none, .set: return nil
        case .several: return Say.alarmsSaved
        case .savedOff(let a): return "Saved. The \(Self.time(a)) alarm is still off"
        case .off(let a): return "\(Self.time(a)) alarm is off"
        case .deleted(let a): return "\(Self.time(a)) alarm deleted"
        case .skipped(let a): return "\(Self.time(a)) alarm skipped once"
        case .unskipped(let a): return "\(Self.time(a)) alarm rings as usual again"
        }
    }

    /// The same change while it hasn't reached NOCTIS.
    var waiting: String {
        switch self {
        case .none, .several: return "Alarm changes"
        case .set(let a): return "\(Self.time(a)) alarm"
        case .savedOff(let a): return "Changes to the \(Self.time(a)) alarm"
        case .off(let a): return "Turning off the \(Self.time(a)) alarm"
        case .deleted(let a): return "Deleting the \(Self.time(a)) alarm"
        case .skipped(let a): return "Skipping the \(Self.time(a)) alarm once"
        case .unskipped(let a): return "Ringing the \(Self.time(a)) alarm as usual"
        }
    }

    /// The time the way the phone writes it.
    static func time(_ alarm: DeviceAlarm) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: alarm.hour, minute: alarm.minute)) ?? Date()
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

/// Everything the screens show and do. Runs on the main actor. The slow work (talking to NOCTIS, the forecast) happens in
/// tasks the model owns, never in a screen: leaving a screen can't cancel it and strand the app on "Checking".
@MainActor
@Observable
public final class AppModel {
    // MARK: What the screens read

    public private(set) var loaded = false
    public private(set) var person: Person?
    public private(set) var local = LocalData()
    public private(set) var link: Link?
    public private(set) var remote: RemoteState?
    public private(set) var reach: Reach = .unlinked
    public private(set) var reachNote: String?
    /// True while the app is asking NOCTIS something it hasn't had an answer to.
    public private(set) var isRefreshing = false
    public private(set) var morning: Morning?
    /// The weather right now where the owner lives, for the sky behind the pages. Nil until it has loaded.
    public private(set) var current: CurrentWeather?
    public private(set) var weatherState: WeatherState = .loading
    /// The next week from Google Calendar, nil until NOCTIS has sent it (or when it isn't connected).
    public private(set) var googleEvents: [CalendarEvent]?
    /// The next week from Apple Calendar on this iPhone, nil when it is off or not allowed.
    public private(set) var appleEvents: [CalendarEvent]?
    /// Whether the app may read Apple Calendar.
    public private(set) var appleCalendarAccess: CalendarAccess = .notAsked

    /// The next week from every connected calendar, in time order. An event in both calendars shows once.
    /// Nil when no calendar is connected, or none has answered yet.
    public var events: [CalendarEvent]? {
        guard googleEvents != nil || appleEvents != nil else { return nil }
        var seen = Set<String>()
        return ((googleEvents ?? []) + (appleEvents ?? []))
            .sorted { $0.start < $1.start }
            .filter { seen.insert($0.start + "|" + $0.title.lowercased()).inserted }
    }

    /// Google Calendar is connected but its events couldn't be loaded, so a screen can say so and offer `retryCalendar()`
    /// instead of loading for ever.
    public var calendarFailed: Bool { eventsFailed && googleEvents == nil }
    private var eventsFailed = false

    /// Apple Calendar is on and allowed.
    public var appleCalendarOn: Bool { local.appleCalendar && appleCalendarAccess == .allowed }
    /// Optional external Apple Health access and latest summary (kept separate from NOCTIS room sound).
    public private(set) var externalSleepAccess: HealthAccess = .unavailable
    public private(set) var externalSleepSummary: ExternalSleepSummary?
    public private(set) var pairing: PairingState = .idle
    public private(set) var isUnlinking = false
    public private(set) var isDeleting = false
    /// A short line that fades by itself.
    public private(set) var toast: String?
    /// Counts toasts, so a screen can tell a repeat of the same line from the same line still showing.
    public private(set) var toastCount = 0

    public let appleSignInEnabled: Bool
    public var signInReady: Bool { account.isConfigured }

    // MARK: Where the work goes

    @ObservationIgnored public let account: any AccountService
    @ObservationIgnored private let store: any LocalStoring
    @ObservationIgnored private let secrets: any SecretStoring
    @ObservationIgnored private let weatherService: any WeatherServing
    @ObservationIgnored private let bridges: any BridgeProviding
    @ObservationIgnored private let deviceCalendar: any DeviceCalendar
    @ObservationIgnored private let externalSleep: any ExternalSleepSource
    /// What was last sent to NOCTIS from Apple Calendar, so an unchanged calendar isn't sent again.
    @ObservationIgnored private var agendaSent: String?
    /// A disconnect can race a refresh. Order writes per phone, including their replies.
    @ObservationIgnored private var agendaWrite: Task<Void, Never>?
    @ObservationIgnored private var calendarIntent = UUID()
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let timeZoneIdentifier: @Sendable () -> String
    @ObservationIgnored private let toastSeconds: Double
    @ObservationIgnored private let refreshInterval: TimeInterval

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var pairTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var contactRunning = false
    @ObservationIgnored private var contactAgain: ContactMode?
    @ObservationIgnored private var pendingToast: String?
    /// The settings and people NOCTIS said no to, by revision. They stay on the phone and aren't sent again until they change.
    private var refusedAi: Int?
    private var refusedContacts: Int?
    /// Why the waiting alarms are still waiting, once it has been said.
    @ObservationIgnored private var saidWaiting: String?

    private enum ContactMode: Int, Comparable {
        case flush, full
        static func < (a: ContactMode, b: ContactMode) -> Bool { a.rawValue < b.rawValue }
    }

    public init(account: any AccountService, store: any LocalStoring, secrets: any SecretStoring,
                weather: any WeatherServing, bridges: any BridgeProviding,
                deviceCalendar: (any DeviceCalendar)? = nil,
                externalSleep: (any ExternalSleepSource)? = nil,
                appleSignInEnabled: Bool = false,
                now: @escaping @Sendable () -> Date = { Date() },
                timeZoneIdentifier: @escaping @Sendable () -> String = { TimeZone.current.identifier },
                toastSeconds: Double = 2.6, refreshInterval: TimeInterval = 15) {
        self.account = account
        self.store = store
        self.secrets = secrets
        self.weatherService = weather
        self.bridges = bridges
        self.deviceCalendar = deviceCalendar ?? NoDeviceCalendar()
        self.externalSleep = externalSleep ?? NoExternalSleepSource()
        self.appleSignInEnabled = appleSignInEnabled
        self.now = now
        self.timeZoneIdentifier = timeZoneIdentifier
        self.toastSeconds = toastSeconds
        self.refreshInterval = refreshInterval
        self.externalSleepAccess = self.externalSleep.access
    }

    // MARK: Derived

    /// Signed-out users return to `.welcome` without clearing their device `link` or `local.onboarded` flag,
    /// so signing back in resumes straight to `.main` without re-pairing.
    public var gate: Gate {
        if person == nil && !local.guest { return .welcome }
        return local.onboarded ? .main : .setup
    }

    public var linked: Bool { link != nil }

    /// What NOCTIS calls the owner: the name they chose, else their first name.
    public var name: String {
        let n = local.ai.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? (person?.firstName ?? "") : n
    }

    /// The NOCTIS's name for display.
    public var boardName: String {
        let b = link?.board.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return b.isEmpty ? "NOCTIS" : b
    }

    /// Changes made on this phone that NOCTIS hasn't confirmed yet.
    /// An alarm change that hasn't reached NOCTIS and is still to be sent.
    public var alarmsWaiting: Bool { linked && local.pendingAlarms != nil }
    public var hasPendingChanges: Bool { linked && (aiToSend || contactsToSend || local.pendingAlarms != nil) }

    /// The list of alarms still to be sent to NOCTIS. It isn't on the clock: screens show it as waiting, never as set.
    public var waitingAlarms: [DeviceAlarm]? { linked ? local.pendingAlarms : nil }
    /// What the waiting change is, in words ("6:45 AM alarm off"). Nil when nothing is waiting.
    public var waitingAlarmSummary: String? {
        waitingAlarms.map { AlarmChange.between(displayedAlarms ?? [], $0).waiting }
    }
    /// The waiting change is on its way right now, so it can no longer be called back.
    public private(set) var isSendingWaitingAlarms = false
    public var canCancelWaitingAlarms: Bool { alarmsWaiting && !isSendingWaitingAlarms && !isSavingAlarms }

    /// Stops the app sending the waiting change. A send whose answer got lost may still have reached NOCTIS, so the words
    /// never promise that the clock doesn't have it.
    @discardableResult
    public func cancelWaitingAlarms() -> Bool {
        guard canCancelWaitingAlarms else { return false }
        dropQueuedAlarms()
        say(outOfReach ? Say.waitingCancelledCheck : Say.waitingCancelled)
        return true
    }

    /// The alarms on NOCTIS can be changed from here at this moment.
    public var canEditAlarms: Bool { alarms != nil && reach == .online && remote?.boardOffline != true }
    /// Why they can't, in words for the screen. Nil when they can.
    public var alarmsBlockedNote: String? {
        if canEditAlarms { return nil }
        if !linked { return Say.linkFirstAlarms }
        if let outNote { return outNote }
        return reach == .online ? Say.alarmsNotYet : Say.noAnswer
    }

    private var aiToSend: Bool { local.aiPending && local.aiRevision != refusedAi }
    private var contactsToSend: Bool { local.contactsPending && local.contactsRevision != refusedContacts }

    // MARK: Starting

    /// Loads what the phone keeps, then looks at NOCTIS and the weather. Safe to call more than once.
    public func start() {
        guard !loaded else { return }
        local = store.load()
        link = secrets.loadLink()
        if let link {
            if local.alarmReceipt?.linkedAt == link.linkedAt { alarmsConfirmedAt = local.alarmReceipt?.confirmedAt }
            // A link that outlived a reinstall skips setup. One made during a setup that was left half way (sharing was
            // agreed to on this install) goes back to it, so the first alarm isn't skipped for good.
            if !local.onboarded && local.sharingAllowedAt == nil { finishSetup() }
        }
        person = account.current
        if let p = person { defaultNickname(p) }          // a session that outlived a reinstall has no settings yet
        reach = link == nil ? .unlinked : .checking
        loaded = true
        refresh(force: true)
        if person != nil {
            Task { [weak self] in
                guard let self, let fresh = await self.account.reload() else { return }
                self.person = fresh
            }
        }
    }

    private func mutate(_ change: (inout LocalData) -> Void) {
        var copy = local
        change(&copy)
        guard copy != local else { return }
        local = copy
        try? store.save(copy)
    }

    // MARK: Toasts

    public func say(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastCount += 1
        // A long line stays up long enough to be read.
        let seconds = toastSeconds * min(4, max(1, Double(text.count) / 36))
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// Someone tapped the line away.
    public func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    // MARK: The account

    public func signedIn(_ p: Person) {
        person = p
        mutate { $0.guest = false }
        defaultNickname(p)
        refresh(force: true)
    }

    /// What NOCTIS calls the owner starts as their first name. That is a default, not a change to send: NOCTIS is told
    /// at its next contact if it has no name for them.
    private func defaultNickname(_ p: Person) {
        mutate { d in
            if d.ai.nickname.trimmingCharacters(in: .whitespaces).isEmpty { d.ai.nickname = p.firstName }
        }
    }

    @discardableResult
    public func signInWithGoogle() async throws -> Person {
        let p = try await account.signInWithGoogle()
        signedIn(p)
        return p
    }

    @discardableResult
    public func signInWithApple() async throws -> Person {
        let p = try await account.signInWithApple()
        signedIn(p)
        return p
    }

    @discardableResult
    public func signIn(email: String, password: String) async throws -> Person {
        let p = try await account.signIn(email: email, password: password)
        signedIn(p)
        return p
    }

    @discardableResult
    public func createAccount(name: String, email: String, password: String) async throws -> Person {
        let p = try await account.createAccount(name: name, email: email, password: password)
        signedIn(p)
        return p
    }

    public func continueAsGuest() {
        mutate { $0.guest = true }
    }

    public func reloadPerson() async {
        if let fresh = await account.reload() { person = fresh }
    }

    public func rename(_ newName: String) async throws {
        try await account.rename(newName)
        if let fresh = await account.reload() { person = fresh }
    }

    public func signOut() async {
        await account.signOut()
        person = nil
        mutate { $0.guest = false }
    }

    /// Deletes everything safely: verifies/deletes the account FIRST so a `needsRecentSignIn` error never leaves an
    /// erased device with an intact account, then asks NOCTIS to forget this phone, then clears the phone.
    public func deleteEverything() async -> DeleteOutcome {
        guard !isDeleting else { return .failed("") }
        isDeleting = true
        defer { isDeleting = false }

        if person != nil {                                          // 1. the account (checks recent sign-in before any wipe)
            do { try await account.deleteAccount() }
            catch AccountError.needsRecentSignIn { return .needsRecentSignIn }
            catch let e as AccountError { return .failed(e.message) }
            catch { return .failed(AccountError.failed("").message) }
        }
        var forgot = true
        if let l = link {                                           // 2. NOCTIS forgets this phone and what it was told
            refreshTask?.cancel()
            let bridge = bridges.bridge(for: l)
            let erased = await eraseAtNoctis(bridge)
            forgot = erased != .notReached
            if erased != .wiped { _ = try? await bridge.unlink() }
            clearLink()
        }
        wipePhone()                                                 // 3. this phone
        return forgot ? .done : .doneButNotForgotten
    }

    private func wipePhone() {
        refreshTask?.cancel()
        pairTask?.cancel()
        toastTask?.cancel()
        store.clear()
        secrets.clearLink()
        local = LocalData()
        person = nil
        link = nil
        alarmsConfirmedAt = nil
        remote = nil
        googleEvents = nil
        eventsFailed = false
        appleEvents = nil
        agendaSent = nil
        morning = nil
        current = nil
        weatherState = .loading
        reach = .unlinked
        reachNote = nil
        externalSleepSummary = nil
        externalSleepAccess = externalSleep.access == .unavailable ? .unavailable : .notAsked
        pairing = .idle
        toast = nil
        lastRefresh = nil
        pendingToast = nil
    }

    // MARK: Sharing with NOCTIS's services

    /// Whether the owner has agreed that what this phone sends NOCTIS may reach the services that power it.
    public var sharingAllowed: Bool { local.sharingAllowedAt != nil }

    /// The owner agreed. Nothing is sent to NOCTIS before this.
    public func allowSharing() {
        guard local.sharingAllowedAt == nil else { return }
        mutate { $0.sharingAllowedAt = now() }
    }

    /// The owner took the agreement back: NOCTIS is asked to forget what this phone told it, then unlinked.
    /// Everything on this phone stays; linking again asks again. Gives back whether NOCTIS could be asked to forget:
    /// when it can't be reached the phone is unlinked all the same, and the owner is told that NOCTIS still has the data.
    @discardableResult
    public func withdrawSharing() async -> Bool {
        guard !isUnlinking else { return false }
        isUnlinking = true
        var forgot = true
        if let l = link {
            refreshTask?.cancel()
            let bridge = bridges.bridge(for: l)
            let erased = await eraseAtNoctis(bridge)
            forgot = erased != .notReached
            if erased != .wiped { _ = try? await bridge.unlink() }
            clearLink()
        }
        mutate { $0.sharingAllowedAt = nil }
        isUnlinking = false
        say(forgot ? Say.sharingOff : Say.sharingOffKept)
        return forgot
    }

    enum Erased: Equatable { case wiped, cleared, notReached }

    /// Asks NOCTIS's online service to delete what it holds for the owner. Always attempts `forget()` over the relay
    /// regardless of stale cached `reach == .offline`. Falls back to the older clear requests if `forget()` fails, and
    /// returns `.notReached` if neither reaches the service.
    private func eraseAtNoctis(_ bridge: any BridgeAPI) async -> Erased {
        let wiped: Bool? = await Self.within(seconds: 15) { () async -> Bool in
            do { try await bridge.forget(); return true } catch { return false }
        }
        if wiped == true { return .wiped }
        return await clearAtNoctis(bridge) ? .cleared : .notReached
    }

    private func clearAtNoctis(_ bridge: any BridgeAPI) async -> Bool {
        var cleared = local.ai
        cleared.nickname = ""
        cleared.about = ""
        let ai = cleared
        let calendarLinked = remote?.calendar.linked == true
        let gmailLinked = remote?.gmail.linked == true
        let nobody = Person(uid: "", name: "", email: "", verified: false, provider: .password)
        let answered: Bool? = await Self.within(seconds: 15) { () async -> Bool in
            let named = (try? await bridge.hello(who: nobody)) != nil
            let told = (try? await bridge.settings(ai)) != nil
            let listed = (try? await bridge.contacts([])) != nil
            var calendar = true
            if calendarLinked { calendar = (try? await bridge.disconnect(.calendar)) != nil }
            var gmail = true
            if gmailLinked { gmail = (try? await bridge.disconnect(.gmail)) != nil }
            return named && told && listed && calendar && gmail
        }
        return answered ?? false
    }

    /// Runs `work`, and stops waiting for it after `seconds`: nil if it was still going.
    private static func within<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: Linking NOCTIS

    /// Links with the six-digit code. The work runs here, not in the screen, so it finishes whatever the screen does.
    public func pair(code: String) {
        guard pairing != .working else { return }
        guard sharingAllowed else {
            pairing = .failed(Say.agreeFirst)
            return
        }
        pairing = .working
        reachNote = nil
        pairTask = Task { [weak self] in
            guard let self else { return }
            do {
                let new = try await self.bridges.pair(code: code)
                try self.secrets.saveLink(new)
                self.alarmsConfirmedAt = nil
                self.link = new
                self.remote = nil
                self.googleEvents = nil
                self.eventsFailed = false
                // Settings the owner already chose on this phone go to NOCTIS. A phone that never had any takes NOCTIS's.
                self.mutate { d in
                    d.alarmReceipt = nil
                    d.pendingAlarms = nil
                    d.pendingAlarmsBaseRevision = nil
                    if d.aiRevision > 0 { d.aiRevision += 1 }
                    if d.contactsRevision > 0 { d.contactsRevision += 1 }
                }
                self.reach = .checking
                self.pairing = .idle
                self.say(Say.linked)
                self.runContact(.full)
            } catch is CancellationError {
                self.pairing = .idle
            } catch let e as BridgeError {
                self.pairing = .failed(e.message)
            } catch {
                self.pairing = .failed("Couldn’t save the link on this phone. Try again.")
            }
        }
    }

    public func dismissPairingError() {
        if case .failed = pairing { pairing = .idle }
    }

    /// Unlinks NOCTIS. NOCTIS is told if it answers within a few seconds; this phone forgets it either way.
    public func unlink() async {
        guard let l = link, !isUnlinking else { return }
        isUnlinking = true
        refreshTask?.cancel()
        let confirmed = (try? await bridges.bridge(for: l).unlink()) != nil
        clearLink()
        isUnlinking = false
        say(confirmed ? Say.unlinked : Say.unlinkedHere)
    }

    private func clearLink() {
        if refreshTask != nil {                     // what it was doing is for the old link: stop, and look again
            refreshTask?.cancel()
            refreshAgain = true
        }
        secrets.clearLink()
        link = nil
        alarmsConfirmedAt = nil
        remote = nil
        googleEvents = nil
        eventsFailed = false
        agendaSent = nil
        reach = .unlinked
        reachNote = nil
        refusedAi = nil
        refusedContacts = nil
        saidWaiting = nil
        mutate { d in
            d.alarmReceipt = nil
            d.pendingAlarms = nil                  // alarms meant for the old NOCTIS never go to the next one
            d.pendingAlarmsBaseRevision = nil
            d.aiRevision = d.aiSentRevision        // nothing is waiting for a NOCTIS that isn't linked
            d.contactsRevision = d.contactsSentRevision
            d.appleCalendarWasSent = false         // a NOCTIS linked next gets the calendar afresh
            d.appleCalendarSyncedAt = nil
        }
    }

    /// NOCTIS says it doesn't know this phone.
    private func forget() {
        clearLink()
        reachNote = Say.forgotten
    }

    // MARK: Looking at NOCTIS and the weather

    /// Asks NOCTIS for its state and the next week of events, and the forecast. Many calls at once become one, and a call
    /// that comes while one is running runs once more after it. Calls close together are skipped unless `force`.
    public func refresh(force: Bool = false) {
        guard loaded else { return }
        if refreshTask != nil {
            if force { refreshAgain = true }
            return
        }
        if !force, let last = lastRefresh, now().timeIntervalSince(last) < refreshInterval { return }
        lastRefresh = now()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            async let forecast: Void = self.loadWeather()
            await self.loadAppleEvents()
            await self.contact(.full)
            await forecast
            self.refreshTask = nil
            if self.refreshAgain {
                self.refreshAgain = false
                self.refresh(force: true)
            }
        }
    }

    /// Triggers a forced refresh and awaits completion, used on alarm revision conflicts and retry actions.
    public func refreshAndWait(force: Bool = true) async {
        refresh(force: force)
        while let current = refreshTask {
            await current.value
        }
    }

    /// The app came back to the front, or a sign-in sheet closed.
    public func appBecameActive() { refresh() }

    private struct WatchHint: Sendable {
        let alarmRev: Int?
        let stateRev: Int?
    }

    // NOCTIS merge. Listen only in the foreground for both alarm edits and live device state changes (sleep start/end,
    // volume, brightness, night screen). Hints trigger a fresh read and never overwrite a save in progress.
    public func watchAlarmChanges() async {
        guard let link, let bridge = bridges.bridge(for: link) as? SealedBridge else { return }
        let topic = Topics.down(channel: link.channel)
        let key = link.key
        var lastStateRev = -1
        while !Task.isCancelled, self.link?.channel == link.channel {
            let revision = remote?.revision ?? -1
            let stateFloor = lastStateRev
            do {
                let hint: WatchHint? = try await bridge.relay.wait(
                    topic: topic, since: Int(now().timeIntervalSince1970) - 3, timeout: 240
                ) { message in
                    guard let text = Seal.open(key: key, box: message["box"].stringValue, aad: topic),
                          let parsed = JSON.parse(text) else { return nil }
                    if let version = parsed["alarmRevision"].int, version > revision {
                        return WatchHint(alarmRev: version, stateRev: nil)
                    }
                    if let srev = parsed["stateRevision"].int, srev > stateFloor {
                        return WatchHint(alarmRev: nil, stateRev: srev)
                    }
                    return nil
                }
                guard !Task.isCancelled, self.link?.channel == link.channel else { return }
                if let hint {
                    if let srev = hint.stateRev { lastStateRev = max(lastStateRev, srev) }
                    let needsAlarmRefresh = hint.alarmRev.map { (remote?.revision ?? -1) < $0 } ?? false
                    let needsStateRefresh = hint.stateRev != nil
                    if (needsAlarmRefresh || needsStateRefresh) && !isSavingAlarms && !changingControl {
                        let state = try await bridge.helloFresh(who: nil)
                        guard !Task.isCancelled, self.link?.channel == link.channel else { return }
                        if !isSavingAlarms && !changingControl {
                            adopt(state, acceptFirmware: false)
                            if reach != .online { reach = .online; reachNote = nil }
                        }
                    }
                    if let targetRev = hint.alarmRev, (remote?.revision ?? -1) < targetRev {
                        try await Task.sleep(for: .seconds(1))
                    }
                }
            } catch is CancellationError { return }
            catch { try? await Task.sleep(for: .seconds(3)) }
        }
    }
    public func signInSheetClosed() { refresh(force: true) }

    /// The phone's connection came back: try again at once if NOCTIS was out of reach.
    public func connectionChanged(online: Bool) {
        guard online, loaded else { return }
        if reach == .offline || hasPendingChanges || weatherState == .unavailable { refresh(force: true) }
    }

    private func runContact(_ mode: ContactMode) {
        Task { [weak self] in await self?.contact(mode) }
    }

    private func contact(_ mode: ContactMode) async {
        guard link != nil else { return }
        if contactRunning {
            contactAgain = max(contactAgain ?? .flush, mode)
            return
        }
        contactRunning = true
        isRefreshing = true
        defer { contactRunning = false; isRefreshing = false }
        var next: ContactMode? = mode
        while let m = next, !Task.isCancelled, link != nil {
            contactAgain = nil
            await contactOnce(m)
            next = contactAgain
        }
    }

    private func contactOnce(_ mode: ContactMode) async {
        guard let start = link else { return }
        let bridge = bridges.bridge(for: start)
        func same() -> Bool { link?.channel == start.channel }

        if mode == .full {
            if reach != .online { reach = .checking }
            do {
                let otaAtRequest = firmwareCommandRevision
                let state: RemoteState
                if let sealed = bridge as? SealedBridge {
                    state = try await sealed.helloFresh(who: person)
                } else {
                    state = try await bridge.hello(who: person)
                }
                guard same() else { return }
                adopt(state, acceptFirmware: !isUpdating && otaAtRequest == firmwareCommandRevision)
                reach = .online
                reachNote = nil
            } catch is CancellationError {
                if same(), reach == .checking { reach = .offline }
                return
            } catch let e as BridgeError {
                guard same() else { return }
                if e == .forgotten { forget() } else { reach = .offline; reachNote = e.message }
                finishToast()
                return
            } catch {
                guard same() else { return }
                reach = .offline
                reachNote = BridgeError.noAnswer.message
                finishToast()
                return
            }
        }

        do {
            try await sendPending(bridge, channel: start.channel)
            guard same() else { return }
            if reach != .online { reach = .online; reachNote = nil }
        } catch is CancellationError {
            return
        } catch let e as BridgeError {
            guard same() else { return }
            if e == .forgotten { forget(); return }
            if e.isTemporary { reach = .offline; reachNote = e.message } else { say(e.message); pendingToast = nil }
        } catch {
            return
        }
        finishToast()

        if mode == .full {
            async let eventsTask: Void = loadEvents(bridge, channel: start.channel)
            async let agendaTask: Void = sendAgenda(bridge, channel: start.channel)
            _ = await (eventsTask, agendaTask)
        }
    }

    /// Says what the last save came to: done, or kept for when NOCTIS can be reached.
    private func finishToast() {
        guard let text = pendingToast else { return }
        pendingToast = nil
        // Only what this save sent counts: an alarm that is waiting says so itself.
        say(aiToSend || contactsToSend ? (outOfReach ? Say.savedForLater : Say.sending) : text)
    }

    /// Sends settings and people that changed while NOCTIS couldn't be reached. An edit made while one is on its way
    /// stays pending (its revision is newer) and goes next. What NOCTIS says no to is put aside and said once, so it never
    /// holds up the alarms behind it.
    private func sendPending(_ bridge: any BridgeAPI, channel: String) async throws {
        var rounds = 0
        while rounds < 5, link?.channel == channel {
            rounds += 1
            if aiToSend {
                let revision = local.aiRevision, settings = local.ai
                let state: RemoteState
                do { state = try await bridge.settings(settings) } catch BridgeError.refused {
                    guard link?.channel == channel else { return }
                    refusedAi = revision
                    pendingToast = nil
                    say(Say.notTaken)
                    continue
                }
                guard link?.channel == channel else { return }
                mutate { $0.aiSentRevision = revision }
                adopt(state)
            } else if contactsToSend {
                let revision = local.contactsRevision, list = local.contacts
                let state: RemoteState
                do { state = try await bridge.contacts(list) } catch BridgeError.refused {
                    guard link?.channel == channel else { return }
                    refusedContacts = revision
                    pendingToast = nil
                    say(Say.notTaken)
                    continue
                }
                guard link?.channel == channel else { return }
                mutate { $0.contactsSentRevision = revision }
                adopt(state)
            } else if let queuedAlarms = local.pendingAlarms {
                let baseRevision = local.pendingAlarmsBaseRevision
                // An answer that got lost: NOCTIS has had these alarms all along.
                if remote?.boardOffline != true, let alarms, confirms(queuedAlarms, alarms) {
                    dropQueuedAlarms()
                    say(Say.alarmsLanded)
                    return
                }
                let state: RemoteState
                isSendingWaitingAlarms = true
                defer { isSendingWaitingAlarms = false }
                do {
                    if let device = bridge as? SealedBridge, let baseRevision {
                        state = try await device.replace(queuedAlarms, revision: baseRevision)
                    } else {
                        state = try await bridge.alarms(queuedAlarms)
                    }
                } catch let e as BridgeError {
                    guard link?.channel == channel else { return }
                    switch e.alarmRefusal {
                    case nil:
                        throw e
                    case .later:
                        // They keep waiting. Saying why once is enough.
                        if saidWaiting != e.message { saidWaiting = e.message; say(e.message) }
                        return
                    case .changed, .changedOrInvalid:
                        dropQueuedAlarms()
                        throw BridgeError.refused(Say.queuedAlarmsDropped)
                    case .invalid:
                        dropQueuedAlarms()
                        throw e
                    }
                }
                guard link?.channel == channel else { return }
                if !state.boardOffline {
                    dropQueuedAlarms()
                    adopt(state)
                    say(Say.alarmsLanded)
                } else {
                    return
                }
            } else {
                return
            }
        }
    }

    private func dropQueuedAlarms() {
        saidWaiting = nil
        mutate { $0.pendingAlarms = nil; $0.pendingAlarmsBaseRevision = nil }
    }

    /// Whether NOCTIS's list is the one that was asked for.
    private func confirms(_ wanted: [DeviceAlarm], _ answer: [DeviceAlarm]) -> Bool {
        let moment = now()
        return answer.count == wanted.count && wanted.allSatisfy { alarm in
            answer.contains { alarm.isConfirmed(by: $0, now: moment) }
        }
    }

    /// Takes NOCTIS's state. Settings changed by voice ("be calmer") come back to the app this way, unless the owner
    /// has changes of their own still on their way.
    private func adopt(_ incoming: RemoteState, acceptFirmware: Bool = true) {
        var state = incoming
        if !acceptFirmware { state.firmware = firmware }
        // A check started before a save can finish afterwards with an older bridge snapshot.
        if let previous = remote, let old = previous.confirmed, let incomingDate = state.confirmed,
           incomingDate < old || (incomingDate == old && (state.revision ?? 0) < (previous.revision ?? 0)) {
            state.alarms = previous.alarms
            state.revision = previous.revision
            state.confirmed = old
            state.speakerVolume = previous.speakerVolume
            state.brightness = previous.brightness
        }
        if let link, !state.boardOffline, let alarms = state.alarms {
            let date = state.confirmed ?? now()
            alarmsConfirmedAt = date
            mutate { $0.alarmReceipt = AlarmReceipt(linkedAt: link.linkedAt, confirmedAt: date, alarms: alarms) }
        }
        remote = state
        if acceptFirmware && !state.boardOffline && state.firmware != nil { firmwareStatusStale = false }
        mutate { d in
            if !d.aiPending, var s = state.settings {
                let mine = d.ai.nickname
                if s.nickname.trimmingCharacters(in: .whitespaces).isEmpty {
                    s.nickname = mine
                    // NOCTIS doesn't know what to call them yet: tell it.
                    if !mine.trimmingCharacters(in: .whitespaces).isEmpty { d.ai = s; d.aiRevision += 1 }
                }
                d.ai = s
            }
            if !d.contactsPending { d.contacts = state.contacts }
        }
        if var l = link, !state.board.trimmingCharacters(in: .whitespaces).isEmpty, l.board != state.board {
            l.board = state.board
            link = l
            try? secrets.saveLink(l)
        }
        if state.calendar.linked != true { googleEvents = nil; eventsFailed = false }
    }

    private func loadEvents(_ bridge: any BridgeAPI, channel: String) async {
        guard remote?.calendar.linked == true else { googleEvents = nil; eventsFailed = false; return }
        do {
            let list = try await bridge.events(days: 7)
            guard link?.channel == channel else { return }
            googleEvents = list
            eventsFailed = false
        } catch is CancellationError {
            // Stopped, not failed.
        } catch {
            guard link?.channel == channel else { return }
            eventsFailed = true                 // the last list, if any, is kept
        }
    }

    /// Asks for the calendar again after `calendarFailed`.
    public func retryCalendar() async {
        eventsFailed = false
        await refreshAndWait(force: true)
    }

    // MARK: The assistant and its people

    /// True when there is room for these settings next to the people already kept (see `WireBudget`).
    public func fits(ai: AiSettings) -> Bool { WireBudget.fits(ai: ai, contacts: local.contacts) }

    /// True when there is room for this list of people next to the settings already kept.
    public func fits(contacts: [Contact]) -> Bool { WireBudget.fits(ai: local.ai, contacts: contacts) }

    /// Keeps the settings on the phone and sends them to NOCTIS when it can be reached. False, with nothing changed,
    /// when it is more than NOCTIS can keep.
    @discardableResult
    public func saveAi(_ ai: AiSettings, confirm: String? = nil) -> Bool {
        guard fits(ai: ai) else { say(WireBudget.tooMuch); return false }
        mutate { $0.ai = ai; $0.aiRevision += 1 }
        saved(confirm)
        return true
    }

    @discardableResult
    public func saveContacts(_ list: [Contact]) -> Bool {
        let cleaned = Contact.cleaned(list)
        guard WireBudget.fits(ai: local.ai, contacts: cleaned) else { say(WireBudget.tooMuch); return false }
        mutate { $0.contacts = cleaned; $0.contactsRevision += 1 }
        saved(Say.peopleUpdated)
        return true
    }

    private func saved(_ confirm: String?) {
        guard linked else {
            if confirm != nil { say(Say.savedOnPhone) }
            return
        }
        pendingToast = confirm
        runContact(.flush)
    }

    // MARK: Alarms on NOCTIS

    /// NOCTIS's online service answers, but the clock itself has not asked it for anything lately: switched off, away from
    /// Wi-Fi, or software that no longer talks to the service.
    public var clockSilent: Bool { linked && remote?.boardOffline == true }
    /// The phone or the clock can't be reached: nothing sent now gets to NOCTIS.
    public var outOfReach: Bool { reach == .offline || clockSilent }
    /// Why, in words for the screen. Nil while NOCTIS answers.
    public var outNote: String? { reach == .offline ? reachNote : (clockSilent ? Say.noAnswer : nil) }

    /// The alarms set on NOCTIS. Nil when it can't be asked, or its software can't take alarms from the phone yet.
    public var alarms: [DeviceAlarm]? { remote?.alarms }

    /// Read-only fallback. Never use a persisted list as the basis of an edit or a wake command.
    public var displayedAlarms: [DeviceAlarm]? {
        guard let link else { return nil }
        if remote?.boardOffline != true, let alarms { return alarms }
        guard let receipt = local.alarmReceipt, receipt.linkedAt == link.linkedAt else { return nil }
        return receipt.alarms
    }

    public enum ClockControl: String, Sendable { case volume, brightness }
    public private(set) var changingControl = false

    public func setClockControl(_ control: ClockControl, to value: Int) async {
        guard let link, reach == .online, remote?.boardOffline == false, !changingControl,
              !isUpdating, !isSavingAlarms, let device = bridges.bridge(for: link) as? any DeviceControlling else { return }
        switch control {
        case .volume: guard remote?.speakerVolume != nil, (0...100).contains(value) else { return }
        case .brightness: guard remote?.brightness != nil, (5...100).contains(value) else { return }
        }
        changingControl = true
        defer { changingControl = false }
        do {
            let state = try await device.control(["key": .string(control.rawValue), "value": .number(Double(value))])
            guard self.link?.channel == link.channel else { return }
            guard !state.boardOffline else { throw BridgeError.noAnswer }
            adopt(state, acceptFirmware: false)
            let actual = control == .volume ? state.speakerVolume : state.brightness
            if actual != value { say("Check the setting on NOCTIS.") }
        } catch {
            guard self.link?.channel == link.channel else { return }
            if case .refused(let why) = error as? BridgeError { say(why) }
            else { say("NOCTIS didn’t confirm the change. Check the clock.") }
        }
    }

    @discardableResult
    private func sendControl(args: JSON, errorMessage: String = "NOCTIS didn’t confirm the change. Check the clock.") async -> RemoteState? {
        guard let link, reach == .online, remote?.boardOffline == false, !changingControl,
              !isUpdating, !isSavingAlarms, let device = bridges.bridge(for: link) as? any DeviceControlling else { return nil }
        changingControl = true
        defer { changingControl = false }
        do {
            let state = try await device.control(args)
            guard self.link?.channel == link.channel else { return nil }
            guard !state.boardOffline else { throw BridgeError.noAnswer }
            adopt(state, acceptFirmware: false)
            return state
        } catch let e as BridgeError {
            guard self.link?.channel == link.channel else { return nil }
            if e == .forgotten { forget() } else { say(e.message) }
            return nil
        } catch {
            guard self.link?.channel == link.channel else { return nil }
            say(errorMessage)
            return nil
        }
    }

    /// Skips just the next occurrence of a repeating alarm without editing its schedule.
    @discardableResult
    public func skipNextAlarm(_ alarm: DeviceAlarm, at ringAt: Date) async -> Bool {
        guard !alarm.days.isEmpty, let rev = remote?.revision else { return false }
        let args: JSON = [
            "key": "exception",
            "value": -1,
            "id": .string(alarm.id),
            "revision": .number(Double(rev)),
            "at": .number(floor(ringAt.timeIntervalSince1970)),
        ]
        if await sendControl(args: args, errorMessage: "Couldn’t skip the next alarm.") != nil {
            say("Next alarm skipped on NOCTIS")
            return true
        }
        return false
    }

    /// Restores the skipped occurrence on NOCTIS.
    @discardableResult
    public func undoSkipAlarm() async -> Bool {
        if await sendControl(args: ["key": "exception", "value": 0], errorMessage: "Couldn’t restore the skipped alarm.") != nil {
            say("Skipped alarm restored on NOCTIS")
            return true
        }
        return false
    }

    public private(set) var alarmsConfirmedAt: Date?
    public private(set) var isSavingAlarms = false

    /// Waits for a save that is on its way, so the next one starts from what NOCTIS confirmed.
    public func alarmSaveEnds() async {
        while isSavingAlarms, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
    }

    /// Sends the whole list of alarms to NOCTIS and returns the confirmed outcome (including revision conflicts after refresh).
    /// Once it has begun it runs to its end, whatever happens to the screen that asked.
    public func saveAlarmsWithOutcome(_ list: [DeviceAlarm]) async -> AlarmSaveOutcome {
        guard let l = link else {
            say(BridgeError.notLinked.message)
            return .failed(message: BridgeError.notLinked.message, staleConnection: true)
        }
        guard alarms != nil else {
            let message = clockSilent ? Say.noAnswer : Say.alarmsNotYet
            say(message)
            return .failed(message: message, staleConnection: false)
        }
        guard !isSavingAlarms, list.count <= DeviceAlarm.limit else {
            return .failed(message: "Too many alarms or a save is already in progress.", staleConnection: false)
        }
        isSavingAlarms = true
        defer { isSavingAlarms = false }
        let baseRevision = remote?.revision
        let before = remote?.alarms ?? []
        do {
            let bridge = bridges.bridge(for: l)
            let state = try await Task { () async throws -> RemoteState in
                if let device = bridge as? SealedBridge, let baseRevision {
                    return try await device.replace(list, revision: baseRevision)
                }
                return try await bridge.alarms(list)
            }.value
            guard link?.channel == l.channel else {
                return .failed(message: BridgeError.notLinked.message, staleConnection: true)
            }
            guard !state.boardOffline, let acknowledged = state.alarms else {
                let message = "NOCTIS hasn’t confirmed the alarm change. Check the clock and try again."
                say(message)
                return .failed(message: message, staleConnection: true)
            }
            adopt(state)
            guard confirms(list, acknowledged) else {
                return .conflict(latest: acknowledged, revision: state.revision,
                                 message: "The clock returned different alarms. Review its changes before retrying.")
            }
            dropQueuedAlarms()
            // Say what really happened. An alarm that is now set has its own moment on screen, so no line lands on top.
            let change = AlarmChange.between(before, list)
            if let said = change.said { say(said) } else if case .set = change { dismissToast() }
            return .saved(acknowledged)
        } catch let e as BridgeError {
            if e == .forgotten {
                forget()
                return .failed(message: e.message, staleConnection: true)
            }
            if e.alarmRefusal == .changed || e.alarmRefusal == .changedOrInvalid {
                await refreshAndWait(force: true)
                if e.alarmRefusal == .changed || remote?.revision != baseRevision {
                    return .conflict(latest: alarms ?? [], revision: remote?.revision, message: Say.alarmsMoved)
                }
            }
            let temporary = e.isTemporary || reach == .offline
            if temporary { mutate { $0.pendingAlarms = list; $0.pendingAlarmsBaseRevision = baseRevision } }
            let message = temporary ? "\(e.message) \(Say.alarmsKept)" : e.message
            say(message)
            return .failed(message: message, staleConnection: temporary)
        } catch is CancellationError {
            // Stopped, not lost: nothing is kept to send later.
            return .failed(message: "The change was stopped before NOCTIS confirmed it. Check your alarms.", staleConnection: false)
        } catch {
            mutate { $0.pendingAlarms = list; $0.pendingAlarmsBaseRevision = baseRevision }
            let msg = "Couldn’t save alarms right now. \(Say.alarmsKept)"
            say(msg)
            return .failed(message: msg, staleConnection: true)
        }
    }

    /// Sends the whole list of alarms to NOCTIS, which keeps and rings them. They are never kept only on the phone: an alarm
    /// that didn't reach NOCTIS wouldn't ring, so a failure says so and changes nothing.
    @discardableResult
    public func saveAlarms(_ list: [DeviceAlarm]) async -> Bool {
        if case .saved = await saveAlarmsWithOutcome(list) { return true }
        return false
    }

    /// Queues an alarm list edit locally when NOCTIS is briefly offline, anchored to the last confirmed revision
    /// so reconnect (`sendPending`) never overwrites newer edits made on the clock.
    @discardableResult
    public func queueAlarmsOffline(_ list: [DeviceAlarm]) -> Bool {
        guard linked, alarms != nil, !isSavingAlarms, list.count <= DeviceAlarm.limit else { return false }
        let baseRevision = local.pendingAlarmsBaseRevision ?? remote?.revision
        mutate {
            $0.pendingAlarms = list
            $0.pendingAlarmsBaseRevision = baseRevision
        }
        say(Say.alarmsKept)
        return true
    }

    /// Builds a widget snapshot from the last confirmed state without inferring a live connection from cached values.
    public func nextAlarmSnapshot() -> NextAlarmSnapshot {
        let next = displayedAlarms.flatMap { DeviceAlarm.nextRing($0, after: now()) }
        return NextAlarmSnapshot(
            linked: linked,
            boardName: boardName,
            nextRingAt: next?.at,
            alarmHour: next?.alarm.hour,
            alarmMinute: next?.alarm.minute,
            alarmTimeZoneID: next?.alarm.zone ?? remote?.boardZone ?? timeZoneIdentifier(),
            windowMinutes: next?.alarm.window ?? 0,
            confirmedAt: alarmsConfirmedAt,
            offlineAtLastCheck: reach != .online || alarms == nil || remote?.boardOffline == true
        )
    }

    /// Runs the supported Start Sleep shortcut action with clear failure feedback when disconnected or refused.
    public func startSleepFromShortcut() async -> Result<String, ShortcutFailure> {
        await ShortcutActionRunner.startSleep(
            linked: linked,
            sharingAllowed: sharingAllowed,
            reach: reach,
            boardOffline: remote?.boardOffline == true,
            bedsideSupported: remote?.bedside == true
        ) {
            _ = try await nightCommand("start")
        }
    }

    /// Runs the End Sleep shortcut action so users can trigger morning automations from Shortcuts/Siri.
    public func endSleepFromShortcut() async -> Result<String, ShortcutFailure> {
        await ShortcutActionRunner.endSleep(
            linked: linked,
            sharingAllowed: sharingAllowed,
            reach: reach,
            boardOffline: remote?.boardOffline == true,
            activeNightStart: remote?.tracking == true ? remote?.night : nil
        ) { start in
            _ = try await nightCommand("finish", start: start)
        }
    }

    /// Asks for Health access without needing a night to compare. Apple never says whether reading was allowed, so once the
    /// question has been answered the state is never "not asked" again.
    public func requestExternalSleepAccess() async {
        guard externalSleep.access != .unavailable else {
            externalSleepAccess = .unavailable
            return
        }
        let answered = await externalSleep.requestAccess()
        let access = externalSleep.access
        externalSleepAccess = access == .notAsked ? (answered ? .requestedNoData : .denied) : access
    }

    /// Requests optional read-only Health access for sleep comparison and keeps external Health data separate.
    public func loadExternalSleep(for night: SleepNight) async {
        var allowed = externalSleep.access == .allowed
        if !allowed { allowed = await externalSleep.requestAccess() }
        externalSleepAccess = externalSleep.access
        guard allowed else {
            externalSleepSummary = nil
            return
        }
        externalSleepSummary = await externalSleep.readSleepSummary(from: night.start, to: night.end)
        externalSleepAccess = externalSleep.access          // finding a night is what shows that reading is allowed
    }

    /// Public sleep-tracking RPC (`start` / `finish`) for parity with Android.
    public func night(op: String, startSeconds: Int? = nil) async throws -> JSON {
        guard let link else { throw BridgeError.notLinked }
        let reply = try await bridges.bridge(for: link).night(op: op, startSeconds: startSeconds)
        guard self.link?.channel == link.channel else { throw BridgeError.notLinked }
        return reply
    }

    /// The sleep endpoint is available only through the linked, sealed channel.
    func nightCommand(_ op: String, start: Date? = nil) async throws -> JSON {
        try await night(op: op, startSeconds: start.map { Int($0.timeIntervalSince1970) })
    }

    public func wakeNow(alarm: DeviceAlarm) async -> Bool {
        guard let l = link, alarms != nil else { return false }
        do {
            try await bridges.bridge(for: l).wake(alarm: alarm.id)
            return true
        } catch {
            return false
        }
    }

    // MARK: NOCTIS's software

    /// The clock is the source of truth. The app can close as soon as the clock acknowledges a request.
    public var firmware: Firmware? { remote?.firmware }
    public private(set) var isUpdating = false
    public private(set) var updateNote: String?
    public private(set) var firmwareStatusStale = false
    public var canReachFirmware: Bool {
        reach == .online && remote?.boardOffline != true && !firmwareStatusStale
    }
    private var firmwareStatusRunning = false
    private var firmwareCommandRevision = 0
    var firmwareWatchInterval: Duration = .seconds(5)
    var firmwareQueueInterval: Duration = .seconds(30)

    private func firmwareCall(_ ask: (any FirmwareControl) async throws -> RemoteState) async -> Firmware? {
        guard let l = link else { updateNote = BridgeError.notLinked.message; return nil }
        guard canReachFirmware else {
            updateNote = "Connect NOCTIS to Wi-Fi, then refresh its status."
            return nil
        }
        guard let control = bridges.bridge(for: l) as? any FirmwareControl else {
            updateNote = Say.updatesNotYet
            return nil
        }
        do {
            let state = try await ask(control)
            guard link?.channel == l.channel, !Task.isCancelled else { return nil }
            guard !state.boardOffline, let fw = state.firmware else {
                firmwareStatusStale = true
                updateNote = "NOCTIS hasn’t confirmed this request. Refresh its status before trying again."
                return nil
            }
            adopt(state)
            return fw
        } catch let e as BridgeError {
            guard link?.channel == l.channel else { return nil }
            if e == .forgotten { forget() }
            else if e == .noAnswer || e == .offline || e == .unreadable {
                firmwareStatusStale = true
                updateNote = "NOCTIS didn’t confirm the request. Refresh its status before trying again."
            } else { updateNote = e.message }
        } catch {
            guard link?.channel == l.channel, !Task.isCancelled else { return nil }
            firmwareStatusStale = true
            updateNote = "NOCTIS didn’t confirm the request. Refresh its status before trying again."
        }
        return nil
    }

    /// User-initiated or foreground status read. Never creates or repeats an install.
    public func refreshSoftwareStatus(reportError: Bool = true) async {
        guard !isUpdating, !firmwareStatusRunning, let l = link else { return }
        firmwareStatusRunning = true
        let otaAtRequest = firmwareCommandRevision
        defer { firmwareStatusRunning = false }
        if reportError { updateNote = nil }
        do {
            let bridge = bridges.bridge(for: l)
            let state: RemoteState
            if let sealed = bridge as? SealedBridge {
                state = try await sealed.helloFresh(who: person)
            } else {
                state = try await bridge.hello(who: person)
            }
            guard link?.channel == l.channel, !Task.isCancelled, !isUpdating, otaAtRequest == firmwareCommandRevision else { return }
            guard !state.boardOffline else {
                firmwareStatusStale = true
                if reportError { updateNote = "NOCTIS is offline. Showing the last reported software status." }
                return
            }
            adopt(state)
            firmwareStatusStale = false
            reach = .online
            reachNote = nil
        } catch let e as BridgeError where e == .forgotten {
            if link?.channel == l.channel, !Task.isCancelled { forget() }
        } catch {
            guard link?.channel == l.channel, !Task.isCancelled, !isUpdating, otaAtRequest == firmwareCommandRevision else { return }
            firmwareStatusStale = true
            if reportError { updateNote = "NOCTIS is offline. Check that it’s on and connected to Wi-Fi." }
        }
    }

    /// Called only while the Software card is visible and the clock has work outstanding.
    /// Navigation cancels polling, not the update already queued on NOCTIS.
    public func followSoftware() async {
        guard let l = link else { return }
        while link?.channel == l.channel && firmware?.following == true && !Task.isCancelled {
            let interval = firmware?.phase == .queued || !canReachFirmware ? firmwareQueueInterval : firmwareWatchInterval
            do { try await Task.sleep(for: interval) } catch { return }
            guard !Task.isCancelled, link?.channel == l.channel else { return }
            await refreshSoftwareStatus(reportError: false)
        }
    }

    public func checkForUpdate() async {
        guard !isUpdating, let current = firmware, !current.following,
              !current.needsCable, current.phase != .unknown else { return }
        firmwareCommandRevision += 1
        isUpdating = true
        updateNote = nil
        defer { isUpdating = false }
        let before = firmware?.checked
        guard let fw = await firmwareCall({ try await $0.firmwareCheck() }) else { return }
        if fw.checked == before && !fw.following && !fw.updateReady && !fw.needsCable {
            updateNote = "Check requested. If NOCTIS is busy, refresh the status later."
        }
    }

    /// The version is the one rendered on the button, not whatever happens to be latest when this task runs.
    @discardableResult
    public func installUpdate(version: String) async -> Bool {
        guard !isUpdating, let fw = firmware else { return false }
        guard fw.latest == version else {
            updateNote = "The available version changed. Review the new version before updating."
            return false
        }
        guard fw.canInstall else { return false }
        firmwareCommandRevision += 1
        isUpdating = true
        updateNote = nil
        defer { isUpdating = false }
        guard let status = await firmwareCall({ try await $0.firmwareInstall(version: version) }) else { return false }
        if status.phase == .queued && status.queuedVersion == version { return true }
        if status.phase == .installing || (status.phase == .trial && status.version == version) { return true }
        if status.confirmedInstall && status.version == version { return true }
        if status.confirmedRollback == version { return false }
        updateNote = "NOCTIS replied, but hasn’t confirmed that update. Refresh its status before trying again."
        return false
    }

    @discardableResult
    public func cancelUpdate(version: String) async -> Bool {
        guard !isUpdating, firmware?.cancellableVersion == version else { return false }
        firmwareCommandRevision += 1
        isUpdating = true
        updateNote = nil
        defer { isUpdating = false }
        guard let status = await firmwareCall({ try await $0.firmwareCancel(version: version) }) else { return false }
        guard status.queuedVersion == nil, status.phase == .idle || status.phase == .available else {
            updateNote = "NOCTIS didn’t confirm cancellation. An update that has started must finish."
            return false
        }
        updateNote = "Version \(version) was removed from the queue."
        return true
    }

    public func setAutomaticUpdates(_ on: Bool) async {
        guard !isUpdating, let fw = firmware, !fw.working, !fw.needsCable, fw.phase != .unknown else { return }
        firmwareCommandRevision += 1
        isUpdating = true
        updateNote = nil
        defer { isUpdating = false }
        guard let status = await firmwareCall({ try await $0.firmwareAutomatic(on) }) else { return }
        if status.automatic != on { updateNote = "NOCTIS didn’t confirm that setting. Refresh its status and try again." }
    }

    // MARK: Google Calendar and Gmail

    /// The sign-in link for Google, to open in a browser tab. Nil when NOCTIS says it is connected already.
    public func connectionLink(for toolkit: Toolkit) async throws -> URL? {
        guard let l = link else { throw BridgeError.notLinked }
        switch try await bridges.bridge(for: l).connect(toolkit) {
        case .link(let url): return url
        case .connected(let state):
            adopt(state)
            return nil
        }
    }

    public func disconnect(_ toolkit: Toolkit) async throws {
        guard let l = link else { throw BridgeError.notLinked }
        let state = try await bridges.bridge(for: l).disconnect(toolkit)
        adopt(state)
        if toolkit == .calendar { googleEvents = nil }
    }

    // MARK: Apple Calendar

    /// Turns Apple Calendar on: iOS asks the owner the first time. The next week's events show in the app at once, and go
    /// to NOCTIS at the next check-in. False when iOS says no; the owner then needs Settings.
    @discardableResult
    public func connectAppleCalendar() async -> Bool {
        let intent = UUID()
        calendarIntent = intent
        var allowed = deviceCalendar.access == .allowed
        if !allowed { allowed = await deviceCalendar.requestAccess() }
        guard intent == calendarIntent else { return false }
        appleCalendarAccess = deviceCalendar.access
        guard allowed else {
            say(Say.appleCalendarDenied)
            return false
        }
        mutate { $0.appleCalendar = true }
        agendaSent = nil
        await loadAppleEvents()
        guard intent == calendarIntent, appleCalendarOn else { return false }
        say(Say.appleCalendarOn)
        runContact(.full)
        return true
    }

    /// Turns Apple Calendar off: the app stops reading it, and NOCTIS is told to drop what it had.
    public func disconnectAppleCalendar() async {
        let intent = UUID()
        calendarIntent = intent
        mutate {
            $0.appleCalendar = false
            if !$0.appleCalendarWasSent { $0.appleCalendarSyncedAt = nil }
        }
        appleEvents = nil
        agendaSent = nil
        if let l = link { await sendAgenda(bridges.bridge(for: l), channel: l.channel) }
        guard intent == calendarIntent else { return }
        say(local.appleCalendarWasSent
            ? "Apple Calendar is off here. NOCTIS will retry clearing its copy on the next sync."
            : Say.appleCalendarOff)
    }

    /// Reads the next week from Apple Calendar when it is on and allowed.
    private func loadAppleEvents() async {
        appleCalendarAccess = deviceCalendar.access
        guard appleCalendarOn else { appleEvents = nil; return }
        let zone = TimeZone(identifier: timeZoneIdentifier()) ?? .current
        let intent = calendarIntent
        let events = await deviceCalendar.events(days: 7)
        guard intent == calendarIntent else { return }
        appleCalendarAccess = deviceCalendar.access
        guard appleCalendarOn else { appleEvents = nil; return }
        appleEvents = events.prefix(40).map { Self.calendarEvent($0, zone) }
    }

    /// "YYYY-MM-DD HH:MM" in this phone's time zone, the way the app shows every event.
    static func calendarEvent(_ e: DeviceEvent, _ zone: TimeZone) -> CalendarEvent {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: e.start)
        let start = String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                           e.allDay ? 0 : (c.hour ?? 0), e.allDay ? 0 : (c.minute ?? 0))
        let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarEvent(title: title.isEmpty ? "(no title)" : title, start: start, allDay: e.allDay)
    }

    /// Sends the next two days of Apple Calendar to NOCTIS for its "Up next" and its answers, when it changed. Off is
    /// sent once, so NOCTIS drops what it had. Quiet on failure: the next check-in tries again.
    private func sendAgenda(_ bridge: any BridgeAPI, channel: String) async {
        // A contact refresh and a direct disconnect may overlap at any await point.
        // Set the task before yielding. It clears its own slot before a waiter can resume.
        while let current = agendaWrite { await current.value }
        guard sharingAllowed, link?.channel == channel else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.agendaWrite = nil }
            await self.writeAgenda(bridge, channel: channel)
        }
        agendaWrite = task
        await task.value
    }

    private func writeAgenda(_ bridge: any BridgeAPI, channel: String) async {
        guard sharingAllowed, link?.channel == channel else { return }
        let intent = calendarIntent
        let on = appleCalendarOn
        func current() -> Bool {
            intent == calendarIntent && sharingAllowed && link?.channel == channel
                && appleCalendarOn == on && (!on || deviceCalendar.access == .allowed)
        }
        let horizon = now().addingTimeInterval(2 * 86400)
        var list: [DeviceEvent] = []
        if on {
            list = await deviceCalendar.events(days: 3).filter { $0.start < horizon }
            guard current() else { return }
            list = Array(list.prefix(12))
        }
        let zone = TimeZone(identifier: timeZoneIdentifier()) ?? .current
        let key = (on ? "on|" : "off|") + list.map { "\($0.start.timeIntervalSince1970)|\($0.allDay)|\($0.title)" }.joined(separator: "\n")
        if agendaSent == key { return }
        if !on && !local.appleCalendarWasSent { agendaSent = key; return }
        // An upload might reach NOCTIS even if its acknowledgement never reaches us.
        // Persist that possibility before sending, until a clear is acknowledged.
        agendaSent = nil
        if on && !local.appleCalendarWasSent { mutate { $0.appleCalendarWasSent = true } }
        do {
            let state: RemoteState
            do { state = try await bridge.agenda(list, on: on, timeZone: zone) }
            catch BridgeError.tooLarge {
                guard current() else { return }
                state = try await bridge.agenda(Array(list.prefix(5)), on: on, timeZone: zone)
            }
            guard current() else { return }
            agendaSent = key
            if on {
                mutate { $0.appleCalendarSyncedAt = now() }
            } else {
                mutate {
                    $0.appleCalendarWasSent = false
                    $0.appleCalendarSyncedAt = nil
                }
            }
            adopt(state)
        } catch {
            // NOCTIS didn't take it: the next check-in sends it again
        }
    }

    // MARK: Weather

    private func loadWeather() async {
        let hadForecast = morning != nil
        if !hadForecast { weatherState = .loading }
        var place = local.place
        if place == nil {
            if let guess = await weatherService.guess(timeZoneIdentifier: timeZoneIdentifier()) {
                mutate { if $0.place == nil { $0.place = guess } }
            }
            place = local.place
        }
        guard let p = place else {
            morning = nil
            weatherState = .noPlace
            return
        }
        async let now: Void = loadCurrent(at: p)
        await loadTomorrow(at: p, hadForecast: hadForecast)
        await now
    }

    private func loadTomorrow(at p: Place, hadForecast: Bool) async {
        do {
            let m = try await weatherService.tomorrow(at: p)
            guard local.place == p else { return }           // another place was chosen meanwhile
            morning = m
            weatherState = .ready
        } catch is CancellationError {
            return
        } catch {
            guard local.place == p else { return }
            weatherState = hadForecast ? .ready : .unavailable
        }
    }

    private func loadCurrent(at p: Place) async {
        guard let c = try? await weatherService.now(at: p), local.place == p else { return }
        current = c
    }

    public func setPlace(_ p: Place) {
        mutate { $0.place = p }
        morning = nil
        current = nil
        weatherState = .loading
        say("Weather for \(p.name)")
        Task { [weak self] in await self?.loadWeather() }
    }

    public func searchPlaces(_ query: String) async throws -> [Place] {
        try await weatherService.search(query)
    }

    // MARK: Setup

    public func finishSetup() {
        mutate { $0.onboarded = true }
    }
}
