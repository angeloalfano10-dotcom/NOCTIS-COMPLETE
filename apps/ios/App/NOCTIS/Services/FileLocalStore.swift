import Foundation
import NoctisCore
import os

/// The phone's own copy of settings: one file in the app's private storage, kept out of backups and out of reach until the
/// phone has been unlocked once after a restart.
final class FileLocalStore: LocalStoring, @unchecked Sendable {
    private static let logger = Logger(subsystem: "tech.offhours.noctis", category: "LocalStore")
    private let url: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NOCTIS", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        } catch {
            Self.logger.error("Could not create local store directory: \(error.localizedDescription, privacy: .public)")
        }
        url = base.appendingPathComponent("phone.json")
    }

    func load() -> LocalData {
        lock.lock(); defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: url.path) else { return LocalData() }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(LocalData.self, from: data)
        } catch {
            Self.logger.error("Could not read local store; returning defaults: \(error.localizedDescription, privacy: .public)")
            return LocalData()
        }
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
