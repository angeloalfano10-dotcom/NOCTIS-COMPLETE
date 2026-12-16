import Foundation

/// Where things happen on the relay. The names are fixed by the bridge (server/noctis_bridge.py).
public enum Topics {
    /// Linking: worked out from the six-digit code, so only someone who knows the code finds it.
    public static func pair(code: String) -> String {
        "noctis-pair-" + String(sha256Hex("noctis-pair-v1:" + code).prefix(24))
    }

    /// App to bridge.
    public static func up(channel: String) -> String { "noctis-app-\(channel)-up" }

    /// Bridge to app.
    public static func down(channel: String) -> String { "noctis-app-\(channel)-dn" }

    /// 12 random bytes as 24 lowercase hex characters: the pairing nonce and every request id.
    public static func nonce() -> String { Data.random(count: 12).hex }

    /// A channel the bridge made: hex, and nothing that could change a topic's path.
    public static func isPlausibleChannel(_ s: String) -> Bool {
        (8...64).contains(s.utf8.count) && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 122) }
    }
}
