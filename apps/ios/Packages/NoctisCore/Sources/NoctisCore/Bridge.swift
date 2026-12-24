import Foundation

public enum ConnectResult: Equatable, Sendable {
    /// Open this https link in a browser tab so the owner can sign in to Google.
    case link(URL)
    /// Already connected: here is the new state.
    case connected(RemoteState)
}

/// Everything the app asks NOCTIS to do. Behind a protocol so the screens run on sample data and the tests on a fake.
public protocol BridgeAPI: Sendable {
    func hello(who: Person?) async throws -> RemoteState
    func settings(_ settings: AiSettings) async throws -> RemoteState
    func contacts(_ list: [Contact]) async throws -> RemoteState
    func connect(_ toolkit: Toolkit) async throws -> ConnectResult
    func disconnect(_ toolkit: Toolkit) async throws -> RemoteState
    func events(days: Int) async throws -> [CalendarEvent]
    /// Replaces the alarms on NOCTIS.
    func alarms(_ list: [DeviceAlarm]) async throws -> RemoteState
    /// Tells NOCTIS that now is a light moment inside an alarm's window, so it may ring that alarm now.
    func wake(alarm id: String) async throws
    /// Sends what is on Apple Calendar for the next days, so NOCTIS can show and read it. `on: false` with no events tells
    /// NOCTIS that Apple Calendar is off, and it drops what it had.
    func agenda(_ events: [DeviceEvent], on: Bool, timeZone: TimeZone) async throws -> RemoteState
    func unlink() async throws
    /// Asks NOCTIS's online service to delete everything it holds for the owner (name, email, settings, people, the list of
    /// notes, the Google connection and the calendar feed) and to forget this phone's link. Throws `refused` on a service
    /// that doesn't know the request yet.
    func forget() async throws
    /// Hardware sleep-tracking RPC (`start` / `finish`), matching Android parity.
    func night(op: String, startSeconds: Int?) async throws -> JSON
}

extension BridgeAPI {
    public func night(op: String, startSeconds: Int? = nil) async throws -> JSON {
        throw BridgeError.refused("This NOCTIS doesn’t support sleep tracking from the phone yet.")
    }
}

extension BridgeError {
    /// What an answer with an error means. NOCTIS's service also answers when the clock itself stayed quiet or was busy: the
    /// request may have arrived or not, and asking again later helps, so that counts as no answer and never as a no.
    static func answered(_ text: String) -> BridgeError {
        if text == "unlinked" { return .forgotten }
        let words = plain(text)
        let quiet = ["hasn’t confirmed", "is syncing", "temporary server error", "already requested"]
        return quiet.contains { words.contains($0) } ? .noAnswer : .refused(text)
    }

    /// Why NOCTIS didn't take a list of alarms.
    enum AlarmRefusal: Equatable {
        /// The alarms on NOCTIS changed since this phone last read them.
        case changed
        /// The clock uses one sentence for a list that is out of date and for an alarm it can't keep. The revision tells which.
        case changedOrInvalid
        /// It will never take this list from this phone.
        case invalid
        /// Not now: its screen is in use, an alarm is ringing, or its clock isn't set yet.
        case later
    }

    /// Nil when this isn't a refusal at all.
    var alarmRefusal: AlarmRefusal? {
        guard case .refused(let text) = self else { return nil }
        let words = Self.plain(text)
        func says(_ list: [String]) -> Bool { list.contains { words.contains($0) } }
        if says(["could not validate or store"]) { return .changedOrInvalid }
        if says(["revision", "stale", "conflict", "changed on noctis", "time zone changed", "refresh alarms before"]) { return .changed }
        if says(["check the alarm", "up to eight alarms", "invalid alarm", "one-time alarm date", "owner", "pair this device",
                 "unknown request"]) { return .invalid }
        return .later
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "'", with: "’").lowercased()
    }
}

/// Optional bedside control capability for alarm exceptions (`skip` / `undo skip`), implemented by `SealedBridge` and sample previews.
public protocol DeviceControlling: Sendable {
    func control(_ args: JSON) async throws -> RemoteState
}

/// Links this phone and opens the bridge for a link.
public protocol BridgeProviding: Sendable {
    func pair(code: String) async throws -> Link
    func bridge(for link: Link) -> any BridgeAPI
}

public struct RelayBridgeProvider: BridgeProviding {
    public let relay: any RelayTransport

    public init(relay: any RelayTransport = NtfyRelay()) {
        self.relay = relay
    }

    public func pair(code: String) async throws -> Link {
        try await Pairing.pair(code: code, relay: relay)
    }

    public func bridge(for link: Link) -> any BridgeAPI {
        SealedBridge(link: link, relay: relay)
    }
}

/// Requests to the bridge over the sealed channel: `noctis-app-<channel>-up` out, `-dn` back.
public struct SealedBridge: BridgeAPI {
    /// A message the relay takes is under 4096 bytes.
    static let relayLimit = 4096

    public let link: Link
    let relay: any RelayTransport

    public init(link: Link, relay: any RelayTransport) {
        self.link = link
        self.relay = relay
    }

