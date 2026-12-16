import Foundation
import NoctisCore

/// The phone's own copy of settings: one file in the app's private storage, kept out of backups and out of reach until the
/// phone has been unlocked once after a restart.
final class FileLocalStore: LocalStoring, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NOCTIS", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("phone.json")
    }

    func load() -> LocalData {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url), let local = try? JSONDecoder().decode(LocalData.self, from: data) else {
            return LocalData()
        }
        return local
    }

    func save(_ data: LocalData) throws {
        lock.lock(); defer { lock.unlock() }
        let encoded = try JSONEncoder().encode(data)
        try encoded.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(excluded)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
    }
}
