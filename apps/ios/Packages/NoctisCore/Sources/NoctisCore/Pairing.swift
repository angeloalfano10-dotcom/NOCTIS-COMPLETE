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

    /// Posts this phone's public key on the code's topic and waits for NOCTIS to answer with its own key and, sealed
    /// with the shared key, a fresh channel. A wrong code gets no answer at all, so a timeout can't say which it was.
    public static func pair(code rawCode: String, relay: any RelayTransport, timeout: TimeInterval = answerTimeout,
                            now: @Sendable () -> Date = { Date() }) async throws -> Link {
        guard let code = normalize(rawCode) else { throw BridgeError.invalidCode }
        let mine = AppKeyPair()
        let nonce = Topics.nonce()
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

        if reply["ok"].bool == false { throw BridgeError.refused(reply["error"].stringValue) }
        guard let theirs = Data(base64Encoded: reply["pub"].stringValue),
              let key = try? Seal.deriveKey(mine: mine, theirDER: theirs, nonce: nonce),
              let inner = Seal.open(key: key, box: reply["box"].stringValue, aad: "pair:" + nonce),
              let j = JSON.parse(inner) else { throw BridgeError.linkNotChecked }
        let channel = j["channel"].stringValue
        guard Topics.isPlausibleChannel(channel) else { throw BridgeError.linkNotChecked }
        let board = j["board"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return Link(channel: channel, key: key, board: board.isEmpty ? "NOCTIS" : board, linkedAt: now())
    }
}
