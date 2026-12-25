import Foundation
import XCTest
@testable import NoctisCore

/// An in-memory relay. Messages posted in the same "second" share a time, like the real thing, and a wait returns
/// what was posted from one second before `since`, like the app asks for.
final class FakeRelay: RelayTransport, @unchecked Sendable {
    struct Message { let time: Int; let id: String; let text: String }

    private let lock = NSLock()
    private var messages: [String: [Message]] = [:]
    private var counter = 0
    private(set) var posts: [(topic: String, body: String)] = []

    /// Relay time of the next post, in seconds.
    var time = 1_800_000_000
    /// Waits last this fraction of what they were asked for, so a 20 second wait takes 0.4 seconds.
    var timeoutScale = 0.02
    /// When set, every post fails with it.
    var postFailure: RelayError?
    /// When set, every wait fails with it.
    var waitFailure: RelayError?
    /// The fake NOCTIS: gets every post, returns messages to put on topics.
    var responder: (@Sendable (_ topic: String, _ body: String) -> [(topic: String, body: String)])?

    func post(topic: String, body: String) async throws -> Int {
        if let postFailure { throw postFailure }
        let (at, responder): (Int, (@Sendable (String, String) -> [(topic: String, body: String)])?) = lock.withLock {
            posts.append((topic, body))
            counter += 1
            messages[topic, default: []].append(Message(time: time, id: "m\(counter)", text: body))
            return (time, self.responder)
        }
        let replies = responder?(topic, body) ?? []
        lock.withLock {
            for r in replies {
                counter += 1
                messages[r.topic, default: []].append(Message(time: at, id: "m\(counter)", text: r.body))
            }
        }
        return at
    }

    /// Puts a message on a topic as if someone else posted it.
    func inject(topic: String, body: String, time: Int? = nil) {
        lock.withLock {
            counter += 1
            messages[topic, default: []].append(Message(time: time ?? self.time, id: "m\(counter)", text: body))
        }
    }

    func postsTo(_ topic: String) -> [String] {
        lock.withLock { posts.filter { $0.topic == topic }.map(\.body) }
    }

    var postCount: Int { lock.withLock { posts.count } }

    func wait<T: Sendable>(topic: String, since: Int, timeout: TimeInterval, match: @escaping @Sendable (JSON) -> T?) async throws -> T? {
        if let waitFailure { throw waitFailure }
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .milliseconds(Int(timeout * 1000 * timeoutScale)))
        var seen = Set<String>()
        while true {
            try Task.checkCancellation()
            let batch = lock.withLock { (messages[topic] ?? []).filter { $0.time >= since - 1 && !seen.contains($0.id) } }
            for m in batch {
                seen.insert(m.id)
                if let inner = JSON.parse(m.text), let hit = match(inner) { return hit }
            }
            if clock.now >= end { return nil }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}

/// A NOCTIS (the bridge) in a box, doing what server/noctis_bridge.py does, with the real crypto.
final class FakeNoctis: @unchecked Sendable {
    private let lock = NSLock()
    var code = "481293"
    var board = "NOCTIS"
    /// When false it hears nothing and answers nothing (the way the real bridge treats a phone it forgot).
    var online = true
    var channelOverride: String?
    var settings = AiSettings()
    var contacts: [Contact] = []
    var calendar = Conn(available: true, linked: false, account: "")
    var gmail = Conn(available: true, linked: false, account: "")
    var events: [CalendarEvent] = []
    var notes: [Note] = []
    var assistantUp = true
    var voiceConsole = true
    /// A NOCTIS whose software can take alarms from the phone. When false it behaves like today's bridge: no alarms in its
    /// state, and it doesn't know the two requests.
    var takesAlarms = true
    /// The service answers, the clock never has.
    var silentClock = false
    var ignoreAlarmWrite = false
    var confirmed: Double?
    var brightness: Int?
    var alarms: [DeviceAlarm] = []
    var revision = 1
    var enforceRevision = false
    /// Alarms the way the real clock keeps them: no light to wake with, and a date on every alarm that rings once.
    var keepsAlarmsLikeTheClock = false
    /// Requests it always says no to, and why.
    var refuses: [String: String] = [:]
    var bedside = true
    var boardZone: String?
    var capabilities: AlarmCapabilities?
    var nightData = Data(repeating: 0x00, count: 40)
    var nightStart: Date?
    var tracking = false
    private(set) var wakes: [String] = []
    /// NOCTIS's software, as it reports it. Nil = a NOCTIS that can't update over the internet (no `fw` in its state).
    var fw: [String: JSON]?
    /// What NOCTIS answers to `fwinstall` when it isn't a good moment.
    var installRefusal: String?
    /// What the next `fwcheck` finds: the version it announces.
    var announces: String?
    /// What `fwinstall` was asked for.
    private(set) var installs: [String] = []
    private(set) var firmwareCancels: [String?] = []
    var offlineInstallReply = false
    var connectURL: String? = "https://connect.example.test/abc"
    /// An error to answer the next request with.
    var errorForNext: String?
    /// A bridge from before 13 Dec 2026 doesn't know `forget`; the cloud bridge does.
    var knowsForget = false
    /// What the app last sent from Apple Calendar: nil when nothing, or it was turned off.
    private(set) var agenda: [JSON]?
    private(set) var links: [String: Data] = [:]
    private(set) var ops: [String] = []
    private(set) var lastWho: JSON?
    private(set) var lastArgs: [String: JSON] = [:]