    /// One request. Throws `BridgeError`, or `CancellationError` when the task is cancelled.
    func call(_ op: String, args: JSON = [:], who: JSON? = nil, timeout: TimeInterval = 40) async throws -> JSON {
        let id = Topics.nonce()
        let up = Topics.up(channel: link.channel), dn = Topics.down(channel: link.channel)
        var request: [String: JSON] = ["id": .string(id), "op": .string(op), "args": args]
        if let who { request["who"] = who }

        guard let box = try? Seal.seal(key: link.key, plain: JSON.object(request).text, aad: up) else { throw BridgeError.unreadable }
        let message = JSON.object(["v": 1, "box": .string(box)]).text
        guard message.utf8.count < Self.relayLimit else { throw BridgeError.tooLarge }

        let postedAt: Int
        do { postedAt = try await relay.post(topic: up, body: message) }
        catch let e as RelayError { throw BridgeError.from(e) }

        let key = link.key
        let reply: JSON?
        do {
            reply = try await relay.wait(topic: dn, since: postedAt, timeout: timeout) { m in
                guard let text = Seal.open(key: key, box: m["box"].stringValue, aad: dn), let r = JSON.parse(text),
                      r["re"].string == id else { return nil }
                return r
            }
        } catch let e as RelayError { throw BridgeError.from(e) }

        guard let reply else { throw BridgeError.noAnswer }
        guard reply["ok"].boolValue else {
            throw BridgeError.answered(reply["error"].stringValue)
        }
        return reply
    }

    func state(_ reply: JSON) -> RemoteState {
        RemoteState(json: reply["state"].objectValue == nil ? reply : reply["state"])
    }

    public func hello(who: Person?) async throws -> RemoteState {
        state(try await call("hello", who: who?.who))
    }

    public func helloFresh(who: Person?) async throws -> RemoteState {
        state(try await call("hello", args: ["fresh": true], who: who?.who))
    }

    public func settings(_ settings: AiSettings) async throws -> RemoteState {
        state(try await call("settings", args: settings.json))
    }

    public func contacts(_ list: [Contact]) async throws -> RemoteState {
        state(try await call("contacts", args: ["list": .array(Contact.cleaned(list).map(\.json))]))
    }

    public func connect(_ toolkit: Toolkit) async throws -> ConnectResult {
        let r = try await call("connect", args: ["toolkit": .string(toolkit.rawValue)], timeout: 30)
        if let text = r["url"].string, text.hasPrefix("https://"), let url = URL(string: text) { return .link(url) }
        if r["connected"].boolValue { return .connected(state(r)) }
        throw BridgeError.refused("No sign-in link came back.")
    }

    public func disconnect(_ toolkit: Toolkit) async throws -> RemoteState {
        state(try await call("disconnect", args: ["toolkit": .string(toolkit.rawValue)], timeout: 30))
    }

    public func events(days: Int) async throws -> [CalendarEvent] {
        let r = try await call("events", args: ["days": .number(Double(days))])
        return r["events"].arrayValue.compactMap { e in
            e.objectValue == nil ? nil : CalendarEvent(title: e["title"].stringValue, start: e["start"].stringValue, allDay: e["allday"].boolValue)
        }
    }

    public func alarms(_ list: [DeviceAlarm]) async throws -> RemoteState {
        state(try await call("alarms", args: ["list": .array(list.map(\.json))]))
    }

    func replace(_ list: [DeviceAlarm], revision: Int) async throws -> RemoteState {
        state(try await call("alarms", args: ["list": .array(list.map(\.json)), "revision": .number(Double(revision))]))
    }

    public func wake(alarm id: String) async throws {
        _ = try await call("wake", args: ["id": .string(id), "why": "light"], timeout: 12)
    }

    public func unlink() async throws {
        _ = try await call("unlink", timeout: 8)
    }

    public func agenda(_ events: [DeviceEvent], on: Bool, timeZone: TimeZone) async throws -> RemoteState {
        state(try await call("agenda", args: ["on": .bool(on), "list": .array(events.map { Self.agendaRow($0, timeZone) })]))
    }

    /// A timed event goes as its instant (NOCTIS writes it in its own time zone); an all-day event as its date here.
    static func agendaRow(_ e: DeviceEvent, _ zone: TimeZone) -> JSON {
        let title = String(e.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard e.allDay else { return ["title": .string(title), "at": .number(e.start.timeIntervalSince1970.rounded())] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let d = cal.dateComponents([.year, .month, .day], from: e.start)
        let date = String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
        return ["title": .string(title), "allday": true, "date": .string(date)]
    }

    public func forget() async throws {
        let r = try await call("forget", timeout: 15)
        guard r["forgotten"].boolValue else { throw BridgeError.refused("NOCTIS didn’t confirm.") }
    }

    public func night(op: String, startSeconds: Int? = nil) async throws -> JSON {
        let args: JSON = startSeconds.map { ["start": .number(Double($0))] } ?? [:]
        return try await call(op, args: args)
    }
}

extension SealedBridge: DeviceControlling {
    public func control(_ args: JSON) async throws -> RemoteState {
        state(try await call("control", args: args))
    }
}
