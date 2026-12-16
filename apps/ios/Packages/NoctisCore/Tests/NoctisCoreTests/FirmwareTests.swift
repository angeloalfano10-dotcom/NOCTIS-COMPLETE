import Foundation
import XCTest
@testable import NoctisCore

final class FirmwareTests: XCTestCase {
    func testReadsEverythingNoctisSays() {
        let j = JSON.parse(#"{"v":"1.0.0","state":"available","auto":false,"checked":1800000000,"latest":"1.1.0","notes":"Smoother sunrise.","why":"an alarm rings within 90 minutes","cable":false,"pct":40,"last":"Updated to 1.0.0"}"#)!
        let fw = Firmware(json: j)
        XCTAssertEqual(fw?.version, "1.0.0")
        XCTAssertEqual(fw?.phase, .available)
        XCTAssertEqual(fw?.automatic, false)
        XCTAssertEqual(fw?.latest, "1.1.0")
        XCTAssertEqual(fw?.blockedBecause, "an alarm rings within 90 minutes")
        XCTAssertEqual(fw?.percent, 40)
        XCTAssertEqual(fw?.checked, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(fw?.updateReady, true)
    }

    func testAnOldNoctisHasNoFirmwareBlock() {
        XCTAssertNil(RemoteState(json: ["board": "NOCTIS"]).firmware, "the app then offers no update")
        XCTAssertNil(Firmware(json: ["v": ""]))
        XCTAssertNil(Firmware(json: ["state": "idle"]))
    }

    func testUnknownStatesAndMissingCapabilitiesFailClosed() {
        let unknown = Firmware(json: ["v": "1.0.0", "state": "something-new", "latest": "1.1.0"])
        XCTAssertEqual(unknown?.phase, .unknown)
        XCTAssertEqual(unknown?.automatic, false)
        XCTAssertEqual(unknown?.canInstall, false)
        XCTAssertNil(unknown?.cancellableVersion)
        XCTAssertNil(Firmware(json: ["v": "1.0.0", "pct": 101])?.percent)
        XCTAssertNil(Firmware(json: ["v": "1.0.0", "pct": -1])?.percent)
        XCTAssertNil(Firmware(json: ["v": "1.0.0", "state": "queued", "queued": "1.1.0"])?.cancellableVersion)
    }

    func testWireFieldsDistinguishQueueTrialVerificationAndRollback() {
        let queued = Firmware(json: ["v": "1.0.0", "state": "queued", "queued": "1.1.0", "can_queue": true,
                                     "why": "tracking a night"])
        XCTAssertEqual(queued?.cancellableVersion, "1.1.0")
        XCTAssertTrue(queued?.statusText.contains("tracking a night") == true)
        let trial = Firmware(json: ["v": "1.1.0", "state": "trial", "verified": "1.1.0", "last": "Installed"])
        XCTAssertFalse(trial?.confirmedInstall == true, "trial comes before any success text")
        XCTAssertTrue(trial?.statusText.contains("Checking") == true)
        XCTAssertNil(trial?.cancellableVersion)
        let confirmed = Firmware(json: ["v": "1.1.0", "state": "idle", "verified": "1.1.0"])
        XCTAssertTrue(confirmed?.confirmedInstall == true)
        let rollback = Firmware(json: ["v": "1.0.0", "state": "idle", "verified": "1.0.0", "rolled_back": "1.1.0"])
        XCTAssertEqual(rollback?.confirmedRollback, "1.1.0")
        XCTAssertFalse(rollback?.confirmedInstall == true)
        XCTAssertTrue(rollback?.statusText.contains("back on 1.0.0") == true)
    }

    func testTheStateCarriesIt() {
        let state = RemoteState(json: ["board": "NOCTIS", "fw": ["v": "2.0.0", "state": "idle"]])
        XCTAssertEqual(state.firmware?.version, "2.0.0")
        XCTAssertEqual(state.firmware?.updateReady, false)
    }

    // MARK: Over the sealed channel

    func testCheckInstallAndAutomaticReachNoctis() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        noctis.fw = ["v": "1.0.0", "state": "idle", "auto": true]
        noctis.announces = "1.1.0"
        let found = try await bridge.firmwareCheck()
        XCTAssertEqual(found.firmware?.latest, "1.1.0")
        XCTAssertEqual(found.firmware?.updateReady, true)

        let off = try await bridge.firmwareAutomatic(false)
        XCTAssertEqual(off.firmware?.automatic, false)
        XCTAssertEqual(noctis.lastArgs["on"], .bool(false))

        let done = try await bridge.firmwareInstall(version: "1.1.0")
        XCTAssertEqual(noctis.installs, ["1.1.0"])
        XCTAssertEqual(done.firmware?.version, "1.1.0")
        XCTAssertEqual(noctis.ops, ["fwcheck", "fwauto", "fwinstall"])
    }

    func testNoctisSaysWhyNotNowInItsOwnWords() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        noctis.fw = ["v": "1.0.0", "state": "available", "latest": "1.1.0"]
        noctis.installRefusal = "Not now: an alarm rings within 90 minutes."
        do {
            _ = try await bridge.firmwareInstall(version: "1.1.0")
            XCTFail("should have been refused")
        } catch let e as BridgeError {
            XCTAssertEqual(e.message, "Not now: an alarm rings within 90 minutes.")
        }
        XCTAssertEqual(noctis.installs, [])
    }
}

