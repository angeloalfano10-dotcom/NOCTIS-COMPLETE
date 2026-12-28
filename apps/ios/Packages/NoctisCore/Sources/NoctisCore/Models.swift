import Foundation

// MARK: - The assistant's settings

public enum Personality: String, CaseIterable, Codable, Sendable, Identifiable {
    case warm = "Warm", calm = "Calm", professional = "Professional"
    public var id: String { rawValue }
}

public enum Voice: String, CaseIterable, Codable, Sendable, Identifiable {
    case emily = "Emily", smith = "Smith", sarah = "Sarah", dryw = "Dryw", skye = "Skye", alvin = "Alvin"
    public var id: String { rawValue }
}

/// How long the answers are. The raw values are what the bridge understands.
public enum AnswerLength: String, CaseIterable, Codable, Sendable, Identifiable {
    case brief, short, detail
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .brief: return "One sentence"
        case .short: return "Short"
        case .detail: return "More detail"
        }
    }
}

/// How the assistant talks and what it knows. The names match the firmware and the bridge.
public struct AiSettings: Codable, Equatable, Sendable {
    public static let nicknameLimit = 40
    public static let aboutLimit = 500

    public var nickname: String
    public var personality: Personality
    public var voice: Voice
    public var length: AnswerLength
    public var about: String

    public init(nickname: String = "", personality: Personality = .warm, voice: Voice = .emily,
                length: AnswerLength = .brief, about: String = "") {
        self.nickname = nickname
        self.personality = personality
        self.voice = voice
        self.length = length
        self.about = about
    }

    /// What goes on the wire. Too-long text is cut where the bridge would cut it anyway.
    public var json: JSON {
        [
            "nickname": .string(String(nickname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nicknameLimit))),
            "personality": .string(personality.rawValue),
            "voice": .string(voice.rawValue),
            "length": .string(length.rawValue),
            "about": .string(String(about.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.aboutLimit))),
        ]
    }

    /// Reads what the bridge reports. A value it doesn't know becomes the default, as on Android.
    public init(json j: JSON) {
        self.init(nickname: j["nickname"].stringValue,
                  personality: Personality(rawValue: j["personality"].stringValue) ?? .warm,
                  voice: Voice(rawValue: j["voice"].stringValue) ?? .emily,
                  length: AnswerLength(rawValue: j["length"].stringValue) ?? .brief,
                  about: j["about"].stringValue)
    }
}

// MARK: - People NOCTIS may email

public struct Contact: Codable, Equatable, Sendable, Identifiable {
    public static let limit = 12
    public static let nameLimit = 40
    public static let emailLimit = 120

