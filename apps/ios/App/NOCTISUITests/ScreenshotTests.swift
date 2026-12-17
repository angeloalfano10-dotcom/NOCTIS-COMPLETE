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
                         sky: String? = nil, time: String? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        var arguments = ["-NOCTIS_DEMO", scenario, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments += ["-NOCTIS_APPEARANCE", "dark"] }
        if let text { arguments += ["-UIPreferredContentSizeCategoryName", text] }
        if let sky { arguments += ["-NOCTIS_SKY", sky] }
        if let time { arguments += ["-NOCTIS_TIME", time] }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "The app didn't start for \(scenario)", file: file, line: line)
        // On a cold simulator the first screen can still be fading in after the settle time: wait for the tab bar first.
        if sky != nil { _ = app.buttons["tab.tonight"].waitForExistence(timeout: 20) }
        Thread.sleep(forTimeInterval: settle)          // let the first animations finish
        let name = scenario + (dark ? "-dark" : "") + (text == nil ? "" : "-bigtext")
            + (sky.map { "-sky-\($0)" } ?? "") + (time.map { "-at-" + $0.replacingOccurrences(of: ":", with: "") } ?? "")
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

    // The app is set in the night only, so there are no separate Dark pictures. Large text:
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

    // The sky through the day and in every weather, at the mockup's own times (sunrise and the golden hour 20 and 30 minutes
    // off, where Limassol's real December sun stands where the mockup drew it): the time of day follows the demo's clock,
    // the weather `-NOCTIS_SKY`.
    func testSkySunrise() { capture("tonight", settle: 4, sky: "clear", time: "07:05") }
    func testSkyFog() { capture("tonight", settle: 4, sky: "fog", time: "07:30") }
    func testSkySnow() { capture("tonight", settle: 4, sky: "snow", time: "08:10") }
    func testSkyPartlyCloudy() { capture("tonight", settle: 4, sky: "partlyCloudy", time: "09:30") }
    func testSkyClearDay() { capture("tonight", settle: 4, sky: "clear", time: "12:30") }
    func testSkyOvercast() { capture("tonight", settle: 4, sky: "cloudy", time: "14:15") }
    func testSkyRain() { capture("tonight", settle: 4, sky: "rain", time: "15:40") }
    func testSkyGoldenHour() { capture("tonight", settle: 4, sky: "clear", time: "16:15") }
    func testSkyStorm() { capture("tonight", settle: 4, sky: "storm", time: "23:20") }
    func testSkyClearNight() { capture("tonight", settle: 4, sky: "clear", time: "22:30") }

    // Task #12 (Alarm editor + conflict banner)
    func testAlarmEditor() { capture("alarmEditor", pages: 2) }
    func testAlarmConflict() { capture("alarmConflict") }

    // Task #18 (Weekly review: full, partial, empty)
    func testSleepFullWeek() { capture("sleepFullWeek", pages: 3) }
    func testSleepPartialWeek() { capture("sleepPartialWeek", pages: 3) }
    func testSleepEmptyWeek() { capture("sleepEmptyWeek") }
}
