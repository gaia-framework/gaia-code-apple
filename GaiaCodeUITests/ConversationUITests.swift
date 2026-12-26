#if os(iOS)
import XCTest

@MainActor
final class ConversationUITests: XCTestCase {
    func testRenameAndMoveSessionFromContextMenus() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-organizer"]
        app.launch()

        func rename(_ row: XCUIElement, to name: String) {
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.press(forDuration: 0.8)
            app.buttons["Rename"].firstMatch.tap()
            let alert = app.alerts.firstMatch
            let field = alert.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            let length = (field.value as? String)?.count ?? 0
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length) + name)
            let edited = alert.textFields.matching(NSPredicate(format: "value == %@", name)).firstMatch
            XCTAssertTrue(edited.waitForExistence(timeout: 5))
            let save = alert.buttons["Save"]
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            save.tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        }

        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }

        rename(row("Keep meeting dates"), to: "Daylight")
        XCTAssertTrue(row("Daylight").waitForExistence(timeout: 5))
        rename(row("Schedule"), to: "Winter")
        XCTAssertTrue(row("Winter").waitForExistence(timeout: 5))
        row("Daylight").press(forDuration: 0.8)
        app.buttons["Move to project"].firstMatch.tap()
        app.buttons["Winter"].firstMatch.tap()
        let moved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Daylight' AND label CONTAINS 'Winter'"))
        XCTAssertTrue(moved.firstMatch.waitForExistence(timeout: 5))
    }

    func testChooseAndSendSessionAnswer() {
        checkSessionReply(skip: false)
    }

    func testLostResponseRefreshesQuestionAfterSubmission() {
        checkSessionReply(skip: false, lostResponse: true)
    }

    func testSkipSessionQuestion() {
        checkSessionReply(skip: true)
    }

    private func checkSessionReply(skip: Bool, lostResponse: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-question"]
        if skip { app.launchArguments.append("--fixture-skip") }
        if lostResponse { app.launchArguments.append("--fixture-lost-answer") }
        app.launch()
        let question = app.buttons["code.question"]
        XCTAssertTrue(question.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Compacting context…"].exists)
        question.tap()
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        if skip {
            app.buttons["code.question.skip"].tap()
        } else {
            app.buttons["Local time"].tap()
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }
        XCTAssertTrue(question.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Context automatically compacted"].waitForExistence(timeout: 5))
    }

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
        XCTAssertTrue(app.staticTexts["pairing.invalidAddress"].waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "invalid")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pairing validation"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        field.tap()
        field.typeText("x")
        XCTAssertTrue(app.staticTexts["pairing.invalidAddress"].waitForNonExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 6))
    }
}
#endif