    public var name: String
    public var email: String
    public var id: String { name.lowercased() }

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }

    public var json: JSON { ["name": .string(name), "email": .string(email)] }

    /// The same rule as the bridge: one @, something either side, and a dot in the domain.
    public static func isValidEmail(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.count > emailLimit || t.contains(where: { $0.isWhitespace }) { return false }
        let parts = t.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    /// The list as read from the bridge: people without a name or an email are left out.
    public static func list(_ j: JSON) -> [Contact] {
        j.arrayValue.compactMap { o in
            let c = Contact(name: o["name"].stringValue, email: o["email"].stringValue)
            return c.name.trimmingCharacters(in: .whitespaces).isEmpty || c.email.trimmingCharacters(in: .whitespaces).isEmpty ? nil : c
        }
    }

    /// What the bridge will keep: names and addresses cut to its limits, no repeats by name, at most twelve.
    public static func cleaned(_ list: [Contact]) -> [Contact] {
        var out: [Contact] = []
        for c in list {
            let name = String(c.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(nameLimit))
            let email = String(c.email.trimmingCharacters(in: .whitespacesAndNewlines).prefix(emailLimit))
            if name.isEmpty || !isValidEmail(email) { continue }
            if out.contains(where: { $0.name.lowercased() == name.lowercased() }) { continue }
            out.append(Contact(name: name, email: email))
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - Weather place

public struct Place: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var detail: String
    public var lat: Double
    public var lon: Double
    public var id: String { "\(name)|\(detail)|\(lat)|\(lon)" }

    public init(name: String, detail: String, lat: Double, lon: Double) {
        self.name = name
        self.detail = detail
        self.lat = lat
        self.lon = lon
    }

    /// Whether this is the city named by the time zone, which is what the app starts with before anyone chooses.
    public func isTimeZoneCity(_ identifier: String) -> Bool { OpenMeteo.city(fromTimeZone: identifier) == name }
}

// MARK: - The link to one NOCTIS

/// The private, sealed channel to this owner's NOCTIS. Lives in the Keychain, on this device only.
public struct Link: Codable, Equatable, Sendable {
    public var channel: String
    public var key: Data
    public var board: String
    public var linkedAt: Date

    public init(channel: String, key: Data, board: String, linkedAt: Date) {
        self.channel = channel
        self.key = key
        self.board = board
        self.linkedAt = linkedAt
    }
}

// MARK: - What the bridge reports

/// One linked account at the bridge: Google Calendar or Gmail.
public struct Conn: Codable, Equatable, Sendable {
    public var available: Bool
    public var linked: Bool
    public var account: String

    public init(available: Bool = false, linked: Bool = false, account: String = "") {
        self.available = available
        self.linked = linked
        self.account = account
    }

    init(json j: JSON) {
        self.init(available: j["available"].boolValue, linked: j["linked"].boolValue, account: j["account"].stringValue)
    }
}

public struct Note: Codable, Equatable, Sendable {
    public var to: String
    public var subject: String
    public var at: String

    public init(to: String, subject: String, at: String) {
        self.to = to
        self.subject = subject
        self.at = at
    }
}

public enum Toolkit: String, CaseIterable, Sendable, Identifiable {
    case calendar = "googlecalendar"
    case gmail
    public var id: String { rawValue }
    public var title: String { self == .calendar ? "Google Calendar" : "Gmail" }
}

/// Capabilities reported by the connected NOCTIS firmware/bridge.
public struct AlarmCapabilities: Equatable, Sendable {
    public var supportsVolume: Bool
    public var supportsLivePreview: Bool

    public init(supportsVolume: Bool = false, supportsLivePreview: Bool = false) {
        self.supportsVolume = supportsVolume
        self.supportsLivePreview = supportsLivePreview
    }

    public init(json j: JSON) {
        supportsVolume = j["volume"].boolValue
        supportsLivePreview = j["preview"].boolValue || j["livePreview"].boolValue
    }
}

/// What the bridge says about this NOCTIS.
public struct RemoteState: Equatable, Sendable {
    public var board: String
    public var assistant: Bool
    public var calendar: Conn
    public var gmail: Conn
    public var settings: AiSettings?
    public var contacts: [Contact]
    public var notes: [Note]
    public var now: String
    public var voiceConsole: Bool
    /// The alarms set on NOCTIS. Nil when this NOCTIS can't take alarms from the phone yet (it doesn't send them).
    public var alarms: [DeviceAlarm]?
    public var revision: Int?
    public var boardZone: String?
    public var capabilities = AlarmCapabilities()
    public var bedside = false
    public var boardOffline = false
    public var confirmed: Date?
    public var speakerVolume: Int?
    public var brightness: Int?
    public var night: Date?
    public var tracking = false
    /// True when NOCTIS's copy of Apple Calendar events has gone stale and needs a sync from this iPhone.
    public var appleCalendarStale = false
    /// When the bridge last received Apple Calendar events from this iPhone.
    public var appleCalendarSyncedAt: Date?
    /// NOCTIS's software and any update for it. Nil when this NOCTIS can't update over the internet.
    public var firmware: Firmware?

    public init(board: String = "NOCTIS", assistant: Bool = true, calendar: Conn = Conn(), gmail: Conn = Conn(),
                settings: AiSettings? = nil, contacts: [Contact] = [], notes: [Note] = [], now: String = "",
                voiceConsole: Bool = false, alarms: [DeviceAlarm]? = nil,
                capabilities: AlarmCapabilities = AlarmCapabilities(), boardZone: String? = nil, firmware: Firmware? = nil) {
        self.board = board
        self.assistant = assistant
        self.calendar = calendar
        self.gmail = gmail
        self.settings = settings
        self.contacts = contacts
        self.notes = notes
        self.now = now
        self.voiceConsole = voiceConsole
        self.alarms = alarms
        self.capabilities = capabilities
        self.boardZone = boardZone
        self.firmware = firmware
    }

    public init(json j: JSON) {
        self.init(
            board: j["board"].stringValue,
            assistant: j["assistant"].boolValue,
            calendar: Conn(json: j["calendar"]),
            gmail: Conn(json: j["gmail"]),
            settings: j["settings"].objectValue == nil ? nil : AiSettings(json: j["settings"]),
            contacts: Contact.list(j["contacts"]),
            notes: j["notes"].arrayValue.compactMap {
                $0.objectValue == nil ? nil : Note(to: $0["to"].stringValue, subject: $0["subject"].stringValue, at: $0["at"].stringValue)
            },
            now: j["now"].stringValue,
            voiceConsole: j["voice_console"].boolValue,
            alarms: j["alarms"].isNull ? nil : DeviceAlarm.list(j["alarms"]),
            capabilities: AlarmCapabilities(json: j["capabilities"]),
            boardZone: j["boardZone"].string)
        revision = j["revision"].int
        bedside = j["bedside"].boolValue
        boardOffline = j["boardOffline"].boolValue
        confirmed = j["confirmed"].double.map(Date.init(timeIntervalSince1970:))
        speakerVolume = j["volume"].int.flatMap { (0...100).contains($0) ? $0 : nil }
        brightness = j["brightness"].int.flatMap { (5...100).contains($0) ? $0 : nil }
        night = j["night"].double.map { Date(timeIntervalSince1970: $0) }
        tracking = j["tracking"].boolValue
        appleCalendarStale = j["appleCalendarStale"].boolValue
        appleCalendarSyncedAt = j["appleCalendarSyncedAt"].double.map {
            Date(timeIntervalSince1970: $0 > 10_000_000_000 ? $0 / 1000 : $0)
        }
        firmware = Firmware(json: j["fw"])
        if let zone = boardZone {
            for index in (alarms ?? []).indices { alarms?[index].zone = zone }
        }
    }

    public func conn(_ toolkit: Toolkit) -> Conn { toolkit == .calendar ? calendar : gmail }
}

public struct CalendarEvent: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    /// "YYYY-MM-DD HH:MM" in the board's time zone; an all-day event is "YYYY-MM-DD 00:00".
    public var start: String
    public var allDay: Bool

    public init(title: String, start: String, allDay: Bool) {
        self.title = title
        self.start = start
        self.allDay = allDay
    }

    public var id: String { start + "|" + title }
    public var date: String { String(start.prefix(10)) }
    public var time: String { allDay ? "All day" : String(start.dropFirst(11).prefix(5)) }
}

/// Tomorrow morning, from the forecast.
public struct Morning: Equatable, Sendable {
    public var place: String
    public var tempAt7: Int
    public var words: String
    public var high: Int
    public var low: Int
    public var rainChance: Int

    public init(place: String, tempAt7: Int, words: String, high: Int, low: Int, rainChance: Int) {
        self.place = place
        self.tempAt7 = tempAt7
        self.words = words
        self.high = high
        self.low = low
        self.rainChance = rainChance
    }
}

// MARK: - The owner

public struct Person: Codable, Equatable, Sendable {
    public enum Provider: String, Codable, Sendable { case google, apple, password }

    public var uid: String
    public var name: String
    public var email: String
    public var verified: Bool
    public var provider: Provider

    public init(uid: String, name: String, email: String, verified: Bool, provider: Provider) {
        self.uid = uid
        self.name = name
        self.email = email
        self.verified = verified
        self.provider = provider
    }

    public var firstName: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = n.split(separator: " ").first { return String(first) }
        let local = email.split(separator: "@").first.map(String.init) ?? ""
        return local.prefix(1).uppercased() + local.dropFirst()
    }

    /// What the bridge is told about the owner at the first contact.
    public var who: JSON {
        ["name": .string(String(name.prefix(60))), "email": .string(String(email.prefix(120)))]
    }
}

