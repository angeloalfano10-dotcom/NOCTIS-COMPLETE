import XCTest

/// Apple's own accessibility audit (`performAccessibilityAudit`, iOS 17) on every screen of the demo: text that is too small or
/// clipped at large sizes, buttons with no name or too small to hit, low contrast, and elements VoiceOver can't describe.
/// App Review tests with VoiceOver users in mind (guideline 2.1: the app must work), and Apple now shows accessibility labels
/// on the App Store page, so this is the check that tells us what a claim of "supports VoiceOver" can stand on.
///
/// Every problem is reported in one failure message per screen, so a single run lists them all.
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func audit(_ scenario: String, text: String? = nil, dark: Bool = false, settle: TimeInterval = 3.0,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let app = XCUIApplication()
        var arguments = ["-NOCTIS_DEMO", scenario, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments += ["-NOCTIS_APPEARANCE", "dark"] }
        if let text { arguments += ["-UIPreferredContentSizeCategoryName", text] }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "The app didn't start for \(scenario)", file: file, line: line)
        Thread.sleep(forTimeInterval: settle)

        var found: [String] = []
        try app.performAccessibilityAudit { issue in
            let what = issue.element?.debugDescription.split(separator: "\n").first.map(String.init) ?? "(no element)"
            found.append("\(issue.compactDescription) | \(what.replacingOccurrences(of: "SwiftUI.AccessibilityNode", with: "N").replacingOccurrences(of: #"0x[0-9a-f]+, "#, with: "", options: .regularExpression))")
            return true   // handled here: reported together below
        }
        let label = scenario + (dark ? " dark" : "") + (text == nil ? "" : " big text")
        // One failure per problem, so each one is a line of its own in the CI log.
        for issue in Set(found).sorted() {
            XCTFail("AUDIT \(label): \(issue)", file: file, line: line)
        }
        app.terminate()
    }

    func testWelcome() throws { try audit("welcome", settle: 4.0) }
    func testEmail() throws { try audit("email") }
    func testSetupLink() throws { try audit("setup0") }
    func testSetupPersonality() throws { try audit("setup1") }
    func testSetupSleep() throws { try audit("setup2") }
    func testSetupConnect() throws { try audit("setup3") }
    func testTonight() throws { try audit("tonight") }
    func testSleep() throws { try audit("sleep") }
    func testSleepEmpty() throws { try audit("sleepEmpty") }
    func testNight() throws { try audit("night") }
    func testMorning() throws { try audit("morning") }
    func testAssistant() throws { try audit("assistant") }
    func testConnections() throws { try audit("connections") }
    func testPeople() throws { try audit("people") }
    func testPlace() throws { try audit("place") }
    func testDevice() throws { try audit("device") }
    func testUnlinked() throws { try audit("unlinked") }
    func testConsent() throws { try audit("consent") }
    func testPreview() throws { try audit("preview") }
    func testProfile() throws { try audit("profile") }

    func testTonightDark() throws { try audit("tonight", dark: true) }
    func testProfileDark() throws { try audit("profile", dark: true) }
    func testTonightLargeText() throws { try audit("tonight", text: "UICTContentSizeCategoryAccessibilityXL") }
    func testUnlinkedLargeText() throws { try audit("unlinked", text: "UICTContentSizeCategoryAccessibilityXL") }
    func testConsentLargeText() throws { try audit("consent", text: "UICTContentSizeCategoryAccessibilityXL") }

    func testTonightDisconnectedAudit() throws { try audit("tonightDisconnected") }
    func testTonightNoAlarmAudit() throws { try audit("tonightNoAlarm") }
    func testTonightDisconnectedLargeTextAudit() throws { try audit("tonightDisconnected", text: "UICTContentSizeCategoryAccessibilityXXXL") }
    func testAlarmEditorAudit() throws { try audit("alarmEditor") }
    func testSleepFullWeekAudit() throws { try audit("sleepFullWeek") }
    func testSleepPartialWeekAudit() throws { try audit("sleepPartialWeek") }
}