@MainActor
final class FirmwareModelTests: XCTestCase {
    private func linked(_ configure: (FakeNoctis) -> Void = { _ in }) async throws -> Harness {
        let h = try await Harness(linked: true)
        h.noctis.settings.nickname = "Angelo"
        h.noctis.fw = ["v": "1.0.0", "state": "idle", "auto": true]
        configure(h.noctis)
        h.model.firmwareWatchInterval = .milliseconds(5)
        h.model.firmwareQueueInterval = .milliseconds(5)
        await h.start()
        return h
    }

    func testTheModelShowsTheVersionAndNothingElseWhenUpToDate() async throws {
        let h = try await linked()
        XCTAssertEqual(h.model.firmware?.version, "1.0.0")
        XCTAssertEqual(h.model.firmware?.updateReady, false)
    }

    func testAnOldNoctisIsLeftAlone() async throws {
        let h = try await linked { $0.fw = nil }
        XCTAssertNil(h.model.firmware)
        await h.model.checkForUpdate()
        XCTAssertFalse(h.noctis.ops.contains("fwcheck"), "an old NOCTIS doesn't know the request")
    }

    func testCheckingFindsTheUpdate() async throws {
        let h = try await linked { $0.announces = "1.1.0" }
        await h.model.checkForUpdate()
        XCTAssertEqual(h.model.firmware?.latest, "1.1.0")
        XCTAssertEqual(h.model.firmware?.updateReady, true)
        XCTAssertFalse(h.model.isUpdating)
    }

    func testCheckingWithNothingNewSaysSo() async throws {
        let h = try await linked()
        await h.model.checkForUpdate()
        XCTAssertEqual(h.model.firmware?.statusText, "No newer update offered.")
    }

    func testInstallDoesNotMistakeRebootOrOptimisticTextForSuccess() async throws {
        let h = try await linked { $0.announces = "1.1.0" }
        await h.model.checkForUpdate()
        let ok = await h.model.installUpdate(version: "1.1.0")
        XCTAssertTrue(ok)
        XCTAssertEqual(h.noctis.installs, ["1.1.0"])
        XCTAssertEqual(h.model.firmware?.version, "1.1.0")
        XCTAssertEqual(h.model.firmware?.phase, .trial)
        XCTAssertFalse(h.model.firmware?.confirmedInstall == true)
        XCTAssertNil(h.model.updateNote)
        h.noctis.fw?["state"] = "idle"
        h.noctis.fw?["verified"] = "1.1.0"
        await h.model.refreshSoftwareStatus()
        XCTAssertTrue(h.model.firmware?.confirmedInstall == true)
    }

