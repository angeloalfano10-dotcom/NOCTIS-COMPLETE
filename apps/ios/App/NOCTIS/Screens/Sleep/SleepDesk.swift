import SwiftUI
import NoctisCore

/// The nights, read once and shared by every page: what they say, which one is open, and the mountains made from them.
@MainActor @Observable
final class SleepDesk {
    static let shared = SleepDesk()

    private(set) var insights = SleepInsights.empty
    /// The nights have been read at least once.
    private(set) var ready = false
    /// The night the Sleep page shows; nil is the latest.
    var chosen: UUID?
    /// Every night, one range behind the other, is open.
    var showsNights = false

    /// The nights flown over in "All your nights": the newest ones, so the mountains don't fill the phone's memory.
    var flyover: [ReadNight] { Array(insights.nights.suffix(28)) }

    var night: ReadNight? { insights.nights.first { $0.id == chosen } ?? insights.last }

    func read(_ nights: [SleepNight]) async {
        let made = await Task.detached(priority: .userInitiated) { SleepInsights.build(nights) }.value
        guard !Task.isCancelled else { return }
        // A newer night takes over from an older one that was being looked at.
        if let new = made.last?.id, new != insights.last?.id { chosen = nil }
        insights = made
        ready = true
        World.shared.ranges.set(flyover)
        if made.nights.isEmpty { World.shared.ranges.clear() }
    }

    /// One night by itself, for one that isn't on the list.
    func read(_ night: SleepNight) async -> ReadNight {
        if let known = insights.nights.first(where: { $0.id == night.id }) { return known }
        let cycle = insights.cycle
        return await Task.detached(priority: .userInitiated) { ReadNight(night, cycle: cycle) }.value
    }
}
