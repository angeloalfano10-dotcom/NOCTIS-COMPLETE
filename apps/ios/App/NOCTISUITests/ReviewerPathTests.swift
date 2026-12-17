import XCTest

/// The way someone with no NOCTIS in their hands (an App Review tester, a friend) gets through the whole app: from the first
/// screen, without an account, into the preview with sample data, and back out. Runs on the debug demo's stand-ins, so it
/// talks to no one.
final class ReviewerPathTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSoftwarePreviewQueuesAndCancelsFromTheDeviceTab() {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", "device", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let install = app.buttons["installSoftwareUpdate"]
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        for _ in 0..<12 where !install.isHittable { scroll.swipeUp() }
        XCTAssertTrue(install.isHittable)
        install.tap()
        let cancel = app.buttons["cancelSoftwareUpdate"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        for _ in 0..<3 where !cancel.isHittable { scroll.swipeUp() }
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(install.waitForExistence(timeout: 10))
        XCTAssertFalse(cancel.exists)
    }

    func testFromTheFirstScreenIntoThePreviewAndBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", "welcome", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let guest = app.buttons["Use without an account"]
        XCTAssertTrue(guest.waitForExistence(timeout: 15), "The first screen has no way in without an account")
        guest.tap()

        let lookAround = app.buttons["Look around with sample data"]
        XCTAssertTrue(lookAround.waitForExistence(timeout: 10), "Linking has no way to look around without a NOCTIS")
        XCTAssertTrue(lookAround.isHittable, "The way to look around is covered by the buttons at the bottom of the screen")
        lookAround.tap()

        XCTAssertTrue(app.descendants(matching: .any)["Preview, sample data"].waitForExistence(timeout: 10), "The preview doesn't say it is a preview")
        XCTAssertTrue(app.buttons["tab.tonight"].exists)
        keep("reviewer-1-tonight")

        for tab in ["Sleep", "NOCTIS"] {
            app.buttons[tab == "Sleep" ? "tab.sleep" : "tab.device"].tap()
            Thread.sleep(forTimeInterval: 1.0)
            keep("reviewer-2-\(tab)")
        }
        XCTAssertTrue(app.descendants(matching: .any)["NOCTIS: Online"].waitForExistence(timeout: 10), "The sample NOCTIS should be online")

