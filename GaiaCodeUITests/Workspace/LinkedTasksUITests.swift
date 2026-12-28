#if os(iOS)
import XCTest

final class LinkedTasksUITests: XCTestCase {
    @MainActor
    func testReopenResumeOneAndForget() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-linked", "--saved-checks"]
        app.launch()
        let reopen = app.buttons["Open last check pair"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 15))
        reopen.tap()
        let resume = app.buttons["Resume pending checks (1)"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        XCTAssertTrue(app.staticTexts["Request accepted. Refresh to see progress."].waitForExistence(timeout: 5))
        XCTAssertFalse(resume.exists)
        let forget = app.buttons["linked.forget"]
        forget.tap()
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == 'Forget pair' AND identifier != 'linked.forget'")
        ).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(reopen.exists)
        confirm.tap()
        XCTAssertTrue(reopen.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCheckGroupRequiresSelectionAndReportsResults() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-linked", "--check-group"]
        app.launch()
        let title = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Check a group'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.tap()
        app.buttons["batch.task.one"].tap()
        let run = app.buttons["batch.run"]
        XCTAssertFalse(run.isEnabled)
        app.buttons["batch.task.two"].tap()
        XCTAssertTrue(run.isEnabled)
        run.tap()
        let refresh = app.buttons["batch.results"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 8))
        if !refresh.isHittable { app.swipeUp() }
        refresh.tap()
        let passed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Checks passed'"))
        XCTAssertTrue(passed.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(passed.count, 2)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Saved group"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let forget = app.buttons["batch.forget"]
        if !forget.isHittable { app.swipeUp() }
        forget.tap()
        app.buttons.matching(NSPredicate(format: "label == 'Forget group' AND identifier != 'batch.forget'")).firstMatch.tap()
        XCTAssertTrue(forget.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCompareAndPrepareExplicitHandoff() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-linked"]
        app.launch()
        let chooser = app.buttons["linked.selector.1"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 15))
        chooser.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reminders'")).firstMatch.tap()
        let prepare = app.buttons["linked.handoff.one"]
        XCTAssertTrue(prepare.waitForExistence(timeout: 8))
        prepare.tap()
        let send = app.buttons["Send handoff"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        app.buttons["linked.model"].tap()
        app.buttons["Fast"].tap()
        app.buttons["code.model.done"].tap()
        app.buttons["Insert summary from Reminders"].tap()
        XCTAssertTrue(send.isEnabled)
        let instructions = app.textViews["Instructions"]
        XCTAssertEqual(instructions.value as? String, "Check the date format.")
        let bottom = instructions.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8))
        bottom.tap()
        instructions.typeText(" Also check UTC.")
        XCTAssertTrue((instructions.value as? String)?.contains("Also check UTC.") == true)
        send.tap()
        XCTAssertTrue(app.staticTexts["Request accepted. Refresh to see progress."].waitForExistence(timeout: 5))
    }
}
#endif
