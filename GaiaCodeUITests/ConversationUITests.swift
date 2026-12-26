#if os(iOS)
import XCTest

@MainActor
final class ConversationUITests: XCTestCase {
    func testShortDiscussionStartsAtTopWithoutLatestButton() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation", "--short-thread"]
        app.launch()
        let question = app.staticTexts["You: What changed in step 1?"]
        XCTAssertTrue(question.waitForExistence(timeout: 12))
        // The scroll view extends under the translucent navigation bar.
        let top = app.navigationBars.firstMatch.frame.maxY
        XCTAssertTrue(question.isHittable)
        XCTAssertGreaterThanOrEqual(question.frame.minY, top)
        XCTAssertLessThan(question.frame.minY - top, 56)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Short discussion"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.buttons["Go to latest"].exists)
    }

    func testLongHistoryReturnsToLatestWithoutLosingEarlierMessages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let latest = app.staticTexts["You: What changed in step 18?"]
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons.matching(identifier: "Copy code").firstMatch.waitForExistence(timeout: 6))
        let scroll = app.scrollViews.firstMatch
        scroll.swipeDown()
        let jump = app.buttons["Go to latest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 6))
        XCTAssertTrue(latest.isHittable)
    }

    func testDiscussionCanSwitchLineWrapping() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let choices = app.buttons.matching(NSPredicate(format: "label IN %@", ["Wrap lines", "Show full lines"]))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 12))
        let candidates = choices.allElementsBoundByAccessibilityElement
        guard let action = candidates.last else { return XCTFail("Missing wrapping control") }
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let next = action.label == "Wrap lines" ? "Show full lines" : "Wrap lines"
        action.tap()
        let changed = app.buttons.matching(identifier: next).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        XCTAssertTrue(changed.isHittable)
        changed.tap()
    }

    #if targetEnvironment(simulator)
    func testConversationAfterOrientationChange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let latest = app.staticTexts["You: What changed in step 18?"]
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons.matching(identifier: "Copy code").firstMatch.waitForExistence(timeout: 5))
        // XCUIApplication.screenshot may crop to stale portrait coordinates
        // after rotation. Capture only our disposable simulator display.
        let rendered = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(rendered.image.size.width, rendered.image.size.height)
        let screenshot = XCTAttachment(screenshot: rendered)
        screenshot.name = "Discussion landscape"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    #endif

    func testPairingRejectsInvalidURLWithoutSendingCode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let pair = app.buttons["Pair with GAIA"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 12))
        pair.tap()
        let field = app.textFields["GAIA server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("invalid")
        let code = app.secureTextFields.firstMatch
        code.tap()
        code.typeText("fixture")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Enter an HTTPS API address'")
        ).firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "invalid")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pairing validation"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        field.tap()
        field.typeText("x")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Enter an HTTPS API address'")
        ).firstMatch.waitForNonExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 6))
    }
}
#endif
