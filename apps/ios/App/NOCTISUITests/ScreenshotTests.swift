import XCTest

/// Opens each screen in demo mode and keeps a picture of it. CI collects the pictures so the design can be looked at
/// without a phone. Nothing here changes data: demo mode talks to no one.
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens a scenario and keeps a picture of it. With `pages` above one, scrolls down and keeps one more picture each time.
    /// `dark` opens it in Dark mode (the demo's own switch: the simulator ignores `-AppleInterfaceStyle`) and `text` with a larger
    /// text size, the way a person would set it in Settings.
    private func capture(_ scenario: String, pages: Int = 1, settle: TimeInterval = 2.5, dark: Bool = false, text: String? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        var arguments = ["-NOCTIS_DEMO", scenario, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments += ["-NOCTIS_APPEARANCE", "dark"] }
        if let text { arguments += ["-UIPreferredContentSizeCategoryName", text] }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "The app didn't start for \(scenario)", file: file, line: line)
        Thread.sleep(forTimeInterval: settle)          // let the first animations finish
        let name = scenario + (dark ? "-dark" : "") + (text == nil ? "" : "-bigtext")
        keep(name)
        if pages > 1 {
            for page in 2...pages {
                let scroll = app.scrollViews.firstMatch
                if scroll.exists { scroll.swipeUp(velocity: .slow) }
                Thread.sleep(forTimeInterval: 1.0)
                keep("\(name)-\(page)")
            }
        }
        app.terminate()
    }

    func testWelcome() { capture("welcome", settle: 3.5) }
    func testEmail() { capture("email") }
    func testSetupLink() { capture("setup0") }
    func testSetupPersonality() { capture("setup1") }
    func testSetupSleep() { capture("setup2") }
    func testSetupConnect() { capture("setup3") }
    func testTonight() { capture("tonight", pages: 3) }
    func testTonightFresh() { capture("tonightFresh") }
    func testSleep() { capture("sleep", pages: 4, settle: 3.0) }
    func testSleepEmpty() { capture("sleepEmpty") }
    func testNight() { capture("night", settle: 3.0) }
    func testMorning() { capture("morning", pages: 3, settle: 3.0) }
    func testAssistant() { capture("assistant", pages: 2) }
    func testConnections() { capture("connections", pages: 2) }
    func testPeople() { capture("people") }
    func testPlace() { capture("place") }
    func testDevice() { capture("device", pages: 3) }
    func testDeviceUnlinked() { capture("unlinked") }
    func testDeviceOffline() { capture("offline") }
    func testChecking() { capture("checking") }
    func testConsent() { capture("consent", pages: 2) }
    func testPreview() { capture("preview", pages: 2) }
    func testProfile() { capture("profile", pages: 2) }
    func testDesign() { capture("design", pages: 6) }

    // The same screens with the phone in Dark mode, and with large text.
    func testTonightDark() { capture("tonight", pages: 2, dark: true) }
    func testAssistantDark() { capture("assistant", pages: 2, dark: true) }
    func testConnectionsDark() { capture("connections", pages: 2, dark: true) }
    func testDeviceDark() { capture("device", pages: 2, dark: true) }
    func testUnlinkedDark() { capture("unlinked", dark: true) }
    func testProfileDark() { capture("profile", pages: 2, dark: true) }
    func testSetupSleepDark() { capture("setup2", dark: true) }
    func testSleepDark() { capture("sleep", pages: 2, dark: true) }
    func testMorningDark() { capture("morning", dark: true) }
    func testTonightLargeText() { capture("tonight", pages: 2, text: "UICTContentSizeCategoryAccessibilityXL") }
    func testUnlinkedLargeText() { capture("unlinked", text: "UICTContentSizeCategoryAccessibilityXL") }

    // Task #02 (6 Tonight states + largest Dynamic Type reachability)
    func testTonightMorningState() { capture("tonightMorning") }
    func testTonightEveningState() { capture("tonightEvening") }
    func testTonightTrackingState() { capture("tonightTracking") }
    func testTonightNoAlarmState() { capture("tonightNoAlarm") }
    func testTonightStaleState() { capture("tonightStale") }
    func testTonightDisconnectedState() { capture("tonightDisconnected") }
    func testTonightLargestDynamicType() { capture("tonightDisconnected", pages: 2, text: "UICTContentSizeCategoryAccessibilityXXXL") }

    // Task #11 (Day / Night / Wake + Dark mode)
    func testDesignDark() { capture("design", pages: 6, dark: true) }
    func testNightDark() { capture("night", settle: 3.0, dark: true) }

    // Task #12 (Alarm editor + conflict banner)
    func testAlarmEditor() { capture("alarmEditor", pages: 2) }
    func testAlarmConflict() { capture("alarmConflict") }

    // Task #18 (Weekly review: full, partial, empty)
    func testSleepFullWeek() { capture("sleepFullWeek", pages: 3) }
    func testSleepPartialWeek() { capture("sleepPartialWeek", pages: 3) }
    func testSleepEmptyWeek() { capture("sleepEmptyWeek") }
}
