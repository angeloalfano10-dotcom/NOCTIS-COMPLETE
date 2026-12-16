import Foundation
import NoctisCore

/// The tracked nights: files in the app's private storage on this phone, kept out of backups, readable once the phone has been
/// unlocked after a restart (so a night can still be written while the phone is locked on the bedside table). Nothing about
/// a night leaves the phone.
final class FileSleepStore: SleepStoring, @unchecked Sendable {
    private let nightsURL: URL
    private let currentURL: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NOCTIS", isDirectory: true).appendingPathComponent("Sleep", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        nightsURL = base.appendingPathComponent("nights.json")
        currentURL = base.appendingPathComponent("tonight.json")
    }

    func loadNights() -> [SleepNight] { read([SleepNight].self, nightsURL) ?? [] }
    func saveNights(_ nights: [SleepNight]) throws { try write(nights, nightsURL) }
    func loadCurrent() -> SleepNight? { read(SleepNight.self, currentURL) }

    func saveCurrent(_ night: SleepNight?) throws {
        if let night {
            try write(night, currentURL)
        } else {
            lock.withLock { try? FileManager.default.removeItem(at: currentURL) }
        }
    }

    func clear() {
        lock.withLock {
            for url in [nightsURL, currentURL] { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        lock.withLock {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
    }

    private func write<T: Encodable>(_ value: T, _ url: URL) throws {
        try lock.withLock {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            var target = url
            try? target.setResourceValues(excluded)
        }
    }
}