    func handle(topic: String, body: String) -> [(topic: String, body: String)] {
        lock.lock(); defer { lock.unlock() }
        guard online, let message = JSON.parse(body) else { return [] }
        if topic == Topics.pair(code: code), message["op"].string == "pair" { return pair(topic, message) }
        for (channel, key) in links where topic == Topics.up(channel: channel) { return request(channel, key, message) }
        return []
    }

    private func pair(_ topic: String, _ m: JSON) -> [(topic: String, body: String)] {
        let nonce = m["nonce"].stringValue
        guard let peer = Data(base64Encoded: m["pub"].stringValue) else { return [] }
        let mine = AppKeyPair()
        guard let key = try? Seal.deriveKey(mine: mine, theirDER: peer, nonce: nonce) else { return [] }
        let channel = channelOverride ?? Data.random(count: 16).hex
        links[channel] = key
        let inner = #"{"channel": "\#(channel)", "board": "\#(board)"}"#         // spaced the way Python writes it
        let reply: JSON = ["re": "pair", "nonce": .string(nonce), "ok": true, "pub": .string(mine.publicDERBase64),
                           "box": .string(try! Seal.seal(key: key, plain: inner, aad: "pair:" + nonce))]
        return [(topic, reply.text)]
    }

    private func state() -> JSON {
        func conn(_ c: Conn) -> JSON { ["available": .bool(c.available), "linked": .bool(c.linked), "account": .string(c.account)] }
        var out: [String: JSON] = [
            "board": .string(board), "assistant": .bool(assistantUp), "calendar": conn(calendar), "gmail": conn(gmail),
            "settings": settings.json, "contacts": .array(contacts.map(\.json)),
            "notes": .array(notes.map { ["to": .string($0.to), "subject": .string($0.subject), "at": .string($0.at)] }),
            "now": "Saturday 12 December 2026, 21:14", "voice_console": .bool(voiceConsole)]
        if let confirmed { out["confirmed"] = .number(confirmed) }
        if let brightness { out["brightness"] = .number(Double(brightness)) }
        if silentClock { out["boardOffline"] = true }
        if takesAlarms && !silentClock {
            out["alarms"] = .array(alarms.map(\.json))
            out["revision"] = .number(Double(revision))
            out["bedside"] = .bool(bedside)
        }
        if let boardZone { out["boardZone"] = .string(boardZone) }
        if let capabilities {
            out["capabilities"] = ["volume": .bool(capabilities.supportsVolume), "preview": .bool(capabilities.supportsLivePreview)]
        }
        if let nightStart { out["night"] = .number(nightStart.timeIntervalSince1970) }
        if tracking { out["tracking"] = .bool(true) }
        if let fw { out["fw"] = .object(fw) }
        return .object(out)
    }

