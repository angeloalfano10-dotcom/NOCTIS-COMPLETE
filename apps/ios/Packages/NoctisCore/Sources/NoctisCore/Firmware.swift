import Foundation

/// NOCTIS reports software state in `fw`. No block means this clock has not reported OTA support.
/// The app never turns a transport acknowledgement or an unverified reboot into an install confirmation.
public struct Firmware: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case idle, available, checking, queued, installing, trial, unknown
    }

    /// The running version. During a trial it is not necessarily the version that will be kept.
    public var version: String
    public var phase: Phase
    public var automatic: Bool
    public var checked: Date?
    public var latest: String?
    public var notes: String
    public var blockedBecause: String?
    public var needsCable: Bool
    public var percent: Int?
    public var last: String?
    /// Only supported when the clock explicitly advertises it.
    public var canQueue: Bool
    public var queuedVersion: String?
    /// The clock confirmed this build after its boot health check, not merely after a download.
    public var verifiedVersion: String?
    /// The failed version, if NOCTIS returned to a different version.
    public var rolledBackVersion: String?

    public init(version: String, phase: Phase = .idle, automatic: Bool = false, checked: Date? = nil, latest: String? = nil,
                notes: String = "", blockedBecause: String? = nil, needsCable: Bool = false, percent: Int? = nil, last: String? = nil,
                canQueue: Bool = false, queuedVersion: String? = nil, verifiedVersion: String? = nil, rolledBackVersion: String? = nil) {
        self.version = version
        self.phase = phase
        self.automatic = automatic
        self.checked = checked
        self.latest = latest
        self.notes = notes
        self.blockedBecause = blockedBecause
        self.needsCable = needsCable
        self.percent = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        self.last = last
        self.canQueue = canQueue
        self.queuedVersion = queuedVersion
        self.verifiedVersion = verifiedVersion
        self.rolledBackVersion = rolledBackVersion
    }

    public init?(json j: JSON) {
        func version(_ key: String) -> String? {
            guard let value = j[key].string, !value.isEmpty, value.utf8.count <= 16,
                  !value.contains(where: \.isWhitespace) else { return nil }
            return value
        }
        func text(_ key: String) -> String? {
            guard let value = j[key].string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return String(value.prefix(120))
        }
        guard j.objectValue != nil, let current = version("v") else { return nil }
        self.init(
            version: current,
            phase: j["state"].isNull ? .idle : Phase(rawValue: j["state"].stringValue) ?? .unknown,
            automatic: j["auto"].bool ?? false,
            checked: j["checked"].double.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil },
            latest: version("latest"),
            notes: text("notes") ?? "",
            blockedBecause: text("why"),
            needsCable: j["cable"].boolValue,
            percent: j["pct"].int,
            last: text("last"),
            canQueue: j["can_queue"].boolValue,
            queuedVersion: version("queued"),
            verifiedVersion: version("verified"),
            rolledBackVersion: version("rolled_back"))
    }

    public var updateReady: Bool { latest != nil && latest != version && phase == .available && !needsCable }
    public var canInstall: Bool { updateReady && (canQueue || blockedBecause == nil) }
    /// Additional mutations should not interrupt a download or a boot health check.
    public var working: Bool { phase == .checking || phase == .installing || phase == .trial }
    public var following: Bool { working || phase == .queued }
    public var cancellableVersion: String? { phase == .queued && canQueue ? queuedVersion : nil }
    public var confirmedInstall: Bool {
        (phase == .idle || phase == .available) && verifiedVersion == version && rolledBackVersion == nil
    }
    public var confirmedRollback: String? {
        guard phase == .idle || phase == .available, let failed = rolledBackVersion, failed != version else { return nil }
        return failed
    }

    /// The owner sees one clear state rather than estimating it from the version number or last log line.
    public var statusText: String {
        switch phase {
        case .checking: return "Checking for an update…"
        case .queued:
            let title = queuedVersion.map { "Version \($0) queued." } ?? "Update queued."
            return title + (blockedBecause.map { " Waiting: \($0)" } ?? " It will start when it’s safe.")
        case .installing: return percent.map { "Installing… \($0)%" } ?? "Installing…"
        case .trial: return "Restarted on \(version). Checking that everything works."
        case .unknown: return "This app can’t read the update status. Check for a newer app version."
        case .idle, .available: break
        }
        if let failed = confirmedRollback {
            return "Version \(failed) didn’t pass its checks. NOCTIS is back on \(version)."
        }
        if needsCable { return "One cable update is needed before this clock can update over Wi-Fi." }
        if let latest, updateReady { return "Version \(latest) is ready." }
        if confirmedInstall { return "Update to \(version) verified by NOCTIS." }
        if checked != nil { return "No newer update offered." }
        return "Check for an update."
    }
}

/// Owner-only commands over the existing paired and sealed channel. The device selects and verifies
/// the release; a phone never needs to carry or flash the file.
public protocol FirmwareControl: Sendable {
    func firmwareCheck() async throws -> RemoteState
    func firmwareInstall(version: String) async throws -> RemoteState
    func firmwareCancel(version: String?) async throws -> RemoteState
    func firmwareAutomatic(_ on: Bool) async throws -> RemoteState
}

extension SealedBridge: FirmwareControl {
    public func firmwareCheck() async throws -> RemoteState { state(try await call("fwcheck", timeout: 30)) }

    public func firmwareInstall(version: String) async throws -> RemoteState {
        state(try await call("fwinstall", args: ["v": .string(version)], timeout: 30))
    }

    public func firmwareCancel(version: String?) async throws -> RemoteState {
        state(try await call("fwcancel", args: version.map { ["v": .string($0)] } ?? [:], timeout: 30))
    }

    public func firmwareAutomatic(_ on: Bool) async throws -> RemoteState {
        state(try await call("fwauto", args: ["on": .bool(on)], timeout: 30))
    }
}
