import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import NoctisCore

/// Answers URLSession requests from a script, a piece at a time, so the app's reading of ntfy's stream is tested
/// without a network: lines split between pieces, several lines in one piece, a stream that closes, errors.
final class ScriptedURLProtocol: URLProtocol {
    struct Script {
        var status = 200
        var chunks: [String] = []
        var delay = 0.005
        var holdOpen = false
        var failure: URLError?
        var body: String?
    }

    nonisolated(unsafe) private static var scripts: [Script] = []
    nonisolated(unsafe) private static var seen: [URLRequest] = []
    private static let lock = NSLock()

    static func reset(_ scripts: [Script]) {
        lock.withLock { Self.scripts = scripts; Self.seen = [] }
    }
    static var requests: [URLRequest] { lock.withLock { seen } }

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [ScriptedURLProtocol.self]
        return c
    }

    fileprivate let state = NSLock()
    nonisolated(unsafe) fileprivate var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let script: Script = Self.lock.withLock {
            Self.seen.append(request)
            return Self.scripts.isEmpty ? Script(holdOpen: true) : (Self.scripts.count > 1 ? Self.scripts.removeFirst() : Self.scripts[0])
        }
        if let failure = script.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: script.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body = script.body {
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let me = UnsafeBox(self)
        DispatchQueue.global().async {
            let this = me.value
            for chunk in script.chunks {
                Thread.sleep(forTimeInterval: script.delay)
                if this.state.withLock({ this.stopped }) { return }
                this.client?.urlProtocol(this, didLoad: Data(chunk.utf8))
            }
            if !script.holdOpen && !this.state.withLock({ this.stopped }) { this.client?.urlProtocolDidFinishLoading(this) }
        }
    }

    override func stopLoading() { state.withLock { stopped = true } }
}

func ntfyLine(id: String, time: Int, message: String) -> String {
    JSON.object(["id": .string(id), "time": .number(Double(time)), "event": "message", "topic": "t", "message": .string(message)]).text + "\n"
}

final class NtfyRelayTests: XCTestCase {
    func relay() -> NtfyRelay {
        NtfyRelay(baseURL: URL(string: "https://relay.example.test/")!, configuration: ScriptedURLProtocol.configuration(),
                  retryDelay: { _ in .milliseconds(5) })
    }

    // MARK: posting

