import Foundation

/// Linking this phone to a NOCTIS with the six-digit code it reads out (held face, “Link my phone”).
public enum Pairing {
    /// How long to wait for NOCTIS to answer the code.
    public static let answerTimeout: TimeInterval = 15

    /// The six digits, from whatever was typed or pasted ("481 293" works). Nil when it isn't six digits.
    public static func normalize(_ input: String) -> String? {
        let digits = input.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.map(Character.init)
        return digits.count == 6 && digits.count == input.filter({ !$0.isWhitespace && $0 != "-" }).count ? String(digits) : nil
    }

    /// Extracts a six-digit pairing code from raw digits or a QR/deep-link URI (e.g. `noctis://pair?code=481293`).
    public static func parseCodeOrLink(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = normalize(trimmed) { return direct }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "noctis",
              components.host?.lowercased() == "pair",
              let raw = components.queryItems?.first(where: { $0.name == "code" })?.value else {
            return nil
        }
        return normalize(raw)
    }

    /// Posts this phone's ephemeral public key on the code's topic and waits for NOCTIS to answer with its own key and,
    /// sealed with the shared ECDH/HKDF key, a fresh channel. Validates >=16-byte CSPRNG nonce, rejects self-reflected keys,
    /// checks optional expected board identity, and surfaces rate-limit/lockout refusals cleanly.
    public static func pair(code rawCode: String, relay: any RelayTransport, timeout: TimeInterval = answerTimeout,
                            expectedBoard: String? = nil,
                            now: @Sendable () -> Date = { Date() }) async throws -> Link {
        guard let code = parseCodeOrLink(rawCode) else { throw BridgeError.invalidCode }
        let mine = AppKeyPair()
        let nonce = Topics.nonce()
        guard nonce.utf8.count >= 32 else { throw BridgeError.linkNotChecked }
        let topic = Topics.pair(code: code)

        let hello: JSON = ["op": "pair", "nonce": .string(nonce), "pub": .string(mine.publicDERBase64)]
        let postedAt: Int
        do { postedAt = try await relay.post(topic: topic, body: hello.text) }
        catch let e as RelayError { throw BridgeError.from(e) }

        let reply: JSON?
        do {
            reply = try await relay.wait(topic: topic, since: postedAt, timeout: timeout) { m in
                m["re"].string == "pair" && m["nonce"].string == nonce ? m : nil
            }
        } catch let e as RelayError { throw BridgeError.from(e) }
        guard let reply else { throw BridgeError.noAnswerToCode }

        if reply["ok"].bool == false {
            let err = reply["error"].stringValue
            let lower = err.lowercased()
            if lower.contains("too many") || lower.contains("rate") || lower.contains("lock") || lower.contains("limit") {
                throw BridgeError.rateLimited
            }
            throw BridgeError.refused(err)
        }
        let theirB64 = reply["pub"].stringValue
        guard !theirB64.isEmpty, theirB64 != mine.publicDERBase64,
              let theirs = Data(base64Encoded: theirB64), !theirs.isEmpty,
              let key = try? Seal.deriveKey(mine: mine, theirDER: theirs, nonce: nonce),
              let inner = Seal.open(key: key, box: reply["box"].stringValue, aad: "pair:" + nonce),
              let j = JSON.parse(inner) else { throw BridgeError.linkNotChecked }
        let channel = j["channel"].stringValue
        guard Topics.isPlausibleChannel(channel) else { throw BridgeError.linkNotChecked }
        let board = j["board"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let expected = expectedBoard?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty {
            guard board.caseInsensitiveCompare(expected) == .orderedSame else { throw BridgeError.linkNotChecked }
        }
        return Link(channel: channel, key: key, board: board.isEmpty ? "NOCTIS" : board, linkedAt: now())
    }
}