    func testQueueAcknowledgementAndCancelArePinnedToTheVersionShown() async throws {
        let h = try await linked {
            $0.announces = "1.1.0"
            $0.fw?["can_queue"] = true
            $0.fw?["why"] = "an alarm is coming up"
        }
        await h.model.checkForUpdate()
        XCTAssertTrue(h.model.firmware?.canInstall == true)
        let stale = await h.model.installUpdate(version: "1.0.5")
        XCTAssertFalse(stale)
        XCTAssertEqual(h.noctis.installs, [])
        let queued = await h.model.installUpdate(version: "1.1.0")
        XCTAssertTrue(queued)
        XCTAssertEqual(h.model.firmware?.cancellableVersion, "1.1.0")
        XCTAssertFalse(h.model.isUpdating, "A queue does not lock the app")
        await h.model.refreshSoftwareStatus()
        XCTAssertEqual(h.model.firmware?.cancellableVersion, "1.1.0", "Waiting is reported by the clock, not a local spinner")
        let cancelStale = await h.model.cancelUpdate(version: "1.0.5")
        XCTAssertFalse(cancelStale)
        XCTAssertTrue(h.noctis.firmwareCancels.isEmpty)
        let cancelled = await h.model.cancelUpdate(version: "1.1.0")
        XCTAssertTrue(cancelled)
        XCTAssertEqual(h.noctis.firmwareCancels, ["1.1.0"])
        XCTAssertEqual(h.model.firmware?.phase, .available)
    }

    func testOfflineCachedReplyIsNotAnInstallAcknowledgement() async throws {
        let h = try await linked { $0.announces = "1.1.0"; $0.offlineInstallReply = true }
        await h.model.checkForUpdate()
        let ok = await h.model.installUpdate(version: "1.1.0")
        XCTAssertFalse(ok)
        XCTAssertTrue(h.model.firmwareStatusStale)
        XCTAssertFalse(h.model.canReachFirmware)
        XCTAssertTrue(h.model.updateNote?.contains("hasn’t confirmed") == true)
        let duplicate = await h.model.installUpdate(version: "1.1.0")
        XCTAssertFalse(duplicate)
        XCTAssertEqual(h.noctis.installs, ["1.1.0"], "Don’t automatically resend an unconfirmed install")
        await h.model.refreshSoftwareStatus()
        XCTAssertTrue(h.model.canReachFirmware)
    }

    func testRollbackAfterRebootComesFromTheClock() async throws {
        let h = try await linked { $0.announces = "1.1.0" }
        await h.model.checkForUpdate()
        _ = await h.model.installUpdate(version: "1.1.0")
        h.noctis.fw = ["v": "1.0.0", "state": "idle", "verified": "1.0.0", "rolled_back": "1.1.0"]
        await h.model.followSoftware()
        XCTAssertEqual(h.model.firmware?.confirmedRollback, "1.1.0")
        XCTAssertFalse(h.model.firmware?.confirmedInstall == true)
        XCTAssertFalse(h.model.isUpdating)
    }

    func testOlderClockWaitsRatherThanPretendingItCanQueue() async throws {
        let h = try await linked { $0.announces = "1.1.0"; $0.fw?["why"] = "tracking a night" }
        await h.model.checkForUpdate()
        XCTAssertTrue(h.model.firmware?.updateReady == true)
        XCTAssertFalse(h.model.firmware?.canInstall == true)
        let queued = await h.model.installUpdate(version: "1.1.0")
        XCTAssertFalse(queued)
        XCTAssertFalse(h.noctis.ops.contains("fwinstall"))
    }

    func testARefusedInstallShowsNoctisWordsAndChangesNothing() async throws {
        let h = try await linked { $0.announces = "1.1.0"; $0.installRefusal = "Not now: NOCTIS is tracking tonight’s sleep." }
        await h.model.checkForUpdate()
        let ok = await h.model.installUpdate(version: "1.1.0")
        XCTAssertFalse(ok)
        XCTAssertEqual(h.model.updateNote, "Not now: NOCTIS is tracking tonight’s sleep.")
        XCTAssertEqual(h.model.firmware?.version, "1.0.0")
    }

    func testAutomaticCanBeSwitchedOff() async throws {
        let h = try await linked()
        await h.model.setAutomaticUpdates(false)
        XCTAssertEqual(h.model.firmware?.automatic, false)
    }

    func testThereIsNothingToInstallBeforeAnUpdateIsFound() async throws {
        let h = try await linked()
        let ok = await h.model.installUpdate(version: "1.1.0")
        XCTAssertFalse(ok)
        XCTAssertFalse(h.noctis.ops.contains("fwinstall"))
    }
}
