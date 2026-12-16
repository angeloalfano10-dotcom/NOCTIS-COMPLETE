import Foundation
import XCTest
@testable import NoctisCore

/// The app's protocol code against the real NOCTIS bridge (its phone side, `noctis_bridge.py --app-test`) over a local
/// stand-in for ntfy.sh. Skipped unless Tools/e2e/run.sh starts them and sets the two variables.
final class BridgeE2ETests: XCTestCase {
    func testWholeConversationWithTheRealBridge() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["NOCTIS_E2E_RELAY"], let code = env["NOCTIS_E2E_CODE"], let url = URL(string: base) else {
            throw XCTSkip("needs Tools/e2e/run.sh")
        }
        let relay = NtfyRelay(baseURL: url)

        // a wrong code gets no answer at all
        do {
            _ = try await Pairing.pair(code: code == "000000" ? "111111" : "000000", relay: relay, timeout: 2)
            XCTFail("a wrong code must not link")
        } catch let e as BridgeError { XCTAssertEqual(e, .noAnswerToCode) }

        // linking with the real code
        let link = try await Pairing.pair(code: code, relay: relay)
        XCTAssertEqual(link.board, "Test NOCTIS")
        XCTAssertTrue(Topics.isPlausibleChannel(link.channel))
        XCTAssertEqual(link.channel.count, 32)

        let bridge = SealedBridge(link: link, relay: relay)
        let who = Person(uid: "u", name: "Angelo Alfano", email: "angelo@example.com", verified: true, provider: .google)
        let hello = try await bridge.hello(who: who)
        XCTAssertEqual(hello.board, "Test NOCTIS")
        XCTAssertFalse(hello.assistant, "no board is connected in test mode")
        XCTAssertEqual(hello.calendar.available, false, "no calendar service in test mode")
        XCTAssertEqual(hello.settings?.length, .brief)
        XCTAssertFalse(hello.now.isEmpty)

        // settings: the bridge's own cleaning is what comes back
        let about = String(repeating: "é", count: 100) + String(repeating: "x", count: 450)          // 550 letters: the bridge keeps 500
        let sent = AiSettings(nickname: "  Gelo  ", personality: .calm, voice: .skye, length: .short, about: about)
        XCTAssertTrue(WireBudget.fits(ai: sent, contacts: []))
        let afterSettings = try await bridge.settings(sent)
        XCTAssertEqual(afterSettings.settings?.nickname, "Gelo")
        XCTAssertEqual(afterSettings.settings?.personality, .calm)
        XCTAssertEqual(afterSettings.settings?.voice, .skye)
        XCTAssertEqual(afterSettings.settings?.length, .short)
        XCTAssertEqual(afterSettings.settings?.about, String(about.prefix(500)), "the app cuts what the bridge would cut")

        // people: twelve with long names and addresses still go through, and come back as sent
        let people = (0..<12).map { Contact(name: String(repeating: "N", count: 18) + String(format: "%02d", $0),
                                            email: String(repeating: "e", count: 30) + String(format: "%02d", $0) + "@example.com") }
        XCTAssertTrue(WireBudget.fits(ai: AiSettings(nickname: "Gelo", about: String(about.prefix(500))), contacts: people))
        let afterContacts = try await bridge.contacts(people)
        XCTAssertEqual(afterContacts.contacts, people)

        // events: nothing, because there is no calendar here
        let events = try await bridge.events(days: 7)
        XCTAssertEqual(events, [])

        // connect: the bridge says why not, in its own words
        do {
            _ = try await bridge.connect(.calendar)
            XCTFail("no calendar service here")
        } catch let e as BridgeError {
            guard case .refused(let text) = e else { return XCTFail("\(e)") }
            XCTAssertTrue(text.contains("Google Calendar"), text)
            XCTAssertTrue(e.message.contains("isn’t set up"), e.message)
        }

        // a second hello still finds what was set
        let again = try await bridge.hello(who: nil)
        XCTAssertEqual(again.settings?.nickname, "Gelo")
        XCTAssertEqual(again.contacts.count, 12)

        // unlink: NOCTIS forgets the phone and then answers nothing at all
        try await bridge.unlink()
        let silent = SealedBridge(link: link, relay: relay)
        do {
            _ = try await silent.call("hello", timeout: 3)
            XCTFail("a forgotten phone gets no answer")
        } catch let e as BridgeError { XCTAssertEqual(e, .noAnswer) }
    }
}
