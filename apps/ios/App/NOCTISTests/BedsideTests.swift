import Foundation
import XCTest
@testable import NOCTIS

final class BedsideTests: XCTestCase {
    @MainActor
    func testBundledModelOpens() {
        XCTAssertTrue(BedsideModel.available, "The USDZ must load in the host app.")
    }

    func testBedtimePreservesElapsedTimeAcrossMidnightAndDST() throws {
        let formatter = ISO8601DateFormatter()
        let wake = try XCTUnwrap(formatter.date(from: "2026-03-29T06:45:00+03:00"))
        let evening = try XCTUnwrap(formatter.date(from: "2026-03-28T21:45:00+02:00"))
        XCTAssertEqual(bedtime(wake, goal: 480), evening)
        XCTAssertEqual(goalLabel(480), "8 h")
        XCTAssertEqual(goalLabel(510), "8 h 30 min")
        XCTAssertEqual(bedtime(wake, goal: 510), evening.addingTimeInterval(-1800))
    }
}
