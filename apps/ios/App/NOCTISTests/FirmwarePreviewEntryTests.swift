import Foundation
import XCTest
import NoctisCore
@testable import NOCTIS

@MainActor
final class FirmwarePreviewEntryTests: XCTestCase {
    func testDevicePreviewEntryRunsRealAppCommandsAndSampleBridge() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_100)
        var d = LocalData()
        d.onboarded = true
        d.sharingAllowedAt = now
        let app = AppModel(account: SampleAccount(person: Sample.person), store: SampleStore(d),
                           secrets: SampleSecrets(link: Sample.link(now: now)), weather: SampleWeather(),
                           bridges: SampleBridges(mode: .online(connected: true), now: now),
                           deviceCalendar: SampleDeviceCalendar(now: now), refreshInterval: 0)
        app.start()
        let until = ContinuousClock.now.advanced(by: .seconds(3))
        while app.firmware == nil && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(app.firmware?.latest, "1.1.0")
        XCTAssertEqual(app.firmware?.canInstall, true)
        let chosen = try XCTUnwrap(app.firmware?.latest)
        let requested = await app.installUpdate(version: chosen)
        XCTAssertTrue(requested)
        XCTAssertEqual(app.firmware?.phase, .queued)
        XCTAssertEqual(app.firmware?.cancellableVersion, chosen)
        XCTAssertFalse(app.firmware?.confirmedInstall == true)
        let cancelled = await app.cancelUpdate(version: chosen)
        XCTAssertTrue(cancelled)
        XCTAssertEqual(app.firmware?.phase, .available)
        XCTAssertNil(app.firmware?.cancellableVersion)
    }
}
