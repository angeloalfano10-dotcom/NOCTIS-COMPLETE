import XCTest

/// Simulated data only. These gestures must not require a linked clock or make a network request.
final class AlarmInteractionTests: XCTestCase {
    private func launch(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", scenario, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    func testTapCanCancelAndThenFinishNight() {
        let app = launch("night")
        let end = app.buttons["night.end"]
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        end.tap()
        XCTAssertTrue(app.buttons["Yes, end the night"].waitForExistence(timeout: 3))
        // From iOS 26 the question is a bubble with no Cancel button: a tap anywhere else closes it.
        let cancel = app.buttons["Cancel"]
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap() }
        XCTAssertTrue(end.waitForExistence(timeout: 3))
        end.tap()
        let confirm = app.buttons["Yes, end the night"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.buttons["Start my day"].waitForExistence(timeout: 5))
    }

    func testHoldFinishesWithoutAnExtraTap() {
        let app = launch("night")
        let end = app.buttons["night.end"]
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        end.press(forDuration: 1.4)
        XCTAssertTrue(app.buttons["Start my day"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Yes, end the night"].exists)
    }
}
