import Foundation

/// Deterministic room-sound night fixtures shared for #06 verification, #14 bridge/board handoff, and #18 review tests.
/// Byte layout: 1 byte per 30-second slot; upper nibble = 2 dB above floor, lower nibble = burst count, `0xFF` = missing.
public enum SleepNightFixtures {
    public struct Fixture: Sendable {
        public let name: String
        public let start: Date
        public let bytes: Data
        public let night: SleepNight
    }

    /// Silent 8-hour night (`0x00` across all 960 slots): 8 h observed quiet time, 0 disturbances, 0 missing.
    public static func silent(start: Date) -> Fixture {
        let bytes = Data(repeating: 0x00, count: 960)
        return Fixture(name: "silent", start: start, bytes: bytes, night: decode(bytes: bytes, start: start))
    }

    /// Noisy 8-hour night (`0x53` = 10 dB, 3 bursts/slot across 960 slots): 0 quiet time, high disturbances, 0 missing.
    public static func noisy(start: Date) -> Fixture {
        let bytes = Data(repeating: 0x53, count: 960)
        return Fixture(name: "noisy", start: start, bytes: bytes, night: decode(bytes: bytes, start: start))
    }

    /// Partial 8-hour night: 4 h quiet (`0x00`) followed by 4 h missing (`0xFF`). Missing samples never raise quiet time.
    public static func partial(start: Date) -> Fixture {
        var bytes = Data(repeating: 0x00, count: 480)
        bytes.append(Data(repeating: 0xFF, count: 480))
        return Fixture(name: "partial", start: start, bytes: bytes, night: decode(bytes: bytes, start: start))
    }

    /// All-missing 8-hour night (`0xFF` across all 960 slots): 0 observed, 8 h missing, 0 quiet time.
    public static func allMissing(start: Date) -> Fixture {
        let bytes = Data(repeating: 0xFF, count: 960)
        return Fixture(name: "allMissing", start: start, bytes: bytes, night: decode(bytes: bytes, start: start))
    }

    /// Quiet night of exact observed quiet duration (`hours` hours of `0x00`, optional trailing missing `FF` hours).
    public static func quietNight(start: Date, quietHours: Double, missingHours: Double = 0, burstSlots: Int = 0) -> SleepNight {
        let quietSlots = max(0, Int((quietHours * 120).rounded()))
        let missingSlots = max(0, Int((missingHours * 120).rounded()))
        var bytes = Data(repeating: 0x00, count: quietSlots)
        if burstSlots > 0 {
            bytes.append(Data(repeating: 0x42, count: burstSlots))
        }
        if missingSlots > 0 {
            bytes.append(Data(repeating: 0xFF, count: missingSlots))
        }
        return decode(bytes: bytes, start: start)
    }

    public static func decode(bytes: Data, start: Date, id: UUID = UUID()) -> SleepNight {
        let reply: JSON = [
            "start": .number(start.timeIntervalSince1970),
            "data": .string(bytes.base64EncodedString()),
        ]
        return (try? SleepSession.decodeNight(reply, id: id, start: start))
            ?? SleepNight(id: id, start: start, end: start.addingTimeInterval(Double(bytes.count) * 30), epochs: [])
    }
}
