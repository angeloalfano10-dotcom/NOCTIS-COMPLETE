import Foundation
import CryptoKit

public enum SealError: Error, Equatable, Sendable {
    case badPublicKey
    case badKey
    case failed
}

/// The app's half of a pairing: one P-256 key pair, used once.
public struct AppKeyPair: @unchecked Sendable {
    let privateKey: P256.KeyAgreement.PrivateKey

    public init() { privateKey = P256.KeyAgreement.PrivateKey() }

    /// For the test vectors.
    public init(rawRepresentation: Data) throws {
        privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: rawRepresentation)
    }

    /// The public key as DER (SubjectPublicKeyInfo), the form the bridge reads.
    public var publicDER: Data { privateKey.publicKey.derRepresentation }
    public var publicDERBase64: String { publicDER.base64EncodedString() }
}

/// ECDH P-256, then HKDF-SHA256, then AES-256-GCM: the same steps as the bridge and the Android app.
public enum Seal {
    /// The raw ECDH secret. Only the tests look at it.
    public static func sharedSecret(mine: AppKeyPair, theirDER: Data) throws -> Data {
        guard let theirs = try? P256.KeyAgreement.PublicKey(derRepresentation: theirDER) else { throw SealError.badPublicKey }
        guard let secret = try? mine.privateKey.sharedSecretFromKeyAgreement(with: theirs) else { throw SealError.badPublicKey }
        return secret.withUnsafeBytes { Data($0) }
    }

    /// The channel key: HKDF-SHA256 over the shared secret, salt `noctis-app-v1:<nonce>`, info `noctis channel key`, 32 bytes.
    public static func deriveKey(mine: AppKeyPair, theirDER: Data, nonce: String) throws -> Data {
        guard let theirs = try? P256.KeyAgreement.PublicKey(derRepresentation: theirDER) else { throw SealError.badPublicKey }
        guard let secret = try? mine.privateKey.sharedSecretFromKeyAgreement(with: theirs) else { throw SealError.badPublicKey }
        let key = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("noctis-app-v1:\(nonce)".utf8),
            sharedInfo: Data("noctis channel key".utf8),
            outputByteCount: 32)
        return key.withUnsafeBytes { Data($0) }
    }

    /// base64(12-byte IV + ciphertext + 16-byte tag), with `aad` authenticated but not sent.
    public static func seal(key: Data, plain: String, aad: String) throws -> String {
        try seal(key: key, plain: plain, aad: aad, iv: Data.random(count: 12))
    }

    /// With a chosen IV. Only the tests pass one, to match the test vectors byte for byte.
    static func seal(key: Data, plain: String, aad: String, iv: Data) throws -> String {
        guard key.count == 32 else { throw SealError.badKey }
        guard let nonce = try? AES.GCM.Nonce(data: iv),
              let box = try? AES.GCM.seal(Data(plain.utf8), using: SymmetricKey(data: key), nonce: nonce, authenticating: Data(aad.utf8)),
              let combined = box.combined else { throw SealError.failed }
        return combined.base64EncodedString()
    }

    /// The plain text, or nil when the box isn't from this key and this `aad`.
    public static func open(key: Data, box: String, aad: String) -> String? {
        guard key.count == 32, let raw = Data(base64Encoded: box), raw.count >= 28,
              let sealed = try? AES.GCM.SealedBox(combined: raw),
              let plain = try? AES.GCM.open(sealed, using: SymmetricKey(data: key), authenticating: Data(aad.utf8)) else { return nil }
        return String(data: plain, encoding: .utf8)
    }
}
