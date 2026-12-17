import XCTest
@testable import NoctisCore

/// The stage's light and the colours on its glass follow the approved mockup, scene by scene, and change smoothly.
final class StageLightTests: XCTestCase {
    private func close(_ a: SkyColor, _ hex: UInt32, _ tolerance: Double = 0.02, file: StaticString = #filePath, line: UInt = #line) {
        let b = SkyColor(hex)
        XCTAssertLessThan(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), tolerance, "\(a.hex) is not \(b.hex)", file: file, line: line)
    }

    func testRainHasPaleWordsOnDarkGlass() {
        let t = StageTone.at(elevation: 40, evening: 0, condition: .rain)
        XCTAssertEqual(t.light, 0, accuracy: 1e-9)
        close(t.ink, 0xF2F6FD)
        close(t.button, 0xF2F6FD)
        close(t.buttonInk, 0x10182A)
        XCTAssertEqual(t.softAlpha, 0.72, accuracy: 1e-9)
        XCTAssertEqual(t.lineAlpha, 0.2, accuracy: 1e-9)
    }

    func testAClearDayHasNavyWordsOnWhiteGlassAndADarkButton() {
        let t = StageTone.at(elevation: 50, evening: 0, condition: .clear)
        XCTAssertEqual(t.light, 1, accuracy: 1e-9)
        close(t.ink, 0x10223D)
        close(t.button, 0x140E0B)
        close(t.buttonInk, 0xF6EFE6)
        XCTAssertEqual(t.softAlpha, 0.62, accuracy: 1e-9)
    }

    func testAClearNightIsCreamOnDarkGlass() {
        let t = StageTone.at(elevation: -30, evening: 0, condition: .clear)
        XCTAssertEqual(t.light, 0, accuracy: 1e-9)
        close(t.ink, 0xF6EFE6)
        close(t.buttonInk, 0x140E0B)
        XCTAssertEqual(t.softAlpha, 0.60, accuracy: 1e-9)
    }

    func testTheGlassIsLightOrDarkNeverGrey() {
        // Every height of the sun gives one glass or the other: no grey card in between.
        for i in 0...300 {
            let elevation = -30 + Double(i) * 0.25
            for c in [SkyCondition.clear, .partlyCloudy, .fog, .snow, .cloudy, .rain, .storm] {
                let t = StageTone.at(elevation: elevation, evening: 0, condition: c)
                XCTAssertTrue(t.light == 0 || t.light == 1, "grey glass at \(elevation) for \(c)")
            }
        }
        // The mockup's sunrise (sun on the horizon) is already the light glass; its blue hour is still dark.
        XCTAssertEqual(StageTone.at(elevation: 0, evening: 0, condition: .clear).light, 1)
        XCTAssertEqual(StageTone.at(elevation: -10, evening: 0, condition: .clear).light, 0)
        // Rain and grey cloud keep the dark glass all day.
        XCTAssertEqual(StageTone.at(elevation: 30, evening: 0.5, condition: .rain).light, 0)
        XCTAssertEqual(StageTone.at(elevation: 30, evening: 0.5, condition: .cloudy).light, 0)
    }

    func testTheKeyLightFollowsTheMockupPresets() {
        let rain = StageLight.at(elevation: 40, evening: 0, condition: .rain)
        close(rain.key, 0xC4D6F0)
        close(rain.sillTop, 0x6C81A6)
        let day = StageLight.at(elevation: 50, evening: 0, condition: .clear)
        close(day.key, 0xFFF4E4)
        XCTAssertGreaterThan(day.keyIntensity, rain.keyIntensity * 2)
        let night = StageLight.at(elevation: -30, evening: 0, condition: .clear)
        XCTAssertGreaterThan(night.glow, 0.3)
        XCTAssertEqual(day.glow, 0, accuracy: 0.01)
    }
}
