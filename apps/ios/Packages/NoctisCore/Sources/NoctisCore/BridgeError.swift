import Foundation

/// Everything that can go wrong between this phone and NOCTIS, in words the owner can act on.
public enum BridgeError: Error, Equatable, Sendable {
    case invalidCode
    case notLinked
    /// This phone couldn't reach the relay.
    case offline
    /// The relay asked for fewer requests.
    case rateLimited
    /// The relay took the request, but NOCTIS didn't answer in time.
    case noAnswer
    /// Pairing: nothing answered the code (a wrong code gets no reply at all, so this can't tell which).
    case noAnswerToCode
    /// NOCTIS answered with an error.
    case refused(String)
    /// NOCTIS says it doesn't know this phone.
    case forgotten
    /// The answer couldn't be read.
    case unreadable
    /// Pairing: the answer didn't open with the shared key.
    case linkNotChecked
    /// The message would be bigger than the relay takes (4096 bytes).
    case tooLarge

    public var message: String {
        switch self {
        case .invalidCode: return "Enter the six digits NOCTIS read out."
        case .notLinked: return "Link NOCTIS first."
        case .offline: return "No connection. Check this phone is online."
        case .rateLimited: return "Too many tries in a row. Wait a minute, then try again."
        case .noAnswer: return "NOCTIS isn’t answering right now. Check that it’s plugged in and on Wi-Fi, then try again."
        case .noAnswerToCode:
            return "No reply to that code. Check the digits, and ask NOCTIS for a new code if it’s more than 10 minutes old. If the code is right, check that NOCTIS is on and online."
        case .refused(let text):
            let clean = text.replacingOccurrences(of: "'", with: "’").trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "That didn’t work." : String(clean.prefix(200))
        case .forgotten: return "NOCTIS forgot this phone. Link it again."
        case .unreadable: return "NOCTIS sent an answer this phone couldn’t read."
        case .linkNotChecked: return "The link couldn’t be checked. Ask NOCTIS for a new code."
        case .tooLarge: return "That is too long to send. Shorten it and try again."
        }
    }

    /// True when waiting or trying again later can help, and nothing the owner typed is wrong.
    public var isTemporary: Bool {
        switch self {
        case .offline, .rateLimited, .noAnswer, .noAnswerToCode: return true
        default: return false
        }
    }

    static func from(_ relay: RelayError) -> BridgeError {
        switch relay {
        case .unreachable: return .offline
        case .rateLimited: return .rateLimited
        case .status, .badReply: return .offline
        }
    }
}