// MARK: - What the app keeps on the phone

/// Everything except the link (which is in the Keychain). Changes made while NOCTIS can't be reached are marked by a
/// revision: `aiRevision` goes up with every edit and `aiSentRevision` is the last one NOCTIS confirmed, so an edit made
/// while an earlier one is still on its way is never lost.
public struct AlarmReceipt: Codable, Equatable, Sendable {
    public let linkedAt: Date
    public let confirmedAt: Date
    public let alarms: [DeviceAlarm]
}

public struct LocalData: Codable, Equatable, Sendable {
    public var roomPreferences: String?
    public var alarmReceipt: AlarmReceipt?
    public var guest = false
    public var onboarded = false
    public var ai = AiSettings()
    public var aiRevision = 0
    public var aiSentRevision = 0
    public var contacts: [Contact] = []
    public var contactsRevision = 0
    public var contactsSentRevision = 0
    public var place: Place?
    /// When the owner agreed that what this phone sends NOCTIS may reach the services that power it. Nil: not agreed.
    public var sharingAllowedAt: Date?
    /// The owner turned Apple Calendar on: this phone reads it and sends the next events to NOCTIS.
    public var appleCalendar = false
    /// NOCTIS has events from Apple Calendar: turning it off must tell NOCTIS to drop them.
    public var appleCalendarWasSent = false
    /// When this iPhone last sent Apple Calendar events to NOCTIS.
    public var appleCalendarSyncedAt: Date?
    /// Queued alarm list waiting to retry when NOCTIS comes back online.
    public var pendingAlarms: [DeviceAlarm]?
    /// Alarm revision the clock had when `pendingAlarms` was queued, so reconnect never overwrites newer clock edits.
    public var pendingAlarmsBaseRevision: Int?

