import Foundation
import XCTest
@testable import NoctisCore

@MainActor
final class CalendarDisconnectTests: XCTestCase {
    /// The fake clock accepts the upload but the phone never receives its acknowledgement.
    /// The actual calendar-off packet must supersede that upload, even after a timeout.
    func testDisconnectClearsAnAcceptedUploadWithALostReply() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.calendar.list = [DeviceEvent(title: "Practice", start: Date().addingTimeInterval(3600), allDay: false)]
        let clock = h.noctis
        let base = h.relay.responder
        h.relay.responder = { topic, body in
            let result = base?(topic, body) ?? []
            return clock.ops.last == "agenda" && clock.agenda != nil ? [] : result
        }
        await h.model.connectAppleCalendar()
        await h.until("clock has data, phone has no reply") { h.noctis.agenda != nil }
        await h.model.disconnectAppleCalendar()
        await h.until("no pending agenda write") { !h.model.isRefreshing }
        XCTAssertNil(h.noctis.agenda)
        XCTAssertNil(h.model.appleEvents)
        XCTAssertFalse(h.store.current.appleCalendarWasSent)
        XCTAssertEqual(h.noctis.ops.filter { $0 == "agenda" }.count, 2)
        await h.model.refreshAndWait()
        XCTAssertEqual(h.noctis.ops.filter { $0 == "agenda" }.count, 2, "confirmed clear is not repeated")
    }

    func testDisconnectDuringCalendarReadDoesNotResurfaceEvents() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.calendar.list = [DeviceEvent(title: "Practice", start: Date().addingTimeInterval(3600), allDay: false)]
        // Permission has been granted, but the initial local calendar read is still outstanding.
        h.calendar.beforeReturningEvents = { [weak model = h.model] days in
            if days == 7 { await model?.disconnectAppleCalendar() }
        }
        let connected = await h.model.connectAppleCalendar()
        XCTAssertFalse(connected)
        XCTAssertFalse(h.model.appleCalendarOn)
        XCTAssertNil(h.model.appleEvents)
        XCTAssertEqual(h.model.toast, Say.appleCalendarOff)
        XCTAssertFalse(h.noctis.ops.contains("agenda"))
    }

    func testFailedDisconnectIsRetriedWithoutSendingTheEventsAgain() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.calendar.list = [DeviceEvent(title: "Practice", start: Date().addingTimeInterval(3600), allDay: false)]
        await h.model.connectAppleCalendar()
        await h.until("first upload acknowledged") { h.noctis.agenda != nil && !h.model.isRefreshing }
        h.relay.postFailure = .unreachable
        await h.model.disconnectAppleCalendar()
        XCTAssertFalse(h.model.appleCalendarOn)
        XCTAssertTrue(h.store.current.appleCalendarWasSent, "remember an unconfirmed clear")
        h.relay.postFailure = nil
        await h.model.refreshAndWait()
        XCTAssertNil(h.noctis.agenda)
        XCTAssertFalse(h.store.current.appleCalendarWasSent)
        XCTAssertEqual(h.noctis.ops.filter { $0 == "agenda" }.count, 2)
    }
}