    func testPostSendsPlainTextAndReturnsTheRelaysTime() async throws {
        ScriptedURLProtocol.reset([.init(body: #"{"id":"abc","time":1800000123,"event":"message","topic":"noctis-pair-x"}"#)])
        let t = try await relay().post(topic: "noctis-pair-x", body: #"{"op":"pair"}"#)
        XCTAssertEqual(t, 1_800_000_123, "the relay's time, not the phone's")
        let r = ScriptedURLProtocol.requests[0]
        XCTAssertEqual(r.url?.absoluteString, "https://relay.example.test/noctis-pair-x")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Firebase"), "no")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Cache"), "yes")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8")
    }

    func testPostFailures() async {
        for (script, expected) in [
            (ScriptedURLProtocol.Script(status: 429, body: #"{"code":42901,"error":"limit reached"}"#), RelayError.rateLimited),
            (.init(status: 500, body: "oops"), .status(500)),
            (.init(status: 403, body: "no"), .status(403)),
            (.init(body: #"{"id":"abc"}"#), .badReply),
            (.init(body: "not json"), .badReply),
            (.init(failure: URLError(.notConnectedToInternet)), .unreachable),
            (.init(failure: URLError(.timedOut)), .unreachable),
        ] {
            ScriptedURLProtocol.reset([script])
            do {
                _ = try await relay().post(topic: "t", body: "x")
                XCTFail("expected \(expected)")
            } catch let e as RelayError { XCTAssertEqual(e, expected) }
            catch { XCTFail("\(error)") }
        }
    }

    func testATopicWithOddCharactersCannotChangeThePath() async throws {
        ScriptedURLProtocol.reset([.init(body: #"{"time":5}"#)])
        _ = try await relay().post(topic: "a/b?c#d", body: "x")
        XCTAssertEqual(ScriptedURLProtocol.requests[0].url?.absoluteString, "https://relay.example.test/a%2Fb%3Fc%23d")
    }

    // MARK: reading

    func testReadsAMessageSplitAcrossPiecesAndSkipsOtherEvents() async throws {
        let open = #"{"id":"o","time":100,"event":"open","topic":"t"}"# + "\n"
        let keepalive = #"{"id":"k","time":101,"event":"keepalive","topic":"t"}"# + "\n"
        let first = ntfyLine(id: "m1", time: 102, message: #"{"re":"other"}"#)
        let second = ntfyLine(id: "m2", time: 103, message: #"{"re":"mine","value":7}"#)
        let all = open + keepalive + first + second
        // cut in the middle of the second message, and in the middle of a character
        let cut = all.index(all.endIndex, offsetBy: -30)
        ScriptedURLProtocol.reset([.init(chunks: [String(all[..<cut]), String(all[cut...])], holdOpen: true)])
        let hit: JSON? = try await relay().wait(topic: "noctis-app-c-dn", since: 100, timeout: 5) { m in m["re"].string == "mine" ? m : nil }
        XCTAssertEqual(hit?["value"].int, 7)
        let url = ScriptedURLProtocol.requests[0].url!
        XCTAssertEqual(url.path, "/noctis-app-c-dn/json")
        XCTAssertEqual(url.query, "since=99", "one second before the relay's time for the post")
        XCTAssertEqual(ScriptedURLProtocol.requests[0].value(forHTTPHeaderField: "X-Firebase"), "no")
    }

    func testSeveralLinesInOnePieceAndWindowsLineEndings() async throws {
        let body = ntfyLine(id: "a", time: 10, message: "{\"n\":1}").replacingOccurrences(of: "\n", with: "\r\n")
            + ntfyLine(id: "b", time: 10, message: "{\"n\":2}") + ntfyLine(id: "c", time: 10, message: "{\"n\":3}")
        ScriptedURLProtocol.reset([.init(chunks: [body], holdOpen: true)])
        let hit: Int? = try await relay().wait(topic: "t", since: 10, timeout: 5) { m in m["n"].int == 3 ? 3 : nil }
        XCTAssertEqual(hit, 3)
    }

    func testMessagesThatAreNotJSONAreSkipped() async throws {
        let body = "garbage\n" + ntfyLine(id: "a", time: 10, message: "plain words") + ntfyLine(id: "b", time: 10, message: "{\"ok\":true}")
        ScriptedURLProtocol.reset([.init(chunks: [body], holdOpen: true)])
        let hit: Bool? = try await relay().wait(topic: "t", since: 10, timeout: 5) { m in m["ok"].bool }
        XCTAssertEqual(hit, true)
    }

    func testAClosedStreamIsOpenedAgainFromTheLastTime() async throws {
        ScriptedURLProtocol.reset([
            .init(chunks: [ntfyLine(id: "a", time: 200, message: #"{"n":1}"#)]),                 // then the relay closes it
            .init(failure: URLError(.networkConnectionLost)),                                    // a dropped connection
            .init(chunks: [ntfyLine(id: "a", time: 200, message: #"{"n":1}"#), ntfyLine(id: "b", time: 201, message: #"{"n":2}"#)], holdOpen: true),
        ])
        let hit: Int? = try await relay().wait(topic: "t", since: 150, timeout: 10) { m in m["n"].int == 2 ? 2 : nil }
        XCTAssertEqual(hit, 2)
        let reqs = ScriptedURLProtocol.requests
        XCTAssertEqual(reqs.count, 3)
        XCTAssertEqual(reqs[0].url?.query, "since=149")
        XCTAssertEqual(reqs[1].url?.query, "since=199", "continues from the last message it saw")
        XCTAssertEqual(reqs[2].url?.query, "since=199")
    }

    func testAMessageSeenTwiceIsOnlyOfferedOnce() async throws {
        ScriptedURLProtocol.reset([.init(chunks: [ntfyLine(id: "a", time: 5, message: #"{"n":1}"#), ntfyLine(id: "a", time: 5, message: #"{"n":1}"#)], holdOpen: true)])
        let counter = Counter()
        let hit: Int? = try await relay().wait(topic: "t", since: 5, timeout: 0.4) { m in counter.bump(); return m["n"].int == 99 ? 99 : nil }
        XCTAssertNil(hit)
        XCTAssertEqual(counter.value, 1)
    }

    func testNothingMatchingEndsAtTheDeadlineWithNil() async throws {
        ScriptedURLProtocol.reset([.init(chunks: [ntfyLine(id: "a", time: 5, message: #"{"n":1}"#)], holdOpen: true)])
        let start = Date()
        let hit: JSON? = try await relay().wait(topic: "t", since: 5, timeout: 0.3) { _ in nil }
        XCTAssertNil(hit)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.25)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testTooManyRequestsStopsAtOnce() async {
        ScriptedURLProtocol.reset([.init(status: 429, body: #"{"code":42901}"#)])
        do {
            let _: JSON? = try await relay().wait(topic: "t", since: 5, timeout: 5) { $0 }
            XCTFail("should throw")
        } catch let e as RelayError { XCTAssertEqual(e, .rateLimited) }
        catch { XCTFail("\(error)") }
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 1, "no hammering")
    }

    func testARelayThatKeepsFailingEventuallyThrows() async {
        ScriptedURLProtocol.reset([.init(status: 502, body: "bad gateway")])
        do {
            let _: JSON? = try await relay().wait(topic: "t", since: 5, timeout: 20) { $0 }
            XCTFail("should throw")
        } catch let e as RelayError { XCTAssertEqual(e, .status(502)) }
        catch { XCTFail("\(error)") }
        XCTAssertEqual(ScriptedURLProtocol.requests.count, 4)
    }

    func testCancellingStopsReadingAtOnce() async throws {
        ScriptedURLProtocol.reset([.init(chunks: [], holdOpen: true)])
        let r = relay()
        let task = Task { () -> JSON? in try await r.wait(topic: "t", since: 5, timeout: 60) { $0 } }
        try await Task.sleep(for: .milliseconds(100))
        let start = Date()
        task.cancel()
        do { _ = try await task.value; XCTFail("should be cancelled") }
        catch is CancellationError {}
        catch { XCTFail("\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}

/// URLProtocol is explicitly not Sendable; the test hands it to its own timer thread by hand.
struct UnsafeBox<T>: @unchecked Sendable { let value: T; init(_ value: T) { self.value = value } }
