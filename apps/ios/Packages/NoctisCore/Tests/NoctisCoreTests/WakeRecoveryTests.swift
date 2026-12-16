import Foundation
import XCTest
@testable import NoctisCore

final class WakeRecoveryTests: XCTestCase {
    @MainActor
    func testARecoveredNightWithoutALinkShowsAnErrorAndKeepsItsReceiptPending() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = MemorySleepStore()
        let book = SleepBook(store: store)
        book.keepInProgress(SleepNight(start: now, end: now, epochs: []))
        let session = SleepSession(book: book, noctis: nil, now: { now })
        XCTAssertTrue(session.isTracking)
        session.wakeUp()
        XCTAssertNotNil(session.syncError)
        XCTAssertFalse(session.syncing)
        XCTAssertTrue(session.isTracking)
        XCTAssertNil(session.finished)
        XCTAssertEqual(store.loadCurrent()?.start, now)
    }

    func testMissingSlotsDoNotMakeAShortNightUsable() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let bytes = Data([UInt8](repeating: 0xFF, count: 60) + [UInt8](repeating: 0x21, count: 19))
        let raw = JSON.object(["start": .number(start.timeIntervalSince1970), "data": .string(bytes.base64EncodedString())])
        let night = try SleepSession.decodeNight(raw, id: UUID(), start: start)
        XCTAssertEqual(night.observedDuration, 570)
        XCTAssertEqual(night.missingDuration, 1800)
        XCTAssertEqual(night.observedQuietTime, 0)
    }
}
