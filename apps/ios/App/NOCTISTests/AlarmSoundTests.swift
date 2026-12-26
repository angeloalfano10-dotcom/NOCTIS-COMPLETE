import AVFoundation
import NoctisCore
import XCTest
@testable import NOCTIS

final class AlarmSoundTests: XCTestCase {
    func testAllSelectableSoundsHavePlayableLocalSamples() throws {
        for i in DeviceAlarm.tones.indices {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "tone\(i)", withExtension: "m4a"))
            let sample = try AVAudioPlayer(contentsOf: url)
            XCTAssertEqual(sample.duration, 6, accuracy: 0.1, DeviceAlarm.tones[i])
        }
    }

    func testEveryMelodyHasAPreview() throws {
        for i in DeviceAlarm.tones.count..<DeviceAlarm.allTones.count {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "tone\(i)", withExtension: "m4a"))
            XCTAssertGreaterThan(try AVAudioPlayer(contentsOf: url).duration, 5, DeviceAlarm.allTones[i])
        }
    }

    func testTimeEditKeepsClockOnlySoundUnlessExplicitlyReplaced() throws {
        let snapshot = DeviceAlarm(id: "a", hour: 6, minute: 30).json
        for original in [snapshot, JSON.object(["id": .string("a"), "time": .string("06:30"), "tone": .number(12)])] {
            var alarm = try XCTUnwrap(DeviceAlarm(json: original))
            alarm.minute = 45
            XCTAssertNil(alarm.tone)
            XCTAssertNil(alarm.json["tone"].int)
            XCTAssertEqual(alarm.json["time"].string, "06:45")
            alarm.tone = 0
            XCTAssertEqual(alarm.json["tone"].int, 0)
        }
    }
}