    private func request(_ channel: String, _ key: Data, _ m: JSON) -> [(topic: String, body: String)] {
        let up = Topics.up(channel: channel), dn = Topics.down(channel: channel)
        guard let text = Seal.open(key: key, box: m["box"].stringValue, aad: up), let req = JSON.parse(text) else { return [] }
        let id = req["id"].stringValue, op = req["op"].stringValue, args = req["args"]
        ops.append(op)
        lastArgs = args.objectValue ?? [:]
        if !req["who"].isNull { lastWho = req["who"] }
        var out: [String: JSON] = ["re": .string(id), "ok": true]
        if let error = errorForNext {
            errorForNext = nil
            out = ["re": .string(id), "ok": false, "error": .string(error)]
        } else if let error = refuses[op] {
            out = ["re": .string(id), "ok": false, "error": .string(error)]
        } else {
            switch op {
            case "hello": out["state"] = state()
            case "settings":
                var s = settings
                if let n = args["nickname"].string { s.nickname = String(n.trimmingCharacters(in: .whitespaces).prefix(40)) }
                if let p = Personality(rawValue: args["personality"].stringValue) { s.personality = p }
                if let v = Voice(rawValue: args["voice"].stringValue.capitalized) { s.voice = v }
                if let l = AnswerLength(rawValue: args["length"].stringValue) { s.length = l }
                if let a = args["about"].string { s.about = String(a.trimmingCharacters(in: .whitespaces).prefix(500)) }
                settings = s
                out["state"] = state()
            case "contacts":
                var people: [Contact] = []
                for c in args["list"].arrayValue.prefix(12) {
                    let name = String(c["name"].stringValue.trimmingCharacters(in: .whitespaces).prefix(40))
                    let email = String(c["email"].stringValue.trimmingCharacters(in: .whitespaces).prefix(120))
                    if !name.isEmpty, Contact.isValidEmail(email), !people.contains(where: { $0.name.lowercased() == name.lowercased() }) {
                        people.append(Contact(name: name, email: email))
                    }
                }
                contacts = people
                out["state"] = state()
            case "connect":
                if let url = connectURL { out["url"] = .string(url) } else { out["connected"] = true; out["state"] = state() }
            case "disconnect":
                if args["toolkit"].string == "googlecalendar" { calendar.linked = false; calendar.account = "" }
                else { gmail.linked = false; gmail.account = "" }
                out["state"] = state()
            case "events":
                out["events"] = .array(calendar.linked ? events.map { ["title": .string($0.title), "start": .string($0.start), "allday": .bool($0.allDay)] } : [])
            case "control":
                if args["key"].string == "brightness" {
                    brightness = args["value"].int
                } else if args["key"].string == "exception" {
                    if args["value"].int == 0 {
                        for i in alarms.indices { alarms[i].omit = nil }
                    } else if let id = args["id"].string, let at = args["at"].double,
                              let i = alarms.firstIndex(where: { $0.id == id }) {
                        alarms[i].omit = DeviceAlarm.dateKey(for: Date(timeIntervalSince1970: at), calendar: .current)
                    }
                    revision += 1
                }
                out["state"] = state()
            case "alarms" where takesAlarms:
                if ignoreAlarmWrite { out["state"] = state(); break }
                if enforceRevision {
                    let sentRev = args["revision"].int
                    if sentRev != revision {
                        out = ["re": .string(id), "ok": false, "error": .string("Stale alarm revision. Refresh before saving.")]
                        break
                    }
                }
                alarms = Array(DeviceAlarm.list(args["list"]).prefix(DeviceAlarm.limit))
                if keepsAlarmsLikeTheClock {
                    for i in alarms.indices {
                        alarms[i].sunrise = nil
                        if alarms[i].days.isEmpty, alarms[i].date == nil { alarms[i].date = alarms[i].nextOccurrenceDateKey(after: Date()) }
                    }
                }
                revision += 1
                out["state"] = state()
            case "start" where bedside:
                let stamp = Int(args["start"].double ?? 1800000000)
                nightStart = Date(timeIntervalSince1970: Double(stamp))
                tracking = true
                out["start"] = .number(Double(stamp))
            case "finish" where bedside:
                let stamp = args["start"].double ?? nightStart?.timeIntervalSince1970 ?? 1800000000
                tracking = false
                out["start"] = .number(stamp)
                out["data"] = .string(nightData.base64EncodedString())
            case "wake" where takesAlarms:
                wakes.append(args["id"].stringValue)
            case "fwcheck" where fw != nil:
                fw?["checked"] = .number(1_800_000_100)
                if let version = announces {
                    fw?["state"] = "available"; fw?["latest"] = .string(version); fw?["notes"] = "Smoother sunrise."
                }
                out["state"] = state()
            case "fwinstall" where fw != nil:
                if let why = installRefusal {
                    out = ["re": .string(id), "ok": false, "error": .string(why)]
                } else if let version = args["v"].string, version == fw?["latest"]?.string {
                    installs.append(version)
                    if offlineInstallReply {
                        var cached = state().objectValue ?? [:]
                        cached["boardOffline"] = true
                        out["state"] = .object(cached)
                    } else {
                        if fw?["can_queue"]?.bool == true, fw?["why"]?.string != nil {
                            fw?["state"] = "queued"
                            fw?["queued"] = .string(version)
                        } else {
                            fw?["v"] = args["v"]
                            fw?["state"] = "trial"
                            fw?["latest"] = nil
                            // Old firmware may emit optimistic prose. The app must ignore it during the trial.
                            fw?["last"] = .string("Updated to \(version)")
                        }
                        out["state"] = state()
                    }
                } else {
                    out = ["re": .string(id), "ok": false, "error": "That version is no longer available."]
                }
            case "fwcancel" where fw?["can_queue"]?.bool == true:
                if fw?["state"]?.string == "queued", let queued = fw?["queued"]?.string,
                   args["v"].isNull || args["v"].string == queued {
                    firmwareCancels.append(args["v"].string)
                    fw?["state"] = "available"
                    fw?["queued"] = nil
                    out["state"] = state()
                } else {
                    out = ["re": .string(id), "ok": false, "error": "This update is no longer waiting."]
                }
            case "fwauto" where fw != nil:
                fw?["auto"] = .bool(args["on"].boolValue)
                out["state"] = state()
            case "unlink":
                links[channel] = nil
            case "agenda":
                agenda = args["on"].boolValue ? args["list"].arrayValue : nil
                out["state"] = state()
            case "forget" where knowsForget:
                settings.nickname = ""
                settings.about = ""
                contacts = []
                notes = []
                calendar.linked = false; calendar.account = ""
                gmail.linked = false; gmail.account = ""
                links[channel] = nil
                agenda = nil
                out["forgotten"] = true
            default:
                out = ["re": .string(id), "ok": false, "error": .string("Unknown request \(op).")]
            }
        }
        guard let reply = try? Seal.seal(key: key, plain: JSON.object(out).text, aad: dn) else { return [] }
        return [(dn, JSON.object(["v": 1, "box": .string(reply)]).text)]
    }

