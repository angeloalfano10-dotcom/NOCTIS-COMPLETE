import XCTest
@testable import NOCTIS

final class SecretDemoTests: XCTestCase {
    func testSevenQuickTapsOpenTheDemo() {
        var combo = TapCombo()
        let start = Date(timeIntervalSince1970: 1_000)
        for i in 0..<6 { XCTAssertFalse(combo.tap(at: start.addingTimeInterval(Double(i) * 0.3)), "tap \(i + 1) is too early") }
        XCTAssertTrue(combo.tap(at: start.addingTimeInterval(1.8)), "the 7th quick tap completes it")
    }

    func testAPauseStartsTheCountAgain() {
        var combo = TapCombo()
        let start = Date(timeIntervalSince1970: 1_000)
        for i in 0..<5 { _ = combo.tap(at: start.addingTimeInterval(Double(i) * 0.3)) }
        XCTAssertFalse(combo.tap(at: start.addingTimeInterval(5)), "a long pause resets")
        for i in 1..<6 { XCTAssertFalse(combo.tap(at: start.addingTimeInterval(5 + Double(i) * 0.3))) }
        XCTAssertTrue(combo.tap(at: start.addingTimeInterval(7)))
    }

    func testItCountsAgainAfterOpening() {
        var combo = TapCombo(needed: 3)
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(combo.tap(at: start)); XCTAssertFalse(combo.tap(at: start.addingTimeInterval(0.2)))
        XCTAssertTrue(combo.tap(at: start.addingTimeInterval(0.4)))
        XCTAssertFalse(combo.tap(at: start.addingTimeInterval(0.6)))
    }
}
