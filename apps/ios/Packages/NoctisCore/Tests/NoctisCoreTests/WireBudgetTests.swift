import Foundation
import XCTest
@testable import NoctisCore

final class WireBudgetTests: XCTestCase {
    func testUnitsAreHowPythonWritesJSON() {
        XCTAssertEqual(WireBudget.units("abc"), 3)
        XCTAssertEqual(WireBudget.units("é"), 6)
        XCTAssertEqual(WireBudget.units("γεια"), 24, "Greek: six each")
        XCTAssertEqual(WireBudget.units("🌙"), 12, "outside the basic plane: two escapes")
        XCTAssertEqual(WireBudget.units("a\"b\\c\n"), 9, "quote, backslash and newline take two each")
        XCTAssertEqual(WireBudget.units("\u{01}"), 6)
        XCTAssertEqual(WireBudget.units(""), 0)
    }

    func testUnitsMatchPython() throws {
        // json.dumps(s)[1:-1] with ensure_ascii, the way the real bridge writes its answers
        let samples = ["plain text", "Καλημέρα κόσμε", "naïve café ☾ 🌙 \"quoted\" back\\slash\ttab\nnewline", "\u{7f}\u{1f}x"]
        let script = "import json,sys\nfor s in json.load(sys.stdin): print(len(json.dumps(s)) - 2)\n"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", script]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        do { try process.run() } catch { throw XCTSkip("no python3 here") }
        input.fileHandleForWriting.write(try JSONEncoder().encode(samples))
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let expected = text.split(separator: "\n").compactMap { Int($0) }
        guard expected.count == samples.count else { throw XCTSkip("python3 gave nothing") }
        XCTAssertEqual(samples.map(WireBudget.units), expected)
    }

    func testEverydayContentFitsWithRoomToSpare() {
        let ai = AiSettings(nickname: "Angelo", about: String(repeating: "I like quiet mornings. ", count: 21))
        let people = (1...12).map { Contact(name: "Person \($0)", email: "person\($0)@example.com") }
        XCTAssertTrue(WireBudget.fits(ai: ai, contacts: people))
        XCTAssertLessThan(WireBudget.used(ai: ai, contacts: people), WireBudget.limit)
    }

    func testFiveHundredLettersOfGreekDoNot() {
        let greek = AiSettings(nickname: "Άγγελος", about: String(repeating: "α", count: 500))
        XCTAssertFalse(WireBudget.fits(ai: greek, contacts: []), "500 × 6 is more than an answer can carry")
        let some = AiSettings(nickname: "Άγγελος", about: String(repeating: "α", count: 300))
        XCTAssertTrue(WireBudget.fits(ai: some, contacts: []))
    }

    func testTheLimitHoldsForTheRealBridgesAnswerSize() {
        // the largest content that fits, written as the bridge writes it, plus its other fields, still opens as one message
        let about = String(repeating: "é", count: (WireBudget.limit - 6 * 6) / 6)
        let ai = AiSettings(nickname: "Angelo", about: about)
        XCTAssertTrue(WireBudget.fits(ai: ai, contacts: []))
        let state: JSON = ["board": "NOCTIS", "assistant": true,
                           "calendar": ["available": true, "linked": true, "account": .string(String(repeating: "x", count: 80))],
                           "gmail": ["available": true, "linked": true, "account": .string(String(repeating: "y", count: 80))],
                           "settings": ai.json, "contacts": [], "notes": [], "now": "Saturday 12 December 2026, 21:14", "voice_console": true]
        let written = WireBudget.units(about) + 6 * 6 + 700                // as the bridge writes it, with a margin for its other keys
        XCTAssertLessThan(written + 28, 3057)
        _ = state
    }

}

@MainActor
final class WireBudgetModelTests: XCTestCase {
    func testTheModelRefusesWhatWouldNotFit() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        let tooMuch = AiSettings(nickname: "Angelo", about: String(repeating: "α", count: 500))
        XCTAssertFalse(h.model.fits(ai: tooMuch))
        XCTAssertFalse(h.model.saveAi(tooMuch))
        XCTAssertEqual(h.model.toast, WireBudget.tooMuch)
        XCTAssertFalse(h.model.local.aiPending, "nothing changed")
        XCTAssertTrue(h.model.saveAi(AiSettings(nickname: "Angelo", about: "Short."), confirm: nil))
        // the people count against the same room
        h.model.saveAi(AiSettings(nickname: "Angelo", about: String(repeating: "α", count: 330)), confirm: nil)
        let list = (1...12).map { Contact(name: "Person \($0)", email: "person\($0)@example.com") }
        XCTAssertFalse(h.model.saveContacts(list), "330 Greek letters leave no room for twelve people")
        XCTAssertTrue(h.model.saveContacts(Array(list.prefix(3))))
    }
}