    /// The bridge forgets a phone but keeps the code and everything else: from now on that channel gets no answers.
    func forget(channel: String) { lock.lock(); links[channel] = nil; lock.unlock() }
    var channels: [String] { lock.lock(); defer { lock.unlock() }; return Array(links.keys) }
}

extension FakeRelay {
    static func withNoctis(_ noctis: FakeNoctis = FakeNoctis()) -> (FakeRelay, FakeNoctis) {
        let relay = FakeRelay()
        relay.responder = { topic, body in noctis.handle(topic: topic, body: body) }
        return (relay, noctis)
    }
}

/// A linked phone and the NOCTIS it talks to, ready to use.
func linkedPair() async throws -> (bridge: SealedBridge, relay: FakeRelay, noctis: FakeNoctis, link: Link) {
    let (relay, noctis) = FakeRelay.withNoctis()
    let link = try await Pairing.pair(code: noctis.code, relay: relay)
    return (SealedBridge(link: link, relay: relay), relay, noctis, link)
}

// MARK: - Fakes for the app model

final class MemoryStore: LocalStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data = LocalData()
    private(set) var saves = 0
    private(set) var cleared = false
    func load() -> LocalData { lock.withLock { data } }
    func save(_ d: LocalData) throws { lock.withLock { data = d; saves += 1 } }
    func clear() { lock.withLock { data = LocalData(); cleared = true } }
    var current: LocalData { lock.withLock { data } }
    func preload(_ d: LocalData) { lock.withLock { data = d } }
}

