import Foundation
import XCTest
@testable import NoctisCore

final class PairingTests: XCTestCase {
    func testNormalizesWhatTheOwnerTypes() {
        XCTAssertEqual(Pairing.normalize("481293"), "481293")
        XCTAssertEqual(Pairing.normalize(" 481 293 "), "481293")
        XCTAssertEqual(Pairing.normalize("481-293"), "481293")
        XCTAssertNil(Pairing.normalize("48129"))
        XCTAssertNil(Pairing.normalize("4812934"))
        XCTAssertNil(Pairing.normalize("48129a"))
        XCTAssertNil(Pairing.normalize(""))
        XCTAssertNil(Pairing.normalize("四81293"))
    }

    func testLinksWithTheRightCode() async throws {
        let (relay, noctis) = FakeRelay.withNoctis()
        noctis.board = "Bedroom NOCTIS"
        let link = try await Pairing.pair(code: "481 293", relay: relay)
        XCTAssertEqual(link.board, "Bedroom NOCTIS")
        XCTAssertEqual(link.key.count, 32)
        XCTAssertTrue(Topics.isPlausibleChannel(link.channel))
        XCTAssertEqual(noctis.channels, [link.channel])
        XCTAssertEqual(noctis.links[link.channel], link.key, "both sides ended up with the same key")
        // the app's message carries its public key and a nonce, and nothing secret
        let sent = JSON.parse(relay.postsTo(Topics.pair(code: "481293"))[0])!
        XCTAssertEqual(sent["op"].stringValue, "pair")
        XCTAssertEqual(sent["nonce"].stringValue.count, 32)
        XCTAssertFalse(relay.posts[0].body.contains(link.channel))
    }

    func testBoardNameDefaultsToNoctis() async throws {
        let (relay, noctis) = FakeRelay.withNoctis()
        noctis.board = ""
        let link = try await Pairing.pair(code: noctis.code, relay: relay)
        XCTAssertEqual(link.board, "NOCTIS")
    }

    func testAWrongCodeGetsNoAnswerAndSaysSo() async {
        let (relay, _) = FakeRelay.withNoctis()
        do {
            _ = try await Pairing.pair(code: "000000", relay: relay)
            XCTFail("should not link")
        } catch let e as BridgeError {
            XCTAssertEqual(e, .noAnswerToCode)
            // the words have to cover both possibilities: a wrong or old code, and NOCTIS not reachable
            XCTAssertTrue(e.message.contains("code"))
            XCTAssertTrue(e.message.contains("10 minutes"))
            XCTAssertTrue(e.message.contains("online"))
        } catch { XCTFail("\(error)") }
    }

    func testSilentNoctisIsTheSameAsAWrongCode() async {
        let (relay, noctis) = FakeRelay.withNoctis()
        noctis.online = false
        await XCTAssertThrowsBridge(.noAnswerToCode) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
    }

    func testNotSixDigitsNeverReachesTheRelay() async {
        let (relay, _) = FakeRelay.withNoctis()
        await XCTAssertThrowsBridge(.invalidCode) { _ = try await Pairing.pair(code: "12", relay: relay) }
        XCTAssertEqual(relay.postCount, 0)
    }

    func testOfflineAndRateLimit() async {
        let (relay, noctis) = FakeRelay.withNoctis()
        relay.postFailure = .unreachable
        await XCTAssertThrowsBridge(.offline) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
        relay.postFailure = .rateLimited
        await XCTAssertThrowsBridge(.rateLimited) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
        relay.postFailure = nil
        relay.waitFailure = .rateLimited
        await XCTAssertThrowsBridge(.rateLimited) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
    }

