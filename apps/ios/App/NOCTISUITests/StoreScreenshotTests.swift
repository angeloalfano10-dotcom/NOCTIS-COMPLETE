import XCTest

/// The pictures for the App Store listing: the same invented people as the preview (Sam, Maya, Dad, example.com), without the
/// demo banner. Their size is the simulator's: on an iPhone 17 Pro that is 1206 x 2622, the size App Store Connect requires.
final class StoreScreenshotTests: XCTestCase {
    private func shoot(_ scenario: String, as name: String, settle: TimeInterval = 3.0) {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", scenario, "-NOCTIS_NO_BANNER", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "The app didn't start for \(scenario)")
        // A slow Mac can take far longer than any fixed wait: let the page finish before its picture is taken.
        XCTAssertTrue(app.staticTexts["Reading your nights"].waitForNonExistence(timeout: 60), "The nights were never read")
        Thread.sleep(forTimeInterval: settle + 6)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
    }

    func testStore1Welcome() { shoot("welcome", as: "store-1-welcome", settle: 3.5) }
    func testStore2Tonight() { shoot("tonight", as: "store-2-tonight") }
    func testStore3Sleep() { shoot("sleep", as: "store-3-sleep", settle: 3.5) }
    func testStore4Night() { shoot("night", as: "store-4-night") }
    func testStore5Device() { shoot("device", as: "store-5-device") }
}
