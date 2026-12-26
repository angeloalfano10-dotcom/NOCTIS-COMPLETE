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

    /// Settings is the last row of the NOCTIS tab.
    private func openSettings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.tabBars.buttons["NOCTIS"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "The tab bar isn't there", file: file, line: line)
        tab.tap()
        let settings = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Settings")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "The NOCTIS tab has no way to the settings", file: file, line: line)
        for _ in 0..<8 where !settings.isHittable { app.swipeUp() }
        XCTAssertTrue(settings.isHittable, "The way to the settings is covered", file: file, line: line)
        settings.tap()
    }

    /// Settings > Account & Privacy, from any main page.
    private func openAccount(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openSettings(app, file: file, line: line)
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Account & Privacy")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "Settings has no way to the account", file: file, line: line)
        for _ in 0..<6 where !account.isHittable { app.scrollViews.firstMatch.swipeUp() }
        account.tap()
    }

    func testSoftwarePreviewQueuesAndCancelsFromTheDeviceTab() {
        let app = XCUIApplication()
        app.launchArguments = ["-NOCTIS_DEMO", "device", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let install = app.buttons["installSoftwareUpdate"]
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let software = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Software")).firstMatch
        for _ in 0..<8 where !software.isHittable { scroll.swipeUp() }
        software.tap()
        XCTAssertTrue(install.waitForExistence(timeout: 10))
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

        let explore = app.buttons["Look around with sample data"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30), "The first screen has no way to look around without a NOCTIS")
        XCTAssertTrue(explore.isHittable, "The way to look around is covered")
        explore.tap()

        XCTAssertTrue(app.descendants(matching: .any)["Preview, sample data"].waitForExistence(timeout: 10), "The preview doesn't say it is a preview")
        XCTAssertTrue(app.tabBars.buttons["Tonight"].exists)
        keep("reviewer-1-tonight")

        for tab in ["Sleep", "NOCTIS"] {
            app.tabBars.buttons[tab].tap()
            Thread.sleep(forTimeInterval: 1.0)
            keep("reviewer-2-\(tab)")
        }
        XCTAssertTrue(app.descendants(matching: .any)["NOCTIS: Online"].waitForExistence(timeout: 10), "The sample NOCTIS should be online")

        // The sample-data strip must not sit on top of the way to the profile: that is where the privacy notice, the
        // sharing switch and account deletion are.
        openAccount(app)
        XCTAssertTrue(app.descendants(matching: .any)["Sample data. Nothing here is sent or saved."].waitForExistence(timeout: 10),
                      "The profile doesn't say it belongs to the preview")
        keep("reviewer-3-profile")
        let leave = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Leave preview")).firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 10))
        for _ in 0..<6 where !leave.isHittable { app.scrollViews.firstMatch.swipeUp() }
        leave.tap()
        XCTAssertTrue(app.buttons["Look around with sample data"].waitForExistence(timeout: 10) || app.buttons["Link NOCTIS"].waitForExistence(timeout: 10),
                      "Leaving the preview should land back where it started")
        XCTAssertFalse(app.descendants(matching: .any)["Preview, sample data"].exists)
    }

    /// The device is a third of the screen, and people will start a swipe on it. The page has to scroll like it does anywhere else.
    func testASwipeThatBeginsOnTheDeviceStillScrollsThePage() {
        for slow in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-NOCTIS_DEMO", "device", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            let status = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "How it talks")).firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 15), "The NOCTIS tab didn't open")
            Thread.sleep(forTimeInterval: 2.0)
            let before = status.frame.minY
            let device = app.descendants(matching: .any)["NOCTIS bedside clock"].firstMatch
            XCTAssertTrue(device.exists, "The device isn't there to touch")
            // A finger on the picture of NOCTIS, in screen terms. The device's own frame is not used: XCUITest reports it far above
            // the screen here, so a swipe from its centre would start off screen and prove nothing.
            let onDevice = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            let upTheScreen = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            onDevice.press(forDuration: slow ? 0.35 : 0.02, thenDragTo: upTheScreen, withVelocity: slow ? 150 : 900, thenHoldForDuration: 0)
            Thread.sleep(forTimeInterval: 1.0)
            let after = status.frame.minY
            if after >= before - 40 {
                keep("swipe-did-nothing")
                // The same swipe from bare page, to tell a device that keeps the finger from a page that can't be scrolled here.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.7))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.25)))
                Thread.sleep(forTimeInterval: 1.0)
                XCTFail("A \(slow ? "slow" : "quick") swipe on the device doesn't scroll (\(before) to \(after)); from bare page: \(status.frame.minY); device \(device.frame)")
            }
            app.terminate()
        }
    }

    /// The app the way it starts on a real phone: no demo flag, the real services (storage, Keychain, Firebase left unset),
    /// nothing pretending. It has to open, and a reviewer has to be able to look around from it.
    func testTheRealStartUpOpensAndLooksAroundWithoutAnyDemoFlag() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let explore = app.buttons["Look around with sample data"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30), "The app doesn't open on its first screen")
        keep("real-1-welcome")
        explore.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Preview, sample data"].waitForExistence(timeout: 15))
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
        openAccount(app)

        let sharing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sharing with NOCTIS")).firstMatch
        XCTAssertTrue(sharing.waitForExistence(timeout: 10), "The profile has no way to see or take back the sharing")
        XCTAssertTrue(app.buttons["Privacy notice"].exists, "The full notice is always one tap away, outside any dropdown")
        // Turning sharing off sits in Profile > Remove, with everything else that takes something away.
        let turnOff = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Turn off sharing")).firstMatch
        XCTAssertTrue(turnOff.waitForExistence(timeout: 10), "Profile > Remove has no way to turn sharing off")
        for _ in 0..<6 where !turnOff.isHittable { app.scrollViews.firstMatch.swipeUp() }
        turnOff.tap()
        let confirm = app.buttons["Turn off and unlink"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Turning off isn't confirmed first")
        confirm.tap()
        let gone = NSPredicate(format: "exists == false")
        wait(for: [XCTNSPredicateExpectation(predicate: gone, object: turnOff)], timeout: 30)

        // Back to Settings, then out of it.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        app.tabBars.buttons["NOCTIS"].tap()

        let code = app.textFields["Code from NOCTIS"]
        XCTAssertTrue(code.waitForExistence(timeout: 15), "After turning sharing off the phone is unlinked and asks for a code")
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(code.isHittable, "The six boxes for the code are covered when the tab opens")
        keep("reviewer-4-code-boxes")
        // The real field is a thin line across the middle of the boxes. A tap on the upper part of a box has to open the
        // keyboard as well: that is where a thumb lands.
        code.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: -0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "A tap on the boxes didn't open the keyboard")
        // One digit at a time, as a thumb does it: a slow simulator loses keys that arrive while the keyboard is still coming up.
        Thread.sleep(forTimeInterval: 2.0)
        for digit in "123456" { code.typeText(String(digit)) }
        keep("reviewer-4-typed")
        let agree = app.buttons["Agree and continue"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15), "Nothing asked before the phone was linked again; the boxes hold \(code.value ?? "nothing")")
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