    func testAnAnswerForAnotherNonceIsIgnored() async {
        let relay = FakeRelay()                 // nobody answers; someone else's answer sits on the topic
        relay.inject(topic: Topics.pair(code: "481293"), body: #"{"re":"pair","nonce":"someone-else","ok":true,"pub":"AA==","box":"AA=="}"#)
        await XCTAssertThrowsBridge(.noAnswerToCode) { _ = try await Pairing.pair(code: "481293", relay: relay) }
    }

    func testAnAnswerThatDoesNotOpenIsRefused() async {
        let (relay, noctis) = FakeRelay.withNoctis()
        // a responder that answers with a box sealed under some other key
        relay.responder = { topic, body in
            let m = JSON.parse(body)!
            guard m["op"].string == "pair" else { return [] }
            let other = AppKeyPair()
            let reply: JSON = ["re": "pair", "nonce": m["nonce"], "ok": true, "pub": .string(other.publicDERBase64),
                               "box": .string(try! Seal.seal(key: Data(count: 32), plain: "{}", aad: "pair:" + m["nonce"].stringValue))]
            return [(topic, reply.text)]
        }
        await XCTAssertThrowsBridge(.linkNotChecked) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
    }

    func testAChannelThatCouldChangeATopicIsRefused() async {
        let (relay, noctis) = FakeRelay.withNoctis()
        noctis.channelOverride = "../../other"
        await XCTAssertThrowsBridge(.linkNotChecked) { _ = try await Pairing.pair(code: noctis.code, relay: relay) }
    }

    func testARefusalFromNoctisShowsItsWords() async {
        let relay = FakeRelay()
        relay.responder = { topic, body in
            let m = JSON.parse(body)!
            return [(topic, JSON.object(["re": "pair", "nonce": m["nonce"], "ok": false, "error": "Not now."]).text)]
        }
        await XCTAssertThrowsBridge(.refused("Not now.")) { _ = try await Pairing.pair(code: "481293", relay: relay) }
    }

    func testCancellingStopsTheWait() async {
        let relay = FakeRelay()
        relay.timeoutScale = 1
        let task = Task { try await Pairing.pair(code: "481293", relay: relay, timeout: 30) }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do { _ = try await task.value; XCTFail("should not link") }
        catch is CancellationError {}
        catch { XCTFail("\(error)") }
    }
}

final class BridgeTests: XCTestCase {
    func testHelloAsksAndReadsTheState() async throws {
        let (bridge, relay, noctis, link) = try await linkedPair()
        noctis.settings = AiSettings(nickname: "Angelo", personality: .calm, voice: .skye, length: .short, about: "I run.")
        noctis.contacts = [Contact(name: "Mum", email: "mum@example.com")]
        noctis.calendar = Conn(available: true, linked: true, account: "angelo@example.com")
        noctis.notes = [Note(to: "Mum", subject: "Dinner", at: "2026-12-11 18:02")]
        let who = Person(uid: "u1", name: "Angelo Alfano", email: "angelo@example.com", verified: true, provider: .google)
        let state = try await bridge.hello(who: who)
        XCTAssertEqual(state.board, "NOCTIS")
        XCTAssertTrue(state.assistant)
        XCTAssertEqual(state.settings, noctis.settings)
        XCTAssertEqual(state.contacts, noctis.contacts)
        XCTAssertEqual(state.calendar, Conn(available: true, linked: true, account: "angelo@example.com"))
        XCTAssertEqual(state.gmail.linked, false)
        XCTAssertEqual(state.notes.first?.subject, "Dinner")
        XCTAssertTrue(state.voiceConsole)
        XCTAssertEqual(noctis.ops, ["hello"])
        XCTAssertEqual(noctis.lastWho?["email"].stringValue, "angelo@example.com")
        // what went over the relay is sealed: no word of the request can be read from it
        let up = relay.postsTo(Topics.up(channel: link.channel))[0]
        XCTAssertFalse(up.contains("hello"))
        XCTAssertFalse(up.contains("angelo"))
        XCTAssertTrue(up.hasPrefix(#"{"box":""#))
        XCTAssertTrue(up.hasSuffix(#""v":1}"#))
    }

    func testTheRequestOpensWithTheUpTopicAsAssociatedData() async throws {
        let (bridge, relay, _, link) = try await linkedPair()
        _ = try await bridge.hello(who: nil)
        let up = Topics.up(channel: link.channel)
        let m = JSON.parse(relay.postsTo(up)[0])!
        let text = Seal.open(key: link.key, box: m["box"].stringValue, aad: up)
        XCTAssertNotNil(text)
        let req = JSON.parse(text!)!
        XCTAssertEqual(req["op"].stringValue, "hello")
        XCTAssertEqual(req["id"].stringValue.count, 32)
        XCTAssertEqual(req["args"], [:])
        XCTAssertTrue(req["who"].isNull, "no who when nobody is signed in")
        XCTAssertNil(Seal.open(key: link.key, box: m["box"].stringValue, aad: Topics.down(channel: link.channel)))
    }

    func testRepliesForOtherRequestsAreIgnored() async throws {
        let (bridge, relay, noctis, link) = try await linkedPair()
        noctis.board = "Right one"
        let dn = Topics.down(channel: link.channel)
        // an old reply and a reply meant for another request are already waiting on the topic
        for id in ["old-request", "another-request"] {
            let stale = try Seal.seal(key: link.key, plain: JSON.object(["re": .string(id), "ok": true, "state": ["board": "Wrong"]]).text, aad: dn)
            relay.inject(topic: dn, body: JSON.object(["v": 1, "box": .string(stale)]).text)
        }
        // and one sealed with the wrong topic
        let wrongAAD = try Seal.seal(key: link.key, plain: "{}", aad: "something-else")
        relay.inject(topic: dn, body: JSON.object(["v": 1, "box": .string(wrongAAD)]).text)
        relay.inject(topic: dn, body: "not json")
        let state = try await bridge.hello(who: nil)
        XCTAssertEqual(state.board, "Right one")
    }

    func testSettingsAreSentAndTheBridgesVersionComesBack() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        let long = String(repeating: "a", count: 700)
        let s = AiSettings(nickname: "  Angelo  ", personality: .professional, voice: .alvin, length: .detail, about: long)
        let state = try await bridge.settings(s)
        XCTAssertEqual(noctis.lastArgs["nickname"]?.stringValue, "Angelo")
        XCTAssertEqual(noctis.lastArgs["personality"]?.stringValue, "Professional")
        XCTAssertEqual(noctis.lastArgs["voice"]?.stringValue, "Alvin")
        XCTAssertEqual(noctis.lastArgs["length"]?.stringValue, "detail")
        XCTAssertEqual(noctis.lastArgs["about"]?.stringValue.count, 500)
        XCTAssertEqual(state.settings?.nickname, "Angelo")
        XCTAssertEqual(state.settings?.voice, .alvin)
    }

    func testContactsAreCleanedBeforeTheySend() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        var list = (1...15).map { Contact(name: "Person \($0)", email: "p\($0)@example.com") }
        list.insert(Contact(name: "person 1", email: "again@example.com"), at: 3)   // same name, different case
        list.insert(Contact(name: "No email", email: "nope"), at: 0)
        let state = try await bridge.contacts(list)
        XCTAssertEqual(state.contacts.count, 12)
        XCTAssertEqual(noctis.lastArgs["list"]?.arrayValue.count, 12)
        XCTAssertEqual(state.contacts.first?.name, "Person 1")
        XCTAssertFalse(state.contacts.contains { $0.email == "again@example.com" })
    }

    func testTwelveLongPeopleStillFitInOneMessage() async throws {
        let (bridge, relay, noctis, link) = try await linkedPair()
        let list = (0..<12).map { Contact(name: String(repeating: "N", count: 28) + String(format: "%02d", $0),
                                          email: String(repeating: "e", count: 40) + String($0) + "@example.com") }
        XCTAssertTrue(WireBudget.fits(ai: AiSettings(nickname: "Angelo", about: String(repeating: "a", count: 500)), contacts: list))
        let state = try await bridge.contacts(list)
        XCTAssertEqual(state.contacts.count, 12)
        XCTAssertEqual(noctis.contacts.count, 12)
        XCTAssertLessThan(relay.postsTo(Topics.up(channel: link.channel)).last!.utf8.count, 4096)
    }

    func testAMessageTooBigForTheRelayIsRefusedBeforeSending() async throws {
        let (bridge, relay, _, _) = try await linkedPair()
        let before = relay.postCount
        let huge = AiSettings(nickname: "x", about: String(repeating: "😀", count: 500))      // 2000 bytes: fits
        _ = try await bridge.settings(huge)
        do {
            _ = try await bridge.call("settings", args: ["about": .string(String(repeating: "x", count: 4000))])
            XCTFail("should be too large")
        } catch let e as BridgeError { XCTAssertEqual(e, .tooLarge) }
        XCTAssertEqual(relay.postCount, before + 1, "only the one that fits was sent")
    }

    func testErrorsFromNoctisBecomeRefusals() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        noctis.errorForNext = "This NOCTIS isn't on its server any more."
        do {
            _ = try await bridge.hello(who: nil)
            XCTFail("should fail")
        } catch let e as BridgeError {
            XCTAssertEqual(e, .refused("This NOCTIS isn't on its server any more."))
            XCTAssertEqual(e.message, "This NOCTIS isn’t on its server any more.", "straight quotes become the app's quotes")
            XCTAssertFalse(e.isTemporary)
        }
        noctis.errorForNext = "unlinked"
        await XCTAssertThrowsBridge(.forgotten) { _ = try await bridge.hello(who: nil) }
        noctis.errorForNext = ""
        do { _ = try await bridge.hello(who: nil) } catch let e as BridgeError { XCTAssertEqual(e.message, "That didn’t work.") }
    }

    func testNoAnswerIsNotAnError_ItIsNoAnswer() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        noctis.online = false
        await XCTAssertThrowsBridge(.noAnswer) { _ = try await bridge.hello(who: nil) }
        XCTAssertTrue(BridgeError.noAnswer.isTemporary)
    }