final class MemorySecrets: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var link: Link?
    var failSaving = false
    func loadLink() -> Link? { lock.withLock { link } }
    func saveLink(_ l: Link) throws {
        if failSaving { throw SealError.failed }
        lock.withLock { link = l }
    }
    func clearLink() { lock.withLock { link = nil } }
}

@MainActor
final class FakeAccount: AccountService {
    var isConfigured = true
    var current: Person?
    var log: [String] = []
    var signInResult = Person(uid: "u1", name: "Angelo Alfano", email: "angelo@example.com", verified: true, provider: .password)
    var signInError: AccountError?
    /// Errors for the next deleteAccount calls, first one first.
    var deleteErrors: [AccountError] = []

    func signInWithGoogle() async throws -> Person { try finish("google") }
    func signInWithApple() async throws -> Person { try finish("apple") }
    func signIn(email: String, password: String) async throws -> Person { try finish("signIn") }
    func createAccount(name: String, email: String, password: String) async throws -> Person { try finish("create") }
    private func finish(_ what: String) throws -> Person {
        log.append(what)
        if let signInError { throw signInError }
        current = signInResult
        return signInResult
    }
    func sendPasswordReset(email: String) async throws { log.append("reset") }
    func sendVerification() async throws { log.append("verify") }
    func reload() async -> Person? { current }
    func rename(_ name: String) async throws { current?.name = name; log.append("rename") }
    func signOut() async { log.append("signOut"); current = nil }
    func reauthenticate(_ method: ReauthMethod) async throws { log.append("reauth") }
    func deleteAccount() async throws {
        log.append("delete")
        if !deleteErrors.isEmpty { throw deleteErrors.removeFirst() }
        current = nil
    }
}

final class FakeWeather: WeatherServing, @unchecked Sendable {
    private let lock = NSLock()
    private var _guess: Place? = Place(name: "Limassol", detail: "Cyprus", lat: 34.68, lon: 33.04)
    private var _fails = false
    private var _delay: Duration = .zero
    private(set) var tomorrowCalls: [Place] = []
    private(set) var guessCalls: [String] = []
    var guessResult: Place? { get { lock.withLock { _guess } } set { lock.withLock { _guess = newValue } } }
    var fails: Bool { get { lock.withLock { _fails } } set { lock.withLock { _fails = newValue } } }
    var delay: Duration { get { lock.withLock { _delay } } set { lock.withLock { _delay = newValue } } }

    func search(_ query: String) async throws -> [Place] {
        [Place(name: query, detail: "Somewhere", lat: 1, lon: 2)]
    }
    func guess(timeZoneIdentifier: String) async -> Place? {
        lock.withLock { guessCalls.append(timeZoneIdentifier); return _guess }
    }
    func tomorrow(at place: Place) async throws -> Morning {
        lock.withLock { tomorrowCalls.append(place) }
        if delay > .zero { try await Task.sleep(for: delay) }
        if fails { throw WeatherError.unavailable }
        return Morning(place: place.name, tempAt7: 14, words: "Clear", high: 19, low: 11, rainChance: 10)
    }
}

/// Lets a test act in the middle of a request, the way an owner can while one is on its way.
struct HookedBridge: BridgeAPI {
    let base: any BridgeAPI
    var afterSettings: (@Sendable (AiSettings) async -> Void)?
    var beforeAlarms: (@Sendable ([DeviceAlarm]) async throws -> Void)?

