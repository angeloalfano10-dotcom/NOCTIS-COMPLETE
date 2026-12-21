import Foundation
import Security
import NoctisCore

/// Keeps the link to NOCTIS (its channel and the shared key) in the Keychain: on this phone only, never synced, not in
/// backups, and out of reach until the phone has been unlocked once after a restart.
final class KeychainSecretStore: SecretStoring, @unchecked Sendable {
    private let service: String
    private let account = "noctis-link"
    private let lock = NSLock()

    /// - Parameter defaults: where the app notes that it has run before. Keychain items outlive the app, so a link left by an
    ///   earlier install (whose settings are gone) is dropped the first time a new install runs.
    init(service: String = "tech.offhours.noctis.link", defaults: UserDefaults = .standard) {
        self.service = service
        let marker = "tech.offhours.noctis.installed"
        if !defaults.bool(forKey: marker) {
            clearLink()
            defaults.set(true, forKey: marker)
        }
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    func loadLink() -> Link? {
        lock.lock(); defer { lock.unlock() }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Link.self, from: data)
    }

    func saveLink(_ link: Link) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try JSONEncoder().encode(link)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError.status(updateStatus) }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(q as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError.status(addStatus) }
    }

    func clearLink() {
        lock.lock(); defer { lock.unlock() }
        SecItemDelete(query as CFDictionary)
    }
}

enum KeychainError: Error {
    case status(OSStatus)
}
