import Foundation

/// The phone's own copy of settings: a file in app-private storage, kept out of backups.
public protocol LocalStoring: Sendable {
    func load() -> LocalData
    func save(_ data: LocalData) throws
    func clear()
}

/// Where the link to NOCTIS (channel and key) is kept: the Keychain, this device only, never synced.
public protocol SecretStoring: Sendable {
    func loadLink() -> Link?
    func saveLink(_ link: Link) throws
    func clearLink()
}

public enum AccountError: Error, Equatable, Sendable {
    /// This build has no Google or Firebase configuration.
    case notConfigured
    /// The owner closed the sign-in sheet.
    case cancelled
    case emailInUse
    case weakPassword
    case noSuchAccount
    case wrongCredentials
    case invalidEmail
    case needsRecentSignIn
    case offline
    case tooManyAttempts
    case disabled
    case notAvailableHere
    case failed(String)

    public static let notSetUp = "Sign-in isn’t set up in this build yet. You can use NOCTIS without an account for now."

    /// Calm, specific copy for what went wrong.
    public var message: String {
        switch self {
        case .notConfigured: return Self.notSetUp
        case .cancelled: return ""
        case .emailInUse: return "There’s already an account with that email. Sign in instead."
        case .weakPassword: return "Use a password with at least 8 characters."
        case .noSuchAccount: return "We couldn’t find an account with that email."
        case .wrongCredentials: return "That email and password don’t match."
        case .invalidEmail: return "That email doesn’t look complete."
        case .needsRecentSignIn: return "For safety, confirm it’s you first, then try again."
        case .offline: return "No connection. Check this phone is online."
        case .tooManyAttempts: return "Too many tries. Wait a few minutes, then try again."
        case .disabled: return "This account has been turned off. Contact us if that’s a mistake."
        case .notAvailableHere: return "That isn’t available in this build yet. Use email or Google instead."
        case .failed(let text): return text.isEmpty || text.count > 120 ? "That didn’t work. Try again." : text
        }
    }
}

public enum ReauthMethod: Equatable, Sendable {
    case password(String)
    case google
    case apple
}

/// Sign-in. The account only identifies the owner: settings stay on the phone and on NOCTIS's bridge.
@MainActor
public protocol AccountService: AnyObject {
    /// False when this build has no Firebase configuration: every sign-in then says so, in words.
    var isConfigured: Bool { get }
    var current: Person? { get }
    func signInWithGoogle() async throws -> Person
    func signInWithApple() async throws -> Person
    func signIn(email: String, password: String) async throws -> Person
    func createAccount(name: String, email: String, password: String) async throws -> Person
    func sendPasswordReset(email: String) async throws
    func sendVerification() async throws
    /// Asks Firebase for the latest (for the "verified" flag) and returns it.
    func reload() async -> Person?
    func rename(_ name: String) async throws
    func signOut() async
    func reauthenticate(_ method: ReauthMethod) async throws
    /// Deletes the account for good. Throws `needsRecentSignIn` when it must be confirmed first.
    func deleteAccount() async throws
}

// MARK: - Apple Calendar on this iPhone

/// Whether the app may read this iPhone's calendars.
public enum CalendarAccess: Equatable, Sendable {
    case notAsked
    case allowed
    /// Refused, or limited by Screen Time or a profile: only Settings can change it.
    case denied
}

/// One event from Apple Calendar, as this iPhone has it.
public struct DeviceEvent: Equatable, Sendable {
    public var title: String
    public var start: Date
    public var allDay: Bool

    public init(title: String, start: Date, allDay: Bool) {
        self.title = title
        self.start = start
        self.allDay = allDay
    }
}

/// Apple Calendar (EventKit) behind a protocol, so the tests and the preview run without the phone's calendars. Read only:
/// the app never adds, moves or deletes an event.
@MainActor
public protocol DeviceCalendar: AnyObject {
    var access: CalendarAccess { get }
    /// Asks iOS once. Afterwards only Settings can change the answer.
    func requestAccess() async -> Bool
    /// Every calendar's events from the start of today, for `days` days, in time order.
    func events(days: Int) async -> [DeviceEvent]
}

/// A phone with no calendar to read: the default, so a build without EventKit wiring still works.
@MainActor
public final class NoDeviceCalendar: DeviceCalendar {
    public init() {}
    public var access: CalendarAccess { .denied }
    public func requestAccess() async -> Bool { false }
    public func events(days: Int) async -> [DeviceEvent] { [] }
}