    func testRelayProblemsBecomeOffline() async throws {
        let (bridge, relay, _, _) = try await linkedPair()
        relay.postFailure = .unreachable
        await XCTAssertThrowsBridge(.offline) { _ = try await bridge.hello(who: nil) }
        relay.postFailure = .status(500)
        await XCTAssertThrowsBridge(.offline) { _ = try await bridge.hello(who: nil) }
        relay.postFailure = .rateLimited
        await XCTAssertThrowsBridge(.rateLimited) { _ = try await bridge.hello(who: nil) }
    }

    func testConnectGivesALinkOrSaysConnected() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        let r = try await bridge.connect(.calendar)
        XCTAssertEqual(r, .link(URL(string: "https://connect.example.test/abc")!))
        XCTAssertEqual(noctis.lastArgs["toolkit"]?.stringValue, "googlecalendar")
        noctis.connectURL = nil
        noctis.gmail = Conn(available: true, linked: true, account: "")
        if case .connected(let state) = try await bridge.connect(.gmail) { XCTAssertTrue(state.gmail.linked) }
        else { XCTFail("expected connected") }
        noctis.connectURL = "http://not-https.example.test/"
        await XCTAssertThrowsBridge(.refused("No sign-in link came back.")) { _ = try await bridge.connect(.gmail) }
    }