    func hello(who: Person?) async throws -> RemoteState { try await base.hello(who: who) }
    func settings(_ s: AiSettings) async throws -> RemoteState {
        let r = try await base.settings(s)
        await afterSettings?(s)
        return r
    }
    func contacts(_ list: [Contact]) async throws -> RemoteState { try await base.contacts(list) }
    func connect(_ t: Toolkit) async throws -> ConnectResult { try await base.connect(t) }
    func disconnect(_ t: Toolkit) async throws -> RemoteState { try await base.disconnect(t) }
    func events(days: Int) async throws -> [CalendarEvent] { try await base.events(days: days) }
    func alarms(_ list: [DeviceAlarm]) async throws -> RemoteState {
        try await beforeAlarms?(list)
        return try await base.alarms(list)
    }
    func wake(alarm id: String) async throws { try await base.wake(alarm: id) }
    func unlink() async throws { try await base.unlink() }
    func forget() async throws { try await base.forget() }
    func agenda(_ events: [DeviceEvent], on: Bool, timeZone: TimeZone) async throws -> RemoteState {
        try await base.agenda(events, on: on, timeZone: timeZone)
    }
}

/// Apple Calendar as the tests want it: what iOS answers when asked, and the events on it.
@MainActor
final class FakeDeviceCalendar: DeviceCalendar {
    var access: CalendarAccess = .notAsked
    /// What iOS answers the first time the app asks.
    var grants = true
    var list: [DeviceEvent] = []
    private(set) var asked = 0

    func requestAccess() async -> Bool {
        asked += 1
        if access == .notAsked { access = grants ? .allowed : .denied }
        return access == .allowed
    }

    var beforeReturningEvents: (@MainActor (Int) async -> Void)?
    func events(days: Int) async -> [DeviceEvent] {
        let snapshot = access == .allowed ? list : []
        await beforeReturningEvents?(days)
        return snapshot
    }
}

struct HookedProvider: BridgeProviding {
    let base: RelayBridgeProvider
    var afterSettings: (@Sendable (AiSettings) async -> Void)?
    var beforeAlarms: (@Sendable ([DeviceAlarm]) async throws -> Void)?
    func pair(code: String) async throws -> Link { try await base.pair(code: code) }
    func bridge(for link: Link) -> any BridgeAPI { HookedBridge(base: base.bridge(for: link), afterSettings: afterSettings, beforeAlarms: beforeAlarms) }
}

/// A model on fakes: a relay with a NOCTIS behind it, in-memory storage, an account, a forecast.
@MainActor
final class Harness {
    let model: AppModel
    let relay: FakeRelay
    let noctis: FakeNoctis
    let account: FakeAccount
    let store: MemoryStore
    let secrets: MemorySecrets
    let weather: FakeWeather
    let calendar = FakeDeviceCalendar()

    init(signedIn: Bool = true, linked: Bool = false, onboarded: Bool = true, sharing: Bool = true,
         provider: ((RelayBridgeProvider) -> any BridgeProviding)? = nil, localData: LocalData? = nil) async throws {
        (relay, noctis) = FakeRelay.withNoctis()
        account = FakeAccount()
        store = MemoryStore()
        secrets = MemorySecrets()
        weather = FakeWeather()
        var data = localData ?? LocalData()
        data.onboarded = data.onboarded || onboarded
        if sharing && data.sharingAllowedAt == nil { data.sharingAllowedAt = Date(timeIntervalSince1970: 1_765_000_000) }
        store.preload(data)
        if signedIn { account.current = account.signInResult }
        if linked {
            let link = try await Pairing.pair(code: noctis.code, relay: relay)
            try secrets.saveLink(link)
        }
        let base = RelayBridgeProvider(relay: relay)
        model = AppModel(account: account, store: store, secrets: secrets, weather: weather,
                         bridges: provider?(base) ?? base, deviceCalendar: calendar, appleSignInEnabled: true,
                         timeZoneIdentifier: { "Asia/Nicosia" }, toastSeconds: 0.2, refreshInterval: 0)
    }

    /// Waits (up to three seconds) until the condition holds.
    func until(_ what: String = "", file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            if ContinuousClock.now > end { XCTFail("timed out waiting for \(what)", file: file, line: line); return }
            try? await Task.sleep(for: .milliseconds(3))
        }
    }

    /// Starts and waits for the first look at NOCTIS and the forecast to finish.
    func start() async {
        model.start()
        await until("the first look") { !self.model.isRefreshing && (self.model.linked == false || self.model.reach != .checking) && self.model.weatherState != .loading }
    }
}