        // The sample-data strip must not sit on top of the way to the profile: that is where the privacy notice, the
        // sharing switch and account deletion are.
        let profile = app.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5) && profile.isHittable, "The avatar, the way to the profile, is covered")
        profile.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Sample data. Nothing here is sent or saved."].waitForExistence(timeout: 10),
                      "The profile doesn't say it belongs to the preview")
        keep("reviewer-3-profile")
        app.buttons["Close"].tap()
        XCTAssertTrue(profile.waitForExistence(timeout: 10) && profile.isHittable, "Closing the profile should land back on the tabs")

        let leave = app.buttons["Leave preview"]
        XCTAssertTrue(leave.exists)
        leave.tap()
        XCTAssertTrue(app.buttons["Use without an account"].waitForExistence(timeout: 10) || app.buttons["Link"].waitForExistence(timeout: 10),
                      "Leaving the preview should land back where it started")
        XCTAssertFalse(app.descendants(matching: .any)["Preview, sample data"].exists)
    }

    /// The device is a third of the screen, and people will start a swipe on it. The page has to scroll like it does anywhere else.
    func testASwipeThatBeginsOnTheDeviceStillScrollsThePage() {
        for slow in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-NOCTIS_DEMO", "device", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            let status = app.staticTexts["Now"].firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 15), "The NOCTIS tab didn't open")
            Thread.sleep(forTimeInterval: 2.0)
            let before = status.frame.minY
            let device = app.scrollViews.firstMatch.buttons["NOCTIS"].firstMatch
            XCTAssertTrue(device.exists, "The device isn't there to touch")
            if slow { device.swipeUp(velocity: .slow) } else { device.swipeUp() }
            Thread.sleep(forTimeInterval: 1.0)
            let after = status.frame.minY
            XCTAssertLessThan(after, before - 40, "A \(slow ? "slow" : "quick") swipe that begins on the device doesn't scroll the page (\(before) to \(after))")
            app.terminate()
        }
    }

    /// The app the way it starts on a real phone: no demo flag, the real services (storage, Keychain, Firebase left unset),
    /// nothing pretending. It has to open, and a reviewer has to be able to look around from it.
    func testTheRealStartUpOpensAndLooksAroundWithoutAnyDemoFlag() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let guest = app.buttons["Use without an account"]
        XCTAssertTrue(guest.waitForExistence(timeout: 30), "The app doesn't open on its first screen")
        XCTAssertTrue(app.buttons["Continue with email"].exists)
        keep("real-1-welcome")
        guest.tap()
        let lookAround = app.buttons["Look around with sample data"]
        XCTAssertTrue(lookAround.waitForExistence(timeout: 15), "Linking has no way to look around without a NOCTIS")
        lookAround.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Preview, sample data"].waitForExistence(timeout: 15))
        let profile = app.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5) && profile.isHittable, "The way to the profile is covered")
        keep("real-2-preview")
        app.buttons["Leave preview"].tap()
        XCTAssertTrue(app.buttons["Look around with sample data"].waitForExistence(timeout: 15),
                      "Leaving the preview should land back in the real app, where the phone was before")
        XCTAssertFalse(app.descendants(matching: .any)["Preview, sample data"].exists)
    }

    /// What the review notes tell someone to do: turn sharing off in the preview, then link again and be asked first.
    func testTurningSharingOffMeansBeingAskedAgainBeforeLinking() {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", "preview", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let profile = app.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20) && profile.isHittable, "The way to the profile is covered")
        profile.tap()

        let sharing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sharing with NOCTIS")).firstMatch
        XCTAssertTrue(sharing.waitForExistence(timeout: 10), "The profile has no way to see or take back the sharing")
        XCTAssertTrue(app.buttons["Privacy notice"].exists, "The full notice is always one tap away, outside any dropdown")
        // Turning sharing off sits in Profile > Privacy, next to the parts of the notice.
        let turnOff = app.buttons["Turn off sharing"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 10), "Profile > Privacy has no way to turn sharing off")
        turnOff.tap()
        let confirm = app.buttons["Turn off and unlink"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Turning off isn't confirmed first")
        confirm.tap()
        let gone = NSPredicate(format: "exists == false")
        wait(for: [XCTNSPredicateExpectation(predicate: gone, object: turnOff)], timeout: 30)

        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        app.buttons["tab.device"].tap()

        let code = app.textFields["Code from NOCTIS"]
        XCTAssertTrue(code.waitForExistence(timeout: 15), "After turning sharing off the phone is unlinked and asks for a code")
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(code.isHittable, "The six boxes for the code are covered when the tab opens")
        keep("reviewer-4-code-boxes")
        // The real field is a thin line across the middle of the boxes. A tap on the upper part of a box has to open the
        // keyboard as well: that is where a thumb lands.
        code.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: -0.5)).tap()
        code.typeText("123456")
        let agree = app.buttons["Agree and continue"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15), "Nothing asked before the phone was linked again")
        keep("reviewer-4-asked-again")
        agree.tap()
        XCTAssertTrue(app.descendants(matching: .any)["NOCTIS: Online"].waitForExistence(timeout: 30), "After agreeing, the sample NOCTIS links")
    }

    func testTheAgreementComesBeforeAnythingIsSent() {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", "consent", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let agree = app.buttons["Agree and continue"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15), "The agreement sheet didn't open")
        XCTAssertTrue(app.buttons["Not now"].exists, "There has to be a way to say no")
        XCTAssertTrue(app.descendants(matching: .any)["What is shared"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Who receives it"].exists)
        keep("consent-sheet")
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["Link"].waitForExistence(timeout: 10), "After saying no, the code screen is still there and nothing was linked")
    }
}
