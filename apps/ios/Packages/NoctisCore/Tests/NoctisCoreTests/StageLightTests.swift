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

    func testDawnTurnsTheGlassLightWithoutAJump() {
        var previous = StageTone.at(elevation: -8, evening: 0, condition: .clear)
        for i in 1...200 {
            let t = StageTone.at(elevation: -8 + Double(i) * 0.1, evening: 0, condition: .clear)
            XCTAssertLessThan(abs(t.light - previous.light), 0.05, "the glass jumped at \(i)")
            XCTAssertLessThan(abs(t.ink.luminance - previous.ink.luminance), 0.06, "the words jumped at \(i)")
            previous = t
        }
    }

    func testTheKeyLightFollowsTheMockupPresets() {
        let rain = StageLight.at(elevation: 40, evening: 0, condition: .rain)
        close(rain.key, 0xC4D6F0)
        close(rain.sillTop, 0x62738F)
        let day = StageLight.at(elevation: 50, evening: 0, condition: .clear)
        close(day.key, 0xFFF4E4)
        XCTAssertGreaterThan(day.keyIntensity, rain.keyIntensity * 2)
        let night = StageLight.at(elevation: -30, evening: 0, condition: .clear)
        XCTAssertGreaterThan(night.glow, 0.3)
        XCTAssertEqual(day.glow, 0, accuracy: 0.01)
    }
}