    public init() {}

    public var aiPending: Bool { aiRevision != aiSentRevision }
    public var contactsPending: Bool { contactsRevision != contactsSentRevision }

    private enum CodingKeys: String, CodingKey {
        case roomPreferences, alarmReceipt, guest, onboarded, ai, aiRevision, aiSentRevision, contacts, contactsRevision, contactsSentRevision, place, sharingAllowedAt,
             appleCalendar, appleCalendarWasSent, appleCalendarSyncedAt, pendingAlarms, pendingAlarmsBaseRevision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomPreferences = try? c.decode(String.self, forKey: .roomPreferences)
        alarmReceipt = try? c.decode(AlarmReceipt.self, forKey: .alarmReceipt)
        guest = try c.decodeIfPresent(Bool.self, forKey: .guest) ?? false
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        ai = try c.decodeIfPresent(AiSettings.self, forKey: .ai) ?? AiSettings()
        aiRevision = try c.decodeIfPresent(Int.self, forKey: .aiRevision) ?? 0
        aiSentRevision = try c.decodeIfPresent(Int.self, forKey: .aiSentRevision) ?? 0
        contacts = try c.decodeIfPresent([Contact].self, forKey: .contacts) ?? []
        contactsRevision = try c.decodeIfPresent(Int.self, forKey: .contactsRevision) ?? 0
        contactsSentRevision = try c.decodeIfPresent(Int.self, forKey: .contactsSentRevision) ?? 0
        place = try c.decodeIfPresent(Place.self, forKey: .place)
        sharingAllowedAt = try c.decodeIfPresent(Date.self, forKey: .sharingAllowedAt)
        appleCalendar = try c.decodeIfPresent(Bool.self, forKey: .appleCalendar) ?? false
        appleCalendarWasSent = try c.decodeIfPresent(Bool.self, forKey: .appleCalendarWasSent) ?? false
        appleCalendarSyncedAt = try? c.decodeIfPresent(Date.self, forKey: .appleCalendarSyncedAt)
        pendingAlarms = try? c.decodeIfPresent([DeviceAlarm].self, forKey: .pendingAlarms)
        pendingAlarmsBaseRevision = try? c.decodeIfPresent(Int.self, forKey: .pendingAlarmsBaseRevision)
    }
}
