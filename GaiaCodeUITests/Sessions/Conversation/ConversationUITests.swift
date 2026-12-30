#if os(iOS)
import XCTest

@MainActor
final class ConversationUITests: XCTestCase {
    func launchActivity(running: Bool, tools: Bool = false, effort: Bool = false,
                                lostStop: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity"]
        if running { app.launchArguments += ["--fixture-running", "--fixture-question"] }
        if tools { app.launchArguments.append("--fixture-tools") }
        if effort { app.launchArguments.append("--fixture-effort") }
        if lostStop { app.launchArguments.append("--fixture-lost-stop") }
        app.launch()
        XCTAssertTrue(app.buttons["code.run.work"].waitForExistence(timeout: 15))
        return app
    }

    func capture(_ app: XCUIApplication, _ name: String) {
        #if targetEnvironment(simulator)
        // The application crop can retain portrait bounds on a landscape iPad.
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #else
        guard app.state == .runningForeground else {
            XCTFail("GAIA Code lost the foreground before the capture.")
            return
        }
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #endif
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func submitDraft(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let send = app.buttons["turn.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        send.tap()
    }

    func stopActivity(_ app: XCUIApplication, queued: Bool = false, captureName: String) {
        let stop = app.buttons["turn.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        stop.tap()
        let confirm = app.buttons[queued ? "Stop both" : "Stop task"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()

        // The stop button disappears as soon as the server says "stopping".
        // Wait for the actual terminal activity and a usable composer as well.
        let stopped = app.buttons.matching(identifier: "code.run.work")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Stopped'")).firstMatch
        let terminal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Stopped'")).firstMatch
        XCTAssertTrue(stopped.waitForExistence(timeout: 2) || terminal.waitForExistence(timeout: 6))
        XCTAssertTrue(stop.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["turn.send"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.descendants(matching: .any)["turn.queued"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.stop.failure"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.failure"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["history.sessionStatus"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'wasn’t confirmed'")).firstMatch.exists)
        capture(app, captureName)
    }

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

    func testCreateProjectAndPinSessionFromTheBrowser() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-turns", "--fixture-projects"]
        app.launch()

        let add = app.buttons["New project"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let alert = app.alerts.firstMatch
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if !app.keyboards.firstMatch.exists { field.tap() }
        field.typeText("Design")
        let edited = alert.textFields.matching(NSPredicate(format: "value == 'Design'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
        alert.buttons["Save"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Design'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))

        let manage = app.buttons["Manage Fix calendar dates"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        app.buttons["Pin"].firstMatch.tap()
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        let unpin = app.buttons["Unpin"].firstMatch
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        unpin.tap()
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        XCTAssertTrue(app.buttons["Pin"].firstMatch.waitForExistence(timeout: 5))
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
        XCTAssertFalse(app.buttons["Go to latest"].exists)
        scroll.swipeUp(velocity: .fast)
        XCTAssertTrue(latest.wait(for: \.isHittable, toEqual: true, timeout: 6))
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