    func testDisconnectEventsAndUnlink() async throws {
        let (bridge, _, noctis, link) = try await linkedPair()
        noctis.calendar = Conn(available: true, linked: true, account: "a@b.c")
        noctis.events = [CalendarEvent(title: "Dentist", start: "2026-12-14 09:30", allDay: false),
                         CalendarEvent(title: "Cyprus Trade Fair", start: "2026-12-15 00:00", allDay: true)]
        let events = try await bridge.events(days: 7)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].time, "09:30")
        XCTAssertEqual(events[0].date, "2026-12-14")
        XCTAssertEqual(events[1].time, "All day")
        XCTAssertEqual(noctis.lastArgs["days"]?.int, 7)
        let after = try await bridge.disconnect(.calendar)
        XCTAssertFalse(after.calendar.linked)
        let none = try await bridge.events(days: 7)
        XCTAssertEqual(none, [])
        try await bridge.unlink()
        XCTAssertEqual(noctis.channels, [])
        XCTAssertEqual(noctis.ops.last, "unlink")
        // a bridge that forgot the phone answers nothing
        let again = SealedBridge(link: link, relay: bridge.relay)
        await XCTAssertThrowsBridge(.noAnswer) { _ = try await again.hello(who: nil) }
    }

    func testCancellingARequestStopsIt() async throws {
        let (bridge, relay, noctis, _) = try await linkedPair()
        noctis.online = false
        relay.timeoutScale = 1
        let task = Task { try await bridge.hello(who: nil) }
        try await Task.sleep(for: .milliseconds(60))
        task.cancel()
        do { _ = try await task.value; XCTFail("should not answer") }
        catch is CancellationError {}
        catch { XCTFail("\(error)") }
    }
}

/// Asserts that the body throws exactly this BridgeError.
func XCTAssertThrowsBridge(_ expected: BridgeError, file: StaticString = #filePath, line: UInt = #line,
                           _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("expected \(expected), nothing was thrown", file: file, line: line)
    } catch let e as BridgeError {
        XCTAssertEqual(e, expected, file: file, line: line)
    } catch {
        XCTFail("expected \(expected), got \(error)", file: file, line: line)
    }
}
